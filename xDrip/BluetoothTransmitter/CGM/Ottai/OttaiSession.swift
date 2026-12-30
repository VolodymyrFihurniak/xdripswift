//
//  OttaiSession.swift
//  xdrip
//
//  The session logic of the Ottai / Syai driver that can be tested without a radio, ported from
//  JugglucoNG `drivers/ottai/OttaiBleManager.kt` (GPL-3.0, see THIRD_PARTY_NOTICES.md): the timing
//  helpers, the stream clock that dates a record by its counter, the continuity gate, the whole
//  path a decoded frame takes before a reading may be published (`OttaiPipeline`), the history
//  request window and its chunk chain. The connection itself is `CGMOttaiTransmitter`.
//
//  The helpers and the pipeline were run against the unchanged Kotlin code on the JVM (a harness
//  holding verbatim copies of the Kotlin functions, with the Android calls replaced); the vectors in
//  `OttaiSessionTests` are its output.
//
//  Deliberately not ported (see docs/ottai.md): the Room backfill diff, the history hole ledger that
//  survives restarts, the provisional start taken from the cgm-info window, the activation
//  negotiation and the native mirror. A history window that the sensor does not deliver after its
//  retries is given up, not remembered.
//
//  Never compiled here and never tried on a real sensor.
//

import Foundation

// MARK: - Timing helpers

/// JugglucoNG `OttaiBleManager` companion helpers.
enum OttaiTiming {

    static let recordIntervalMs: Int64 = 60_000
    static let currentSampleFreshMs: Int64 = 120_000
    static let currentSampleFloorGraceMs: Int64 = recordIntervalMs
    static let maxReasonableDataNoAhead = 120
    static let maxLiveGapRecords = 240
    static let maxConsecutiveCeilingFullDrops = 3
    static let maxConsecutiveContinuityRejects = 3
    static let confirmedStartAgreementMs: Int64 = 2 * recordIntervalMs

    /// Only a decoded notification proves that notifications can replace the safety-net poll: at the
    /// wrong width the last record can be padding, whose zero current is not a sample.
    static func notifyHoldsPollDown(_ readings: [OttaiReading]) -> Bool {
        guard let last = readings.last else { return false }
        return last.valid && last.record.rawCurrent > 0
    }

    static func isFreshLiveSample(receivedAtMs: Int64, sampleMs: Int64) -> Bool {
        return receivedAtMs > 0 && sampleMs > 0 &&
            abs(receivedAtMs - sampleMs) <= currentSampleFreshMs + currentSampleFloorGraceMs
    }

    /// The latest stream start a live record allows: it cannot be measured after it arrived.
    static func arrivalBoundStartMs(dataNo: Int, receivedAtMs: Int64) -> Int64 {
        return receivedAtMs - Int64(dataNo) * recordIntervalMs
    }

    /// A live record's time from a confirmed stream start, capped at its arrival.
    static func anchoredLiveSampleMs(startMs: Int64, dataNo: Int, receivedAtMs: Int64) -> Int64 {
        return min(startMs + Int64(dataNo) * recordIntervalMs, receivedAtMs)
    }

    /// Whether a live record's monitor time (activation plus runtime) may anchor the stream.
    static func isUsableLiveMonitorTime(monitorMs: Int64, receivedAtMs: Int64) -> Bool {
        return monitorMs > 0 && monitorMs <= receivedAtMs && receivedAtMs - monitorMs <= currentSampleFreshMs
    }

    /// Whether the one-shot live read after a history payload is worth its round trip.
    static func shouldReadLiveAfterHistory(receivedAtMs: Int64, lastLiveFrameAtMs: Int64) -> Bool {
        if lastLiveFrameAtMs <= 0 { return true }
        let since = receivedAtMs - lastLiveFrameAtMs
        return since < 0 || since >= recordIntervalMs
    }

    /// Two records or 135 s behind the previous evaluated sample.
    static func isAdjacentSample(previousDataNo: Int, previousSampleMs: Int64, dataNo: Int, sampleMs: Int64) -> Bool {
        if previousDataNo < 0 { return false }
        let gap = dataNo - previousDataNo
        if gap >= 1 && gap <= 2 { return true }
        if previousSampleMs <= 0 || sampleMs <= previousSampleMs { return false }
        let delta = sampleMs - previousSampleMs
        return delta >= 1 && delta <= 2 * recordIntervalMs + 15_000
    }

    static func isPersistedDataNoAheadOfLive(previousDataNo: Int, liveDataNo: Int) -> Bool {
        return previousDataNo >= 0 && liveDataNo >= 0 && previousDataNo > liveDataNo + maxReasonableDataNoAhead
    }

    static func previousDataNoForHistory(previousDataNo: Int, liveDataNo: Int) -> Int {
        return isPersistedDataNoAheadOfLive(previousDataNo: previousDataNo, liveDataNo: liveDataNo) ? -1 : previousDataNo
    }

    /// The retry budget after a history frame for the in-flight chunk: refunded only when the frame
    /// goes further than every earlier frame of the chunk.
    static func historyRetriesAfterFrame(retries: Int, frameMaxDataNo: Int, chunkBestDataNo: Int) -> Int {
        return frameMaxDataNo > chunkBestDataNo ? 0 : retries
    }

    /// The records a live sample says are missing, or nil.
    static func liveGapRange(
        previousDataNo: Int, liveDataNo: Int, ceiling: Int = Int.max, maxRecords: Int = OttaiTiming.maxLiveGapRecords
    ) -> (start: Int, endExclusive: Int)? {
        if previousDataNo < 0 || liveDataNo <= 0 || liveDataNo > ceiling { return nil }
        let missing = liveDataNo - previousDataNo - 1
        if missing <= 0 || missing > maxRecords { return nil }
        return (previousDataNo + 1, liveDataNo)
    }

    /// Physical upper bound for a record's counter, from the authoritative start only.
    static func dataNoCeilingFor(authoritativeStartMs: Int64, nowMs: Int64, lastDataNo: Int, live: Bool) -> Int {
        if authoritativeStartMs > 0 && authoritativeStartMs < nowMs {
            let elapsed = min((nowMs - authoritativeStartMs) / recordIntervalMs, Int64(Int32.max / 2))
            return Int(elapsed) + maxReasonableDataNoAhead
        }
        if live { return Int.max }
        return lastDataNo > 0 ? lastDataNo + maxReasonableDataNoAhead : Int.max
    }

    /// A bound that rejected whole payloads this often is likelier wrong than the sensor.
    static func shouldDistrustCeiling(consecutiveFullDrops: Int) -> Bool {
        return consecutiveFullDrops >= maxConsecutiveCeilingFullDrops
    }
}

// MARK: - Arrival start correction

/// JugglucoNG `OttaiArrivalStartCorrection`: lowers a stream start seeded by a delayed live read once
/// two accepted frames arrive earlier than it predicts. Bounded to one record, never trusts repeated
/// counters.
struct OttaiArrivalStartCorrection: Equatable {

    static let maxPendingAgeMs: Int64 = 3 * OttaiTiming.recordIntervalMs
    static let maxCorrectedLagMs: Int64 = 2 * OttaiTiming.recordIntervalMs

    private var lowestStartMs: Int64 = 0
    private var latestArrivalStartMs: Int64 = 0
    private var pendingStartMs: Int64 = 0
    private var pendingDataNo = -1
    private var pendingReceivedAtMs: Int64 = 0

    /// The anchor was (re)seeded at `startMs`; `seedArrivalStartMs` is arrival minus dataNo records of
    /// the live frame it came from, 0 for anything else.
    mutating func onAnchorSeeded(startMs: Int64, seedArrivalStartMs: Int64) {
        lowestStartMs = startMs - OttaiTiming.recordIntervalMs
        latestArrivalStartMs = max(seedArrivalStartMs, 0)
        clearPending()
    }

    /// Offers an accepted live frame dated from `anchorStartMs`. Returns the start the anchor should
    /// move to, or 0 to leave it.
    mutating func onAcceptedLive(anchorStartMs: Int64, dataNo: Int, receivedAtMs: Int64, raisesArrivalStart: Bool = true) -> Int64 {
        if anchorStartMs <= 0 || dataNo < 0 || receivedAtMs <= 0 {
            clearPending()
            return 0
        }
        if latestArrivalStartMs > 0 && raisesArrivalStart {
            latestArrivalStartMs = max(latestArrivalStartMs, receivedAtMs - Int64(dataNo) * OttaiTiming.recordIntervalMs)
        }
        let startMs = OttaiTiming.arrivalBoundStartMs(dataNo: dataNo, receivedAtMs: receivedAtMs)
        if startMs >= anchorStartMs {
            clearPending()
            return 0
        }
        let age = receivedAtMs - pendingReceivedAtMs
        let agrees = pendingDataNo >= 0 && pendingDataNo < dataNo &&
            age >= 1 && age <= Self.maxPendingAgeMs &&
            abs(pendingStartMs - startMs) <= OttaiTiming.recordIntervalMs
        if !agrees {
            pendingStartMs = startMs
            pendingDataNo = dataNo
            pendingReceivedAtMs = receivedAtMs
            return 0
        }
        let agreed = max(pendingStartMs, startMs)
        clearPending()
        let floor = floorMs()
        return (floor > 0 && agreed >= floor) ? agreed : 0
    }

    /// The anchor just seeded may be late by `lateMs` more than one record: the correction may reach that far.
    mutating func allowFurther(_ lateMs: Int64) {
        if lowestStartMs > 0 { lowestStartMs -= max(lateMs, 0) }
    }

    /// The anchor just seeded at `startMs` came from a frame whose delivery may have stalled: its arrival
    /// bounds nothing.
    mutating func boundArrivalStart(_ startMs: Int64) {
        if latestArrivalStartMs > startMs { latestArrivalStartMs = startMs }
    }

    /// Lowest start a correction may still reach, or 0 when the anchor may not be corrected.
    func floorMs() -> Int64 {
        if lowestStartMs > 0 && latestArrivalStartMs > 0 {
            return max(lowestStartMs, latestArrivalStartMs - Self.maxCorrectedLagMs)
        }
        return 0
    }

    private mutating func clearPending() {
        pendingStartMs = 0
        pendingDataNo = -1
        pendingReceivedAtMs = 0
    }
}

// MARK: - phone clock steps

/// JugglucoNG `OttaiClockStep`: live dating trusts a stream anchor (start + dataNo minutes), and nothing
/// moved it when the wall clock jumped. After a step forward every live record was dated too old to be
/// current; after a step back reading marks sat in the future.
enum OttaiClockStep {

    /// Genuine frames are a minute apart; a missed one still lands inside this.
    static let maxPendingAgeMs: Int64 = 3 * OttaiTiming.recordIntervalMs
    /// Network time keeps a drifting phone clock right in steps of seconds; a step is more.
    static let clockNudgeMs: Int64 = 30_000

    /// The mark a live sample arriving at `receivedAtMs` is compared against: a mark further past that
    /// arrival than a fresh sample can be is left over from before a step back and counts as none.
    static func markBaseline(receivedAtMs: Int64, markMs: Int64) -> Int64 {
        let leftOver = receivedAtMs > 0 && markMs > receivedAtMs &&
            !OttaiTiming.isFreshLiveSample(receivedAtMs: receivedAtMs, sampleMs: markMs)
        return leftOver ? 0 : markMs
    }
}

/// JugglucoNG `OttaiClockStep.Reanchor`: decides when the anchor has to move. A single record off the
/// anchor proves nothing (a corrupt counter looks the same), so two advancing records must imply the same
/// start; records delivered late in one burst look the same too, so the step must also show between the
/// wall clock and a clock that is never set. The anchor then moves by that step alone.
struct OttaiClockStepReanchor: Equatable {

    /// A live record off the anchor by the clock step `stepMs`, `confirmed` once two counters agree.
    /// `seedLagMs` of it is the lag of the record that set the anchor, not clock.
    struct Step: Equatable {
        let stepMs: Int64
        let confirmed: Bool
        let seedLagMs: Int64
    }

    private var pendingStartMs: Int64 = 0
    private var pendingDataNo = -1
    private var pendingReceivedAtMs: Int64 = 0
    /// Wall clock minus the other clock at which the anchor dates a record at its arrival, plus the
    /// network time nudges since; nil until an anchor is set.
    private var anchorClockOffsetMs: Int64?
    /// The offset at the last record seen on the anchor.
    private var lastOnAnchorOffsetMs: Int64 = 0
    /// How far before its arrival the anchor dated the record that set it.
    private var seedLagMs: Int64 = 0

    /// The anchor was just set or moved for a live record that arrived when the wall clock stood
    /// `clockOffsetMs` ahead of the other one, and dated it `lagMs` before its arrival.
    mutating func noteAnchorClock(_ clockOffsetMs: Int64, lagMs: Int64 = 0) {
        anchorClockOffsetMs = clockOffsetMs - lagMs
        lastOnAnchorOffsetMs = clockOffsetMs
        seedLagMs = lagMs
    }

    /// Offers a live record about to be dated from `anchorStartMs`. Returns the clock step it sits off the
    /// anchor by, or nil when it is on the anchor or off it without a step.
    mutating func offer(dataNo: Int, lastDataNo: Int, receivedAtMs: Int64, anchorStartMs: Int64, clockOffsetMs: Int64) -> Step? {
        // a record read again (the poll behind a notification, a stopped counter) says nothing new
        if anchorStartMs <= 0 || receivedAtMs <= 0 || dataNo < 0 || dataNo <= lastDataNo { return nil }
        let anchoredMs = anchorStartMs + Int64(dataNo) * OttaiTiming.recordIntervalMs
        if OttaiTiming.isFreshLiveSample(receivedAtMs: receivedAtMs, sampleMs: anchoredMs) {
            // follow network time nudges from record to record; a larger change is not one
            if let anchorOffset = anchorClockOffsetMs {
                let nudgeMs = clockOffsetMs - lastOnAnchorOffsetMs
                if abs(nudgeMs) <= OttaiClockStep.clockNudgeMs { anchorClockOffsetMs = anchorOffset + nudgeMs }
                lastOnAnchorOffsetMs = clockOffsetMs
            }
            clear()
            return nil
        }
        let impliedStartMs = OttaiTiming.arrivalBoundStartMs(dataNo: dataNo, receivedAtMs: receivedAtMs)
        let stepMs = anchorClockOffsetMs.map { clockOffsetMs - $0 }
        // a seed delivered late alone moves no clock
        let stepped = stepMs.map { abs($0 - seedLagMs) > OttaiClockStep.clockNudgeMs } ?? false
        let age = receivedAtMs - pendingReceivedAtMs
        let agrees = stepped && pendingDataNo >= 0 && pendingDataNo < dataNo &&
            age >= 1 && age <= OttaiClockStep.maxPendingAgeMs &&
            abs(impliedStartMs - pendingStartMs) <= OttaiTiming.recordIntervalMs
        // a confirming record stays the candidate too: refused, its move is dropped and the next one confirms
        pendingStartMs = impliedStartMs
        pendingDataNo = dataNo
        pendingReceivedAtMs = receivedAtMs
        guard stepped, let step = stepMs else { return nil }
        return Step(stepMs: step, confirmed: agrees, seedLagMs: seedLagMs)
    }

    mutating func clear() {
        pendingStartMs = 0
        pendingDataNo = -1
        pendingReceivedAtMs = 0
    }
}

// MARK: - stale session key

/// Glucy `OttaiLiveSessionKeyMonitor` (bf5738a38). The sensor holds one AES session key per link, and another app
/// signing in to it (the maker's app on the same phone) replaces the key while the link stays up. Frames then decrypt
/// to random counters: no readings, and no reason to distrust the counter ceiling. A jump is held until the next
/// counter agrees with it; three that agree with nothing mean the key is stale.
struct OttaiSessionKeyMonitor: Equatable {

    enum Verdict: Equatable {
        case coherent
        case incoherent
        case staleSessionKey
    }

    static let maxBackwardJitter = 15
    static let staleKeyFrames = 3
    private static let maxOfflineMinutes: Int64 = 65_535

    private var anchorDataNo = -1
    private var anchorAtMs: Int64 = 0
    private var pendingDataNo = -1
    private var pendingAtMs: Int64 = 0
    private var incoherentStreak = 0

    /// Forgets the stream: a new link has a new key.
    mutating func reset() {
        self = OttaiSessionKeyMonitor()
    }

    mutating func observe(latestDataNo: Int, nowMs: Int64, knownAcceptedDataNo: Int = -1, knownAcceptedAtMs: Int64 = 0) -> Verdict {
        let referenceDataNo = anchorDataNo >= 0 ? anchorDataNo : knownAcceptedDataNo
        let referenceAtMs = anchorDataNo >= 0 ? anchorAtMs : knownAcceptedAtMs
        if referenceDataNo < 0 || Self.isPlausibleStep(
            from: referenceDataNo, at: referenceAtMs, to: latestDataNo, at: nowMs, minDelta: -Self.maxBackwardJitter) {
            return accept(latestDataNo, atMs: nowMs)
        }
        // a poll re-reading the same buffer neither corroborates it nor counts again
        if pendingDataNo >= 0 && latestDataNo == pendingDataNo { return .incoherent }
        // a counter that really jumped goes on cleanly from there; a wrong key scatters
        if pendingDataNo >= 0 && Self.isPlausibleStep(from: pendingDataNo, at: pendingAtMs, to: latestDataNo, at: nowMs, minDelta: 1) {
            return accept(latestDataNo, atMs: nowMs)
        }
        pendingDataNo = latestDataNo
        pendingAtMs = nowMs
        incoherentStreak += 1
        return incoherentStreak >= Self.staleKeyFrames ? .staleSessionKey : .incoherent
    }

    private mutating func accept(_ dataNo: Int, atMs: Int64) -> Verdict {
        anchorDataNo = dataNo
        anchorAtMs = atMs
        pendingDataNo = -1
        pendingAtMs = 0
        incoherentStreak = 0
        return .coherent
    }

    /// Forward by no more than a few records, or by the minutes that passed.
    private static func isPlausibleStep(from previous: Int, at previousMs: Int64, to current: Int, at nowMs: Int64, minDelta: Int) -> Bool {
        let delta = current - previous
        if delta < minDelta { return false }
        if delta <= OttaiTiming.maxReasonableDataNoAhead { return true }
        if previousMs <= 0 || nowMs <= previousMs { return false }
        let minutes = (nowMs - previousMs) / OttaiTiming.recordIntervalMs
        if minutes < 1 || minutes > maxOfflineMinutes { return false }
        return abs(delta - Int(minutes)) <= OttaiTiming.maxReasonableDataNoAhead
    }

    /// Whether two ceiling-dropped frames in a row point at one counter region: a stale start time drops N, N+1,
    /// N+2, a wrong key drops values all over 0...65535, which must not switch the ceiling off.
    static func isCoherentCeilingDrop(previousDataNo: Int, currentDataNo: Int, live: Bool) -> Bool {
        if previousDataNo < 0 { return true }
        let delta = currentDataNo - previousDataNo
        let ahead = OttaiTiming.maxReasonableDataNoAhead
        return live ? (0 ... ahead).contains(delta) : (-ahead ... ahead).contains(delta)
    }

    /// The pause before signing in again after the nth stale key in a row.
    static func reconnectDelayMs(attempt: Int) -> Int64 {
        switch attempt {
        case ...1: return 2_000
        case 2: return 30_000
        case 3: return 120_000
        default: return 300_000
        }
    }
}

// MARK: - Small least-recently-used map

/// A `LinkedHashMap(accessOrder = true)` of at most `capacity` entries: reading or writing a key makes
/// it the newest, and the oldest is dropped when the map outgrows its capacity.
struct OttaiLruMap<Value> {

    let capacity: Int
    private var order: [Int] = []
    private var storage: [Int: Value] = [:]

    init(capacity: Int = 64) {
        self.capacity = capacity
    }

    var count: Int { return storage.count }

    mutating func get(_ key: Int) -> Value? {
        guard let value = storage[key] else { return nil }
        touch(key)
        return value
    }

    mutating func put(_ key: Int, _ value: Value) {
        storage[key] = value
        touch(key)
        if storage.count > capacity, let eldest = order.first {
            order.removeFirst()
            storage.removeValue(forKey: eldest)
        }
    }

    @discardableResult
    mutating func remove(_ key: Int) -> Value? {
        if let index = order.firstIndex(of: key) { order.remove(at: index) }
        return storage.removeValue(forKey: key)
    }

    mutating func removeAll() {
        order.removeAll()
        storage.removeAll()
    }

    /// Whether any entry matches; looking does not count as use.
    func contains(where predicate: (Int, Value) -> Bool) -> Bool {
        return storage.contains { predicate($0.key, $0.value) }
    }

    private mutating func touch(_ key: Int) {
        if let index = order.firstIndex(of: key) { order.remove(at: index) }
        order.append(key)
    }
}

// MARK: - Reading pipeline

/// One reading that passed every gate.
struct OttaiEmitted: Equatable {
    let sampleMs: Int64
    /// mmol/L as a `Float` times 18, the arithmetic JugglucoNG uses for its mg/dL.
    let mgdl: Float
    let dataNo: Int
    let rawCurrent: Int
    let temperatureC: Double
    /// A live record whose time is within the freshness window of its arrival.
    let fresh: Bool
}

/// What the pipeline needs to keep across connections and restarts.
struct OttaiPersistedPipeline: Codable, Equatable {
    var lastDataNo = -1
    var streamStartMs: Int64 = 0
    var streamStartReliable = false
    /// The activation start the driver confirmed itself from two live anchors (0 = none yet).
    var confirmedActiveTimeMs: Int64 = 0
    var lastAcceptedDataNo = -1
    var lastAcceptedSampleMs: Int64 = 0
    var lastAcceptedMmol: Float = 0
    var lastAcceptedRawCurrent = 0
}

/// The frame as the width check sees it: the decrypted payload's length and the records it was cut into.
struct OttaiFrameCut: Equatable {
    let payloadLength: Int
    /// The 12 byte parser records of `OttaiParser.frameRecords`.
    let records: [[UInt8]]
}

/// What a live notification means for the safety-net poll.
enum OttaiNotifyPoll: Equatable {
    case unchanged
    /// It brought a sample: the poll stands down.
    case holdsDown
    /// Its sample was refused for the width: a polled read should show it soon.
    case askNow
}

/// What a decoded frame did.
struct OttaiFrameResult: Equatable {
    var emitted: [OttaiEmitted] = []
    /// A history frame decoded at the wrong record width: nothing of it may be used.
    var misframed = false
    /// Records dropped because their counter is past what the sensor can have reached.
    var dropped = 0
    /// The plausible records of the frame.
    var arrived: [Int] = []
    /// Of those, the ones that were stored or refused on their own merits.
    var settled: [Int] = []
    /// One line per record decision, for the trace and the tests: `A:` accepted, `R:` refused, `I:` invalid,
    /// `W:` cold and the record width is in doubt, `N:` no method, `S:` no time anchor.
    var trace: [String] = []
    var notifyPoll = OttaiNotifyPoll.unchanged
    /// The stream anchor was moved or replaced because the phone clock had left it.
    var anchorMoved = false
    /// Records history should send (again): a live record too late to be stored as current, and the ones
    /// that waited while the anchor was being checked.
    var refetch: Range<Int>?
}

/// JugglucoNG's path from a decoded frame to a publishable reading: the ceiling filter, the sample
/// time, the warm-up, the continuity gate and the bookkeeping of what was accepted or refused.
struct OttaiPipeline {

    var persisted: OttaiPersistedPipeline
    /// The activation start from the sensor material, or the one confirmed from the stream; 0 = unknown.
    var activeTimeMs: Int64

    // transient
    private(set) var streamNotifyPhaseKnown = false
    private var acceptedLiveSampleTimes = OttaiLruMap<Int64>(capacity: 64)
    private var pendingConfirmedStartMs: Int64 = 0
    private var pendingConfirmedDataNo = -1
    private var arrivalStartCorrection = OttaiArrivalStartCorrection()
    private(set) var lastLiveFrameAtMs: Int64 = 0
    private var recentlyRejected = OttaiLruMap<RejectedSample>(capacity: 64)
    private(set) var consecutiveContinuityRejects = 0
    private(set) var lastEvaluatedDataNo = -1
    private(set) var lastEvaluatedSampleMs: Int64 = 0
    private(set) var consecutiveCeilingFullDrops = 0
    private(set) var ceilingDistrusted = false
    private var lastCeilingDroppedDataNo = -1
    /// Temperatures of the records of frames shown to be cut at their width, live and history kept apart
    /// so that a long backfill never evicts the evidence for the next live notification.
    private var liveTemperatures = OttaiLruMap<Double>(capacity: 64)
    private var historyTemperatures = OttaiLruMap<Double>(capacity: 64)

    /// The frame being processed: the wall clock minus a clock that is never set; nil when unknown.
    private var clockOffsetMs: Int64?
    private var clockStepReanchor = OttaiClockStepReanchor()
    /// After a clock step moved the anchor: notifications still to agree with it and fresh live frames
    /// left before history is dated from it.
    private var laggedStepNotifiesLeft = 0
    private var laggedStepFramesLeft = 0
    private var probationNotifyAtMs: Int64 = 0
    /// Earliest possible start after a step, the delivery lag of the record that set the anchor taken off.
    private var stepFreshnessStartMs: Int64 = 0
    /// A reliable anchor kept across a restart, not yet seen to date a live record near its arrival. The
    /// phone clock may have been set meanwhile (JugglucoNG starts every session without an anchor).
    private var restoredAnchorUnverified = false
    private var restoredCheckStartMs: Int64 = 0
    private var restoredCheckDataNo = -1
    private var restoredCheckReceivedAtMs: Int64 = 0
    /// Records waiting for the anchor, to be asked for again.
    private var deferredForAnchor: Range<Int>?

    /// The anchor a clock step moved is still on probation.
    private var historyAwaitsArrivalCheck: Bool { return laggedStepNotifiesLeft > 0 }

    private struct RejectedSample {
        let rawCurrent: Int
        let mmol: Float
    }

    private struct NeighborSample {
        let dataNo: Int
        let mmol: Float
        let rawCurrent: Int
    }

    private static let mgdlPerMmol: Float = 18.0
    /// How far a lone record may be from a framed one for that to vouch for its width.
    private static let framedTemperatureMaxGap = 5
    /// Fresh live frames after which a step's probation lapses without its notifications.
    private static let clockStepProbationFrames = 10

    private struct ClockStepMove: Equatable {
        let dataNo: Int
        let sampleMs: Int64
        let clockOffsetMs: Int64
        let receivedAtMs: Int64
        let seedLagMs: Int64
    }

    /// What evaluating one record learned besides the reading.
    private struct RecordOutcome {
        var refused = false
        var stepHeld = false
        var anchorMoved = false
        var refetch: Range<Int>?
    }

    init(persisted: OttaiPersistedPipeline = OttaiPersistedPipeline(), activeTimeMs: Int64 = 0) {
        self.persisted = persisted
        self.activeTimeMs = activeTimeMs
        self.restoredAnchorUnverified = persisted.streamStartMs > 0 && persisted.streamStartReliable
    }

    var lastDataNo: Int { return persisted.lastDataNo }
    var streamStartMs: Int64 { return persisted.streamStartMs }
    var streamStartReliable: Bool { return persisted.streamStartReliable }

    /// JugglucoNG keeps the pipeline for the driver's lifetime; a new link only starts the ceiling's counts
    /// over (the anchors, the gate baseline and the framing evidence stay).
    mutating func beginSession() {
        consecutiveCeilingFullDrops = 0
        lastCeilingDroppedDataNo = -1
        lastLiveFrameAtMs = 0
    }

    private var effectiveActiveTimeMs: Int64 {
        if activeTimeMs > 0 { return activeTimeMs }
        if persisted.streamStartMs > 0 { return persisted.streamStartMs }
        return 0
    }

    // MARK: frame

    /// The part of JugglucoNG's `handleGlucosePayload` after the frame was decrypted and framed.
    /// `methodBlank` is true when the sensor material holds no expression.
    mutating func processFrame(
        _ readings: [OttaiReading], live: Bool, notify: Bool, receivedAtMs: Int64, nowMs: Int64, methodBlank: Bool = false,
        cut: OttaiFrameCut? = nil, clockOffsetMs: Int64? = nil
    ) -> OttaiFrameResult {
        var result = OttaiFrameResult()
        self.clockOffsetMs = clockOffsetMs
        if !live && OttaiOutputFilter.isMisframedFrame(readings) {
            result.misframed = true
            return result
        }
        let ceiling = dataNoCeiling(live: live, nowMs: nowMs)
        let plausible = ceiling == Int.max ? readings : readings.filter { $0.record.dataNo <= ceiling }
        result.dropped = readings.count - plausible.count
        // A slot read at the wrong width can decode cold. A cold record is believed only from a frame shown
        // to be cut at its width; until then it is neither stored nor settled.
        var widthDoubtful = result.dropped > 0
        if !widthDoubtful, let cut = cut { widthDoubtful = !framingShown(cut, live: live) }
        func refusedForWidth(_ reading: OttaiReading) -> Bool {
            return widthDoubtful && reading.record.temperatureC < OttaiOutputFilter.misframedCountedMinTemperatureC
        }
        // Nor does a refused notification stand in for the polled read that can show the width.
        if live && notify && OttaiTiming.notifyHoldsPollDown(plausible), let last = plausible.last {
            result.notifyPoll = refusedForWidth(last) ? .askNow : .holdsDown
        }
        noteCeilingOutcome(
            offered: readings.count, kept: plausible.count, ceiling: ceiling, frontDataNo: readings.first?.record.dataNo ?? -1, live: live)
        if live && !plausible.isEmpty { lastLiveFrameAtMs = receivedAtMs }
        for (index, reading) in plausible.enumerated() {
            if !reading.valid {
                result.trace.append("I:\(reading.record.dataNo)")
                // at a doubtful width a record can decode invalid for being cut wrong
                if !methodBlank && !widthDoubtful { result.settled.append(reading.record.dataNo) }
                continue
            }
            if methodBlank {
                result.trace.append("N:\(reading.record.dataNo)")
                continue
            }
            if refusedForWidth(reading) {
                result.trace.append("W:\(reading.record.dataNo)")
                continue
            }
            var outcome = RecordOutcome()
            let emitted = emitReading(
                reading, live: live, receivedAtMs: receivedAtMs, nowMs: nowMs, batch: plausible, batchIndex: index,
                liveNotify: live && notify, trace: &result.trace, outcome: &outcome
            )
            if let emitted = emitted {
                result.emitted.append(emitted)
                result.trace.append("A:\(emitted.dataNo):\(emitted.sampleMs)")
            }
            if emitted != nil || (outcome.refused && !widthDoubtful) { result.settled.append(reading.record.dataNo) }
            result.anchorMoved = result.anchorMoved || outcome.anchorMoved
            result.refetch = Self.hull(result.refetch, outcome.refetch)
            // a fresh record the anchor dates lets the ones that waited for it be asked for again
            if live && emitted?.fresh == true && !outcome.stepHeld && !historyAwaitsArrivalCheck && !restoredAnchorUnverified {
                result.refetch = Self.hull(result.refetch, deferredForAnchor)
                deferredForAnchor = nil
            }
        }
        result.arrived = plausible.map { $0.record.dataNo }
        return result
    }

    // MARK: record width

    /// JugglucoNG `framingShown`: whether the frame was cut at its real record width. The body holds one
    /// record and nothing else, or the frame reads as one slowly changing temperature, or its single record
    /// continues one of such a frame. All-zero slots are padding. The vendor gate count does not show it: a
    /// frame cut at the wrong width can pass three in four.
    private mutating func framingShown(_ cut: OttaiFrameCut, live: Bool) -> Bool {
        let slots = cut.records.compactMap(OttaiParser.parseRecord).filter { record in
            !record.recordBytes[4..<OttaiParser.parserRecordSize].allSatisfy { $0 == 0 }
        }
        let shown: Bool
        if slots.isEmpty || cut.payloadLength - OttaiParser.headerSize < OttaiParser.bleRecordSizeE12 {
            shown = true
        } else if slots.count == 1 {
            let only = slots[0]
            let continues = { (dataNo: Int, celsius: Double) -> Bool in
                let gap = abs(only.dataNo - dataNo)
                return gap >= 1 && gap <= Self.framedTemperatureMaxGap &&
                    OttaiOutputFilter.withinTemperatureStep(only.temperatureC, celsius, maxStepC: OttaiOutputFilter.maxTemperatureStepC)
            }
            shown = liveTemperatures.contains(where: continues) || historyTemperatures.contains(where: continues)
        } else {
            shown = OttaiOutputFilter.isTemperatureContinuous(slots)
        }
        if shown {
            for record in slots {
                if live {
                    liveTemperatures.put(record.dataNo, record.temperatureC)
                } else {
                    historyTemperatures.put(record.dataNo, record.temperatureC)
                }
            }
        }
        return shown
    }

    // MARK: ceiling

    private func dataNoCeiling(live: Bool, nowMs: Int64) -> Int {
        if ceilingDistrusted { return Int.max }
        return OttaiTiming.dataNoCeilingFor(
            authoritativeStartMs: activeTimeMs, nowMs: nowMs, lastDataNo: persisted.lastDataNo, live: live
        )
    }

    /// JugglucoNG `noteCeilingOutcome` with Glucy's rule: only drops that point at one counter region add up.
    private mutating func noteCeilingOutcome(offered: Int, kept: Int, ceiling: Int, frontDataNo: Int, live: Bool) {
        if offered <= 0 || ceiling == Int.max { return }
        if kept > 0 {
            consecutiveCeilingFullDrops = 0
            lastCeilingDroppedDataNo = -1
            return
        }
        let coherent = OttaiSessionKeyMonitor.isCoherentCeilingDrop(
            previousDataNo: lastCeilingDroppedDataNo, currentDataNo: frontDataNo, live: live)
        consecutiveCeilingFullDrops = coherent ? consecutiveCeilingFullDrops + 1 : 1
        lastCeilingDroppedDataNo = frontDataNo
        if !ceilingDistrusted && OttaiTiming.shouldDistrustCeiling(consecutiveFullDrops: consecutiveCeilingFullDrops) {
            ceilingDistrusted = true
        }
    }

    // MARK: one reading

    private mutating func emitReading(
        _ reading: OttaiReading, live: Bool, receivedAtMs: Int64, nowMs: Int64, batch: [OttaiReading], batchIndex: Int,
        liveNotify: Bool, trace: inout [String], outcome: inout RecordOutcome
    ) -> OttaiEmitted? {
        let dataNo = reading.record.dataNo
        let mmol = Float(reading.adjustGlucose)
        let mgdl = mmol * Self.mgdlPerMmol

        func refuse(_ reason: String) -> OttaiEmitted? {
            outcome.refused = true
            recentlyRejected.put(dataNo, RejectedSample(rawCurrent: reading.record.rawCurrent, mmol: mmol))
            trace.append("R:\(dataNo):\(reason)")
            return nil
        }

        if let reason = OttaiOutputFilter.hardRejectReason(reading.record, mmol: mmol) {
            return refuse("hard-\(reason)")
        }
        if mgdl <= 1 { return refuse("mgdl=\(mgdl)") }
        if let rejected = recentlyRejected.get(dataNo) {
            let sameRaw = rejected.rawCurrent == reading.record.rawCurrent
            let sameValue = abs(rejected.mmol - mmol) < 0.05
            if sameRaw || sameValue { return refuse("recent-rejected") }
        }
        repairAheadLastDataNoIfNeeded(acceptedDataNo: dataNo, live: live)
        let advancesDataNo = dataNo > persisted.lastDataNo
        var move: ClockStepMove?
        var sampleMs = resolveSampleTimeMs(
            reading, live: live, receivedAtMs: receivedAtMs, nowMs: nowMs, outcome: &outcome, move: &move
        )
        if sampleMs <= 0 {
            if !live && (restoredAnchorUnverified || historyAwaitsArrivalCheck) && !OttaiConstants.isWarmupRecord(dataNo) {
                deferredForAnchor = Self.hull(deferredForAnchor, dataNo..<(dataNo + 1))
            }
            trace.append("S:\(dataNo):no-anchor")
            return nil
        }
        if OttaiConstants.isWarmupRecord(dataNo) { return refuse("warmup") }
        if let reason = continuityRejectReason(reading, mmol: mmol, sampleMs: sampleMs, live: live, batch: batch, batchIndex: batchIndex) {
            consecutiveContinuityRejects += 1
            noteContinuityEvaluated(dataNo: dataNo, sampleMs: sampleMs)
            return refuse(reason)
        }
        // only a record that passed every gate moves the anchor
        if let move = move {
            moveAnchorByClockStep(move, nowMs: nowMs)
            outcome.anchorMoved = true
        }
        let notifyStartMs = OttaiTiming.arrivalBoundStartMs(dataNo: dataNo, receivedAtMs: receivedAtMs)
        // a notification that confirmed a step, or came during its probation, may have stalled: no phase
        if liveNotify && move == nil && !historyAwaitsArrivalCheck && advancesDataNo && !streamNotifyPhaseKnown &&
            notifyStartMs / OttaiTiming.recordIntervalMs == persisted.streamStartMs / OttaiTiming.recordIntervalMs {
            sampleMs = seedStreamTimeAnchor(dataNo: dataNo, sampleHintMs: receivedAtMs, reliable: true, receivedAtMs: receivedAtMs, nowMs: nowMs)
            streamNotifyPhaseKnown = true
        }
        if live {
            if let pinned = acceptedLiveSampleTimes.get(dataNo) {
                sampleMs = pinned
            } else {
                acceptedLiveSampleTimes.put(dataNo, sampleMs)
            }
        }
        // a late seed may date a record later than it was made: it must not pass as current
        let freshnessMs = stepFreshnessStartMs > 0
            ? min(sampleMs, stepFreshnessStartMs + Int64(dataNo) * OttaiTiming.recordIntervalMs) : sampleMs
        let fresh = live && OttaiTiming.isFreshLiveSample(receivedAtMs: receivedAtMs, sampleMs: freshnessMs)
        rememberAcceptedReading(reading, mmol: mmol, sampleMs: sampleMs)
        if live {
            correctStreamStartFromArrival(dataNo: dataNo, receivedAtMs: receivedAtMs)
            if advancesDataNo && fresh && historyAwaitsArrivalCheck {
                noteProbationFrame(liveNotify: liveNotify, arrivalStartMs: notifyStartMs, receivedAtMs: receivedAtMs)
            }
        }
        if advancesDataNo { noteSeenDataNo(dataNo) }
        // too late to be stored as current: history sends it, once the anchor can date it
        if live && advancesDataNo && !fresh && batchIndex == batch.count - 1 {
            if outcome.stepHeld || historyAwaitsArrivalCheck {
                deferredForAnchor = Self.hull(deferredForAnchor, dataNo..<(dataNo + 1))
            } else {
                outcome.refetch = dataNo..<(dataNo + 1)
            }
        }
        return OttaiEmitted(
            sampleMs: sampleMs, mgdl: mgdl, dataNo: dataNo, rawCurrent: reading.record.rawCurrent,
            temperatureC: reading.record.temperatureC, fresh: fresh
        )
    }

    // MARK: sample time

    private mutating func resolveSampleTimeMs(
        _ reading: OttaiReading, live: Bool, receivedAtMs: Int64, nowMs: Int64,
        outcome: inout RecordOutcome, move: inout ClockStepMove?
    ) -> Int64 {
        let dataNo = reading.record.dataNo
        if live, let pinned = acceptedLiveSampleTimes.get(dataNo) {
            return pinned
        }
        // history waits until live records have shown the restored anchor to be right
        if restoredAnchorUnverified {
            if !live || !checkRestoredAnchor(dataNo: dataNo, receivedAtMs: receivedAtMs, outcome: &outcome) { return 0 }
        }
        // after a phone clock step the anchor moves by the step once two counters agree
        if live && persisted.streamStartMs > 0 && persisted.streamStartReliable, let offset = clockOffsetMs {
            let anchored = persisted.streamStartMs + Int64(dataNo) * OttaiTiming.recordIntervalMs
            if let step = clockStepReanchor.offer(
                dataNo: dataNo, lastDataNo: persisted.lastDataNo, receivedAtMs: receivedAtMs,
                anchorStartMs: persisted.streamStartMs, clockOffsetMs: offset
            ) {
                if step.confirmed {
                    // moved by the step alone, a record delivered late keeps its own time
                    let sampleMs = anchored + step.stepMs
                    move = ClockStepMove(
                        dataNo: dataNo, sampleMs: sampleMs, clockOffsetMs: offset, receivedAtMs: receivedAtMs, seedLagMs: step.seedLagMs
                    )
                    return min(sampleMs, receivedAtMs)
                }
                outcome.stepHeld = true
                // stepped back, the record goes where the step puts it, not at its arrival
                if step.stepMs < 0 {
                    return min(anchored + step.stepMs - max(step.seedLagMs, 0), receivedAtMs)
                }
            }
        }
        if !live && historyAwaitsArrivalCheck { return 0 }
        if persisted.streamStartMs > 0 && (!live || persisted.streamStartReliable) {
            if live && activeTimeMs <= 0 {
                offerConfirmedActiveTime(
                    startMs: OttaiTiming.arrivalBoundStartMs(dataNo: dataNo, receivedAtMs: receivedAtMs), dataNo: dataNo, nowMs: nowMs
                )
            }
            let anchored = persisted.streamStartMs + Int64(dataNo) * OttaiTiming.recordIntervalMs
            if live && receivedAtMs > 0 && anchored > receivedAtMs {
                return OttaiTiming.anchoredLiveSampleMs(startMs: persisted.streamStartMs, dataNo: dataNo, receivedAtMs: receivedAtMs)
            }
            return anchored
        }
        if live && receivedAtMs > 0 && dataNo >= 0 {
            let monitor = reading.monitorTimeMs
            if OttaiTiming.isUsableLiveMonitorTime(monitorMs: monitor, receivedAtMs: receivedAtMs) {
                return seedStreamTimeAnchor(dataNo: dataNo, sampleHintMs: monitor, reliable: true, receivedAtMs: receivedAtMs, nowMs: nowMs)
            }
            return seedStreamTimeAnchor(dataNo: dataNo, sampleHintMs: receivedAtMs, reliable: true, receivedAtMs: receivedAtMs, nowMs: nowMs)
        }
        if reading.monitorTimeMs > 0 {
            return seedStreamTimeAnchor(dataNo: dataNo, sampleHintMs: reading.monitorTimeMs, reliable: false, receivedAtMs: 0, nowMs: nowMs)
        }
        let active = effectiveActiveTimeMs
        if active > 0 {
            return seedStreamTimeAnchor(
                dataNo: dataNo, sampleHintMs: active + Int64(reading.record.runtimeSec) * 1000, reliable: false, receivedAtMs: 0, nowMs: nowMs
            )
        }
        return reading.monitorTimeMs
    }

    /// `reliable` means the hint is an independent wall-clock or monitor time (a live read), so the start it
    /// implies is the true activation and may be committed once a second one agrees.
    private mutating func seedStreamTimeAnchor(
        dataNo: Int, sampleHintMs: Int64, reliable: Bool, receivedAtMs: Int64, nowMs: Int64
    ) -> Int64 {
        if dataNo < 0 || sampleHintMs <= 0 { return sampleHintMs }
        let start = sampleHintMs - Int64(dataNo) * OttaiTiming.recordIntervalMs
        if start > 0 {
            let old = persisted.streamStartMs
            if old > 0 && persisted.streamStartReliable && !reliable {
                return old + Int64(dataNo) * OttaiTiming.recordIntervalMs
            }
            if old == 0 { stepFreshnessStartMs = 0 }
            persisted.streamStartMs = start
            persisted.streamStartReliable = reliable
            arrivalStartCorrection.onAnchorSeeded(
                startMs: start,
                seedArrivalStartMs: receivedAtMs > 0 ? receivedAtMs - Int64(dataNo) * OttaiTiming.recordIntervalMs : 0
            )
            // a step before the next record would otherwise have no clock to be measured against
            if reliable && receivedAtMs > 0, let offset = clockOffsetMs {
                clockStepReanchor.noteAnchorClock(offset, lagMs: receivedAtMs - sampleHintMs)
            }
            // on a step's probation the anchor may carry a lag: each frame's arrival offers the start
            if reliable && !historyAwaitsArrivalCheck { offerConfirmedActiveTime(startMs: start, dataNo: dataNo, nowMs: nowMs) }
        }
        return sampleHintMs
    }

    private mutating func correctStreamStartFromArrival(dataNo: Int, receivedAtMs: Int64) {
        // on a step's probation a stalled delivery cannot be told from one on time, so none raises the bound
        let corrected = arrivalStartCorrection.onAcceptedLive(
            anchorStartMs: persisted.streamStartMs, dataNo: dataNo, receivedAtMs: receivedAtMs,
            raisesArrivalStart: !historyAwaitsArrivalCheck
        )
        if corrected <= 0 { return }
        persisted.streamStartMs = corrected
        stepFreshnessStartMs = 0
        if let offset = clockOffsetMs { clockStepReanchor.noteAnchorClock(offset) }
    }

    // MARK: clock steps

    /// Whether the anchor a restart brought back still dates live records near their arrival. Two
    /// advancing records, at least half a minute apart, that agree on another start show the clock has
    /// left it: it is dropped, and the record seeds a new one.
    private mutating func checkRestoredAnchor(dataNo: Int, receivedAtMs: Int64, outcome: inout RecordOutcome) -> Bool {
        let anchoredMs = persisted.streamStartMs + Int64(dataNo) * OttaiTiming.recordIntervalMs
        if OttaiTiming.isFreshLiveSample(receivedAtMs: receivedAtMs, sampleMs: anchoredMs) {
            restoredAnchorUnverified = false
            if let offset = clockOffsetMs { clockStepReanchor.noteAnchorClock(offset) }
            return true
        }
        let impliedStartMs = OttaiTiming.arrivalBoundStartMs(dataNo: dataNo, receivedAtMs: receivedAtMs)
        let age = receivedAtMs - restoredCheckReceivedAtMs
        let agrees = restoredCheckDataNo >= 0 && restoredCheckDataNo < dataNo &&
            age >= OttaiTiming.recordIntervalMs / 2 && age <= OttaiClockStep.maxPendingAgeMs &&
            abs(impliedStartMs - restoredCheckStartMs) <= OttaiTiming.recordIntervalMs
        restoredCheckStartMs = impliedStartMs
        restoredCheckDataNo = dataNo
        restoredCheckReceivedAtMs = receivedAtMs
        guard agrees else {
            outcome.stepHeld = true
            return false
        }
        restoredAnchorUnverified = false
        persisted.streamStartMs = 0
        persisted.streamStartReliable = false
        outcome.anchorMoved = true
        return true
    }

    /// Moves the anchor by the step `move` was dated with.
    private mutating func moveAnchorByClockStep(_ move: ClockStepMove, nowMs: Int64) {
        // The moved anchor keeps any lag the old one had. Whether it has one shows only once records come
        // on time: until then history waits and its start is no activation.
        let priorLag = stepFreshnessStartMs > 0 ? max(persisted.streamStartMs - stepFreshnessStartMs, 0) : 0
        laggedStepNotifiesLeft = 2
        probationNotifyAtMs = 0
        laggedStepFramesLeft = Self.clockStepProbationFrames
        _ = seedStreamTimeAnchor(
            dataNo: move.dataNo, sampleHintMs: move.sampleMs, reliable: true, receivedAtMs: move.receivedAtMs, nowMs: nowMs
        )
        // a seed lag that was a late delivery, not clock, made the move that much too far
        stepFreshnessStartMs = persisted.streamStartMs - max(priorLag, move.seedLagMs)
        arrivalStartCorrection.boundArrivalStart(persisted.streamStartMs)
        arrivalStartCorrection.allowFurther(move.seedLagMs)
        clockStepReanchor.noteAnchorClock(move.clockOffsetMs)
    }

    /// An advancing fresh live frame during the probation. A notification, pushed as the sensor makes its
    /// record, that came no earlier than the anchor dates it shows the anchor is not late; two that came
    /// apart end the probation. Without notifications it lapses after `clockStepProbationFrames` frames.
    private mutating func noteProbationFrame(liveNotify: Bool, arrivalStartMs: Int64, receivedAtMs: Int64) {
        if liveNotify && arrivalStartMs >= persisted.streamStartMs &&
            receivedAtMs - probationNotifyAtMs >= OttaiTiming.recordIntervalMs / 2 {
            laggedStepNotifiesLeft -= 1
            probationNotifyAtMs = receivedAtMs
        }
        laggedStepFramesLeft -= 1
        if laggedStepFramesLeft <= 0 { laggedStepNotifiesLeft = 0 }
    }

    /// The smallest range holding both.
    private static func hull(_ a: Range<Int>?, _ b: Range<Int>?) -> Range<Int>? {
        guard let a = a else { return b }
        guard let b = b else { return a }
        return min(a.lowerBound, b.lowerBound)..<max(a.upperBound, b.upperBound)
    }

    /// Two independent live anchors that agree commit an activation start; a replay of one counter is not
    /// corroboration and an impossible start is refused.
    private mutating func offerConfirmedActiveTime(startMs: Int64, dataNo: Int, nowMs: Int64) {
        if startMs <= 0 || activeTimeMs > 0 { return }
        if startMs > nowMs || nowMs - startMs > OttaiConstants.extendedLifetimeMs { return }
        if pendingConfirmedStartMs <= 0 {
            pendingConfirmedStartMs = startMs
            pendingConfirmedDataNo = dataNo
            return
        }
        if dataNo == pendingConfirmedDataNo { return }
        if abs(pendingConfirmedStartMs - startMs) <= OttaiTiming.confirmedStartAgreementMs {
            if dataNo < pendingConfirmedDataNo { return }
            activeTimeMs = startMs
            persisted.confirmedActiveTimeMs = startMs
            return
        }
        pendingConfirmedStartMs = startMs
        pendingConfirmedDataNo = dataNo
    }

    // MARK: counters

    private mutating func repairAheadLastDataNoIfNeeded(acceptedDataNo: Int, live: Bool) {
        if !live || !OttaiTiming.isPersistedDataNoAheadOfLive(previousDataNo: persisted.lastDataNo, liveDataNo: acceptedDataNo) { return }
        persisted.lastDataNo = acceptedDataNo - 1
    }

    private mutating func noteSeenDataNo(_ dataNo: Int) {
        if dataNo <= persisted.lastDataNo { return }
        persisted.lastDataNo = dataNo
    }

    // MARK: continuity gate

    private mutating func rememberAcceptedReading(_ reading: OttaiReading, mmol: Float, sampleMs: Int64) {
        recentlyRejected.remove(reading.record.dataNo)
        noteContinuityEvaluated(dataNo: reading.record.dataNo, sampleMs: sampleMs)
        // The excursion baseline only ever moves forward: a late history record must not replace it.
        if persisted.lastAcceptedDataNo >= 0 && reading.record.dataNo < persisted.lastAcceptedDataNo { return }
        persisted.lastAcceptedDataNo = reading.record.dataNo
        persisted.lastAcceptedSampleMs = sampleMs
        persisted.lastAcceptedMmol = mmol
        persisted.lastAcceptedRawCurrent = reading.record.rawCurrent
        consecutiveContinuityRejects = 0
    }

    private mutating func noteContinuityEvaluated(dataNo: Int, sampleMs: Int64) {
        if dataNo < lastEvaluatedDataNo { return }
        lastEvaluatedDataNo = dataNo
        lastEvaluatedSampleMs = sampleMs
    }

    private func continuityRejectReason(
        _ reading: OttaiReading, mmol: Float, sampleMs: Int64, live: Bool, batch: [OttaiReading], batchIndex: Int
    ) -> String? {
        // The baseline only advances on an accepted sample, so after a bounded run of refusals the gate
        // yields and re-baselines onto the next sample instead of refusing a genuine level change forever.
        if consecutiveContinuityRejects >= OttaiTiming.maxConsecutiveContinuityRejects { return nil }
        let dataNo = reading.record.dataNo
        let adjacent = OttaiTiming.isAdjacentSample(
            previousDataNo: lastEvaluatedDataNo, previousSampleMs: lastEvaluatedSampleMs, dataNo: dataNo, sampleMs: sampleMs
        )
        if adjacent && OttaiOutputFilter.isOneMinuteRawExcursion(
            candidateMmol: mmol, candidateRaw: reading.record.rawCurrent,
            baselineMmol: persisted.lastAcceptedMmol, baselineRaw: persisted.lastAcceptedRawCurrent
        ) {
            return "continuity-prev"
        }
        if !live && isImmediatelyBeforeLastAccepted(dataNo: dataNo, sampleMs: sampleMs) &&
            OttaiOutputFilter.isOneMinuteRawExcursion(
                candidateMmol: mmol, candidateRaw: reading.record.rawCurrent,
                baselineMmol: persisted.lastAcceptedMmol, baselineRaw: persisted.lastAcceptedRawCurrent
            ) {
            return "continuity-next"
        }
        if !live, let reason = historyIsolatedSpikeReason(batch: batch, batchIndex: batchIndex, candidate: reading, candidateMmol: mmol) {
            return reason
        }
        return nil
    }

    private func isImmediatelyBeforeLastAccepted(dataNo: Int, sampleMs: Int64) -> Bool {
        let nextDataNo = persisted.lastAcceptedDataNo
        if nextDataNo < 0 { return false }
        let gap = nextDataNo - dataNo
        if gap >= 1 && gap <= 2 { return true }
        let nextMs = persisted.lastAcceptedSampleMs
        if nextMs <= 0 || sampleMs >= nextMs { return false }
        let delta = nextMs - sampleMs
        return delta >= 1 && delta <= 2 * OttaiTiming.recordIntervalMs + 15_000
    }

    private func historyIsolatedSpikeReason(batch: [OttaiReading], batchIndex: Int, candidate: OttaiReading, candidateMmol: Float) -> String? {
        let previous = neighborSample(batch, start: batchIndex - 1, step: -1)
        let next = neighborSample(batch, start: batchIndex + 1, step: 1)
        let dataNo = candidate.record.dataNo
        var previousAdjacent = false
        if let previous = previous { previousAdjacent = dataNo - previous.dataNo >= 1 && dataNo - previous.dataNo <= 2 }
        var nextAdjacent = false
        if let next = next { nextAdjacent = next.dataNo - dataNo >= 1 && next.dataNo - dataNo <= 2 }

        if previousAdjacent && nextAdjacent, let previous = previous, let next = next {
            let neighborsAgree = abs(previous.mmol - next.mmol) < OttaiOutputFilter.singleSampleDeltaMmol
            if neighborsAgree &&
                OttaiOutputFilter.isOneMinuteRawExcursion(candidateMmol: candidateMmol, candidateRaw: candidate.record.rawCurrent, baselineMmol: previous.mmol, baselineRaw: previous.rawCurrent) &&
                OttaiOutputFilter.isOneMinuteRawExcursion(candidateMmol: candidateMmol, candidateRaw: candidate.record.rawCurrent, baselineMmol: next.mmol, baselineRaw: next.rawCurrent) {
                return "history-isolated"
            }
        }
        if !previousAdjacent && nextAdjacent && dataNo <= 5, let next = next,
           OttaiOutputFilter.isOneMinuteRawExcursion(candidateMmol: candidateMmol, candidateRaw: candidate.record.rawCurrent, baselineMmol: next.mmol, baselineRaw: next.rawCurrent) {
            return "history-start"
        }
        return nil
    }

    private func neighborSample(_ batch: [OttaiReading], start: Int, step: Int) -> NeighborSample? {
        var index = start
        while index >= 0 && index < batch.count {
            let reading = batch[index]
            if reading.valid {
                let mmol = Float(reading.adjustGlucose)
                if OttaiOutputFilter.hardRejectReason(reading.record, mmol: mmol) == nil {
                    return NeighborSample(dataNo: reading.record.dataNo, mmol: mmol, rawCurrent: reading.record.rawCurrent)
                }
            }
            index += step
        }
        return nil
    }
}

// MARK: - History requests

/// One requested history window: its bounds, the state of each record and the watchdog budget.
struct OttaiHistoryWindow: Equatable {

    /// Never arrived: a lost or undecryptable frame inside the window.
    static let missing: UInt8 = 0
    /// Arrived but could not be judged yet.
    static let deferred: UInt8 = 1
    /// Stored, or refused on its own merits.
    static let settled: UInt8 = 2

    let start: Int
    let endExclusive: Int
    var retries = 0
    var bestDataNo = -1
    private(set) var states: [UInt8]

    init?(start: Int, endExclusive: Int) {
        guard endExclusive > start && start >= 0 else { return nil }
        self.start = start
        self.endExclusive = endExclusive
        self.states = [UInt8](repeating: Self.missing, count: endExclusive - start)
    }

    func covers(start: Int, endExclusive: Int) -> Bool {
        return start == self.start && endExclusive == self.endExclusive
    }

    func contains(_ dataNo: Int) -> Bool {
        return dataNo >= start && dataNo < endExclusive
    }

    mutating func mark(_ dataNos: [Int], state: UInt8) {
        for dataNo in dataNos {
            let index = dataNo - start
            if index >= 0 && index < states.count && states[index] < state { states[index] = state }
        }
    }
}

/// JugglucoNG's history request: the window the sensor is asked for, cut into chunks of 270 records,
/// one chunk in flight at a time, a watchdog that asks again three times and then moves on.
struct OttaiHistoryChain: Equatable {

    static let maxRequestRecords = 0xFFFF
    static let chunkRecords = 270
    static let chunkDelaySeconds: TimeInterval = 0.75
    static let requestCooldownSeconds: TimeInterval = 60
    static let pageTimeoutSeconds: TimeInterval = 12
    static let maxRetries = 3
    /// The newest records asked for when a link has nothing before them (JugglucoNG `RECENT_HISTORY_RECORDS`).
    static let recentRecords = 60
    /// How far back a first run reaches: a day, a limit of this fork (JugglucoNG pulls everything it lacks).
    static let initialBackfillRecords = 1440

    /// The 4 byte write: first record and record count, both 16 bit little endian.
    static func requestPayload(start: Int, count: Int) -> [UInt8] {
        return [UInt8(start & 0xFF), UInt8((start >> 8) & 0xFF), UInt8(count & 0xFF), UInt8((count >> 8) & 0xFF)]
    }

    private(set) var window: OttaiHistoryWindow?
    private(set) var pendingReason: String?
    private(set) var pendingNextStart = 0
    private(set) var pendingEndExclusive = 0
    /// First record of the chunked request that is running, -1 when none.
    private(set) var chainStart = -1

    var isIdle: Bool { return window == nil && pendingReason == nil }

    /// Plans a request for `count` records from `start`: returns the first chunk to write and keeps the rest
    /// pending. Nil when the request is not valid.
    mutating func begin(reason: String, start: Int, count: Int) -> (start: Int, count: Int)? {
        guard start >= 0, count > 0, count <= Self.maxRequestRecords else { return nil }
        clear()
        let first = min(count, Self.chunkRecords)
        guard let window = OttaiHistoryWindow(start: start, endExclusive: start + first) else { return nil }
        self.window = window
        if first < count {
            pendingReason = reason
            pendingNextStart = start + first
            pendingEndExclusive = start + count
            chainStart = start
        }
        return (start, first)
    }

    /// The next chunk once the window before it closed.
    mutating func nextChunk() -> (start: Int, count: Int)? {
        guard window == nil, pendingReason != nil else { return nil }
        let remaining = pendingEndExclusive - pendingNextStart
        if remaining <= 0 {
            clear()
            return nil
        }
        let count = min(remaining, Self.chunkRecords)
        let start = pendingNextStart
        guard let window = OttaiHistoryWindow(start: start, endExclusive: start + count) else {
            clear()
            return nil
        }
        self.window = window
        pendingNextStart = start + count
        if pendingNextStart >= pendingEndExclusive {
            pendingReason = nil
            pendingNextStart = 0
            pendingEndExclusive = 0
            chainStart = -1
        }
        return (start, count)
    }

    enum FrameOutcome: Equatable {
        /// No window is in flight, or the frame holds nothing of it.
        case ignored
        /// A part of the window: the watchdog restarts.
        case partial
        /// The sensor reached the end of the window and another chunk is waiting.
        case windowCompleteMoreChunks
        /// The sensor reached the end of the window and nothing is left to ask.
        case chainDone
    }

    /// JugglucoNG `continueHistoryAfterPayload`: `arrived` are the plausible records of one history frame and
    /// `settled` those of them that were stored or refused on their own merits.
    mutating func frameArrived(arrived: [Int], settled: [Int]) -> FrameOutcome {
        guard var window = window else { return pendingReason != nil ? .windowCompleteMoreChunks : .ignored }
        if arrived.isEmpty { return .ignored }
        let inWindow = arrived.filter { window.contains($0) }
        window.mark(inWindow, state: OttaiHistoryWindow.deferred)
        window.mark(settled, state: OttaiHistoryWindow.settled)
        guard let maxDataNo = inWindow.max() else {
            self.window = window
            return .partial
        }
        window.retries = OttaiTiming.historyRetriesAfterFrame(retries: window.retries, frameMaxDataNo: maxDataNo, chunkBestDataNo: window.bestDataNo)
        if maxDataNo > window.bestDataNo { window.bestDataNo = maxDataNo }
        if maxDataNo + 1 < window.endExclusive {
            self.window = window
            return .partial
        }
        self.window = nil
        if pendingReason == nil {
            clear()
            return .chainDone
        }
        return .windowCompleteMoreChunks
    }

    enum WatchdogAction: Equatable {
        case nothingInFlight
        /// Ask for the same window again.
        case retry(start: Int, count: Int, attempt: Int)
        /// The retries are spent: the window is given up and the chain moves on (`moreChunks`).
        case giveUp(moreChunks: Bool)
    }

    mutating func watchdogFired() -> WatchdogAction {
        guard var window = window else { return .nothingInFlight }
        if window.retries < Self.maxRetries {
            window.retries += 1
            self.window = window
            return .retry(start: window.start, count: window.endExclusive - window.start, attempt: window.retries)
        }
        self.window = nil
        let more = pendingReason != nil
        if !more { clear() }
        return .giveUp(moreChunks: more)
    }

    /// The window was closed without a frame (an empty answer, a misframed frame): the chain moves on.
    mutating func abandonWindow() -> Bool {
        window = nil
        if pendingReason == nil {
            clear()
            return false
        }
        return true
    }

    mutating func clear() {
        window = nil
        pendingReason = nil
        pendingNextStart = 0
        pendingEndExclusive = 0
        chainStart = -1
    }

    /// Percent of a running chunk chain that has been requested, or -1 (JugglucoNG `historyBackfillPercent`).
    static func historyBackfillPercent(chainStart: Int, nextStart: Int, endExclusive: Int) -> Int {
        if chainStart < 0 || endExclusive <= chainStart { return -1 }
        let total = endExclusive - chainStart
        let done = min(max(nextStart - chainStart, 0), total)
        return min(max(done * 100 / total, 0), 99)
    }

    var percentAsked: Int {
        return Self.historyBackfillPercent(chainStart: chainStart, nextStart: pendingNextStart, endExclusive: pendingEndExclusive)
    }
}

// MARK: - cgm-info and max-active values

/// The two small characteristic values the connection reads besides glucose: the cgm-info packet that
/// carries the sensor's own reporting interval, and the activated lifetime (`b8fd9848`).
enum OttaiCgmInfo {

    static let defaultLivePollIntervalMs: Int64 = 60_000
    /// JugglucoNG `MAX_LIVE_POLL_INTERVAL_MS`.
    static let maxLivePollIntervalMs: Int64 = 60_000
    static let minMaxActiveSeconds: Int64 = 10 * 86_400
    static let maxMaxActiveSeconds: Int64 = 45 * 86_400
    /// JugglucoNG `STREAM_ACTIVITY_STALE_MS`.
    static let streamActivityStaleMs: Int64 = 180_000

    /// JugglucoNG `maybeUpdateLivePollInterval`: a cgm-info packet that starts `07 77` carries the
    /// interval in seconds as 16 bit little endian at bytes 2 and 3; 5 to 3600 are accepted and the
    /// poll never waits longer than a minute. Nil for any other packet.
    static func livePollIntervalMs(_ value: [UInt8]) -> Int64? {
        if value.count < 4 { return nil }
        if value[0] != 0x07 || value[1] != 0x77 { return nil }
        let seconds = Int(value[2]) | Int(value[3]) << 8
        if seconds < 5 || seconds > 3600 { return nil }
        return min(Int64(seconds) * 1000, maxLivePollIntervalMs)
    }

    /// JugglucoNG `readSecondsLE`: 8 bytes little endian when there are 8, else 4; nil unless positive.
    static func secondsLittleEndian(_ bytes: [UInt8]) -> Int64? {
        if bytes.count < 4 { return nil }
        let count = bytes.count >= 8 ? 8 : 4
        var value: Int64 = 0
        for index in 0..<count { value |= Int64(bytes[index]) << Int64(index * 8) }
        return value > 0 ? value : nil
    }

    /// JugglucoNG `decodeMaxActiveSeconds`: the characteristic holds AES-ECB of the seconds; a plaintext
    /// read is the fallback for firmware that returns it raw.
    static func decodeMaxActiveSeconds(_ value: [UInt8], sessionKeyHex: String) -> Int64? {
        if value.isEmpty { return nil }
        if let plain = OttaiCrypto.decryptPayload(value, sessionKeyHex: sessionKeyHex),
           let seconds = secondsLittleEndian(plain) {
            return seconds
        }
        return secondsLittleEndian(value)
    }

    /// The decoded lifetime in milliseconds when it is a plausible activation window (10 to 45 days).
    static func plausibleMaxActiveMs(seconds: Int64) -> Int64? {
        if seconds < minMaxActiveSeconds || seconds > maxMaxActiveSeconds { return nil }
        return seconds * 1000
    }

    /// JugglucoNG `streamingStaleThresholdMs`: how long a streaming link may stay silent.
    static func streamingStaleThresholdMs(livePollIntervalMs: Int64) -> Int64 {
        return max(streamActivityStaleMs, livePollIntervalMs * 3 + 15_000)
    }
}

// MARK: - Activation

/// Glucy `ActStep`: the writes of an activation, in order, then the reads that confirm it.
enum OttaiActivationStep: Equatable {
    /// The phone's time, into the Current Time characteristic.
    case clock
    /// The life length of the sensor, encrypted.
    case lifetime
    /// How long the sensor keeps its data after the end.
    case retention
    /// The activate command: from here on there is no way back.
    case command
    /// The command status is read until the sensor says it is running.
    case confirming
}

/// Why an activation the person asked for did not happen.
enum OttaiActivationFailure: Equatable {
    case noMaterial
    /// The material has no expression, so the sensor would be started for readings that cannot be computed.
    case noExpression
    case notAnswered
    case linkLost
    case missingCharacteristic
    case writeRefused
    case lifetimeRefused
    case notConfirmed
}

/// What the device screen says about an activation.
enum OttaiActivationStatus: Equatable {
    case waitingForSensor
    case writing
    case confirming
    case activated
    case failed(OttaiActivationFailure)
}

/// One activation the person asked for, kept in memory only, so it never outlives the app (the
/// negotiation of Glucy `OttaiBleManager`).
struct OttaiActivation: Equatable {
    /// A request that has not started by then is dropped, so it can never start a sensor much later.
    static let requestLifetimeMs: Int64 = 10 * 60_000
    /// Glucy `POST_ACTIVATION_CONFIRM_MAX_ATTEMPTS`.
    static let maxConfirmReads = 4

    /// On the clock of the driver that asks `isExpired`.
    let requestedAtMs: Int64
    /// Longest first, `OttaiConstants.activationLifetimeCandidatesMs`.
    let lifetimeCandidatesMs: [Int64]
    private(set) var candidateIndex = 0
    /// The step in progress; nil while waiting for a sensor that says it needs activation.
    private(set) var step: OttaiActivationStep?
    private(set) var confirmReads = 0

    init(requestedAtMs: Int64, cloudActiveExpireMs: Int64) {
        self.requestedAtMs = requestedAtMs
        lifetimeCandidatesMs = OttaiConstants.activationLifetimeCandidatesMs(cloudActiveExpireMs: cloudActiveExpireMs)
    }

    var lifetimeMs: Int64 {
        return lifetimeCandidatesMs[min(candidateIndex, lifetimeCandidatesMs.count - 1)]
    }

    /// A write is on its way: losing the link now fails the activation.
    var isWriting: Bool {
        switch step {
        case .clock, .lifetime, .retention, .command: return true
        case .confirming, nil: return false
        }
    }

    /// Only a request that is still waiting for the sensor can run out of time.
    func isExpired(at nowMs: Int64) -> Bool {
        return step == nil && nowMs - requestedAtMs >= Self.requestLifetimeMs
    }

    /// A new sign-in found a sensor that needs activation: the writes start with the clock.
    mutating func begin() {
        step = .clock
        confirmReads = 0
    }

    /// The sensor took the write of the current step (or has no characteristic for the life length).
    mutating func writeAccepted() {
        switch step {
        case .clock: step = .lifetime
        case .lifetime: step = .retention
        case .retention: step = .command
        case .command: step = .confirming
        case .confirming, nil: break
        }
    }

    /// The sensor refused the life length. True when a shorter one is left to offer after a new sign-in
    /// (Glucy `retryMaxActiveTime`).
    mutating func lifetimeRefused() -> Bool {
        guard step == .lifetime, candidateIndex + 1 < lifetimeCandidatesMs.count else { return false }
        candidateIndex += 1
        step = nil
        return true
    }

    /// After a status that does not say "running": true to read it again. False gives the activation up,
    /// which happens only on a later sign-in with every read used.
    func confirmsAgain(commandOnThisLink: Bool) -> Bool {
        return step == .confirming && (commandOnThisLink || confirmReads < Self.maxConfirmReads)
    }

    /// True while another confirmation read may be made.
    mutating func nextConfirmRead() -> Bool {
        guard step == .confirming, confirmReads < Self.maxConfirmReads else { return false }
        confirmReads += 1
        return true
    }
}
