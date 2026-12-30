//
//  CrashDiagnosticsTests.swift
//  xdripTests
//
//  Created by Paul Plant on 15/11/2026.
//  Copyright © 2026 Johan Degraeve. All rights reserved.
//

import Foundation
import XCTest
@testable import xdrip

final class CrashDiagnosticsTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    func testMissingAndCorruptCacheYieldNoCrashes() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertTrue(try CrashDiagnosticReport.load(from: file).crashes.isEmpty)
        try Data("incomplete JSON".utf8).write(to: file)
        XCTAssertTrue(try CrashDiagnosticReport.load(from: file).crashes.isEmpty)
    }

    func testStandaloneMetricKitStackPreservesSymbolicationFields() throws {
        let tree = try XCTUnwrap(CrashDiagnosticReport.StackTree(data: Data("""
        {
          "callStackPerThread": true,
          "callStacks": [{"threadAttributed": true, "callStackRootFrames": [{
            "binaryName": "xdrip", "binaryUUID": "70B89F27-1634-3580-A695-57CDB41D7743",
            "address": 4294967424, "offsetIntoBinaryTextSegment": 128
          }]}]
        }
        """.utf8)))
        let crash = try makeCrash(build: "4238", tree: tree)
        let frame = try XCTUnwrap(crash.summary.appFrames.first)
        XCTAssertEqual(frame.binaryUUID, "70B89F27-1634-3580-A695-57CDB41D7743")
        XCTAssertEqual(frame.address, 4294967424)
        XCTAssertEqual(frame.offsetIntoBinaryTextSegment, 128)
        XCTAssertEqual(crash.technicalDetails.callStackTree?.callStacks.first?.threadAttributed, true)
    }

    func testRoundTripPreservesCrashBuildAndSymbolicationFields() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let tree = try XCTUnwrap(CrashDiagnosticReport.StackTree(data: Data("""
        {
          "callStackTree": {
            "callStackPerThread": true,
            "callStacks": [
              {"threadAttributed": false, "callStackRootFrames": [{"binaryName":"xdrip", "address":112}]},
              {"threadAttributed": true, "callStackRootFrames": [{"binaryName":"libswiftCore.dylib", "subFrames":[
                {"binaryName":"xdrip", "binaryUUID":"70B89F27-1634-3580-A695-57CDB41D7743", "address":4294967424,
                 "offsetIntoBinaryTextSegment":128, "exceptionMessage":"must not be exported"}
              ]}]}
            ]
          }
        }
        """.utf8)))
        var report = CrashDiagnosticReport()
        let crash = try makeCrash(build: "4236", tree: tree)
        let snapshot = try XCTUnwrap(report.merge([crash], now: now, appExecutable: "xdrip").first)
        let text = String(decoding: snapshot.data, as: UTF8.self)
        XCTAssertFalse(text.contains("must not be exported"))
        XCTAssertLessThan(try XCTUnwrap(text.range(of: "\"summary\"")).lowerBound,
                          try XCTUnwrap(text.range(of: "\"technicalDetails\"")).lowerBound)
        try snapshot.data.write(to: file, options: .atomic)

        var restored = try CrashDiagnosticReport.load(from: file)
        let nextBuildCrash = try makeCrash(build: "4237", ended: now.addingTimeInterval(10))
        _ = restored.merge([nextBuildCrash], now: now.addingTimeInterval(10), appExecutable: "xdrip")
        XCTAssertEqual(restored.crashes.map(\.summary.appBuild), ["4237", "4236"])
        let previous = try XCTUnwrap(restored.crashes.last)
        XCTAssertEqual(previous.summary.appFrames.map(\.address), [4294967424])
        XCTAssertEqual(previous.summary.appFrames.first?.binaryUUID, "70B89F27-1634-3580-A695-57CDB41D7743")
        XCTAssertEqual(previous.summary.appFrames.first?.offsetIntoBinaryTextSegment, 128)
        XCTAssertEqual(previous.summary.architecture, "arm64")
        XCTAssertEqual(previous.summary.reportingWindowEnd, now)
        XCTAssertEqual(previous.summary.receivedAt, now.addingTimeInterval(60))
        XCTAssertEqual(previous.technicalDetails.callStackTree?.callStacks.count, 2)
    }

    func testDuplicateDeliveryAndRetentionPublishOnlyRecentDistinctCrashes() throws {
        let newest = try makeCrash(build: "5")
        let replay = try makeCrash(build: "5", received: now.addingTimeInterval(120))
        let older = try (1...4).map { age in
            try makeCrash(build: String(5 - age), ended: now.addingTimeInterval(-Double(age) * 60))
        }
        let expired = try makeCrash(build: "0", ended: now.addingTimeInterval(-CrashDiagnosticReport.retention))
        var report = CrashDiagnosticReport()
        let snapshots = report.merge([expired, newest, replay] + older, now: now, appExecutable: "xdrip")
        XCTAssertEqual(report.crashes.map(\.summary.appBuild), ["5", "4", "3"])
        XCTAssertEqual(report.crashes.first?.summary.receivedAt, newest.summary.receivedAt)
        let oldestExpiry = now.addingTimeInterval(CrashDiagnosticReport.retention - 120)
        XCTAssertEqual(snapshots.first?.expiresAt, oldestExpiry)
        let remaining = try XCTUnwrap(snapshots.first { $0.expiresAt > oldestExpiry })
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        XCTAssertEqual(try decoder.decode(CrashDiagnosticReport.self, from: remaining.data).crashes.map(\.summary.appBuild), ["5", "4"])
        XCTAssertTrue(report.merge([], now: now.addingTimeInterval(CrashDiagnosticReport.retention), appExecutable: "xdrip").isEmpty)
    }

    func testOversizedNewestCrashKeepsSummaryAndMarkedFrames() throws {
        let frame = CrashDiagnosticReport.Frame(binaryName: "xdrip", binaryUUID: UUID().uuidString,
                                                address: 4294967424, offsetIntoBinaryTextSegment: 128)
        let tree = try XCTUnwrap(CrashDiagnosticReport.StackTree(data: Data("{\"callStackTree\":{\"callStacks\":[]}}".utf8)))
        var oversized = tree
        oversized.callStacks = [.init(threadAttributed: true, callStackRootFrames: Array(repeating: frame, count: 4_000))]
        let crash = try makeCrash(build: "4236", tree: oversized)
        var report = CrashDiagnosticReport()
        let snapshot = try XCTUnwrap(report.merge([crash], now: now, appExecutable: "xdrip").first)
        XCTAssertLessThanOrEqual(snapshot.data.count, CrashDiagnosticReport.maximumBytes)
        XCTAssertEqual(report.crashes.first?.summary.stackTruncated, true)
        XCTAssertEqual(report.crashes.first?.summary.appFrames.count, 5)
        XCTAssertEqual(report.crashes.first?.technicalDetails.markedCrashFrames?.first?.binaryUUID, frame.binaryUUID)
        XCTAssertNil(report.crashes.first?.technicalDetails.callStackTree)
        _ = report.merge([crash], now: now, appExecutable: "xdrip")
        XCTAssertEqual(report.crashes.count, 1)
    }

    private func makeCrash(build: String, ended: Date? = nil, received: Date? = nil,
                           tree: CrashDiagnosticReport.StackTree? = nil) throws -> CrashDiagnosticReport.Crash {
        let end = ended ?? now
        let summary = CrashDiagnosticReport.Summary(
            appVersion: "7.3.0", appBuild: build, iOSVersion: "iOS 16.7", deviceModel: "iPhone10,1", architecture: "arm64",
            reportingWindowStart: end.addingTimeInterval(-60), reportingWindowEnd: end,
            receivedAt: received ?? end.addingTimeInterval(60), exceptionType: 6, exceptionCode: 1, signal: 5,
            terminationReason: "SIGNAL 5"
        )
        return try CrashDiagnosticReport.Crash(summary: summary, tree: tree, appExecutable: "xdrip")
    }
}

/// How the previous run ended, and what iOS reports about exits and hangs.
///
/// Expected texts come from `tools/app_exit_reference.py`, a port of `TroubleshootingRunText`.
final class AppExitDiagnosticsTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)
    private let boot = Date(timeIntervalSince1970: 1_799_000_000)

    private func record(bootTime: Date?, closedNormally: Bool = false) -> AppRunRecord {
        AppRunRecord(lastActivity: start, bootTime: bootTime, appVersion: "7.4.0 (45)", closedNormally: closedNormally)
    }

    private func cause(_ previous: AppRunRecord, bootTime: Date?, appVersion: String = "7.4.0 (45)") -> TroubleshootingRunEndCause? {
        AppRunEvaluator.endCause(of: previous, bootTime: bootTime, appVersion: appVersion)
    }

    func testANormalCloseNeedsNoExplanation() {
        XCTAssertNil(cause(record(bootTime: boot, closedNormally: true), bootTime: start.addingTimeInterval(120), appVersion: "7.4.0 (46)"))
    }

    func testAPhoneRestartAfterTheLastActivityExplainsTheEnd() {
        XCTAssertEqual(cause(record(bootTime: boot), bootTime: start.addingTimeInterval(120)), .phoneRestarted)
        // An update at the same time does not hide the restart.
        XCTAssertEqual(cause(record(bootTime: boot), bootTime: start.addingTimeInterval(120), appVersion: "7.4.0 (46)"), .phoneRestarted)
    }

    func testAShiftedClockIsNotTakenForARestart() {
        // The clock moved forward: the boot time moves with it but stays before the last activity.
        XCTAssertEqual(cause(record(bootTime: boot), bootTime: boot.addingTimeInterval(3600)), .unexplained)
        // Small differences are clock corrections.
        XCTAssertEqual(cause(record(bootTime: start.addingTimeInterval(-10)), bootTime: start.addingTimeInterval(20)), .unexplained)
    }

    func testAnUpdateExplainsTheEnd() {
        XCTAssertEqual(cause(record(bootTime: boot), bootTime: boot, appVersion: "7.4.0 (46)"), .appUpdated)
    }

    func testAnythingElseIsUnexplained() {
        XCTAssertEqual(cause(record(bootTime: boot), bootTime: boot), .unexplained)
        XCTAssertEqual(cause(record(bootTime: nil), bootTime: boot), .unexplained)
        XCTAssertEqual(cause(record(bootTime: boot), bootTime: nil), .unexplained)
    }

    private func temporaryRecord() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("app-run.json")
    }

    private func monitor(_ file: URL, at date: Date) -> AppRunMonitor {
        AppRunMonitor(fileURL: file, now: date, bootTime: boot, appVersion: "7.4.0 (45)")
    }

    func testTheNextRunReportsHowThisOneEnded() {
        let file = temporaryRecord()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let first = monitor(file, at: start)
        XCTAssertNil(first.takePreviousRunEnd())
        first.noteActivity(at: start.addingTimeInterval(10))
        first.noteActivity(at: start.addingTimeInterval(45))
        first.noteActivity(at: start.addingTimeInterval(60))

        let second = monitor(file, at: start.addingTimeInterval(3600))
        // Activity is saved at most every 30 s, so the last saved one is at +45 s.
        XCTAssertEqual(second.takePreviousRunEnd(), AppRunEnd(cause: .unexplained, lastActivity: start.addingTimeInterval(45)))
        XCTAssertNil(second.takePreviousRunEnd())
    }

    func testActivityIsStillSavedAfterTheClockMovesBack() {
        let file = temporaryRecord()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let first = monitor(file, at: start)
        first.noteActivity(at: start.addingTimeInterval(-3_600))

        XCTAssertEqual(monitor(file, at: start.addingTimeInterval(60)).takePreviousRunEnd()?.lastActivity, start.addingTimeInterval(-3_600))
    }

    func testANormalCloseIsRememberedEvenWhenTheAppStillWritesAfterIt() {
        let file = temporaryRecord()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let first = monitor(file, at: start)
        first.noteNormalClose(at: start.addingTimeInterval(100))
        first.noteActivity(at: start.addingTimeInterval(200))

        XCTAssertNil(monitor(file, at: start.addingTimeInterval(3600)).takePreviousRunEnd())
    }

    func testADamagedRecordIsReplacedWithoutAReport() throws {
        let file = temporaryRecord()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("not JSON".utf8).write(to: file)

        XCTAssertNil(monitor(file, at: start).takePreviousRunEnd())
        XCTAssertEqual(monitor(file, at: start.addingTimeInterval(60)).takePreviousRunEnd()?.cause, .unexplained)
    }

    private func exits(endingAt offset: TimeInterval, memoryPressure: Int = 0, watchdog: Int = 0) -> AppExitReport.ExitPeriod {
        AppExitReport.ExitPeriod(from: start.addingTimeInterval(offset - 86_400), to: start.addingTimeInterval(offset),
                                 counts: TroubleshootingExitCounts(memoryPressure: memoryPressure, watchdog: watchdog))
    }

    func testOnlyNewPeriodsWithAbnormalExitsAreReportedOldestFirst() {
        let periods = [exits(endingAt: 200_000, memoryPressure: 1), exits(endingAt: 100_000, watchdog: 1), exits(endingAt: 300_000)]

        XCTAssertEqual(AppExitReport.newExitPeriods(periods, after: nil).map(\.to),
                       [start.addingTimeInterval(100_000), start.addingTimeInterval(200_000)])
        XCTAssertEqual(AppExitReport.newExitPeriods(periods, after: start.addingTimeInterval(100_000)).map(\.to),
                       [start.addingTimeInterval(200_000)])
        XCTAssertTrue(AppExitReport.newExitPeriods(periods, after: start.addingTimeInterval(200_000)).isEmpty)
    }

    func testHangsOfOnePeriodAreReportedOnce() {
        let hang = AppExitReport.HangPeriod(from: start.addingTimeInterval(-86_400), to: start, count: 2, longestSeconds: 4.2)
        let quiet = AppExitReport.HangPeriod(from: start, to: start.addingTimeInterval(86_400), count: 0, longestSeconds: 0)

        XCTAssertEqual(AppExitReport.newHangPeriods([quiet, hang], after: nil), [hang])
        XCTAssertTrue(AppExitReport.newHangPeriods([quiet, hang], after: start).isEmpty)
    }

    func testDurationsAreRoundedToMinutes() {
        XCTAssertEqual(TroubleshootingRunText.duration(59.9), "less than a minute")
        XCTAssertEqual(TroubleshootingRunText.duration(60), "about 1 min")
        XCTAssertEqual(TroubleshootingRunText.duration(90), "about 2 min")
        XCTAssertEqual(TroubleshootingRunText.duration(3_570), "about 1 h")
        XCTAssertEqual(TroubleshootingRunText.duration(3_630), "about 1 h 1 min")
        XCTAssertEqual(TroubleshootingRunText.duration(16_020), "about 4 h 27 min")
    }

    func testExitCountsAreNamedInTheOrderThatExplainsGapsFirst() {
        let counts = TroubleshootingExitCounts(memoryLimit: 1, memoryPressure: 2, watchdog: 1, crash: 1)

        XCTAssertEqual(counts.total, 5)
        XCTAssertEqual(counts.summary, "1 × over the app memory limit, 2 × iOS freeing memory, 1 × not responding, 1 × crash")
        XCTAssertFalse(counts.isEmpty)
        XCTAssertTrue(TroubleshootingExitCounts().isEmpty)
    }

    func testTheReportSentences() {
        XCTAssertEqual(
            TroubleshootingRunText.previousRun(cause: .unexplained, since: "02:13:05", gap: 16_020),
            "The app ended without being closed: iOS may have stopped it (for example to free memory), it may have crashed, "
                + "or it was swiped away. Last activity: 02:13:05, about 4 h 27 min before this start.")
        XCTAssertEqual(
            TroubleshootingRunText.previousRun(cause: .phoneRestarted, since: "02:13:05", gap: 90),
            "The phone restarted. Last activity: 02:13:05, about 2 min before this start.")
        XCTAssertEqual(
            TroubleshootingRunText.previousRun(cause: .appUpdated, since: "02:13:05", gap: 30),
            "The app was updated. Last activity: 02:13:05, less than a minute before this start.")
        XCTAssertEqual(
            TroubleshootingRunText.exits(TroubleshootingExitCounts(memoryPressure: 1), from: "A", to: "B"),
            "iOS report, A to B: the app was ended 1 time: 1 × iOS freeing memory.")
        XCTAssertEqual(
            TroubleshootingRunText.exits(TroubleshootingExitCounts(memoryPressure: 2, watchdog: 1), from: "A", to: "B"),
            "iOS report, A to B: the app was ended 3 times: 2 × iOS freeing memory, 1 × not responding.")
        XCTAssertEqual(TroubleshootingRunText.hangs(count: 1, longestSeconds: 2.96, from: "A", to: "B"),
                       "iOS report, A to B: the app froze 1 time, for 3.0 s.")
        XCTAssertEqual(TroubleshootingRunText.hangs(count: 2, longestSeconds: 4.24, from: "A", to: "B"),
                       "iOS report, A to B: the app froze 2 times, the longest for 4.2 s.")
    }
}
