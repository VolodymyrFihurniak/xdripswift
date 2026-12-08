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
            viewModel.selectedPeriod = period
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
                let url = try await GlucoseReportPDFGenerator().generatePDF(configuration: configuration,
                    analytics: analytics, generatedAt: end)
                let pdf = try XCTUnwrap(PDFDocument(url: url))
                XCTAssertEqual(pdf.pageCount, 3)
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
