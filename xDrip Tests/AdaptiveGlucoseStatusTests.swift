import XCTest
@testable import xdrip

/// The pure parts of the Adaptive Status widget. The expected numbers were computed with an
/// independent Python port of the graph, the whole percentages and the rounding.
final class AdaptiveGlucoseStatusTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 2_000_000_000)

    private func status(_ values: [Double], age: TimeInterval = 0, interval: TimeInterval = 300) -> AdaptiveGlucoseStatus {
        let dates = values.indices.map { now.addingTimeInterval(-age - Double($0) * interval) }
        return .resolve(values: values, dates: dates, urgentLow: 60, low: 80, high: 180, urgentHigh: 250, at: now)
    }

    func testEachBandAndItsBoundaries() {
        XCTAssertEqual(status([110, 110]), .inRange)
        XCTAssertEqual(status([80]), .low)
        XCTAssertEqual(status([180]), .high)
        XCTAssertEqual(status([60]), .veryLow)
        XCTAssertEqual(status([250]), .veryHigh)
        XCTAssertEqual(status([249]), .high)
        XCTAssertEqual(status([61]), .low)
    }

    func testApproachingBothLimitsWarnsWithoutChangingMeasuredValue() {
        XCTAssertEqual(status([165, 155]), .goingHigh)
        XCTAssertEqual(status([95, 105]), .goingLow)
    }

    func testEachStateTakesTheColourOfItsBand() {
        XCTAssertEqual(AdaptiveGlucoseStatus.veryLow.band, .urgentLow)
        XCTAssertEqual(AdaptiveGlucoseStatus.low.band, .low)
        XCTAssertEqual(AdaptiveGlucoseStatus.goingLow.band, .low)
        XCTAssertEqual(AdaptiveGlucoseStatus.inRange.band, .inRange)
        XCTAssertEqual(AdaptiveGlucoseStatus.goingHigh.band, .high)
        XCTAssertEqual(AdaptiveGlucoseStatus.high.band, .high)
        XCTAssertEqual(AdaptiveGlucoseStatus.veryHigh.band, .urgentHigh)
        XCTAssertNil(AdaptiveGlucoseStatus.stale.band)
        XCTAssertNil(AdaptiveGlucoseStatus.unavailable.band)
    }

    func testStaleCriticalReadingDoesNotClaimCurrentCriticalState() {
        XCTAssertEqual(status([50], age: 420), .stale)
        XCTAssertEqual(status([110], age: 419), .inRange)
    }

    func testMissingAndSensorErrorValuesNeverShowNormal() {
        for values in [[], [0], [12], [Double.nan], [Double.infinity]] {
            XCTAssertEqual(status(values), .unavailable)
        }
    }

    func testHistoryGapAndDuplicateTimestampDoNotPredict() {
        XCTAssertEqual(status([165, 100], interval: 900), .inRange)
        XCTAssertEqual(status([165, 100], interval: 0), .inRange)
    }

    func testInvalidLimitsNeverShowNormal() {
        XCTAssertEqual(AdaptiveGlucoseStatus.resolve(values: [110], dates: [now], urgentLow: 70, low: 200, high: 100, urgentHigh: 250, at: now), .unavailable)
    }

    func testFutureReadingIsUnavailable() {
        XCTAssertEqual(status([110], age: -120), .unavailable)
    }

    // MARK: - Graph

    func testGraphShowsTheLastThreeHoursOldestFirst() {
        // Newest first, as the app publishes them; the reading of five hours ago is outside the window.
        let values = [110.0, 70, 190, 150]
        let dates = [now, now.addingTimeInterval(-5_400), now.addingTimeInterval(-10_800), now.addingTimeInterval(-18_000)]
        let chart = AdaptiveChartModel(values: values, dates: dates, urgentLow: 60, low: 80, high: 180, urgentHigh: 250, at: now)

        XCTAssertEqual(chart.points.map { $0.x }, [0, 0.5, 1])
        XCTAssertEqual(chart.points.map { $0.band }, [.high, .low, .inRange])
        let expectedY = [0.07142857142857142, 0.9285714285714286, 0.6428571428571429]
        for (point, y) in zip(chart.points, expectedY) {
            XCTAssertEqual(point.y, y, accuracy: 1e-12)
        }
        XCTAssertEqual(chart.rangeTop, 0.14285714285714285, accuracy: 1e-12)
        XCTAssertEqual(chart.rangeBottom, 0.8571428571428571, accuracy: 1e-12)
    }

    func testGraphLeavesOutSensorErrorsAndIsEmptyWithoutReadings() {
        let chart = AdaptiveChartModel(values: [0, 12, .nan], dates: [now, now, now], urgentLow: 60, low: 80, high: 180, urgentHigh: 250, at: now)
        XCTAssertEqual(chart.points, [])
        XCTAssertLessThan(chart.rangeTop, chart.rangeBottom)
    }

    // MARK: - Day summary

    func testDaySummaryRoundsAsStatisticsDoes() {
        // One third each: the whole percentages still add up to 100 and the first band takes the extra one.
        XCTAssertEqual(AdaptiveDaySummary(valuesMgDl: [60, 100, 200], lowLimit: 70, highLimit: 180),
                       AdaptiveDaySummary(inRangePercent: 33, averageMgDl: 120))
        XCTAssertEqual(AdaptiveDaySummary(valuesMgDl: [100, 110, 200], lowLimit: 70, highLimit: 180),
                       AdaptiveDaySummary(inRangePercent: 67, averageMgDl: 137))
        // Readings Statistics does not count are left out.
        XCTAssertEqual(AdaptiveDaySummary(valuesMgDl: [37, 60, 90, 100, 110, 200, 451, .nan], lowLimit: 70, highLimit: 180),
                       AdaptiveDaySummary(inRangePercent: 60, averageMgDl: 112))
        XCTAssertNil(AdaptiveDaySummary(valuesMgDl: [], lowLimit: 70, highLimit: 180))
    }

    // MARK: - Insulin on board

    private func insulin(_ amount: Double?, source: TherapyMetricSource = .local, reason: TherapyMetricUnavailableReason? = nil,
                         visible: Bool = true) -> TherapyMetricState {
        TherapyMetricState(amount: amount, source: source, referenceDate: now,
                           expiresAt: now.addingTimeInterval(1_020),
                           visibilityDeadline: visible ? now.addingTimeInterval(86_400) : nil, reason: reason)
    }

    func testInsulinIsRoundedAndUnknownIsNotZero() {
        XCTAssertEqual(AdaptiveActiveInsulin(insulin(1.2499), at: now), AdaptiveActiveInsulin(units: 1.2))
        XCTAssertEqual(AdaptiveActiveInsulin(insulin(1.26), at: now), AdaptiveActiveInsulin(units: 1.3))
        XCTAssertEqual(AdaptiveActiveInsulin(insulin(0.04), at: now), AdaptiveActiveInsulin(units: 0))
        XCTAssertEqual(AdaptiveActiveInsulin(insulin(2, source: .nightscout, reason: .stale), at: now), AdaptiveActiveInsulin(units: nil))
        // From ten units on, whole units.
        XCTAssertEqual(AdaptiveActiveInsulin(insulin(10.45), at: now), AdaptiveActiveInsulin(units: 10))
        XCTAssertEqual(AdaptiveActiveInsulin(insulin(11.6), at: now), AdaptiveActiveInsulin(units: 12))
    }

    /// With the experimental insulins the amount comes from each insulin's curve. The aspart amounts
    /// (4.5093 U and 2.6429 U of 6 U after one and two hours) are those of the insulin curve tests.
    func testInsulinFromTheCurvesCountsRapidDosesOnly() {
        let model = ExperimentalPredictionModel()
        func amount(_ treatments: [ExperimentalTreatment]) -> AdaptiveActiveInsulin? {
            AdaptiveActiveInsulin(curveTreatments: treatments, model: model, at: now)
        }
        func dose(_ units: Double, minutesAgo: Double, kind: ExperimentalTreatment.Kind = .bolus) -> ExperimentalTreatment {
            ExperimentalTreatment(date: now.addingTimeInterval(-minutesAgo * 60), amount: units, kind: kind, notes: nil)
        }
        let basal = dose(20, minutesAgo: 60, kind: .basalInjection)
        XCTAssertEqual(amount([dose(6, minutesAgo: 60), basal]), AdaptiveActiveInsulin(units: 4.5))
        XCTAssertEqual(amount([dose(6, minutesAgo: 120)]), AdaptiveActiveInsulin(units: 2.6))
        // Spent, but logged in the last day: nothing on board is still an answer.
        XCTAssertEqual(amount([dose(6, minutesAgo: 420)]), AdaptiveActiveInsulin(units: 0))
        // Nothing for a day, or only basal insulin and carbs: no tile.
        XCTAssertNil(amount([dose(6, minutesAgo: 25 * 60)]))
        XCTAssertNil(amount([basal, ExperimentalTreatment(date: now, amount: 40, kind: .carbs, notes: nil)]))
        XCTAssertNil(amount([]))
    }

    func testNoInsulinDataHidesTheTile() {
        XCTAssertNil(AdaptiveActiveInsulin(insulin(nil, reason: .noTreatments, visible: false), at: now))
        XCTAssertNil(AdaptiveActiveInsulin(insulin(nil, reason: .readFailed, visible: false), at: now))
        XCTAssertNil(AdaptiveActiveInsulin(insulin(nil, source: .nightscout, reason: .disabled), at: now))
    }

    func testAReadStillUnderWayKeepsTheLastAmount() {
        let read = insulin(1.5)
        let pending = insulin(nil, reason: .readFailed, visible: false)
        XCTAssertEqual(AdaptiveActiveInsulin.latest(pending, previous: read), read)
        XCTAssertEqual(AdaptiveActiveInsulin.latest(pending, previous: nil), pending)
        XCTAssertEqual(AdaptiveActiveInsulin.latest(read, previous: insulin(3)), read)
        // The kept amount still expires.
        XCTAssertEqual(AdaptiveActiveInsulin(read, at: now.addingTimeInterval(1_200)), AdaptiveActiveInsulin(units: nil))
    }

    // MARK: - Publication

    private func snapshot() -> WidgetSharedUserDefaultsModel {
        WidgetSharedUserDefaultsModel(bgReadingValues: [100], bgReadingDatesAsDouble: [now.timeIntervalSince1970], isMgDl: true,
            slopeOrdinal: 4, deltaValueInUserUnit: 0, urgentLowLimitInMgDl: 60, lowLimitInMgDl: 80, highLimitInMgDl: 180,
            urgentHighLimitInMgDl: 250, dataSourceDescription: "", followerPatientName: nil, aidStatus: nil, therapyMetrics: nil,
            allowStandByHighContrast: true, forceStandByBigNumbers: false)
    }

    func testSnapshotKeepsSummaryAndUnknownInsulinApartFromNone() throws {
        var model = snapshot()
        let older = try JSONDecoder().decode(WidgetSharedUserDefaultsModel.self, from: JSONEncoder().encode(model))
        XCTAssertNil(older.adaptiveDaySummary)
        XCTAssertNil(older.adaptiveActiveInsulin)

        model.adaptiveDaySummary = AdaptiveDaySummary(inRangePercent: 80, averageMgDl: 125)
        model.adaptiveActiveInsulin = AdaptiveActiveInsulin(units: nil)
        let decoded = try JSONDecoder().decode(WidgetSharedUserDefaultsModel.self, from: JSONEncoder().encode(model))
        XCTAssertEqual(decoded, model)
        XCTAssertNotNil(decoded.adaptiveActiveInsulin)
    }

    func testSameRoundedInsulinDoesNotChangeThePayload() {
        var first = snapshot()
        var second = snapshot()
        first.adaptiveActiveInsulin = AdaptiveActiveInsulin(insulin(1.21), at: now)
        second.adaptiveActiveInsulin = AdaptiveActiveInsulin(insulin(1.19), at: now.addingTimeInterval(60))
        XCTAssertEqual(first, second)
    }
}
