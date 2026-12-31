//
//  SibionicsGs1ProSession.swift
//  xdrip
//
//  What the GS1 Pro driver does with the frames: the handshake and streaming state machine, the times of the records and what
//  has to survive a restart. Ported from Glucy (formerly JugglucoNG) `drivers/sibionics/SibionicsGs1ProSession.kt` and the
//  page storage of `SibionicsGs1ProBleManager.kt`, GPL-3.0, see THIRD_PARTY_NOTICES.md. Which value of a record counts is
//  decided by the policy the GS3 China driver already has (`SibionicsGs3StoragePolicy`, the port of the reference's
//  `SibionicsGs1ProStoragePolicy.kt`). The frames are in `SibionicsGs1ProProtocol.swift`, the connection in
//  `CGMSibionicsGs1ProTransmitter.swift`.
//
//  Pure logic, no CoreBluetooth.
//

import Foundation

// MARK: - session

/// One connection's handshake and streaming state:
///
///     new -> auth -> clock -> (activate, for a factory new sensor with a usable label) -> streaming
///
/// Authentication tries each session key with the frame cipher, then the first key once more in plain. A sensor that was
/// already started, one without a label, one the label does not match and one whose clock reply holds no start time are only
/// read, never activated.
final class SibionicsGs1ProSession {

    enum State: String {
        case new = "NEW"
        case auth = "AUTH"
        case clock = "CLOCK"
        case activate = "ACTIVATE"
        case streaming = "STREAMING"
        case failed = "FAILED"
    }

    enum Failure: Equatable {
        case authRejected
        case noClockReply
        case activationRejected
        case noActivationReply
    }

    /// Why a factory new sensor was left as it is.
    enum Withheld: Equatable {
        case noSensitivityCode
        case unverifiedIdentity
    }

    struct Request: Equatable {
        let label: String
        let plain: [UInt8]
        let wire: [UInt8]
        /// The frame carries the session key or the activation: neither `plain` nor `wire` may be logged.
        let sensitive: Bool
    }

    enum Action: Equatable {
        case send(Request)
        case page(SibionicsGs1ProProtocol.Page)
        case withheld(Withheld)
        case note(String)
        case failed(Failure, String)
    }

    static let maximumClockAttempts = 3
    static let historyRetrySeconds: Int64 = 30
    static let maximumBufferBytes = 1024

    private struct Attempt {
        let label: String
        let cipher: SibionicsGs3Protocol.FrameCipher
        let key: [UInt8]
    }

    private let mac: [UInt8]
    private let attempts: [Attempt]
    private let userIDBytes: [UInt8]
    private let sensitivityCode: [UInt8]?
    private let identityVerified: Bool
    private let now: () -> Date

    private(set) var state: State = .new
    private(set) var cipher: SibionicsGs3Protocol.FrameCipher = .registeredV3
    private var authAttempt = 0
    /// Every record up to this index has arrived.
    private(set) var cursor: Int
    /// The newest record the sensor is known to hold, -1 when unknown.
    private var sensorLastIndex = -1
    /// Records that arrived above the cursor: a live record far ahead must not hide the gap below it.
    private var receivedAboveCursor = Set<Int>()
    private var lastRequestedFirst: Int?
    private var sentActivationSeconds: Int64 = 0
    private var awaitingReply = false
    private var recordsReceivedForRequest = 0
    private var cursorAtRequest = 0
    private var historyEnded = false
    private var historyRefused = false
    private var historyEndedSeconds: Int64 = 0
    private var lastSentSeconds: Int64 = 0
    private var clockAttempts = 0
    private var buffer = [UInt8]()

    /// The sensor's activation time (seconds since 1970) once it is known, 0 before that.
    private(set) var activationSeconds: Int64 = 0
    /// Frames emitted so far: a changed count is a new request, an ignored notification sends nothing.
    private(set) var sendCount = 0

    init(
        mac: [UInt8],
        sessionKeys: [SibionicsGs1ProProtocol.SessionKey] = SibionicsGs1ProProtocol.sessionKeys,
        userIDBytes: [UInt8],
        sensitivityCode: [UInt8]?,
        initialCursor: Int,
        identityVerified: Bool,
        now: @escaping () -> Date = { Date() }
    ) {
        self.mac = mac
        var attempts = sessionKeys.map { Attempt(label: $0.label, cipher: .registeredV3, key: $0.bytes) }
        if let first = sessionKeys.first {
            attempts.append(Attempt(label: "\(first.label)-plain", cipher: .plain, key: first.bytes))
        }
        self.attempts = attempts
        self.userIDBytes = userIDBytes
        self.sensitivityCode = sensitivityCode
        self.cursor = min(max(initialCursor, 0), 0xFFFF)
        self.identityVerified = identityVerified
        self.now = now
    }

    var authAttemptNumber: Int { authAttempt }

    /// True while older records are still owed: a request is out, or records below the newest one are missing.
    var hasPendingHistory: Bool {
        state == .streaming && !historyRefused && (awaitingReply || (sensorLastIndex >= 0 && cursor < sensorLastIndex))
    }

    func start() -> [Action] {
        guard state == .new, !attempts.isEmpty else { return [] }
        state = .auth
        return [authAttemptNote(), authRequest()]
    }

    func onNotification(_ raw: [UInt8]) -> [Action] {
        if state == .new || state == .failed {
            return [.note("notification in \(state.rawValue) ignored")]
        }
        buffer.append(contentsOf: raw)
        var actions = [Action]()
        while let (message, used) = extractFrame() {
            actions += handle(message, cipherUsed: used)
            if state == .failed { break }
        }
        if buffer.count > Self.maximumBufferBytes {
            actions.append(.note("dropped \(buffer.count) undecodable bytes"))
            buffer.removeAll()
        }
        return actions
    }

    /// The step deadline passed with no usable reply.
    func onStepTimeout() -> [Action] {
        switch state {
        case .auth:
            return advanceAuthAttempt("auth timeout")
        case .clock:
            guard clockAttempts < Self.maximumClockAttempts else {
                return fail(.noClockReply, "clock query timeout after \(Self.maximumClockAttempts) attempts")
            }
            clockAttempts += 1
            return [.note("clock query timeout; retry \(clockAttempts)/\(Self.maximumClockAttempts)"), clockRequest()]
        case .activate:
            return fail(.noActivationReply, "activation timeout")
        case .new, .streaming, .failed:
            return []
        }
    }

    /// The next history request, for the stale data timer.
    func requestNextPage() -> [Action] {
        guard state == .streaming else { return [] }
        let time = nowSeconds()
        if awaitingReply {
            // the request was never answered (a lost write or reply): ask again after a while
            if time - lastSentSeconds < Self.historyRetrySeconds { return [] }
            let first = pollFirst()
            markHistorySent(first)
            return [.note("retrying unanswered history request"), historyRequest(first)]
        }
        if historyRefused { return [] }
        if historyEnded {
            // caught up: poll for new records now and then instead of waiting for a live page that may never come
            if time - historyEndedSeconds < Self.historyRetrySeconds { return [] }
            historyEnded = false
            let first = pollFirst()
            markHistorySent(first)
            return [.note("polling for new history"), historyRequest(first)]
        }
        let first = pollFirst()
        if first == lastRequestedFirst && time - lastSentSeconds < Self.historyRetrySeconds { return [] }
        let note = first == lastRequestedFirst ? "retrying lost history response" : "requesting next page"
        markHistorySent(first)
        return [.note(note), historyRequest(first)]
    }

    // MARK: frames

    /// The next complete frame in the buffer, tried with the frame cipher and then in plain.
    private func extractFrame() -> (SibionicsGs1ProProtocol.Message, SibionicsGs3Protocol.FrameCipher)? {
        guard !buffer.isEmpty else { return nil }
        // a stream cipher: the decrypted start of the buffer is right as soon as the frame is complete
        if let decrypted = SibionicsGs3Protocol.applyCipher(.registeredV3, mac: mac, input: buffer),
           let length = Self.frameLength(decrypted) {
            buffer.removeFirst(length)
            return (SibionicsGs1ProProtocol.parse(Array(decrypted.prefix(length))), .registeredV3)
        }
        if let length = Self.frameLength(buffer) {
            let plain = Array(buffer.prefix(length))
            buffer.removeFirst(length)
            return (SibionicsGs1ProProtocol.parse(plain), .plain)
        }
        return nil
    }

    private static func frameLength(_ bytes: [UInt8]) -> Int? {
        guard let first = bytes.first, first >= 2, bytes.count > Int(first) else { return nil }
        let length = Int(first) + 1
        return SibionicsGs3Protocol.isValidFrame(Array(bytes.prefix(length))) ? length : nil
    }

    // MARK: states

    private func handle(_ message: SibionicsGs1ProProtocol.Message, cipherUsed: SibionicsGs3Protocol.FrameCipher) -> [Action] {
        if case .unparsed = message {
            return [.note("unparsed frame \(message)")]
        }
        switch state {
        case .auth: return onAuthReply(message, cipherUsed: cipherUsed)
        case .clock: return onClockReply(message)
        case .activate: return onActivationReply(message)
        case .streaming: return onStreaming(message)
        case .new, .failed: return [.note("frame in \(state.rawValue) ignored")]
        }
    }

    private func onAuthReply(_ message: SibionicsGs1ProProtocol.Message, cipherUsed: SibionicsGs3Protocol.FrameCipher) -> [Action] {
        guard case let .acknowledgement(replyType, result, argument) = message, replyType == SibionicsGs1ProProtocol.replyAuth else {
            return [.note("ignoring non-auth frame during AUTH: \(message)")]
        }
        guard result == 1 else {
            return advanceAuthAttempt("auth refused result=\(result) arg=\(argument)")
        }
        // the cipher that carried the accepted reply: a late reply to the encrypted attempt, arriving after the plain one
        // was sent, must not leave the rest of the session speaking plain to a sensor that does not
        cipher = cipherUsed
        state = .clock
        clockAttempts = 1
        return [.note("authenticated (cipher=\(cipher.rawValue))"), clockRequest()]
    }

    private func onClockReply(_ message: SibionicsGs1ProProtocol.Message) -> [Action] {
        guard case let .sysInfo(subtype, payload) = message, subtype == SibionicsGs1ProProtocol.sysInfoClock else {
            return [.note("ignoring non-clock frame during CLOCK")]
        }
        guard let clock = SibionicsGs1ProProtocol.parseClock(payload) else {
            return enterStreaming("clock reply without activation time, read only")
        }
        let clockNote = Action.note("clock activation=\(clock.activationTimeSeconds) current=\(clock.currentTimeSeconds) last=\(clock.lastTimeSeconds) lastIndex=\(clock.lastIndex) startover=\(clock.startover)")
        let activation = clock.activationTimeSeconds
        if activation > 0 {
            activationSeconds = activation
        }
        if activation != 0 {
            return [clockNote] + enterStreaming("already activated (activation=\(activation))")
        }
        guard let sensitivityCode else {
            return [clockNote, .withheld(.noSensitivityCode)]
                + enterStreaming("factory-new sensor but no sensitivity code; not activating")
        }
        guard identityVerified else {
            return [clockNote, .withheld(.unverifiedIdentity)]
                + enterStreaming("factory-new sensor but identity unverified; activation withheld")
        }
        state = .activate
        sentActivationSeconds = nowSeconds()
        let bindIn = SibionicsGs1ProProtocol.buildBindIn(
            unixSeconds: sentActivationSeconds, userIDBytes: userIDBytes, sensitivityCode: sensitivityCode
        )
        return [clockNote, .note("factory-new sensor; activating with sensitivity code"), send("bindin-single", bindIn, sensitive: true)]
    }

    private func onActivationReply(_ message: SibionicsGs1ProProtocol.Message) -> [Action] {
        guard case let .activation(replyType, result, argument, time) = message, replyType == SibionicsGs1ProProtocol.replyActivation else {
            return [.note("ignoring \(message) during ACTIVATE")]
        }
        guard result == 1 else {
            return fail(.activationRejected, "activation rejected result=\(result) arg=\(argument)")
        }
        activationSeconds = time > 0 ? time : sentActivationSeconds
        return enterStreaming("activated time=\(time) sent=\(sentActivationSeconds)")
    }

    private func onStreaming(_ message: SibionicsGs1ProProtocol.Message) -> [Action] {
        switch message {
        case let .page(page):
            return onPage(page)
        case let .acknowledgement(replyType, result, argument):
            return onHistoryAcknowledgement(replyType: replyType, result: result, argument: argument)
        case let .sysInfo(subtype, payload):
            guard subtype == SibionicsGs1ProProtocol.sysInfoClock, activationSeconds <= 0 else {
                return [.note("streaming: \(message)")]
            }
            // a late clock reply gives the start time; activation only happens from the clock state
            guard let clock = SibionicsGs1ProProtocol.parseClock(payload), clock.activationTimeSeconds > 0 else {
                return [.note("late clock reply without activation time")]
            }
            activationSeconds = clock.activationTimeSeconds
            return [.note("late clock reply, activation=\(clock.activationTimeSeconds)")]
        case .activation, .unparsed:
            return [.note("streaming: \(message)")]
        }
    }

    private func onPage(_ page: SibionicsGs1ProProtocol.Page) -> [Action] {
        var actions: [Action] = [.page(page)]
        guard !page.records.isEmpty else {
            if page.isHistoryPage {
                // nothing more: poll again after a while instead of asking in a loop
                awaitingReply = false
                historyEnded = true
                historyEndedSeconds = nowSeconds()
            }
            return actions
        }
        for record in page.records {
            receivedAboveCursor.insert(record.index)
        }
        while receivedAboveCursor.remove(cursor + 1) != nil {
            cursor += 1
        }
        let current = cursor
        receivedAboveCursor = receivedAboveCursor.filter { $0 > current }
        sensorLastIndex = max(sensorLastIndex, page.sensorLastIndex)

        // live pages only move the cursor; a history request is answered by one or more 0x39 pages and is complete when the
        // asked number of records arrived, the newest one was seen or the cursor reached the end
        guard page.isHistoryPage, awaitingReply else { return actions }
        recordsReceivedForRequest += page.records.count
        let complete = recordsReceivedForRequest >= SibionicsGs1ProProtocol.historyCount
            || page.records.contains { $0.ageRecords == 0 }
            || cursor >= sensorLastIndex
        guard complete else { return actions }
        awaitingReply = false
        if cursor < sensorLastIndex && cursor > cursorAtRequest {
            let first = nextFirst()
            markHistorySent(first)
            actions.append(.note("history request complete; requesting next from \(first)"))
            actions.append(historyRequest(first))
        } else {
            // caught up, or the answer brought nothing new: ask again after a while
            historyEnded = true
            historyEndedSeconds = nowSeconds()
        }
        return actions
    }

    private func onHistoryAcknowledgement(replyType: Int, result: UInt8, argument: UInt8) -> [Action] {
        guard replyType == SibionicsGs1ProProtocol.replyHistory else {
            return [.note("ack replyType=\(String(format: "0x%04X", replyType)) result=\(result)")]
        }
        if result == 1 {
            // only "accepted": the pages that follow complete the request
            return [.note("history ack accepted arg=\(argument)")]
        }
        if result == 0 && argument == SibionicsGs1ProProtocol.historyErrorStartAhead {
            // asked for a record the sensor does not have yet: remember where it ends and poll again later
            awaitingReply = false
            let asked = lastRequestedFirst ?? pollFirst()
            sensorLastIndex = max(cursor, asked - 1)
            historyEnded = true
            historyEndedSeconds = nowSeconds()
            return [.note("history ack refused, start \(asked) is ahead; will poll again")]
        }
        awaitingReply = false
        historyEnded = true
        historyRefused = true
        historyEndedSeconds = nowSeconds()
        return [.note("history ack refused result=\(result) arg=\(argument)")]
    }

    // MARK: helpers

    private func enterStreaming(_ note: String) -> [Action] {
        state = .streaming
        let first = pollFirst()
        markHistorySent(first)
        // subtypes 14 and 18 report serial numbers, for the trace file
        return [
            .note(note),
            historyRequest(first),
            send("sysinfo-14", SibionicsGs1ProProtocol.buildSysInfo(SibionicsGs1ProProtocol.sysInfoSerialNumber)),
            send("sysinfo-18", SibionicsGs1ProProtocol.buildSysInfo(SibionicsGs1ProProtocol.sysInfoExam))
        ]
    }

    private func nextFirst() -> Int {
        cursor <= 0 ? 0 : min(cursor + 1, 0xFFFF)
    }

    /// The first record of a new request. Never beyond what the sensor holds (it refuses that): the last record is asked for
    /// again when there is nothing newer.
    private func pollFirst() -> Int {
        if cursor <= 0 { return 0 }
        return cursor < sensorLastIndex ? nextFirst() : cursor
    }

    private func markHistorySent(_ first: Int) {
        lastRequestedFirst = first
        awaitingReply = true
        recordsReceivedForRequest = 0
        cursorAtRequest = cursor
        lastSentSeconds = nowSeconds()
    }

    private func historyRequest(_ first: Int) -> Action {
        send("history first=\(first)", SibionicsGs1ProProtocol.buildHistoryRequest(first: first))
    }

    private func clockRequest() -> Action {
        send("clock-query", SibionicsGs1ProProtocol.buildSysInfo(SibionicsGs1ProProtocol.sysInfoClock))
    }

    private func authAttemptNote() -> Action {
        let attempt = attempts[authAttempt]
        return .note("auth attempt \(attempt.label) cipher=\(attempt.cipher.rawValue)")
    }

    private func authRequest() -> Action {
        let attempt = attempts[authAttempt]
        cipher = attempt.cipher
        let frame = SibionicsGs1ProProtocol.buildAuth(mac: mac, userIDBytes: userIDBytes, sessionKey: attempt.key)
        return send("auth", frame, sensitive: true)
    }

    private func advanceAuthAttempt(_ reason: String) -> [Action] {
        buffer.removeAll()
        guard authAttempt + 1 < attempts.count else {
            return fail(.authRejected, "\(reason) (all \(attempts.count) auth candidates exhausted)")
        }
        authAttempt += 1
        let attempt = attempts[authAttempt]
        return [.note("\(reason); trying auth candidate \(attempt.label) cipher=\(attempt.cipher.rawValue)"), authRequest()]
    }

    private func send(_ label: String, _ plain: [UInt8], sensitive: Bool = false) -> Action {
        sendCount += 1
        let wire = SibionicsGs3Protocol.applyCipher(cipher, mac: mac, input: plain) ?? plain
        return .send(Request(label: label, plain: plain, wire: wire, sensitive: sensitive))
    }

    private func fail(_ failure: Failure, _ reason: String) -> [Action] {
        state = .failed
        buffer.removeAll()
        return [.failed(failure, reason)]
    }

    private func nowSeconds() -> Int64 {
        Int64(now().timeIntervalSince1970)
    }
}

// MARK: - page processing

/// What has to survive an app restart to go on where the sensor was left.
struct SibionicsGs1ProProgress: Codable, Equatable {
    /// Every record up to this index was handed to xDrip (or had no value): the next link asks from here.
    var watermark = 0
    var anchorIndex: Int?
    var anchorDelta: Int?
    var pendingRevisions: [SibionicsGs3StoragePolicy.Decision] = []
    /// How far the record times are moved back because the sensor's clock is ahead of the phone's.
    var shiftMilliseconds: Int64?
    /// The newest reading handed to xDrip.
    var latestIndex = -1
    var latestReadingMilliseconds: Int64 = 0
    var latestMgdl: Double?
}

/// Turns a glucose page into readings with times.
///
/// A record's time is the sensor's activation time plus one minute per index, as in the reference. The reference keeps times
/// up to two hours ahead of the phone; xDrip4iOS takes the newest reading as the current one, so when the sensor's clock is
/// ahead of the phone's, all times are moved back until its newest record is not ahead of the page's arrival. The move only
/// changes when it has to grow, or when it is more than a record too large (the phone's clock was corrected), so the minutes
/// stay evenly spaced. A phone clock that went back would date new minutes before the stored ones: such a page is not used,
/// and the records are asked for again once it can be.
final class SibionicsGs1ProPageProcessor {

    struct Outcome: Equatable {
        /// What xDrip gets: the new and the corrected values that have a value.
        var readings: [SibionicsGs3Reading] = []
        /// The page was not used because the phone clock went back.
        var held = false
        /// How far the record times were moved back, 0 when the sensor's clock is not ahead.
        var shiftMilliseconds: Int64 = 0
    }

    static let recordMilliseconds: Int64 = 60_000

    private(set) var progress: SibionicsGs1ProProgress
    private let policy: SibionicsGs3StoragePolicy

    init(progress: SibionicsGs1ProProgress) {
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
    ///   - activationSeconds: the sensor's activation time, from its clock. Without it nothing is stored.
    ///   - arrival: milliseconds since 1970 of the page's arrival.
    func process(_ page: SibionicsGs1ProProtocol.Page, activationSeconds: Int64, arrival: Int64) -> Outcome {
        var outcome = Outcome()
        guard activationSeconds > 0, !page.records.isEmpty else { return outcome }
        let anchor = activationSeconds * 1000
        let ahead = anchor + Int64(page.sensorLastIndex) * Self.recordMilliseconds - arrival
        var shift = progress.shiftMilliseconds ?? 0
        if ahead > shift || shift - ahead > Self.recordMilliseconds {
            shift = max(0, ahead)
        }
        outcome.shiftMilliseconds = shift
        func time(_ index: Int) -> Int64 {
            anchor + Int64(index) * Self.recordMilliseconds - shift
        }
        let latestIndex = progress.latestIndex
        let latestTime = progress.latestReadingMilliseconds
        if page.records.contains(where: { $0.index > latestIndex && time($0.index) <= latestTime }) {
            outcome.held = true
            return outcome
        }

        let evaluation = policy.evaluate(page.records)
        let decided = Set(evaluation.decisions.map(\.index))
        let decisions = evaluation.decisions + policy.pendingRevisionDecisions().filter { !decided.contains($0.index) }
        for decision in decisions.sorted(by: { $0.index < $1.index }) {
            guard let mgdl = decision.autoMgdl else { continue }
            let sample = time(decision.index)
            outcome.readings.append(SibionicsGs3Reading(
                index: decision.index,
                sampleMilliseconds: sample,
                autoMgdl: mgdl,
                rawMgdl: decision.rawMgdl,
                temperature: decision.temperature,
                trend: .notDetermined
            ))
            if decision.index >= progress.latestIndex {
                progress.latestIndex = decision.index
                progress.latestReadingMilliseconds = sample
                progress.latestMgdl = mgdl
            }
        }
        policy.commitStored(decisions)
        progress.shiftMilliseconds = shift > 0 ? shift : nil
        persistPolicy()
        return outcome
    }

    /// The watermark, the correction at it and the pending revisions, as they are kept for the next start.
    private func persistPolicy() {
        let pending = policy.pendingRevisionDecisions()
        let anchor = policy.persistableAnchor()
        progress.watermark = policy.watermark
        progress.anchorIndex = anchor?.index
        progress.anchorDelta = anchor?.delta
        progress.pendingRevisions = pending
    }
}

// MARK: - state, problems and timing

/// Why the link does not give readings, shown on the device screen.
enum SibionicsGs1ProLinkProblem: String, Codable {
    case linkLost
    case timedOut
    case notAGs1Pro
    case identityUnavailable
    case authRejected
    case noClock
    case activationRejected
    case needsLabel
    case labelMismatch
    case noData
    case clockRollback
}

/// What is known about one sensor (one Bluetooth peripheral).
struct SibionicsGs1ProDeviceState: Codable, Equatable {
    var advertisedName: String?
    /// The protocol identity MAC, from 2A25 or the advertisement.
    var identity: [UInt8]?
    /// Device Information 2A25 and 2A24 as text.
    var serialNumber: String?
    var model: String?
    /// The random id that the authentication and the activation send, made once per sensor.
    var userID: String?
    /// The scanned package label.
    var label: SibionicsGs1ProLabel?
    var activationSeconds: Int64?
    /// The sensor start that xDrip was told about.
    var sensorStartDate: Date?
    var progress = SibionicsGs1ProProgress()
    var batteryPercentage: Int?
    var lastConnectDate: Date?
    var problem: SibionicsGs1ProLinkProblem?
    var problemDate: Date?

    var lastReadingDate: Date? {
        progress.latestReadingMilliseconds > 0
            ? Date(timeIntervalSince1970: Double(progress.latestReadingMilliseconds) / 1000)
            : nil
    }

    /// The activation time as a date, once the sensor's clock was read.
    var activationDate: Date? {
        activationSeconds.map { Date(timeIntervalSince1970: TimeInterval($0)) }
    }
}

enum SibionicsGs1ProDeviceStore {
    private static let keyPrefix = "sibionicsgs1pro.deviceState."
    private static let lock = NSLock()

    static func load(address: String) -> SibionicsGs1ProDeviceState {
        lock.lock()
        defer { lock.unlock() }
        return loadUnlocked(address: address)
    }

    @discardableResult
    static func update(address: String, _ change: (inout SibionicsGs1ProDeviceState) -> Void) -> SibionicsGs1ProDeviceState {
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

    private static func loadUnlocked(address: String) -> SibionicsGs1ProDeviceState {
        guard let data = UserDefaults.standard.data(forKey: keyPrefix + address),
              let state = try? JSONDecoder().decode(SibionicsGs1ProDeviceState.self, from: data) else {
            return SibionicsGs1ProDeviceState()
        }
        return state
    }
}

enum SibionicsGs1ProConstants {
    static let displayName = "Sibionics GS1 Pro"
    /// The reference's official and expected end.
    static let ratedLifetimeDays = 14

    static let discoveryDeadline: TimeInterval = 15
    static let informationReadDeadline: TimeInterval = 4
    static let subscribeDeadline: TimeInterval = 15
    static let authStepDeadline: TimeInterval = 5
    static let handshakeStepDeadline: TimeInterval = 15
    static let staleDataCheck: TimeInterval = 90
    static let livePageGap: TimeInterval = 75
    static let staleDataDisconnect: TimeInterval = 180
    static let linkWatchdog: TimeInterval = 180
    static let deliveryDebounce: TimeInterval = 1
    static let deliveryBatchLimit = 200
    /// A reading this young or younger is live, an older one is history.
    static let liveFreshness: TimeInterval = 120
}

enum SibionicsGs1ProPolicy {

    /// The model number (2A24) of a GS1 Pro, `GS1p-...` or `GS1H...`.
    static func isGs1ProModel(_ model: String) -> Bool {
        let model = model.uppercased()
        return model.hasPrefix("GS1P") || model.hasPrefix("GS1H")
    }

    /// Whether readings may be stored and a factory new sensor activated. The reference also accepts 2A25 being the
    /// Bluetooth address reversed, which iOS does not give; so a scanned label has to match the name the sensor advertises
    /// (or its serial number), and without a label the sensor the person picked is taken.
    static func isIdentityVerified(label: SibionicsGs1ProLabel?, advertisedName: String?, serialNumber: String?) -> Bool {
        guard let label else { return true }
        if label.matches(advertisedName: advertisedName) { return true }
        guard let serialNumber else { return false }
        return SibionicsGs1ProLabel.normalized(serialNumber) == SibionicsGs1ProLabel.normalized(label.serial)
    }
}
