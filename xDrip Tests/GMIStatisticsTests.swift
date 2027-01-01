//
//  GMIStatisticsTests.swift
//  xdripTests
//
//  Created by Paul Plant on 21/09/2026.
//  Copyright © 2026 Johan Degraeve. All rights reserved.
//

import Combine
import PDFKit
import XCTest
@testable import xdrip

final class GMIStatisticsTests: XCTestCase {
    @MainActor
    func testEstimatePickerDefaultsToGMIAndPersistsBothOptions() throws {
        let defaults = UserDefaults.standard
        let key = UserDefaults.Key.statisticsUseHbA1c.rawValue
        let saved = defaults.object(forKey: key)
        let savedShow = defaults.object(forKey: UserDefaults.Key.showStatistics.rawValue)
        defer {
            defaults.set(saved, forKey: key)
            defaults.set(savedShow, forKey: UserDefaults.Key.showStatistics.rawValue)
        }
        defaults.removeObject(forKey: key)
        defaults.showStatistics = false
        XCTAssertFalse(defaults.statisticsUseHbA1c)
        let model = SettingsViewStatisticsSettingsViewModel()
        let rows = model.settingsRows(sectionID: 0)
        let row = try XCTUnwrap(rows.first { $0.id == "statistics.statisticsUseHbA1c" })
        XCTAssertTrue(row.isVisible)
        guard case let .menuWithSelectionTitle(options, title, select)? = row.control else {
            return XCTFail("Expected the estimate picker")
        }
        XCTAssertEqual(title(), Texts_Common.statisticsGMI)
        XCTAssertTrue(options()[0].isSelected)
        select(1)
        XCTAssertTrue(defaults.bool(forKey: key))
        XCTAssertEqual(title(), Texts_Common.statisticsEstimatedA1c)
        XCTAssertTrue(options()[1].isSelected)
        XCTAssertEqual(model.settingsRowText(index: 3), Texts_SettingsView.labelUseIFCCA1C)
        select(0)
        XCTAssertFalse(defaults.bool(forKey: key))
        XCTAssertEqual(model.settingsRowText(index: 3), Texts_SettingsView.labelUseIFCCGMI)
    }

    func testEstimatedHbA1cUsesADAGAndKeepsEmptyDataEmpty() {
        XCTAssertEqual(GlucoseReportClinicalMath.statisticsPercentage(forAverageMgDl: 125, useHbA1c: true), 5.9825783972, accuracy: 0.000001)
        XCTAssertEqual(GlucoseReportClinicalMath.statisticsPercentage(forAverageMgDl: 125, useHbA1c: false), 6.3, accuracy: 0.000001)
        for useHbA1c in [false, true] {
            let percentage = GlucoseReportClinicalMath.statisticsPercentage(forAverageMgDl: 0, useHbA1c: useHbA1c)
            XCTAssertEqual(percentage, 0)
            XCTAssertEqual(GlucoseReportFormatting.gmi(percentage, usesIFCC: true), "-")
        }
    }

    func testGMIAndIFCCConversionUseUnroundedValues() {
        let percentage = GlucoseReportClinicalMath.gmiPercentage(forAverageMgDl: 120)
        XCTAssertEqual(percentage, 6.1804, accuracy: 0.000001)
        XCTAssertEqual(GlucoseReportClinicalMath.gmiValue(7, usesIFCC: true), 53, accuracy: 0.01)
        // Converting a rounded 6.2% instead would incorrectly display 44 mmol/mol.
        XCTAssertEqual(GlucoseReportFormatting.gmi(6.23, usesIFCC: true), "45 mmol/mol")
        XCTAssertEqual(GlucoseReportFormatting.gmi(6.22, usesIFCC: true), "44 mmol/mol")
        XCTAssertEqual(GlucoseReportFormatting.gmi(6.22, usesIFCC: true, compactUnit: true), "44 mmol")
        XCTAssertEqual(GlucoseReportFormatting.gmi(6.22, usesIFCC: false, locale: Locale(identifier: "en_US")), "6.2%")
        XCTAssertEqual(GlucoseReportFormatting.gmi(6.22, usesIFCC: false, locale: Locale(identifier: "es_ES")), "6,2%")
        XCTAssertEqual(GlucoseReportFormatting.gmi(0, usesIFCC: true), "-")
    }

    func testNearbyAveragesCanDisplayTheSameWholeNumberGMI() {
        let first = GlucoseReportClinicalMath.gmiPercentage(forAverageMgDl: 107)
        let second = GlucoseReportClinicalMath.gmiPercentage(forAverageMgDl: 110)
        XCTAssertNotEqual(first, second)
        XCTAssertEqual(GlucoseReportFormatting.gmi(first, usesIFCC: true), "41 mmol/mol")
        XCTAssertEqual(GlucoseReportFormatting.gmi(second, usesIFCC: true), "41 mmol/mol")
    }

    func testChartDomainsContainConvertedValuesAndHaveIntegerIFCCTicks() {
        for percentages in [[], [6.2], [5.1, 6.2, 9.9]] as [[Double]] {
            let domain = GlucoseReportClinicalMath.gmiDomain(percentages: percentages, usesIFCC: true)
            for percentage in percentages {
                XCTAssertTrue(domain.contains(GlucoseReportClinicalMath.gmiValue(percentage, usesIFCC: true)))
            }
            let ticks = [domain.lowerBound, (domain.lowerBound + domain.upperBound) / 2, domain.upperBound]
            XCTAssertTrue(ticks.allSatisfy { $0.rounded() == $0 })
            XCTAssertLessThan(domain.lowerBound, domain.upperBound)
        }
        XCTAssertEqual(GlucoseReportClinicalMath.gmiDomain(percentages: [6.2], usesIFCC: false), 6 ... 7)
    }

    @MainActor
    func testHomeSummaryAndTrendShareSamplesAcrossUnitsAndCachedResults() async throws {
        let savedEstimate = UserDefaults.standard.object(forKey: "statisticsUseHbA1c")
        let savedIFCC = UserDefaults.standard.object(forKey: "useIFCCA1C")
        let savedGlucoseUnit = UserDefaults.standard.object(forKey: UserDefaults.Key.bloodGlucoseUnitIsMgDl.rawValue)
        defer {
            UserDefaults.standard.set(savedEstimate, forKey: "statisticsUseHbA1c")
            UserDefaults.standard.set(savedIFCC, forKey: "useIFCCA1C")
            UserDefaults.standard.set(savedGlucoseUnit, forKey: UserDefaults.Key.bloodGlucoseUnitIsMgDl.rawValue)
        }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let core = try CoreDataManager(testModelName: ConstantsCoreData.modelName,
            persistentStoreURL: directory.appendingPathComponent("GMI.sqlite"))
        defer {
            try? core.disconnectPersistentStoresForTesting()
            try? FileManager.default.removeItem(at: directory)
        }
        let end = Date()
        // One-minute data exposes the old Home-only 4.5-minute filter. Its selected values are
        // always 100, whereas the shared population averages 180 mg/dL.
        for index in 0..<60 {
            let value = index % 5 == 0 ? 100.0 : 200.0
            let reading = BgReading(timeStamp: end.addingTimeInterval(Double(index - 120) * 60),
                sensor: nil, calibration: nil, rawData: value, deviceName: "GMI regression",
                nsManagedObjectContext: core.mainManagedObjectContext)
            reading.calculatedValue = value
        }
        // Suppressed readings must not contribute to either surface.
        let suppressed = BgReading(timeStamp: end.addingTimeInterval(-30 * 60), sensor: nil,
            calibration: nil, rawData: 350, deviceName: "GMI regression",
            nsManagedObjectContext: core.mainManagedObjectContext)
        suppressed.calculatedValue = 350
        suppressed.isSuppressedByFiveMinuteCadence = true
        XCTAssertTrue(core.saveChangesSynchronously())
        let manager = StatisticsManager(coreDataManager: core)
        let expected = 7.6156
        for usesMgDl in [true, false] {
            UserDefaults.standard.bloodGlucoseUnitIsMgDl = usesMgDl
            for usesIFCC in [false, true] {
                UserDefaults.standard.useIFCCA1C = usesIFCC
                let configuration = GlucoseReportConfiguration(patientName: "GMI regression", patientID: "",
                    period: .seven, aidPeriod: .notIncluded, paperSize: .a4, language: .english,
                    usesIFCC: usesIFCC)
                let analytics = await manager.reportAnalytics(for: configuration)
                let home = await withCheckedContinuation { continuation in
                    manager.calculateStatistics(fromDate: end.addingTimeInterval(-7 * 86400), toDate: end) {
                        continuation.resume(returning: $0)
                    }
                }
                XCTAssertEqual(analytics.sampleCount, 60)
                XCTAssertEqual(home.gmiPercentage, expected, accuracy: 0.000001)
                XCTAssertEqual(home.gmiPercentage, analytics.gmiPercentage, accuracy: 0.000001)
                XCTAssertEqual(try XCTUnwrap(analytics.trendPoints.first).gmiPercentage, expected, accuracy: 0.000001)
                UserDefaults.standard.statisticsUseHbA1c = false
                let model = RootHomeStateModel()
                model.updateStatistics(home)
                XCTAssertEqual(model.state.statistics.gmi.title, "GMI")
                XCTAssertEqual(model.state.statistics.gmi.value,
                    GlucoseReportFormatting.gmi(expected, usesIFCC: usesIFCC, compactUnit: true))
                // Switching the display uses the same samples, including when analytics are cached.
                for useHbA1c in [true, false] {
                    UserDefaults.standard.statisticsUseHbA1c = useHbA1c
                    let cached = await manager.reportAnalytics(for: configuration)
                    let summaryPercentage = GlucoseReportClinicalMath.statisticsPercentage(forAverageMgDl: cached.averageMgDl, useHbA1c: useHbA1c)
                    let trendPercentage = GlucoseReportClinicalMath.statisticsPercentage(forAverageMgDl: try XCTUnwrap(cached.trendPoints.first).averageMgDl, useHbA1c: useHbA1c)
                    let selectedHome = useHbA1c ? home.estimatedHbA1cPercentage : home.gmiPercentage
                    XCTAssertEqual(selectedHome, summaryPercentage, accuracy: 0.000001)
                    XCTAssertEqual(selectedHome, trendPercentage, accuracy: 0.000001)
                    XCTAssertEqual(cached.gmiPercentage, expected, accuracy: 0.000001)
                    model.updateStatistics(home)
                    XCTAssertEqual(model.state.statistics.gmi.title, useHbA1c ? Texts_Common.a1cStatistics : Texts_Common.statisticsGMI)
                    XCTAssertEqual(model.state.statistics.gmi.value, GlucoseReportFormatting.gmi(selectedHome, usesIFCC: usesIFCC, compactUnit: true))
                }
                // Home's existing average is intentionally unaffected by GMI sample alignment.
                XCTAssertEqual(home.averageStatisticValue, usesMgDl ? 100 : 100 * ConstantsBloodGlucose.mgDlToMmoll, accuracy: 0.000001)
            }
        }
    }

    @MainActor
    func testSummaryGMIUpdatesWhenChangingAndRevisitingPeriods() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let core = try CoreDataManager(testModelName: ConstantsCoreData.modelName,
            persistentStoreURL: directory.appendingPathComponent("Periods.sqlite"))
        defer {
            try? core.disconnectPersistentStoresForTesting()
            try? FileManager.default.removeItem(at: directory)
        }
        let end = Date()
        // Distinct averages in each window make an accidentally static summary unmistakable.
        for day in 0..<90 {
            let value = day < 7 ? 100.0 : day < 30 ? 160.0 : day < 60 ? 200.0 : 240.0
            for hour in 0..<24 {
                let date = end.addingTimeInterval(-Double(day * 86400 + hour * 3600 + 1800))
                let reading = BgReading(timeStamp: date, sensor: nil, calibration: nil,
                    rawData: value, deviceName: "GMI period regression",
                    nsManagedObjectContext: core.mainManagedObjectContext)
                reading.calculatedValue = value
            }
        }
        XCTAssertTrue(core.saveChangesSynchronously())
        let viewModel = StatisticsViewModel(statisticsManager: StatisticsManager(coreDataManager: core))
        let cases: [(GlucoseReportPeriod, Double, String, String)] = [
            (.seven, 100, "5.7%", "39 mmol/mol"),
            (.thirty, 146, "6.8%", "51 mmol/mol"),
            (.sixty, 173, "7.4%", "58 mmol/mol"),
            (.ninety, 195.3333333333333, "8.0%", "64 mmol/mol"),
            (.seven, 100, "5.7%", "39 mmol/mol")
        ]
        for (period, expectedAverage, percentageText, ifccText) in cases {
            let loaded = expectation(description: "Summary updated for \(period.rawValue) days")
            var result: GlucoseReportAnalytics?
            let subscription = viewModel.$analytics.compactMap { $0 }
                .first { abs($0.periodEnd.timeIntervalSince($0.periodStart) - Double(period.rawValue * 86400)) < 1 }
                .sink {
                    result = $0
                    loaded.fulfill()
                }
            viewModel.range = .period(period)
            await fulfillment(of: [loaded], timeout: 10)
            subscription.cancel()
            let analytics = try XCTUnwrap(result)
            XCTAssertEqual(analytics.sampleCount, period.rawValue * 24)
            XCTAssertEqual(analytics.averageMgDl, expectedAverage, accuracy: 0.000001)
            XCTAssertEqual(analytics.gmiPercentage, 3.31 + 0.02392 * expectedAverage, accuracy: 0.000001)
            XCTAssertEqual(GlucoseReportFormatting.gmi(analytics.gmiPercentage, usesIFCC: false,
                locale: Locale(identifier: "en_US")), percentageText)
            XCTAssertEqual(GlucoseReportFormatting.gmi(analytics.gmiPercentage, usesIFCC: true), ifccText)
        }
    }

    @MainActor
    func testReportSnapshotAndBothPaperSizesRenderInBothUnits() async throws {
        let savedEstimate = UserDefaults.standard.object(forKey: "statisticsUseHbA1c")
        let savedIFCC = UserDefaults.standard.object(forKey: "useIFCCA1C")
        defer {
            UserDefaults.standard.set(savedIFCC, forKey: "useIFCCA1C")
            UserDefaults.standard.set(savedEstimate, forKey: "statisticsUseHbA1c")
        }
        UserDefaults.standard.statisticsUseHbA1c = true
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let core = try CoreDataManager(testModelName: ConstantsCoreData.modelName,
            persistentStoreURL: directory.appendingPathComponent("Report.sqlite"))
        defer {
            try? core.disconnectPersistentStoresForTesting()
            try? FileManager.default.removeItem(at: directory)
        }
        let end = Date()
        for index in 1...2016 {
            let value = 120 + 35 * sin(Double(index) / 50)
            let reading = BgReading(timeStamp: end.addingTimeInterval(-Double(index) * 300),
                sensor: nil, calibration: nil, rawData: value, deviceName: "GMI report regression",
                nsManagedObjectContext: core.mainManagedObjectContext)
            reading.calculatedValue = value
        }
        XCTAssertTrue(core.saveChangesSynchronously())
        let manager = StatisticsManager(coreDataManager: core)
        for usesIFCC in [false, true] {
            for paperSize in [GlucoseReportPaperSize.a4, .usLetter] {
                let configuration = GlucoseReportConfiguration(
                    patientName: "GMI-QA-\(usesIFCC ? "IFCC" : "Percent")-\(paperSize)", patientID: "Synthetic data",
                    period: .seven, aidPeriod: .notIncluded, paperSize: paperSize, language: .english,
                    usesIFCC: usesIFCC)
                // Changes after capture must not affect the generated report.
                UserDefaults.standard.useIFCCA1C = !usesIFCC
                let analytics = await manager.reportAnalytics(for: configuration)
                // The standard sections need no day charts or hourly figures, as on the report screen.
                let url = try await GlucoseReportPDFGenerator().generatePDF(configuration: configuration,
                    analytics: analytics, detail: GlucoseReportDetail(), generatedAt: end)
                let pdf = try XCTUnwrap(PDFDocument(url: url))
                // Summary, last seven days, daily summary and patterns (`GlucoseReportPage.plan`).
                XCTAssertEqual(pdf.pageCount, 4)
                XCTAssertEqual(analytics.gmiPercentage, GlucoseReportClinicalMath.gmiPercentage(forAverageMgDl: analytics.averageMgDl), accuracy: 0.000001)
                XCTAssertEqual(try XCTUnwrap(pdf.page(at: 0)).bounds(for: .mediaBox).size, paperSize.pageSize)
                // Keep the rendered report in the test results for visual review.
                let attachment = XCTAttachment(contentsOfFile: url)
                attachment.lifetime = .keepAlways
                add(attachment)
                try FileManager.default.removeItem(at: url)
            }
        }
    }
}

/// JugglucoNG's range flow by hour and its day-part strip.
final class GlucoseReportDayPartTests: XCTestCase {
    func testHourlyRangesUseTheConsensusLimitsAndCombineByHours() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "UTC"))
        let midnight = Date(timeIntervalSince1970: 1_799_971_200) // 1_800_000_000 rounded down to a UTC midnight
        func at(_ hour: Double) -> Date { midnight.addingTimeInterval(hour * 3600) }
        let samples: [(date: Date, mgDl: Double)] = [
            (at(1), 50), (at(1.5), 54), (at(2), 70), (at(7), 180), (at(7.2), 181),
            (at(13), 250), (at(13.5), 251), (at(19), 120)
        ]
        let hours = GlucoseReportHourRanges.make(samples: samples, calendar: calendar)
        XCTAssertEqual(hours.count, 24)
        XCTAssertEqual(hours[1], GlucoseReportHourRanges(veryLow: 1, low: 1))
        XCTAssertEqual(hours[2], GlucoseReportHourRanges(target: 1))
        XCTAssertEqual(hours[7], GlucoseReportHourRanges(target: 1, high: 1))
        XCTAssertEqual(hours[13], GlucoseReportHourRanges(high: 1, veryHigh: 1))

        let night = GlucoseReportHourRanges.combined(hours, mask: GlucoseReportDayPart.night.hourMask)
        XCTAssertEqual(night, GlucoseReportHourRanges(veryLow: 1, low: 1, target: 1))
        XCTAssertEqual(GlucoseReportHourRanges.combined(hours, mask: 0).total, 8)
        let distribution = try XCTUnwrap(night.distribution)
        XCTAssertEqual(distribution.target, 100.0 / 3, accuracy: 1e-9)
        XCTAssertNil(GlucoseReportHourRanges().distribution)
    }

    func testDayPartsToggleAndAllFourMeanTheWholeDay() {
        XCTAssertEqual(GlucoseReportDayPart.morning.hourMask, 0b111111 << 6)
        var mask = GlucoseReportDayPart.toggled(.night, in: 0)
        XCTAssertEqual(mask, 0b111111)
        mask = GlucoseReportDayPart.toggled(.evening, in: mask)
        XCTAssertEqual(mask, 0b111111 | 0b111111 << 18)
        mask = GlucoseReportDayPart.toggled(.night, in: mask)
        XCTAssertEqual(mask, 0b111111 << 18)
        mask = GlucoseReportDayPart.toggled(.night, in: mask)
        mask = GlucoseReportDayPart.toggled(.morning, in: mask)
        XCTAssertEqual(GlucoseReportDayPart.toggled(.afternoon, in: mask), 0)
    }
}

/// JugglucoNG `ScheduledBackupPolicy` retention; expectations from a Python port.
final class AutomaticBackupTests: XCTestCase {
    func testFileNamesCarryTheirUTCTime() throws {
        let date = Date(timeIntervalSince1970: 1_800_000_123)
        let name = AutomaticBackup.fileName(for: date)
        XCTAssertTrue(name.hasPrefix("xDrip_AutoBackup_") && name.hasSuffix("Z.xdripbackup"))
        XCTAssertEqual(AutomaticBackup.timestamp(fromFileName: name), date)
        XCTAssertNil(AutomaticBackup.timestamp(fromFileName: "xDrip_2027-01-01_0300.xdripbackup"))
    }

    func testRetentionKeepsSevenDaysFourWeeksAndSixMonths() throws {
        let utc = try XCTUnwrap(TimeZone(identifier: "UTC"))
        // 2027-01-31 03:00 UTC (a Sunday) and the 59 days before it, plus a second backup that day.
        let newest = Date(timeIntervalSince1970: 1_801_364_400)
        var names = (0..<60).map { AutomaticBackup.fileName(for: newest.addingTimeInterval(TimeInterval(-$0 * 86_400))) }
        names.append(AutomaticBackup.fileName(for: newest.addingTimeInterval(-2 * 3600)))
        names.append("notes.txt")
        let deleted = AutomaticBackup.filesToDelete(names, timeZone: utc)
        XCTAssertEqual(deleted.count, 50)
        XCTAssertFalse(deleted.contains("notes.txt"))
        let kept = Set(names).subtracting(deleted).subtracting(["notes.txt"])
        XCTAssertEqual(kept, Set([
            "2026-12-31", "2027-01-10", "2027-01-17", "2027-01-24", "2027-01-25", "2027-01-26",
            "2027-01-27", "2027-01-28", "2027-01-29", "2027-01-30", "2027-01-31"
        ].map { "xDrip_AutoBackup_\($0)_03-00-00Z.xdripbackup" }))
    }

    func testAnomaliesNeedLessThanHalfOfThePreviousBackup() {
        let previous = AutomaticBackup.Metrics(byteSize: 1000, bgReadings: 100, treatments: 10)
        XCTAssertTrue(AutomaticBackup.anomalies(previous: nil, current: previous).isEmpty)
        XCTAssertTrue(AutomaticBackup.anomalies(previous: previous, current: AutomaticBackup.Metrics(byteSize: 500, bgReadings: 50, treatments: 5)).isEmpty)
        let shrunk = AutomaticBackup.anomalies(previous: previous, current: AutomaticBackup.Metrics(byteSize: 499, bgReadings: 49, treatments: 5))
        XCTAssertEqual(shrunk.map(\.what), ["size", "bgReadings"])
    }
}

/// `SensorAccuracyEngine` against `tools/sensor_accuracy_reference.py`, a Python port of the same arithmetic.
final class SensorAccuracyTests: XCTestCase {
    private let base = Date(timeIntervalSince1970: 1_800_000_000)

    private func at(_ minutes: Double) -> Date {
        base.addingTimeInterval(minutes * 60)
    }

    private func reading(_ minutes: Double, _ mgDl: Double, sensor: String? = "A") -> SensorAccuracyReading {
        SensorAccuracyReading(date: at(minutes), mgDl: mgDl, sensorID: sensor)
    }

    private func check(_ minutes: Double, _ mgDl: Double) -> SensorAccuracyCheck {
        SensorAccuracyCheck(date: at(minutes), mgDl: mgDl)
    }

    private func pairs(_ values: [(Double, Double)]) -> [SensorAccuracyPair] {
        values.map { SensorAccuracyPair(checkDate: at(0), readingDate: at(10), referenceMgDl: $0.0, readingMgDl: $0.1, sensorID: "A") }
    }

    private func makeDefaults() -> UserDefaults {
        let name = "SensorAccuracyTests-" + UUID().uuidString
        let defaults = UserDefaults(suiteName: name)!
        addTeardownBlock { defaults.removePersistentDomain(forName: name) }
        return defaults
    }

    func testChecksAreComparedWithTheReadingTenMinutesLater() {
        let checks = [check(0, 100), check(60, 80), check(120, 200), check(180, 150)]
        // The decoys sit nearer the check than the reading ten minutes after it: they must not be used.
        let readings: [SensorAccuracyReading] = [
            reading(0, 999), reading(5, 998), reading(10, 112), reading(14, 997),
            reading(60, 999), reading(65, 998), reading(70, 60), reading(75, 997),
            reading(120, 999), reading(125, 998), reading(130, 230), reading(134, 997),
            reading(180, 999), reading(185, 998), reading(190, 100), reading(195, 997)
        ]

        let pairing = SensorAccuracyEngine.pair(checks: checks, readings: readings, calibrations: [], now: at(400))

        XCTAssertEqual(pairing.pairs.map { $0.readingMgDl }, [112, 60, 230, 100])
        XCTAssertEqual(pairing.pairs.map { $0.referenceMgDl }, [100, 80, 200, 150])
        XCTAssertEqual(pairing.unpaired, 0)
        XCTAssertEqual(pairing.usedForCalibration, 0)

        // Numbers from tools/sensor_accuracy_reference.py ("main scenario").
        guard let summary = SensorAccuracySummary.make(from: pairing.pairs) else { return XCTFail("no summary") }
        XCTAssertEqual(summary.count, 4)
        XCTAssertEqual(summary.meanAbsoluteDifferenceMgDl, 28.0, accuracy: 1e-9)
        XCTAssertEqual(summary.meanDifferenceMgDl, -7.0, accuracy: 1e-9)
        XCTAssertEqual(summary.mardPercent, 21.333333333333332, accuracy: 1e-9)
        XCTAssertEqual(summary.within15Percent, 50.0, accuracy: 1e-9)
        XCTAssertEqual(summary.within20Percent, 75.0, accuracy: 1e-9)
        XCTAssertEqual(summary.biasSharePercent ?? -1, 25.0, accuracy: 1e-9)
        XCTAssertEqual(summary.tendency, .balanced)
    }

    func testTheNearestReadingWinsAndAnEqualDistanceTakesTheEarlierOne() {
        let target = at(10)
        XCTAssertEqual(SensorAccuracyEngine.nearestIndex(to: target, in: [reading(7, 1), reading(13, 2)]), 0)
        XCTAssertEqual(SensorAccuracyEngine.nearestIndex(to: target, in: [reading(7, 1), reading(12, 2)]), 1)
        XCTAssertEqual(SensorAccuracyEngine.nearestIndex(to: target, in: [reading(20, 1), reading(30, 2)]), 0)
        XCTAssertEqual(SensorAccuracyEngine.nearestIndex(to: target, in: [reading(0, 1), reading(2, 2)]), 1)
        XCTAssertNil(SensorAccuracyEngine.nearestIndex(to: target, in: []))
    }

    func testReadingsFartherThanFiveMinutesFromTheTargetAreNotPaired() {
        let late = SensorAccuracyEngine.pair(checks: [check(0, 100)], readings: [reading(16, 110)], calibrations: [], now: at(60))
        XCTAssertTrue(late.pairs.isEmpty)
        XCTAssertEqual(late.unpaired, 1)

        let edge = SensorAccuracyEngine.pair(checks: [check(0, 100)], readings: [reading(15, 110)], calibrations: [], now: at(60))
        XCTAssertEqual(edge.pairs.count, 1)
        XCTAssertEqual(edge.unpaired, 0)
    }

    func testARecentCheckWithoutAReadingYetIsNeitherPairedNorCounted() {
        let waiting = SensorAccuracyEngine.pair(checks: [check(0, 100)], readings: [], calibrations: [], now: at(14))
        XCTAssertTrue(waiting.pairs.isEmpty)
        XCTAssertEqual(waiting.unpaired, 0)

        let overdue = SensorAccuracyEngine.pair(checks: [check(0, 100)], readings: [], calibrations: [], now: at(16))
        XCTAssertEqual(overdue.unpaired, 1)
    }

    func testReferencesOutsideTheMeterRangeAreIgnored() {
        let checks = [check(0, 39.9), check(30, 40), check(60, 500), check(90, 500.1)]
        let readings: [SensorAccuracyReading] = [reading(10, 50), reading(40, 50), reading(70, 450), reading(100, 450)]
        let pairing = SensorAccuracyEngine.pair(checks: checks, readings: readings, calibrations: [], now: at(300))
        XCTAssertEqual(pairing.pairs.map { $0.referenceMgDl }, [40, 500])
        XCTAssertEqual(pairing.unpaired, 0)
    }

    func testAFingerstickEnteredAsACalibrationIsLeftOut() {
        let checks = [check(0, 100), check(60, 80), check(120, 200)]
        let readings: [SensorAccuracyReading] = [reading(10, 105), reading(70, 85), reading(130, 205)]
        let calibrations = [
            SensorAccuracyCalibration(date: at(3), mgDl: 101),    // the same fingerstick, 3 minutes later, value rounded
            SensorAccuracyCalibration(date: at(62), mgDl: 95),    // another value
            SensorAccuracyCalibration(date: at(150), mgDl: 200)   // 30 minutes after the check
        ]

        let pairing = SensorAccuracyEngine.pair(checks: checks, readings: readings, calibrations: calibrations, now: at(400))

        XCTAssertEqual(pairing.usedForCalibration, 1)
        XCTAssertEqual(pairing.pairs.map { $0.referenceMgDl }, [80, 200])
    }

    func testWithinLimitsAreAbsoluteBelow100AndRelativeFrom100() {
        func within(_ reference: Double, _ reading: Double, _ limit: Double) -> Bool {
            SensorAccuracyPair(checkDate: at(0), readingDate: at(10), referenceMgDl: reference, readingMgDl: reading, sensorID: nil)
                .isWithin(limit: limit)
        }
        // From tools/sensor_accuracy_reference.py ("boundaries").
        XCTAssertTrue(within(200, 230, 15))
        XCTAssertTrue(within(200, 230, 20))
        XCTAssertTrue(within(90, 105, 15))
        XCTAssertFalse(within(90, 105.5, 15))
        XCTAssertTrue(within(100, 115, 15))
        XCTAssertFalse(within(99.9, 115, 15))
    }

    func testReadingsThatAllSitBelowTheMeterAreCalledLow() {
        // tools/sensor_accuracy_reference.py "all low"
        guard let summary = SensorAccuracySummary.make(from: pairs([(100, 80), (120, 100), (90, 70)])) else { return XCTFail("no summary") }
        XCTAssertEqual(summary.meanAbsoluteDifferenceMgDl, 20.0, accuracy: 1e-9)
        XCTAssertEqual(summary.meanDifferenceMgDl, -20.0, accuracy: 1e-9)
        XCTAssertEqual(summary.mardPercent, 19.62962962962963, accuracy: 1e-9)
        XCTAssertEqual(summary.within15Percent, 0.0, accuracy: 1e-9)
        XCTAssertEqual(summary.within20Percent, 100.0, accuracy: 1e-9)
        XCTAssertEqual(summary.biasSharePercent ?? -1, 100.0, accuracy: 1e-9)
        XCTAssertEqual(summary.tendency, .low)

        guard let high = SensorAccuracySummary.make(from: pairs([(100, 120), (120, 140), (90, 110)])) else { return XCTFail("no summary") }
        XCTAssertEqual(high.tendency, .high)
    }

    func testATendencyNeedsThreePairsAndANonZeroError() {
        // tools/sensor_accuracy_reference.py "balanced two-pair" and "exact"
        guard let two = SensorAccuracySummary.make(from: pairs([(100, 110), (100, 90)])) else { return XCTFail("no summary") }
        XCTAssertEqual(two.meanDifferenceMgDl, 0.0, accuracy: 1e-9)
        XCTAssertEqual(two.biasSharePercent ?? -1, 0.0, accuracy: 1e-9)
        XCTAssertNil(two.tendency)

        guard let exact = SensorAccuracySummary.make(from: pairs([(100, 100), (120, 120), (90, 90)])) else { return XCTFail("no summary") }
        XCTAssertEqual(exact.mardPercent, 0.0, accuracy: 1e-9)
        XCTAssertNil(exact.biasSharePercent)
        XCTAssertNil(exact.tendency)

        XCTAssertNil(SensorAccuracySummary.make(from: []))
    }

    func testTheReportGroupsBySensorNewestFirstAndNamesTheAlgorithm() {
        let checks = [check(0, 100), check(60, 100), check(120, 100)]
        let readings: [SensorAccuracyReading] = [
            reading(10, 110, sensor: "old"), reading(70, 90, sensor: "new"), reading(130, 100, sensor: nil)
        ]
        let sensors: [String: SensorAccuracySensorInfo] = [
            "old": SensorAccuracySensorInfo(
                startDate: at(-3000),
                label: SensorAccuracyLabel(source: "Sibionics 2", glucoseModelRaw: 0, calibrationModeRaw: 1),
                hasCalibrations: false),
            "new": SensorAccuracySensorInfo(
                startDate: at(-1000),
                label: SensorAccuracyLabel(source: "Sibionics 2", glucoseModelRaw: 4, calibrationModeRaw: 1),
                hasCalibrations: true)
        ]

        let pairing = SensorAccuracyEngine.pair(checks: checks, readings: readings, calibrations: [], now: at(400))
        let report = SensorAccuracyEngine.report(pairing: pairing, sensors: sensors)

        // tools/sensor_accuracy_reference.py "report scenario": 110, 90 and 100 against 100.
        XCTAssertEqual(report.overall?.count, 3)
        XCTAssertEqual(report.overall?.mardPercent ?? -1, 6.666666666666667, accuracy: 1e-9)
        XCTAssertEqual(report.groups.map { $0.id }, ["new", "old", ""])
        XCTAssertEqual(report.groups.map { $0.summary.count }, [1, 1, 1])
        XCTAssertEqual(report.groups[0].summary.meanDifferenceMgDl, -10.0, accuracy: 1e-9)
        XCTAssertEqual(report.groups[1].summary.meanDifferenceMgDl, 10.0, accuracy: 1e-9)
        // A calibration mode is named only for a sensor that was calibrated.
        XCTAssertEqual(report.groups[0].algorithmTitles, [Sibionics2GlucoseModel.balanced.title, Sibionics2CalibrationMode.jugglucoNG.title])
        XCTAssertEqual(report.groups[1].algorithmTitles, [Sibionics2GlucoseModel.stock.title])
        XCTAssertEqual(report.groups[2].algorithmTitles, [])
        XCTAssertNil(report.groups[2].sensorStart)
        XCTAssertFalse(report.isEmpty)
        XCTAssertTrue(SensorAccuracyReport().isEmpty)
    }

    func testTheLabelStoreWritesOnlyWhenTheLabelChanged() {
        let defaults = makeDefaults()
        let label = SensorAccuracyLabel(source: "Sibionics 2", glucoseModelRaw: 0, calibrationModeRaw: 0)

        XCTAssertTrue(SensorAccuracyLabelStore.record(sensorID: "a", label: label, now: at(0), userDefaults: defaults))
        XCTAssertFalse(SensorAccuracyLabelStore.record(sensorID: "a", label: label, now: at(1), userDefaults: defaults))

        var changed = label
        changed.glucoseModelRaw = 4
        XCTAssertTrue(SensorAccuracyLabelStore.record(sensorID: "a", label: changed, now: at(2), userDefaults: defaults))
        XCTAssertEqual(SensorAccuracyLabelStore.load(userDefaults: defaults)["a"], changed)
        XCTAssertNil(SensorAccuracyLabelStore.load(userDefaults: defaults)["b"])
    }

    func testTheLabelStoreForgetsTheOldestSensorsBeyondItsLimit() {
        let defaults = makeDefaults()
        let label = SensorAccuracyLabel(source: "Sensor", glucoseModelRaw: nil, calibrationModeRaw: nil)
        for index in 0..<(SensorAccuracyLabelStore.maximumEntries + 5) {
            SensorAccuracyLabelStore.record(sensorID: "s\(index)", label: label, now: at(Double(index)), userDefaults: defaults)
        }

        let stored = SensorAccuracyLabelStore.load(userDefaults: defaults)
        XCTAssertEqual(stored.count, SensorAccuracyLabelStore.maximumEntries)
        XCTAssertNil(stored["s0"])
        XCTAssertNil(stored["s4"])
        XCTAssertNotNil(stored["s5"])
        XCTAssertNotNil(stored["s\(SensorAccuracyLabelStore.maximumEntries + 4)"])
    }
}


/// Glycemia Risk Index, LBGI/HBGI, GVI, PGS, MAGE, MODD, dawn rise, streak and the comparison with the period before
/// (`GlucoseAdvancedAnalytics`, port of JugglucoNG `StatsAnalytics`). The series are made with the same integer arithmetic as
/// `tools/advanced_metrics_reference/datasets.py`; every expected number comes from `run.py`, which runs the unchanged
/// JugglucoNG Kotlin on the JVM (32-bit floats, hence the 1e-3 accuracy), and `reference.py` (Python port of the Swift code)
/// agrees with all of them.
final class AdvancedGlucoseMetricsTests: XCTestCase {
    private static let startMilliseconds: Int64 = 1_772_409_600_000 // 2026-03-02T00:00:00Z, a Monday
    private static let hourlyProfile = [95, 92, 90, 88, 90, 100, 120, 150, 170, 160, 140, 130,
                                        135, 150, 165, 155, 140, 130, 150, 175, 160, 140, 120, 105]
    private let accuracy = 1e-3

    private func calendar(offsetHours: Int) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: offsetHours * 3600)!
        return calendar
    }

    // MARK: Series

    private struct Lcg {
        var state: Int

        mutating func next() -> Int {
            state = (state * 1_103_515_245 + 12_345) & 0x7FFF_FFFF
            return state
        }

        mutating func below(_ limit: Int) -> Int {
            (next() >> 8) % limit
        }
    }

    private func profile(_ minuteOfDay: Int) -> Int {
        let hour = minuteOfDay / 60
        let minute = minuteOfDay % 60
        let current = Self.hourlyProfile[hour]
        let next = Self.hourlyProfile[(hour + 1) % 24]
        return (current * 60 + (next - current) * minute) / 60
    }

    private func point(_ milliseconds: Int64, _ value: Int) -> GlucoseMetricPoint {
        GlucoseMetricPoint(milliseconds: milliseconds, mgDl: Double(value))
    }

    private func synthetic(days: Int, step: Int, seed: Int, gaps: Bool) -> [GlucoseMetricPoint] {
        var random = Lcg(state: seed)
        var points = [GlucoseMetricPoint]()
        for day in 0 ..< days {
            let shift = random.below(41) - 20
            for minute in stride(from: 0, to: 1440, by: step) {
                let noise = random.below(15) - 7
                var value = profile(minute) + shift + noise
                if day % 4 == 1 && minute >= 180 && minute < 225 { value -= 55 }
                if day % 5 == 2 && minute >= 780 && minute < 840 { value += 120 }
                value = max(40, min(320, value))
                if gaps && ((day == 3 && minute >= 600 && minute < 840) || (day == 9 && minute < 300)) { continue }
                let dayStart: Int64 = Self.startMilliseconds + Int64(day) * 86_400_000
                points.append(point(dayStart + Int64(minute) * 60_000, value))
            }
        }
        return points
    }

    private func typical14Points() -> [GlucoseMetricPoint] { synthetic(days: 14, step: 5, seed: 20_260_302, gaps: true) }
    private func minute3Points() -> [GlucoseMetricPoint] { synthetic(days: 3, step: 1, seed: 777, gaps: false) }

    /// About one reading in ten removed, so a five-minute bucket of a 1-minute sensor holds two to five readings.
    private func thinned2Points() -> [GlucoseMetricPoint] {
        var drop = Lcg(state: 99)
        return synthetic(days: 2, step: 1, seed: 4242, gaps: false).filter { _ in drop.below(10) != 0 }
    }

    private func series(from values: [Int], stepMinutes: Int, startMinute: Int = 0) -> [GlucoseMetricPoint] {
        values.enumerated().map { index, value in
            let minutes: Int = startMinute + index * stepMinutes
            return point(Self.startMilliseconds + Int64(minutes) * 60_000, value)
        }
    }

    private func flat40Points() -> [GlucoseMetricPoint] { series(from: Array(repeating: 110, count: 40), stepMinutes: 5) }

    private func swings40Points() -> [GlucoseMetricPoint] {
        series(from: (0 ..< 40).map { ($0 / 5) % 2 == 0 ? 90 : 150 }, stepMinutes: 5, startMinute: 480)
    }

    private func repeatingPoints() -> [GlucoseMetricPoint] {
        let oneDay = (0 ..< 288).map { 100 + $0 % 24 }
        return series(from: oneDay + oneDay, stepMinutes: 5)
    }

    /// Day one flat 100, day two flat 130 and `minutesLate` minutes late.
    private func shiftedSecondDay(minutesLate: Int) -> [GlucoseMetricPoint] {
        series(from: Array(repeating: 100, count: 288), stepMinutes: 5)
            + series(from: Array(repeating: 130, count: 288), stepMinutes: 5, startMinute: 1440 + minutesLate)
    }

    private func late3Points() -> [GlucoseMetricPoint] { shiftedSecondDay(minutesLate: 3) }
    private func late1Points() -> [GlucoseMetricPoint] { shiftedSecondDay(minutesLate: 1) }

    /// Flat 90 until 04:00, then one more mg/dL with every reading.
    private func dawnPoints() -> [GlucoseMetricPoint] {
        series(from: (0 ..< 108).map { $0 / 12 < 4 ? 90 : 90 + ($0 - 48) }, stepMinutes: 5)
    }

    /// A lone spike (160), a jump of 80 mg/dL, a drop of 90 and a second spike (150) between 94 and 96.
    private func edgesPoints() -> [GlucoseMetricPoint] {
        var values = [Int](repeating: 100, count: 3)
        values.append(160)
        values.append(contentsOf: [Int](repeating: 100, count: 6))
        values.append(contentsOf: [Int](repeating: 180, count: 10))
        values.append(contentsOf: [Int](repeating: 90, count: 5))
        values.append(contentsOf: [95, 94, 150, 96, 97])
        values.append(contentsOf: [Int](repeating: 100, count: 6))
        return series(from: values, stepMinutes: 5, startMinute: 480)
    }

    func testTheSeriesAreTheOnesTheReferenceScriptsUse() {
        // Count, sum of the values and the last reading, from datasets.py.
        let expected: [(String, [GlucoseMetricPoint], Int, Double, Int64)] = [
            ("typical14", typical14Points(), 3924, 514_987, 1_773_618_900_000),
            ("minute3", minute3Points(), 4320, 602_824, 1_772_668_740_000),
            ("thinned2", thinned2Points(), 2596, 382_175, 1_772_582_340_000),
            ("edges", edgesPoints(), 36, 4442, 1_772_448_900_000),
            ("dawn", dawnPoints(), 108, 11_490, 1_772_441_700_000),
            ("repeating", repeatingPoints(), 576, 64_224, 1_772_582_100_000),
            ("late3", late3Points(), 576, 66_240, 1_772_582_280_000)
        ]
        for (name, points, count, sum, last) in expected {
            XCTAssertEqual(points.count, count, name)
            XCTAssertEqual(points.reduce(0) { $0 + $1.mgDl }, sum, name)
            XCTAssertEqual(points.last?.milliseconds, last, name)
        }
    }

    // MARK: Everything for a period, against the Kotlin original

    private struct Expected {
        let count: Int
        let median: Double
        let firstQuartile: Double
        let thirdQuartile: Double
        let variabilityCount: Int
        let variabilitySum: Double
        let gri: Double
        let griZone: GlycemiaRiskZone
        let griHypo: Double
        let griHyper: Double
        let lbgi: Double
        let hbgi: Double
        let gvi: Double
        let gviLevel: GlucoseVariabilityLevel
        let gviStability: Double
        let gviRate: Double
        let psgBaseline: Double
        let psgState: PersonalGlycemicStateKind
        let psgTrend: Double
        let psgConfidence: Double
        let mage: Double
        let modd: Double
        let dawn: Double
        let streak: Int
    }

    private func expectations() -> [(String, [GlucoseMetricPoint], Expected)] {
        var all = [(String, [GlucoseMetricPoint], Expected)]()
        all.append(("typical14", typical14Points(), Expected(
                count: 3924, median: 134.0, firstQuartile: 107.0, thirdQuartile: 154.0,
                variabilityCount: 3924, variabilitySum: 514891.0,
                gri: 8.496432, griZone: .a, griHypo: 5.3363914, griHyper: 3.1600409,
                lbgi: 0.80082256, hbgi: 2.194678,
                gvi: 1.4913279, gviLevel: .stable, gviStability: 56.792015, gviRate: 1.0626847,
                psgBaseline: 131.24031, psgState: .stable, psgTrend: 0.01792212, psgConfidence: 75.21137,
                mage: 86.85714, modd: 18.727324, dawn: 93.0, streak: 14)))
        all.append(("minute3", minute3Points(), Expected(
                count: 4320, median: 143.0, firstQuartile: 114.0, thirdQuartile: 164.0,
                variabilityCount: 864, variabilitySum: 120470.0,
                gri: 11.652778, griZone: .a, griHypo: 3.375, griHyper: 8.277778,
                lbgi: 0.62672627, hbgi: 3.0855486,
                gvi: 1.4271011, gviLevel: .stable, gviStability: 60.806187, gviRate: 0.75272393,
                psgBaseline: 139.54259, psgState: .stable, psgTrend: 0.06684159, psgConfidence: 75.11185,
                mage: 82.8, modd: 19.887848, dawn: 95.0, streak: 3)))
        all.append(("thinned2", thinned2Points(), Expected(
                count: 2596, median: 154.0, firstQuartile: 120.0, thirdQuartile: 171.0,
                variabilityCount: 576, variabilitySum: 84809.5,
                gri: 12.75809, griZone: .a, griHypo: 4.0677967, griHyper: 8.690293,
                lbgi: 0.36523923, hbgi: 3.5809708,
                gvi: 1.3705046, gviLevel: .stable, gviStability: 64.34347, gviRate: 0.7598097,
                psgBaseline: 147.21687, psgState: .stable, psgTrend: 0.031219348, psgConfidence: 80.229965,
                mage: 60.75, modd: 7.0920715, dawn: 148.0, streak: 2)))
        all.append(("edges", edgesPoints(), Expected(
                count: 36, median: 100.0, firstQuartile: 99.25, thirdQuartile: 180.0,
                variabilityCount: 36, variabilitySum: 4347.0,
                gri: 0.0, griZone: .a, griHypo: 0.0, griHyper: 0.0,
                lbgi: 0.5444736, hbgi: 2.3474998,
                gvi: 1.5337468, gviLevel: .stable, gviStability: 54.14083, gviRate: 1.0400001,
                psgBaseline: 123.388885, psgState: .stable, psgTrend: 0.19878606, psgConfidence: 8.901098,
                mage: 85.0, modd: 0.0, dawn: 0.0, streak: 1)))
        all.append(("flat40", flat40Points(), Expected(
                count: 40, median: 110.0, firstQuartile: 110.0, thirdQuartile: 110.0,
                variabilityCount: 40, variabilitySum: 4400.0,
                gri: 0.0, griZone: .a, griHypo: 0.0, griHyper: 0.0,
                lbgi: 0.01777463, hbgi: 0.0,
                gvi: 1.0, gviLevel: .veryStable, gviStability: 87.50001, gviRate: 0.0,
                psgBaseline: 110.0, psgState: .stable, psgTrend: 0.0, psgConfidence: 13.888889,
                mage: 0.0, modd: 0.0, dawn: 0.0, streak: 1)))
        all.append(("swings40", swings40Points(), Expected(
                count: 40, median: 120.0, firstQuartile: 90.0, thirdQuartile: 150.0,
                variabilityCount: 40, variabilitySum: 4770.0,
                gri: 0.0, griZone: .a, griHypo: 0.0, griHyper: 0.0,
                lbgi: 0.8623733, hbgi: 1.442827,
                gvi: 1.7017651, gviLevel: .moderate, gviStability: 43.63969, gviRate: 2.1538463,
                psgBaseline: 120.0, psgState: .stable, psgTrend: -0.0125, psgConfidence: 10.716454,
                mage: 60.0, modd: 0.0, dawn: 0.0, streak: 1)))
        all.append(("repeating", repeatingPoints(), Expected(
                count: 576, median: 111.5, firstQuartile: 105.75, thirdQuartile: 117.25,
                variabilityCount: 576, variabilitySum: 64224.0,
                gri: 0.0, griZone: .a, griHypo: 0.0, griHyper: 0.0,
                lbgi: 0.091715574, hbgi: 0.0469908,
                gvi: 1.1479223, gviLevel: .veryStable, gviStability: 78.25486, gviRate: 0.37599814,
                psgBaseline: 111.5, psgState: .stable, psgTrend: 0.0, psgConfidence: 93.79176,
                mage: 23.0, modd: 0.0, dawn: 23.0, streak: 2)))
        all.append(("late3", late3Points(), Expected(
                count: 576, median: 115.0, firstQuartile: 100.0, thirdQuartile: 130.0,
                variabilityCount: 576, variabilitySum: 66240.0,
                gri: 0.0, griZone: .a, griHypo: 0.0, griHyper: 0.0,
                lbgi: 0.24102557, hbgi: 0.36314237,
                gvi: 1.1450046, gviLevel: .veryStable, gviStability: 78.43722, gviRate: 0.006521739,
                psgBaseline: 115.0, psgState: .stable, psgTrend: -0.23076923, psgConfidence: 86.95652,
                mage: 30.0, modd: 30.0, dawn: 0.0, streak: 2)))
        all.append(("late1", late1Points(), Expected(
                count: 576, median: 115.0, firstQuartile: 100.0, thirdQuartile: 130.0,
                variabilityCount: 576, variabilitySum: 66240.0,
                gri: 0.0, griZone: .a, griHypo: 0.0, griHyper: 0.0,
                lbgi: 0.24102557, hbgi: 0.36314237,
                gvi: 1.1453773, gviLevel: .veryStable, gviStability: 78.413925, gviRate: 0.008695652,
                psgBaseline: 115.0, psgState: .stable, psgTrend: -0.23076923, psgConfidence: 86.95652,
                mage: 30.0, modd: 30.0, dawn: 0.0, streak: 2)))
        all.append(("dawn", dawnPoints(), Expected(
                count: 108, median: 95.5, firstQuartile: 90.0, thirdQuartile: 122.25,
                variabilityCount: 108, variabilitySum: 11490.0,
                gri: 0.0, griZone: .a, griHypo: 0.0, griHyper: 0.0,
                lbgi: 0.8880209, hbgi: 0.34434542,
                gvi: 1.225519, gviLevel: .veryStable, gviStability: 73.40507, gviRate: 0.11028031,
                psgBaseline: 106.388885, psgState: .stable, psgTrend: -0.26303855, psgConfidence: 30.615372,
                mage: 59.0, modd: 0.0, dawn: 59.0, streak: 1)))
        return all
    }

    func testEveryMetricMatchesTheKotlinOriginalOnEachSeries() {
        let utc = calendar(offsetHours: 0)
        for (name, points, expected) in expectations() {
            let metrics = GlucoseAdvancedAnalytics.metrics(points: points, calendar: utc)
            XCTAssertEqual(metrics.readingCount, expected.count, name)
            XCTAssertEqual(metrics.medianMgDl, expected.median, accuracy: accuracy, name)
            XCTAssertEqual(metrics.firstQuartileMgDl, expected.firstQuartile, accuracy: accuracy, name)
            XCTAssertEqual(metrics.thirdQuartileMgDl, expected.thirdQuartile, accuracy: accuracy, name)
            XCTAssertEqual(metrics.interquartileRangeMgDl, expected.thirdQuartile - expected.firstQuartile, accuracy: accuracy, name)
            XCTAssertEqual(metrics.gri.value, expected.gri, accuracy: accuracy, name)
            XCTAssertEqual(metrics.gri.zone, expected.griZone, name)
            XCTAssertEqual(metrics.gri.hypoComponent, expected.griHypo, accuracy: accuracy, name)
            XCTAssertEqual(metrics.gri.hyperComponent, expected.griHyper, accuracy: accuracy, name)
            XCTAssertEqual(metrics.risk.lbgi, expected.lbgi, accuracy: accuracy, name)
            XCTAssertEqual(metrics.risk.hbgi, expected.hbgi, accuracy: accuracy, name)
            XCTAssertEqual(metrics.gvi.value, expected.gvi, accuracy: accuracy, name)
            XCTAssertEqual(metrics.gvi.level, expected.gviLevel, name)
            XCTAssertEqual(metrics.gvi.stabilityPercent, expected.gviStability, accuracy: accuracy, name)
            XCTAssertEqual(metrics.gvi.rateOfChangeMgDlPerMinute, expected.gviRate, accuracy: accuracy, name)
            XCTAssertEqual(metrics.psg.baselineMgDl, expected.psgBaseline, accuracy: accuracy, name)
            XCTAssertEqual(metrics.psg.state, expected.psgState, name)
            XCTAssertEqual(metrics.psg.trend, expected.psgTrend, accuracy: accuracy, name)
            XCTAssertEqual(metrics.psg.confidencePercent, expected.psgConfidence, accuracy: accuracy, name)
            XCTAssertEqual(metrics.mageMgDl, expected.mage, accuracy: accuracy, name)
            XCTAssertEqual(metrics.moddMgDl, expected.modd, accuracy: accuracy, name)
            XCTAssertEqual(metrics.dawnRiseMgDl, expected.dawn, accuracy: accuracy, name)
            XCTAssertEqual(metrics.bestStreakDays, expected.streak, name)
            XCTAssertNil(metrics.comparison, name)

            // The noise-robust series: five-minute medians, lone spikes replaced, jumps limited.
            let variability = GlucoseAdvancedAnalytics.variabilitySeries(points)
            XCTAssertEqual(variability.count, expected.variabilityCount, name)
            XCTAssertEqual(variability.reduce(0) { $0 + $1.mgDl }, expected.variabilitySum, accuracy: accuracy, name)
        }
    }

    func testTheNoiseRulesChangeOnlyTheSpikesAndTheJumps() {
        // Raw sum 4442, filtered sum 4347 (Kotlin run, reference.py agrees). The lone spike 160 (reading 3) and the lone spike 150
        // (reading 27) become 100 and 95; the rise 100 -> 180 (80 mg/dL in 5 minutes) is cut to 6 mg/dL per minute, 30 per reading,
        // and so is the fall 180 -> 90.
        let raw = edgesPoints()
        let variability = GlucoseAdvancedAnalytics.variabilitySeries(raw)
        XCTAssertEqual(variability.count, raw.count)
        XCTAssertEqual(variability[3].mgDl, 100)
        XCTAssertEqual(variability[10].mgDl, 130)
        XCTAssertEqual(variability[11].mgDl, 160)
        XCTAssertEqual(variability[12].mgDl, 180)
        XCTAssertEqual(variability[20].mgDl, 150)
        XCTAssertEqual(variability[21].mgDl, 120)
        XCTAssertEqual(variability[22].mgDl, 90)
        XCTAssertEqual(variability[27].mgDl, 95)
        XCTAssertEqual(variability.map(\.mgDl).reduce(0, +), 4347)
        let changed = zip(raw, variability).enumerated().filter { $0.element.0.mgDl != $0.element.1.mgDl }.map { $0.offset }
        XCTAssertEqual(changed, [3, 10, 11, 20, 21, 27])
    }

    func testSeriesOfEightReadingsOrFewerIsLeftAlone() {
        let points = series(from: [100, 100, 100, 200, 100, 100, 100, 100], stepMinutes: 5)
        XCTAssertEqual(GlucoseAdvancedAnalytics.variabilitySeries(points), points)
    }

    func testReadingsInAnyOrderGiveTheSameMetrics() {
        let utc = calendar(offsetHours: 0)
        let ordered = GlucoseAdvancedAnalytics.metrics(points: typical14Points(), calendar: utc)
        let reversed = GlucoseAdvancedAnalytics.metrics(points: typical14Points().reversed(), calendar: utc)
        XCTAssertEqual(ordered, reversed)
    }

    func testNoReadingsGiveEmptyMetrics() {
        XCTAssertEqual(GlucoseAdvancedAnalytics.metrics(points: [], calendar: calendar(offsetHours: 0)), GlucoseAdvancedMetrics())
    }

    func testSamplesBecomeSortedPointsInMilliseconds() {
        let base = Date(timeIntervalSince1970: 1_772_409_600)
        let points = GlucoseAdvancedAnalytics.points(from: [
            (date: base.addingTimeInterval(300), mgDl: 120),
            (date: base, mgDl: 100),
            (date: base.addingTimeInterval(600), mgDl: 140)
        ])
        XCTAssertEqual(points.map(\.milliseconds), [1_772_409_600_000, 1_772_409_900_000, 1_772_410_200_000])
        XCTAssertEqual(points.map(\.mgDl), [100, 120, 140])
    }

    // MARK: Days and hours follow the time zone

    func testDawnRiseStreakAndDaysAreReadInTheLocalTimeZone() {
        // 2 March 2026 in Kyiv is UTC+2 for the whole series: the first local day starts at 22:00 UTC. Kotlin run with
        // -Duser.timezone=Europe/Kyiv (run.py second argument).
        let kyiv = calendar(offsetHours: 2)
        let typical = typical14Points()
        let typicalMetrics = GlucoseAdvancedAnalytics.metrics(points: typical, calendar: kyiv)
        XCTAssertEqual(typicalMetrics.dawnRiseMgDl, 91.0, accuracy: accuracy)
        XCTAssertEqual(typicalMetrics.bestStreakDays, 15)

        let local = GlucoseAdvancedAnalytics.localDays(typical, calendar: kyiv)
        let ranges = GlucoseAdvancedAnalytics.dayRanges(typical, days: local.days)
        let expectedDays: [(Int, Double)] = [(264, 99.242424), (288, 88.54167), (288, 95.83333), (240, 92.5), (288, 97.91667), (288, 90.625), (288, 92.36111), (288, 91.66667), (288, 100.0), (228, 100.0), (288, 98.26389), (288, 96.875), (288, 89.58333), (288, 94.79167), (24, 100.0)]
        XCTAssertEqual(ranges.count, expectedDays.count)
        for (range, expected) in zip(ranges, expectedDays) {
            XCTAssertEqual(range.readingCount, expected.0)
            XCTAssertEqual(range.inRangePercent, expected.1, accuracy: accuracy)
        }
        for (threshold, expected) in [(90.0, 10), (95.0, 4), (97.0, 3), (99.0, 2)] {
            XCTAssertEqual(GlucoseAdvancedAnalytics.bestInRangeStreak(ranges, thresholdPercent: threshold, calendar: kyiv), expected, "\(threshold)")
        }

        let minuteLocal = GlucoseAdvancedAnalytics.localDays(minute3Points(), calendar: kyiv)
        let minuteRanges = GlucoseAdvancedAnalytics.dayRanges(minute3Points(), days: minuteLocal.days)
        let expectedMinuteDays: [(Int, Double)] = [(1320, 87.045456), (1440, 86.041664), (1440, 95.208336), (120, 100.0)]
        XCTAssertEqual(minuteRanges.map(\.readingCount), expectedMinuteDays.map { $0.0 })
        for (range, expected) in zip(minuteRanges, expectedMinuteDays) {
            XCTAssertEqual(range.inRangePercent, expected.1, accuracy: accuracy)
        }
        let minuteMetrics = GlucoseAdvancedAnalytics.metrics(points: minute3Points(), calendar: kyiv)
        XCTAssertEqual(minuteMetrics.dawnRiseMgDl, 93.0, accuracy: accuracy)
        XCTAssertEqual(minuteMetrics.bestStreakDays, 4)
    }

    func testStreakThresholdsInUTC() {
        let utc = calendar(offsetHours: 0)
        let typical = typical14Points()
        let local = GlucoseAdvancedAnalytics.localDays(typical, calendar: utc)
        let ranges = GlucoseAdvancedAnalytics.dayRanges(typical, days: local.days)
        XCTAssertEqual(ranges.count, 14)
        XCTAssertEqual(ranges.map(\.readingCount), [288, 288, 288, 240, 288, 288, 288, 288, 288, 228, 288, 288, 288, 288])
        for (threshold, expected) in [(70.0, 14), (90.0, 10), (95.0, 4), (97.0, 3), (99.0, 2)] {
            XCTAssertEqual(GlucoseAdvancedAnalytics.bestInRangeStreak(ranges, thresholdPercent: threshold, calendar: utc), expected, "\(threshold)")
        }
    }

    func testTheStreakCountsOnlyConsecutiveDaysOnTarget() {
        // JugglucoNG StatsAnalyticsTests: 80, 75, 40, 90, 90, 90 gives 3; a gap in the dates breaks the run.
        let utc = calendar(offsetHours: 0)
        let first = utc.date(from: DateComponents(year: 2026, month: 3, day: 2))!
        func day(_ offset: Int, _ percent: Double) -> GlucoseDayRange {
            GlucoseDayRange(start: utc.date(byAdding: .day, value: offset, to: first)!, readingCount: 288, inRangePercent: percent)
        }
        let run = [day(0, 80), day(1, 75), day(2, 40), day(3, 90), day(4, 90), day(5, 90)]
        XCTAssertEqual(GlucoseAdvancedAnalytics.bestInRangeStreak(run, calendar: utc), 3)
        let gaps = [day(0, 90), day(1, 90), day(5, 90), day(9, 90)]
        XCTAssertEqual(GlucoseAdvancedAnalytics.bestInRangeStreak(gaps, calendar: utc), 2)
        XCTAssertEqual(GlucoseAdvancedAnalytics.bestInRangeStreak([], calendar: utc), 0)
        // Exactly 70 % counts.
        XCTAssertEqual(GlucoseAdvancedAnalytics.bestInRangeStreak([day(0, 70), day(1, 69.9)], calendar: utc), 1)
    }

    // MARK: GRI, LBGI and HBGI

    func testGriFollowsThePublishedWeighting() {
        // JugglucoNG test: 10 % very low, 10 % low, 60 % in range, 10 % high, 10 % very high.
        var values = [Double](repeating: 40, count: 10)
        values.append(contentsOf: [Double](repeating: 60, count: 10))
        values.append(contentsOf: [Double](repeating: 120, count: 60))
        values.append(contentsOf: [Double](repeating: 200, count: 10))
        values.append(contentsOf: [Double](repeating: 300, count: 10))
        let gri = GlucoseAdvancedAnalytics.glycemiaRiskIndex(values)
        XCTAssertEqual(gri.hypoComponent, 54, accuracy: 1e-9)
        XCTAssertEqual(gri.hyperComponent, 24, accuracy: 1e-9)
        XCTAssertEqual(gri.value, 78, accuracy: 1e-9)
        XCTAssertEqual(gri.zone, .d)
    }

    func testGriIsZeroInRangeAndNeverAboveOneHundred() {
        XCTAssertEqual(GlucoseAdvancedAnalytics.glycemiaRiskIndex(Array(repeating: 110.0, count: 50)).value, 0)
        let lows = GlucoseAdvancedAnalytics.glycemiaRiskIndex(Array(repeating: 40.0, count: 50))
        XCTAssertEqual(lows.value, 100)
        XCTAssertEqual(lows.zone, .e)
        XCTAssertEqual(lows.hypoComponent, 300, accuracy: 1e-9)
        XCTAssertEqual(GlucoseAdvancedAnalytics.glycemiaRiskIndex([]), GlycemiaRiskIndex())
    }

    func testGriZonesSplitAtEveryTwentyPoints() {
        XCTAssertEqual(GlycemiaRiskZone(value: 19.9), .a)
        XCTAssertEqual(GlycemiaRiskZone(value: 20), .b)
        XCTAssertEqual(GlycemiaRiskZone(value: 40), .c)
        XCTAssertEqual(GlycemiaRiskZone(value: 60), .d)
        XCTAssertEqual(GlycemiaRiskZone(value: 80), .e)
        XCTAssertEqual(GlycemiaRiskZone.allCases.map(\.letter), ["A", "B", "C", "D", "E"])
    }

    func testTheBandsAreTheConsensusLimitsAndTwoFiftyIsHigh() {
        // The fork's Statistics bands: below 54, 54 to below 70, 70 to 180, above 180 to 250, above 250. JugglucoNG counts a reading
        // of exactly 250 as very high; here it is high (one reading of 250: 0.8 x 100 = 80, Python port).
        let shares = GlucoseAdvancedAnalytics.bandShares([54, 53.9, 70, 69.9, 180, 180.1, 250, 250.1])
        XCTAssertEqual(shares, GlucoseBandShares(veryLow: 12.5, low: 25, inRange: 25, high: 25, veryHigh: 12.5))
        XCTAssertEqual(GlucoseAdvancedAnalytics.glycemiaRiskIndex([250]).value, 80, accuracy: 1e-9)
        XCTAssertEqual(GlucoseAdvancedAnalytics.glycemiaRiskIndex([250.5]).hyperComponent, 160, accuracy: 1e-9)
        XCTAssertEqual(GlucoseAdvancedAnalytics.glycemiaRiskIndex([250.5]).value, 100)
    }

    func testOtherBandsMoveTheIndex() {
        // JugglucoNG test: 68 mg/dL is a low on the consensus limits and in range for someone whose low limit is 65.
        var values = [Double](repeating: 120, count: 80)
        values.append(contentsOf: [Double](repeating: 68, count: 20))
        let personal = GlucoseMetricBands(veryLow: 58, low: 65, high: 162, veryHigh: 250)
        XCTAssertEqual(GlucoseAdvancedAnalytics.glycemiaRiskIndex(values, bands: personal).value, 0, accuracy: 1e-9)
        XCTAssertEqual(GlucoseAdvancedAnalytics.glycemiaRiskIndex(values).value, 48, accuracy: 1e-9)
    }

    func testRiskIndicesAgainstTheKotlinOriginal() {
        let expected: [(Double, Double, Double)] = [
            (40, 36.417545, 0), (50, 22.500446, 0), (66, 9.786299, 0), (112.6, 0, 1.8709447E-5), (300, 0, 33.95199)
        ]
        for (value, lbgi, hbgi) in expected {
            let risk = GlucoseAdvancedAnalytics.riskIndices(Array(repeating: value, count: 20))
            XCTAssertEqual(risk.lbgi, lbgi, accuracy: accuracy, "\(value)")
            XCTAssertEqual(risk.hbgi, hbgi, accuracy: accuracy, "\(value)")
        }
        // Depth counts for more than the number of lows: JugglucoNG test, 3.66 against 0.99.
        let deep = GlucoseAdvancedAnalytics.riskIndices([40.0] + [Double](repeating: 110, count: 9))
        let shallow = GlucoseAdvancedAnalytics.riskIndices([66.0] + [Double](repeating: 110, count: 9))
        XCTAssertEqual(deep.lbgi, 3.6577518, accuracy: accuracy)
        XCTAssertEqual(shallow.lbgi, 0.994627, accuracy: accuracy)
        XCTAssertEqual(GlucoseAdvancedAnalytics.riskIndices([]), GlucoseRiskIndices())
        XCTAssertEqual(GlucoseAdvancedAnalytics.riskIndices([0, -5]), GlucoseRiskIndices())
    }

    // MARK: MAGE, MODD

    func testMageAndModdOnTheHandMadeSeries() {
        let flat = GlucoseAdvancedAnalytics.mage(flat40Points())
        XCTAssertEqual(flat, 0)
        XCTAssertEqual(GlucoseAdvancedAnalytics.mage(swings40Points()), 60, accuracy: accuracy)
        XCTAssertEqual(GlucoseAdvancedAnalytics.mage(series(from: [100, 120, 100, 120], stepMinutes: 5)), 0, "fewer than five readings")
        XCTAssertEqual(GlucoseAdvancedAnalytics.modd(repeatingPoints()), 0, accuracy: accuracy)
        // A reading grid shifted by 1 or 3 minutes still pairs with the nearest reading a day earlier (JugglucoNG tests).
        XCTAssertEqual(GlucoseAdvancedAnalytics.modd(late1Points()), 30, accuracy: accuracy)
        XCTAssertEqual(GlucoseAdvancedAnalytics.modd(late3Points()), 30, accuracy: accuracy)
        XCTAssertEqual(GlucoseAdvancedAnalytics.modd([point(Self.startMilliseconds, 100)]), 0)
    }

    func testTheCadenceIsTheMedianGap() {
        XCTAssertEqual(GlucoseAdvancedAnalytics.cadenceMilliseconds(series(from: Array(repeating: 100, count: 20), stepMinutes: 1)), 60_000)
        XCTAssertEqual(GlucoseAdvancedAnalytics.cadenceMilliseconds(series(from: Array(repeating: 100, count: 20), stepMinutes: 5)), 300_000)
        // A two-hour sensor gap is not a cadence.
        let withGap = series(from: [100, 100], stepMinutes: 5) + series(from: [100, 100, 100], stepMinutes: 5, startMinute: 360)
        XCTAssertEqual(GlucoseAdvancedAnalytics.cadenceMilliseconds(withGap), 300_000)
        XCTAssertEqual(GlucoseAdvancedAnalytics.cadenceMilliseconds([point(0, 100), point(60_000, 100)]), 300_000)
    }

    func testDawnRiseNeedsAnOvernightLowAndALaterMorningPeak() {
        XCTAssertEqual(GlucoseAdvancedAnalytics.metrics(points: dawnPoints(), calendar: calendar(offsetHours: 0)).dawnRiseMgDl, 59, accuracy: accuracy)
        // Readings only around noon: no overnight window, no rise.
        let noon = series(from: Array(repeating: 120, count: 60), stepMinutes: 5, startMinute: 720)
        XCTAssertEqual(GlucoseAdvancedAnalytics.metrics(points: noon, calendar: calendar(offsetHours: 0)).dawnRiseMgDl, 0)
    }

    // MARK: Comparison with the period before

    func testComparisonOfTheTwoHalvesOfTheTypicalSeries() {
        let typical = typical14Points()
        let split = Self.startMilliseconds + 7 * 86_400_000
        let previous = typical.filter { $0.milliseconds < split }.map(\.mgDl)
        let current = typical.filter { $0.milliseconds >= split }.map(\.mgDl)
        let previousScalars = GlucoseAdvancedAnalytics.periodScalars(previous)
        let currentScalars = GlucoseAdvancedAnalytics.periodScalars(current)
        XCTAssertEqual(previousScalars.readingCount, 1968)
        XCTAssertEqual(previousScalars.averageMgDl, 132.24289, accuracy: accuracy)
        XCTAssertEqual(previousScalars.inRangePercent, 93.902435, accuracy: accuracy)
        XCTAssertEqual(previousScalars.cvPercent, 24.97024, accuracy: accuracy)
        XCTAssertEqual(previousScalars.griValue, 9.268293, accuracy: accuracy)
        XCTAssertEqual(currentScalars.readingCount, 1956)
        XCTAssertEqual(currentScalars.averageMgDl, 130.2316, accuracy: accuracy)
        XCTAssertEqual(currentScalars.inRangePercent, 95.756645, accuracy: accuracy)
        XCTAssertEqual(currentScalars.cvPercent, 24.937544, accuracy: accuracy)
        XCTAssertEqual(currentScalars.griValue, 7.7198367, accuracy: accuracy)

        let comparison = GlucoseAdvancedAnalytics.comparison(currentValues: current, previousValues: previous)
        XCTAssertEqual(comparison?.inRangeDelta ?? 0, 1.8542099, accuracy: accuracy)
        XCTAssertEqual(comparison?.averageDelta ?? 0, -2.0112915, accuracy: accuracy)
        XCTAssertEqual(comparison?.cvDelta ?? 0, -0.03269577, accuracy: accuracy)
        XCTAssertEqual(comparison?.griDelta ?? 0, -1.5484567, accuracy: accuracy)
        XCTAssertEqual(comparison?.previous, previousScalars)
        XCTAssertEqual(comparison?.current, currentScalars)

        // The full metrics carry the same comparison when the earlier period is given.
        let metrics = GlucoseAdvancedAnalytics.metrics(
            points: typical.filter { $0.milliseconds >= split }, previousValues: previous, calendar: calendar(offsetHours: 0)
        )
        XCTAssertEqual(metrics.comparison, comparison)
    }

    func testComparisonNeedsEnoughReadingsInBothPeriods() {
        let enough = Array(repeating: 120.0, count: 100)
        XCTAssertNotNil(GlucoseAdvancedAnalytics.comparison(currentValues: enough, previousValues: enough))
        // Fewer than 24 readings now: nothing honest to say.
        XCTAssertNil(GlucoseAdvancedAnalytics.comparison(currentValues: Array(repeating: 120.0, count: 23), previousValues: enough))
        XCTAssertNotNil(GlucoseAdvancedAnalytics.comparison(currentValues: Array(repeating: 120.0, count: 24), previousValues: enough))
        // The earlier period needs 60 % of the current readings.
        XCTAssertNil(GlucoseAdvancedAnalytics.comparison(currentValues: enough, previousValues: Array(repeating: 120.0, count: 59)))
        XCTAssertNotNil(GlucoseAdvancedAnalytics.comparison(currentValues: enough, previousValues: Array(repeating: 120.0, count: 60)))
        XCTAssertNil(GlucoseAdvancedAnalytics.compare(current: GlucosePeriodScalars(), previous: GlucoseAdvancedAnalytics.periodScalars(enough)))
        XCTAssertNil(GlucoseAdvancedAnalytics.compare(current: GlucoseAdvancedAnalytics.periodScalars(enough), previous: GlucosePeriodScalars()))
        XCTAssertEqual(GlucoseAdvancedAnalytics.periodScalars([]), GlucosePeriodScalars())
    }

    func testTheComparisonIsLimitedToPeriodsUpToNinetyDays() {
        XCTAssertEqual(GlucoseAdvancedAnalytics.maximumComparisonDays, 90)
        XCTAssertEqual(GlucoseReportPeriod.allCases.filter { $0.rawValue <= GlucoseAdvancedAnalytics.maximumComparisonDays }.map(\.rawValue), [7, 14, 30, 60, 90])
    }
}

/// CSV export. Glucose numbers: mg/dL * 0.0555 printed with one decimal (checked in Python);
/// 1_800_000_000 is 2027-01-15T08:00:00Z, so 10:00:00 at +02:00.
final class GlucoseCSVExportTests: XCTestCase {

    private let zone = TimeZone(secondsFromGMT: 7200)!
    private let date = Date(timeIntervalSince1970: 1_800_000_000)

    private func builder(usesMgDl: Bool, format: GlucoseCSVFormat) -> GlucoseCSVBuilder {
        GlucoseCSVBuilder(usesMgDl: usesMgDl, format: format, timeZone: zone)
    }

    private func treatment(_ type: TreatmentType, value: Double, duration: Double = 0, notes: String? = nil,
                           source: String? = nil) -> GlucoseCSVTreatment {
        GlucoseCSVTreatment(date: date, type: type, value: value, durationMinutes: duration, notes: notes, source: source)
    }

    /// Fields of a row whose free text has no delimiter.
    private func fields(_ line: String, _ delimiter: String) -> [String] {
        // "\r\n" is one Character in Swift, so it is removed as text rather than by count.
        line.replacingOccurrences(of: "\r\n", with: "").components(separatedBy: delimiter)
    }

    func testTheFormatFollowsTheDecimalSeparatorOfTheRegion() {
        XCTAssertEqual(GlucoseCSVFormat.forLocale(Locale(identifier: "uk_UA")), .decimalComma)
        XCTAssertEqual(GlucoseCSVFormat.forLocale(Locale(identifier: "en_US")), .decimalPoint)
    }

    func testAReadingIsWrittenInTheChosenUnitWithLocalTime() {
        let reading = GlucoseCSVReading(date: date, mgDl: 180)
        XCTAssertEqual(builder(usesMgDl: false, format: .decimalComma).line(reading), "2027-01-15;10:00:00;10,0;+02:00;;\r\n")
        XCTAssertEqual(builder(usesMgDl: false, format: .decimalPoint).line(reading), "2027-01-15,10:00:00,10.0,+02:00,,\r\n")
        XCTAssertEqual(builder(usesMgDl: true, format: .decimalComma).line(reading), "2027-01-15;10:00:00;180;+02:00;;\r\n")
    }

    func testRawAndCalibratedValuesFollowTheOffsetColumn() {
        let reading = GlucoseCSVReading(date: date, mgDl: 108, rawMgDl: 99.1, calibratedMgDl: 103)
        XCTAssertEqual(builder(usesMgDl: true, format: .decimalPoint).line(reading), "2027-01-15,10:00:00,108,+02:00,99,103\r\n")
        XCTAssertEqual(builder(usesMgDl: false, format: .decimalComma).line(reading), "2027-01-15;10:00:00;6,0;+02:00;5,5;5,7\r\n")
    }

    func testACalibrationKeepsItsCurveInTheFilesUnit() {
        let calibration = GlucoseCSVCalibration(date: date, meterMgDl: 126, sensorMgDl: 115, slope: 0.987654, interceptMgDl: -10)
        XCTAssertEqual(builder(usesMgDl: true, format: .decimalPoint).line(calibration),
                       "2027-01-15,10:00:00,126,115,0.988,-10,+02:00\r\n")
        XCTAssertEqual(builder(usesMgDl: false, format: .decimalComma).line(calibration),
                       "2027-01-15;10:00:00;7,0;6,4;0,988;-0,555;+02:00\r\n")
        // A value the sensor took itself has no curve.
        let entered = GlucoseCSVCalibration(date: date, meterMgDl: 126, sensorMgDl: nil, slope: nil, interceptMgDl: nil)
        XCTAssertEqual(builder(usesMgDl: true, format: .decimalPoint).line(entered), "2027-01-15,10:00:00,126,,,,+02:00\r\n")
    }

    func testTreatmentValuesFollowTheirType() {
        let csv = builder(usesMgDl: false, format: .decimalPoint)

        let check = fields(csv.line(treatment(.BgCheck, value: 126, source: "xDrip4iOS")), ",")
        XCTAssertEqual(check, ["2027-01-15", "10:00:00", TreatmentType.BgCheck.asString(), "7.0",
                               Texts_Common.mmol, "", "", "xDrip4iOS", "+02:00"])

        let insulin = fields(csv.line(treatment(.Insulin, value: 10.5)), ",")
        XCTAssertEqual(insulin[3], "10.5")
        XCTAssertEqual(insulin[4], TreatmentType.Insulin.unit())
        XCTAssertEqual(insulin[5], "")

        let automatic = fields(csv.line(treatment(.AutomaticBasal, value: 0.05, duration: 5)), ",")
        XCTAssertEqual(automatic[3], "0.05")
        XCTAssertEqual(automatic[5], "5")

        XCTAssertEqual(fields(csv.line(treatment(.Carbs, value: 120)), ",")[3], "120")
        XCTAssertEqual(fields(csv.line(treatment(.SiteChange, value: 0)), ",")[3], "")
    }

    func testDecimalCommaAppliesToDoses() {
        let row = fields(builder(usesMgDl: true, format: .decimalComma).line(treatment(.Insulin, value: 10.5)), ";")
        XCTAssertEqual(row[3], "10,5")
    }

    func testFreeTextIsQuotedAndNeverReadAsAFormula() {
        let comma = builder(usesMgDl: true, format: .decimalPoint)
        XCTAssertEqual(comma.textField("lunch"), "lunch")
        XCTAssertEqual(comma.textField("lunch, late"), "\"lunch, late\"")
        XCTAssertEqual(comma.textField("a \"big\" one"), "\"a \"\"big\"\" one\"")
        XCTAssertEqual(comma.textField("two\nlines"), "\"two\nlines\"")
        XCTAssertEqual(comma.textField("=1+1"), "'=1+1")
        XCTAssertEqual(comma.textField("- felt low"), "'- felt low")

        let semicolon = builder(usesMgDl: true, format: .decimalComma)
        XCTAssertEqual(semicolon.textField("lunch, late"), "lunch, late")
        XCTAssertEqual(semicolon.textField("P:20; F:15"), "\"P:20; F:15\"")
    }

    @MainActor
    func testExportWritesTheFilesAndLeavesOutWhatTheAppHides() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let core = try CoreDataManager(testModelName: ConstantsCoreData.modelName,
            persistentStoreURL: directory.appendingPathComponent("CSV.sqlite"))
        defer {
            try? core.disconnectPersistentStoresForTesting()
            try? FileManager.default.removeItem(at: directory)
        }
        let context = core.mainManagedObjectContext
        let day = 24.0 * 60 * 60
        let from = date
        let to = date.addingTimeInterval(15 * day)

        @discardableResult func reading(_ offset: TimeInterval, _ value: Double) -> BgReading {
            let entry = BgReading(timeStamp: from.addingTimeInterval(offset), sensor: nil, calibration: nil,
                rawData: value, deviceName: "CSV", nsManagedObjectContext: context)
            entry.calculatedValue = value
            return entry
        }

        // One reading in each of the three week-long windows the export reads.
        reading(0, 90)
        reading(8 * day, 126)
        reading(14 * day, 100).smoothedValue = NSNumber(value: 180)
        // Hidden by the app or outside the days: none of these is exported.
        reading(day, 200).isSuppressedByFiveMinuteCadence = true
        reading(2 * day, 20)
        reading(-60, 72)
        reading(15 * day, 72)

        let sensor = Sensor(startDate: from.addingTimeInterval(-day), nsManagedObjectContext: context)
        func calibration(_ offset: TimeInterval, bg: Double, sensorValue: Double, slope: Double, intercept: Double,
                         confidence: Double) {
            let at = from.addingTimeInterval(offset)
            _ = Calibration(timeStamp: at, sensor: sensor, bg: bg, rawValue: sensorValue, adjustedRawValue: sensorValue,
                sensorConfidence: confidence, rawTimeStamp: at, slope: slope, intercept: intercept,
                distanceFromEstimate: 0, estimateRawAtTimeOfCalibration: sensorValue, slopeConfidence: confidence,
                deviceName: "CSV", nsManagedObjectContext: context)
        }

        calibration(day, bg: 126, sensorValue: 135, slope: 1, intercept: -9, confidence: 1)
        // A row of NoCalibrator keeps only the entered value.
        calibration(2 * day, bg: 130, sensorValue: 130, slope: 0, intercept: 0, confidence: 0)
        // Outside the chosen days.
        calibration(15 * day, bg: 99, sensorValue: 99, slope: 1, intercept: 0, confidence: 1)

        _ = TreatmentEntry(date: from.addingTimeInterval(day), value: 4, treatmentType: .Insulin,
            nightscoutEventType: nil, enteredBy: nil, nsManagedObjectContext: context)
        let deleted = TreatmentEntry(date: from.addingTimeInterval(day), value: 30, treatmentType: .Carbs,
            nightscoutEventType: nil, enteredBy: nil, nsManagedObjectContext: context)
        deleted.treatmentdeleted = true
        XCTAssertTrue(core.saveChangesSynchronously())

        let manager = StatisticsManager(coreDataManager: core)
        let csv = builder(usesMgDl: true, format: .decimalPoint)
        let output = directory.appendingPathComponent("export", isDirectory: true)
        let files = try await manager.exportCSV(from: from, to: to, builder: csv, directory: output)

        XCTAssertEqual(files.map(\.lastPathComponent),
            ["xDrip_glucose_2027-01-15_2027-01-30.csv", "xDrip_calibrations_2027-01-15_2027-01-30.csv",
             "xDrip_treatments_2027-01-15_2027-01-30.csv"])
        guard files.count == 3 else { return }

        let glucose = try String(decoding: Data(contentsOf: files[0]), as: UTF8.self)
        XCTAssertTrue(glucose.hasPrefix(GlucoseCSVBuilder.byteOrderMark))
        let glucoseRows = glucose.components(separatedBy: "\r\n").dropFirst().filter { !$0.isEmpty }
            .map { $0.components(separatedBy: ",") }
        XCTAssertEqual(glucoseRows.map { $0[2] }, ["90", "126", "180"])
        // The raw and the calibrated value keep what the smoothing replaced.
        XCTAssertEqual(glucoseRows.map { $0[4] }, ["90", "126", "100"])
        XCTAssertEqual(glucoseRows.map { $0[5] }, ["90", "126", "100"])

        let calibrationFile = try String(decoding: Data(contentsOf: files[1]), as: UTF8.self)
        XCTAssertEqual(calibrationFile.components(separatedBy: "\r\n").dropFirst().filter { !$0.isEmpty },
            ["2027-01-16,10:00:00,126,135,1,-9,+02:00", "2027-01-17,10:00:00,130,,,,+02:00"])

        let treatments = try String(decoding: Data(contentsOf: files[2]), as: UTF8.self)
        let treatmentRows = treatments.components(separatedBy: "\r\n").dropFirst().filter { !$0.isEmpty }
        XCTAssertEqual(treatmentRows.count, 1)

        let empty = try await manager.exportCSV(from: to.addingTimeInterval(day), to: to.addingTimeInterval(2 * day),
            builder: csv, directory: output)
        XCTAssertTrue(empty.isEmpty)
    }
}

/// Today, chosen dates, the day calendar and the durations under the percentages. Numbers from
/// `tools/statistics_calendar_reference.py` (Europe/Kyiv: DST starts 29 March and ends 25 October 2026).
final class StatisticsDateRangeAndCalendarTests: XCTestCase {

    private var calendar = Calendar(identifier: .gregorian)
    /// 2026-12-29 10:00 in Kyiv.
    private let now = Date(timeIntervalSince1970: 1_798_531_200)

    override func setUp() {
        super.setUp()
        calendar.timeZone = TimeZone(identifier: "Europe/Kyiv")!
        calendar.firstWeekday = 2
    }

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 12) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
    }

    private func seconds(_ date: Date) -> Int {
        Int(date.timeIntervalSince1970)
    }

    func testTodayIsTheRunningDaySinceMidnight() throws {
        let window = try XCTUnwrap(StatisticsRange.today.window(now: now, calendar: calendar))
        XCTAssertEqual(seconds(window.start), 1_798_495_200)
        XCTAssertEqual(window.end, now)
        XCTAssertEqual(window.lastDay, window.start)
        XCTAssertEqual(window.dayCount, 1)
        XCTAssertTrue(window.isRunningDay)
        XCTAssertEqual(window.expectedReadings, 120)
        XCTAssertEqual(window.averagingDays, 1)
        XCTAssertNil(StatisticsRange.period(.seven).window(now: now, calendar: calendar))
    }

    func testChosenDatesAreWholeDaysInEitherOrderAndNotAfterToday() throws {
        let past = try XCTUnwrap(StatisticsRange.custom(first: date(2026, 12, 1, 15), last: date(2026, 12, 10, 8))
            .window(now: now, calendar: calendar))
        XCTAssertEqual(seconds(past.start), 1_796_076_000)
        XCTAssertEqual(seconds(past.end), 1_796_940_000)
        XCTAssertEqual(seconds(past.lastDay), 1_796_853_600)
        XCTAssertEqual(past.dayCount, 10)
        XCTAssertFalse(past.isRunningDay)
        XCTAssertEqual(past.expectedReadings, 2880)
        XCTAssertEqual(past.averagingDays, 10)

        // Swapped, with an end in the future: 27 to 29 December, cut at now.
        let swapped = GlucoseReportWindow.days(from: date(2027, 1, 5), to: date(2026, 12, 27, 23), now: now, calendar: calendar)
        XCTAssertEqual(seconds(swapped.start), 1_798_322_400)
        XCTAssertEqual(swapped.end, now)
        XCTAssertEqual(swapped.dayCount, 3)
        XCTAssertFalse(swapped.isRunningDay)
        XCTAssertEqual(swapped.expectedReadings, 696)
        XCTAssertEqual(swapped.averagingDays, 2.4166666666666665, accuracy: 1e-12)

        let oneDay = GlucoseReportWindow.days(from: date(2026, 12, 24), to: date(2026, 12, 24, 13), now: now, calendar: calendar)
        XCTAssertEqual(oneDay.dayCount, 1)
        XCTAssertFalse(oneDay.isRunningDay)
        XCTAssertEqual(oneDay.expectedReadings, 288)
    }

    func testDaysOfTheClockChangeHaveTheirOwnLength() {
        let spring = GlucoseReportWindow.days(from: date(2026, 3, 29), to: date(2026, 3, 29), now: date(2026, 4, 2, 9), calendar: calendar)
        XCTAssertEqual(seconds(spring.start), 1_774_735_200)
        XCTAssertEqual(seconds(spring.end), 1_774_818_000)
        XCTAssertEqual(spring.expectedReadings, 276)

        let autumn = GlucoseReportWindow.days(from: date(2026, 10, 25), to: date(2026, 10, 25), now: date(2026, 10, 28, 9), calendar: calendar)
        XCTAssertEqual(seconds(autumn.start), 1_792_875_600)
        XCTAssertEqual(seconds(autumn.end), 1_792_965_600)
        XCTAssertEqual(autumn.expectedReadings, 300)
        XCTAssertEqual(autumn.dayCount, 1)
    }

    func testRollingPeriodsKeepTheirLengthAndTrendBuckets() {
        let expected: [(Int, Int, GlucoseReportTrendInterval)] = [(7, 2016, .daily), (14, 4032, .daily), (90, 25920, .weekly)]
        for (days, readings, interval) in expected {
            let window = GlucoseReportWindow.rolling(days: days, now: now, calendar: calendar)
            XCTAssertEqual(window.expectedReadings, readings)
            XCTAssertEqual(window.averagingDays, Double(days))
            XCTAssertEqual(window.trendBucket.interval, interval)
        }
        XCTAssertEqual(GlucoseReportWindow.rolling(days: 30, now: now, calendar: calendar).trendBucket.interval, .threeDay)
        XCTAssertEqual(GlucoseReportWindow.rolling(days: 46, now: now, calendar: calendar).trendBucket.interval, .weekly)
        XCTAssertEqual(GlucoseReportPeriod.fourteen.rawValue, 14)
    }

    func testMeasuredTimeCountsGapsUpToFiveAndAHalfMinutes() {
        let start = Date(timeIntervalSince1970: 1_798_495_200)
        func readings(_ offsets: [TimeInterval], end: TimeInterval) -> TimeInterval {
            GlucoseReportDailySummary.measuredSeconds(dates: offsets.map { start.addingTimeInterval($0) },
                                                      end: start.addingTimeInterval(end))
        }
        XCTAssertEqual(readings((0..<12).map { Double($0) * 300 }, end: 3600), 3600)
        XCTAssertEqual(readings((0..<30).map { Double($0) * 60 }, end: 1800), 1800)
        XCTAssertEqual(readings([0, 300, 3600, 3900], end: 7200), 1260)
        XCTAssertEqual(readings([86300], end: 86400), 100)
        XCTAssertEqual(readings([], end: 0), 0)
    }

    func testDayColourBlendsFromVeryHighThroughHighToInRange() {
        func heat(_ percent: Double) -> GlucoseReportDayHeat {
            GlucoseReportDayHeat.of(inRangePercent: percent)
        }
        XCTAssertEqual(heat(100), GlucoseReportDayHeat(base: .good, blend: .good, amount: 0))
        XCTAssertEqual(heat(140), GlucoseReportDayHeat(base: .good, blend: .good, amount: 0))
        XCTAssertEqual(heat(70), GlucoseReportDayHeat(base: .good, blend: .good, amount: 0))
        XCTAssertEqual(heat(69).base, .middle)
        XCTAssertEqual(heat(69).blend, .good)
        XCTAssertEqual(heat(69).amount, 0.95, accuracy: 1e-12)
        XCTAssertEqual(heat(60), GlucoseReportDayHeat(base: .middle, blend: .good, amount: 0.5))
        XCTAssertEqual(heat(50), GlucoseReportDayHeat(base: .middle, blend: .good, amount: 0))
        XCTAssertEqual(heat(37.5), GlucoseReportDayHeat(base: .poor, blend: .middle, amount: 0.5))
        XCTAssertEqual(heat(25), GlucoseReportDayHeat(base: .poor, blend: .middle, amount: 0))
        XCTAssertEqual(heat(24.9), GlucoseReportDayHeat(base: .poor, blend: .poor, amount: 0))
        XCTAssertEqual(heat(-5), GlucoseReportDayHeat(base: .poor, blend: .poor, amount: 0))
    }

    func testCalendarShowsTheNewestMonthFirstUnderItsWeekdays() {
        // 28 November (Saturday) to 5 December 2026.
        let days = (0..<8).map { offset in
            GlucoseReportDailySummary(date: calendar.date(byAdding: .day, value: offset, to: date(2026, 11, 28, 0))!,
                                      averageMgDl: 0, targetPercentage: 0, lowPercentage: 0, highPercentage: 0, sampleCount: 0)
        }
        let mondayFirst = GlucoseReportCalendarMonth.make(days.shuffled(), calendar: calendar)
        XCTAssertEqual(mondayFirst.map(\.leadingBlanks), [1, 5])
        XCTAssertEqual(mondayFirst.map(\.days.count), [5, 3])
        XCTAssertEqual(mondayFirst.map(\.id), [date(2026, 12, 1, 0), date(2026, 11, 28, 0)])

        var sundayFirst = calendar
        sundayFirst.firstWeekday = 1
        XCTAssertEqual(GlucoseReportCalendarMonth.make(days, calendar: sundayFirst).map(\.leadingBlanks), [2, 6])

        var english = calendar
        english.locale = Locale(identifier: "en_US_POSIX")
        english.firstWeekday = 2
        XCTAssertEqual(GlucoseReportCalendarMonth.weekdaySymbols(calendar: english), ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"])
        XCTAssertTrue(GlucoseReportCalendarMonth.make([], calendar: calendar).isEmpty)
    }

    func testDayPartHoursAreTheirLengthOrTheirShareOfToday() {
        var hours = Array(repeating: GlucoseReportHourRanges(), count: 24)
        hours[1].target = 12
        hours[7].high = 6
        hours[13].target = 6
        func minutes(_ mask: Int, _ measured: Int?) -> Int {
            GlucoseReportHourRanges.minutes(hours, mask: mask, measuredMinutes: measured)
        }
        let night = GlucoseReportDayPart.night.hourMask
        let morning = GlucoseReportDayPart.morning.hourMask
        XCTAssertEqual(minutes(0, nil), 1440)
        XCTAssertEqual(minutes(night, nil), 360)
        XCTAssertEqual(minutes(night | morning, nil), 720)
        XCTAssertEqual(minutes(0, 600), 600)
        XCTAssertEqual(minutes(night, 601), 301)
        XCTAssertEqual(minutes(morning, 601), 150)
        XCTAssertEqual(minutes(GlucoseReportDayPart.evening.hourMask, 601), 0)
    }

    func testRangeDurationsShareTheDayOrTodaySoFar() {
        let distribution = GlucoseReportRangeDistribution(veryLow: 0, low: 4, target: 72, high: 24, veryHigh: 0)
        XCTAssertEqual(distribution.timeInRangeBuckets(usesMgDl: true, totalMinutes: 600).map(\.minutesPerDay), [24, 432, 144])
        XCTAssertEqual(distribution.timeInRangeBuckets(usesMgDl: true, totalMinutes: 1435).map(\.minutesPerDay), [58, 1033, 344])
        XCTAssertEqual(distribution.timeInRangeBuckets(usesMgDl: true, totalMinutes: 0).map(\.minutesPerDay), [0, 0, 0])
    }
}

/// Numbers from `tools/statistics_insights_reference.py`.
final class StatisticsEpisodeAndInsightTests: XCTestCase {

    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Kyiv")!
        calendar.firstWeekday = 2
        return calendar
    }()

    /// Monday 2026-12-07 00:00 in Kyiv.
    private let monday = Date(timeIntervalSince1970: 1_796_594_400)

    private func at(_ minutes: Int) -> Date {
        monday.addingTimeInterval(Double(minutes) * 60)
    }

    private func series(_ start: Int, _ values: [Double], step: Int = 5) -> [(date: Date, mgDl: Double)] {
        values.enumerated().map { (date: at(start + $0.offset * step), mgDl: $0.element) }
    }

    private func repeated(_ value: Double, _ count: Int) -> [Double] {
        Array(repeating: value, count: count)
    }

    /// Start and end of each episode in minutes from Monday.
    private func spans(_ episodes: [GlucoseReportEpisode]) -> [[Int]] {
        episodes.map { [Int($0.start.timeIntervalSince(monday) / 60), Int($0.end.timeIntervalSince(monday) / 60)] }
    }

    /// Readings every five minutes for `days` days, the value of each given by the hour.
    private func hourly(days: Int, _ value: (Int) -> Double) -> [(date: Date, mgDl: Double)] {
        (0..<days).flatMap { day in
            series(day * 1440, (0..<288).map { value($0 / 12) })
        }
    }

    private func average(_ samples: [(date: Date, mgDl: Double)]) -> Double {
        samples.map(\.mgDl).reduce(0, +) / Double(samples.count)
    }

    private func findings(_ samples: [(date: Date, mgDl: Double)], days: Int, average: Double, cv: Double, inRange: Double,
                          lows: GlucoseReportEpisodeSummary = GlucoseReportEpisodeSummary(),
                          highs: GlucoseReportEpisodeSummary = GlucoseReportEpisodeSummary(),
                          dayPercents: [Double] = [], delta: Double? = nil, previousInRange: Double = 0,
                          hasPatterns: Bool = false) -> [GlucoseReportFinding] {
        let comparison = delta.map {
            GlucosePeriodComparison(current: GlucosePeriodScalars(), inRangeDelta: $0, averageDelta: 0, cvDelta: 0, griDelta: 0,
                                    previous: GlucosePeriodScalars(inRangePercent: previousInRange))
        }
        return GlucoseReportFinding.make(samples: samples, start: at(0), end: at(days * 1440), averageMgDl: average, cvPercent: cv,
                                         inRangePercent: inRange, lows: lows, highs: highs, dayInRangePercents: dayPercents,
                                         comparison: comparison, hasPatterns: hasPatterns, calendar: calendar)
    }

    func testEpisodeNeedsFifteenMinutesPastTheLimit() {
        let samples = series(0, [100, 69, 60, 69, 70, 100, 100]) + series(35, [65, 65, 100])
        let episodes = GlucoseReportEpisodes.detect(samples: samples)
        XCTAssertEqual(spans(episodes), [[5, 20]])
        XCTAssertEqual(episodes.first?.kind, .low)
        XCTAssertEqual(episodes.first?.extremeMgDl, 60)
        XCTAssertEqual(episodes.first?.durationMinutes, 15)

        // A one-minute sensor: fifteen readings make fifteen minutes, fourteen do not.
        let fast = series(0, repeated(60, 15), step: 1) + series(100, repeated(60, 14), step: 1)
        XCTAssertEqual(spans(GlucoseReportEpisodes.detect(samples: fast)), [[0, 15]])
    }

    func testBriefReturnIsTheSameEpisodeAndALongGapEndsOne() {
        // Back inside for 15 minutes joins them; 20 minutes leaves two short runs, which are noise.
        let samples = series(100, [60, 100, 100, 60]) + series(300, [60, 100, 100, 100, 60])
        XCTAssertEqual(spans(GlucoseReportEpisodes.detect(samples: samples)), [[100, 120]])

        // Without readings for 50 minutes nothing is known to have gone on.
        let gap = series(400, [60, 60, 60]) + series(460, [60, 60, 60])
        XCTAssertEqual(spans(GlucoseReportEpisodes.detect(samples: gap)), [[400, 415], [460, 475]])
    }

    func testSevereOnlyPastTheVeryLimits() {
        let samples = series(600, [54, 54, 54]) + series(700, [53, 60, 60]) + series(800, [181, 250, 200])
            + series(900, [200, 251, 200]) + series(1000, [180, 180, 180])
        let episodes = GlucoseReportEpisodes.detect(samples: samples)
        XCTAssertEqual(spans(episodes), [[600, 615], [700, 715], [800, 815], [900, 915]])
        XCTAssertEqual(episodes.map(\.isSevere), [false, true, false, true])
        XCTAssertEqual(episodes.map(\.extremeMgDl), [54, 53, 250, 251])
    }

    func testCadenceIsTheMedianReadingInterval() {
        func cadence(_ minutesInSeconds: [Int]) -> TimeInterval {
            GlucoseReportEpisodes.cadence(minutesInSeconds.map { Date(timeIntervalSince1970: Double($0)) })
        }
        XCTAssertEqual(cadence([0, 60, 120, 180]), 60)
        XCTAssertEqual(cadence([0]), 300)
        XCTAssertEqual(cadence([0, 30, 60]), 300)
        XCTAssertEqual(cadence([0, 60, 120, 420, 720, 1720]), 300)
    }

    func testEpisodeFiguresOfAWeek() {
        let samples = series(60, [50, 50, 50, 100]) + series(14 * 60, repeated(200, 6) + [100])
            + series(1440 + 2 * 60, repeated(65, 4) + [100]) + series(2 * 1440 + 3 * 60, repeated(300, 40) + [100])
            + series(3 * 1440 + 90, repeated(60, 5) + [100])
        let episodes = GlucoseReportEpisodes.detect(samples: samples)
        XCTAssertEqual(spans(episodes), [[60, 75], [840, 870], [1560, 1580], [3060, 3260], [4410, 4435]])

        let lows = GlucoseReportEpisodes.summary(episodes, kind: .low, days: 7, calendar: calendar)
        XCTAssertEqual(lows.count, 3)
        XCTAssertEqual(lows.severeCount, 1)
        XCTAssertEqual(lows.medianDurationMinutes, 20)
        XCTAssertEqual(lows.longestDurationMinutes, 25)
        XCTAssertEqual(lows.totalMinutes, 60)
        XCTAssertEqual(lows.perDay, 0.42857142857142855, accuracy: 1e-12)
        XCTAssertEqual(lows.busiestBlockStartHour, 0)
        XCTAssertEqual(lows.busiestBlockCount, 3)

        let highs = GlucoseReportEpisodes.summary(episodes, kind: .high, days: 7, calendar: calendar)
        XCTAssertEqual(highs.count, 2)
        XCTAssertEqual(highs.severeCount, 1)
        XCTAssertEqual(highs.medianDurationMinutes, 200)
        XCTAssertEqual(highs.longestDurationMinutes, 200)
        XCTAssertEqual(highs.totalMinutes, 230)
        XCTAssertEqual(highs.busiestBlockStartHour, 0)
        XCTAssertEqual(highs.busiestBlockCount, 1)

        XCTAssertEqual(GlucoseReportEpisodes.summary([], kind: .low, days: 7, calendar: calendar), GlucoseReportEpisodeSummary())
    }

    func testWeekdaysStartWithTheFirstDayOfTheWeek() {
        let samples = series(0, [100, 200]) + series(7 * 1440, [50, 300]) + series(1440, [60, 110, 110]) + series(6 * 1440, [181])
        let weekdays = GlucoseReportWeekday.make(samples: samples, calendar: calendar)
        XCTAssertEqual(weekdays.map(\.weekday), [2, 3, 4, 5, 6, 7, 1])
        let monday = weekdays[0], tuesday = weekdays[1], sunday = weekdays[6]
        XCTAssertEqual(monday.ranges, GlucoseReportHourRanges(veryLow: 1, low: 0, target: 1, high: 1, veryHigh: 1))
        XCTAssertEqual(monday.averageMgDl, 162.5)
        XCTAssertEqual(monday.dayCount, 2)
        XCTAssertEqual(tuesday.ranges, GlucoseReportHourRanges(veryLow: 0, low: 1, target: 2, high: 0, veryHigh: 0))
        XCTAssertEqual(tuesday.averageMgDl, 93.33333333333333, accuracy: 1e-9)
        XCTAssertEqual(sunday.averageMgDl, 181)
        XCTAssertEqual(weekdays[2].readingCount, 0)
        XCTAssertEqual(weekdays[2].averageMgDl, 0)
    }

    func testFindingsAreOrderedAndCappedAtFive() {
        let samples = hourly(days: 3) { hour in hour < 6 ? 200 : (10...18).contains(hour) ? 120 : 130 }
        XCTAssertEqual(average(samples), 143.75)
        let result = findings(samples, days: 3, average: 143.75, cv: 40, inRange: 60,
                              lows: GlucoseReportEpisodeSummary(severeCount: 2, totalMinutes: 95),
                              highs: GlucoseReportEpisodeSummary(count: 4, longestDurationMinutes: 240),
                              dayPercents: [40, 45, 80, 80, 80, 80, 80], delta: -8, previousInRange: 70)
        XCTAssertEqual(result, [
            .severeLows(count: 2, lowMinutes: 95),
            .longHighs(longestMinutes: 240, count: 4),
            .nightDrift(nightMgDl: 200, dayMgDl: 120),
            .trendDown(points: 8, previousPercent: 70),
            .unevenDays(count: 2, days: 7)
        ])
    }

    func testSparseDataAndAPartOfTheDayThatStandsOut() {
        // Half a day of readings, high in the morning.
        let sparse = series(0, repeated(110, 48)) + series(6 * 60, repeated(180, 48)) + series(12 * 60, repeated(110, 48))
        let result = findings(sparse, days: 1, average: average(sparse), cv: 30, inRange: 80)
        XCTAssertEqual(result.count, 2)
        XCTAssertEqual(result.first, .sensorGaps(coveragePercent: 50))
        guard case .dayPartHigh(let part, let mean, let difference) = result.last else { return XCTFail("\(result)") }
        XCTAssertEqual(part, .morning)
        XCTAssertEqual(mean, 180)
        XCTAssertEqual(difference, 46.66666666666666, accuracy: 1e-9)

        let evenings = hourly(days: 3) { hour in hour < 18 ? 140 : 80 }
        XCTAssertEqual(findings(evenings, days: 3, average: 125, cv: 25, inRange: 90),
                       [.dayPartLow(part: .evening, averageMgDl: 80, differenceMgDl: 45)])
    }

    func testNightDriftNeedsMoreThanTwentyAndThenTellsTheHighNight() {
        let at140 = hourly(days: 3) { $0 < 6 ? 140 : 120 }
        XCTAssertEqual(findings(at140, days: 3, average: 125, cv: 10, inRange: 100, dayPercents: [100, 100, 100]),
                       [.dayPartHigh(part: .night, averageMgDl: 140, differenceMgDl: 15)])
        let at141 = hourly(days: 3) { $0 < 6 ? 141 : 120 }
        XCTAssertEqual(findings(at141, days: 3, average: 125.25, cv: 10, inRange: 100, dayPercents: [100, 100, 100]),
                       [.nightDrift(nightMgDl: 141, dayMgDl: 120)])
    }

    func testOnTargetOnlyWhenNothingElseIsToSay() {
        let flat = hourly(days: 4) { _ in 110 }
        let days = repeated(100, 4)
        XCTAssertEqual(findings(flat, days: 4, average: 110, cv: 0, inRange: 100, dayPercents: days),
                       [.onTarget(inRangePercent: 100, cvPercent: 0)])
        XCTAssertEqual(findings(flat, days: 4, average: 110, cv: 0, inRange: 100, dayPercents: days, hasPatterns: true), [])
        XCTAssertEqual(findings(flat, days: 4, average: 110, cv: 0, inRange: 100, dayPercents: [70, 80, 90, 100, 75]),
                       [.steadyDays(days: 5)])
    }

    func testSmallChangesAreNotFindings() {
        let flat = hourly(days: 4) { _ in 110 }
        // Under three points, and six days are too few to call uneven.
        XCTAssertEqual(findings(flat, days: 4, average: 110, cv: 40, inRange: 60, dayPercents: [40, 40, 80, 80, 80, 80],
                                delta: 2.9, previousInRange: 60),
                       [.variability(cvPercent: 40)])
        XCTAssertEqual(findings(flat, days: 4, average: 110, cv: 20, inRange: 80, delta: 3, previousInRange: 77),
                       [.trendUp(points: 3, previousPercent: 77)])
    }
}

/// The order and visibility of the Statistics cards.
final class StatisticsCardLayoutTests: XCTestCase {

    func testStoredOrderComesFirstAndNewCardsFollowInDefaultOrder() {
        let layout = StatisticsCardLayout(order: ["agp", "insights", "timeInRange", "gone", "insights"], hidden: ["weekdays", "tightRange"])
        XCTAssertEqual(layout.arranged(StatisticsCardKind.feed),
                       [.agp, .insights, .timeInRange, .summary, .dayParts, .weekdays, .episodes, .calendar, .trend, .dailyPattern,
                        .sensorAccuracy, .advanced, .skinTemperature, .restingHeartRate])
        XCTAssertEqual(layout.shown(StatisticsCardKind.feed),
                       [.agp, .insights, .timeInRange, .summary, .dayParts, .episodes, .calendar, .trend, .dailyPattern,
                        .sensorAccuracy, .advanced, .skinTemperature, .restingHeartRate])
        XCTAssertEqual(StatisticsCardLayout().shown(StatisticsCardKind.feed), StatisticsCardKind.feed)
        // The tight range shares the time in range card; every other card is on the screen once.
        XCTAssertEqual(StatisticsCardKind.feed.count, StatisticsCardKind.allCases.count - 1)
        XCTAssertEqual(Set(StatisticsCardKind.feed), Set(StatisticsCardKind.allCases).subtracting([.tightRange]))
    }

    func testZonesAddUpToTheWholeNumbersOfTheReport() {
        // 4% low, 68% in range and 28% high, as the three columns show them.
        let distribution = GlucoseReportRangeDistribution(veryLow: 1, low: 3, target: 68, high: 22, veryHigh: 6)
        let zones = distribution.zones(totalMinutes: 1440, splitsEnds: true)
        XCTAssertEqual(zones.map(\.percent), [1, 3, 68, 22, 6])
        XCTAssertEqual(zones.map(\.minutes), [15, 43, 979, 317, 86])
        XCTAssertEqual(zones.reduce(0) { $0 + $1.minutes }, 1440)

        // A low that rounds to nothing is still told.
        let rare = GlucoseReportRangeDistribution(veryLow: 0.2, low: 0.2, target: 80, high: 19.6, veryHigh: 0).zones(totalMinutes: 1440, splitsEnds: true)
        XCTAssertEqual(rare.map(\.percentText), ["<1%", "<1%", "80%", "20%", "0%"])

        let tight = GlucoseReportRangeDistribution.tightRange(below: 4, target: 46, above: 50).zones(totalMinutes: 1440, splitsEnds: false)
        XCTAssertEqual(tight.map(\.percent), [4, 46, 50])
    }

    func testNewOrderOfOnePageKeepsTheOther() {
        var layout = StatisticsCardLayout(order: ["calendar", "agp"])
        layout.setOrder([.insights, .timeInRange])
        XCTAssertEqual(layout.order, ["calendar", "agp", "insights", "timeInRange"])
        layout.setOrder([.timeInRange, .insights])
        XCTAssertEqual(layout.order, ["calendar", "agp", "timeInRange", "insights"])
        layout.setShown(false, .agp)
        layout.setShown(false, .trend)
        layout.setShown(true, .trend)
        XCTAssertEqual(layout.hidden, ["agp"])
    }

    func testLayoutIsKeptInUserDefaults() throws {
        let name = "StatisticsCardLayoutTests-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        addTeardownBlock { defaults.removePersistentDomain(forName: name) }
        XCTAssertEqual(StatisticsCardLayout(defaults: defaults), StatisticsCardLayout())
        let chosen = StatisticsCardLayout(order: ["summary", "weekdays"], hidden: ["episodes", "agp"])
        chosen.save(to: defaults)
        XCTAssertEqual(StatisticsCardLayout(defaults: defaults), chosen)
    }

    func testPairsStandSideBySideOnlyWhenNextToEachOther() {
        XCTAssertEqual(StatisticsCardKind.rows([.timeInRange, .dayParts, .dailyPattern, .trend, .summary]),
                       [[.timeInRange], [.dayParts], [.dailyPattern, .trend], [.summary]])
        XCTAssertEqual(StatisticsCardKind.rows([.trend, .dayParts, .dailyPattern]),
                       [[.trend], [.dayParts], [.dailyPattern]])
    }
}

/// The pages of the longer PDF report. Numbers from `tools/report_detail_reference.py`.
final class GlucoseReportDetailTests: XCTestCase {

    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Kyiv")!
        return calendar
    }()

    /// Monday 2026-12-07 00:00 in Kyiv.
    private let monday = Date(timeIntervalSince1970: 1_796_594_400)

    private func at(_ minutes: Int) -> Date {
        monday.addingTimeInterval(Double(minutes) * 60)
    }

    private func series(_ values: [Double], step: Int = 5) -> [(date: Date, mgDl: Double)] {
        values.enumerated().map { (date: at($0.offset * step), mgDl: $0.element) }
    }

    private let every: GlucoseReportSections = [.lastSevenDays, .dailySummary, .patterns, .everyDay, .dataTables, .insulinDelivery]

    func testStandardReportLeavesOutTheLongSections() {
        XCTAssertFalse(GlucoseReportSections.standard.contains(.everyDay))
        XCTAssertFalse(GlucoseReportSections.standard.contains(.dataTables))
        XCTAssertEqual(
            GlucoseReportPage.plan(sections: .standard, paperSize: .a4, hasReadings: true, chartDayCount: 30, logDayCount: 30,
                                   hasInsulinDelivery: false),
            [.summary, .lastSevenDays, .dailySummary, .patterns])
    }

    func testEveryPartOnA4() {
        XCTAssertEqual(
            GlucoseReportPage.plan(sections: every, paperSize: .a4, hasReadings: true, chartDayCount: 30, logDayCount: 30,
                                   hasInsulinDelivery: true),
            [.summary, .lastSevenDays, .dailySummary, .patterns, .dayCharts(0..<30), .hourlyTables, .dayLog(0..<30), .insulinDelivery])
    }

    func testLetterHoldsTheSameChartsAndRows() {
        XCTAssertEqual(
            GlucoseReportPage.plan(sections: [.everyDay, .dataTables], paperSize: .usLetter, hasReadings: true, chartDayCount: 30,
                                   logDayCount: 90, hasInsulinDelivery: true),
            [.summary, .dayCharts(0..<30), .hourlyTables, .dayLog(0..<35), .dayLog(35..<70), .dayLog(70..<90)])
    }

    func testAPageHoldsSixCalendarWeeks() {
        // 90 days from Saturday 3 October 2026, weeks from Monday: two days, twelve whole weeks and four days.
        var calendar = calendar
        calendar.firstWeekday = 2
        let first = calendar.date(from: DateComponents(year: 2026, month: 10, day: 3))!
        let days = (0..<90).map { calendar.date(byAdding: .day, value: $0, to: first)! }
        let weeks = GlucoseReportDetail.weekRanges(of: days, calendar: calendar)
        XCTAssertEqual(weeks.count, 14)
        XCTAssertEqual(weeks.first, 0..<2)
        XCTAssertEqual(weeks.last, 86..<90)
        XCTAssertEqual(
            GlucoseReportPage.plan(sections: [.everyDay], paperSize: .a4, hasReadings: true, chartDayCount: 90, logDayCount: 90,
                                   hasInsulinDelivery: false, chartWeeks: weeks),
            [.summary, .dayCharts(0..<37), .dayCharts(37..<79), .dayCharts(79..<90)])
        // A week without readings takes no row.
        XCTAssertEqual(GlucoseReportDetail.weekRanges(of: [days[0], days[1], days[20]], calendar: calendar), [0..<2, 2..<3])
        XCTAssertEqual(GlucoseReportDetail.weekRanges(of: [], calendar: calendar), [])
    }

    func testThePersonalReportIsOnePage() {
        XCTAssertEqual(
            GlucoseReportPage.plan(sections: every, paperSize: .a4, hasReadings: true, chartDayCount: 90, logDayCount: 90,
                                   hasInsulinDelivery: true, kind: .personal),
            [.personal])
    }

    func testNoReadingsMeansNoPagesAboutThem() {
        XCTAssertEqual(
            GlucoseReportPage.plan(sections: every, paperSize: .a4, hasReadings: false, chartDayCount: 0, logDayCount: 0,
                                   hasInsulinDelivery: false),
            [.summary, .lastSevenDays, .dailySummary])
        XCTAssertEqual(
            GlucoseReportPage.plan(sections: [], paperSize: .a4, hasReadings: true, chartDayCount: 5, logDayCount: 5,
                                   hasInsulinDelivery: true),
            [.summary])
    }

    func testHourStatistics() {
        let samples = series((0..<576).map { 60 + Double(($0 * 7) % 200) })
        let hours = GlucoseReportDetail.hourStatistics(samples: samples, calendar: calendar)
        XCTAssertEqual(hours.count, 24)
        let expected: [(hour: Int, median: Double, p10: Double, p25: Double, p75: Double, p90: Double, inRange: Double)] = [
            (0, 106.5, 74.6, 86.75, 126.25, 138.4, 91.66666666666666),
            (13, 198.5, 166.6, 178.75, 218.25, 230.4, 29.166666666666668),
            (23, 217.5, 69.6, 165.25, 237.25, 249.4, 12.5)
        ]
        for row in expected {
            let hour = hours[row.hour]
            XCTAssertEqual(hour.count, 24)
            XCTAssertEqual(hour.medianMgDl, row.median, accuracy: 0.0001)
            XCTAssertEqual(hour.p10MgDl, row.p10, accuracy: 0.0001)
            XCTAssertEqual(hour.p25MgDl, row.p25, accuracy: 0.0001)
            XCTAssertEqual(hour.p75MgDl, row.p75, accuracy: 0.0001)
            XCTAssertEqual(hour.p90MgDl, row.p90, accuracy: 0.0001)
            XCTAssertEqual(hour.inRangePercentage, row.inRange, accuracy: 0.0001)
        }
    }

    func testThresholdExposures() {
        let values: [Double] = [100, 65, 65, 65, 50, 50, 50, 65, 100, 100, 100, 100, 200, 200, 200, 260, 260, 260, 200,
                                100, 100, 100, 66, 66, 100]
        let rows = GlucoseReportDetail.thresholdExposures(samples: series(values), days: 2, cadence: 300)
        XCTAssertEqual(rows.map(\.limitMgDl), [54, 70, 180, 250])
        XCTAssertEqual(rows.map(\.isLow), [true, true, false, false])
        XCTAssertEqual(rows.map(\.episodes), [1, 1, 1, 1])
        XCTAssertEqual(rows.map(\.averageMinutes), [15, 35, 35, 15])
        XCTAssertEqual(rows.map(\.perDay), [0.5, 0.5, 0.5, 0.5])
        XCTAssertEqual(rows[0].hoursPerDay, 0.125, accuracy: 0.0001)
        XCTAssertEqual(rows[1].hoursPerDay, 0.2916666666666667, accuracy: 0.0001)
    }

    func testAGapBreaksTheTraceOfADay() {
        let samples = [(date: at(0), mgDl: 100.0), (date: at(5), mgDl: 65.0), (date: at(10), mgDl: 200.0),
                       (date: at(40), mgDl: 150.0), (date: at(60), mgDl: 150.0)]
        let detail = GlucoseReportDetail.make(samples: samples, firstDay: monday, lastDay: monday, averagingDays: 1, calendar: calendar)
        XCTAssertEqual(detail.daysWithReadings, 1)
        let day = detail.dayCharts.first
        XCTAssertEqual(day?.segments.map { $0.map(\.minuteOfDay) }, [[0, 5, 10], [40, 60]])
        XCTAssertEqual(day?.averageMgDl, 133)
        XCTAssertEqual(day?.lowPercentage, 20)
        XCTAssertEqual(day?.targetPercentage, 60)
        XCTAssertEqual(day?.highPercentage, 20)
    }

    func testDayChartsKeepTheLatestNinetyDaysOfTheReport() {
        // One reading at noon for 97 days; the first and the last are outside the report's days.
        let samples = (0..<97).map { (date: at($0 * 1440 + 720), mgDl: 100.0) }
        let detail = GlucoseReportDetail.make(
            samples: samples,
            firstDay: calendar.date(byAdding: .day, value: 1, to: monday)!,
            lastDay: calendar.date(byAdding: .day, value: 95, to: monday)!,
            averagingDays: 95, calendar: calendar)
        XCTAssertEqual(detail.daysWithReadings, 95)
        XCTAssertEqual(detail.dayCharts.count, GlucoseReportDetail.maximumChartDays)
        XCTAssertEqual(detail.dayCharts.first?.date, calendar.date(byAdding: .day, value: 6, to: monday))
        XCTAssertEqual(detail.dayCharts.last?.date, calendar.date(byAdding: .day, value: 95, to: monday))
        XCTAssertEqual(GlucoseReportDetail.make(samples: [], firstDay: monday, lastDay: monday, averagingDays: 1), GlucoseReportDetail())
    }

    func testCoverageOfADay() {
        func summary(minutes: Int) -> GlucoseReportDailySummary {
            GlucoseReportDailySummary(date: monday, averageMgDl: 100, targetPercentage: 100, lowPercentage: 0, highPercentage: 0,
                                      sampleCount: 1, measuredMinutes: minutes)
        }
        let twoDays = calendar.date(byAdding: .day, value: 2, to: monday)!
        XCTAssertEqual(GlucoseReportDetail.coveragePercentage(of: summary(minutes: 720), periodEnd: twoDays, calendar: calendar), 50)
        // The running day counts up to the end of the report.
        XCTAssertEqual(GlucoseReportDetail.coveragePercentage(of: summary(minutes: 360), periodEnd: at(720), calendar: calendar), 50)
        XCTAssertEqual(GlucoseReportDetail.coveragePercentage(of: summary(minutes: 800), periodEnd: at(720), calendar: calendar), 100)
    }

    func testHoursOfADayAreNamedByTimePastTheLimits() {
        // Twelve readings an hour: two low ones are less than 15 minutes, three are enough; high needs half of the hour.
        let hours: [[Double]] = [
            Array(repeating: 100, count: 10) + [65, 65],
            Array(repeating: 100, count: 9) + [65, 65, 65],
            Array(repeating: 100, count: 9) + [50, 50, 50],
            Array(repeating: 100, count: 9) + [65, 65, 50],
            Array(repeating: 100, count: 7) + Array(repeating: 200, count: 5),
            Array(repeating: 100, count: 6) + Array(repeating: 200, count: 6),
            Array(repeating: 200, count: 6) + Array(repeating: 260, count: 6)
        ]
        let states = GlucoseReportDetail.hourStates(samples: series(hours.flatMap { $0 }), cadence: 300, calendar: calendar)
        XCTAssertEqual(Array(states.prefix(8)), [.inRange, .low, .veryLow, .low, .inRange, .high, .veryHigh, .noData])
        XCTAssertEqual(states.count, 24)
        // A reading every minute: 14 low ones are not 15 minutes.
        let minutes = Array(repeating: 100.0, count: 46) + Array(repeating: 65.0, count: 14)
        XCTAssertEqual(GlucoseReportDetail.hourStates(samples: series(minutes, step: 1), cadence: 60, calendar: calendar).first, .inRange)
        XCTAssertEqual(GlucoseReportDetail.hourStates(samples: series(minutes + [65], step: 1), cadence: 60, calendar: calendar).first, .inRange)
        XCTAssertEqual(GlucoseReportDetail.hourStates(samples: series([65.0] + minutes, step: 1), cadence: 60, calendar: calendar).first, .inRange)
        XCTAssertEqual(GlucoseReportDetail.hourStates(samples: series(Array(repeating: 65.0, count: 15), step: 1), cadence: 60, calendar: calendar).first, .low)
    }

    func testDaysPastTheLimitsByHour() {
        let first = series([50, 65, 200]), second = series([65, 260, 200]), third = series([100, 100])
        let hours = GlucoseReportDetail.hourDays([first, second, third], calendar: calendar)
        XCTAssertEqual(hours.count, 24)
        XCTAssertEqual(hours[0], GlucoseReportHourDays(veryLow: 1, low: 1, high: 1, veryHigh: 1))
        XCTAssertEqual(hours[1], GlucoseReportHourDays())
    }

    func testCarbsWithinHalfAnHourAreOneMeal() {
        let meals = GlucoseReportDetail.meals([(date: at(31), grams: 5), (date: at(0), grams: 20), (date: at(30), grams: 10), (date: at(90), grams: 0)])
        XCTAssertEqual(meals, [GlucoseReportMeal(date: at(0), grams: 30), GlucoseReportMeal(date: at(31), grams: 5)])
    }

    func testATraceOfEveryMinuteKeepsItsExtremes() {
        let points = [100, 101, 99, 102, 100, 65, 66, 64, 66, 65, 120].enumerated().map {
            GlucoseReportDayChart.Point(minuteOfDay: $0.offset, mgDl: Double($0.element))
        }
        let thinned = GlucoseReportDetail.thinned(points)
        XCTAssertEqual(thinned.map(\.minuteOfDay), [2, 3, 6, 7, 10])
        XCTAssertEqual(thinned.map(\.mgDl), [99, 102, 66, 64, 120])
    }

    func testTheReportCoversWholeDaysBeforeToday() {
        // 3 November 2026, 10:00: the clock went back on 25 October.
        let now = calendar.date(from: DateComponents(year: 2026, month: 11, day: 3, hour: 10))!
        let window = GlucoseReportWindow.completeDays(14, now: now, calendar: calendar)
        XCTAssertEqual(window.start, calendar.date(from: DateComponents(year: 2026, month: 10, day: 20)))
        XCTAssertEqual(window.end, calendar.date(from: DateComponents(year: 2026, month: 11, day: 3)))
        XCTAssertEqual(window.lastDay, calendar.date(from: DateComponents(year: 2026, month: 11, day: 2)))
        XCTAssertEqual(window.dayCount, 14)
        XCTAssertFalse(window.isRunningDay)
        XCTAssertEqual(window.end.timeIntervalSince(window.start), 14 * 86_400 + 3600)
    }

    func testTheRepeatedHourIsALineOfItsOwn() {
        let day = calendar.date(from: DateComponents(year: 2026, month: 10, day: 25))!
        let samples = (0..<300).map { (date: day.addingTimeInterval(Double($0) * 300), mgDl: 100.0) }
        let chart = GlucoseReportDetail.dayChart(date: day, samples: samples, cadence: 300, calendar: calendar)
        XCTAssertEqual(chart.segments.map(\.count), [48, 252])
        XCTAssertEqual(chart.segments.last?.first?.minuteOfDay, 180)
    }

    func testMeasuredTimeOfSensorsWithOtherIntervals() {
        func measured(step: Int, count: Int) -> TimeInterval {
            let dates = (0..<count).map { at($0 * step) }
            return GlucoseReportDailySummary.measuredSeconds(
                dates: dates, end: at(1440), maximumGap: GlucoseReportDailySummary.readingGap(cadence: GlucoseReportEpisodes.cadence(dates)))
        }
        // Every minute for six hours is a quarter of the day, though it is more than 288 readings.
        XCTAssertEqual(measured(step: 1, count: 360), 359 * 60 + 330)
        XCTAssertEqual(measured(step: 5, count: 288), 86_400)
        XCTAssertEqual(measured(step: 15, count: 96), 86_400)
    }

    func testMidnightOfTheProfileIsOneMoment() {
        func point(_ minute: Int, _ value: Double) -> GlucoseReportAGPPoint {
            GlucoseReportAGPPoint(minuteOfDay: minute, p5MgDl: value, p25MgDl: value, medianMgDl: value, p75MgDl: value, p95MgDl: value)
        }
        let whole = (0..<48).map { point($0 * 30 + 15, $0 == 0 ? 130 : $0 == 47 ? 160 : 100) }
        let shown = GlucoseReportAGPDisplayPoints.smoothedDisplayPoints(from: whole)
        XCTAssertEqual(shown.count, 50)
        XCTAssertEqual(shown.map(\.minuteOfDay).prefix(3), [0, 15, 45])
        XCTAssertEqual(shown.last?.minuteOfDay, 1440)
        // (160 + 130 + 100) / 3 on both sides.
        XCTAssertEqual(shown[1].medianMgDl, 130, accuracy: 1e-9)
        XCTAssertEqual(shown[48].medianMgDl, 130, accuracy: 1e-9)
        XCTAssertEqual(shown[0].medianMgDl, 130, accuracy: 1e-9)
        XCTAssertEqual(shown[49].medianMgDl, 130, accuracy: 1e-9)
    }

    // MARK: Pages

    private func allTexts(_ marks: [GlucoseReportMark]) -> [(text: String, x: Double, width: Double)] {
        marks.flatMap { mark -> [(text: String, x: Double, width: Double)] in
            switch mark {
            case let .text(string, x, _, size, _, _): return [(string, x, Double(string.count) * size * 0.56)]
            case let .clipped(_, inner): return allTexts(inner)
            default: return []
            }
        }
    }

    private func makeComposer(days: Int, kind: GlucoseReportKind, usesMgDl: Bool, language: GlucoseReportLanguage) -> (GlucoseReportPageComposer, [GlucoseReportPage]) {
        let window = GlucoseReportWindow.completeDays(days, now: calendar.date(byAdding: .day, value: days, to: monday)!, calendar: calendar)
        // A low every night and a very high every evening.
        let samples = (0 ..< days * 288).map { index -> (date: Date, mgDl: Double) in
            let hour = index % 288 / 12
            return (at(index * 5), hour == 3 ? 50 : hour == 20 ? 260 : hour == 9 ? 190 : 110)
        }
        let summaries = (0..<days).map { day -> GlucoseReportDailySummary in
            GlucoseReportDailySummary(
                date: calendar.date(byAdding: .day, value: day, to: monday)!, averageMgDl: 117, targetPercentage: 87.5, lowPercentage: 100 / 24, highPercentage: 200 / 24,
                sampleCount: 288, minimumMgDl: 50, maximumMgDl: 260, measuredMinutes: 1440,
                ranges: GlucoseReportHourRanges(veryLow: 12, low: 0, target: 252, high: 12, veryHigh: 12), standardDeviationMgDl: 37)
        }
        let insights = GlucoseReportInsights.make(samples: samples, carbs: [], calendar: calendar)
        let episodes = GlucoseReportEpisodes.detect(samples: samples)
        let analytics = GlucoseReportAnalytics(
            periodStart: window.start, periodEnd: window.end, firstReading: samples.first?.date, lastReading: samples.last?.date,
            sampleCount: samples.count, dataCapturePercentage: 100, readingsPerDay: 288, usesMgDl: usesMgDl, averageMgDl: 117,
            standardDeviationMgDl: 37, coefficientOfVariation: 31.6, gmiPercentage: GlucoseReportClinicalMath.gmiPercentage(forAverageMgDl: 117),
            rangeDistribution: GlucoseReportRangeDistribution(veryLow: 4.2, low: 0, target: 87.5, high: 4.2, veryHigh: 4.1),
            tightRangeDistribution: .tightRange(below: 4.2, target: 87.5, above: 8.3), agpPoints: [], dailyGlucoseProfiles: [],
            dailySummaries: summaries, trendPoints: [], sensorCount: 1, averageSensorDuration: nil, calibrationCount: 0, aidAnalytics: nil,
            lowEventCount: days, veryLowEventCount: days, highEventCount: 2 * days, veryHighEventCount: days,
            hourlyRanges: GlucoseReportHourRanges.make(samples: samples, calendar: calendar), insights: insights, episodes: episodes,
            lowEpisodes: GlucoseReportEpisodes.summary(episodes, kind: .low, days: Double(days), calendar: calendar),
            highEpisodes: GlucoseReportEpisodes.summary(episodes, kind: .high, days: Double(days), calendar: calendar),
            weekdays: GlucoseReportWeekday.make(samples: samples, calendar: calendar))
        let detail = GlucoseReportDetail.make(samples: samples, firstDay: monday, lastDay: window.lastDay, averagingDays: Double(days), calendar: calendar)
        let configuration = GlucoseReportConfiguration(
            patientName: "QA", patientID: "", period: .fourteen, aidPeriod: .notIncluded, paperSize: .a4, language: language, window: window,
            sections: every, kind: kind)
        let pages = GlucoseReportPage.plan(sections: every, paperSize: .a4, hasReadings: true, chartDayCount: detail.dayCharts.count, logDayCount: days,
                                           hasInsulinDelivery: false, kind: kind, chartWeeks: detail.chartWeeks)
        return (GlucoseReportPageComposer(configuration: configuration, analytics: analytics, detail: detail, generatedAt: window.end, source: "Sensor",
                                          application: "App 1.0", calendar: calendar, measure: { text, size, _ in Double(text.count) * size * 0.56 }), pages)
    }

    /// Nothing runs over the footer or the edge of the paper, whatever the length of the report, its language or unit.
    func testEveryPageFitsOnItsPaper() {
        for days in [1, 7, 14, 30, 60, 90] {
            for kind in GlucoseReportKind.allCases {
                for (language, usesMgDl) in [(GlucoseReportLanguage.ukrainian, false), (.english, true)] {
                    var (composer, pages) = makeComposer(days: days, kind: kind, usesMgDl: usesMgDl, language: language)
                    for (index, page) in pages.enumerated() {
                        let marks = composer.compose(page, number: index + 1, count: pages.count)
                        XCTAssertLessThanOrEqual(composer.bottom, GlucoseReportPageComposer.contentLimit, "\(days) \(kind) \(page)")
                        for item in allTexts(marks) {
                            XCTAssertGreaterThanOrEqual(item.x, 20, "\(days) \(page) \(item.text)")
                            XCTAssertLessThanOrEqual(item.x + item.width, GlucoseReportPageComposer.pageWidth - 20, "\(days) \(page) \(item.text)")
                        }
                    }
                }
            }
        }
    }

    func testTheSummaryNamesItsFiguresInTheChosenUnitAndLanguage() {
        var (ukrainian, pages) = makeComposer(days: 14, kind: .doctor, usesMgDl: false, language: .ukrainian)
        let first = allTexts(ukrainian.compose(pages[0], number: 1, count: pages.count)).map(\.text)
        for text in ["6,5", "ммоль/л", "нижче 3,0", "3,0–3,8", "3,9–10,0", "10,1–13,9", "вище 13,9", "87,5%", "31,6%", "1 з \(pages.count)"] {
            XCTAssertTrue(first.contains(text), text)
        }
        XCTAssertTrue(first.contains { $0.hasSuffix(", 14 повних днів") })
        XCTAssertFalse(first.contains { $0.contains("mmol") || $0.contains("Median") })

        var (english, englishPages) = makeComposer(days: 14, kind: .doctor, usesMgDl: true, language: .english)
        let second = allTexts(english.compose(englishPages[0], number: 1, count: englishPages.count)).map(\.text)
        for text in ["117", "mg/dL", "below 54", "54–69", "70–180", "181–250", "above 250", "87.5%"] {
            XCTAssertTrue(second.contains(text), text)
        }
    }

    func testThePersonalPageTellsWhatRepeats() {
        var (composer, pages) = makeComposer(days: 14, kind: .personal, usesMgDl: false, language: .ukrainian)
        XCTAssertEqual(pages, [.personal])
        let texts = allTexts(composer.compose(.personal, number: 1, count: 1)).map(\.text)
        for text in ["Мої 14 днів", "Низька вночі", "Дуже висока увечері", "14 з 14 днів", "Починалася між 02:00 і 04:00"] {
            XCTAssertTrue(texts.contains(text), text)
        }
    }

    func testAReportWithoutReadingsSaysSo() {
        let window = GlucoseReportWindow.completeDays(14, now: monday, calendar: calendar)
        let analytics = GlucoseReportAnalytics(
            periodStart: window.start, periodEnd: window.end, firstReading: nil, lastReading: nil, sampleCount: 0, dataCapturePercentage: 0,
            readingsPerDay: 0, usesMgDl: false, averageMgDl: 0, standardDeviationMgDl: 0, coefficientOfVariation: 0, gmiPercentage: 0,
            rangeDistribution: GlucoseReportRangeDistribution(veryLow: 0, low: 0, target: 0, high: 0, veryHigh: 0),
            tightRangeDistribution: .tightRange(below: 0, target: 0, above: 0), agpPoints: [], dailyGlucoseProfiles: [], dailySummaries: [],
            trendPoints: [], sensorCount: 0, averageSensorDuration: nil, calibrationCount: 0, aidAnalytics: nil, lowEventCount: 0,
            veryLowEventCount: 0, highEventCount: 0, veryHighEventCount: 0)
        let configuration = GlucoseReportConfiguration(patientName: "", patientID: "", period: .fourteen, aidPeriod: .notIncluded, paperSize: .a4,
                                                       language: .ukrainian, window: window)
        var composer = GlucoseReportPageComposer(configuration: configuration, analytics: analytics, detail: GlucoseReportDetail(), generatedAt: monday,
                                                 source: "Sensor", application: "App 1.0", calendar: calendar, measure: { text, size, _ in Double(text.count) * size * 0.56 })
        for page in [GlucoseReportPage.summary, .lastSevenDays, .dailySummary, .personal] {
            let texts = allTexts(composer.compose(page, number: 1, count: 4)).map(\.text)
            XCTAssertTrue(texts.contains("За цей період немає показників."), "\(page)")
        }
    }
}

/// The map of episodes, the meal beside a high and the marks under the day's curve.
final class StatisticsEpisodeScreenTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    /// Thursday 31 December 2026, 00:00 UTC.
    private let day = Date(timeIntervalSince1970: 1_798_675_200)

    private func at(_ hour: Double) -> Date { day.addingTimeInterval(hour * 3600) }

    private func episode(_ kind: GlucoseReportEpisode.Kind, from start: Double, to end: Double, severe: Bool = false) -> GlucoseReportEpisode {
        GlucoseReportEpisode(kind: kind, start: at(start), end: at(end), extremeMgDl: kind == .low ? 60 : 200, isSevere: severe)
    }

    func testAnEpisodeStandsAtItsTimeOfDay() {
        let rows = StatisticsEpisodeMap.rows([episode(.high, from: 18.5, to: 21, severe: true)], days: [day, at(-24)], calendar: calendar)
        XCTAssertEqual(rows.map(\.day), [day, at(-24)])
        XCTAssertEqual(rows[0].bars, [StatisticsEpisodeMap.Bar(start: 1110, end: 1260, kind: .high, isSevere: true)])
        XCTAssertEqual(rows[1].bars, [])
    }

    func testAnEpisodeOverMidnightIsInBothDays() {
        let rows = StatisticsEpisodeMap.rows([episode(.low, from: -1, to: 2)], days: [day, at(-24)], calendar: calendar)
        XCTAssertEqual(rows[0].bars, [StatisticsEpisodeMap.Bar(start: 0, end: 120, kind: .low, isSevere: false)])
        XCTAssertEqual(rows[1].bars, [StatisticsEpisodeMap.Bar(start: 1380, end: 1440, kind: .low, isSevere: false)])
    }

    func testAHighIsGivenTheLastMealBeforeIt() {
        let high = episode(.high, from: 18.5, to: 21)
        let carbs = [StatisticsMeal(date: at(18.25), grams: 12), StatisticsMeal(date: at(18), grams: 50),
                     StatisticsMeal(date: at(16), grams: 20), StatisticsMeal(date: at(19), grams: 30)]
        XCTAssertEqual(StatisticsMeal.before(high, carbs: carbs), StatisticsMeal(date: at(18), grams: 62))
        XCTAssertNil(StatisticsMeal.before(high, carbs: [StatisticsMeal(date: at(15), grams: 40)]))
        XCTAssertNil(StatisticsMeal.before(episode(.low, from: 18.5, to: 19), carbs: carbs))
    }

    func testAMealAndItsBolusShareAMark() {
        let marks = StatisticsDayMark.make([(date: at(13.1), carbs: 0, bolus: 5), (date: at(13), carbs: 50, bolus: 0),
                                            (date: at(9), carbs: 45, bolus: 4.5), (date: at(20), carbs: 0, bolus: 0)])
        XCTAssertEqual(marks, [StatisticsDayMark(date: at(9), carbs: 45, bolus: 4.5), StatisticsDayMark(date: at(13), carbs: 50, bolus: 5)])
    }
}

/// The page counts of the report's setup screen come from the plan of the report itself.
final class ReportPageCountTests: XCTestCase {
    func testTheSummaryIsAlwaysCounted() {
        XCTAssertEqual(ReportPageCount.total([], period: .fourteen, paperSize: .a4), 1)
        XCTAssertEqual(ReportPageCount.total([.lastSevenDays, .dailySummary, .patterns], period: .fourteen, paperSize: .a4), 4)
    }

    func testASectionIsCountedWithoutTheSummary() {
        XCTAssertEqual(ReportPageCount.of(.lastSevenDays, period: .ninety, paperSize: .a4), 1)
        let charts = GlucoseReportPage.chartsPerPage(.a4), rows = GlucoseReportPage.logRowsPerPage(.a4)
        XCTAssertEqual(ReportPageCount.of(.everyDay, period: .oneYear, paperSize: .a4), (90 + charts - 1) / charts)
        XCTAssertEqual(ReportPageCount.of(.dataTables, period: .ninety, paperSize: .a4), 1 + (90 + rows - 1) / rows)
    }

    func testOnlySectionsThatFollowTheReadingsAreUpperLimits() {
        XCTAssertFalse(ReportPageCount.dependsOnReadings(.patterns))
        XCTAssertTrue(ReportPageCount.dependsOnReadings(.everyDay))
        XCTAssertTrue(ReportPageCount.dependsOnReadings(.dataTables))
    }
}
