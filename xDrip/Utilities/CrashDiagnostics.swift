//
//  CrashDiagnostics.swift
//  xdrip
//
//  Created by Paul Plant on 14/11/2026.
//  Copyright © 2026 Johan Degraeve. All rights reserved.
//

import CryptoKit
import Foundation
import MetricKit
import os

/// The crash data shared with an Issue Report. Keep the original addresses, image UUIDs
/// and offsets so frames can be resolved against the symbols for the crashed build.
///
/// Find the dSYM in the Xcode archive or the GitHub Actions build artifacts for that build.
/// Use `dwarfdump --uuid` to match the frame's `binaryUUID` to a dSYM slice, then use that
/// slice's architecture with `atos`. The load address is `address - offsetIntoBinaryTextSegment`.
/// Compare the reporting window with the trace log. `receivedAt` is when the app got the diagnostic.
struct CrashDiagnosticReport: Codable {
    static let filename = "xdripcrashlog.json"
    static let maximumBytes = 512 * 1024
    static let retention: TimeInterval = 7 * 24 * 60 * 60

    struct Frame: Codable {
        var binaryName: String?
        var binaryUUID: String?
        var address: UInt64?
        var offsetIntoBinaryTextSegment: UInt64?
        var sampleCount: Int?
        var subFrames: [Frame]?
    }

    struct Stack: Codable {
        var threadAttributed: Bool?
        var callStackRootFrames: [Frame]
    }

    struct StackTree: Codable {
        var callStackPerThread: Bool?
        var callStacks: [Stack]

        init?(data: Data) {
            struct Container: Decodable {
                let callStackTree: StackTree
            }
            let decoder = JSONDecoder()
            // The standalone MetricKit stack can put callStacks at the root.
            // Also accept the wrapper shown in Apple's documentation.
            guard let tree = (try? decoder.decode(Self.self, from: data))
                ?? (try? decoder.decode(Container.self, from: data).callStackTree) else { return nil }
            self = tree
        }

        func crashFrames(appExecutable: String) -> (app: [Frame], marked: [Frame]) {
            var app: [Frame] = []
            var marked: [Frame] = []
            let debugLibrary = appExecutable + ".debug.dylib"
            // Only the thread marked by MetricKit belongs in the crash summary.
            // Walk its nested frames in order and keep the copies in the summary flat.
            for stack in callStacks where stack.threadAttributed == true {
                var remaining = Array(stack.callStackRootFrames.reversed())
                while let frame = remaining.popLast() {
                    remaining.append(contentsOf: (frame.subFrames ?? []).reversed())
                    var flat = frame
                    flat.subFrames = nil
                    if marked.count < 16 { marked.append(flat) }
                    if app.count < 5, let name = frame.binaryName?.split(separator: "/").last,
                       name == Substring(appExecutable) || name == Substring(debugLibrary) {
                        app.append(flat)
                    }
                    if marked.count == 16, app.count == 5 { return (app, marked) }
                }
            }
            return (app, marked)
        }
    }

    struct Summary: Codable {
        let appVersion: String
        let appBuild: String
        let iOSVersion: String
        let deviceModel: String
        let architecture: String
        let reportingWindowStart: Date
        let reportingWindowEnd: Date
        var receivedAt: Date
        let exceptionType: Int64?
        let exceptionCode: Int64?
        let signal: Int?
        let terminationReason: String?
        var appFrames: [Frame] = []
        var stackTruncated: Bool? = nil
    }

    struct Details: Codable {
        var fingerprint: String
        var callStackTree: StackTree?
        var markedCrashFrames: [Frame]?
    }

    struct Crash: Codable {
        var summary: Summary
        var technicalDetails: Details

        init(summary: Summary, tree: StackTree?, appExecutable: String) throws {
            self.summary = summary
            self.summary.appFrames = tree?.crashFrames(appExecutable: appExecutable).app ?? []
            technicalDetails = Details(fingerprint: "", callStackTree: tree)

            // MetricKit can deliver the same crash through the callback and the history API.
            // Use the end of the reporting window for the fingerprint so receipt time cannot change it.
            self.summary.receivedAt = summary.reportingWindowEnd
            let digest = SHA256.hash(data: try CrashDiagnosticReport.makeEncoder().encode(self))
            technicalDetails.fingerprint = Data(digest).base64EncodedString()
            self.summary.receivedAt = summary.receivedAt
        }

        var expiresAt: Date { summary.reportingWindowEnd.addingTimeInterval(CrashDiagnosticReport.retention) }

        mutating func truncateStack(appExecutable: String) {
            technicalDetails.markedCrashFrames = technicalDetails.callStackTree?.crashFrames(appExecutable: appExecutable).marked
            technicalDetails.callStackTree = nil
            summary.stackTruncated = true
        }
    }

    struct Snapshot {
        let data: Data
        let expiresAt: Date
    }

    var crashes: [Crash] = []

    static func load(from url: URL) throws -> Self {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let file: FileHandle
        do {
            file = try FileHandle(forReadingFrom: url)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            return Self()
        }
        defer { try? file.close() }
        // Read only what can fit in a report. A bad cache should never delay or block sharing.
        guard let data = try file.read(upToCount: maximumBytes + 1), data.count <= maximumBytes,
              let report = try? decoder.decode(Self.self, from: data) else { return Self() }
        return report
    }

    mutating func merge(_ incoming: [Crash], now: Date, appExecutable: String) -> [Snapshot] {
        var seen = Set<String>()
        crashes = Array((crashes + incoming)
            .filter { $0.expiresAt > now && seen.insert($0.technicalDetails.fingerprint).inserted }
            .sorted {
                if $0.summary.reportingWindowEnd == $1.summary.reportingWindowEnd {
                    return $0.summary.receivedAt > $1.summary.receivedAt
                }
                return $0.summary.reportingWindowEnd > $1.summary.reportingWindowEnd
            }
            .prefix(3))

        // Prepare a snapshot for each age cutoff so expiry requires no encoding in Settings.
        // Add one crash at a time, starting with the newest, until the attachment would be too large.
        let encoder = Self.makeEncoder()
        var snapshots: [Snapshot] = []
        for index in crashes.indices {
            let retained = Array(crashes.prefix(index + 1))
            var data = try? encoder.encode(Self(crashes: retained))
            if index == 0, let size = data?.count, size > Self.maximumBytes {
                // Keep the newest crash useful even when its complete stack cannot fit.
                crashes[0].truncateStack(appExecutable: appExecutable)
                data = try? encoder.encode(Self(crashes: [crashes[0]]))
            }
            guard let data, data.count <= Self.maximumBytes else { break }
            snapshots.append(Snapshot(data: data, expiresAt: crashes[index].expiresAt))
        }
        crashes = Array(crashes.prefix(snapshots.count))
        return Array(snapshots.reversed())
    }

    private static func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return encoder
    }
}

/// Prepares attachments off the main thread. Settings only reads a ready snapshot.
final class CrashDiagnostics: NSObject, MXMetricManagerSubscriber, @unchecked Sendable {
    static let shared = CrashDiagnostics()

    /// How far iOS's exit and hang reports have been written to the Activity Log.
    static let exitsReportedUntilKey = "metricKitExitsReportedUntil"
    static let hangsReportedUntilKey = "metricKitHangsReportedUntil"

    private let queue = DispatchQueue(label: "xdrip.crash-diagnostics", qos: .utility)
    private let snapshots = OSAllocatedUnfairLock(initialState: [CrashDiagnosticReport.Snapshot]())
    private let appExecutable = Bundle.main.object(forInfoDictionaryKey: "CFBundleExecutable") as? String ?? ""

    // Keep cache state on the utility queue and hold the snapshot lock only to read or swap bytes.
    private var report = CrashDiagnosticReport()
    private var persistedFingerprints: [String]?
    private let log = OSLog(subsystem: ConstantsLog.subSystem, category: ConstantsLog.categoryAppDelegate)

    // Keep the private cache name stable across upgrades and attachment name changes.
    private lazy var cacheURL = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
        .appendingPathComponent("crash-diagnostics.json")
    private var started = false

    @MainActor func start() {
        guard !started else { return }
        started = true

        restoreCache()
        MXMetricManager.shared.add(self)
        // Check diagnostics already available at launch as well as later callbacks.
        queue.async {
            self.process(MXMetricManager.shared.pastDiagnosticPayloads, receivedAt: Date())
            self.reportExits(MXMetricManager.shared.pastPayloads)
        }
    }

    func restoreCache() {
        queue.async {
            guard self.persistedFingerprints == nil else { return }
            self.update(with: [], receivedAt: Date())
        }
    }

    func attachment(now: Date = Date()) -> Data? {
        snapshots.withLock { $0.first { $0.expiresAt > now }?.data }
    }

    func didReceive(_ payloads: [MXDiagnosticPayload]) {
        let receivedAt = Date()
        queue.async { self.process(payloads, receivedAt: receivedAt) }
    }

    /// iOS delivers these at most once a day, about the day before.
    func didReceive(_ payloads: [MXMetricPayload]) {
        queue.async { self.reportExits(payloads) }
    }

    private func reportExits(_ payloads: [MXMetricPayload]) {
        let periods = payloads.compactMap { payload in
            payload.applicationExitMetrics.map {
                AppExitReport.ExitPeriod(from: payload.timeStampBegin, to: payload.timeStampEnd, counts: TroubleshootingExitCounts($0))
            }
        }
        let defaults = UserDefaults.standard
        let new = AppExitReport.newExitPeriods(periods, after: defaults.object(forKey: Self.exitsReportedUntilKey) as? Date)
        guard let last = new.last else { return }
        for period in new {
            trace("iOS exit report: %{public}@", log: log, category: ConstantsLog.categoryAppDelegate, type: .info,
                  troubleshooting: .standard(.systemExits(period.counts, from: period.from, to: period.to)), period.counts.summary)
        }
        defaults.set(last.to, forKey: Self.exitsReportedUntilKey)
    }

    private func reportHangs(_ payloads: [MXDiagnosticPayload]) {
        let periods = payloads.map { payload -> AppExitReport.HangPeriod in
            let hangs = payload.hangDiagnostics ?? []
            return AppExitReport.HangPeriod(
                from: payload.timeStampBegin, to: payload.timeStampEnd, count: hangs.count,
                longestSeconds: hangs.map { $0.hangDuration.converted(to: .seconds).value }.max() ?? 0)
        }
        let defaults = UserDefaults.standard
        let new = AppExitReport.newHangPeriods(periods, after: defaults.object(forKey: Self.hangsReportedUntilKey) as? Date)
        guard let last = new.last else { return }
        for period in new {
            trace("iOS hang report: %{public}@ hangs, longest %{public}@ s", log: log, category: ConstantsLog.categoryAppDelegate,
                  type: .info,
                  troubleshooting: .standard(.systemHangs(count: period.count, longestSeconds: period.longestSeconds,
                                                          from: period.from, to: period.to)),
                  String(period.count), String(format: "%.1f", period.longestSeconds))
        }
        defaults.set(last.to, forKey: Self.hangsReportedUntilKey)
    }

    private func process(_ payloads: [MXDiagnosticPayload], receivedAt: Date) {
        reportHangs(payloads)
        let crashes = payloads.flatMap { payload in
            (payload.crashDiagnostics ?? []).compactMap { diagnostic in
                let metadata = diagnostic.metaData
                let summary = CrashDiagnosticReport.Summary(
                    appVersion: diagnostic.applicationVersion, appBuild: metadata.applicationBuildVersion,
                    iOSVersion: metadata.osVersion, deviceModel: metadata.deviceType, architecture: metadata.platformArchitecture,
                    reportingWindowStart: payload.timeStampBegin, reportingWindowEnd: payload.timeStampEnd,
                    receivedAt: receivedAt, exceptionType: diagnostic.exceptionType?.int64Value,
                    exceptionCode: diagnostic.exceptionCode?.int64Value, signal: diagnostic.signal?.intValue,
                    terminationReason: diagnostic.terminationReason
                )
                let tree = CrashDiagnosticReport.StackTree(data: diagnostic.callStackTree.jsonRepresentation())
                return try? CrashDiagnosticReport.Crash(summary: summary, tree: tree, appExecutable: appExecutable)
            }
        }
        guard !crashes.isEmpty else { return }
        update(with: crashes, receivedAt: receivedAt)
    }

    private func update(with crashes: [CrashDiagnosticReport.Crash], receivedAt: Date) {
        if persistedFingerprints == nil, let cacheURL, let cached = try? CrashDiagnosticReport.load(from: cacheURL) {
            persistedFingerprints = cached.crashes.map(\.technicalDetails.fingerprint)
            report.crashes.insert(contentsOf: cached.crashes, at: 0)
        }
        let prepared = report.merge(crashes, now: receivedAt, appExecutable: appExecutable)
        snapshots.withLock { $0 = prepared }

        // Wait until the protected cache can be read before attempting to replace it.
        let fingerprints = report.crashes.map(\.technicalDetails.fingerprint)
        guard let cacheURL, let persistedFingerprints, persistedFingerprints != fingerprints else { return }
        do {
            if let data = prepared.first?.data {
                try data.write(to: cacheURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            } else {
                try FileManager.default.removeItem(at: cacheURL)
            }
            self.persistedFingerprints = fingerprints
        } catch {
            // Keep serving the in-memory snapshot if the cache cannot be written.
        }
    }
}

// MARK: - How the previous run ended

/// The last thing known about a run of the app, kept in a small file so that the next run can tell how it ended.
struct AppRunRecord: Codable, Equatable {
    var lastActivity: Date
    var bootTime: Date?
    var appVersion: String
    var closedNormally: Bool
}

/// The previous run ended without closing: why, and when it last did something.
struct AppRunEnd: Equatable {
    let cause: TroubleshootingRunEndCause
    let lastActivity: Date
}

enum AppRunEvaluator {
    /// Differences of the boot time below this are clock corrections, not restarts.
    static let bootTolerance: TimeInterval = 60

    static func endCause(of previous: AppRunRecord, bootTime: Date?, appVersion: String) -> TroubleshootingRunEndCause? {
        guard !previous.closedNormally else { return nil }
        // A restart: the phone booted after the last activity. A moved clock shifts the boot time too, but not past it.
        if let bootTime, bootTime.timeIntervalSince(previous.lastActivity) > -bootTolerance,
           previous.bootTime.map({ bootTime.timeIntervalSince($0) > bootTolerance }) ?? true {
            return .phoneRestarted
        }
        return previous.appVersion == appVersion ? .unexplained : .appUpdated
    }
}

/// Writes the record of this run while it is alive and reads the one of the previous run when the app starts.
/// iOS stops an app without telling it, so the record has to be written before that happens.
final class AppRunMonitor: @unchecked Sendable {
    /// Activity is saved at most this often.
    static let heartbeatInterval: TimeInterval = 30

    private let lock = NSLock()
    private let fileURL: URL?
    private var record: AppRunRecord
    private var previousRunEnd: AppRunEnd?

    init(fileURL: URL?, now: Date, bootTime: Date?, appVersion: String) {
        self.fileURL = fileURL
        let previous = fileURL.flatMap { try? Data(contentsOf: $0) }
            .flatMap { try? JSONDecoder().decode(AppRunRecord.self, from: $0) }
        if let previous, let cause = AppRunEvaluator.endCause(of: previous, bootTime: bootTime, appVersion: appVersion) {
            previousRunEnd = AppRunEnd(cause: cause, lastActivity: previous.lastActivity)
        }
        record = AppRunRecord(lastActivity: now, bootTime: bootTime, appVersion: appVersion, closedNormally: false)
        save()
    }

    func noteActivity(at now: Date = Date()) {
        lock.lock()
        defer { lock.unlock() }
        // Either direction: after the clock moved back, the saved time is in the future.
        guard abs(now.timeIntervalSince(record.lastActivity)) >= Self.heartbeatInterval else { return }
        record.lastActivity = now
        save()
    }

    /// iOS asked the app to terminate, so the end of this run needs no explanation.
    func noteNormalClose(at now: Date = Date()) {
        lock.lock()
        defer { lock.unlock() }
        record.lastActivity = now
        record.closedNormally = true
        save()
    }

    /// Once per process.
    func takePreviousRunEnd() -> AppRunEnd? {
        lock.lock()
        defer { lock.unlock() }
        defer { previousRunEnd = nil }
        return previousRunEnd
    }

    /// Only times and a version number, so it is readable and writable even before the first unlock after a restart.
    private func save() {
        guard let fileURL, let data = try? JSONEncoder().encode(record) else { return }
        try? FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: fileURL, options: [.atomic, .noFileProtection])
    }
}

/// MetricKit's reports turned into facts for the log, without MetricKit's types so that they can be tested.
enum AppExitReport {
    struct ExitPeriod: Equatable {
        let from: Date
        let to: Date
        let counts: TroubleshootingExitCounts
    }

    struct HangPeriod: Equatable {
        let from: Date
        let to: Date
        let count: Int
        let longestSeconds: Double
    }

    /// The periods not reported yet that had an abnormal exit, oldest first.
    static func newExitPeriods(_ periods: [ExitPeriod], after reportedUntil: Date?) -> [ExitPeriod] {
        periods.filter { !$0.counts.isEmpty && $0.to > (reportedUntil ?? .distantPast) }.sorted { $0.to < $1.to }
    }

    static func newHangPeriods(_ periods: [HangPeriod], after reportedUntil: Date?) -> [HangPeriod] {
        periods.filter { $0.count > 0 && $0.to > (reportedUntil ?? .distantPast) }.sorted { $0.to < $1.to }
    }
}

// MARK: - Running app values

extension AppRunMonitor {
    static let shared = AppRunMonitor(
        fileURL: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("app-run.json"),
        now: Date(), bootTime: systemBootTime(), appVersion: currentAppVersion())

    private static func systemBootTime() -> Date? {
        var time = timeval()
        var size = MemoryLayout<timeval>.stride
        var name: [Int32] = [CTL_KERN, KERN_BOOTTIME]
        guard sysctl(&name, u_int(name.count), &time, &size, nil, 0) == 0, time.tv_sec > 0 else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(time.tv_sec))
    }

    private static func currentAppVersion() -> String {
        let info = Bundle.main.infoDictionary
        return "\(info?["CFBundleShortVersionString"] as? String ?? "") (\(info?["CFBundleVersion"] as? String ?? ""))"
    }
}

private extension TroubleshootingExitCounts {
    /// Foreground and background added up; normal exits are not counted.
    init(_ exits: MXAppExitMetric) {
        let front = exits.foregroundExitData
        let back = exits.backgroundExitData
        self.init(
            memoryLimit: front.cumulativeMemoryResourceLimitExitCount + back.cumulativeMemoryResourceLimitExitCount,
            memoryPressure: back.cumulativeMemoryPressureExitCount,
            watchdog: front.cumulativeAppWatchdogExitCount + back.cumulativeAppWatchdogExitCount,
            cpuLimit: back.cumulativeCPUResourceLimitExitCount,
            crash: front.cumulativeBadAccessExitCount + front.cumulativeIllegalInstructionExitCount
                + back.cumulativeBadAccessExitCount + back.cumulativeIllegalInstructionExitCount,
            abnormal: front.cumulativeAbnormalExitCount + back.cumulativeAbnormalExitCount,
            lockedFile: back.cumulativeSuspendedWithLockedFileExitCount,
            backgroundTaskTimeout: back.cumulativeBackgroundTaskAssertionTimeoutExitCount)
    }
}
