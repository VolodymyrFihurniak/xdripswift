//
//  SibionicsGs3Session.swift
//  xdrip
//
//  What the GS3 China driver does with the frames: the handshake and streaming state machine, the times of the records and the
//  rules that decide which value of a record counts. Ported from Glucy (formerly JugglucoNG)
//  `drivers/sibionics/SibionicsGs3Session.kt`, `SibionicsGs3ReadingTime.kt`, `SibionicsGs1ProStoragePolicy.kt` and the page
//  processing of `SibionicsGs3BleManager.kt`, GPL-3.0, see THIRD_PARTY_NOTICES.md. The frame formats are in
//  `SibionicsGs3Protocol.swift`, the connection in `CGMSibionicsGs3Transmitter.swift`.
//
//  Times are kept in integer milliseconds, as the reference keeps them.
//
//  Pure logic, no CoreBluetooth.
//

import Foundation

// MARK: - session

/// One connection's GS3 handshake and streaming state.
///
///     V3: idle -> waitingAuth -> waitingSysInfo3 -> (waitingBindIn for a factory new sensor)
///              -> waitingSysInfo15 -> streaming
///     V2: idle -> waitingAuth -> waitingIdBind -> waitingSysInfo1 -> waitingSysInfo7
///              -> waitingActivate -> waitingTime -> streaming
///
/// `failed` is terminal for the connection; a new connection starts a new session.
///
/// Auth falls back in the vendor's order: V3 under REGISTERED_V3, the same V3 frame in plain, then V2 under RC4. Each step is
/// taken when the sensor's reply is not the expected ACK, when the reply cannot be decoded, or when no reply arrives.
final class SibionicsGs3Session {

    enum State: String {
        case idle = "IDLE"
        case waitingAuth = "WAITING_AUTH"
        case waitingSysInfo3 = "WAITING_SYSINFO3"
        case waitingBindIn = "WAITING_BIND_IN"
        case waitingSysInfo15 = "WAITING_SYSINFO15"
        case waitingIdBind = "WAITING_ID_BIND"
        case waitingSysInfo1 = "WAITING_SYSINFO1"
        case waitingSysInfo7 = "WAITING_SYSINFO7"
        case waitingActivate = "WAITING_ACTIVATE"
        case waitingTime = "WAITING_TIME"
        case streaming = "STREAMING"
        case failed = "FAILED"
    }

    enum AuthAttempt: String {
        case v3Registered = "V3_REGISTERED"
        case v3Plain = "V3_PLAIN"
        case v2RC4 = "V2_RC4"
    }

    enum Failure: Equatable {
        /// none of the three authentication attempts was accepted
        case authRejected
        /// IdBind result 2: the sensor belongs to another account
        case boundToAnotherAccount
        /// the sensor refused the BindIn or the IdBind request
        case bindRejected
        case noReply
    }

    struct Request: Equatable {
        let label: String
        let plain: [UInt8]
        let wire: [UInt8]
        /// The frame carries the session key (authentication): neither `plain` nor `wire` may be logged.
        let sensitive: Bool
    }

    enum Action: Equatable {
        case send(Request)
        case page(SibionicsGs3Protocol.GlucosePage)
        case failed(Failure, String)
        case note(String)
    }

    private static let defaultMTUPayload = 20
    private static let maximumFrameSize = 256
    private static let fragmentWindow: TimeInterval = 1

    private let mac: [UInt8]
    private let now: () -> Date

    private(set) var state: State = .idle
    private(set) var cipher: SibionicsGs3Protocol.FrameCipher = .registeredV3
    /// True on the V3 branch, false once the V2 fallback is taken.
    private(set) var isV3 = true
    private(set) var authAttempt: AuthAttempt?
    /// The highest record index stored contiguously; the next request starts after it.
    private(set) var cursor: Int
    private(set) var lastReplyCipher: SibionicsGs3Protocol.FrameCipher?
    /// The sensor's clock, from SysInfo 3.
    private(set) var clock: SibionicsGs3Protocol.ClockInfo?
    /// Frames emitted so far. It changes only when a request goes out, so it tells a new attempt (an IdBind retry, the next
    /// auth fallback) apart from a notification that was only ignored.
    private(set) var sendCount = 0

    private var idBindSequence: UInt8 = 1
    private var fragment: [UInt8]?
    private var fragmentAt = Date.distantPast

    init(mac: [UInt8], initialCursor: Int, now: @escaping () -> Date = { Date() }) {
        self.mac = mac
        self.cursor = min(max(initialCursor, 0), 0xFFFF)
        self.now = now
    }

    var isAuthenticated: Bool {
        state != .idle && state != .waitingAuth && state != .failed
    }

    func start() -> [Action] {
        guard state == .idle else { return [] }
        return beginAuth(.v3Registered)
    }

    func onNotification(_ raw: [UInt8]) -> [Action] {
        if state == .idle || state == .failed {
            return [.note("notification in \(state.rawValue) ignored")]
        }
        if raw.isEmpty { return [] }
        guard let decoded = reassemble(raw) else {
            if let fragment {
                return [.note("holding \(fragment.count)-byte fragment")]
            }
            if state == .waitingAuth {
                return authNotAccepted("undecodable reply \(SibionicsGs3Protocol.hex(raw))")
            }
            return [.note("undecodable \(SibionicsGs3Protocol.hex(raw))")]
        }
        lastReplyCipher = decoded.cipher
        return onMessage(SibionicsGs3Protocol.parse(decoded.plain))
    }

    func onMessage(_ message: SibionicsGs3Protocol.Message) -> [Action] {
        state == .waitingAuth ? onAuthReply(message) : onAuthenticated(message)
    }

    /// The step deadline passed with no usable reply.
    func onStepTimeout() -> [Action] {
        switch state {
        case .waitingAuth:
            return authNotAccepted("no reply")
        case .waitingSysInfo3:
            // missing clock evidence must never trigger the BindIn activation: attach read only
            state = .waitingSysInfo15
            return [.note("sysinfo-3 timeout; attaching read-only"), sysInfo15Request()]
        case .idle, .streaming, .failed:
            return []
        default:
            return fail(.noReply, "no reply in \(state.rawValue)")
        }
    }

    /// The next page request, for the stale data timer; nil outside streaming.
    func requestNextPage() -> Action? {
        state == .streaming ? getDataRequest() : nil
    }

    /// Stores `page` through `store` and advances `cursor` only when the page extends contiguous stored history.
    ///
    /// Unsolicited live pushes (0x32) can arrive while the history request (0x39) is still catching up; moving the cursor
    /// straight to a non contiguous live index would skip the gap on reconnect.
    @discardableResult
    func storePage(_ page: SibionicsGs3Protocol.GlucosePage, store: (_ nextCursor: Int) -> Bool) -> Bool {
        if page.records.isEmpty { return true }
        let pageStart = min(max(page.startIndex, 0), 0xFFFF)
        let pageEnd = min(max(page.records.map(\.index).max() ?? pageStart, pageStart), 0xFFFF)
        let contiguous = page.isHistoryPage || pageStart <= SibionicsGs3Protocol.requestStartIndex(cursor: cursor)
        let nextCursor = contiguous ? max(cursor, pageEnd) : cursor
        guard store(nextCursor) else { return false }
        cursor = nextCursor
        return true
    }

    // MARK: auth

    private func beginAuth(_ attempt: AuthAttempt) -> [Action] {
        authAttempt = attempt
        state = .waitingAuth
        fragment = nil
        switch attempt {
        case .v3Registered:
            isV3 = true
            cipher = .registeredV3
            return [send("auth-v3", SibionicsGs3Protocol.buildAuthV3(mac: mac), sensitive: true)]
        case .v3Plain:
            isV3 = true
            cipher = .plain
            return [send("auth-v3-plain", SibionicsGs3Protocol.buildAuthV3(mac: mac), sensitive: true)]
        case .v2RC4:
            isV3 = false
            cipher = .rc4
            return [send("auth-v2", SibionicsGs3Protocol.buildAuthV2(mac: mac), sensitive: true)]
        }
    }

    private func authNotAccepted(_ reason: String) -> [Action] {
        let next: AuthAttempt
        switch authAttempt {
        case .v3Registered?: next = .v3Plain
        case .v3Plain?: next = .v2RC4
        case .v2RC4?, nil: return fail(.authRejected, "auth not accepted (\(reason))")
        }
        let previous = authAttempt?.rawValue ?? "?"
        return [.note("auth \(previous) not accepted (\(reason)); trying \(next.rawValue)")] + beginAuth(next)
    }

    private func onAuthReply(_ message: SibionicsGs3Protocol.Message) -> [Action] {
        let expected = isV3 ? SibionicsGs3Protocol.cmdAuthV3 : SibionicsGs3Protocol.cmdAuthV2
        switch message {
        case let .ack(command, result, argument) where command == expected:
            if isV3 && result != SibionicsGs3Protocol.v3AckResultOK {
                return authNotAccepted("auth refused result=\(result) arg=\(argument)")
            }
            // Adopt the cipher that carried the accepted reply, so a delayed REGISTERED_V3 reply arriving during V3_PLAIN
            // cannot leave the session speaking plain.
            if let lastReplyCipher {
                cipher = lastReplyCipher
            }
            let accepted = Action.note("auth \(authAttempt?.rawValue ?? "?") accepted result=\(result) arg=\(argument) reply cipher=\(lastReplyCipher?.rawValue ?? "?")")
            if isV3 {
                state = .waitingSysInfo3
                return [accepted, send("sysinfo-3", SibionicsGs3Protocol.buildSysInfo(SibionicsGs3Protocol.sysInfoV3Clock))]
            }
            idBindSequence = 1
            state = .waitingIdBind
            return [accepted, send("id-bind seq=1", SibionicsGs3Protocol.buildIdBind(sequence: 1))]
        case .glucosePage, .sysInfo:
            // data or system info proves the frame decodes, not that this auth was accepted
            return [.note("ignoring \(message) before auth")]
        default:
            return authNotAccepted("unexpected reply \(message)")
        }
    }

    // MARK: after auth

    private func onAuthenticated(_ message: SibionicsGs3Protocol.Message) -> [Action] {
        if case let .glucosePage(page) = message {
            return [.page(page)]
        }
        switch state {
        case .waitingSysInfo3:
            if case let .sysInfo(subtype, payload) = message, subtype == SibionicsGs3Protocol.sysInfoV3Clock {
                return onSysInfo3(payload)
            }
            if case let .ack(command, _, _) = message, command == 0x00 || command == SibionicsGs3Protocol.cmdSysInfo {
                state = .waitingSysInfo15
                return [.note("sysinfo-3 rejected (\(message)); attaching read-only"), sysInfo15Request()]
            }
        case .waitingBindIn:
            if case let .ack(command, result, argument) = message,
               command == SibionicsGs3Protocol.cmdBindIn || command == SibionicsGs3Protocol.cmdBindInAlt {
                if result != SibionicsGs3Protocol.v3AckResultOK {
                    return fail(.bindRejected, "bind-in rejected result=\(result) arg=\(argument)")
                }
                state = .waitingSysInfo15
                return [.note("bind-in accepted result=\(result) arg=\(argument)"), sysInfo15Request()]
            }
        case .waitingSysInfo15:
            if case let .sysInfo(subtype, payload) = message, subtype == SibionicsGs3Protocol.sysInfoV3Ready {
                state = .streaming
                return [.note("sysinfo-15 payload=\(SibionicsGs3Protocol.hex(payload))"), getDataRequest()]
            }
        case .waitingIdBind:
            if case let .ack(command, result, argument) = message, command == SibionicsGs3Protocol.cmdIdBind {
                return onIdBindAck(result: result, argument: argument)
            }
        case .waitingSysInfo1:
            if case let .sysInfo(subtype, _) = message, subtype == SibionicsGs3Protocol.sysInfoV2First {
                state = .waitingSysInfo7
                return [send("sysinfo-7", SibionicsGs3Protocol.buildSysInfo(SibionicsGs3Protocol.sysInfoV2Second))]
            }
        case .waitingSysInfo7:
            if case let .sysInfo(subtype, _) = message, subtype == SibionicsGs3Protocol.sysInfoV2Second {
                state = .waitingActivate
                return [send("activate", SibionicsGs3Protocol.buildActivate(unixSeconds: nowSeconds()))]
            }
        case .waitingActivate:
            if case let .ack(command, _, _) = message, command == SibionicsGs3Protocol.cmdActivate {
                state = .waitingTime
                return [send("time", SibionicsGs3Protocol.buildTime(unixSeconds: nowSeconds()))]
            }
        case .waitingTime:
            if case let .ack(command, _, _) = message, command == SibionicsGs3Protocol.cmdTime {
                state = .streaming
                return [getDataRequest()]
            }
        case .streaming:
            if case let .ack(command, result, argument) = message,
               command == SibionicsGs3Protocol.cmdGetDataV3 || command == SibionicsGs3Protocol.cmdGetDataV2 {
                let refused = isV3 && result != SibionicsGs3Protocol.v3AckResultOK
                return [.note("get-data \(refused ? "refused" : "accepted") result=\(result) arg=\(argument)")]
            }
        case .idle, .waitingAuth, .failed:
            break
        }
        return [.note("ignoring \(message) in \(state.rawValue)")]
    }

    private func onSysInfo3(_ payload: [UInt8]) -> [Action] {
        let rawHex = SibionicsGs3Protocol.hex(payload)
        guard let clock = SibionicsGs3Protocol.parseClock(payload) else {
            state = .waitingSysInfo15
            return [.note("sysinfo-3 unparsed payload=\(rawHex); attaching read-only"), sysInfo15Request()]
        }
        self.clock = clock
        let clockNote = Action.note("sysinfo-3 startover=\(clock.startover) activation=\(clock.activationTimeSeconds) current=\(clock.currentTimeSeconds) last=\(clock.lastTimeSeconds) lastIndex=\(clock.lastIndex) raw=\(rawHex)")
        if clock.activationTimeSeconds == 0 {
            state = .waitingBindIn
            return [
                clockNote,
                .note("factory-new sensor; sending bind-in"),
                send("bind-in", SibionicsGs3Protocol.buildBindIn(unixSeconds: nowSeconds()))
            ]
        }
        state = .waitingSysInfo15
        return [clockNote, .note("sensor already activated; skipping bind-in"), sysInfo15Request()]
    }

    private func onIdBindAck(result: UInt8, argument: UInt8) -> [Action] {
        switch result {
        case SibionicsGs3Protocol.idBindResultWrongAccount:
            return fail(.boundToAnotherAccount, "sensor is bound to another account (IdBind result 2)")
        case SibionicsGs3Protocol.idBindResultOK:
            state = .waitingSysInfo1
            return [send("sysinfo-1", SibionicsGs3Protocol.buildSysInfo(SibionicsGs3Protocol.sysInfoV2First))]
        default:
            guard idBindSequence == 1 else {
                return fail(.bindRejected, "IdBind rejected result=\(result) arg=\(argument)")
            }
            idBindSequence = 2
            return [
                .note("IdBind result=\(result); retrying with seq 2"),
                send("id-bind seq=2", SibionicsGs3Protocol.buildIdBind(sequence: 2))
            ]
        }
    }

    private func sysInfo15Request() -> Action {
        send("sysinfo-15", SibionicsGs3Protocol.buildSysInfo(SibionicsGs3Protocol.sysInfoV3Ready))
    }

    private func getDataRequest() -> Action {
        let start = SibionicsGs3Protocol.requestStartIndex(cursor: cursor)
        if isV3 {
            return send("get-data-v3 idx=\(start)", SibionicsGs3Protocol.buildGetDataV3(startIndex: start))
        }
        return send("get-data-v2 idx=\(start)", SibionicsGs3Protocol.buildGetDataV2(startIndex: start))
    }

    // MARK: framing

    /// A notification normally carries one whole frame. A frame longer than the link's payload arrives split over several
    /// notifications. The ciphers are stream ciphers, so the concatenated fragments decrypt like the original buffer.
    private func reassemble(_ raw: [UInt8]) -> SibionicsGs3Protocol.Decoded? {
        let time = now()
        var pending: [UInt8]?
        if let fragment, time.timeIntervalSince(fragmentAt) <= Self.fragmentWindow {
            pending = fragment
        }
        fragment = nil
        if let pending {
            let combined = pending + raw
            if let decoded = SibionicsGs3Protocol.decodeIncoming(combined, current: cipher, mac: mac) {
                return decoded
            }
            if combined.count < Self.maximumFrameSize && SibionicsGs3Protocol.couldBeFramePrefix(combined, current: cipher, mac: mac) {
                fragment = combined
                fragmentAt = time
                return nil
            }
        }
        if let decoded = SibionicsGs3Protocol.decodeIncoming(raw, current: cipher, mac: mac) {
            return decoded
        }
        // only a notification that fills a default MTU payload can be the head of a longer frame; a shorter one that does not
        // decode is simply not a frame
        if raw.count >= Self.defaultMTUPayload && SibionicsGs3Protocol.couldBeFramePrefix(raw, current: cipher, mac: mac) {
            fragment = raw
            fragmentAt = time
        }
        return nil
    }

    private func send(_ label: String, _ plain: [UInt8], sensitive: Bool = false) -> Action {
        sendCount += 1
        let wire = SibionicsGs3Protocol.applyCipher(cipher, mac: mac, input: plain) ?? plain
        return .send(Request(label: label, plain: plain, wire: wire, sensitive: sensitive))
    }

    private func fail(_ failure: Failure, _ reason: String) -> [Action] {
        state = .failed
        fragment = nil
        return [.failed(failure, reason)]
    }

    private func nowSeconds() -> Int64 {
        Int64(now().timeIntervalSince1970)
    }
}

// MARK: - reading times

struct SibionicsGs3Reading: Equatable {
    let index: Int
    let sampleMilliseconds: Int64
    /// The value the sensor gives (or carries between its own values), mg/dL. Nil when there is none for this record.
    let autoMgdl: Double?
    /// The decrypted current as an mg/dL value, kept as a second lane for comparison.
    let rawMgdl: Double?
    let temperature: Double
    let trend: SibionicsGs3Trend

    var date: Date { Date(timeIntervalSince1970: Double(sampleMilliseconds) / 1000) }
}

struct SibionicsGs3ClockBoundary: Codable, Equatable {
    let minIndex: Int
    let anchorMilliseconds: Int64
}

struct SibionicsGs3Anchor: Equatable {
    let anchorMilliseconds: Int64
    let minIndex: Int
    var previousAnchorMilliseconds: Int64 = 0
    var boundaries: [SibionicsGs3ClockBoundary] = []
}

/// The sensor counts records in minutes and has no timestamp for them: the time of record `index` is
/// `anchor + index minutes`, where the anchor comes from the phone clock at a moment the newest record is known.
enum SibionicsGs3ReadingTime {

    private static let toleranceMilliseconds: Int64 = 3 * SibionicsGs3Protocol.recordIntervalMilliseconds

    static func isNewLiveRecord(_ record: SibionicsGs3Protocol.Record, lastLiveIndex: Int) -> Bool {
        record.ageRecords == 0 && record.index > lastLiveIndex
    }

    /// Resolves the time of index zero, the lowest index allowed to use it, the original anchor and the clock boundaries in
    /// between.
    ///
    /// - A forward phone clock correction (more than 3 min) on a new live record moves the anchor at once, raises `minIndex` past
    ///   the stored indices and keeps the old anchor, so missing history keeps its original times.
    /// - A backward phone clock rollback (more than 3 min) keeps the anchor while `now` still overlaps stored minutes; once it
    ///   has passed them, the anchor moves to `now` and `minIndex` rises past every index whose new time would collide.
    static func resolveAnchor(
        previousAnchorMilliseconds: Int64,
        previousMinIndex: Int,
        reference: SibionicsGs3Protocol.Record,
        lastLiveIndex: Int,
        maxStoredIndex: Int,
        latestReadingMilliseconds: Int64,
        now: Int64,
        priorAnchorMilliseconds: Int64 = 0,
        boundaries: [SibionicsGs3ClockBoundary] = []
    ) -> SibionicsGs3Anchor {
        let interval = SibionicsGs3Protocol.recordIntervalMilliseconds
        let floor = max(previousMinIndex, 0)
        let retainedPrior = max(priorAnchorMilliseconds, 0)
        let candidate = now - (Int64(reference.ageRecords) + Int64(reference.index)) * interval
        if previousAnchorMilliseconds <= 0 {
            return SibionicsGs3Anchor(anchorMilliseconds: candidate, minIndex: floor, previousAnchorMilliseconds: retainedPrior, boundaries: boundaries)
        }
        let unchanged = SibionicsGs3Anchor(anchorMilliseconds: previousAnchorMilliseconds, minIndex: floor, previousAnchorMilliseconds: retainedPrior, boundaries: boundaries)
        if !isNewLiveRecord(reference, lastLiveIndex: lastLiveIndex) {
            return unchanged
        }

        let drift = candidate - previousAnchorMilliseconds
        let canShiftForward = drift > toleranceMilliseconds
        let canShiftBackwardSafely = drift < -toleranceMilliseconds
            && (latestReadingMilliseconds <= 0 || now >= latestReadingMilliseconds + interval)
        if !canShiftForward && !canShiftBackwardSafely {
            return unchanged
        }
        var afterStoredTimeIndex = 0
        if latestReadingMilliseconds > 0 && latestReadingMilliseconds + interval > candidate {
            // ceiling of (latest + 1 min - candidate) / 1 min: every record at minIndex or above lands in a newer minute
            afterStoredTimeIndex = Int((latestReadingMilliseconds + 2 * interval - 1 - candidate) / interval)
        }
        let nextMinIndex = max(floor, max(lastLiveIndex, maxStoredIndex) + 1, afterStoredTimeIndex)
        // a revision can revisit a minute after the cursor has passed it: keep the original anchor and every intermediate range
        var history = boundaries
        if floor > 0 && nextMinIndex > floor {
            history.append(SibionicsGs3ClockBoundary(minIndex: floor, anchorMilliseconds: previousAnchorMilliseconds))
        }
        let original = floor > 0 ? retainedPrior : previousAnchorMilliseconds
        return SibionicsGs3Anchor(anchorMilliseconds: candidate, minIndex: nextMinIndex, previousAnchorMilliseconds: original, boundaries: history)
    }

    /// Replay and revisions use the original range and its own rollback collision limit.
    static func sampleMilliseconds(
        index: Int,
        cursor: Int,
        anchorMilliseconds: Int64,
        previousAnchorMilliseconds: Int64,
        minIndex: Int,
        isRevision: Bool = false,
        boundaries: [SibionicsGs3ClockBoundary] = []
    ) -> Int64? {
        let interval = SibionicsGs3Protocol.recordIntervalMilliseconds
        if index >= minIndex {
            if anchorMilliseconds <= 0 { return nil }
            let sample = anchorMilliseconds + Int64(index) * interval
            return sample > 0 ? sample : nil
        }
        if !isRevision && index <= cursor { return nil }
        let next = boundaries.firstIndex { $0.minIndex > index } ?? boundaries.count
        let start = next - 1 >= 0 ? boundaries[next - 1].anchorMilliseconds : previousAnchorMilliseconds
        if start <= 0 { return nil }
        let sample = start + Int64(index) * interval
        if sample <= 0 { return nil }
        let end = next < boundaries.count ? boundaries[next] : nil
        let nextAnchor = end?.anchorMilliseconds ?? anchorMilliseconds
        if nextAnchor > 0 && sample >= nextAnchor + Int64(end?.minIndex ?? minIndex) * interval { return nil }
        return sample
    }

    /// Signed backward clock drift when a new live record lags the anchor by more than the tolerance.
    static func backwardClockDrift(
        anchorMilliseconds: Int64,
        reference: SibionicsGs3Protocol.Record,
        lastLiveIndex: Int,
        now: Int64
    ) -> Int64? {
        if anchorMilliseconds <= 0 || !isNewLiveRecord(reference, lastLiveIndex: lastLiveIndex) { return nil }
        let candidate = now - (Int64(reference.ageRecords) + Int64(reference.index)) * SibionicsGs3Protocol.recordIntervalMilliseconds
        let drift = candidate - anchorMilliseconds
        return drift < -toleranceMilliseconds ? drift : nil
    }
}

// MARK: - which value counts

/// The rules of the records, ported from Glucy `SibionicsGs1ProStoragePolicy` (the V3 records of GS3 China use it).
///
/// The sensor computes a calibrated value every fifth minute (`display`); in between it only sends the current. The per minute
/// value is the decrypted current plus the correction `display - current` taken at the nearest earlier value of the sensor (at
/// most 15 records back). At the minutes the sensor computes, the value is its own.
///
/// A record is valid only when `presentCState` is 0; the current lane additionally needs `deliveryState` 1, which warm-up
/// records do not have. A late correction can change earlier records (emitted as revisions).
final class SibionicsGs3StoragePolicy {

    /// One record's values in mg/dL; nil is a missing lane.
    struct Decision: Codable, Equatable {
        let index: Int
        let autoMgdl: Double?
        let rawMgdl: Double?
        let temperature: Double
    }

    struct Evaluation: Equatable {
        let decisions: [Decision]
        let revisions: [Decision]
    }

    /// Plausible glucose in mmol/L x 10: 1.0 to 30.0 mmol/L.
    static let range: ClosedRange<Int> = 10 ... 300
    static let maximumCorrectionAge = 15
    static let reconstructionWindow = 10_000

    /// Every index up to the watermark is decided (stored or intentionally invalid) and has no pending revision.
    private(set) var watermark: Int
    private(set) var anchorsChanged = false

    /// The correction `display - current` at each record that has both, by index.
    private var anchors: [Int: Int]
    private var anchorIndexes: [Int]
    private var pendingByIndex: [Int: Decision]
    private var decidedAboveWatermark = Set<Int>()
    /// The value confirmed stored by index; a missing entry means none.
    private var committedAutoByIndex: [Int: Double] = [:]
    private var recordsByIndex: [Int: SibionicsGs3Protocol.Record] = [:]
    private var lowestCachedIndex: Int?
    private var highestCachedIndex = -1

    init(initialWatermark: Int = 0, seededAnchors: [Int: Int] = [:], seededPendingRevisions: [Int: Decision] = [:]) {
        watermark = max(initialWatermark, 0)
        anchors = seededAnchors
        anchorIndexes = seededAnchors.keys.sorted()
        pendingByIndex = seededPendingRevisions
    }

    /// The (index, correction) worth keeping: the one at the watermark. Later ones are found again in order.
    func persistableAnchor() -> (index: Int, delta: Int)? {
        floorAnchor(atOrBefore: watermark)
    }

    func anchorsSnapshot() -> [Int: Int] { anchors }

    var pendingRevisions: [Int: Decision] { pendingByIndex }

    func pendingRevisionDecisions() -> [Decision] {
        pendingByIndex.keys.sorted().compactMap { pendingByIndex[$0] }
    }

    func evaluate(_ records: [SibionicsGs3Protocol.Record]) -> Evaluation {
        anchorsChanged = false
        var decisions = [Decision]()
        var batch = Set<Int>()
        var newAnchors = [Int]()
        for record in records.sorted(by: { $0.index < $1.index }) {
            if record.index <= watermark { continue }
            batch.insert(record.index)
            cache(record)
            let displayValid = Self.isDisplayValid(record)
            let current = SibionicsGs3Protocol.decryptGlucoseField(record.currentField)
            let rawValid = Self.isRawValid(record, current: current)
            if displayValid && rawValid {
                let delta = record.displayField - current
                if anchors[record.index] != delta {
                    setAnchor(record.index, delta)
                    anchorsChanged = true
                    newAnchors.append(record.index)
                }
            }
            let auto = computeAuto(record, displayValid: displayValid, rawValid: rawValid, current: current)
            let raw = rawValid ? Self.mgdl(current) : nil
            if auto != nil || raw != nil {
                decisions.append(Decision(index: record.index, autoMgdl: auto, rawMgdl: raw, temperature: Self.temperature(record)))
            } else {
                // invalid in both lanes: decided now, nothing to store
                decidedAboveWatermark.insert(record.index)
                committedAutoByIndex[record.index] = nil
            }
        }
        advanceWatermark()

        // a new anchor may be the correction of records evaluated in earlier batches (live first delivery): recompute them and
        // emit any change as a revision, including a value that was missing before
        var revisions = [Decision]()
        if !newAnchors.isEmpty {
            var affected = Set<Int>()
            for anchorIndex in newAnchors {
                let nextAnchor = anchorIndexes.first { $0 > anchorIndex } ?? Int.max
                let end = min(nextAnchor, highestCachedIndex + 1)
                if anchorIndex < end {
                    for index in anchorIndex ..< end where recordsByIndex[index] != nil {
                        affected.insert(index)
                    }
                }
            }
            for index in affected.sorted() {
                if batch.contains(index) { continue }
                guard let record = recordsByIndex[index] else { continue }
                let current = SibionicsGs3Protocol.decryptGlucoseField(record.currentField)
                let rawValid = Self.isRawValid(record, current: current)
                let recomputed = computeAuto(record, displayValid: Self.isDisplayValid(record), rawValid: rawValid, current: current)
                let pending = pendingByIndex[index]
                if recomputed != committedAutoByIndex[index] && recomputed != pending?.autoMgdl {
                    let revision = Decision(index: index, autoMgdl: recomputed, rawMgdl: rawValid ? Self.mgdl(current) : nil, temperature: Self.temperature(record))
                    pendingByIndex[index] = revision
                    revisions.append(revision)
                }
            }
        }
        pruneRecordCache()
        return Evaluation(decisions: decisions, revisions: revisions)
    }

    /// Storage succeeded for exactly these decisions: their values are committed, a matching pending revision is cleared and the
    /// watermark moves over contiguous decided indices with no unresolved revision.
    func commitStored(_ decisions: [Decision]) {
        for decision in decisions {
            let index = decision.index
            let pending = pendingByIndex[index]
            if pending == nil || pending?.autoMgdl == decision.autoMgdl {
                pendingByIndex[index] = nil
            }
            committedAutoByIndex[index] = decision.autoMgdl
            decidedAboveWatermark.insert(index)
        }
        advanceWatermark()
    }

    // MARK: helpers

    private func computeAuto(_ record: SibionicsGs3Protocol.Record, displayValid: Bool, rawValid: Bool, current: Int) -> Double? {
        if displayValid {
            return Self.mgdl(record.displayField)
        }
        if rawValid, let delta = delta(for: record.index) {
            let carried = current + delta
            return Self.range.contains(carried) ? Self.mgdl(carried) : nil
        }
        return nil
    }

    private static func isDisplayValid(_ record: SibionicsGs3Protocol.Record) -> Bool {
        range.contains(record.displayField) && record.presentCState == 0
    }

    private static func isRawValid(_ record: SibionicsGs3Protocol.Record, current: Int) -> Bool {
        range.contains(current) && record.presentCState == 0 && record.deliveryState == 1
    }

    private static func temperature(_ record: SibionicsGs3Protocol.Record) -> Double {
        let value = Double(record.temperatureField) / 10
        return (-20 ... 80).contains(value) ? value : 0
    }

    private static func mgdl(_ tenths: Int) -> Double {
        Double(tenths) / 10 * SibionicsGs3Protocol.mgdlPerMmol
    }

    /// The correction of the nearest anchor at or before `index`, within the age limit. A future anchor is never applied to an
    /// earlier record.
    private func delta(for index: Int) -> Int? {
        guard let floor = floorAnchor(atOrBefore: index), index - floor.index <= Self.maximumCorrectionAge else { return nil }
        return floor.delta
    }

    private func floorAnchor(atOrBefore index: Int) -> (index: Int, delta: Int)? {
        var low = 0
        var high = anchorIndexes.count
        while low < high {
            let middle = (low + high) / 2
            if anchorIndexes[middle] <= index {
                low = middle + 1
            } else {
                high = middle
            }
        }
        guard low > 0, let delta = anchors[anchorIndexes[low - 1]] else { return nil }
        return (anchorIndexes[low - 1], delta)
    }

    private func setAnchor(_ index: Int, _ delta: Int) {
        if anchors[index] == nil {
            let position = anchorIndexes.firstIndex { $0 > index } ?? anchorIndexes.count
            anchorIndexes.insert(index, at: position)
        }
        anchors[index] = delta
    }

    private func cache(_ record: SibionicsGs3Protocol.Record) {
        recordsByIndex[record.index] = record
        lowestCachedIndex = min(lowestCachedIndex ?? record.index, record.index)
        highestCachedIndex = max(highestCachedIndex, record.index)
    }

    private func advanceWatermark() {
        while true {
            let next = watermark + 1
            if !decidedAboveWatermark.contains(next) || pendingByIndex[next] != nil { break }
            decidedAboveWatermark.remove(next)
            watermark = next
        }
    }

    /// Only a bounded window behind the watermark is kept for revisions.
    private func pruneRecordCache() {
        let cutoff = watermark - Self.reconstructionWindow
        while let lowest = lowestCachedIndex, lowest < cutoff {
            recordsByIndex[lowest] = nil
            committedAutoByIndex[lowest] = nil
            lowestCachedIndex = lowest + 1
        }
    }
}

// MARK: - page processing

/// What has to survive an app restart to go on where the sensor was left.
struct SibionicsGs3Progress: Codable, Equatable {
    var cursor = 0
    var anchorMilliseconds: Int64 = 0
    var anchorMinIndex = 0
    var previousAnchorMilliseconds: Int64 = 0
    var boundaries: [SibionicsGs3ClockBoundary] = []
    var lastLiveIndex = -1
    var latestReadingMilliseconds: Int64 = 0
    var latestMgdl: Double?
    var latestRawMgdl: Double?
    var latestRawIndex = -1
    var watermark = 0
    var anchorIndex: Int?
    var anchorDelta: Int?
    var pendingRevisions: [SibionicsGs3StoragePolicy.Decision] = []
}

/// Turns a glucose page into readings with times, as the reference's page processing does, without the storage. The progress it
/// holds is updated at once (the next page is judged against it); the driver writes it down only after xDrip has the readings.
final class SibionicsGs3PageProcessor {

    struct Outcome: Equatable {
        /// What xDrip gets: the new and the corrected values that have a value, oldest first.
        var readings: [SibionicsGs3Reading] = []
        /// The newest reading when it is a new one of the current minute.
        var live: SibionicsGs3Reading?
        /// The page has records dated in the future (the phone clock went back): nothing was stored.
        var held = false
        var futureCount = 0
        var droppedCount = 0
        var backwardDriftMilliseconds: Int64?
    }

    /// A live value this old or younger is the current one.
    static let liveFreshnessMilliseconds: Int64 = 3 * 60 * 1000
    /// Records dated further into the future than this hold the page.
    static let maximumFutureMilliseconds: Int64 = 2 * 60 * 1000

    private(set) var progress: SibionicsGs3Progress
    private let policy: SibionicsGs3StoragePolicy

    init(progress: SibionicsGs3Progress) {
        self.progress = progress
        var anchors = [Int: Int]()
        if let index = progress.anchorIndex, let delta = progress.anchorDelta {
            anchors[index] = delta
        }
        var pending = [Int: SibionicsGs3StoragePolicy.Decision]()
        for decision in progress.pendingRevisions {
            pending[decision.index] = decision
        }
        policy = SibionicsGs3StoragePolicy(initialWatermark: progress.watermark, seededAnchors: anchors, seededPendingRevisions: pending)
    }

    /// - Parameters:
    ///   - nextCursor: the cursor the session moves to when this page is stored.
    ///   - now: milliseconds since 1970, the arrival of the page.
    func process(_ page: SibionicsGs3Protocol.GlucosePage, isV3: Bool, nextCursor: Int, now: Int64) -> Outcome {
        var outcome = Outcome()
        let recordsByIndex = Dictionary(page.records.map { ($0.index, $0) }, uniquingKeysWith: { first, _ in first })

        var decisions = [SibionicsGs3StoragePolicy.Decision]()
        var revisionDecisions = [SibionicsGs3StoragePolicy.Decision]()
        var plausible = [SibionicsGs3Protocol.Record]()
        let storable: Set<Int>
        if isV3 {
            let evaluation = policy.evaluate(page.records)
            if !evaluation.revisions.isEmpty {
                persistPolicy(savedCursor: progress.cursor)
            }
            decisions = evaluation.decisions
            let decided = Set(decisions.map(\.index))
            revisionDecisions = policy.pendingRevisionDecisions().filter { !decided.contains($0.index) }
            storable = decided
        } else {
            plausible = page.records.filter(\.isPlausible)
            storable = Set(plausible.map(\.index))
        }
        outcome.droppedCount = page.records.count - storable.count

        let previousStart = progress.anchorMilliseconds
        // the newest record that will be stored; before any anchor exists, the newest record at all
        var reference = page.records.filter({ storable.contains($0.index) }).min(by: { $0.ageRecords < $1.ageRecords })
        if reference == nil && previousStart <= 0 {
            reference = page.records.min(by: { $0.ageRecords < $1.ageRecords })
        }
        var resolved = SibionicsGs3Anchor(
            anchorMilliseconds: previousStart,
            minIndex: progress.anchorMinIndex,
            previousAnchorMilliseconds: progress.previousAnchorMilliseconds,
            boundaries: progress.boundaries
        )
        if let reference {
            resolved = SibionicsGs3ReadingTime.resolveAnchor(
                previousAnchorMilliseconds: previousStart,
                previousMinIndex: progress.anchorMinIndex,
                reference: reference,
                lastLiveIndex: progress.lastLiveIndex,
                maxStoredIndex: progress.cursor,
                latestReadingMilliseconds: progress.latestReadingMilliseconds,
                now: now,
                priorAnchorMilliseconds: progress.previousAnchorMilliseconds,
                boundaries: progress.boundaries
            )
            outcome.backwardDriftMilliseconds = SibionicsGs3ReadingTime.backwardClockDrift(
                anchorMilliseconds: resolved.anchorMilliseconds,
                reference: reference,
                lastLiveIndex: progress.lastLiveIndex,
                now: now
            )
        }

        func sampleTime(_ index: Int, isRevision: Bool) -> Int64? {
            SibionicsGs3ReadingTime.sampleMilliseconds(
                index: index,
                cursor: progress.cursor,
                anchorMilliseconds: resolved.anchorMilliseconds,
                previousAnchorMilliseconds: resolved.previousAnchorMilliseconds,
                minIndex: resolved.minIndex,
                isRevision: isRevision,
                boundaries: resolved.boundaries
            )
        }

        var fresh = [SibionicsGs3Reading]()
        var corrected = [SibionicsGs3Reading]()
        var storedDecisions = [SibionicsGs3StoragePolicy.Decision]()
        if isV3 {
            for decision in decisions {
                guard let sample = sampleTime(decision.index, isRevision: false) else { continue }
                if sample > now + Self.maximumFutureMilliseconds {
                    outcome.futureCount += 1
                    continue
                }
                fresh.append(SibionicsGs3Reading(
                    index: decision.index,
                    sampleMilliseconds: sample,
                    autoMgdl: decision.autoMgdl,
                    rawMgdl: decision.rawMgdl,
                    temperature: decision.temperature,
                    trend: recordsByIndex[decision.index]?.trend ?? .notDetermined
                ))
                storedDecisions.append(decision)
            }
            for decision in revisionDecisions {
                guard let sample = sampleTime(decision.index, isRevision: true),
                      sample <= now + Self.maximumFutureMilliseconds else { continue }
                corrected.append(SibionicsGs3Reading(
                    index: decision.index,
                    sampleMilliseconds: sample,
                    autoMgdl: decision.autoMgdl,
                    rawMgdl: decision.rawMgdl,
                    temperature: decision.temperature,
                    trend: .notDetermined
                ))
                storedDecisions.append(decision)
            }
        } else {
            for record in plausible {
                guard let sample = sampleTime(record.index, isRevision: false) else { continue }
                if sample > now + Self.maximumFutureMilliseconds {
                    outcome.futureCount += 1
                    continue
                }
                fresh.append(SibionicsGs3Reading(
                    index: record.index,
                    sampleMilliseconds: sample,
                    autoMgdl: record.mgdl,
                    rawMgdl: nil,
                    temperature: 0,
                    trend: .notDetermined
                ))
            }
        }
        fresh.sort { $0.index < $1.index }
        corrected.sort { $0.index < $1.index }

        if outcome.futureCount > 0 {
            // a phone clock rollback still overlaps stored minutes: hold the page without advancing the cursor
            outcome.held = true
            return outcome
        }

        let batch = (fresh + corrected).sorted { $0.index < $1.index }
        let live = fresh.last.flatMap { reading -> SibionicsGs3Reading? in
            guard reading.autoMgdl != nil, let record = recordsByIndex[reading.index],
                  SibionicsGs3ReadingTime.isNewLiveRecord(record, lastLiveIndex: progress.lastLiveIndex),
                  abs(now - reading.sampleMilliseconds) <= Self.liveFreshnessMilliseconds else { return nil }
            return reading
        }
        let revisedCurrent = live == nil
            ? corrected.filter { $0.index == progress.lastLiveIndex && $0.autoMgdl != nil }.last
            : nil

        progress.anchorMilliseconds = resolved.anchorMilliseconds
        progress.anchorMinIndex = resolved.minIndex
        progress.previousAnchorMilliseconds = resolved.previousAnchorMilliseconds
        progress.boundaries = resolved.boundaries
        progress.cursor = nextCursor
        if isV3 {
            policy.commitStored(storedDecisions)
            persistPolicy(savedCursor: nextCursor)
        }
        if let newestRaw = batch.last(where: { $0.rawMgdl != nil }), newestRaw.index >= progress.latestRawIndex {
            progress.latestRawIndex = newestRaw.index
            progress.latestRawMgdl = newestRaw.rawMgdl
        }
        if let revisedCurrent {
            progress.latestMgdl = revisedCurrent.autoMgdl
        }
        if let live {
            progress.lastLiveIndex = max(progress.lastLiveIndex, live.index)
            progress.latestReadingMilliseconds = live.sampleMilliseconds
            progress.latestMgdl = live.autoMgdl
        }

        outcome.live = live
        outcome.readings = batch.filter { $0.autoMgdl != nil }
        return outcome
    }

    /// The watermark, the correction at it and the pending revisions, as they are kept for the next start.
    private func persistPolicy(savedCursor: Int) {
        let pending = policy.pendingRevisionDecisions()
        var watermark = max(policy.watermark, savedCursor)
        if let lowestPending = pending.first?.index {
            watermark = min(watermark, max(lowestPending - 1, 0))
        }
        let anchors = policy.anchorsSnapshot()
        let floor = anchors.keys.filter { $0 <= watermark }.max()
        progress.watermark = watermark
        progress.anchorIndex = floor
        progress.anchorDelta = floor.flatMap { anchors[$0] }
        progress.pendingRevisions = pending
    }
}

// MARK: - state, problems and timing

/// Why the link does not give readings, shown on the device screen.
enum SibionicsGs3LinkProblem: String, Codable {
    case linkLost
    case timedOut
    case notAGs3
    case identityUnavailable
    case authRejected
    case boundToAnotherAccount
    case bindRejected
    case noData
    case clockRollback
}

/// What is known about one sensor (one Bluetooth peripheral).
struct SibionicsGs3DeviceState: Codable, Equatable {
    var advertisedName: String?
    /// The protocol identity MAC, from 2A25 or the advertisement.
    var identity: [UInt8]?
    var usesV2: Bool?
    var activationTimeSeconds: Int64?
    /// The sensor start that xDrip was told about.
    var sensorStartDate: Date?
    var progress = SibionicsGs3Progress()
    var lastConnectDate: Date?
    var lastTrend: SibionicsGs3Trend?
    var problem: SibionicsGs3LinkProblem?
    var problemDate: Date?

    var lastReadingDate: Date? {
        progress.latestReadingMilliseconds > 0
            ? Date(timeIntervalSince1970: Double(progress.latestReadingMilliseconds) / 1000)
            : nil
    }
}

enum SibionicsGs3DeviceStore {
    private static let keyPrefix = "sibionicsgs3.deviceState."
    private static let lock = NSLock()

    static func load(address: String) -> SibionicsGs3DeviceState {
        lock.lock()
        defer { lock.unlock() }
        return loadUnlocked(address: address)
    }

    @discardableResult
    static func update(address: String, _ change: (inout SibionicsGs3DeviceState) -> Void) -> SibionicsGs3DeviceState {
        lock.lock()
        defer { lock.unlock() }
        var state = loadUnlocked(address: address)
        change(&state)
        if let data = try? JSONEncoder().encode(state) {
            UserDefaults.standard.set(data, forKey: keyPrefix + address)
        }
        return state
    }

    static func clear(address: String) {
        lock.lock()
        defer { lock.unlock() }
        UserDefaults.standard.removeObject(forKey: keyPrefix + address)
    }

    private static func loadUnlocked(address: String) -> SibionicsGs3DeviceState {
        guard let data = UserDefaults.standard.data(forKey: keyPrefix + address),
              let state = try? JSONDecoder().decode(SibionicsGs3DeviceState.self, from: data) else {
            return SibionicsGs3DeviceState()
        }
        return state
    }
}

enum SibionicsGs3Constants {
    static let displayName = "Sibionics GS3 China"
    /// The rated life (the reference's official end).
    static let ratedLifetimeDays = 14
    /// 14 days and 36 hours, the reference's expected end of a GS3.
    static let expectedLifetimeDays = 15.5

    static let discoveryDeadline: TimeInterval = 15
    static let identityReadDeadline: TimeInterval = 4
    static let subscribeDeadline: TimeInterval = 15
    static let authStepDeadline: TimeInterval = 5
    static let handshakeStepDeadline: TimeInterval = 15
    static let staleDataCheck: TimeInterval = 90
    static let staleDataDisconnect: TimeInterval = 180
    static let linkWatchdog: TimeInterval = 195
    static let deliveryDebounce: TimeInterval = 1
    static let deliveryBatchLimit = 200
}

enum SibionicsGs3Policy {
    /// The wait before the next connection attempt after a failed link: 5, 10, 20, 40, then 60 seconds. A sensor that has
    /// delivered before is asked for again within 8 seconds: a delayed block only runs while the app is awake, and nothing
    /// is pending that could wake it.
    static func reconnectDelay(failures: Int, hasDelivered: Bool) -> TimeInterval {
        let backoff = min(60, 5 * pow(2, Double(max(failures, 1) - 1)))
        return hasDelivered ? min(backoff, 8) : backoff
    }

    /// The names a new sensor can advertise: any name, except the Sibionics 2 transmitters (the reference's setup list).
    static func isCandidate(name: String?) -> Bool {
        guard let name, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        return !Sibionics2DeviceIdentity.isSibionics2(name: name)
    }
}
