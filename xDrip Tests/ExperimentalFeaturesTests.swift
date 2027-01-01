//
//  ExperimentalFeaturesTests.swift
//  xdripTests
//
//  Glucose prediction, insulin catalogue and chart helpers ported from JugglucoNG. Numeric
//  expectations were computed with a Python port of the same arithmetic.
//

import XCTest
import CoreBluetooth
import SwiftUI
import UserNotifications
@testable import xdrip

final class ExperimentalFeaturesTests: XCTestCase {

    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    private func flat(_ value: Double, count: Int = 12) -> [GlucosePredictionKernel.Sample] {
        (0..<count).map { GlucosePredictionKernel.Sample(date: start.addingTimeInterval(TimeInterval($0 * 60)), value: value) }
    }

    private func simulate(_ history: [GlucosePredictionKernel.Sample], momentum: Bool = false, horizon: Int = 120,
                          delta: @escaping (Date) -> Double = { _ in 0 }) -> [GlucosePredictionPoint] {
        GlucosePredictionKernel.simulate(history: history, isMmol: false, trendMomentum: momentum, horizonMinutes: horizon,
                                         stepMinutes: 5, targetLow: 70, targetHigh: 180, treatmentDeltaAt: delta)
    }

    // MARK: Kernel (JugglucoNG GlucosePredictionKernelTests)

    func testTooLittleHistoryPredictsNothing() {
        XCTAssertTrue(simulate([]).isEmpty)
        XCTAssertTrue(simulate(flat(120, count: 1)).isEmpty)
    }

    func testForecastStartsAtTheNewestReadingAndSpansTheHorizon() throws {
        let history = flat(120)
        let result = simulate(history, horizon: 60)
        let first = try XCTUnwrap(result.first), last = try XCTUnwrap(result.last)
        XCTAssertEqual(first.date, history.last?.date)
        XCTAssertEqual(first.value, 120, accuracy: 1e-9)
        XCTAssertEqual(first.confidence, 1)
        XCTAssertEqual(last.date.timeIntervalSince(first.date), 60 * 60)
        XCTAssertEqual(result.count, 1 + 12)
    }

    func testFlatHistorySettlesSlowlyTowardTheTargetCentre() throws {
        // 120 + (125 - 120) * (1 - e^(-120/240)) * 0.18
        let last = try XCTUnwrap(simulate(flat(120)).last)
        XCTAssertEqual(last.unclampedValue, 120.354_122_406, accuracy: 1e-6)
        XCTAssertEqual(last.confidence, 0.26, accuracy: 1e-9)
    }

    func testConfidenceDecaysAcrossTheHorizon() {
        let confidences = simulate(flat(120)).map(\.confidence)
        XCTAssertTrue(zip(confidences, confidences.dropFirst()).allSatisfy { $1 <= $0 })
        XCTAssertLessThan(confidences.last ?? 1, confidences.first ?? 0)
    }

    func testRisingSeriesWithMomentumForecastsHigher() throws {
        let rising = (0..<12).map { GlucosePredictionKernel.Sample(date: start.addingTimeInterval(TimeInterval($0 * 60)), value: 100 + Double($0) * 2) }
        let withMomentum = try XCTUnwrap(simulate(rising, momentum: true).last).unclampedValue
        let without = try XCTUnwrap(simulate(rising, momentum: false).last).unclampedValue
        XCTAssertEqual(withMomentum, 165.434_628_359, accuracy: 1e-6)
        XCTAssertEqual(without, 122.212_473_444, accuracy: 1e-6)
    }

    func testDrawnValueSaturatesButTheUnclampedValueDoesNot() throws {
        let huge = try XCTUnwrap(simulate(flat(120)) { _ in -400 }.last)
        XCTAssertEqual(huge.value, 18)
        XCTAssertEqual(huge.unclampedValue, -279.645_877_594, accuracy: 1e-6)
    }

    func testCurveFractionIsBoundedAndMonotonic() {
        let points = [InsulinCurvePoint(minute: 0, activity: 0), InsulinCurvePoint(minute: 30, activity: 1),
                      InsulinCurvePoint(minute: 60, activity: 1), InsulinCurvePoint(minute: 120, activity: 0.6),
                      InsulinCurvePoint(minute: 240, activity: 0)]
        XCTAssertEqual(InsulinCurveMath.cumulativeFraction(points, elapsedMinutes: 0), 0)
        XCTAssertEqual(InsulinCurveMath.cumulativeFraction(points, elapsedMinutes: 240), 1, accuracy: 1e-9)
        XCTAssertEqual(InsulinCurveMath.cumulativeFraction(points, elapsedMinutes: 600), 1, accuracy: 1e-9)
        let fractions = stride(from: 0.0, through: 240, by: 20).map { InsulinCurveMath.cumulativeFraction(points, elapsedMinutes: $0) }
        XCTAssertTrue(zip(fractions, fractions.dropFirst()).allSatisfy { $1 >= $0 - 1e-12 })
        XCTAssertEqual(InsulinCurveMath.cumulativeFraction([InsulinCurvePoint(minute: 0, activity: 1)], elapsedMinutes: 1), 0)
    }

    // MARK: Treatment model

    private func model() -> ExperimentalPredictionModel {
        var model = ExperimentalPredictionModel()
        model.trendMomentum = false
        return model
    }

    private func readings(_ value: Double) -> [(date: Date, mgDl: Double)] {
        flat(value).map { (date: $0.date, mgDl: $0.value) }
    }

    func testCarbsRaiseTheForecastBySensitivityOverCarbRatio() throws {
        let baseline = start.addingTimeInterval(11 * 60)
        let carbs = ExperimentalTreatment(date: baseline, amount: 40, kind: .carbs, notes: nil)
        let result = model().forecast(readings: readings(120), treatments: [carbs], isMmol: false,
                                      targetLowMgDl: 70, targetHighMgDl: 180, now: baseline)
        // 40 g / 10 g/U * 54 mg/dL, fully absorbed within two hours, plus the settling term.
        XCTAssertEqual(try XCTUnwrap(result.last).unclampedValue, 336.354_122_406, accuracy: 1e-6)
    }

    func testBolusLowersTheForecastAlongItsInsulinCurve() throws {
        let baseline = start.addingTimeInterval(11 * 60)
        let bolus = ExperimentalTreatment(date: baseline, amount: 4, kind: .bolus, notes: nil)
        let result = model().forecast(readings: readings(200), treatments: [bolus], isMmol: false,
                                      targetLowMgDl: 70, targetHighMgDl: 180, now: baseline)
        // NovoRapid's curve has delivered 55.95 % of its action after two hours.
        XCTAssertEqual(try XCTUnwrap(result.last).unclampedValue, 73.831_515_943, accuracy: 1e-6)
    }

    func testBasalInsulinIsNotPartOfTheForecast() throws {
        let baseline = start.addingTimeInterval(11 * 60)
        let basal = ExperimentalTreatment(date: baseline, amount: 20, kind: .basalInjection, notes: "Tresiba")
        let plain = model().forecast(readings: readings(120), treatments: [], isMmol: false, targetLowMgDl: 70, targetHighMgDl: 180, now: baseline)
        let withBasal = model().forecast(readings: readings(120), treatments: [basal], isMmol: false, targetLowMgDl: 70, targetHighMgDl: 180, now: baseline)
        XCTAssertEqual(try XCTUnwrap(withBasal.last).unclampedValue, try XCTUnwrap(plain.last).unclampedValue, accuracy: 1e-9)
    }

    func testForecastNeedsARecentReading() {
        let tooLate = start.addingTimeInterval(11 * 60 + ExperimentalPredictionModel.maximumBaselineAge + 60)
        XCTAssertTrue(model().forecast(readings: readings(120), treatments: [], isMmol: false,
                                       targetLowMgDl: 70, targetHighMgDl: 180, now: tooLate).isEmpty)
    }

    func testMmolForecastIsReturnedInMgDl() throws {
        let baseline = start.addingTimeInterval(11 * 60)
        let result = model().forecast(readings: readings(120), treatments: [], isMmol: true, targetLowMgDl: 70, targetHighMgDl: 180, now: baseline)
        XCTAssertEqual(try XCTUnwrap(result.first).value, 120, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(result.last).unclampedValue, 120.354_122_406, accuracy: 1e-6)
    }

    // MARK: Insulin catalogue

    func testEveryCurveStartsAtMinuteZeroWithSortedMinutesAndBoundedActivity() {
        for insulin in InsulinProfile.allCases {
            let points = InsulinCurveCatalogue.referenceCurve(insulin)
            XCTAssertGreaterThanOrEqual(points.count, 2, insulin.rawValue)
            XCTAssertEqual(points.first?.minute, 0, insulin.rawValue)
            XCTAssertTrue(zip(points, points.dropFirst()).allSatisfy { $0.minute < $1.minute }, insulin.rawValue)
            XCTAssertTrue(points.allSatisfy { (0...1).contains($0.activity) }, insulin.rawValue)
        }
    }

    func testGeneratedRapidCurveMatchesJugglucoNG() {
        let aspart = InsulinCurveCatalogue.referenceCurve(.aspart)
        XCTAssertEqual(aspart.map(\.minute), [0, 14, 28, 40, 98, 174, 264, 360])
        XCTAssertEqual(aspart[3].activity, 0.927_127_140, accuracy: 1e-6)
        XCTAssertEqual(InsulinCurveMath.cumulativeFraction(aspart, elapsedMinutes: 60), 0.248_447_817, accuracy: 1e-6)
    }

    func testFiaspReferenceCurveDeliversAboutHalfInTwoHours() {
        XCTAssertEqual(InsulinCurveMath.cumulativeFraction(InsulinCurveCatalogue.referenceCurve(.fiasp), elapsedMinutes: 120), 0.552_955_201, accuracy: 1e-6)
    }

    func testLyumjevCurveIsInterpolatedBetweenStudyDosesAndKeepsAPeakOfOne() {
        let curve = InsulinCurveCatalogue.curve(for: .urli, units: 11)
        XCTAssertEqual(curve.map(\.activity).max() ?? 0, 1, accuracy: 1e-9)
        XCTAssertEqual(InsulinCurveCatalogue.curve(for: .urli, units: 3).last?.minute, 276)
        XCTAssertEqual(InsulinCurveCatalogue.curve(for: .urli, units: 40).last?.minute, 438)
    }

    func testNotesNameTheInsulinAndSpecificNamesWin() {
        XCTAssertEqual(InsulinProfile.matching(notes: "Tresiba 20"), .degludec)
        XCTAssertEqual(InsulinProfile.matching(notes: "humalog mix 25"), .lisproMix7525)
        XCTAssertEqual(InsulinProfile.matching(notes: "Humalog"), .lispro)
        XCTAssertEqual(InsulinProfile.matching(notes: "Новорапід"), .aspart)
        XCTAssertNil(InsulinProfile.matching(notes: "after lunch"))
        XCTAssertNil(InsulinProfile.matching(notes: nil))
    }

    func testEveryPerDoseChoiceIsRecognisedFromTheNameItWrites() {
        for insulin in InsulinProfile.perDoseBolusChoices + InsulinProfile.perDoseBasalChoices {
            XCTAssertEqual(InsulinProfile.matching(notes: insulin.shortName), insulin, insulin.shortName)
        }
    }

    func testTreatmentUsesItsNamedInsulinOrTheDefault() {
        let named = ExperimentalTreatment(date: start, amount: 4, kind: .bolus, notes: "Fiasp")
        let unnamed = ExperimentalTreatment(date: start, amount: 4, kind: .bolus, notes: nil)
        let basal = ExperimentalTreatment(date: start, amount: 20, kind: .basalInjection, notes: "evening")
        XCTAssertEqual(named.insulin(bolusDefault: .aspart, basalDefault: .degludec), .fiasp)
        XCTAssertEqual(unnamed.insulin(bolusDefault: .aspart, basalDefault: .degludec), .aspart)
        XCTAssertEqual(basal.insulin(bolusDefault: .aspart, basalDefault: .degludec), .degludec)
        XCTAssertNil(ExperimentalTreatment(date: start, amount: 30, kind: .carbs, notes: "Fiasp").insulin(bolusDefault: .aspart, basalDefault: .degludec))
    }

    // MARK: Insulin activity

    func testActivityOfADoseAddsUpToTheDose() {
        let shape = InsulinActivityStack.shape(for: .aspart, units: 6)
        let total = (0...360).reduce(0.0) { $0 + InsulinActivityStack.rate(units: 6, shape: shape, minutes: Double($1)) } / 60
        XCTAssertEqual(total, 6, accuracy: 0.05)
        XCTAssertEqual(InsulinActivityStack.rate(units: 6, shape: shape, minutes: 400), 0)
    }

    func testSteadyStateCurveIsReducedToOneDailyDose() {
        let shape = InsulinActivityStack.shape(for: .degludec, units: 20)
        XCTAssertEqual(shape.first?.activity, 0)
        XCTAssertTrue(shape.allSatisfy { $0.activity >= 0 })
        // One dose is what the regimen does less what it still does a day later.
        let full = InsulinCurveCatalogue.referenceCurve(.degludec)
        XCTAssertEqual(InsulinCurveCatalogue.interpolate(shape, minute: 720),
                       InsulinCurveCatalogue.interpolate(full, minute: 720) - InsulinCurveCatalogue.interpolate(full, minute: 2160), accuracy: 1e-9)
    }

    func testBandStacksBasalBelowBolus() throws {
        let treatments = [ExperimentalTreatment(date: start, amount: 20, kind: .basalInjection, notes: nil),
                          ExperimentalTreatment(date: start.addingTimeInterval(3600), amount: 5, kind: .bolus, notes: nil),
                          ExperimentalTreatment(date: start, amount: 50, kind: .carbs, notes: nil)]
        let dates = InsulinActivityStack.sampleDates(from: start, to: start.addingTimeInterval(6 * 3600), treatments: treatments)
        let band = InsulinActivityStack.band(treatments: treatments, dates: dates, bolusDefault: .aspart, basalDefault: .glargineU100)
        XCTAssertEqual(band.layers.map(\.insulin), [.glargineU100, .aspart])
        let basal = band.layers[0], bolus = band.layers[1]
        XCTAssertEqual(bolus.bottoms, basal.tops)
        XCTAssertTrue(zip(bolus.tops, basal.tops).allSatisfy { $0 >= $1 })
        XCTAssertTrue(dates.contains(start.addingTimeInterval(3600)))
    }

    // MARK: Insulin on board

    func testInsulinOnBoardFallsFromTheDoseToZero() {
        let shape = InsulinActivityStack.shape(for: .aspart, units: 6)
        XCTAssertEqual(InsulinActivityStack.remaining(units: 6, shape: shape, minutes: 0), 6, accuracy: 1e-9)
        // Python port of JugglucoNG JournalIobMath.remainingCurveFraction over the aspart curve.
        XCTAssertEqual(InsulinActivityStack.remaining(units: 6, shape: shape, minutes: 60), 4.5093, accuracy: 0.001)
        XCTAssertEqual(InsulinActivityStack.remaining(units: 6, shape: shape, minutes: 120), 2.6429, accuracy: 0.001)
        XCTAssertEqual(InsulinActivityStack.remaining(units: 6, shape: shape, minutes: -5), 0)
        XCTAssertEqual(InsulinActivityStack.remaining(units: 6, shape: shape, minutes: 360), 0)
    }

    func testOnBoardGroupsByInsulinAndEndsWithTheLastDose() throws {
        let treatments = [ExperimentalTreatment(date: start, amount: 6, kind: .bolus, notes: nil),
                          ExperimentalTreatment(date: start.addingTimeInterval(3600), amount: 6, kind: .bolus, notes: "NovoRapid"),
                          ExperimentalTreatment(date: start, amount: 20, kind: .basalInjection, notes: nil),
                          // Logged for later: not on board yet.
                          ExperimentalTreatment(date: start.addingTimeInterval(3 * 3600), amount: 4, kind: .bolus, notes: nil)]
        let onBoard = InsulinActivityStack.onBoard(treatments: treatments, at: start.addingTimeInterval(2 * 3600),
                                                   bolusDefault: .aspart, basalDefault: .glargineU100)
        XCTAssertEqual(Set(onBoard.map(\.insulin)), [.aspart, .glargineU100])
        let aspart = try XCTUnwrap(onBoard.first { $0.insulin == .aspart })
        XCTAssertEqual(aspart.units, 2.6429 + 4.5093, accuracy: 0.002)
        XCTAssertEqual(aspart.activeUntil, start.addingTimeInterval(3600 + 360 * 60))
        XCTAssertEqual(onBoard.map(\.units), onBoard.map(\.units).sorted(by: >))
    }

    func testBandCarriesTheInsulinOnBoard() throws {
        let treatments = [ExperimentalTreatment(date: start, amount: 6, kind: .bolus, notes: nil)]
        let dates = InsulinActivityStack.sampleDates(from: start, to: start.addingTimeInterval(3 * 3600), treatments: treatments)
        let band = InsulinActivityStack.band(treatments: treatments, dates: dates, bolusDefault: .aspart, basalDefault: .glargineU100)
        let index = try XCTUnwrap(dates.firstIndex(of: start.addingTimeInterval(3600)))
        XCTAssertEqual(band.layers[0].onBoard[index], 4.5093, accuracy: 0.001)
        XCTAssertEqual(band.layers[0].onBoard[0], 6, accuracy: 1e-9)
    }

    func testPlotsReadTheInsulinOnBoardNearestTheCursor() {
        var plots = GlucoseChartExperimentalPlots()
        plots.insulin = [GlucoseChartExperimentalPlots.InsulinLayer(
            id: "aspart", name: "NovoRapid", color: .blue,
            points: [GlucoseChartExperimentalPlots.InsulinPoint(date: start, bottom: 0, top: 1, onBoard: 3),
                     GlucoseChartExperimentalPlots.InsulinPoint(date: start.addingTimeInterval(300), bottom: 0, top: 1, onBoard: 2.8)],
            countsTowardIOB: true)]
        XCTAssertEqual(plots.onBoard(at: start.addingTimeInterval(200)).map(\.units), [2.8])
        XCTAssertTrue(plots.onBoard(at: start.addingTimeInterval(3600)).isEmpty)
    }

    func testUploadedBasalInjectionStillCountsButAnImportedNoteDoesNot() throws {
        let coreDataManager = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
        let context = coreDataManager.mainManagedObjectContext
        // Uploaded to Nightscout: an id and the Note event type, as the treatment editor stores it.
        _ = TreatmentEntry(id: "uploaded", date: start, value: 20, treatmentType: .BasalInjection,
                           nightscoutEventType: ConstantsNightscout.noteEventType, enteredBy: "Test", notes: "Tresiba", nsManagedObjectContext: context)
        _ = TreatmentEntry(id: "imported", date: start, value: 4, treatmentType: .Insulin,
                           nightscoutEventType: "Correction Bolus", enteredBy: "Nightscout", nsManagedObjectContext: context)
        let policy = DataFlowPolicy(isMaster: true, followerDataSource: .nightscout, therapyDataSourceSelection: .none,
                                    nightscoutEnabled: false, masterUploadsGlucoseToNightscout: false,
                                    followerUploadsGlucoseToNightscout: false, nightscoutFollowType: .none)
        var treatments: [ExperimentalTreatment] = []
        context.performAndWait {
            treatments = ExperimentalTreatment.fetch(from: start.addingTimeInterval(-60), to: start.addingTimeInterval(60),
                                                     in: context, policy: policy) ?? []
        }
        XCTAssertEqual(treatments.map(\.kind), [.basalInjection])
        XCTAssertEqual(treatments.first?.insulin(bolusDefault: .aspart, basalDefault: .glargineU100), .degludec)
    }

    // MARK: Predicted low evidence (JugglucoNG ForecastLowConfidencePolicy)

    private func evidence(_ policy: inout PredictedLowEvidence, current: Double, projected: Double = 65, rate: Double = -1,
                          at minutes: Double = 0, next30: Double? = nil, classic: Double? = nil, cob: Double = 0,
                          baseline: Double? = nil) -> PredictedLowEvidence.Decision {
        let date = start.addingTimeInterval(minutes * 60)
        return policy.evaluate(currentMgDl: current, thresholdMgDl: 70, projectedMgDl: projected, rate: rate, readingDate: date, now: date,
                               iobNext30: next30, classicIOB: classic, cobGrams: cob, carbRatio: 10, insulinSensitivityMgDl: 54,
                               recentRiseBaseline: baseline)
    }

    func testPredictedLowEvidenceUrgentCasesAlertAtOnce() {
        var policy = PredictedLowEvidence()
        XCTAssertEqual(evidence(&policy, current: 85), .nearThreshold)
        policy = PredictedLowEvidence()
        // 30 mg/dL above at 4 mg/dL a minute: 7.5 minutes away.
        XCTAssertEqual(evidence(&policy, current: 100, rate: -4), .imminent)
        policy = PredictedLowEvidence()
        // 1 U in the next 30 minutes at 54 mg/dL per unit explains more than half of 50 mg/dL.
        XCTAssertEqual(evidence(&policy, current: 120, next30: 1, classic: 2), .insulinSupported)
    }

    func testPredictedLowEvidenceNeedsASecondReadingOtherwise() {
        var policy = PredictedLowEvidence()
        XCTAssertEqual(evidence(&policy, current: 120), .confirming)
        // The same reading again (a second check) does not confirm.
        XCTAssertEqual(evidence(&policy, current: 120), .confirming)
        XCTAssertEqual(evidence(&policy, current: 115, at: 5), .confirmed)
        // A rise starts over.
        XCTAssertEqual(evidence(&policy, current: 118, at: 10), .confirming)
    }

    func testPredictedLowEvidenceRejectsFlatTrendAndCoveredByCarbs() {
        var policy = PredictedLowEvidence()
        XCTAssertEqual(evidence(&policy, current: 120, rate: -0.3), .noCandidate)
        // 5 g at 10 g/U and 54 mg/dL per unit is 27 mg/dL: more than the 5 mg/dL shortfall.
        XCTAssertEqual(evidence(&policy, current: 85, cob: 5), .coveredByCarbs)
        XCTAssertFalse(PredictedLowEvidence.cobCoversLow(projectedMgDl: 60, thresholdMgDl: 70, cobGrams: 1, carbRatio: 10, insulinSensitivityMgDl: 54))
        XCTAssertFalse(PredictedLowEvidence.Decision.coveredByCarbs.allowsAlert)
        XCTAssertTrue(PredictedLowEvidence.Decision.confirmed.allowsAlert)
    }

    func testPredictedLowEvidenceWaitsForAReturnToBaselineOnlyWithoutInsulin() {
        var policy = PredictedLowEvidence()
        XCTAssertEqual(evidence(&policy, current: 120, next30: 0, classic: 0, baseline: 118), .returningToBaseline)
        XCTAssertEqual(evidence(&policy, current: 110, at: 5, next30: 0, classic: 0, baseline: 118), .belowBaseline)
        policy = PredictedLowEvidence()
        // Unknown insulin does not qualify for the wait.
        XCTAssertEqual(evidence(&policy, current: 120, baseline: 118), .confirming)
    }

    func testRecentRiseBaselineFindsAQuietBaselineBeforeARise() {
        // Ten quiet minutes at 100, a rise to 120 in five minutes, then two minutes of falling.
        let values: [Double] = Array(repeating: 100, count: 10) + [104, 108, 112, 116, 120, 116, 112]
        let readings = values.enumerated().map { (date: start.addingTimeInterval(Double($0.offset) * 60), mgDl: $0.element) }
        let now = start.addingTimeInterval(16 * 60)
        XCTAssertEqual(PredictedLowEvidence.recentRiseBaseline(readings: readings, now: now), 100)
        // A steady fall has no rise to return from.
        let falling = (0..<17).map { (date: start.addingTimeInterval(Double($0) * 60), mgDl: 150 - Double($0) * 2) }
        XCTAssertNil(PredictedLowEvidence.recentRiseBaseline(readings: falling, now: now))
        XCTAssertEqual(try XCTUnwrap(PredictedLowEvidence.rate(readings: falling, now: now)), -2, accuracy: 1e-9)
    }

    func testInsulinAndCarbsOnBoardForTheEvidence() {
        let model = ExperimentalPredictionModel()
        let treatments = [ExperimentalTreatment(date: start, amount: 6, kind: .bolus, notes: nil),
                          ExperimentalTreatment(date: start, amount: 20, kind: .basalInjection, notes: nil),
                          ExperimentalTreatment(date: start, amount: 35, kind: .carbs, notes: nil)]
        let insulin = PredictedLowEvidence.insulin(treatments: treatments, model: model, at: start.addingTimeInterval(3600))
        // Aspart after an hour (Python port): 4.5093 U left; basal does not count.
        XCTAssertEqual(insulin.classic, 4.5093, accuracy: 0.001)
        XCTAssertGreaterThan(insulin.next30, 0)
        XCTAssertLessThan(insulin.next30, insulin.classic)
        // 35 g at 35 g/h is absorbed linearly over an hour.
        XCTAssertEqual(PredictedLowEvidence.carbsOnBoard(treatments: treatments, model: model, at: start.addingTimeInterval(1800)), 17.5, accuracy: 1e-9)
    }

    // MARK: Alarm additions

    func testHighAlarmIsQuietOnlyWhileFalling() {
        let earlier = start, later = start.addingTimeInterval(300)
        XCTAssertTrue(AlertKind.isFalling(newest: (later, 197), previous: (earlier, 200)))
        XCTAssertFalse(AlertKind.isFalling(newest: (later, 199), previous: (earlier, 200)))
        XCTAssertFalse(AlertKind.isFalling(newest: (later, 205), previous: (earlier, 200)))
        // Readings too far apart say nothing about the trend.
        XCTAssertFalse(AlertKind.isFalling(newest: (start.addingTimeInterval(900), 150), previous: (earlier, 200)))
    }

    func testSignalRestoredNeedsALossAndNotifiesOncePerReading() {
        let previous = start, newest = start.addingTimeInterval(40 * 60)
        XCTAssertTrue(AlertManager.signalWasRestored(newest: newest, previous: previous, lossMinutes: 30, lastNotified: nil))
        XCTAssertFalse(AlertManager.signalWasRestored(newest: newest, previous: previous, lossMinutes: 30, lastNotified: newest))
        XCTAssertFalse(AlertManager.signalWasRestored(newest: start.addingTimeInterval(300), previous: previous, lossMinutes: 30, lastNotified: nil))
        XCTAssertFalse(AlertManager.signalWasRestored(newest: newest, previous: nil, lossMinutes: 30, lastNotified: nil))
    }

    // MARK: eIOB, Nightscout IOB/COB, grouped markers

    func testEffectiveInsulinIsZeroAtTheDoseAndNeverAboveIOB() throws {
        let treatments = [ExperimentalTreatment(date: start, amount: 6, kind: .bolus, notes: nil)]
        let atDose = try XCTUnwrap(InsulinActivityStack.onBoard(treatments: treatments, at: start, bolusDefault: .aspart, basalDefault: .glargineU100).first)
        XCTAssertEqual(atDose.units, 6, accuracy: 1e-9)
        XCTAssertEqual(atDose.effectiveUnits, 0, accuracy: 1e-9)
        let later = try XCTUnwrap(InsulinActivityStack.onBoard(treatments: treatments, at: start.addingTimeInterval(3600), bolusDefault: .aspart, basalDefault: .glargineU100).first)
        XCTAssertGreaterThan(later.effectiveUnits, 0)
        XCTAssertLessThanOrEqual(later.effectiveUnits, later.units)
    }

    func testDeviceStatusCarriesIOBAndCOBWhenGiven() throws {
        let points = (0...2).map { GlucosePredictionPoint(date: start.addingTimeInterval(Double($0) * 300), value: 100, confidence: 1, unclampedValue: 100) }
        let status = try XCTUnwrap(ExperimentalNightscoutPrediction.deviceStatus(forecast: points, now: start, iob: 2.345, cob: 17.54))
        let openaps = try XCTUnwrap(status["openaps"] as? [String: Any])
        XCTAssertEqual((openaps["iob"] as? [String: Any])?["iob"] as? Double, 2.35)
        let suggested = try XCTUnwrap(openaps["suggested"] as? [String: Any])
        XCTAssertEqual(suggested["COB"] as? Double, 17.5)
        XCTAssertEqual(suggested["IOB"] as? Double, 2.35)
        let plain = try XCTUnwrap(ExperimentalNightscoutPrediction.deviceStatus(forecast: points, now: start)?["openaps"] as? [String: Any])
        XCTAssertNil(plain["iob"])
    }

    // MARK: IOB and COB through Nightscout (JugglucoNG NightscoutIobDeviceStatusTests and
    // NightscoutFollowerDeviceStatusTests). Expected values come from a Python port of the same
    // arithmetic: two-decimal rounding, the cadence, ISO times and the aspart curve of
    // InsulinCurveCatalogue (IOB and eIOB of a 6 U dose 30 minutes ago: 5.491386 and 4.802839).

    private func values(_ iob: Double, _ eiob: Double? = nil, _ cob: Double? = nil) -> ExperimentalNightscoutIob.Values {
        ExperimentalNightscoutIob.Values(iob: iob, eiob: eiob, cob: cob)
    }

    func testIobDeviceStatusKeepsClassicIobInTheOpenapsContainerAndTheRestInItsOwnObject() throws {
        let status = try XCTUnwrap(ExperimentalNightscoutIob.deviceStatus(now: start, values: values(1.8, 1.5, 24)))
        XCTAssertEqual(status["device"] as? String, "xDrip4iOS")
        XCTAssertEqual(status["created_at"] as? String, "2027-01-15T08:00:00.000Z")
        let openaps = try XCTUnwrap(status["openaps"] as? [String: Any])
        let iob = try XCTUnwrap(openaps["iob"] as? [String: Any])
        XCTAssertEqual(iob["iob"] as? Double, 1.8)
        XCTAssertEqual(iob["timestamp"] as? String, "2027-01-15T08:00:00.000Z")
        // The standard container stays the classic-IOB contract: no eIOB, COB, activity or basal IOB.
        for absent in ["eiob", "cob", "activity", "basaliob"] { XCTAssertNil(iob[absent], absent) }
        XCTAssertNil(openaps["suggested"])
        let own = try XCTUnwrap(status["jugglucong"] as? [String: Any])
        XCTAssertEqual(own["iob"] as? Double, 1.8)
        XCTAssertEqual(own["eiob"] as? Double, 1.5)
        XCTAssertEqual(own["cob"] as? Double, 24)
    }

    func testIobDeviceStatusRoundsToTwoDecimalsAndLeavesOutWhatIsMissing() throws {
        let rounded = try XCTUnwrap(ExperimentalNightscoutIob.deviceStatus(now: start, values: values(1.2345, 0.9876, 17.549)))
        let own = try XCTUnwrap(rounded["jugglucong"] as? [String: Any])
        XCTAssertEqual(own["iob"] as? Double, 1.23)
        XCTAssertEqual(own["eiob"] as? Double, 0.99)
        XCTAssertEqual(own["cob"] as? Double, 17.55)
        let sparse = try XCTUnwrap(ExperimentalNightscoutIob.deviceStatus(now: start, values: values(1.8)))
        XCTAssertNil((sparse["jugglucong"] as? [String: Any])?["eiob"])
        XCTAssertNil((sparse["jugglucong"] as? [String: Any])?["cob"])
        // Not finite means not reported, never invalid JSON.
        let infinite = try XCTUnwrap(ExperimentalNightscoutIob.deviceStatus(now: start, values: values(1.8, .infinity, -.infinity)))
        XCTAssertNil((infinite["jugglucong"] as? [String: Any])?["eiob"])
        XCTAssertNil((infinite["jugglucong"] as? [String: Any])?["cob"])
        // Without classic IOB the document would carry nothing Nightscout can use.
        XCTAssertNil(ExperimentalNightscoutIob.deviceStatus(now: start, values: values(.nan, 1, 24)))
        XCTAssertNil(ExperimentalNightscoutIob.deviceStatus(now: start, values: values(.infinity)))
    }

    func testIobDeviceStatusPassesInsulinUnitsThroughWithoutGlucoseUnitConversion() throws {
        let status = try XCTUnwrap(ExperimentalNightscoutIob.deviceStatus(now: start, values: values(18)))
        XCTAssertEqual(((status["openaps"] as? [String: Any])?["iob"] as? [String: Any])?["iob"] as? Double, 18)
    }

    private func upload(after elapsed: TimeInterval, _ now: ExperimentalNightscoutIob.Values, last: ExperimentalNightscoutIob.Values) -> Bool {
        ExperimentalNightscoutIob.shouldUpload(now: start.addingTimeInterval(elapsed), lastUpload: start, values: now, lastValues: last)
    }

    func testIobUploadCadence() {
        XCTAssertTrue(ExperimentalNightscoutIob.shouldUpload(now: start, lastUpload: nil, values: values(1.8, 1.5, 0), lastValues: nil))
        // Moving values: at most every five minutes.
        XCTAssertFalse(upload(after: 299, values(1.6, 1.28, 0), last: values(1.8, 1.5, 0)))
        XCTAssertTrue(upload(after: 300, values(1.6, 1.28, 0), last: values(1.8, 1.5, 0)))
        // Insulin on board keeps the fast cadence even when the rounded values did not move.
        XCTAssertTrue(upload(after: 300, values(1.8, 1.44, 0), last: values(1.8, 1.44, 0)))
        // Idle at zero: every ten minutes.
        XCTAssertFalse(upload(after: 300, values(0, 0, 0), last: values(0, 0, 0)))
        XCTAssertFalse(upload(after: 599, values(0, 0, 0), last: values(0, 0, 0)))
        XCTAssertTrue(upload(after: 600, values(0, 0, 0), last: values(0, 0, 0)))
        // Carbs moving at zero insulin still count, jitter under the 0.01 quantum does not.
        XCTAssertTrue(upload(after: 300, values(0, 0, 12), last: values(0, 0, 24)))
        XCTAssertFalse(upload(after: 300, values(0, 0, 24.001), last: values(0, 0, 24.004)))
        // A value appearing or disappearing is a change.
        XCTAssertTrue(upload(after: 300, values(0, 0, 0), last: values(0, 0, nil)))
        // A clock that moved backwards makes the next upload due instead of blocking it.
        XCTAssertTrue(upload(after: -5, values(0, 0, 0), last: values(0, 0, 0)))
    }

    func testIobFastIntervalGateMatchesTheCadence() {
        XCTAssertTrue(ExperimentalNightscoutIob.fastIntervalElapsed(now: start, lastUpload: nil))
        XCTAssertFalse(ExperimentalNightscoutIob.fastIntervalElapsed(now: start.addingTimeInterval(299), lastUpload: start))
        XCTAssertTrue(ExperimentalNightscoutIob.fastIntervalElapsed(now: start.addingTimeInterval(300), lastUpload: start))
        XCTAssertTrue(ExperimentalNightscoutIob.fastIntervalElapsed(now: start.addingTimeInterval(-1), lastUpload: start))
    }

    private func bolus(_ units: Double, minutesAgo: Double, notes: String? = nil) -> ExperimentalTreatment {
        ExperimentalTreatment(date: start.addingTimeInterval(-minutesAgo * 60), amount: units, kind: .bolus, notes: notes)
    }

    func testIobSnapshotIsUnavailableWithoutARapidInsulinDose() {
        let model = ExperimentalPredictionModel()
        let carbs = ExperimentalTreatment(date: start, amount: 35, kind: .carbs, notes: nil)
        let basal = ExperimentalTreatment(date: start, amount: 20, kind: .basalInjection, notes: nil)
        XCTAssertNil(ExperimentalNightscoutIob.snapshot(treatments: [], model: model, now: start))
        XCTAssertNil(ExperimentalNightscoutIob.snapshot(treatments: [carbs], model: model, now: start))
        XCTAssertNil(ExperimentalNightscoutIob.snapshot(treatments: [basal, carbs], model: model, now: start))
        // A dose of the next minutes does not exist yet; one older than the 24-hour window no longer counts.
        XCTAssertNil(ExperimentalNightscoutIob.snapshot(treatments: [bolus(6, minutesAgo: -10)], model: model, now: start))
        XCTAssertNil(ExperimentalNightscoutIob.snapshot(treatments: [bolus(6, minutesAgo: 25 * 60)], model: model, now: start))
    }

    func testIobSnapshotReportsClassicAndEffectiveInsulinAndCarbs() throws {
        let model = ExperimentalPredictionModel()
        // At the dose all of it is still to act and none of it acts yet.
        let atDose = try XCTUnwrap(ExperimentalNightscoutIob.snapshot(treatments: [bolus(6, minutesAgo: 0)], model: model, now: start))
        XCTAssertEqual(atDose.iob, 6, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(atDose.eiob), 0, accuracy: 1e-9)
        XCTAssertNil(atDose.cob)
        // Aspart, 6 U 30 minutes ago (Python port).
        let later = try XCTUnwrap(ExperimentalNightscoutIob.snapshot(treatments: [bolus(6, minutesAgo: 30)], model: model, now: start))
        XCTAssertEqual(later.iob, 5.491386, accuracy: 1e-4)
        XCTAssertEqual(try XCTUnwrap(later.eiob), 4.802839, accuracy: 1e-4)
        // Two doses and a meal: 6 U an hour ago and 3 U with 35 g half an hour ago. 35 g at 35 g/h is
        // half absorbed after 30 minutes. A basal injection is not part of the rapid insulin total.
        let treatments = [bolus(6, minutesAgo: 60), bolus(3, minutesAgo: 30),
                          ExperimentalTreatment(date: start.addingTimeInterval(-1800), amount: 35, kind: .carbs, notes: nil),
                          ExperimentalTreatment(date: start.addingTimeInterval(-1800), amount: 20, kind: .basalInjection, notes: nil)]
        let both = try XCTUnwrap(ExperimentalNightscoutIob.snapshot(treatments: treatments, model: model, now: start))
        XCTAssertEqual(both.iob, 7.255006, accuracy: 1e-4)
        XCTAssertEqual(try XCTUnwrap(both.eiob), 6.802927, accuracy: 1e-4)
        XCTAssertEqual(try XCTUnwrap(both.cob), 17.5, accuracy: 1e-9)
        XCTAssertLessThanOrEqual(try XCTUnwrap(both.eiob), both.iob)
    }

    func testIobSnapshotOfAFinishedDoseStillReportsZero() throws {
        // The curve ends after six hours; the dose is inside the 24-hour window, so the model is available.
        let finished = try XCTUnwrap(ExperimentalNightscoutIob.snapshot(treatments: [bolus(6, minutesAgo: 7 * 60)], model: ExperimentalPredictionModel(), now: start))
        XCTAssertEqual(finished.iob, 0, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(finished.eiob), 0, accuracy: 1e-12)
    }

    func testIobUploadReadsOnlyTreatmentsLoggedOnThisPhone() throws {
        let coreDataManager = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
        let context = coreDataManager.mainManagedObjectContext
        let hourAgo = start.addingTimeInterval(-3600)
        // Logged here: a nil remote event type. Imported: an id and the event type Nightscout reported.
        _ = TreatmentEntry(date: hourAgo, value: 4, treatmentType: .Insulin, nightscoutEventType: nil, enteredBy: "xDrip4iOS", nsManagedObjectContext: context)
        _ = TreatmentEntry(id: "imported", date: hourAgo, value: 7, treatmentType: .Insulin,
                           nightscoutEventType: "Correction Bolus", enteredBy: "Nightscout", nsManagedObjectContext: context)
        let policy = DataFlowPolicy(isMaster: true, followerDataSource: .nightscout, therapyDataSourceSelection: .nightscout,
                                    nightscoutEnabled: true, masterUploadsGlucoseToNightscout: true,
                                    followerUploadsGlucoseToNightscout: false, nightscoutFollowType: .none)
        var everything: [ExperimentalTreatment] = []
        context.performAndWait {
            everything = ExperimentalTreatment.fetch(from: start.addingTimeInterval(-7200), to: start, in: context, policy: policy) ?? []
        }
        XCTAssertEqual(everything.map(\.amount).sorted(), [4, 7])
        let local = ExperimentalNightscoutIob.localTreatments(in: context, now: start, policy: policy)
        XCTAssertEqual(local.map(\.amount), [4])
    }

    // The follower's side

    private let remoteStamp = "2026-08-03T12:00:00.000Z"
    /// Python: datetime(2026, 8, 3, 12, 0, tzinfo=utc).timestamp()
    private let remoteDate = Date(timeIntervalSince1970: 1_785_758_400)

    private func uploaderDocument(createdAt: String? = nil, openapsStamp: String? = "2026-08-03T12:00:00.000Z",
                                  eiob: String = ",\"eiob\":1.25", cob: String = ",\"cob\":18.00") -> String {
        let openaps = openapsStamp.map { "\"openaps\":{\"iob\":{\"iob\":2.50,\"timestamp\":\"\($0)\"}}," } ?? ""
        return "{\"device\":\"xDrip4iOS\",\"created_at\":\"\(createdAt ?? remoteStamp)\",\(openaps)\"jugglucong\":{\"iob\":2.50\(eiob)\(cob)}}"
    }

    private func parseRemote(_ body: String) -> ExperimentalRemoteIob? {
        ExperimentalRemoteIob.parseNewest(Data(body.utf8))
    }

    func testRemoteIobParsesTheUploaderDocument() throws {
        let remote = try XCTUnwrap(parseRemote("[\(uploaderDocument())]"))
        XCTAssertEqual(remote.iob, 2.5, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(remote.eiob), 1.25, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(remote.cob), 18, accuracy: 1e-9)
        XCTAssertEqual(remote.date, remoteDate)
    }

    func testRemoteIobIgnoresDocumentsOfOtherUploaders() {
        // A loop publishes openaps.iob but no jugglucong object; a battery document has neither.
        let loop = "[{\"device\":\"loop://iPhone\",\"created_at\":\"\(remoteStamp)\",\"openaps\":{\"iob\":{\"iob\":3.1,\"timestamp\":\"\(remoteStamp)\"}}}]"
        XCTAssertNil(parseRemote(loop))
        XCTAssertNil(parseRemote("[{\"created_at\":\"\(remoteStamp)\",\"uploader\":{\"battery\":80}}]"))
    }

    func testRemoteIobPicksTheNewestDocumentWhateverTheOrder() throws {
        // Python: 11:40 is 1785757200.
        let older = uploaderDocument(createdAt: "2026-08-03T11:40:00.000Z", openapsStamp: "2026-08-03T11:40:00.000Z")
        XCTAssertEqual(try XCTUnwrap(parseRemote("[\(older),\(uploaderDocument())]")).date, remoteDate)
        XCTAssertEqual(try XCTUnwrap(parseRemote("[\(uploaderDocument()),\(older)]")).date, remoteDate)
        XCTAssertEqual(try XCTUnwrap(parseRemote("[\(older)]")).date, Date(timeIntervalSince1970: 1_785_757_200))
    }

    func testRemoteIobTimestampComesFromOpenapsThenCreatedAtThenMills() throws {
        // created_at 12:05 (Python: 1785758700) loses to the openaps timestamp 12:00.
        let both = uploaderDocument(createdAt: "2026-08-03T12:05:00.000Z", openapsStamp: remoteStamp)
        XCTAssertEqual(try XCTUnwrap(parseRemote("[\(both)]")).date, remoteDate)
        let createdOnly = uploaderDocument(openapsStamp: nil)
        XCTAssertEqual(try XCTUnwrap(parseRemote("[\(createdOnly)]")).date, remoteDate)
        let millsOnly = "[{\"mills\":1785758400000,\"jugglucong\":{\"iob\":1.0}}]"
        XCTAssertEqual(try XCTUnwrap(parseRemote(millsOnly)).date, remoteDate)
        // Without fractional seconds.
        let plain = "[{\"created_at\":\"2026-08-03T12:00:00Z\",\"jugglucong\":{\"iob\":1.0}}]"
        XCTAssertEqual(try XCTUnwrap(parseRemote(plain)).date, remoteDate)
    }

    func testRemoteIobMissingOptionalValuesAreNil() throws {
        let remote = try XCTUnwrap(parseRemote("[\(uploaderDocument(eiob: "", cob: ""))]"))
        XCTAssertNil(remote.eiob)
        XCTAssertNil(remote.cob)
        XCTAssertEqual(remote.iob, 2.5, accuracy: 1e-9)
    }

    func testRemoteIobRejectsDocumentsWithoutAPlausibleIob() throws {
        XCTAssertNil(parseRemote("[{\"created_at\":\"\(remoteStamp)\",\"jugglucong\":{\"eiob\":1.0,\"cob\":10.0}}]"))
        XCTAssertNil(parseRemote("[{\"created_at\":\"\(remoteStamp)\",\"jugglucong\":{\"iob\":1e100}}]"))
        XCTAssertNil(parseRemote("[{\"created_at\":\"\(remoteStamp)\",\"jugglucong\":{\"iob\":-2}}]"))
        XCTAssertNil(parseRemote("[{\"created_at\":\"\(remoteStamp)\",\"jugglucong\":{\"iob\":true}}]"))
        // An implausible optional value is left out, the document stays.
        let remote = try XCTUnwrap(parseRemote("[{\"created_at\":\"\(remoteStamp)\",\"jugglucong\":{\"iob\":2.5,\"eiob\":1e100,\"cob\":-5}}]"))
        XCTAssertNil(remote.eiob)
        XCTAssertNil(remote.cob)
        // A number sent as text still reads.
        XCTAssertEqual(try XCTUnwrap(parseRemote("[{\"created_at\":\"\(remoteStamp)\",\"jugglucong\":{\"iob\":\"1.5\"}}]")).iob, 1.5, accuracy: 1e-9)
    }

    func testRemoteIobMalformedBodiesParseToNothing() {
        for body in ["not json", "{}", "[]", "[1, 2]", "[{\"created_at\":\"nonsense\",\"jugglucong\":{\"iob\":1.0}}]"] {
            XCTAssertNil(parseRemote(body), body)
        }
    }

    func testRemoteIobReadsBackWhatThisAppUploads() throws {
        let status = try XCTUnwrap(ExperimentalNightscoutIob.deviceStatus(now: start, values: values(1.8, 1.5, 24)))
        let body = try JSONSerialization.data(withJSONObject: [status])
        let remote = try XCTUnwrap(ExperimentalRemoteIob.parseNewest(body))
        XCTAssertEqual(remote.iob, 1.8, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(remote.eiob), 1.5, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(remote.cob), 24, accuracy: 1e-9)
        XCTAssertEqual(remote.date, start)
    }

    func testRemoteIobIsFreshForFifteenMinutes() {
        let remote = ExperimentalRemoteIob(iob: 2, eiob: nil, cob: nil, date: remoteDate)
        XCTAssertTrue(remote.isFresh(at: remoteDate))
        XCTAssertTrue(remote.isFresh(at: remoteDate.addingTimeInterval(899.999)))
        XCTAssertFalse(remote.isFresh(at: remoteDate.addingTimeInterval(900)))
        // A clock slightly behind the uploader's is tolerated, one far behind is not trusted.
        XCTAssertTrue(remote.isFresh(at: remoteDate.addingTimeInterval(-60)))
        XCTAssertFalse(remote.isFresh(at: remoteDate.addingTimeInterval(-61)))
    }

    func testRemoteIobStoreKeepsTheLastDocumentUntilItExpires() {
        let store = ExperimentalRemoteIobStore()
        XCTAssertNil(store.fresh(at: remoteDate))
        store.update(ExperimentalRemoteIob(iob: 2, eiob: 1, cob: 5, date: remoteDate))
        XCTAssertEqual(store.fresh(at: remoteDate.addingTimeInterval(60))?.iob, 2)
        // A poll that found nothing keeps the previous document; its window retires it.
        store.update(nil)
        XCTAssertNotNil(store.fresh(at: remoteDate.addingTimeInterval(600)))
        XCTAssertNil(store.fresh(at: remoteDate.addingTimeInterval(900)))
        // A newer upload replaces it with its own values.
        store.update(ExperimentalRemoteIob(iob: 0.5, eiob: nil, cob: nil, date: remoteDate.addingTimeInterval(3600)))
        XCTAssertEqual(store.fresh(at: remoteDate.addingTimeInterval(3600))?.iob, 0.5)
        XCTAssertNil(store.fresh(at: remoteDate.addingTimeInterval(3600))?.eiob)
        store.clear()
        XCTAssertNil(store.fresh(at: remoteDate.addingTimeInterval(3600)))
    }

    func testRemoteIobFollowsOnlyAPhoneThatReadsGlucoseFromNightscoutWithoutAnAID() {
        func policy(master: Bool = false, source: FollowerDataSourceType = .nightscout, therapy: TherapyDataSourceType = .none,
                    nightscout: Bool = true, follow: NightscoutFollowType = .none) -> DataFlowPolicy {
            DataFlowPolicy(isMaster: master, followerDataSource: source, therapyDataSourceSelection: therapy, nightscoutEnabled: nightscout,
                           masterUploadsGlucoseToNightscout: false, followerUploadsGlucoseToNightscout: false, nightscoutFollowType: follow)
        }
        XCTAssertTrue(policy().showsRemoteIob(enabled: true))
        XCTAssertTrue(policy(therapy: .nightscout).showsRemoteIob(enabled: true))
        XCTAssertFalse(policy().showsRemoteIob(enabled: false))
        XCTAssertFalse(policy(master: true).showsRemoteIob(enabled: true))
        XCTAssertFalse(policy(source: .dexcomShare).showsRemoteIob(enabled: true))
        XCTAssertFalse(policy(nightscout: false).showsRemoteIob(enabled: true))
        // An AID's status owns IOB and COB.
        XCTAssertFalse(policy(therapy: .nightscout, follow: .loop).showsRemoteIob(enabled: true))
        XCTAssertFalse(policy(therapy: .automatic, follow: .openAPS).showsRemoteIob(enabled: true))
    }

    func testRemoteIobSwitchesAreOffByDefault() throws {
        let suite = "RemoteIobDefaults.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertFalse(defaults.experimentalNightscoutIobUpload)
        XCTAssertFalse(defaults.experimentalNightscoutIobFollow)
        defaults.experimentalNightscoutIobUpload = true
        XCTAssertTrue(defaults.bool(forKey: "experimentalNightscoutIobUpload"))
        defaults.experimentalNightscoutIobFollow = true
        XCTAssertTrue(defaults.bool(forKey: "experimentalNightscoutIobFollow"))
    }

    func testOverlappingMarkersBecomeOneWithTotalAndCount() {
        func point(_ seconds: TimeInterval, _ value: Double) -> GlucoseChartTreatmentPoint {
            GlucoseChartTreatmentPoint(date: start.addingTimeInterval(seconds), yValue: 100, treatmentValue: value, label: "\(Int(value))", notes: nil, idPrefix: "bolus")
        }
        let grouped = GlucoseChartExperimentalPlots.grouped([point(0, 2), point(60, 3), point(3600, 4)], minimumSeconds: 300, fractionDigits: 2, idPrefix: "group")
        XCTAssertEqual(grouped.map(\.treatmentValue), [5, 4])
        XCTAssertEqual(grouped.map(\.label), ["5 ×2", "4"])
        XCTAssertEqual(grouped.first?.date, start.addingTimeInterval(60))
    }

    // MARK: Dose hints (JugglucoNG StateDoseHintCalculator)

    private func line(from mgDl: Double, slope: Double, minutes: Int = 30) -> [(date: Date, mgDl: Double)] {
        (0...minutes / 5).map { (date: start.addingTimeInterval(Double($0) * 300), mgDl: mgDl + slope * Double($0) * 5) }
    }

    private func hint(_ readings: [(date: Date, mgDl: Double)], iob: Double, inRange: Bool = false) -> DoseHintCalculator.Hint? {
        DoseHintCalculator.hint(readings: readings, highMgDl: 180, targetMgDl: 90, iobUnits: iob, insulinSensitivityMgDl: 54,
                                carbRatio: 10, correctInRange: inRange, now: start.addingTimeInterval(30 * 60))
    }

    func testCarbHintForAFallWithInsulinOnBoard() throws {
        // 165 falling 1.5 mg/dL a minute to 120: 20 minutes from the target of 90; in 45 minutes at 52.5.
        let falling = line(from: 165, slope: -1.5)
        XCTAssertEqual(try XCTUnwrap(DoseHintCalculator.recencyWeightedSlope(falling)), -1.5, accuracy: 1e-9)
        let carbs = try XCTUnwrap(hint(falling, iob: 2))
        XCTAssertTrue(carbs.isCarbs)
        XCTAssertEqual(carbs.minutesAhead, 20)
        // 37.5 mg/dL to make up: 37.5 / 54 x 10 g = 6.9, rounded up.
        XCTAssertEqual(carbs.amount, 7)
        // A slower fall needs under 5 g: nothing worth showing.
        XCTAssertNil(hint(line(from: 150, slope: -1), iob: 2))
        // Nothing on board: the fall is not insulin's doing, no hint.
        XCTAssertNil(hint(falling, iob: 0))
    }

    func testInsulinHintOnlyWhenHighAndNotComingDown() throws {
        let high = line(from: 250, slope: 0)
        // (250 - 90) / 54 = 2.96 U, minus 1 U on board = 1.96, down to 1.5.
        let correction = try XCTUnwrap(hint(high, iob: 1))
        XCTAssertFalse(correction.isCarbs)
        XCTAssertEqual(correction.amount, 1.5)
        XCTAssertNil(correction.minutesAhead)
        // Enough on board already.
        XCTAssertNil(hint(high, iob: 3))
        // In range: only when asked, and only well above the target.
        let inRange = line(from: 160, slope: 0)
        XCTAssertNil(hint(inRange, iob: 0))
        XCTAssertEqual(hint(inRange, iob: 0, inRange: true)?.amount, 1)
        // Near the target nothing is hinted in either direction.
        XCTAssertNil(hint(line(from: 105, slope: 0), iob: 0, inRange: true))
    }

    func testRestrictedModePINIsFourToEightDigits() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "RestrictedModeTests"))
        defaults.removePersistentDomain(forName: "RestrictedModeTests")
        XCTAssertNil(RestrictedMode.pin(defaults: defaults))
        XCTAssertFalse(RestrictedMode.setPIN("123", defaults: defaults))
        XCTAssertFalse(RestrictedMode.setPIN("12a4", defaults: defaults))
        XCTAssertTrue(RestrictedMode.setPIN("1234", defaults: defaults))
        XCTAssertEqual(RestrictedMode.pin(defaults: defaults), "1234")
        RestrictedMode.setPIN(nil, defaults: defaults)
        XCTAssertNil(RestrictedMode.pin(defaults: defaults))
    }

    // MARK: Power saving

    func testPowerSavingNeverAppliesWhileChargingAndAutomaticFollowsLowPowerOrBattery() {
        XCTAssertFalse(ExperimentalPowerSaving.isActive(mode: .off, lowPowerMode: true, batteryLevel: 0.05, charging: false))
        XCTAssertTrue(ExperimentalPowerSaving.isActive(mode: .on, lowPowerMode: false, batteryLevel: 0.9, charging: false))
        XCTAssertFalse(ExperimentalPowerSaving.isActive(mode: .on, lowPowerMode: false, batteryLevel: 0.9, charging: true))
        XCTAssertTrue(ExperimentalPowerSaving.isActive(mode: .automatic, lowPowerMode: true, batteryLevel: 0.9, charging: false))
        XCTAssertTrue(ExperimentalPowerSaving.isActive(mode: .automatic, lowPowerMode: false, batteryLevel: 0.25, charging: false))
        XCTAssertFalse(ExperimentalPowerSaving.isActive(mode: .automatic, lowPowerMode: false, batteryLevel: 0.26, charging: false))
        XCTAssertFalse(ExperimentalPowerSaving.isActive(mode: .automatic, lowPowerMode: false, batteryLevel: nil, charging: false))
        XCTAssertFalse(ExperimentalPowerSaving.isActive(mode: .automatic, lowPowerMode: true, batteryLevel: 0.05, charging: true))
    }

    func testPowerSavingOffAlwaysRefreshes() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "ExperimentalPowerSavingTests"))
        defaults.removePersistentDomain(forName: "ExperimentalPowerSavingTests")
        XCTAssertTrue(ExperimentalPowerSaving.allowsRefresh("widgets", urgent: false, now: start, defaults: defaults))
        XCTAssertTrue(ExperimentalPowerSaving.allowsRefresh("widgets", urgent: false, now: start.addingTimeInterval(60), defaults: defaults))
        defaults.set(70.0, forKey: UserDefaults.Key.lowMarkValue.rawValue)
        defaults.set(180.0, forKey: UserDefaults.Key.highMarkValue.rawValue)
        XCTAssertTrue(ExperimentalPowerSaving.isUrgent(mgDl: 65, defaults: defaults))
        XCTAssertTrue(ExperimentalPowerSaving.isUrgent(mgDl: 190, defaults: defaults))
        XCTAssertFalse(ExperimentalPowerSaving.isUrgent(mgDl: 120, defaults: defaults))
        XCTAssertFalse(ExperimentalPowerSaving.isUrgent(mgDl: nil, defaults: defaults))
    }

    // MARK: Sibionics device information

    func testSibionicsInformationStringsAreReadOnceAndAnUnansweredReadIsNotRepeated() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "SibionicsDeviceStatusTests"))
        defaults.removePersistentDomain(forName: "SibionicsDeviceStatusTests")
        let id = "AAAA"
        let available: [Sibionics2DeviceStatus.Field] = [.modelNumber, .firmwareRevision, .manufacturerName]
        XCTAssertEqual(Sibionics2DeviceStatus.nextFieldToRead(for: id, available: available, userDefaults: defaults), .modelNumber)
        Sibionics2DeviceStatus.beginRead(.modelNumber, for: id, userDefaults: defaults)
        Sibionics2DeviceStatus.finishRead(.modelNumber, value: "GS1", for: id, userDefaults: defaults)
        XCTAssertEqual(Sibionics2DeviceStatus.text(.modelNumber, for: id, userDefaults: defaults), "GS1")
        // The firmware read is never answered: the session ends with it pending.
        XCTAssertEqual(Sibionics2DeviceStatus.nextFieldToRead(for: id, available: available, userDefaults: defaults), .firmwareRevision)
        Sibionics2DeviceStatus.beginRead(.firmwareRevision, for: id, userDefaults: defaults)
        // Next connection: firmware is given up on, the manufacturer is next.
        XCTAssertEqual(Sibionics2DeviceStatus.nextFieldToRead(for: id, available: available, userDefaults: defaults), .manufacturerName)
        // An answer without a value is not asked for again either.
        Sibionics2DeviceStatus.beginRead(.manufacturerName, for: id, userDefaults: defaults)
        Sibionics2DeviceStatus.finishRead(.manufacturerName, value: nil, for: id, userDefaults: defaults)
        XCTAssertNil(Sibionics2DeviceStatus.nextFieldToRead(for: id, available: available, userDefaults: defaults))
        // Deleting the sensor forgets all of it.
        Sibionics2DeviceStatus.clear(for: id, userDefaults: defaults)
        XCTAssertEqual(Sibionics2DeviceStatus.nextFieldToRead(for: id, available: available, userDefaults: defaults), .modelNumber)
    }

    func testSibionicsConnectionLogKeepsTheNewestEventsAndSkipsQuickRepeats() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "SibionicsConnectionLogTests"))
        defaults.removePersistentDomain(forName: "SibionicsConnectionLogTests")
        Sibionics2ConnectionLog.add("connected", for: "id", at: start, userDefaults: defaults)
        Sibionics2ConnectionLog.add("connected", for: "id", at: start.addingTimeInterval(5), userDefaults: defaults)
        Sibionics2ConnectionLog.add("connected", for: "id", at: start.addingTimeInterval(20), userDefaults: defaults)
        XCTAssertEqual(Sibionics2ConnectionLog.entries(for: "ID", userDefaults: defaults).count, 2)
        for index in 0..<(Sibionics2ConnectionLog.maximumEntries + 5) {
            Sibionics2ConnectionLog.add("event \(index)", for: "id", at: start.addingTimeInterval(100 + Double(index)), userDefaults: defaults)
        }
        let entries = Sibionics2ConnectionLog.entries(for: "id", userDefaults: defaults)
        XCTAssertEqual(entries.count, Sibionics2ConnectionLog.maximumEntries)
        XCTAssertEqual(entries.last?.text, "event \(Sibionics2ConnectionLog.maximumEntries + 4)")
        XCTAssertTrue(Sibionics2ConnectionLog.text(for: "id", userDefaults: defaults).hasSuffix("event \(Sibionics2ConnectionLog.maximumEntries + 4)"))
        Sibionics2ConnectionLog.clear(for: "id", userDefaults: defaults)
        XCTAssertTrue(Sibionics2ConnectionLog.entries(for: "id", userDefaults: defaults).isEmpty)
    }

    // MARK: Chart cursor

    func testCursorFindsTheNearestReading() {
        let dates = [0, 5, 10, 15].map { start.addingTimeInterval(TimeInterval($0 * 60)) }
        XCTAssertEqual(RootHomeMainChartView.nearestIndex(in: dates, to: start.addingTimeInterval(7 * 60)), 1)
        XCTAssertEqual(RootHomeMainChartView.nearestIndex(in: dates, to: start.addingTimeInterval(8 * 60)), 2)
        XCTAssertEqual(RootHomeMainChartView.nearestIndex(in: dates, to: start.addingTimeInterval(-60)), 0)
        XCTAssertEqual(RootHomeMainChartView.nearestIndex(in: dates, to: start.addingTimeInterval(99 * 60)), 3)
        XCTAssertNil(RootHomeMainChartView.nearestIndex(in: [], to: start))
    }

    func testCursorGeometryMapsTimeAndGlucose() {
        let geometry = GlucoseChartCursorGeometry()
        XCTAssertNil(geometry.date(atX: 10))
        geometry.update(plotRect: CGRect(x: 10, y: 0, width: 200, height: 100), xDomain: start...start.addingTimeInterval(3600), yDomain: 40...240)
        XCTAssertEqual(geometry.date(atX: 110), start.addingTimeInterval(1800))
        XCTAssertEqual(geometry.date(atX: -50), start)
        XCTAssertEqual(geometry.x(for: start.addingTimeInterval(900)), 60)
        XCTAssertEqual(geometry.y(forMgDl: 140), 50)
    }

    // MARK: Chart helpers

    func testGlucoseLineBreaksAtGapsAndChangesColourWithTheRange() {
        let dates = [0, 5, 10, 15, 40].map { start.addingTimeInterval(TimeInterval($0 * 60)) }
        let runs = GlucoseChartExperimentalPlots.lineRuns(values: [100, 110, 200, 210, 220], dates: dates) { $0 >= 180 ? .red : .green }
        XCTAssertEqual(runs.map { $0.points.map(\.mgDl) }, [[100, 110, 200], [200, 210], [220]])
        XCTAssertEqual(runs.map(\.color), [.green, .red, .red])
    }

    func testPredictionIsCutAtTheChartEdge() {
        var plots = GlucoseChartExperimentalPlots()
        plots.prediction = [0, 5, 10].map { GlucoseChartExperimentalPlots.PredictionPoint(date: start.addingTimeInterval(TimeInterval($0 * 60)), mgDl: 100 + Double($0)) }
        let points = plots.predictionPoints(until: start.addingTimeInterval(7.5 * 60))
        XCTAssertEqual(points.map(\.mgDl), [100, 105, 107.5])
    }

    // MARK: Body weight, periods, macros, intensity

    func testBodyWeightSelectsTheDosePerKilogramCurve() {
        // 14 U at 70 kg is Fiasp's 0.2 U/kg study dose; without a weight the 0.1 U/kg reference applies.
        let weighted = InsulinCurveCatalogue.curve(for: .fiasp, units: 14, bodyWeightKg: 70)
        XCTAssertEqual(InsulinCurveMath.cumulativeFraction(weighted, elapsedMinutes: 120), 0.439_609_643, accuracy: 1e-6)
        let reference = InsulinCurveCatalogue.curve(for: .fiasp, units: 14)
        XCTAssertEqual(InsulinCurveMath.cumulativeFraction(reference, elapsedMinutes: 120), 0.552_955_201, accuracy: 1e-6)
        XCTAssertEqual(InsulinCurveCatalogue.curve(for: .fiasp, units: 14, bodyWeightKg: 5), reference)
    }

    func testPeriodsReplaceTheSingleValuesFromTheirStart() {
        var model = ExperimentalPredictionModel()
        model.timeZone = TimeZone(identifier: "UTC")!
        model.periods = [ExperimentalPredictionPeriod(startMinute: 360, carbRatio: 8, insulinSensitivityMgDl: 40, carbAbsorption: 30)]
        let midnight = Date(timeIntervalSince1970: (start.timeIntervalSince1970 / 86_400).rounded(.down) * 86_400)
        XCTAssertEqual(model.parameters(at: midnight.addingTimeInterval(5 * 3600)).carbRatio, ExperimentalPredictionModel.defaultCarbRatio)
        let morning = model.parameters(at: midnight.addingTimeInterval(7 * 3600))
        XCTAssertEqual(morning.carbRatio, 8)
        XCTAssertEqual(morning.insulinSensitivityMgDl, 40)
        XCTAssertEqual(morning.carbAbsorption, 30)
    }

    func testPeriodsEncodeSortedUniqueAndClamped() {
        let periods = [ExperimentalPredictionPeriod(startMinute: 720, carbRatio: 50, insulinSensitivityMgDl: 54, carbAbsorption: 35),
                       ExperimentalPredictionPeriod(startMinute: 360, carbRatio: 8, insulinSensitivityMgDl: 40, carbAbsorption: 30),
                       ExperimentalPredictionPeriod(startMinute: 360, carbRatio: 9, insulinSensitivityMgDl: 41, carbAbsorption: 31)]
        let decoded = ExperimentalPredictionPeriod.decode(ExperimentalPredictionPeriod.encode(periods))
        XCTAssertEqual(decoded.map(\.startMinute), [360, 720])
        XCTAssertEqual(decoded.first?.carbRatio, 8)
        XCTAssertEqual(decoded.last?.carbRatio, 30)
        XCTAssertEqual(ExperimentalPredictionPeriod.sanitized((1...10).map {
            ExperimentalPredictionPeriod(startMinute: $0 * 60, carbRatio: 10, insulinSensitivityMgDl: 54, carbAbsorption: 35) }).count, 7)
    }

    func testProteinAndFatAddJugglucoNGsDelayedTail() {
        var model = ExperimentalPredictionModel()
        model.macrosEnabled = true
        let meal = ExperimentalTreatment(date: start, amount: 40, kind: .carbs, notes: ExperimentalTreatment.macrosNotes(protein: 20, fat: 15))
        XCTAssertEqual(meal.notes, "P:20 F:15")
        XCTAssertEqual(meal.macros?.protein, 20)
        XCTAssertEqual(meal.macros?.fat, 15)
        // 216 mg/dL from the carbs plus 11.825 g equivalent from 2.15 fat-protein units.
        XCTAssertEqual(model.treatmentDelta(meal, at: start.addingTimeInterval(7 * 3600), baseline: start), 279.855, accuracy: 1e-6)
        model.macrosEnabled = false
        XCTAssertEqual(model.treatmentDelta(meal, at: start.addingTimeInterval(7 * 3600), baseline: start), 216, accuracy: 1e-9)
    }

    func testExerciseIntensityScalesTheDrop() {
        let model = ExperimentalPredictionModel()
        let intense = ExperimentalTreatment(date: start, amount: 60, kind: .exercise, notes: "intensity:intense")
        XCTAssertEqual(intense.intensity, .intense)
        XCTAssertEqual(model.treatmentDelta(intense, at: start.addingTimeInterval(3600), baseline: start), -11.88, accuracy: 1e-9)
        let unknown = ExperimentalTreatment(date: start, amount: 60, kind: .exercise, notes: nil)
        XCTAssertEqual(model.treatmentDelta(unknown, at: start.addingTimeInterval(3600), baseline: start), -5.94, accuracy: 1e-9)
    }

    // MARK: Prediction accuracy

    func testAccuracyScoresEachHorizonAgainstTheReadingsThatFollowed() throws {
        // Built term by term: the one-line closure is too slow for the type checker of Xcode 27.
        let readings = (0...12).map { (index: Int) -> (date: Date, mgDl: Double) in
            let seconds: TimeInterval = TimeInterval(index * 5 * 60)
            let value: Double = 100 + Double(index) * 2
            return (date: start.addingTimeInterval(seconds), mgDl: value)
        }
        let forecast = RecordedForecast(origin: start, originMgDl: 100, predicted: [15: 110, 30: 120, 60: 90, 120: 100])
        let report = PredictionAccuracy.report(forecasts: [forecast], readings: readings, now: start.addingTimeInterval(60 * 60))
        let byHorizon = Dictionary(uniqueKeysWithValues: report.map { ($0.horizonMinutes, $0) })
        XCTAssertEqual(byHorizon[15]?.meanAbsoluteError, 4)
        XCTAssertEqual(byHorizon[30]?.bias, 8)
        XCTAssertEqual(byHorizon[60]?.bias, -34)
        XCTAssertEqual(byHorizon[60]?.noChangeMeanAbsoluteError, 24)
        XCTAssertEqual(byHorizon[120]?.count, 0)
        XCTAssertEqual(byHorizon[120]?.pending, 1)
        // Between readings five minutes apart the value is interpolated.
        XCTAssertEqual(try XCTUnwrap(PredictionAccuracy.actual(at: start.addingTimeInterval(150), readings: readings, maximumGap: 12.5 * 60)), 101, accuracy: 1e-9)
        XCTAssertEqual(PredictionAccuracy.maximumGap(readings: readings), 12.5 * 60)
    }

    func testRecordKeepsTheForecastAtEachScoredHorizon() throws {
        let points = (0...24).map { GlucosePredictionPoint(date: start.addingTimeInterval(TimeInterval($0 * 5 * 60)), value: 100 + Double($0), confidence: 1, unclampedValue: 100 + Double($0)) }
        let record = try XCTUnwrap(PredictionAccuracyRecorder.record(from: points))
        XCTAssertEqual(record.originMgDl, 100)
        XCTAssertEqual(record.predicted, [15: 103, 30: 106, 60: 112, 120: 124])
    }

    // MARK: Nightscout

    func testNightscoutForecastUsesTheOpenAPSPredBGsShape() throws {
        let points = (0...3).map { GlucosePredictionPoint(date: start.addingTimeInterval(TimeInterval($0 * 5 * 60)), value: 120.4 - Double($0), confidence: 1, unclampedValue: 0) }
        let status = try XCTUnwrap(ExperimentalNightscoutPrediction.deviceStatus(forecast: points, now: start))
        XCTAssertEqual(status["device"] as? String, "xDrip4iOS")
        let suggested = try XCTUnwrap((status["openaps"] as? [String: Any])?["suggested"] as? [String: Any])
        XCTAssertEqual(suggested["bg"] as? Int, 120)
        XCTAssertEqual((suggested["predBGs"] as? [String: [Int]])?["IOB"], [120, 119, 118, 117])
        XCTAssertNil(ExperimentalNightscoutPrediction.deviceStatus(forecast: Array(points.prefix(1)), now: start))
    }

    // MARK: Sibionics manual sensitivity

    func testManualSensitivityOverridesEveryCodeWhenSupported() {
        let automatic = Sibionics2FactorySensitivity.effectiveSensitivity(advertisedName: nil, variant: .sibionics1, sibionics1Family: .chinese)
        XCTAssertEqual(automatic, 1.27, accuracy: 1e-9)
        XCTAssertEqual(Sibionics2FactorySensitivity.effectiveSensitivity(advertisedName: nil, variant: .sibionics1, sibionics1Family: .chinese,
                                                                          manualSensitivity: 1.5), 1.5)
        XCTAssertEqual(Sibionics2FactorySensitivity.effectiveSensitivity(advertisedName: nil, variant: .sibionics1, sibionics1Family: .chinese,
                                                                          manualSensitivity: 3.0), automatic)
    }

    // MARK: Predicted low alert

    private func forecast(_ values: [Double]) -> [GlucosePredictionPoint] {
        values.enumerated().map { GlucosePredictionPoint(date: start.addingTimeInterval(TimeInterval($0.offset * 5 * 60)), value: $0.element, confidence: 1, unclampedValue: $0.element) }
    }

    func testPredictedLowFiresOnlyWithinTheLeadTimeAndWhileStillAbove() throws {
        let points = forecast([95, 90, 85, 78, 72, 68])
        XCTAssertNil(PredictedLowAlert.crossing(forecast: points, currentMgDl: 95, thresholdMgDl: 70, leadMinutes: 20))
        let crossing = try XCTUnwrap(PredictedLowAlert.crossing(forecast: points, currentMgDl: 95, thresholdMgDl: 70, leadMinutes: 25))
        XCTAssertEqual(crossing.minutes, 25)
        XCTAssertEqual(crossing.mgDl, 68)
        // Already below: the ordinary low alert covers it.
        XCTAssertNil(PredictedLowAlert.crossing(forecast: points, currentMgDl: 65, thresholdMgDl: 70, leadMinutes: 30))
        XCTAssertNil(PredictedLowAlert.crossing(forecast: [], currentMgDl: 95, thresholdMgDl: 70, leadMinutes: 30))
    }

    func testPredictedLowIsANewDisabledByDefaultGlucoseAlert() {
        XCTAssertEqual(AlertKind.predictedLow.rawValue, 16)
        XCTAssertTrue(AlertKind.predictedLow.defaultIsDisabled())
        XCTAssertTrue(AlertKind.predictedLow.valueIsABgValue())
        XCTAssertEqual(AlertKind.predictedLow.defaultAlertValue(), ConstantsDefaultAlertLevels.low)
        let kinds = AlertKind.visibleAlertKinds(for: .Libre2)
        XCTAssertEqual(kinds.firstIndex(of: .predictedLow), (kinds.firstIndex(of: .low) ?? -2) + 1)
    }

    func testPredictedHighFiresOnlyWithinTheLeadTimeAndWhileStillBelow() throws {
        let points = forecast([150, 160, 170, 185, 190])
        XCTAssertNil(PredictedHighAlert.crossing(forecast: points, currentMgDl: 150, thresholdMgDl: 180, leadMinutes: 10))
        let crossing = try XCTUnwrap(PredictedHighAlert.crossing(forecast: points, currentMgDl: 150, thresholdMgDl: 180, leadMinutes: 15))
        XCTAssertEqual(crossing.minutes, 15)
        XCTAssertEqual(crossing.mgDl, 185)
        // Already above: the ordinary high alert covers it.
        XCTAssertNil(PredictedHighAlert.crossing(forecast: points, currentMgDl: 190, thresholdMgDl: 180, leadMinutes: 30))
    }

    func testInsulinOnBoardCoversOnlyARealOvershoot() {
        // 0.5 U × 54 mg/dL = 27 mg/dL covers a 20 mg/dL overshoot; 0.3 U (16.2) does not.
        XCTAssertTrue(PredictedHighAlert.insulinCovers(projectedMgDl: 200, thresholdMgDl: 180, iobUnits: 0.5, insulinSensitivityMgDl: 54))
        XCTAssertFalse(PredictedHighAlert.insulinCovers(projectedMgDl: 200, thresholdMgDl: 180, iobUnits: 0.3, insulinSensitivityMgDl: 54))
        // No overshoot, no insulin, no sensitivity or a zero factor never cover.
        XCTAssertFalse(PredictedHighAlert.insulinCovers(projectedMgDl: 170, thresholdMgDl: 180, iobUnits: 5, insulinSensitivityMgDl: 54))
        XCTAssertFalse(PredictedHighAlert.insulinCovers(projectedMgDl: 200, thresholdMgDl: 180, iobUnits: 0, insulinSensitivityMgDl: 54))
        XCTAssertFalse(PredictedHighAlert.insulinCovers(projectedMgDl: 200, thresholdMgDl: 180, iobUnits: 1, insulinSensitivityMgDl: 0))
        XCTAssertFalse(PredictedHighAlert.insulinCovers(projectedMgDl: 200, thresholdMgDl: 180, iobUnits: 1, insulinSensitivityMgDl: 54,
                                                        coverageFactor: 0))
    }

    func testPredictedHighIsANewDisabledByDefaultGlucoseAlert() {
        XCTAssertEqual(AlertKind.predictedHigh.rawValue, 17)
        XCTAssertTrue(AlertKind.predictedHigh.defaultIsDisabled())
        XCTAssertTrue(AlertKind.predictedHigh.valueIsABgValue())
        XCTAssertEqual(AlertKind.predictedHigh.defaultAlertValue(), ConstantsDefaultAlertLevels.high)
        XCTAssertEqual(SameDirectionAlertRule.direction(of: .predictedHigh), "rising")
        let kinds = AlertKind.visibleAlertKinds(for: .Libre2)
        XCTAssertEqual(kinds.firstIndex(of: .predictedHigh), (kinds.firstIndex(of: .high) ?? -2) + 1)
    }

    // MARK: Settings

    func testSettingsDefaultsAndClamping() {
        let suite = "ExperimentalFeaturesTests"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertFalse(defaults.experimentalPredictionEnabled)
        XCTAssertTrue(defaults.experimentalPredictionTrendMomentum)
        XCTAssertEqual(defaults.experimentalPredictionHorizonMinutes, 120)
        XCTAssertEqual(defaults.experimentalPredictionInsulinSensitivityMgDl, 54)
        XCTAssertEqual(defaults.experimentalGlucoseChartStyle, .points)
        defaults.set(75, forKey: "experimentalPredictionHorizonMinutes")
        XCTAssertEqual(defaults.experimentalPredictionHorizonMinutes, 120)
        defaults.experimentalPredictionCarbRatio = 50
        XCTAssertEqual(defaults.experimentalPredictionCarbRatio, 30)
        defaults.set(55.0, forKey: "localInsulinPeak")
        XCTAssertEqual(defaults.experimentalBolusInsulin, .fiasp)
        defaults.experimentalBolusInsulin = .lispro
        XCTAssertEqual(defaults.experimentalBolusInsulin, .lispro)
    }

    @MainActor
    func testExperimentalScreenSitsBeforeAboutWithItsRows() throws {
        let rootRows = SettingsListFactory.makeRootSections(coreDataManager: nil, selectedFollowerActions: .none)
            .flatMap { $0.section().rows.map(\.id) }
        XCTAssertLessThan(try XCTUnwrap(rootRows.firstIndex(of: "settingsRoot.experimental")),
                          try XCTUnwrap(rootRows.firstIndex(of: "settingsRoot.aboutAndHelp")))
        let sections = SettingsListFactory.makeGroupSections(.experimental, coreDataManager: nil, selectedFollowerActions: .none,
                                                             presenter: SettingsActionPresenter(router: SettingsRouter()))
        // What is on, what is worth trying, every theme.
        let base = SettingsRootSection.experimental.rawValue * 10
        XCTAssertEqual(sections.map(\.id), [base, base + 1, base + 2])
        XCTAssertTrue(sections.allSatisfy { $0.section().title != nil })
        XCTAssertEqual(sections[1].section().rows.last?.id, "experimental.recommended")
        XCTAssertLessThanOrEqual(sections[1].section().rows.count, ExperimentalOverview.maximumCandidates + 1)
        XCTAssertEqual(sections[2].section().rows.map(\.id),
                       ["experimental.chartAndHome", "experimental.trend", "experimental.prediction",
                        "experimental.treatments", "experimental.alerts", "experimental.restricted", "experimental.powerSaving"])
        // Shortcuts are not listed twice in Settings search.
        XCTAssertTrue(sections[0].section().rows.allSatisfy { !$0.isSearchable })
    }

    /// The overview lists what is on, and a switch turned on there stays in place.
    @MainActor
    func testExperimentalOverviewFollowsTheSwitches() {
        let defaults = UserDefaults.standard
        let keys = ["experimentalPredictionEnabled", "experimentalSmartAlerting"]
        let previous = keys.map { defaults.object(forKey: $0) }
        defer { for (key, value) in zip(keys, previous) { defaults.set(value, forKey: key) } }
        defaults.experimentalPredictionEnabled = false
        defaults.experimentalSmartAlerting = false
        let sections = SettingsListFactory.makeGroupSections(.experimental, coreDataManager: nil, selectedFollowerActions: .none,
                                                             presenter: SettingsActionPresenter(router: SettingsRouter()))
        XCTAssertFalse(sections[0].section().rows.contains { $0.id == "experimental.on.prediction" })
        defaults.experimentalPredictionEnabled = true
        XCTAssertTrue(sections[0].section().rows.contains { $0.id == "experimental.on.prediction" })
        XCTAssertTrue(sections[1].section().rows.contains { $0.id == "experimental.alerts.smartAlerting" })
        defaults.experimentalSmartAlerting = true
        XCTAssertTrue(sections[1].section().rows.contains { $0.id == "experimental.alerts.smartAlerting" })
        XCTAssertTrue(sections[0].section().rows.contains { $0.id == "experimental.on.alerts" })
        XCTAssertEqual(ExperimentalOverview.shortList(["a", "b"]), "a, b")
        XCTAssertTrue(ExperimentalOverview.shortList(["a", "b", "c", "d"]).hasPrefix("a, b"))
    }

    /// The settings that used to sit on the root list now live on three themed screens, each exactly once.
    @MainActor
    func testExperimentalThemeScreensHoldTheirRows() {
        let presenter = SettingsActionPresenter(router: SettingsRouter())
        func rowIDs(_ screen: SettingsScreen) -> [String] {
            screen.makeSections(presenter).flatMap { $0.section().rows.map(\.id) }
        }
        XCTAssertEqual(rowIDs(ExperimentalSettingsViewModel.chartAndHomeScreen),
                       ["experimental.chartStyle", "experimental.chartCursor", "experimental.chartExtremes", "experimental.chartEvents",
                        "experimental.chartDateJump", "experimental.homeQuickLog", "experimental.colours",
                        "experimental.uncertaintyRibbon",
                        "experimental.sensorDayCounter"])
        XCTAssertEqual(rowIDs(ExperimentalSettingsViewModel.trendScreen),
                       ["experimental.trendEngine", "experimental.trendEngineCausalFilter"])
        XCTAssertEqual(rowIDs(ExperimentalSettingsViewModel.treatmentsScreen),
                       ["experimental.insulins", "experimental.pens", "experimental.meters", "experimental.glucoMen",
                        "experimental.journalCalibration", "experimental.nightscoutIob", "experimental.foodPhoto",
                        "experimental.doseCalculator", "experimental.healthActivity"])
        XCTAssertEqual(rowIDs(ExperimentalSettingsViewModel.predictionScreen),
                       ["experimental.prediction.enabled", "experimental.prediction.preview", "experimental.prediction.horizon",
                        "experimental.accuracy.show", "experimental.accuracy.enabled", "experimental.accuracy.range",
                        "experimental.prediction.sensitivity", "experimental.prediction.carbRatio", "experimental.prediction.absorption",
                        "experimental.prediction.suggest", "experimental.prediction.more", "experimental.prediction.alerts",
                        "experimental.prediction.doseHints", "experimental.prediction.nightscoutUpload"])
        let more = rowIDs(ExperimentalSettingsViewModel.predictionMoreScreen)
        for id in ["momentum", "adaptive", "blend", "periods", "bodyWeight", "bodyWeightHealth", "macros"] {
            XCTAssertTrue(more.contains("experimental.prediction." + id), id)
        }
        XCTAssertEqual(rowIDs(ExperimentalSettingsViewModel.predictionAlertsScreen),
                       ["experimental.predictedLow.lead", "experimental.predictedLow.evidence", "experimental.predictedHigh.lead",
                        "experimental.predictedHigh.iobCoverage"])
        XCTAssertEqual(rowIDs(ExperimentalSettingsViewModel.doseCalculatorScreen),
                       ["experimental.doseCalculator.enabled", "experimental.doseCalculator.warning", "experimental.doseCalculator.warningNoCarbs",
                        "experimental.doseCalculator.carbRatio", "experimental.doseCalculator.sensitivity", "experimental.doseCalculator.target",
                        "experimental.doseCalculator.periods"])
    }
}

/// JugglucoNG `AdaptiveGlucoseForecastTests`: the adaptive forecast learns only from the past,
/// needs two days before it answers, never reads across a sensor change or a gap, survives a save
/// and load, and on data with a learnable pattern beats assuming no change. The expectations were
/// checked with a Python port of the Swift code on the same generated data.
final class AdaptiveGlucoseForecastTests: XCTestCase {
    private let utc = TimeZone(identifier: "UTC")!
    private let start: TimeInterval = 1_800_000_000
    private let minute: TimeInterval = 60
    private let day: TimeInterval = 24 * 60 * 60

    /// SplitMix64, so the generated history is the same on every run and in the Python check.
    private struct SplitMix64 {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
        mutating func between(_ low: Double, _ high: Double) -> Double {
            low + (high - low) * (Double(next() >> 11) * 0x1p-53)
        }
    }

    /// Five-minute readings of a mean-reverting process with momentum: glucose drifts toward 130
    /// and a move tends to continue for a while.
    private func history(days: Double, seed: UInt64 = 1, sensorChangeAt: TimeInterval? = nil) -> AdaptiveHistory {
        var rng = SplitMix64(state: seed)
        let count = Int(days * 24 * 12)
        var glucose = 130.0, velocity = 0.0
        var times: [TimeInterval] = [], values: [Double] = []
        for index in 0..<count {
            velocity = 0.85 * velocity + 0.02 * (130.0 - glucose) + rng.between(-2.5, 2.5) + 1.5 * sin(2 * Double.pi * Double(index) / 288.0)
            glucose += velocity
            times.append(start + Double(index) * 5 * minute)
            values.append(min(max(glucose, 40), 400))
        }
        let sensors: [String?] = times.map { time in sensorChangeAt.map { time >= $0 } == true ? "B" : "A" }
        return AdaptiveHistory.of(times: times, mgDl: values, sensors: sensors)
    }

    private func date(_ seconds: TimeInterval) -> Date { Date(timeIntervalSince1970: seconds) }

    private func keeping(_ history: AdaptiveHistory, _ keep: (TimeInterval) -> Bool) -> AdaptiveHistory {
        let indices = history.times.indices.filter { keep(history.times[$0]) }
        return AdaptiveHistory(times: indices.map { history.times[$0] }, mgDl: indices.map { history.mgDl[$0] },
                               segment: indices.map { history.segment[$0] })
    }

    func testNoModelBeforeTwoDaysOfHistory() throws {
        let short = history(days: 1.5)
        XCTAssertNil(AdaptiveGlucoseForecast.fit(short, now: date(try XCTUnwrap(short.times.last)), timeZone: utc))
        let model = try XCTUnwrap(AdaptiveGlucoseForecast.fit(history(days: 2.5), now: date(start + 2.5 * day), timeZone: utc))
        XCTAssertEqual(model.trainingRows, 701)
        XCTAssertNil(model.holdoutRMSE, "fewer than four days: nothing held back")
    }

    func testItLearnsOnlyFromOutcomesBeforeNow() throws {
        let now = start + 5 * day
        let past = history(days: 6)
        // Same past, a different future after `now`: the fitted model must be identical.
        let altered = AdaptiveHistory(times: past.times, mgDl: zip(past.times, past.mgDl).map { $0.0 <= now ? $0.1 : $0.1 * 0.5 + 60 },
                                      segment: past.segment)
        let a = try XCTUnwrap(AdaptiveGlucoseForecast.fit(past, now: date(now), timeZone: utc))
        let b = try XCTUnwrap(AdaptiveGlucoseForecast.fit(altered, now: date(now), timeZone: utc))
        XCTAssertEqual(a, b)
    }

    func testItBeatsNoChangeOnALearnablePattern() throws {
        let train = history(days: 10, seed: 3)
        let model = try XCTUnwrap(AdaptiveGlucoseForecast.fit(train, now: date(try XCTUnwrap(train.times.last)), timeZone: utc))
        XCTAssertNotNil(model.holdoutRMSE, "holdout checked on 10 days")
        XCTAssertTrue(model.isReliable)

        // Fresh data from the same process, never seen in training.
        let test = history(days: 3, seed: 9)
        let k30 = try XCTUnwrap(model.horizons.firstIndex(of: 30))
        var squaredModel = 0.0, squaredNoChange = 0.0, count = 0
        for index in 24..<(test.count - 6) {
            guard let deltas = AdaptiveGlucoseForecast.forecastDeltas(model, history: test, origin: date(test.times[index]), timeZone: utc),
                  let delta = deltas[k30] else { continue }
            let actual = test.mgDl[index + 6] - test.mgDl[index]
            squaredModel += (delta - actual) * (delta - actual)
            squaredNoChange += actual * actual
            count += 1
        }
        XCTAssertGreaterThan(count, 500)
        // The Python port measures 0.43 here.
        XCTAssertLessThan(squaredModel, squaredNoChange * 0.9)
    }

    func testFeaturesNeverReachAcrossASensorChange() throws {
        let change = start + 3 * day
        let changed = history(days: 4, sensorChangeAt: change)
        let model = try XCTUnwrap(AdaptiveGlucoseForecast.fit(changed, now: date(start + 4 * day - 10 * minute), timeZone: utc))
        // Within the new sensor's first hour the past hour belongs to the old sensor: no answer.
        XCTAssertNil(AdaptiveGlucoseForecast.forecastDeltas(model, history: changed, origin: date(change + 30 * minute), timeZone: utc))
        XCTAssertNotNil(AdaptiveGlucoseForecast.forecastDeltas(model, history: changed, origin: date(change + 65 * minute), timeZone: utc))
    }

    func testAGapLeavesNoFeaturesUntilAnHourOfReadingsIsBack() throws {
        let gapStart = start + 2 * day
        let gapped = keeping(history(days: 3)) { !(gapStart...(gapStart + 3 * 60 * minute)).contains($0) }
        let model = try XCTUnwrap(AdaptiveGlucoseForecast.fit(history(days: 3), now: date(start + 3 * day - 10 * minute), timeZone: utc))
        let firstAfter = gapStart + 3 * 60 * minute + 5 * minute
        XCTAssertNil(AdaptiveGlucoseForecast.forecastDeltas(model, history: gapped, origin: date(firstAfter), timeZone: utc))
        XCTAssertNotNil(AdaptiveGlucoseForecast.forecastDeltas(model, history: gapped, origin: date(firstAfter + 60 * minute), timeZone: utc))
    }

    func testAHoleInsideTheHourIsCaughtEvenWhenEverySpotLookupLands() throws {
        // Readings at t−60 and from t−35 on: the 5/15/30/60-minute lookups all find values, but
        // 25 minutes of the hour are missing, so the features must not be formed.
        let full = history(days: 3)
        let t = full.times[full.count - 40]
        let holed = keeping(full) { $0 <= t - 60 * minute || $0 >= t - 35 * minute }
        let model = try XCTUnwrap(AdaptiveGlucoseForecast.fit(full, now: date(try XCTUnwrap(full.times.last)), timeZone: utc))
        XCTAssertNotNil(AdaptiveGlucoseForecast.forecastDeltas(model, history: full, origin: date(t), timeZone: utc))
        XCTAssertNil(AdaptiveGlucoseForecast.forecastDeltas(model, history: holed, origin: date(t), timeZone: utc))
    }

    func testASavedModelLoadsBackTheSame() throws {
        let model = try XCTUnwrap(AdaptiveGlucoseForecast.fit(history(days: 5), now: date(start + 5 * day - 10 * minute), timeZone: utc))
        let loaded = try XCTUnwrap(AdaptiveForecastModel.decode(model.encoded()))
        XCTAssertEqual(loaded, model)
        let other = AdaptiveForecastModel(version: 99, trainedAt: model.trainedAt, horizons: model.horizons, means: model.means,
                                          scales: model.scales, weights: model.weights, trainingRows: model.trainingRows,
                                          trainingDays: model.trainingDays, holdoutRMSE: model.holdoutRMSE,
                                          holdoutNoChangeRMSE: model.holdoutNoChangeRMSE)
        XCTAssertNil(AdaptiveForecastModel.decode(other.encoded()), "another version is not loaded")
        XCTAssertNil(AdaptiveForecastModel.decode(Data("garbage".utf8)))
    }

    func testReliabilityAllowsTwoPercentOverNoChange() {
        func model(_ holdout: Double?, _ noChange: Double?) -> AdaptiveForecastModel {
            AdaptiveForecastModel(version: 1, trainedAt: Date(), horizons: [30], means: [], scales: [], weights: [nil], trainingRows: 0,
                                  trainingDays: 0, holdoutRMSE: holdout, holdoutNoChangeRMSE: noChange)
        }
        XCTAssertTrue(model(nil, nil).isReliable)
        XCTAssertTrue(model(10, 9.9).isReliable)
        XCTAssertFalse(model(10.2, 9.9).isReliable)
    }

    func testPointsFollowTheHorizonWithTheStandardConfidenceRamp() throws {
        let origin = date(start)
        let points = try XCTUnwrap(AdaptiveGlucoseForecast.points(baseline: (origin, 100), deltas: Array(repeating: 10, count: 24),
                                                                   horizons: AdaptiveGlucoseForecast.horizons, horizonMinutes: 30))
        XCTAssertEqual(points.count, 7)
        XCTAssertEqual(points.last?.date, origin.addingTimeInterval(30 * minute))
        XCTAssertEqual(points.last?.value, 110)
        XCTAssertEqual(points[3].confidence, 0.88 - 0.62 * sqrt(0.5), accuracy: 1e-12)
        XCTAssertEqual(points[6].confidence, 0.26, accuracy: 1e-12)
        // At most two hours, whatever the forecast length; values clamped like the chart's.
        let low = try XCTUnwrap(AdaptiveGlucoseForecast.points(baseline: (origin, 100), deltas: Array(repeating: -100, count: 24),
                                                                horizons: AdaptiveGlucoseForecast.horizons, horizonMinutes: 240))
        XCTAssertEqual(low.count, 25)
        XCTAssertEqual(low.last?.value, 18)
        XCTAssertEqual(low.last?.unclampedValue, 0)
    }

    func testGaussianSolve() {
        let x = AdaptiveGlucoseForecast.gaussianSolve([[2, 1], [1, 3]], [3, 5])
        XCTAssertEqual(x[0], 0.8, accuracy: 1e-12)
        XCTAssertEqual(x[1], 1.4, accuracy: 1e-12)
    }

    func testChartReadingsNewerThanTheStoreJoinTheNewestSensor() {
        var readings = AdaptiveReadings(times: [start, start + 300], mgDl: [100, 110], sensors: ["s1", "s1"])
        readings.appendNewer(dates: [date(start + 300), date(start + 600), date(start + 900)], values: [110, 120, 130],
                             until: date(start + 600))
        XCTAssertEqual(readings.times, [start, start + 300, start + 600])
        XCTAssertEqual(readings.mgDl, [100, 110, 120])
        XCTAssertEqual(readings.sensors, ["s1", "s1", "s1"])
    }

    func testWithoutAModelTheStandardForecastWithoutTrendIsShown() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "AdaptiveGlucoseForecastTests"))
        defaults.removePersistentDomain(forName: "AdaptiveGlucoseForecastTests")
        let standard = [GlucosePredictionPoint(date: date(start), value: 100, confidence: 1, unclampedValue: 100),
                        GlucosePredictionPoint(date: date(start + 300), value: 101, confidence: 0.8, unclampedValue: 101)]
        var askedMomentum: Bool?
        let shown = AdaptiveForecastStore.shownForecast(readings: AdaptiveReadings(), standard: { askedMomentum = $0; return standard },
                                                        horizonMinutes: 120, defaults: defaults, now: date(start + 300))
        XCTAssertFalse(shown.isAdaptive)
        XCTAssertEqual(shown.points, standard)
        XCTAssertEqual(askedMomentum, false)
        XCTAssertEqual(AdaptiveForecastStore.status(defaults: defaults), .learning)
    }

    // MARK: Treatment features (fork extension)

    private func smoothstep(_ x: Double) -> Double {
        let clamped = min(max(x, 0), 1)
        return clamped * clamped * (3 - 2 * clamped)
    }

    /// The history above plus a treatment every four hours whose effect builds up over two hours
    /// (a smoothstep), with the treatment features that describe it: what the momentum features
    /// cannot see yet, the treatment features already know.
    private func treatedHistory(days: Double, seed: UInt64) -> (history: AdaptiveHistory, features: (TimeInterval) -> [Double]) {
        var rng = SplitMix64(state: seed)
        var eventRng = SplitMix64(state: seed + 100)
        let count = Int(days * 24 * 12)
        let duration: TimeInterval = 7200
        let times = (0..<count).map { start + Double($0) * 5 * minute }
        var events: [(time: TimeInterval, amount: Double)] = []
        for index in 0..<count where index % 48 == 7 { events.append((times[index], eventRng.between(-60, 60))) }
        func effect(_ t: TimeInterval) -> Double {
            var total = 0.0
            for event in events where event.time <= t { total += event.amount * smoothstep((t - event.time) / duration) }
            return total
        }
        var glucose = 130.0, velocity = 0.0, previous = 0.0
        var values: [Double] = []
        for index in 0..<count {
            velocity = 0.85 * velocity + 0.02 * (130.0 - glucose) + rng.between(-2.5, 2.5) + 1.5 * sin(2 * Double.pi * Double(index) / 288.0)
            let current = effect(times[index])
            glucose += velocity + (current - previous)
            previous = current
            values.append(min(max(glucose, 40), 400))
        }
        let features: (TimeInterval) -> [Double] = { t in
            var insulin = 0.0, carbs = 0.0, near = 0.0
            for event in events {
                if event.time > t { break }
                let remaining = event.amount * (1 - self.smoothstep((t - event.time) / duration))
                if event.amount < 0 { insulin += remaining } else { carbs += remaining }
                near += event.amount * (self.smoothstep((t + 1800 - event.time) / duration) - self.smoothstep((t - event.time) / duration))
            }
            return [insulin, carbs, near]
        }
        return (AdaptiveHistory.of(times: times, mgDl: values, sensors: times.map { _ in "A" }), features)
    }

    func testTreatmentFeaturesAreKeptWhenTheyBeatTheCGMOnlyModel() throws {
        let train = treatedHistory(days: 10, seed: 5)
        let now = date(try XCTUnwrap(train.history.times.last))
        let model = try XCTUnwrap(AdaptiveGlucoseForecast.fit(train.history, now: now, timeZone: utc,
                                                              treatmentFeatures: train.features, treatmentSignature: "s"))
        XCTAssertEqual(model.usesTreatments, true)
        XCTAssertEqual(model.featureCount, 11)
        XCTAssertEqual(model.treatmentSignature, "s")
        // The Python port measures 9.65 against 10.18 mg/dL on the held-back days.
        let holdout = try XCTUnwrap(model.holdoutRMSE), cgmOnly = try XCTUnwrap(model.holdoutCGMOnlyRMSE)
        XCTAssertLessThan(holdout, cgmOnly * 0.97)
        XCTAssertEqual(try XCTUnwrap(AdaptiveForecastModel.decode(model.encoded())), model)
        let cgmModel = try XCTUnwrap(AdaptiveGlucoseForecast.fit(train.history, now: now, timeZone: utc))

        // Fresh data from the same process: the treatment model's 30-minute error is lower.
        let test = treatedHistory(days: 3, seed: 11)
        let k30 = try XCTUnwrap(model.horizons.firstIndex(of: 30))
        var squaredTreated = 0.0, squaredCGM = 0.0, count = 0
        for index in 24..<(test.history.count - 6) {
            let origin = date(test.history.times[index])
            guard let treated = AdaptiveGlucoseForecast.forecastDeltas(model, history: test.history, origin: origin, timeZone: utc,
                                                                       treatmentFeatures: test.features)?[k30],
                  let cgm = AdaptiveGlucoseForecast.forecastDeltas(cgmModel, history: test.history, origin: origin, timeZone: utc)?[k30]
            else { continue }
            let actual = test.history.mgDl[index + 6] - test.history.mgDl[index]
            squaredTreated += (treated - actual) * (treated - actual)
            squaredCGM += (cgm - actual) * (cgm - actual)
            count += 1
        }
        XCTAssertEqual(count, 834)
        // The Python port measures 0.915.
        XCTAssertLessThan(squaredTreated, squaredCGM * 0.95)
        // Without its treatment features the treatment model has no answer.
        XCTAssertNil(AdaptiveGlucoseForecast.forecastDeltas(model, history: test.history, origin: date(test.history.times[100]), timeZone: utc))
    }

    func testWithoutAnyTreatmentTheModelIsJugglucoNGsOwn() throws {
        let past = history(days: 6)
        let now = date(start + 6 * day - 10 * minute)
        let plain = try XCTUnwrap(AdaptiveGlucoseForecast.fit(past, now: now, timeZone: utc))
        let zeros = try XCTUnwrap(AdaptiveGlucoseForecast.fit(past, now: now, timeZone: utc, treatmentFeatures: { _ in [0, 0, 0] },
                                                              treatmentSignature: "s"))
        XCTAssertEqual(zeros, plain)
        XCTAssertNil(zeros.usesTreatments)
        XCTAssertEqual(zeros.featureCount, 8)
    }

    func testTreatmentFeaturesReadTheStandardTreatmentModel() {
        let t0 = date(start)
        let treatments = [
            ExperimentalTreatment(date: t0, amount: 30, kind: .carbs, notes: nil),
            ExperimentalTreatment(date: t0, amount: 30, kind: .exercise, notes: nil),
            // Basal insulin does not count toward the forecast; a meal logged for later is not known yet.
            ExperimentalTreatment(date: t0, amount: 20, kind: .basalInjection, notes: nil),
            ExperimentalTreatment(date: t0.addingTimeInterval(20 * minute), amount: 50, kind: .carbs, notes: nil)
        ]
        // Default model: carb ratio 10, sensitivity 54 mg/dL, 35 g/h; values from a Python port.
        let features = AdaptiveTreatmentFeatures(model: ExperimentalPredictionModel(), treatments: treatments)
            .features(at: start + 10 * minute)
        XCTAssertEqual(features.count, AdaptiveGlucoseForecast.treatmentFeatureCount)
        XCTAssertEqual(features[0], 0, accuracy: 1e-9)
        XCTAssertEqual(features[1], 146.00694444444446, accuracy: 1e-9)
        XCTAssertEqual(features[2], 123.58250000000002, accuracy: 1e-9)

        let bolus = AdaptiveTreatmentFeatures(model: ExperimentalPredictionModel(),
                                              treatments: [ExperimentalTreatment(date: t0, amount: 2, kind: .bolus, notes: nil)])
            .features(at: start + 10 * minute)
        XCTAssertLessThan(bolus[0], 0, "insulin still to act lowers glucose")
        XCTAssertEqual(bolus[1], 0)
        XCTAssertLessThan(bolus[2], 0)
    }
}

// MARK: - Food library

final class FoodLibraryTests: XCTestCase {
    private let table = "apple|11.4|0.3|0.2|piece:182,cup:109|Apple|Яблуко\nbanana|20.2|1.1|0.3|piece:118|Banana|Банан\nbroken|x|1|1||Broken|Зламаний"

    func testStaplesParseInBothLanguages() {
        let english = FoodLibrary.parseStaples(table, ukrainian: false)
        XCTAssertEqual(english.map(\.name), ["Apple", "Banana"])
        XCTAssertEqual(english[0].key, "staple:apple")
        XCTAssertEqual(english[0].portions, [FoodPortion(name: "piece", grams: 182), FoodPortion(name: "cup", grams: 109)])
        XCTAssertEqual(FoodLibrary.parseStaples(table, ukrainian: true).map(\.name), ["Яблуко", "Банан"])
    }

    func testBundledStaplesAreComplete() {
        XCTAssertEqual(FoodLibrary.staples.count, 232)
        XCTAssertEqual(Set(FoodLibrary.staples.map(\.key)).count, 232)
        XCTAssertTrue(FoodLibrary.staples.allSatisfy { $0.carbsPer100 >= 0 && $0.carbsPer100 <= 100 && !$0.name.isEmpty })
    }

    func testMealTotals() {
        let foods = FoodLibrary.parseStaples(table, ukrainian: false)
        let totals = MealTotals([MealIngredient(food: foods[0], grams: 182), MealIngredient(food: foods[1], grams: 59),
                                 MealIngredient(food: foods[1], grams: -5)])
        XCTAssertEqual(totals.carbs, 32.666, accuracy: 0.001)
        XCTAssertEqual(totals.protein, 1.195, accuracy: 0.001)
        XCTAssertEqual(totals.fat, 0.541, accuracy: 0.001)
    }

    func testSearchMatchesWordsAndPutsPrefixFirst() {
        let foods = [FoodItem(key: "a", name: "Green apple", carbsPer100: 11, proteinPer100: 0, fatPer100: 0),
                     FoodItem(key: "b", name: "Apple pie", carbsPer100: 34, proteinPer100: 2, fatPer100: 11),
                     FoodItem(key: "c", name: "Crème brûlée", carbsPer100: 16, proteinPer100: 4, fatPer100: 13)]
        XCTAssertEqual(FoodLibrary.search("APPLE", in: foods).map(\.key), ["b", "a"])
        XCTAssertEqual(FoodLibrary.search("pie app", in: foods).map(\.key), ["b"])
        XCTAssertEqual(FoodLibrary.search("creme", in: foods).map(\.key), ["c"])
        XCTAssertEqual(FoodLibrary.search(" ", in: foods, recent: [FoodLibrary.Recent(key: "c", grams: 80)]).map(\.key), ["c", "a", "b"])
        XCTAssertEqual(FoodLibrary.defaultGrams(for: foods[2], recent: [FoodLibrary.Recent(key: "c", grams: 80)]), 80)
        XCTAssertEqual(FoodLibrary.defaultGrams(for: foods[0], recent: []), 100)
    }

    func testFrequentFoodsAreThoseOfTheMostMeals() throws {
        let foods = ["a", "b", "c", "d"].map { FoodItem(key: $0, name: $0, carbsPer100: 10, proteinPer100: 0, fatPer100: 0) }
        // The order of use, the last one first. "d" was remembered before meals were counted; "x" is gone from the library.
        let recent = [FoodLibrary.Recent(key: "x", grams: 5, uses: 9), .init(key: "a", grams: 5, uses: 1), .init(key: "b", grams: 5, uses: 3),
                      .init(key: "d", grams: 5)]
        XCTAssertEqual(FoodLibrary.frequent(foods, recent: recent).map(\.key), ["b", "a", "d"])
        XCTAssertEqual(FoodLibrary.frequent(foods, recent: recent, limit: 1).map(\.key), ["b"])
        XCTAssertTrue(FoodLibrary.frequent(foods, recent: []).isEmpty)

        let suite = "FoodLibraryFrequent"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        for grams in [50.0, 60] { FoodLibrary.remember([MealIngredient(food: foods[0], grams: grams)], defaults: defaults) }
        XCTAssertEqual(FoodLibrary.recentGrams(defaults: defaults), [FoodLibrary.Recent(key: "a", grams: 60, uses: 2)])
        // What earlier versions stored still reads.
        let old = Data("[{\"key\":\"a\",\"grams\":80}]".utf8)
        XCTAssertEqual(try JSONDecoder().decode([FoodLibrary.Recent].self, from: old), [FoodLibrary.Recent(key: "a", grams: 80)])
    }

    func testTheButtonsBesideAnAmountGoToRoundGrams() {
        func up(_ grams: Double) -> Double { MealIngredient.steppedGrams(grams, up: true) }
        func down(_ grams: Double) -> Double { MealIngredient.steppedGrams(grams, up: false) }
        XCTAssertEqual([0, 3, 25, 30, 182, 180].map(up), [5, 5, 30, 40, 190, 190])
        XCTAssertEqual([182, 180, 40, 30, 12, 5, 3, 0].map(down), [180, 170, 30, 25, 10, 0, 0, 0])
        XCTAssertEqual(up(.nan), 5)
    }

    func testOpenFoodFactsProductParsing() throws {
        let json = #"{"status":1,"product":{"code":"4820000000017","product_name":"Biscuits","product_name_uk":"Печиво","brands":"Roshen, Other","serving_quantity":"30","nutriments":{"carbohydrates_100g":"66,5","proteins_100g":7,"fat_100g":18.2}}}"#
        let food = try XCTUnwrap(OpenFoodFacts.parseProduct(Data(json.utf8), language: "uk"))
        XCTAssertEqual(food.key, "off:4820000000017")
        XCTAssertEqual(food.name, "Печиво (Roshen)")
        XCTAssertEqual(food.carbsPer100, 66.5, accuracy: 0.001)
        XCTAssertEqual(food.proteinPer100, 7, accuracy: 0.001)
        XCTAssertEqual(food.fatPer100, 18.2, accuracy: 0.001)
        XCTAssertEqual(food.portions, [FoodPortion(name: "serving", grams: 30)])
        XCTAssertEqual(OpenFoodFacts.parseProduct(Data(json.utf8), language: "en")?.name, "Biscuits (Roshen)")
    }

    func testOpenFoodFactsDropsWhatCannotBeCounted() {
        let noCarbs = #"{"status":1,"product":{"code":"12345678","product_name":"Water","nutriments":{"proteins_100g":0}}}"#
        XCTAssertNil(OpenFoodFacts.parseProduct(Data(noCarbs.utf8), language: "en"))
        let missing = #"{"status":0,"status_verbose":"product not found"}"#
        XCTAssertNil(OpenFoodFacts.parseProduct(Data(missing.utf8), language: "en"))
        let search = #"{"hits":[{"code":"11111111","product_name":"Oat bar","nutriments":{"carbohydrates_100g":58}},{"code":"11111111","product_name":"Oat bar","nutriments":{"carbohydrates_100g":58}},{"code":"22222222","product_name":"","nutriments":{"carbohydrates_100g":5}},{"code":"33333333","product_name":"Cola","nutriments":{}}]}"#
        XCTAssertEqual(OpenFoodFacts.parseSearch(Data(search.utf8), language: "en").map(\.key), ["off:11111111"])
    }

    func testBarcodesAndRequests() {
        XCTAssertEqual(OpenFoodFacts.normalizedBarcode(" 4820000000017 "), "4820000000017")
        XCTAssertNil(OpenFoodFacts.normalizedBarcode("1234567"))
        XCTAssertNil(OpenFoodFacts.normalizedBarcode("48200000abc17"))
        XCTAssertEqual(OpenFoodFacts.productURL(barcode: "12345678")?.host, "world.openfoodfacts.org")
        let url = OpenFoodFacts.searchURL(query: " гречка ", language: "uk")
        XCTAssertEqual(url?.host, "search.openfoodfacts.org")
        XCTAssertEqual(URLComponents(url: url!, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "langs" }?.value, "uk,en")
        XCTAssertEqual(URLComponents(url: url!, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "q" }?.value, "гречка")
    }

    func testCustomFoodsAndRecentsPersist() {
        let defaults = UserDefaults(suiteName: "FoodLibraryTests")!
        defaults.removePersistentDomain(forName: "FoodLibraryTests")
        let food = FoodItem(key: "custom:1", name: "Borscht", carbsPer100: 6, proteinPer100: 2, fatPer100: 3)
        FoodLibrary.save(food, defaults: defaults)
        FoodLibrary.save(FoodItem(key: "custom:1", name: "Borscht", carbsPer100: 7, proteinPer100: 2, fatPer100: 3), defaults: defaults)
        XCTAssertEqual(FoodLibrary.custom(defaults: defaults).map(\.carbsPer100), [7])
        FoodLibrary.remember([MealIngredient(food: food, grams: 350)], defaults: defaults)
        XCTAssertEqual(FoodLibrary.recentGrams(defaults: defaults), [FoodLibrary.Recent(key: "custom:1", grams: 350, uses: 1)])
        FoodLibrary.delete(key: "custom:1", defaults: defaults)
        XCTAssertTrue(FoodLibrary.custom(defaults: defaults).isEmpty)
        XCTAssertTrue(FoodLibrary.recentGrams(defaults: defaults).isEmpty)
        XCTAssertTrue(FoodEditorView.isValid(carbs: 60, protein: 10, fat: 30))
        XCTAssertFalse(FoodEditorView.isValid(carbs: 60, protein: 30, fat: 30))
        XCTAssertFalse(FoodEditorView.isValid(carbs: nil, protein: 1, fat: 1))
    }
}

// MARK: - Alert episodes

final class AlertEpisodeTests: XCTestCase {
    func testALevelEpisodeEndsOnlyPastTheMargin() {
        XCTAssertEqual(AlertKind.episodeIsResolved(kind: .low, valueMgDl: 78, thresholdMgDl: 70), false)
        XCTAssertEqual(AlertKind.episodeIsResolved(kind: .low, valueMgDl: 79, thresholdMgDl: 70), true)
        XCTAssertEqual(AlertKind.episodeIsResolved(kind: .verylow, valueMgDl: 64, thresholdMgDl: 55), true)
        XCTAssertEqual(AlertKind.episodeIsResolved(kind: .high, valueMgDl: 172, thresholdMgDl: 180), false)
        XCTAssertEqual(AlertKind.episodeIsResolved(kind: .high, valueMgDl: 171, thresholdMgDl: 180), true)
        XCTAssertEqual(AlertKind.episodeIsResolved(kind: .veryhigh, valueMgDl: 260, thresholdMgDl: 250), false)
        // A missing value resolves nothing, and other alarms have no level to return from.
        XCTAssertNil(AlertKind.episodeIsResolved(kind: .low, valueMgDl: 0, thresholdMgDl: 70))
        XCTAssertNil(AlertKind.episodeIsResolved(kind: .fastdrop, valueMgDl: 120, thresholdMgDl: 3))
        XCTAssertNil(AlertKind.episodeIsResolved(kind: .missedreading, valueMgDl: 120, thresholdMgDl: 30))
    }

    func testATrendAlarmFiresOncePerEpisode() {
        var running = false
        var fired: [Bool] = []
        for conditionMet in [true, true, true, false, true, false, false, true] {
            let decision = AlertKind.trendEpisode(conditionMet: conditionMet, episodeRunning: running)
            running = decision.episodeRunning
            fired.append(decision.fire)
        }
        XCTAssertEqual(fired, [true, false, false, false, true, false, false, true])
    }

    func testEpisodeSettingsAreOffByDefaultAndPersist() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "AlertEpisodeTests"))
        defaults.removePersistentDomain(forName: "AlertEpisodeTests")
        XCTAssertFalse(defaults.experimentalSnoozeEndsWhenResolved)
        XCTAssertFalse(defaults.experimentalTrendAlertOncePerEpisode)
        XCTAssertTrue(defaults.experimentalTrendAlertEpisodes.isEmpty)
        defaults.experimentalTrendAlertEpisodes = [AlertKind.fastdrop.rawValue, AlertKind.fastrise.rawValue]
        XCTAssertEqual(defaults.experimentalTrendAlertEpisodes, [7, 8])
    }
}

// MARK: - Insulin pens (NFC)

/// A simulated NovoPen: a Type 4 tag whose NDEF file carries the pen's side of the 11073
/// conversation. Verified against a Python port of the reader before these tests were written.
private final class SimulatedPen: PenTransport {
    private let doses: [[UInt8]]
    private let uptime: Int64
    private let serial: String
    private let maximumRead: Int
    private let maximumWrite: Int
    private let blockSize = 8
    private var selected = 0
    private var sequence = 0
    private var sent = 0
    private var transferPending = false
    private var file: [UInt8] = []
    /// Stops answering after this many commands, as a pen pulled away does.
    var commandsBeforeLoss = Int.max
    private(set) var received: [[UInt8]] = []

    struct Lost: Error {}

    init(doses: [[UInt8]], uptime: Int64, serial: String = "ABC123XY", maximumRead: Int = 255, maximumWrite: Int = 255) {
        self.doses = doses
        self.uptime = uptime
        self.serial = serial
        self.maximumRead = maximumRead
        self.maximumWrite = maximumWrite
        setMessage(associationRequest())
    }

    static func record(relative: Int64, tenths: Int, flags: UInt8 = 0) -> [UInt8] {
        var bytes: [UInt8] = []
        bytes.appendU32(relative)
        bytes.append(contentsOf: [0xFF, 0x00])
        bytes.appendU16(tenths)
        bytes.append(contentsOf: [0x08, 0x00, 0x00, flags])
        return bytes
    }

    private func setMessage(_ inner: [UInt8]) {
        let record = PenPHD(sequence: sequence, inner: inner).encode()
        file = []
        file.appendU16(record.count)
        file.append(contentsOf: record)
    }

    private func apdu(_ type: Int, _ payload: [UInt8]) -> [UInt8] {
        var bytes: [UInt8] = []
        bytes.appendU16(type)
        bytes.appendIndexed(payload)
        return bytes
    }

    private func data(_ invokeID: Int, _ choice: Int, _ payload: [UInt8]) -> [UInt8] {
        var bytes: [UInt8] = []
        bytes.appendU16(payload.count + 6)
        bytes.appendU16(invokeID)
        bytes.appendU16(choice)
        bytes.appendIndexed(payload)
        return apdu(0xE700, bytes)
    }

    private func attribute(_ type: Int, _ value: [UInt8]) -> [UInt8] {
        var bytes: [UInt8] = []
        bytes.appendU16(type)
        bytes.appendIndexed(value)
        return bytes
    }

    /// Concatenation as one call: long `+` chains of arrays are too slow to type-check.
    private func join(_ parts: [UInt8]...) -> [UInt8] { parts.flatMap { $0 } }

    private func u16(_ value: Int) -> [UInt8] { var bytes: [UInt8] = []; bytes.appendU16(value); return bytes }
    private func u32(_ value: Int64) -> [UInt8] { var bytes: [UInt8] = []; bytes.appendU32(value); return bytes }

    private func associationRequest() -> [UInt8] {
        var element = join(u32(0x8000_0000), u16(0xA000), u32(0x8000_0000), u32(0), u32(0x0080_0000))
        element.appendIndexed([1, 2, 3, 4, 5, 6, 7, 8])
        element += join(u16(0x4000), u32(0), u16(0), u16(0))
        var body = join(u32(0x8000_0000), u16(1), u16(element.count + 4), u16(20601))
        body.appendIndexed(element)
        return apdu(0xE200, body)
    }

    private func configuration() -> [UInt8] {
        let attributes = join(attribute(2385, u16(1)), attribute(2372, u32(Int64(doses.count))), attribute(2454, u16(5472)), attribute(2369, u32(800)))
        let object = join(u16(61), u16(256), u16(4), u16(attributes.count), attributes)
        let config = join(u16(0x4000), u16(1), u16(object.count), object)
        return data(1, 0x0101, join(u16(0), u32(uptime), u16(3356), u16(config.count), config))
    }

    private func specification(_ invokeID: Int) -> [UInt8] {
        var items = join(u16(1), u16(0))
        items.appendIndexed(Array(serial.utf8) + [0])
        items += join(u16(2), u16(0))
        items.appendIndexed(Array("PART".utf8))
        let spec = join(u16(2), u16(items.count), items)
        let attributes = join(attribute(2349, spec), attribute(2447, u32(uptime)))
        return data(invokeID, 0x0203, join(u16(0), u16(2), u16(attributes.count), attributes))
    }

    private func segmentInfo(_ invokeID: Int) -> [UInt8] {
        func entry(_ object: Int, _ value: Int) -> [UInt8] { join(u16(6), u16(130), u16(object), u16(1), u16(1), u16(4), u16(value), u16(4)) }
        let map = join(u16(0x8000), u16(3), u16(0), entry(13313, 2646), entry(13314, 2662), entry(61440, 2662))
        let attributes = join(attribute(2638, map), attribute(2427, u32(Int64(doses.count))))
        let segment = join(u16(16), u16(2), u16(attributes.count), attributes)
        let body = join(u16(1), u16(segment.count), segment)
        return data(invokeID, 0x0207, join(u16(256), u16(3085), u16(body.count), body))
    }

    private func nextBlock() -> [UInt8] {
        let chunk = Array(doses[sent..<min(sent + blockSize, doses.count)])
        let raw = chunk.flatMap { $0 }
        let body = join(u16(16), u32(Int64(sent)), u32(Int64(chunk.count)), u16(0), u16(raw.count), raw)
        let message = data(7 + sent, 0x0101, join(u16(256), u32(uptime), u16(3361), u16(body.count), body))
        sent += chunk.count
        return message
    }

    private func answer(_ inner: [UInt8]) -> [UInt8] {
        received.append(inner)
        guard inner.count >= 4 else {
            if transferPending { transferPending = false; return nextBlock() }
            return []
        }
        var reader = PenByteReader(inner)
        guard let type = try? reader.u16(), (try? reader.u16()) != nil else { return [] }
        if type == 0xE300 { return configuration() }
        if type == 0xE400 { return [0xE5, 0, 0, 2, 0, 0] }
        guard type == 0xE700, (try? reader.u16()) != nil, let invokeID = try? reader.u16(),
              let choice = try? reader.u16(), (try? reader.u16()) != nil else { return [0xE6, 0, 0, 2, 0, 0] }
        switch choice {
        case 0x0201:
            _ = try? reader.u16()
            _ = try? reader.u32()
            return (try? reader.u16()) == 3356 ? [] : nextBlock()
        case 0x0103:
            return specification(invokeID)
        case 0x0107:
            _ = try? reader.u16()
            let action = try? reader.u16()
            _ = try? reader.u16()
            if action == 3085 { return segmentInfo(invokeID) }
            transferPending = true
            let segment = (try? reader.u16()) ?? 0
            return data(invokeID, 0x0207, join(u16(256), u16(3100), u16(4), u16(segment), u16(0)))
        default:
            return [0xE6, 0, 0, 2, 0, 0]
        }
    }

    func transceive(_ command: [UInt8]) async throws -> [UInt8] {
        commandsBeforeLoss -= 1
        if commandsBeforeLoss < 0 { throw Lost() }
        switch command[1] {
        case 0xA4:
            if command[2] == 4 { return Array(command[5..<12]) == [0xD2, 0x76, 0, 0, 0x85, 1, 1] ? [0x90, 0] : [0x6A, 0x82] }
            selected = Int(command[5]) << 8 | Int(command[6])
            return [0x90, 0]
        case 0xB0:
            let offset = Int(command[2]) << 8 | Int(command[3])
            let length = Int(command[4])
            let source = selected == 0xE103
                ? join(u16(15), [0x20], u16(maximumRead), u16(maximumWrite), [4, 6], u16(0xE104), u16(1024), [0, 0])
                : file
            guard selected == 0xE103 || length <= maximumRead else { return [0x67, 0] }
            let slice = source[min(offset, source.count)..<min(offset + length, source.count)]
            return join(Array(slice), [0x90, 0])
        case 0xD6:
            let offset = Int(command[2]) << 8 | Int(command[3])
            let length = Int(command[4])
            guard length <= maximumWrite else { return [0x67, 0] }
            if file.count < offset + length { file += [UInt8](repeating: 0, count: offset + length - file.count) }
            file.replaceSubrange(offset..<(offset + length), with: command[5..<(5 + length)])
            let contentLength = Int(file[0]) << 8 | Int(file[1])
            if contentLength > 0, offset == 0 {
                let content = Array(file[2..<(2 + contentLength)])
                if content == PenPHD.emptyNDEF { return [0x90, 0] }
                guard let record = PenPHD.parse(content), record.sequence == (sequence + 1) & 15 else { return [0x6F, 0] }
                sequence = (sequence + 2) & 15
                setMessage(answer(record.inner))
            }
            return [0x90, 0]
        default:
            return [0x6D, 0]
        }
    }
}

final class InsulinPenReaderTests: XCTestCase {
    private let now: Int64 = 1_800_000_000
    private let uptime: Int64 = 5_000_000

    private func hex(_ bytes: [UInt8]) -> String { bytes.map { String(format: "%02x", $0) }.joined() }

    /// Newest first, as the pen sends them: 4.5 U ten minutes ago, a 2 U air shot 30 s before it,
    /// then one dose every six hours.
    private func doses() -> [[UInt8]] {
        var doses = [SimulatedPen.record(relative: uptime - 600, tenths: 45), SimulatedPen.record(relative: uptime - 630, tenths: 20)]
        for index in 1...18 {
            doses.append(SimulatedPen.record(relative: uptime - 600 - Int64(index) * 21600, tenths: 30 + index))
        }
        return doses
    }

    private func machine() -> PenMachine {
        var machine = PenMachine()
        let now = now
        machine.now = { Date(timeIntervalSince1970: TimeInterval(now)) }
        return machine
    }

    func testType4CommandsMatchTheReference() {
        XCTAssertEqual(PenT4.reads(offset: 2, length: 300, mtu: 255).map(hex), ["00b00002ff", "00b001012d"])
        XCTAssertEqual(PenT4.updates(for: [1, 2, 3], mtu: 255).map(hex), ["00d60000050003010203"])
        XCTAssertEqual(PenT4.updates(for: Array(1...10), mtu: 12).map(hex),
                       ["00d600000700000102030405", "00d6000705060708090a", "00d6000002000a"])
        XCTAssertEqual(PenT4.updates(for: [], mtu: 255).map(hex), ["00d60000020000"])
        XCTAssertEqual(PenT4.data(of: [1, 2, 0x90, 0x00]), [1, 2])
        XCTAssertNil(PenT4.data(of: [1, 2, 0x6A, 0x82]))
    }

    func testPHDRecordRoundTrips() {
        let record = PenPHD(sequence: 3, inner: [0xAA, 0xBB])
        XCTAssertEqual(hex(record.encode()), "d1030350484483aabb")
        XCTAssertEqual(PenPHD.parse(record.encode()), record)
        XCTAssertNil(PenPHD.parse([0xD1, 0x03, 0x03, 0x41, 0x42, 0x43, 0x83, 0xAA, 0xBB]))
        XCTAssertNil(PenPHD.parse(PenPHD.emptyNDEF))
    }

    func testMessagesMatchTheReference() {
        var context = PenContext()
        let request: [UInt8] = [0xe2, 0x00, 0x00, 0x32, 0x80, 0x00, 0x00, 0x00, 0x00, 0x01, 0x00, 0x2a, 0x50, 0x79, 0x00, 0x26, 0x80, 0x00, 0x00, 0x00,
                                0xa0, 0x00, 0x80, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x80, 0x00, 0x00, 0x00, 0x08, 0x01, 0x02, 0x03, 0x04,
                                0x05, 0x06, 0x07, 0x08, 0x40, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00]
        XCTAssertNotNil(PenMessage.parse(request, into: &context))
        let association = try? XCTUnwrap(context.association)
        XCTAssertEqual(association?.systemID, [1, 2, 3, 4, 5, 6, 7, 8])
        XCTAssertEqual(association.map { hex(PenMessage.associationResponse(to: $0)) },
                       "e300002c00035079002680000000a0008000000000000000800000000008010203040506070800000000000000000000")

        context.invokeID = 1
        context.configuration = PenContext.Configuration(id: 0x4000, handle: 256, numberOfSegments: 1, totalStoredEntries: 20, unitCode: 5472)
        context.eventReport = PenContext.EventReport(handle: 0)
        XCTAssertEqual(PenMessage.acceptConfiguration(context).map(hex), "e7000016001400010201000e0000000000000d1c000440000000")
        XCTAssertEqual(PenMessage.askInformation(context).map(hex), "e700000e000c000101030006000000000000")
        XCTAssertEqual(PenMessage.askSegments(context).map(hex), "e7000014001200010107000c01000c0d0006000100020000")
        XCTAssertEqual(PenMessage.startTransfer(context, segment: 16).map(hex), "e7000010000e00010107000801000c1c00020010")
        XCTAssertEqual(PenMessage.confirmTransfer(context, invokeID: 9, instance: 16, index: 8, count: 8).map(hex),
                       "e700001e001c0009020100160100ffffffff0d21000c001000000008000000080080")
        XCTAssertNil(PenMessage.parse([0x12, 0x34, 0x00, 0x00], into: &context))
    }

    func testWholeLogIsReadFromASimulatedPen() async {
        for (maximumRead, maximumWrite) in [(255, 255), (40, 32)] {
            let pen = SimulatedPen(doses: doses(), uptime: uptime, maximumRead: maximumRead, maximumWrite: maximumWrite)
            var machine = machine()
            var session = PenSession(transport: pen)
            await session.run(machine: &machine)

            XCTAssertTrue(session.spokeProtocol)
            XCTAssertTrue(machine.finishedNormally)
            XCTAssertEqual(machine.context.serial, "ABC123XY")
            XCTAssertEqual(machine.context.doseBlocks.map { $0.raw.count / 12 }, [8, 8, 4, 0])
            XCTAssertEqual(machine.context.doseBlocks.first?.referenceTime, now - uptime)
            XCTAssertEqual(pen.received.count, 10)

            let parsed = PenDoseParser.merge(machine.context.doseBlocks, nowSeconds: now)
            XCTAssertEqual(parsed.count, 20)
            XCTAssertEqual(parsed.last?.tenths, 45)
            XCTAssertEqual(parsed.last?.timestampSeconds, now - 600)
            XCTAssertEqual(parsed.filter(\.priming).map(\.tenths), [20])
        }
    }

    func testReadStopsOnceABlockIsAlreadyImported() async {
        let pen = SimulatedPen(doses: doses(), uptime: uptime)
        var machine = machine()
        let cursor = uptime - 600 - 7 * 21600
        machine.isFullyImported = { _, block in InsulinPenImport.isFullyImported(block, cursor: cursor) }
        var session = PenSession(transport: pen)
        await session.run(machine: &machine)
        // The second block is entirely at or below the cursor, so the third is never asked for.
        XCTAssertEqual(machine.context.doseBlocks.map { $0.raw.count / 12 }, [8, 8])
        XCTAssertTrue(machine.finishedNormally)
    }

    func testALostPenKeepsWhatArrivedAndAForeignTagIsNotAPen() async {
        let pen = SimulatedPen(doses: doses(), uptime: uptime)
        pen.commandsBeforeLoss = 37
        var machine = machine()
        var session = PenSession(transport: pen)
        await session.run(machine: &machine)
        XCTAssertTrue(session.spokeProtocol)
        XCTAssertFalse(machine.finishedNormally)
        XCTAssertEqual(machine.context.serial, "ABC123XY")
        XCTAssertFalse(machine.context.doseBlocks.isEmpty)

        struct BankCard: PenTransport {
            func transceive(_ command: [UInt8]) async throws -> [UInt8] { [0x6A, 0x82] }
        }
        var foreignMachine = PenMachine()
        var foreign = PenSession(transport: BankCard())
        await foreign.run(machine: &foreignMachine)
        XCTAssertFalse(foreign.spokeProtocol)
        XCTAssertNil(foreignMachine.context.serial)
    }

    func testDoseRecordsAreValidatedNotGuessed() {
        var raw = SimulatedPen.record(relative: 1000, tenths: 120, flags: 4)
        raw += SimulatedPen.record(relative: 2000, tenths: 0)            // no amount
        raw += SimulatedPen.record(relative: 3000, tenths: 601)          // more than a pen delivers
        var badMarker = SimulatedPen.record(relative: 4000, tenths: 50)
        badMarker[4] = 0x00
        raw += badMarker
        raw += SimulatedPen.record(relative: 9_000_000, tenths: 50)      // after now
        raw += [1, 2, 3]                                                 // a torn record
        let block = PenContext.DoseBlock(referenceTime: now - 5000, raw: raw)
        let parsed = PenDoseParser.parse(block, nowSeconds: now)
        XCTAssertEqual(parsed, [PenDose(relativeSeconds: 1000, timestampSeconds: now - 4000, tenths: 120, flags: 4)])
        XCTAssertEqual(parsed.first?.units, 12)

        let old = PenContext.DoseBlock(referenceTime: now - PenDoseParser.maximumAgeSeconds - 5000,
                                       raw: SimulatedPen.record(relative: 1000, tenths: 50))
        XCTAssertTrue(PenDoseParser.parse(old, nowSeconds: now).isEmpty)
    }

    func testReviewOffersOnlyDosesPastTheCursorAndMarksWhatIsLogged() {
        let dose = { (relative: Int64, tenths: Int, priming: Bool) in
            PenDose(relativeSeconds: relative, timestampSeconds: self.now - 5000 + relative, tenths: tenths, flags: 0, priming: priming)
        }
        let all = [dose(100, 40, false), dose(200, 20, true), dose(230, 60, false), dose(900, 80, false)]
        let logged = [(date: Date(timeIntervalSince1970: TimeInterval(now - 5000 + 900 + 120)), units: 8.0),
                      (date: Date(timeIntervalSince1970: TimeInterval(now - 5000 + 230 + 120)), units: 5.0)]

        let candidates = InsulinPenImport.candidates(doses: all, cursor: 100, fullRead: false, logged: logged)
        XCTAssertEqual(candidates.map(\.dose.relativeSeconds), [900, 230, 200])
        XCTAssertEqual(candidates.map(\.alreadyLogged), [true, false, false])
        XCTAssertEqual(candidates.map(\.preselected), [false, true, false])
        XCTAssertEqual(InsulinPenImport.candidates(doses: all, cursor: 100, fullRead: true, logged: []).count, 4)

        let block = PenContext.DoseBlock(referenceTime: 0, raw: SimulatedPen.record(relative: 100, tenths: 40) + SimulatedPen.record(relative: 200, tenths: 20))
        XCTAssertTrue(InsulinPenImport.isFullyImported(block, cursor: 200))
        XCTAssertFalse(InsulinPenImport.isFullyImported(block, cursor: 199))
        XCTAssertFalse(InsulinPenImport.isFullyImported(block, cursor: 0))
    }

    func testPensPersistAndABasalPenLogsBasalInjections() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "InsulinPenReaderTests"))
        defaults.removePersistentDomain(forName: "InsulinPenReaderTests")
        var pen = InsulinPen(serial: "ABC123XY", insulin: nil, addedAt: Date(timeIntervalSince1970: 10))
        XCTAssertFalse(pen.isBasal)
        XCTAssertNil(InsulinPenImport.notes(for: pen))
        InsulinPenStore.save(pen, defaults: defaults)
        pen.insulin = InsulinProfile.degludec.rawValue
        pen.cursor = 4242
        InsulinPenStore.save(pen, defaults: defaults)
        InsulinPenStore.save(InsulinPen(serial: "ZZZ", insulin: InsulinProfile.fiasp.rawValue, addedAt: Date(timeIntervalSince1970: 20)), defaults: defaults)

        let stored = InsulinPenStore.pens(defaults: defaults)
        XCTAssertEqual(stored.map(\.serial), ["ABC123XY", "ZZZ"])
        XCTAssertEqual(stored.first?.cursor, 4242)
        XCTAssertEqual(stored.map(\.isBasal), [true, false])
        XCTAssertEqual(stored.first.flatMap(InsulinPenImport.notes(for:)), "Tresiba")
        // The name written to the notes is one the insulin lookup recognises again.
        XCTAssertEqual(InsulinProfile.matching(notes: "Tresiba"), .degludec)
        InsulinPenStore.remove(serial: "ABC123XY", defaults: defaults)
        XCTAssertEqual(InsulinPenStore.pens(defaults: defaults).map(\.serial), ["ZZZ"])
    }
}

// MARK: - Fast change over 5-minute intervals, same-direction rule, quiet window

/// Run lengths were computed with a Python port of `GDHDeltaRun` (JugglucoNG DeltaAlarmState).
final class AlertDeltaRunAndQuietWindowTests: XCTestCase {

    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    private func readings(every seconds: TimeInterval, _ values: [Double]) -> [(date: Date, mgDl: Double)] {
        values.enumerated().map { (date: start.addingTimeInterval(TimeInterval($0.offset) * seconds), mgDl: $0.element) }
    }

    func testDeltaIsScaledToFiveMinutesAndRejectsShortAndLongGaps() {
        XCTAssertEqual(GDHDeltaRun.delta(newDate: start.addingTimeInterval(600), newValue: 190,
                                         previousDate: start, previousValue: 200) ?? 0, -5, accuracy: 1e-9)
        XCTAssertNil(GDHDeltaRun.delta(newDate: start.addingTimeInterval(100), newValue: 190, previousDate: start, previousValue: 200))
        XCTAssertNil(GDHDeltaRun.delta(newDate: start.addingTimeInterval(1300), newValue: 190, previousDate: start, previousValue: 200))
    }

    func testOneMinuteSensorCountsFiveMinuteIntervals() {
        // 2 mg/dL a minute for 16 minutes: 10 mg/dL per 5 minutes, three full intervals.
        let falling = readings(every: 60, (0...16).map { 200 - 2 * Double($0) })
        XCTAssertEqual(GDHDeltaRun.runLength(falling, thresholdMgDl: 9, falling: true), 3)
        XCTAssertEqual(GDHDeltaRun.runLength(falling, thresholdMgDl: 11, falling: true), 0)
        XCTAssertEqual(GDHDeltaRun.runLength(falling, thresholdMgDl: 9, falling: false), 0)
    }

    func testFiveMinuteSensorRunResetsOnReversalGapAndSlowInterval() {
        XCTAssertEqual(GDHDeltaRun.runLength(readings(every: 300, [200, 188, 176, 164, 152]), thresholdMgDl: 10, falling: true), 4)
        XCTAssertEqual(GDHDeltaRun.runLength(readings(every: 300, [200, 188, 176, 164, 152]), thresholdMgDl: 13, falling: true), 0)
        XCTAssertEqual(GDHDeltaRun.runLength(readings(every: 300, [200, 188, 176, 164, 152, 155]), thresholdMgDl: 10, falling: true), 0)
        XCTAssertEqual(GDHDeltaRun.runLength(readings(every: 300, [200, 188, 176, 174, 162]), thresholdMgDl: 10, falling: true), 1)
        let gap: [(date: Date, mgDl: Double)] = [(start, 200), (start.addingTimeInterval(300), 188), (start.addingTimeInterval(600), 176),
                                                 (start.addingTimeInterval(2100), 164), (start.addingTimeInterval(2400), 152)]
        XCTAssertEqual(GDHDeltaRun.runLength(gap, thresholdMgDl: 10, falling: true), 1)
    }

    func testSameDirectionRuleNeedsAnAcknowledgedOtherAlarmOfTheSameDirection() {
        let fired = (kind: AlertKind.predictedLow, at: start)
        let now = start.addingTimeInterval(9 * 60)
        XCTAssertTrue(SameDirectionAlertRule.blocks(kind: .fastdrop, lastFired: fired, lastAcknowledged: true, now: now, windowMinutes: 10))
        XCTAssertFalse(SameDirectionAlertRule.blocks(kind: .fastdrop, lastFired: fired, lastAcknowledged: false, now: now, windowMinutes: 10))
        XCTAssertFalse(SameDirectionAlertRule.blocks(kind: .fastdrop, lastFired: fired, lastAcknowledged: true,
                                                     now: start.addingTimeInterval(10 * 60), windowMinutes: 10))
        XCTAssertFalse(SameDirectionAlertRule.blocks(kind: .fastrise, lastFired: fired, lastAcknowledged: true, now: now, windowMinutes: 10))
        XCTAssertFalse(SameDirectionAlertRule.blocks(kind: .predictedLow, lastFired: fired, lastAcknowledged: true, now: now, windowMinutes: 10))
        XCTAssertFalse(SameDirectionAlertRule.blocks(kind: .fastdrop, lastFired: fired, lastAcknowledged: true, now: now, windowMinutes: 0))
    }

    func testQuietWindowDecision() {
        let later = start.addingTimeInterval(10 * 60)
        XCTAssertEqual(ExperimentalQuietWindow.decide(kind: .high, mode: .vibrateOnly, scope: .all, breakthroughMinutes: 10,
                                                      silencedSince: start, now: start.addingTimeInterval(60)), .vibrateOnly)
        XCTAssertEqual(ExperimentalQuietWindow.decide(kind: .high, mode: .notificationOnly, scope: .all, breakthroughMinutes: 10,
                                                      silencedSince: start, now: start.addingTimeInterval(60)), .silent)
        XCTAssertEqual(ExperimentalQuietWindow.decide(kind: .high, mode: .vibrateOnly, scope: .all, breakthroughMinutes: 10,
                                                      silencedSince: start, now: later), .normal)
        XCTAssertEqual(ExperimentalQuietWindow.decide(kind: .high, mode: .vibrateOnly, scope: .veryHighOnly, breakthroughMinutes: 10,
                                                      silencedSince: start, now: later), .vibrateOnly)
        XCTAssertEqual(ExperimentalQuietWindow.decide(kind: .veryhigh, mode: .vibrateOnly, scope: .veryHighOnly, breakthroughMinutes: 10,
                                                      silencedSince: start, now: later), .normal)
        XCTAssertEqual(ExperimentalQuietWindow.decide(kind: .low, mode: .notificationOnly, scope: .veryHighOnly, breakthroughMinutes: 10,
                                                      silencedSince: start, now: later), .normal)
    }

    func testQuietWindowRemembersTheSilencedEpisodeAndEnds() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "ExperimentalQuietWindowTests"))
        defaults.removePersistentDomain(forName: "ExperimentalQuietWindowTests")
        XCTAssertEqual(ExperimentalQuietWindow.delivery(for: .high, at: start, now: start, defaults: defaults), .normal)

        let until = ExperimentalQuietWindow.start(minutes: 60, now: start, defaults: defaults)
        XCTAssertEqual(until, start.addingTimeInterval(3600))
        XCTAssertEqual(ExperimentalQuietWindow.delivery(for: .high, at: start, now: start, defaults: defaults), .vibrateOnly)
        let fiveLater = start.addingTimeInterval(5 * 60)
        XCTAssertEqual(ExperimentalQuietWindow.delivery(for: .high, at: fiveLater, now: fiveLater, defaults: defaults), .vibrateOnly)
        let tenLater = start.addingTimeInterval(10 * 60)
        XCTAssertEqual(ExperimentalQuietWindow.delivery(for: .high, at: tenLater, now: tenLater, defaults: defaults), .normal)
        // Another alarm has its own episode.
        XCTAssertEqual(ExperimentalQuietWindow.delivery(for: .fastrise, at: tenLater, now: tenLater, defaults: defaults), .vibrateOnly)

        let afterEnd = start.addingTimeInterval(3601)
        XCTAssertNil(ExperimentalQuietWindow.until(now: afterEnd, defaults: defaults))
        XCTAssertEqual(ExperimentalQuietWindow.delivery(for: .high, at: afterEnd, now: afterEnd, defaults: defaults), .normal)

        XCTAssertEqual(ExperimentalQuietWindow.start(minutes: 10_000, now: start, defaults: defaults), start.addingTimeInterval(24 * 3600))
        ExperimentalQuietWindow.end(defaults: defaults)
        XCTAssertNil(ExperimentalQuietWindow.until(now: start, defaults: defaults))
        defaults.removePersistentDomain(forName: "ExperimentalQuietWindowTests")
    }
}

// MARK: - Smart alarms

/// xDrip+ smart alerting (`BgReading.trendingToAlertEnd`) as `SmartAlerting`. Every expected value was
/// produced by `tools/smart_alerting_reference.py`, a line-by-line Python port of the Swift rule.
final class SmartAlertingTests: XCTestCase {

    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    /// Readings `seconds` apart, the last one at `now`; values oldest first.
    private func readings(every seconds: TimeInterval, _ values: [Double]) -> [(date: Date, mgDl: Double)] {
        var result: [(date: Date, mgDl: Double)] = []
        for (index, value) in values.enumerated() {
            let age = TimeInterval(values.count - 1 - index) * seconds
            result.append((date: now.addingTimeInterval(-age), mgDl: value))
        }
        return result
    }

    /// A reading `seconds` after `now` (negative: before it).
    private func at(_ seconds: TimeInterval, _ mgDl: Double) -> (date: Date, mgDl: Double) {
        (date: now.addingTimeInterval(seconds), mgDl: mgDl)
    }

    private func fiveMinutes(_ readings: [(date: Date, mgDl: Double)]) -> Double? {
        SmartAlerting.change(readings, window: SmartAlerting.shortWindow, minimumGap: SmartAlerting.shortMinimumGap,
                             maximumGap: SmartAlerting.shortMaximumGap)
    }

    private func tenMinutes(_ readings: [(date: Date, mgDl: Double)]) -> Double? {
        SmartAlerting.change(readings, window: SmartAlerting.longWindow, minimumGap: SmartAlerting.longMinimumGap,
                             maximumGap: SmartAlerting.longMaximumGap)
    }

    func testLowIsSkippedWhenGlucoseRisesFastEnough() throws {
        let fast = readings(every: 300, [60, 62, 67])
        XCTAssertEqual(try XCTUnwrap(fiveMinutes(fast)), 5.0, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(tenMinutes(fast)), 7.0, accuracy: 1e-9)
        XCTAssertTrue(SmartAlerting.isTrendingToEnd(fast, kind: .low))

        let slow = readings(every: 300, [60, 62, 65])
        XCTAssertEqual(try XCTUnwrap(fiveMinutes(slow)), 3.0, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(tenMinutes(slow)), 5.0, accuracy: 1e-9)
        XCTAssertFalse(SmartAlerting.isTrendingToEnd(slow, kind: .low))

        // Only the ten-minute rule: 2.5 in five minutes, 10.5 in ten.
        let slowThenFast = readings(every: 300, [55, 63, 65.5])
        XCTAssertEqual(try XCTUnwrap(fiveMinutes(slowThenFast)), 2.5, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(tenMinutes(slowThenFast)), 10.5, accuracy: 1e-9)
        XCTAssertTrue(SmartAlerting.isTrendingToEnd(slowThenFast, kind: .low))

        // xDrip+ compares with ">": exactly 4 in five minutes (6 in ten) is not enough.
        let boundary = readings(every: 300, [58, 60, 64])
        XCTAssertEqual(try XCTUnwrap(fiveMinutes(boundary)), 4.0, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(tenMinutes(boundary)), 6.0, accuracy: 1e-9)
        XCTAssertFalse(SmartAlerting.isTrendingToEnd(boundary, kind: .low))

        // A falling glucose is no reason to skip a Low.
        let falling = readings(every: 300, [67, 62, 60])
        XCTAssertEqual(try XCTUnwrap(fiveMinutes(falling)), -2.0, accuracy: 1e-9)
        XCTAssertFalse(SmartAlerting.isTrendingToEnd(falling, kind: .low))
    }

    func testHighIsSkippedWhenGlucoseFalls() throws {
        let falling = readings(every: 300, [199, 199, 197.5])
        XCTAssertEqual(try XCTUnwrap(fiveMinutes(falling)), -1.5, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(tenMinutes(falling)), -1.5, accuracy: 1e-9)
        XCTAssertTrue(SmartAlerting.isTrendingToEnd(falling, kind: .high))

        // Exactly 1 in five minutes and 2 in ten is not enough (">").
        let boundary = readings(every: 300, [200, 199, 198])
        XCTAssertEqual(try XCTUnwrap(fiveMinutes(boundary)), -1.0, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(tenMinutes(boundary)), -2.0, accuracy: 1e-9)
        XCTAssertFalse(SmartAlerting.isTrendingToEnd(boundary, kind: .high))

        let justOver = readings(every: 300, [200, 199, 197.9])
        XCTAssertEqual(try XCTUnwrap(fiveMinutes(justOver)), -1.1, accuracy: 1e-9)
        XCTAssertTrue(SmartAlerting.isTrendingToEnd(justOver, kind: .high))

        // Only the ten-minute rule: a small rise in the last step, but 2.1 lower than ten minutes ago.
        let longOnly = readings(every: 300, [200, 197.5, 197.9])
        XCTAssertEqual(try XCTUnwrap(fiveMinutes(longOnly)), 0.4, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(tenMinutes(longOnly)), -2.1, accuracy: 1e-9)
        XCTAssertTrue(SmartAlerting.isTrendingToEnd(longOnly, kind: .high))

        let rising = readings(every: 300, [190, 195, 200])
        XCTAssertEqual(try XCTUnwrap(fiveMinutes(rising)), 5.0, accuracy: 1e-9)
        XCTAssertFalse(SmartAlerting.isTrendingToEnd(rising, kind: .high))
    }

    func testOneMinuteSensorMeansTheSameAsAFiveMinuteSensor() throws {
        // 0.9 mg/dL a minute up: 4.5 per five minutes, 9.0 per ten (references 4 and 9 minutes older, scaled).
        let rising09 = readings(every: 60, [60.0, 60.9, 61.8, 62.7, 63.6, 64.5, 65.4, 66.3, 67.2, 68.1, 69.0])
        XCTAssertEqual(try XCTUnwrap(fiveMinutes(rising09)), 4.5, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(tenMinutes(rising09)), 9.0, accuracy: 1e-9)
        XCTAssertTrue(SmartAlerting.isTrendingToEnd(rising09, kind: .low))

        let rising07 = readings(every: 60, [60.0, 60.7, 61.4, 62.1, 62.8, 63.5, 64.2, 64.9, 65.6, 66.3, 67.0])
        XCTAssertEqual(try XCTUnwrap(fiveMinutes(rising07)), 3.5, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(tenMinutes(rising07)), 7.0, accuracy: 1e-9)
        XCTAssertFalse(SmartAlerting.isTrendingToEnd(rising07, kind: .low))

        let falling03 = readings(every: 60, [200.0, 199.7, 199.4, 199.1, 198.8, 198.5, 198.2, 197.9, 197.6, 197.3, 197.0])
        XCTAssertEqual(try XCTUnwrap(fiveMinutes(falling03)), -1.5, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(tenMinutes(falling03)), -3.0, accuracy: 1e-9)
        XCTAssertTrue(SmartAlerting.isTrendingToEnd(falling03, kind: .high))

        let flat = readings(every: 60, [Double](repeating: 200, count: 11))
        XCTAssertFalse(SmartAlerting.isTrendingToEnd(flat, kind: .high))
    }

    func testALostPacketIsScaledNotDoubled() throws {
        // The reading five minutes ago is missing: 5 mg/dL in ten minutes is 2.5 per five. xDrip+ would
        // compare 66 with 61 and skip the Low (checked in the Python reference); here it is not skipped.
        let lost = [at(-900, 60), at(-600, 61), at(0, 66)]
        XCTAssertEqual(try XCTUnwrap(fiveMinutes(lost)), 2.5, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(tenMinutes(lost)), 5.0, accuracy: 1e-9)
        XCTAssertFalse(SmartAlerting.isTrendingToEnd(lost, kind: .low))
    }

    func testReferencesAreChosenByAgeSoJitterDoesNotMatter() throws {
        // Gaps of 4.5 and 9.5 minutes: 5 mg/dL in 270 s and 7 in 570 s, scaled to 300 s and 600 s.
        let jittered = [at(-570, 60), at(-270, 62), at(0, 67)]
        XCTAssertEqual(try XCTUnwrap(fiveMinutes(jittered)), 5.555555555555555, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(tenMinutes(jittered)), 7.368421052631579, accuracy: 1e-9)
        XCTAssertTrue(SmartAlerting.isTrendingToEnd(jittered, kind: .low))

        // The order of the input does not matter.
        let unsorted = [at(0, 67), at(-600, 60), at(-300, 62)]
        XCTAssertEqual(try XCTUnwrap(fiveMinutes(unsorted)), 5.0, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(tenMinutes(unsorted)), 7.0, accuracy: 1e-9)
        XCTAssertTrue(SmartAlerting.isTrendingToEnd(unsorted, kind: .low))

        // A reading of zero is not a reading.
        let withZero = [at(-600, 60), at(-300, 0), at(0, 67)]
        XCTAssertEqual(try XCTUnwrap(fiveMinutes(withZero)), 3.5, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(tenMinutes(withZero)), 7.0, accuracy: 1e-9)
        XCTAssertFalse(SmartAlerting.isTrendingToEnd(withZero, kind: .low))
    }

    func testNothingIsSkippedWithoutBothReferences() throws {
        // Two readings: a rise of 20 in five minutes, but no reading ten minutes back. xDrip+ needs three readings.
        let two = [at(-300, 60), at(0, 80)]
        XCTAssertEqual(try XCTUnwrap(fiveMinutes(two)), 20.0, accuracy: 1e-9)
        XCTAssertNil(tenMinutes(two))
        XCTAssertFalse(SmartAlerting.isTrendingToEnd(two, kind: .low))

        // The only reading before the newest is 20 minutes old: too old for the five-minute comparison.
        let old = [at(-1500, 60), at(-1200, 60), at(0, 80)]
        XCTAssertNil(fiveMinutes(old))
        XCTAssertEqual(try XCTUnwrap(tenMinutes(old)), 10.0, accuracy: 1e-9)
        XCTAssertFalse(SmartAlerting.isTrendingToEnd(old, kind: .low))

        XCTAssertFalse(SmartAlerting.isTrendingToEnd([at(0, 60)], kind: .low))
        XCTAssertFalse(SmartAlerting.isTrendingToEnd([], kind: .high))
    }

    func testUrgentAlarmsAreNeverSkipped() {
        XCTAssertEqual(AlertKind.allCases.filter { SmartAlerting.appliesTo($0) }, [.low, .high])
        // Rising 10 per five minutes would skip a Low, but never an Urgent Low.
        let rising = readings(every: 300, [40, 50, 60])
        XCTAssertTrue(SmartAlerting.isTrendingToEnd(rising, kind: .low))
        XCTAssertFalse(SmartAlerting.isTrendingToEnd(rising, kind: .verylow))
        let falling = readings(every: 300, [300, 290, 280])
        XCTAssertTrue(SmartAlerting.isTrendingToEnd(falling, kind: .high))
        XCTAssertFalse(SmartAlerting.isTrendingToEnd(falling, kind: .veryhigh))
    }

    func testSmartAlarmsAreOffByDefaultAndPersist() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "SmartAlertingTests"))
        defaults.removePersistentDomain(forName: "SmartAlertingTests")
        XCTAssertFalse(defaults.experimentalSmartAlerting)
        defaults.experimentalSmartAlerting = true
        XCTAssertTrue(defaults.experimentalSmartAlerting)
        defaults.removePersistentDomain(forName: "SmartAlertingTests")
    }
}

// MARK: - Persistent High

/// Records the notifications an alarm raises, without notification permission.
private final class RecordingAlertCenter: AlertNotificationScheduling {
    private(set) var requests = [UNNotificationRequest]()

    func add(_ request: UNNotificationRequest, withCompletionHandler completionHandler: (@Sendable (Error?) -> Void)?) {
        requests.append(request)
        completionHandler?(nil)
    }

    func removeDeliveredNotifications(withIdentifiers identifiers: [String]) {}
    func removePendingNotificationRequests(withIdentifiers identifiers: [String]) {}
}

/// JugglucoNG PERSISTENT_HIGH, replayed from readings instead of a timer. Every expected value was
/// produced by a Python port of `PersistentHighAlert` run on the same readings.
final class PersistentHighAlertTests: XCTestCase {

    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    private func point(_ minute: Double, _ mgDl: Double) -> (date: Date, mgDl: Double) {
        (date: start.addingTimeInterval(minute * 60), mgDl: mgDl)
    }

    /// Readings `step` minutes apart, the first at minute `first`.
    private func readings(every step: Double, _ values: [Double], from first: Double = 0) -> [(date: Date, mgDl: Double)] {
        values.enumerated().map { point(first + Double($0.offset) * step, $0.element) }
    }

    private func repeated(_ value: Double, _ count: Int) -> [Double] {
        Array(repeating: value, count: count)
    }

    func testPersistentHighIsANewDisabledByDefaultGlucoseAlert() {
        XCTAssertEqual(AlertKind.persistentHigh.rawValue, 18)
        XCTAssertTrue(AlertKind.persistentHigh.defaultIsDisabled())
        XCTAssertTrue(AlertKind.persistentHigh.valueIsABgValue())
        XCTAssertTrue(AlertKind.persistentHigh.createsImmediateNotificationWithBGReading())
        XCTAssertEqual(AlertKind.persistentHigh.defaultAlertValue(), ConstantsDefaultAlertLevels.high)
        XCTAssertEqual(AlertKind.persistentHigh.alertUrgencyType(), .warning)
        XCTAssertEqual(AlertKind.persistentHigh.alertTitle(), Texts_Alerts.persistentHighAlertTitle)
        XCTAssertNotEqual(AlertKind.persistentHigh.notificationIdentifier(), AlertKind.high.notificationIdentifier())
        let kinds = AlertKind.visibleAlertKinds(for: .Libre2)
        XCTAssertEqual(kinds.firstIndex(of: .persistentHigh), (kinds.firstIndex(of: .predictedHigh) ?? -2) + 1)
    }

    func testDurationSettingDefaultsToAnHourAndRejectsOtherValues() throws {
        let suite = "PersistentHighAlertTests"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertEqual(PersistentHighAlert.durationChoices, [30, 45, 60, 90, 120, 180])
        XCTAssertEqual(defaults.experimentalPersistentHighMinutes, 60)
        defaults.experimentalPersistentHighMinutes = 90
        XCTAssertEqual(defaults.experimentalPersistentHighMinutes, 90)
        defaults.experimentalPersistentHighMinutes = 75
        XCTAssertEqual(defaults.experimentalPersistentHighMinutes, 60)
    }

    func testTheRunStartsAtTheOldestReadingOfTheTrailingRunAboveTheValue() {
        // Ten minutes at 150, then 61 minutes at 200: the run starts at minute 10 and lasts 60 minutes.
        let oneMinute = readings(every: 1, repeated(150, 10) + repeated(200, 61))
        XCTAssertEqual(PersistentHighAlert.runStart(oneMinute, thresholdMgDl: 180), start.addingTimeInterval(10 * 60))
        XCTAssertEqual(PersistentHighAlert.minutesAbove(oneMinute, thresholdMgDl: 180, durationMinutes: 60), 60)
        XCTAssertEqual(PersistentHighAlert.minutesAbove(oneMinute, thresholdMgDl: 180, durationMinutes: 30), 60)
        // One minute short of the duration, or a longer duration: quiet.
        XCTAssertNil(PersistentHighAlert.minutesAbove(Array(oneMinute.dropLast()), thresholdMgDl: 180, durationMinutes: 60))
        XCTAssertNil(PersistentHighAlert.minutesAbove(oneMinute, thresholdMgDl: 180, durationMinutes: 90))
        XCTAssertNil(PersistentHighAlert.minutesAbove(oneMinute, thresholdMgDl: 180, durationMinutes: 0))
        // A five-minute sensor: 55 minutes is not an hour, 60 is.
        XCTAssertNil(PersistentHighAlert.minutesAbove(readings(every: 5, repeated(200, 12)), thresholdMgDl: 180, durationMinutes: 60))
        XCTAssertEqual(PersistentHighAlert.minutesAbove(readings(every: 5, repeated(200, 13)), thresholdMgDl: 180, durationMinutes: 60), 60)
    }

    func testAValueAtOrBelowTheThresholdEndsTheRun() {
        // 200 for 25 minutes, exactly 180 at minute 30, then 200 again: only minute 35 onward counts.
        let touched = readings(every: 5, repeated(200, 6) + repeated(180, 1) + repeated(200, 7))
        XCTAssertEqual(PersistentHighAlert.runStart(touched, thresholdMgDl: 180), start.addingTimeInterval(35 * 60))
        XCTAssertEqual(PersistentHighAlert.minutesAbove(touched, thresholdMgDl: 180, durationMinutes: 30), 30)
        XCTAssertNil(PersistentHighAlert.minutesAbove(touched, thresholdMgDl: 180, durationMinutes: 45))
        // A newest reading at the value is no run at all.
        let atTheValue = readings(every: 5, repeated(200, 14) + repeated(180, 1))
        XCTAssertNil(PersistentHighAlert.runStart(atTheValue, thresholdMgDl: 180))
        XCTAssertNil(PersistentHighAlert.minutesAbove(atTheValue, thresholdMgDl: 180, durationMinutes: 30))
    }

    func testAGapOverThirtyMinutesBreaksTheRun() {
        // Thirty minutes between two readings is still one run; thirty-five is not.
        let thirty = readings(every: 5, repeated(200, 5)) + readings(every: 5, repeated(200, 5), from: 50)
        XCTAssertEqual(PersistentHighAlert.runStart(thirty, thresholdMgDl: 180), start)
        XCTAssertEqual(PersistentHighAlert.minutesAbove(thirty, thresholdMgDl: 180, durationMinutes: 60), 70)
        let thirtyFive = readings(every: 5, repeated(200, 5)) + readings(every: 5, repeated(200, 5), from: 55)
        XCTAssertEqual(PersistentHighAlert.runStart(thirtyFive, thresholdMgDl: 180), start.addingTimeInterval(55 * 60))
        XCTAssertNil(PersistentHighAlert.minutesAbove(thirtyFive, thresholdMgDl: 180, durationMinutes: 30))
        XCTAssertEqual(PersistentHighAlert.minutesAbove(thirtyFive, thresholdMgDl: 180, durationMinutes: 20), 20)
    }

    func testAFastFallKeepsTheAlertQuietButDoesNotRestartTheTimer() {
        // An hour at 220, then the value falls but stays above 180.
        let plateau = readings(every: 5, repeated(220, 13))
        let firstStep = plateau + [point(65, 214)]
        XCTAssertEqual(PersistentHighAlert.ratePerMinute(firstStep) ?? 0, -1.2, accuracy: 1e-9)
        XCTAssertNil(PersistentHighAlert.minutesAbove(firstStep, thresholdMgDl: 180, durationMinutes: 60))
        let secondStep = firstStep + [point(70, 208)]
        XCTAssertEqual(PersistentHighAlert.ratePerMinute(secondStep) ?? 0, -1.2, accuracy: 1e-9)
        XCTAssertNil(PersistentHighAlert.minutesAbove(secondStep, thresholdMgDl: 180, durationMinutes: 60))
        // The value stagnates above 180: the high phase was continuous, so it fires at once with the
        // whole 75 minutes, not after another full hour.
        let stagnant = secondStep + [point(75, 208)]
        XCTAssertEqual(PersistentHighAlert.ratePerMinute(stagnant) ?? 1, 0, accuracy: 1e-9)
        XCTAssertEqual(PersistentHighAlert.runStart(stagnant, thresholdMgDl: 180), start)
        XCTAssertEqual(PersistentHighAlert.minutesAbove(stagnant, thresholdMgDl: 180, durationMinutes: 60), 75)
        XCTAssertEqual(PersistentHighAlert.minutesAbove(stagnant + [point(80, 208)], thresholdMgDl: 180, durationMinutes: 60), 80)
    }

    func testTheFallLimitIsOneMilligramPerMinuteAndInclusive() {
        let plateau = readings(every: 5, repeated(220, 13))
        // 0.8 mg/dL a minute is not a fall: it fires with 70 minutes above.
        let slow = plateau + [point(65, 216), point(70, 212)]
        XCTAssertEqual(PersistentHighAlert.ratePerMinute(slow) ?? 0, -0.8, accuracy: 1e-9)
        XCTAssertEqual(PersistentHighAlert.minutesAbove(slow, thresholdMgDl: 180, durationMinutes: 60), 70)
        // Exactly 1.0 mg/dL a minute is.
        let exact = plateau + [point(65, 215)]
        XCTAssertEqual(PersistentHighAlert.ratePerMinute(exact) ?? 0, -1.0, accuracy: 1e-9)
        XCTAssertNil(PersistentHighAlert.minutesAbove(exact, thresholdMgDl: 180, durationMinutes: 60))

        XCTAssertFalse(PersistentHighAlert.fallingSuppresses(ratePerMinute: nil))
        XCTAssertTrue(PersistentHighAlert.fallingSuppresses(ratePerMinute: -1.0))
        XCTAssertFalse(PersistentHighAlert.fallingSuppresses(ratePerMinute: -0.99))
        XCTAssertFalse(PersistentHighAlert.fallingSuppresses(ratePerMinute: 2))
        XCTAssertFalse(PersistentHighAlert.fallingSuppresses(ratePerMinute: .nan))
        XCTAssertFalse(PersistentHighAlert.fallingSuppresses(ratePerMinute: -5, limit: 0))
    }

    func testAFallThatEndsAtOrBelowTheValueDoesRestartTheTimer() {
        // The value falls to 170 at minute 70 and comes back to 190: a new run from minute 75.
        let afterPlateau: [(date: Date, mgDl: Double)] = [point(65, 214), point(70, 170), point(75, 190), point(80, 190), point(85, 190)]
        let dipped = readings(every: 5, repeated(220, 13)) + afterPlateau
        XCTAssertEqual(PersistentHighAlert.runStart(dipped, thresholdMgDl: 180), start.addingTimeInterval(75 * 60))
        XCTAssertEqual(PersistentHighAlert.minutesAbove(dipped, thresholdMgDl: 180, durationMinutes: 10), 10)
        XCTAssertNil(PersistentHighAlert.minutesAbove(dipped, thresholdMgDl: 180, durationMinutes: 15))
    }

    func testTheRateUsesTheNearestReadingAtLeastFourMinutesOlderWithinFifteen() {
        // The newest reading is at minute 8; the reading at minute 4 (200) is the reference, not minute 3 (203).
        let oneMinute = readings(every: 1, [200, 200, 200, 203, 200, 199, 198, 197, 195])
        XCTAssertEqual(PersistentHighAlert.ratePerMinute(oneMinute) ?? 0, -1.25, accuracy: 1e-9)
        // Exactly four minutes back counts, three do not, and more than fifteen is no rate.
        XCTAssertEqual(PersistentHighAlert.ratePerMinute([point(0, 230), point(2, 228), point(4, 226)]) ?? 0, -1.0, accuracy: 1e-9)
        XCTAssertNil(PersistentHighAlert.ratePerMinute([point(0, 230), point(2, 228), point(3, 226)]))
        XCTAssertNil(PersistentHighAlert.ratePerMinute([point(0, 230), point(16, 190)]))
        // 230 falling by 1.5 a minute for half an hour is still above 180 and falling: quiet.
        let falling = readings(every: 1, (0...30).map { 230 - 1.5 * Double($0) })
        XCTAssertEqual(PersistentHighAlert.ratePerMinute(falling) ?? 0, -1.5, accuracy: 1e-9)
        XCTAssertNil(PersistentHighAlert.minutesAbove(falling, thresholdMgDl: 180, durationMinutes: 30))
        // With no reading to measure against, a rate is unknown and does not suppress.
        let unknown = [point(0, 230), point(10, 228), point(40, 190)]
        XCTAssertNil(PersistentHighAlert.ratePerMinute(unknown))
        XCTAssertEqual(PersistentHighAlert.minutesAbove(unknown, thresholdMgDl: 180, durationMinutes: 30), 40)
    }

    func testZeroValuesAreIgnoredAndTheOrderOfTheInputDoesNotMatter() {
        let withZero = readings(every: 5, repeated(200, 7) + repeated(0, 1) + repeated(200, 6))
        XCTAssertEqual(PersistentHighAlert.runStart(withZero, thresholdMgDl: 180), start)
        XCTAssertEqual(PersistentHighAlert.minutesAbove(withZero, thresholdMgDl: 180, durationMinutes: 60), 65)
        let oneMinute = readings(every: 1, repeated(150, 10) + repeated(200, 61))
        XCTAssertEqual(PersistentHighAlert.minutesAbove(Array(oneMinute.reversed()), thresholdMgDl: 180, durationMinutes: 60), 60)
    }

    // MARK: Through the alert manager

    /// Raises the alarms for one-minute readings at 200 mg/dL that end now and began `minutes` minutes ago.
    /// Only High and Persistent High (value 180, duration an hour) are on; High may be snoozed.
    @MainActor
    private func checkAlerts(highSnoozed: Bool, readingsSpanMinutes minutes: Int) throws -> (center: RecordingAlertCenter, manager: AlertManager, core: CoreDataManager) {
        // Keep the test independent of the simulator app's saved settings.
        let keys = [UserDefaults.Key.isMaster.rawValue, UserDefaults.Key.snoozeAllAlertsUntilDate.rawValue, "experimentalPersistentHighMinutes"]
        let saved = keys.map { UserDefaults.standard.object(forKey: $0) }
        addTeardownBlock {
            for (key, value) in zip(keys, saved) {
                UserDefaults.standard.set(value, forKey: key)
            }
        }
        UserDefaults.standard.isMaster = true
        UserDefaults.standard.snoozeAllAlertsUntilDate = nil
        UserDefaults.standard.experimentalPersistentHighMinutes = 60

        let core = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
        let types = AlertTypesAccessor(coreDataManager: core)
        let entries = AlertEntriesAccessor(coreDataManager: core).getAllEntries(forAlertKind: nil, alertTypesAccessor: types)
        for entry in entries {
            entry.isDisabled = entry.alertkind != AlertKind.high.rawValue && entry.alertkind != AlertKind.persistentHigh.rawValue
        }
        for kind in [AlertKind.high, AlertKind.persistentHigh] {
            let entry = try XCTUnwrap(entries.first { $0.alertkind == kind.rawValue })
            entry.value = 180
            entry.alertType.enabled = true
            entry.alertType.soundname = ""
        }
        let now = Date()
        for minute in 0...minutes {
            let reading = BgReading(timeStamp: now.addingTimeInterval(-Double(minutes - minute) * 60), sensor: nil, calibration: nil,
                                    rawData: 120, deviceName: nil, nsManagedObjectContext: core.mainManagedObjectContext)
            reading.calculatedValue = 200
        }
        let center = RecordingAlertCenter()
        let manager = AlertManager(coreDataManager: core, soundPlayer: nil, notificationCenter: center)
        if highSnoozed {
            manager.snooze(alertKind: .high, snoozePeriodInMinutes: 60, response: nil)
        }
        _ = manager.checkAlerts(maxAgeOfLastBgReadingInSeconds: 60)
        return (center, manager, core)
    }

    @MainActor
    func testPersistentHighStillFiresWhileTheHighAlarmIsSnoozed() throws {
        let (center, manager, core) = try checkAlerts(highSnoozed: true, readingsSpanMinutes: 65)
        let raised = center.requests.map(\.identifier)
        XCTAssertTrue(raised.contains(AlertKind.persistentHigh.notificationIdentifier()))
        XCTAssertFalse(raised.contains(AlertKind.high.notificationIdentifier()))
        // Like every alarm it is then snoozed for a few minutes, on its own snooze.
        XCTAssertTrue(manager.getSnoozeParameters(alertKind: .persistentHigh).getSnoozeValue().isSnoozed)
        withExtendedLifetime(core) {}
    }

    @MainActor
    func testPersistentHighWaitsForItsDurationEvenWhileTheHighAlarmIsSnoozed() throws {
        let (center, manager, core) = try checkAlerts(highSnoozed: true, readingsSpanMinutes: 30)
        XCTAssertTrue(center.requests.isEmpty)
        XCTAssertFalse(manager.getSnoozeParameters(alertKind: .persistentHigh).getSnoozeValue().isSnoozed)
        withExtendedLifetime(core) {}
    }
}

// MARK: - Uncertainty ribbon

final class GlucoseUncertaintyRibbonTests: XCTestCase {

    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    func testMergeKeepsUsableRecentEntriesOnePerMoment() {
        let old = GlucoseUncertaintyStore.Entry(date: start.addingTimeInterval(-37 * 3600), mgDl: 100, lower: 90, upper: 110)
        let first = GlucoseUncertaintyStore.Entry(date: start, mgDl: 100, lower: 90, upper: 110)
        let replaced = GlucoseUncertaintyStore.Entry(date: start, mgDl: 102, lower: 95, upper: 109)
        let unusable = GlucoseUncertaintyStore.Entry(date: start.addingTimeInterval(60), mgDl: 100, lower: 110, upper: 90)
        let merged = GlucoseUncertaintyStore.merged([old, first], adding: [replaced, unusable], now: start)
        XCTAssertEqual(merged, [replaced])
    }

    func testRibbonFollowsTheReadingDrawnAndLeavesHoles() {
        let entries = [GlucoseUncertaintyStore.Entry(date: start, mgDl: 100, lower: 92, upper: 111),
                       GlucoseUncertaintyStore.Entry(date: start.addingTimeInterval(60), mgDl: 104, lower: 96, upper: 115)]
        // The second reading is calibrated 6 mg/dL higher and 20 s off; the third has no interval.
        let dates = [start, start.addingTimeInterval(80), start.addingTimeInterval(180)]
        let ribbon = GlucoseUncertaintyStore.ribbon(entries: entries, readingDates: dates, readingValues: [100, 110, 112])
        XCTAssertEqual(ribbon, [GlucoseChartExperimentalPlots.UncertaintyPoint(date: start, lower: 92, upper: 111),
                                GlucoseChartExperimentalPlots.UncertaintyPoint(date: start.addingTimeInterval(80), lower: 102, upper: 121)])
    }

    func testRunsBreakAtMissingIntervalsAndGapsAndDropLonePoints() {
        func point(_ minute: Int) -> GlucoseChartExperimentalPlots.UncertaintyPoint {
            GlucoseChartExperimentalPlots.UncertaintyPoint(date: start.addingTimeInterval(TimeInterval(minute * 60)), lower: 90, upper: 110)
        }
        let dates = [0, 1, 2, 3, 4, 5, 30, 31, 50].map { start.addingTimeInterval(TimeInterval($0 * 60)) }
        // Minutes 2 and 5 have no interval, 30–31 follow a 26-minute gap, 50 stands alone after a 19-minute one.
        let runs = GlucoseChartExperimentalPlots.uncertaintyRuns([0, 1, 3, 4, 30, 31, 50].map(point), readingDates: dates)
        XCTAssertEqual(runs.map { $0.points.map { Int($0.date.timeIntervalSince(start) / 60) } }, [[0, 1], [3, 4], [30, 31]])
    }
}

// MARK: - Prediction inspector

final class PredictionInspectorTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    func testMomentsPairStandardAndAdaptiveNewestFirst() {
        let records = [
            RecordedForecast(origin: start, originMgDl: 100, predicted: [15: 110]),
            RecordedForecast(origin: start, originMgDl: 100, predicted: [15: 105], model: RecordedForecast.adaptiveModel),
            RecordedForecast(origin: start.addingTimeInterval(300), originMgDl: 102, predicted: [15: 112])
        ]
        let moments = PredictionInspector.moments(records)
        XCTAssertEqual(moments.map(\.origin), [start.addingTimeInterval(300), start])
        XCTAssertEqual(moments[1].standard, [15: 110])
        XCTAssertEqual(moments[1].adaptive, [15: 105])
        XCTAssertNil(moments[0].adaptive)
    }

    func testOutcomeIsActualPendingOrMissing() {
        // Readings every 5 minutes for 20 minutes, rising 2 a minute.
        let readings = (0...4).map { (date: start.addingTimeInterval(TimeInterval($0 * 300)), mgDl: 100 + Double($0 * 10)) }
        let gap = PredictionAccuracy.maximumGap(readings: readings)
        XCTAssertEqual(PredictionInspector.outcome(origin: start, horizon: 15, readings: readings, maximumGap: gap,
                                                   now: start.addingTimeInterval(1200)), .actual(130))
        // 30 minutes: after the newest reading, within the arrival allowance.
        XCTAssertEqual(PredictionInspector.outcome(origin: start, horizon: 30, readings: readings, maximumGap: gap,
                                                   now: start.addingTimeInterval(1200)), .pending)
        // Long past and still without a reading.
        XCTAssertEqual(PredictionInspector.outcome(origin: start, horizon: 30, readings: readings, maximumGap: gap,
                                                   now: start.addingTimeInterval(4 * 3600)), .missing)
    }
}

// MARK: - Sensitivity and carb ratio from history

/// Built from exact algebra: readings are drawn so that the true sensitivity is the given one,
/// with the dose's delivered share taken from the same insulin catalogue the estimator reads.
final class TherapyParameterEstimatorTests: XCTestCase {
    private let midnight = Date(timeIntervalSince1970: 1_799_971_200)
    private let day: TimeInterval = 86_400
    private let hour: TimeInterval = 3_600

    private func model(periods: [ExperimentalPredictionPeriod] = []) -> ExperimentalPredictionModel {
        var model = ExperimentalPredictionModel()
        model.timeZone = TimeZone(identifier: "UTC")!
        model.periods = periods
        return model
    }

    /// Five-minute readings over `from...to`.
    private func readings(from: Date, to: Date, _ value: (Date) -> Double) -> [(date: Date, mgDl: Double)] {
        stride(from: from.timeIntervalSince1970, through: to.timeIntervalSince1970, by: 300).map { seconds -> (date: Date, mgDl: Double) in
            let date = Date(timeIntervalSince1970: seconds)
            return (date, value(date))
        }
    }

    private func share(_ units: Double, minutes: Double) -> Double {
        InsulinCurveMath.cumulativeFraction(InsulinCurveCatalogue.curve(for: .aspart, units: units, bodyWeightKg: nil), elapsedMinutes: minutes)
    }

    /// 2 U at 03:00 from 200 mg/dL, glucose falling linearly by 100 mg/dL over four hours.
    private func correction(dayIndex: Double, dipTo low: Double? = nil) -> (readings: [(date: Date, mgDl: Double)], bolus: ExperimentalTreatment) {
        let start = midnight.addingTimeInterval(dayIndex * day + 3 * hour)
        let values = readings(from: start.addingTimeInterval(-2 * hour), to: start.addingTimeInterval(5 * hour)) { date in
            let elapsed = date.timeIntervalSince(start)
            if let low, abs(elapsed - 2 * self.hour) < 1 { return low }
            return elapsed <= 0 ? 200 : elapsed >= 4 * self.hour ? 100 : 200 - 100 * elapsed / (4 * self.hour)
        }
        return (values, ExperimentalTreatment(date: start, amount: 2, kind: .bolus, notes: nil))
    }

    func testCleanCorrectionsGiveSensitivityAndSpoiledOnesAreLeftOut() throws {
        var readings: [(date: Date, mgDl: Double)] = []
        var treatments: [ExperimentalTreatment] = []
        for index in 0..<5 {
            let event = correction(dayIndex: Double(index), dipTo: index == 4 ? 65 : nil)
            readings += event.readings
            treatments.append(event.bolus)
        }
        // Day 3: carbs an hour after the bolus spoil it; day 4 dips below 70.
        treatments.append(ExperimentalTreatment(date: midnight.addingTimeInterval(3 * day + 4 * hour), amount: 15, kind: .carbs, notes: nil))
        let events = TherapyParameterEstimator.events(readings: readings, treatments: treatments, model: model())
        let expected = 100 / (2 * share(2, minutes: 240))
        XCTAssertEqual(events.count, 3)
        for event in events {
            XCTAssertEqual(event.parameter, .sensitivity)
            XCTAssertEqual(event.value, expected, accuracy: 1e-9)
        }
        let suggestions = TherapyParameterEstimator.suggestions(events: events, model: model())
        XCTAssertEqual(suggestions.count, 1)
        let suggestion = try XCTUnwrap(suggestions.first)
        XCTAssertNil(suggestion.periodStartMinute)
        XCTAssertEqual(suggestion.suggested, expected, accuracy: 1e-9)
        XCTAssertEqual(suggestion.current, ExperimentalPredictionModel.defaultInsulinSensitivityMgDl)
        XCTAssertEqual(suggestion.events, 3)
        // Two events are too few.
        XCTAssertTrue(TherapyParameterEstimator.suggestions(events: Array(events.prefix(2)), model: model()).isEmpty)
    }

    func testMealsGiveTheCarbRatioOfTheirPeriod() throws {
        // From 10:00 the period says sensitivity 50 and ratio 12; the meals behave like ratio 10.
        let period = ExperimentalPredictionPeriod(startMinute: 600, carbRatio: 12, insulinSensitivityMgDl: 50, carbAbsorption: 35)
        let model = model(periods: [period])
        var readings: [(date: Date, mgDl: Double)] = []
        var treatments: [ExperimentalTreatment] = []
        let insulinShare = share(6, minutes: 300)
        // 60 g at 35 g/h is absorbed within five hours: rise 60 × 50 / 10, fall 6 U × share × 50.
        let change = 60.0 * 50 / 10 - 6 * insulinShare * 50
        for index in 0..<3 {
            let start = midnight.addingTimeInterval(Double(index) * day + 12 * hour)
            readings += self.readings(from: start.addingTimeInterval(-hour), to: start.addingTimeInterval(6 * hour)) { date in
                let elapsed = min(max(date.timeIntervalSince(start), 0), 5 * self.hour)
                return 120 + change * elapsed / (5 * self.hour)
            }
            treatments.append(ExperimentalTreatment(date: start, amount: 60, kind: .carbs, notes: nil))
            treatments.append(ExperimentalTreatment(date: start.addingTimeInterval(-10 * 60), amount: 6, kind: .bolus, notes: nil))
        }
        let events = TherapyParameterEstimator.events(readings: readings, treatments: treatments, model: model)
        XCTAssertEqual(events.map(\.parameter), [.carbRatio, .carbRatio, .carbRatio])
        // The bolus came ten minutes early, so its share is read at 310 minutes.
        let expected = 60.0 * 50 / (change + 6 * share(6, minutes: 310) * 50)
        for event in events { XCTAssertEqual(event.value, expected, accuracy: 1e-9) }
        let suggestion = try XCTUnwrap(TherapyParameterEstimator.suggestions(events: events, model: model).first)
        XCTAssertEqual(suggestion.periodStartMinute, 600)
        XCTAssertEqual(suggestion.parameter, .carbRatio)
        XCTAssertEqual(suggestion.current, 12)

        let defaults = try XCTUnwrap(UserDefaults(suiteName: "TherapyParameterEstimatorTests"))
        defaults.removePersistentDomain(forName: "TherapyParameterEstimatorTests")
        defaults.experimentalPredictionPeriods = [period]
        TherapyParameterEstimator.apply(suggestion, defaults: defaults)
        XCTAssertEqual(try XCTUnwrap(defaults.experimentalPredictionPeriods.first).carbRatio, expected, accuracy: 1e-9)
        TherapyParameterEstimator.apply(TherapyParameterEstimator.Suggestion(periodStartMinute: nil, parameter: .sensitivity, suggested: 47,
                                                                             current: 54, events: 3), defaults: defaults)
        XCTAssertEqual(defaults.experimentalPredictionInsulinSensitivityMgDl, 47)
    }

    func testMedianAndPeriods() {
        XCTAssertEqual(TherapyParameterEstimator.median([3, 1, 2]), 2)
        XCTAssertEqual(TherapyParameterEstimator.median([4, 1, 3, 2]), 2.5)
        XCTAssertNil(TherapyParameterEstimator.median([]))
        let model = model(periods: [ExperimentalPredictionPeriod(startMinute: 360, carbRatio: 10, insulinSensitivityMgDl: 54, carbAbsorption: 35)])
        XCTAssertNil(TherapyParameterEstimator.periodStart(of: midnight.addingTimeInterval(5 * hour), model: model))
        XCTAssertEqual(TherapyParameterEstimator.periodStart(of: midnight.addingTimeInterval(7 * hour), model: model), 360)
    }
}

// MARK: - Sensor day counter

/// JugglucoNG `ManagedSensorStatusPolicy.resolveLifecycleSummary`, values worked by hand from its
/// integer arithmetic.
final class SensorDayCounterTests: XCTestCase {
    private let day = 1440.0

    func testLifetimeRoundsToTheNearestDay() throws {
        XCTAssertEqual(try XCTUnwrap(SensorDayCounter.days(ageMinutes: 0, lifetimeDays: 15.5)).total, 16, "Libre 2 Plus: 15 d + 12 h")
        XCTAssertEqual(try XCTUnwrap(SensorDayCounter.days(ageMinutes: 0, lifetimeDays: 14.5)).total, 15)
        XCTAssertEqual(try XCTUnwrap(SensorDayCounter.days(ageMinutes: 0, lifetimeDays: 15 + 30 / day)).total, 15, "15 d + 30 min stays 15")
        XCTAssertEqual(try XCTUnwrap(SensorDayCounter.days(ageMinutes: 0, lifetimeDays: 0.2)).total, 1)
        XCTAssertNil(SensorDayCounter.days(ageMinutes: 0, lifetimeDays: 0))
    }

    func testDayCountsWholeDaysUsedAndStaysInRange() throws {
        func counter(_ age: Double) throws -> [Int] {
            let value = try XCTUnwrap(SensorDayCounter.days(ageMinutes: age, lifetimeDays: 15.5))
            return [value.day, value.total]
        }
        XCTAssertEqual(try counter(0), [1, 16])
        XCTAssertEqual(try counter(-30), [1, 16])
        // The remaining time counts in whole hours, so 22 h 59 min used reads 23 h: still day 1.
        XCTAssertEqual(try counter(22 * 60 + 59), [1, 16])
        // 23 h 1 min used: 348 whole hours remain, so 24 h count as used: day 2 (as in JugglucoNG).
        XCTAssertEqual(try counter(23 * 60 + 1), [2, 16])
        XCTAssertEqual(try counter(7.5 * day), [8, 16])
        XCTAssertEqual(try counter(15.4 * day), [16, 16])
        XCTAssertEqual(try counter(20 * day), [16, 16])
    }
}

// MARK: - Statistics patterns

final class GlucoseReportInsightsTests: XCTestCase {
    private let midnight = Date(timeIntervalSince1970: 1_799_971_200)
    private var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    /// Four days of five-minute readings at 120 mg/dL with lows at 02:30–03:00 on days 0–2 and at
    /// 05:00 on day 3, very highs at 20:00–20:30 on days 0–1, and breakfast at 08:00 on days 0–2
    /// rising to a peak at 09:00 of +50, +60 and +70.
    private func samples() -> [(date: Date, mgDl: Double)] {
        var result: [(date: Date, mgDl: Double)] = []
        for day in 0..<4 {
            for step in 0..<288 {
                let minute = Double(step * 5)
                var value = 120.0
                if day < 3, (150...180).contains(minute) { value = 60 }
                if day == 3, minute == 300 { value = 60 }
                if day < 2, (1200...1230).contains(minute) { value = 300 }
                if day < 3, (480...600).contains(minute) {
                    value = 120 + Double(50 + 10 * day) * (1 - abs(minute - 540) / 60)
                }
                result.append((midnight.addingTimeInterval(Double(day) * 86_400 + minute * 60), value))
            }
        }
        return result
    }

    func testRecurringLowsAndMealRises() {
        var carbs = (0..<3).map { (date: midnight.addingTimeInterval(Double($0) * 86_400 + 8 * 3600), grams: 40.0) }
        // A second entry 20 minutes later belongs to the same breakfast; one lunch is not enough.
        carbs.append((midnight.addingTimeInterval(8 * 3600 + 20 * 60), 10))
        carbs.append((midnight.addingTimeInterval(13 * 3600), 50))
        let insights = GlucoseReportInsights.make(samples: samples(), carbs: carbs, calendar: utc)
        XCTAssertEqual(insights.recurringLows, [GlucoseReportInsights.RecurringEpisodes(startHour: 2, days: 3)])
        XCTAssertTrue(insights.recurringHighs.isEmpty, "very highs on two days only")
        XCTAssertEqual(insights.mealRises, [GlucoseReportInsights.MealRise(meal: .breakfast, averageRiseMgDl: 60, meals: 3)])
        XCTAssertFalse(insights.isEmpty)
        XCTAssertTrue(GlucoseReportInsights.make(samples: [], carbs: [], calendar: utc).isEmpty)
    }

    func testEpisodesContinueAcrossShortGapsOnly() {
        let t = midnight
        let readings = [(t, 60.0), (t.addingTimeInterval(600), 65), (t.addingTimeInterval(1200), 120),
                        (t.addingTimeInterval(1500), 66), (t.addingTimeInterval(3600), 50)]
        // 10 and 15 minutes apart continue the episode, 35 minutes apart start a new one.
        XCTAssertEqual(GlucoseReportInsights.episodeStarts(readings.map { (date: $0.0, mgDl: $0.1) }, threshold: 70, isBelow: true),
                       [t, t.addingTimeInterval(3600)])
    }

    func testMealTimes() {
        XCTAssertNil(GlucoseReportInsights.Meal.at(hour: 4))
        XCTAssertEqual(GlucoseReportInsights.Meal.at(hour: 5), .breakfast)
        XCTAssertEqual(GlucoseReportInsights.Meal.at(hour: 11), .lunch)
        XCTAssertEqual(GlucoseReportInsights.Meal.at(hour: 21), .dinner)
        XCTAssertNil(GlucoseReportInsights.Meal.at(hour: 22))
    }
}

// MARK: - Recommended set

final class ExperimentalRecommendedSetTests: XCTestCase {
    func testRecommendedSetTurnsOnOnlyWhatShowsMore() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "ExperimentalRecommendedSetTests"))
        defaults.removePersistentDomain(forName: "ExperimentalRecommendedSetTests")
        XCTAssertFalse(ExperimentalRecommendedSet.isApplied(defaults: defaults))
        ExperimentalRecommendedSet.apply(defaults: defaults)
        XCTAssertTrue(ExperimentalRecommendedSet.isApplied(defaults: defaults))
        XCTAssertTrue(defaults.experimentalPredictionAdaptive)
        XCTAssertEqual(defaults.experimentalPowerSavingMode, .automatic)
        // Alarms, dose hints and uploads are left alone.
        XCTAssertFalse(defaults.experimentalDoseHintsEnabled)
        XCTAssertFalse(defaults.experimentalMuteHighWhileFalling)
        XCTAssertFalse(defaults.experimentalPredictedHighIobCoverage)
        defaults.experimentalPredictionRange = false
        XCTAssertFalse(ExperimentalRecommendedSet.isApplied(defaults: defaults))
    }
}

// MARK: - Settings search

final class SettingsSearchTests: XCTestCase {
    private func entry(_ title: String, _ location: [String]) -> SettingsSearchEntry {
        SettingsSearchEntry(id: title + location.joined(), title: title, location: location, screens: [])
    }

    func testWordsIgnoreCaseDiacriticsAndPunctuation() {
        XCTAssertEqual(SettingsSearchIndex.words("  Night-Scout  URL "), ["night", "scout", "url"])
        XCTAssertEqual(SettingsSearchIndex.words("Ґлюкоза ПРОГНОЗ"), SettingsSearchIndex.words("ґлюкоза прогноз"))
        XCTAssertEqual(SettingsSearchIndex.words("Café"), ["cafe"])
        XCTAssertTrue(SettingsSearchIndex.words("   ").isEmpty)
    }

    func testTitlePrefixFirstThenTitleThenLocation() {
        let entries = [
            entry("Upload every reading", ["Nightscout"]),
            entry("Nightscout URL", ["Sharing and Services", "Nightscout"]),
            entry("Use Nightscout", ["Sharing and Services"]),
            entry("Low alarm", ["Alerts"])
        ]
        XCTAssertEqual(SettingsSearchIndex.matches(entries, query: "nightscout").map(\.title),
                       ["Nightscout URL", "Use Nightscout", "Upload every reading"])
        // Every word must be found, in any order.
        XCTAssertEqual(SettingsSearchIndex.matches(entries, query: "reading upload").map(\.title), ["Upload every reading"])
        XCTAssertTrue(SettingsSearchIndex.matches(entries, query: "nightscout alarm").isEmpty)
        XCTAssertTrue(SettingsSearchIndex.matches(entries, query: " ").isEmpty)
    }

    func testARowReachableTwiceIsListedOnce() {
        let entries = [entry("Units", ["General"]), entry("Units", ["General"]), entry("Units", ["Other"])]
        XCTAssertEqual(SettingsSearchIndex.matches(entries, query: "units").map(\.location), [["General"], ["Other"]])
    }
}

/// The short Settings root: one row per group, in three cards, and every section on one group screen.
@MainActor
final class SettingsRootTests: XCTestCase {
    func testTheRootHasOneRowPerGroupInThreeCards() {
        let cards = SettingsListFactory.makeRootSections(coreDataManager: nil, selectedFollowerActions: .none)
        XCTAssertEqual(cards.map { $0.section().rows.map(\.id) }, [
            ["settingsRoot.appearance", "settingsRoot.general", "settingsRoot.alertsAndNotifications"],
            ["settingsRoot.dataSource", "settingsRoot.sharingAndServices"],
            ["settingsRoot.dataManagement", "settingsRoot.experimental", "settingsRoot.aboutAndHelp"]
        ])
        XCTAssertEqual(cards[1].section().rows.first?.detail,
                       UserDefaults.standard.isMaster ? Texts_SettingsView.master : Texts_SettingsView.follower)
        XCTAssertEqual(Set(SettingsRootGroup.cards.flatMap { $0 }), Set(SettingsRootGroup.allCases))
        XCTAssertEqual(SettingsRootGroup.allCases.flatMap(\.sections).map(\.rawValue).sorted(),
                       SettingsRootSection.allCases.map(\.rawValue))
    }
}

// MARK: - Accuracy summary, combined forecast and likely range

/// Expected values from a Python port of the quantile and weighting arithmetic.
final class ForecastBlendAndRangeTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    /// Glucose flat at 100; 40 forecasts of each kind, five minutes apart. The standard one is off
    /// by (i mod 10) − 4.5 mg/dL at every horizon, the adaptive one by half of that.
    private func summary(count: Int = 40) -> PredictionAccuracySummary {
        let readings = (-2...(count + 30)).map { (date: start.addingTimeInterval(TimeInterval($0 * 300)), mgDl: 100.0) }
        var forecasts: [RecordedForecast] = []
        for index in 0..<count {
            let error = Double(index % 10) - 4.5
            let origin = start.addingTimeInterval(TimeInterval(index * 300))
            forecasts.append(RecordedForecast(origin: origin, originMgDl: 100,
                                              predicted: Dictionary(uniqueKeysWithValues: PredictionAccuracy.horizons.map { ($0, 100 + error) })))
            forecasts.append(RecordedForecast(origin: origin, originMgDl: 100,
                                              predicted: Dictionary(uniqueKeysWithValues: PredictionAccuracy.horizons.map { ($0, 100 + error / 2) }),
                                              model: RecordedForecast.adaptiveModel))
        }
        return PredictionAccuracySummary.compute(forecasts: forecasts, sortedReadings: readings, now: start.addingTimeInterval(86_400))
    }

    func testQuantileInterpolatesBetweenOrderStatistics() {
        XCTAssertEqual(PredictionAccuracySummary.quantile([1, 2, 3, 4, 5], 0.1), 1.4, accuracy: 1e-12)
        XCTAssertEqual(PredictionAccuracySummary.quantile([1, 2, 3, 4, 5], 0.9), 4.6, accuracy: 1e-12)
        XCTAssertEqual(PredictionAccuracySummary.quantile([7], 0.9), 7)
        XCTAssertEqual(PredictionAccuracySummary.quantile([], 0.5), 0)
    }

    func testSummaryPerModelAndHorizon() throws {
        let summary = summary()
        let standard = try XCTUnwrap(summary.reliableHorizons(RecordedForecast.standardModel))
        XCTAssertEqual(standard.map(\.minutes), PredictionAccuracy.horizons)
        XCTAssertEqual(standard[0].count, 40)
        XCTAssertEqual(standard[0].rootMeanSquareError, 2.8722813232690143, accuracy: 1e-9)
        XCTAssertEqual(standard[0].lowerResidual, -3.6, accuracy: 1e-9)
        XCTAssertEqual(standard[0].upperResidual, 3.6, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(summary.reliableHorizons(RecordedForecast.adaptiveModel))[3].rootMeanSquareError,
                       1.4361406616345072, accuracy: 1e-9)
        XCTAssertEqual(try JSONDecoder().decode(PredictionAccuracySummary.self, from: JSONEncoder().encode(summary)), summary)
        // 35 forecasts are too few to rely on.
        XCTAssertNil(self.summary(count: 35).reliableHorizons(RecordedForecast.standardModel))
    }

    func testTheMoreAccurateForecastWeighsMore() throws {
        let summary = summary()
        // Squared errors 4 : 1, so the adaptive forecast takes 80 %.
        XCTAssertEqual(try XCTUnwrap(ForecastBlend.adaptiveShare(minutes: 45, summary: summary)), 0.8, accuracy: 1e-9)
        let blended = try XCTUnwrap(ForecastBlend.blend(standard: [15: 120, 30: 130], adaptive: [15: 110], summary: summary))
        XCTAssertEqual(blended.count, 1)
        XCTAssertEqual(try XCTUnwrap(blended[15]), 112, accuracy: 1e-9)

        let origin = GlucosePredictionPoint(date: start, value: 100, confidence: 1, unclampedValue: 100)
        let later = start.addingTimeInterval(15 * 60)
        let points = try XCTUnwrap(ForecastBlend.blend(
            standard: [origin, GlucosePredictionPoint(date: later, value: 120, confidence: 0.7, unclampedValue: 120)],
            adaptive: [origin, GlucosePredictionPoint(date: later, value: 110, confidence: 0.6, unclampedValue: 110)], summary: summary))
        XCTAssertEqual(points.count, 2)
        XCTAssertEqual(points[1].value, 112, accuracy: 1e-9)
        XCTAssertEqual(points[1].confidence, 0.6)
        // Too few records: nothing to combine.
        XCTAssertNil(ForecastBlend.blend(standard: [15: 120], adaptive: [15: 110], summary: self.summary(count: 35)))
    }

    func testInterpolationIsHeldFlatOutsideTheHorizons() {
        let points = [(minutes: 15, value: 0.0), (minutes: 30, value: 1.0)]
        XCTAssertEqual(PredictionAccuracySummary.interpolate(points, at: 20) ?? .nan, 1.0 / 3, accuracy: 1e-12)
        XCTAssertEqual(PredictionAccuracySummary.interpolate(points, at: 5), 0)
        XCTAssertEqual(PredictionAccuracySummary.interpolate(points, at: 40), 1)
    }

    func testRangeWidensFromZeroAtTheReading() throws {
        let forecast = [0, 5, 30, 180].map {
            GlucosePredictionPoint(date: start.addingTimeInterval(TimeInterval($0 * 60)), value: 150, confidence: 0.5, unclampedValue: 150)
        }
        let band = try XCTUnwrap(PredictionRange.band(forecast: forecast, model: RecordedForecast.standardModel, summary: summary()))
        XCTAssertEqual(band.count, 4)
        XCTAssertEqual(band[0].lower, 150)
        XCTAssertEqual(band[0].upper, 150)
        XCTAssertEqual(band[1].lower, 148.8, accuracy: 1e-9)
        XCTAssertEqual(band[1].upper, 151.2, accuracy: 1e-9)
        XCTAssertEqual(band[2].lower, 146.4, accuracy: 1e-9)
        XCTAssertEqual(band[2].upper, 153.6, accuracy: 1e-9)
        // Past two hours it keeps widening with the square root of time.
        XCTAssertEqual(band[3].lower, 145.5909184629903, accuracy: 1e-9)
        XCTAssertEqual(band[3].upper, 154.4090815370097, accuracy: 1e-9)
        XCTAssertNil(PredictionRange.band(forecast: forecast, model: RecordedForecast.blendModel, summary: summary()))
    }

    func testInspectorLeavesCombinedRecordsOut() {
        let records = [
            RecordedForecast(origin: start, originMgDl: 100, predicted: [15: 110]),
            RecordedForecast(origin: start, originMgDl: 100, predicted: [15: 108], model: RecordedForecast.blendModel)
        ]
        XCTAssertEqual(PredictionInspector.moments(records).first?.standard, [15: 110])
    }
}

// MARK: - Amount assist

/// Expectations from a Python port of JugglucoNG `JournalAmountAssist`.
final class TreatmentAmountAssistTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }
    /// Midnight UTC of a fixed day.
    private let day = Date(timeIntervalSince1970: 1_799_971_200) // 1_800_000_000 rounded down to a UTC midnight

    /// One entry a day, `days` before `day`, at `minute` past midnight.
    private func entries(_ amounts: [Double], minute: Int) -> [TreatmentAmountAssist.Entry] {
        amounts.enumerated().map { offset, amount in
            TreatmentAmountAssist.Entry(date: day.addingTimeInterval(TimeInterval(-(offset + 1) * 86_400 + minute * 60)), amount: amount)
        }
    }

    private func at(_ minute: Int) -> Date { day.addingTimeInterval(TimeInterval(minute * 60)) }

    func testWholeUnitsLearnAOneUnitStepAndTheMostCommonDose() {
        let habit = TreatmentAmountAssist.insulinHabit(entries([4, 4, 5, 6, 4, 3, 4, 8, 2, 4], minute: 480), at: at(510), calendar: calendar)
        XCTAssertEqual(habit, TreatmentAmountAssist.Habit(step: 1, usual: 4))
    }

    func testFewEntriesKeepTheDefaultStepAndNeedEnoughHistory() {
        XCTAssertEqual(TreatmentAmountAssist.insulinHabit(entries([2.5, 3, 3], minute: 480), at: at(480), calendar: calendar),
                       TreatmentAmountAssist.Habit(step: 0.5, usual: 3))
        XCTAssertEqual(TreatmentAmountAssist.insulinHabit(entries([1, 1, 1, 1], minute: 1200), at: at(480), calendar: calendar),
                       TreatmentAmountAssist.Habit(step: 0.5, usual: nil))
        // Nothing repeated: the middle of the log.
        XCTAssertEqual(TreatmentAmountAssist.insulinHabit(entries([2, 4, 6, 8, 10], minute: 1200), at: at(480), calendar: calendar),
                       TreatmentAmountAssist.Habit(step: 0.5, usual: 6))
    }

    func testCarbsInTensLearnATenGramStep() {
        XCTAssertEqual(TreatmentAmountAssist.carbHabit(entries([20, 40, 50, 70, 80, 100, 110, 10], minute: 720), at: at(720), calendar: calendar),
                       TreatmentAmountAssist.Habit(step: 10, usual: 50))
    }

    func testSteppingLandsOnTheGrid() {
        XCTAssertEqual(TreatmentAmountAssist.stepped(2.5, direction: 1, step: 1), 3)
        XCTAssertEqual(TreatmentAmountAssist.stepped(2.5, direction: -1, step: 1), 2)
        XCTAssertEqual(TreatmentAmountAssist.stepped(3, direction: 1, step: 1), 4)
        XCTAssertEqual(TreatmentAmountAssist.stepped(0, direction: -1, step: 0.5), 0)
        XCTAssertEqual(TreatmentAmountAssist.stepped(2, direction: 1, step: 0.5), 2.5)
    }

    func testUncoveredCarbsIgnoreMealsADoseAlreadyAnswered() {
        let now = at(720)
        func minutesAgo(_ minutes: Double, _ amount: Double) -> TreatmentAmountAssist.Entry {
            TreatmentAmountAssist.Entry(date: now.addingTimeInterval(-minutes * 60), amount: amount)
        }
        let carbs = [minutesAgo(60, 40), minutesAgo(20, 10)]
        XCTAssertEqual(TreatmentAmountAssist.uncoveredCarbs(carbs: carbs, doses: [minutesAgo(100, 3)], at: now), 50)
        // A dose 70 minutes ago covers food up to 30 minutes after it.
        XCTAssertEqual(TreatmentAmountAssist.uncoveredCarbs(carbs: carbs, doses: [minutesAgo(70, 3)], at: now), 10)
        XCTAssertNil(TreatmentAmountAssist.uncoveredCarbs(carbs: carbs, doses: [minutesAgo(10, 0.5)], at: now))
    }
}

// MARK: - Entry panel

/// The ruler of the entry panel over Home. Expectations worked out by hand: 17 points move the scale one step.
final class TreatmentAmountRulerTests: XCTestCase {
    private func drag(from start: Double, by translation: Double, step: Double, maximum: Double = 50) -> Double {
        let position = TreatmentAmountRuler.position(from: start, translation: translation, step: step, maximum: maximum)
        return TreatmentAmountRuler.amount(at: position, step: step, maximum: maximum)
    }

    func testADragToTheLeftAddsStepsAndToTheRightTakesThemAway() {
        XCTAssertEqual(drag(from: 3.5, by: -34, step: 0.5), 4.5)
        XCTAssertEqual(drag(from: 3.5, by: 34, step: 0.5), 2.5)
        XCTAssertEqual(drag(from: 45, by: -51, step: 5, maximum: 300), 60)
        // Less than half a mark changes nothing.
        XCTAssertEqual(drag(from: 3.5, by: -8, step: 0.5), 3.5)
    }

    func testTheAmountIsAlwaysOnTheStepsGrid() {
        // 3 x 0.1 is 0.30000000000000004 in binary.
        XCTAssertEqual(drag(from: 0.2, by: -17, step: 0.1), 0.3)
        XCTAssertEqual(drag(from: 1, by: -17 * 7, step: 0.1), 1.7)
        // A typed 2.3 U moves to the grid of half units.
        XCTAssertEqual(drag(from: 2.3, by: -4, step: 0.5), 2.5)
    }

    func testTheScaleEndsAtZeroAndAtItsMaximum() {
        XCTAssertEqual(drag(from: 1, by: 400, step: 0.5), 0)
        XCTAssertEqual(drag(from: 49, by: -400, step: 0.5), 50)
        XCTAssertEqual(TreatmentAmountRuler.stepped(0, direction: -1, step: 0.5, maximum: 50), 0)
        XCTAssertEqual(TreatmentAmountRuler.stepped(50, direction: 1, step: 0.5, maximum: 50), 50)
        XCTAssertEqual(TreatmentAmountRuler.stepped(0.2, direction: 1, step: 0.1, maximum: 50), 0.3)
        XCTAssertEqual(TreatmentAmountRuler.stepped(2.3, direction: -1, step: 0.5, maximum: 50), 2)
    }

    func testMarksAreLabelledAndStopAtTheEndsOfTheScale() {
        let marks = TreatmentAmountRuler.marks(around: 3.5, step: 0.5, maximum: 50, reach: 2.2)
        XCTAssertEqual(marks.map(\.offset), [-2, -1, 0, 1, 2])
        XCTAssertEqual(marks.map { $0.label ?? "" }, ["", "3", "", "4", ""])
        XCTAssertEqual(TreatmentAmountRuler.marks(around: 0, step: 5, maximum: 300, reach: 3).map { $0.label ?? "" }, ["0", "", "10", ""])
        XCTAssertEqual(TreatmentAmountRuler.marks(around: 50, step: 1, maximum: 50, reach: 2).map(\.offset), [-2, -1, 0])
        XCTAssertEqual(TreatmentAmountRuler.marks(around: 3, step: 1, maximum: 50, reach: 3).compactMap(\.label), ["0", "5"])
    }

    func testWhichTypesHaveARuler() {
        XCTAssertEqual(TreatmentAmountRuler.step(for: .Insulin, habitStep: 0.1), 0.1)
        XCTAssertEqual(TreatmentAmountRuler.step(for: .Insulin, habitStep: nil), 0.5)
        // The editor refuses basal injections that are not whole or half units.
        XCTAssertEqual(TreatmentAmountRuler.step(for: .BasalInjection, habitStep: 0.1), 0.5)
        XCTAssertEqual(TreatmentAmountRuler.step(for: .BasalInjection, habitStep: 1), 1)
        XCTAssertEqual(TreatmentAmountRuler.step(for: .Carbs, habitStep: 10), 10)
        XCTAssertEqual(TreatmentAmountRuler.step(for: .Exercise, habitStep: nil), 5)
        for type in [TreatmentType.BgCheck, .Ketones, .Note] {
            XCTAssertNil(TreatmentAmountRuler.step(for: type, habitStep: nil))
        }
    }

    func testTheAmountIsWrittenWithTheKeyboardsSeparator() {
        XCTAssertEqual(TreatmentAmountRuler.text(3.5, locale: Locale(identifier: "uk_UA")), "3,5")
        XCTAssertEqual(TreatmentAmountRuler.text(3.5, locale: Locale(identifier: "en_US")), "3.5")
        XCTAssertEqual(TreatmentAmountRuler.text(45, locale: Locale(identifier: "uk_UA")), "45")
        XCTAssertEqual("3,5".toDouble(), 3.5)
    }
}

/// The entry panel uses the editor's own draft, so the ruler meets the same limits as the keyboard.
final class TreatmentEntryPanelTests: XCTestCase {
    @MainActor private func newDraft(_ type: TreatmentType) -> TreatmentEditorViewModel {
        TreatmentEditorViewModel(coreDataManager: nil, treatmentToEdit: nil, initialType: type)
    }

    @MainActor func testTheRulerFillsTheSameFieldAsTheKeyboard() {
        let ruler = newDraft(.Insulin), keyboard = newDraft(.Insulin)
        ruler.enterAmount(3.5)
        keyboard.enteredValue = "3.5"
        XCTAssertEqual(ruler.enteredAmount, 3.5)
        XCTAssertEqual(keyboard.enteredAmount, 3.5)
        XCTAssertEqual(ruler.amountToSaveText, TreatmentAmountRuler.text(3.5))
        XCTAssertEqual(keyboard.amountToSaveText, ruler.amountToSaveText)
        XCTAssertTrue(ruler.canSaveTreatment)
    }

    @MainActor func testZeroOnTheRulerCannotBeSaved() {
        let draft = newDraft(.Carbs)
        draft.enterAmount(20)
        draft.enterAmount(0)
        XCTAssertEqual(draft.enteredValue, "")
        XCTAssertEqual(draft.enteredAmount, 0)
        XCTAssertNil(draft.amountToSaveText)
        XCTAssertNil(draft.helperText)
        XCTAssertFalse(draft.canSaveTreatment)
    }

    @MainActor func testAnAmountTheEditorRefusesIsNotNamedOnTheButton() {
        let draft = newDraft(.BasalInjection)
        draft.enteredInsulinDescription = "Lantus"
        for refused in ["14.3", "150.5", "-1", "abc"] {
            draft.enteredValue = refused
            XCTAssertNil(draft.amountToSaveText, refused)
            XCTAssertNotNil(draft.helperText, refused)
            XCTAssertFalse(draft.canSaveTreatment, refused)
        }
        draft.enterAmount(14.5)
        XCTAssertEqual(draft.amountToSaveText, TreatmentAmountRuler.text(14.5))
        XCTAssertTrue(draft.canSaveTreatment)
        // Not without its insulin.
        draft.enteredInsulinDescription = " "
        XCTAssertFalse(draft.canSaveTreatment)
    }

    @MainActor func testTheScaleEndsWhereTheOtherWaysOfEnteringDo() {
        XCTAssertEqual(TreatmentAmountRuler.maximum(for: .BasalInjection), TreatmentEditorViewModel.maximumBasalInjectionUnits)
        XCTAssertEqual(TreatmentAmountRuler.maximum(for: .Insulin), QuickTreatmentLog.insulinRange.upperBound)
        XCTAssertEqual(TreatmentAmountRuler.maximum(for: .Carbs), QuickTreatmentLog.carbRange.upperBound)
    }
}

// MARK: - Bluetooth glucose meters

/// Byte vectors built by hand from the Bluetooth SIG Glucose Profile and JugglucoNG `VerioSession`;
/// CRC and frames checked with a Python port.
final class GlucoseMeterProtocolTests: XCTestCase {
    private let utc = TimeZone(identifier: "UTC")!

    func testSFloatAndSpecialValues() {
        XCTAssertEqual(try XCTUnwrap(GlucoseMeterGATT.sfloat(0xB078)), 0.0012, accuracy: 1e-12)
        XCTAssertEqual(GlucoseMeterGATT.sfloat(0x0FFF), -1)
        XCTAssertNil(GlucoseMeterGATT.sfloat(0x07FF))
        XCTAssertNil(GlucoseMeterGATT.sfloat(0x0800))
    }

    func testMeasurementInKilogramsPerLitreWithTimeOffset() throws {
        // flags: time offset + concentration (kg/L); sequence 7; 2026-11-25 08:30:00; +60 min; 120 mg/dL; finger blood.
        let data = Data([0x03, 0x07, 0x00, 0xEA, 0x07, 11, 25, 8, 30, 0, 0x3C, 0x00, 0x78, 0xB0, 0x11])
        let record = try XCTUnwrap(GlucoseMeterGATT.parseMeasurement(data, timeZone: utc))
        XCTAssertEqual(record.sequence, 7)
        XCTAssertEqual(record.mgDl, 120, accuracy: 1e-9)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = utc
        XCTAssertEqual(record.date, calendar.date(from: DateComponents(year: 2026, month: 11, day: 25, hour: 9, minute: 30)))
    }

    func testMeasurementInMolesPerLitreAndControlSolution() throws {
        // 6.5 mmol/L = 0.0065 mol/L: mantissa 65, exponent -4.
        let mmol = Data([0x06, 0x02, 0x00, 0xEA, 0x07, 11, 25, 8, 30, 0, 0x41, 0xC0, 0x11])
        XCTAssertEqual(try XCTUnwrap(GlucoseMeterGATT.parseMeasurement(mmol, timeZone: utc)).mgDl, 117.1183, accuracy: 1e-6)
        let control = Data([0x02, 0x03, 0x00, 0xEA, 0x07, 11, 25, 8, 30, 0, 0x78, 0xB0, 0x1A])
        XCTAssertNil(GlucoseMeterGATT.parseMeasurement(control, timeZone: utc))
        XCTAssertNil(GlucoseMeterGATT.parseMeasurement(Data([0x00, 0x01, 0x00, 0xEA, 0x07, 11, 25, 8, 30, 0]), timeZone: utc))
    }

    func testRecordAccessControlPoint() {
        XCTAssertEqual(GlucoseMeterGATT.reportRecords(from: nil), Data([0x01, 0x01]))
        XCTAssertEqual(GlucoseMeterGATT.reportRecords(from: 0x0102), Data([0x01, 0x03, 0x01, 0x02, 0x01]))
        XCTAssertEqual(GlucoseMeterGATT.recordAccessResult(Data([0x06, 0x00, 0x01, 0x01])), .success)
        XCTAssertEqual(GlucoseMeterGATT.recordAccessResult(Data([0x06, 0x00, 0x01, 0x06])), .noRecords)
        XCTAssertEqual(GlucoseMeterGATT.recordAccessResult(Data([0x06, 0x00, 0x01, 0x05])), .failed(5))
        XCTAssertNil(GlucoseMeterGATT.recordAccessResult(Data([0x05, 0x00, 0x02, 0x00])))
    }

    func testCRCAndVerioFrame() {
        XCTAssertEqual(CRC16CCITTFalse.checksum(Array("123456789".utf8)), 0x29B1)
        XCTAssertEqual(VerioMeterSession.command(0x20, 0x02), Data([0x01, 0x02, 0x09, 0x00, 0x03, 0x20, 0x02, 0x03, 0xD4, 0x92]))
    }

    func testVerioSessionWalksDownToTheStoredRecord() {
        func le32(_ value: UInt32) -> [UInt8] { [UInt8(value & 0xFF), UInt8(value >> 8 & 0xFF), UInt8(value >> 16 & 0xFF), UInt8(value >> 24)] }
        func answer(_ payload: [UInt8]) -> Data { VerioMeterSession.command(0x06, payload[0], payload[1], payload[2], payload[3]) }
        let meterSeconds: UInt32 = 850_000_000
        // The phone is 60 s ahead of the meter.
        let now = Date(timeIntervalSince1970: 1_796_684_799 + 60)
        var session = VerioMeterSession()
        session.begin()
        XCTAssertEqual(session.take(), VerioMeterSession.command(0x20, 0x02))
        session.onNotification(Data([0x81]), alreadyHave: 3, now: now)
        XCTAssertNil(session.take())
        session.onNotification(answer(le32(meterSeconds)), alreadyHave: 3, now: now)
        XCTAssertEqual(session.take(), Data([0x81]))
        XCTAssertEqual(session.take(), VerioMeterSession.command(0x0A, 0x02, 0x06))
        session.onNotification(answer(le32(5)), alreadyHave: 3, now: now)
        _ = session.take()
        XCTAssertEqual(session.take(), VerioMeterSession.command(0x27, 0x00))
        // Five records on the meter, three of them already stored: records 5 and 4 are asked for.
        session.onNotification(VerioMeterSession.command(0x06, 0x05, 0x00), alreadyHave: 3, now: now)
        _ = session.take()
        XCTAssertEqual(session.take(), VerioMeterSession.command(0xB3, 0x05, 0x00))
        let record: [UInt8] = le32(meterSeconds - 600) + [0x78, 0x00] + [0, 0, 0, 0, 0]
        session.onNotification(Data(VerioMeterSession.command(0x06, record[0], record[1], record[2], record[3], record[4], record[5],
                                                             record[6], record[7], record[8], record[9], record[10])),
                               alreadyHave: 3, now: now)
        _ = session.take()
        XCTAssertEqual(session.take(), VerioMeterSession.command(0xB3, 0x04, 0x00))
        XCTAssertEqual(session.takeReadings(),
                       [GlucoseMeterRecord(sequence: 5, date: Date(timeIntervalSince1970: 1_796_684_799 - 600 + 60), mgDl: 120)])
        session.onNotification(Data(VerioMeterSession.command(0x06, record[0], record[1], record[2], record[3], 0x64, 0x00,
                                                             0, 0, 0, 0, 0)), alreadyHave: 3, now: now)
        XCTAssertEqual(session.take(), Data([0x81]))
        XCTAssertNil(session.take())
        XCTAssertTrue(session.isDone)
        XCTAssertFalse(session.isFailed)
        XCTAssertEqual(session.takeReadings().map(\.mgDl), [100])
        XCTAssertTrue(session.completedWalk)
        XCTAssertEqual(session.walkedRecords, [5, 4])
    }

    /// Codex review on #16: a read cut short must not move the cursor past records it never read.
    func testCursorOnlyMovesPastRecordsActuallyRead() {
        // Completed: to the newest record read.
        XCTAssertEqual(GlucoseMeterStore.nextCursor(previous: 3, read: [5, 4], completed: true), 5)
        XCTAssertEqual(GlucoseMeterStore.nextCursor(previous: nil, read: [7, 6], completed: true), 7)
        XCTAssertEqual(GlucoseMeterStore.nextCursor(previous: 9, read: [], completed: true), 9)
        // A Verio walk cut short after its newest records: 4 and 5 were never read.
        XCTAssertEqual(GlucoseMeterStore.nextCursor(previous: 3, read: [8, 7, 6], completed: false), 3)
        // A Glucose Profile read cut short after its oldest records: as far as they run unbroken.
        XCTAssertEqual(GlucoseMeterStore.nextCursor(previous: 3, read: [4, 5, 7], completed: false), 5)
        XCTAssertNil(GlucoseMeterStore.nextCursor(previous: nil, read: [8, 7], completed: false))
    }

    func testImportSkipsReadingsAlreadyLogged() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let records = [GlucoseMeterRecord(sequence: 1, date: start, mgDl: 120),
                       GlucoseMeterRecord(sequence: 2, date: start.addingTimeInterval(3600), mgDl: 95)]
        XCTAssertEqual(GlucoseMeterImport.newRecords(records, existing: [(start.addingTimeInterval(30), 120)]).map(\.sequence), [2])
        XCTAssertEqual(GlucoseMeterImport.newRecords(records, existing: [(start.addingTimeInterval(30), 140)]).count, 2)
    }
}

/// JugglucoNG `SatelliteMeterProtocol`; PIN and values from a Python port.
final class SatelliteMeterProtocolTests: XCTestCase {
    func testPinFromPrintedCodeOrTyped() {
        XCTAssertEqual(SatelliteMeterProtocol.resolvePin("E1234567"), "640")
        XCTAssertEqual(SatelliteMeterProtocol.resolvePin("d0000001"), "262")
        XCTAssertEqual(SatelliteMeterProtocol.resolvePin(" 042 "), "042")
        XCTAssertNil(SatelliteMeterProtocol.resolvePin("E123"))
        XCTAssertNil(SatelliteMeterProtocol.resolvePin("X1234567"))
    }

    func testCommandsAndRecords() throws {
        XCTAssertEqual(SatelliteMeterProtocol.pinCommand("640"), Data("pin.640".utf8))
        XCTAssertEqual(SatelliteMeterProtocol.recordCommand(7), Data("rd.007".utf8))
        XCTAssertEqual(SatelliteMeterProtocol.setTimeCommand(Date(timeIntervalSince1970: 1_795_595_415)), Data("settime.261125083015".utf8))
        // 6.5 mmol/L capillary → 131.2 mg/dL plasma, at 2026-11-25 08:30:15 UTC.
        let record = try XCTUnwrap(SatelliteMeterProtocol.parseRecord("rd261125083015000065", index: 0))
        XCTAssertEqual(record.date, Date(timeIntervalSince1970: 1_795_595_415))
        XCTAssertEqual(record.mgDl, 131.2, accuracy: 1e-9)
        XCTAssertNil(SatelliteMeterProtocol.parseRecord("rd261325083015000065", index: 0))
    }

    func testSessionStopsAtTheEmptySlot() {
        let now = Date(timeIntervalSince1970: 1_795_595_415 + 3600)
        var session = SatelliteMeterSession(pin: "640", now: now)
        XCTAssertEqual(session.notificationsEnabled(), .send(Data("pin.640".utf8)))
        XCTAssertEqual(session.onNotification(Data("pin.ok\r\n".utf8)), .send(SatelliteMeterProtocol.setTimeCommand(now)))
        XCTAssertEqual(session.onNotification(Data("ok".utf8)), .send(Data("rd.000".utf8)))
        XCTAssertEqual(session.onNotification(Data("rd261125083015000065".utf8)), .send(Data("rd.001".utf8)))
        XCTAssertEqual(session.onNotification(Data(SatelliteMeterProtocol.emptySlot.utf8)), .complete)
        XCTAssertEqual(session.readings.count, 1)

        var refused = SatelliteMeterSession(pin: "111", now: now)
        _ = refused.notificationsEnabled()
        if case .failed = refused.onNotification(Data("pin.err".utf8)) {} else { XCTFail("a refused PIN must fail") }
    }
}

// MARK: - Bluetooth pens (InPen and Pendiq)

/// An InPen that answers the way the protocol says: the reads of the connection, the bonding packet it accepts,
/// and the records it sends as indications once the request is written.
private final class ScriptedInPen {
    static let characteristics: Set<CBUUID> = [
        InPenProtocol.battery, InPenProtocol.attachTime, InPenProtocol.penTime, InPenProtocol.authentication, InPenProtocol.keepAlive,
        InPenProtocol.bondControl, InPenProtocol.recordIndex, InPenProtocol.remainingIndex, InPenProtocol.recordRequest,
        InPenProtocol.recordStart, InPenProtocol.recordEnd, InPenProtocol.recordIndicate, CBUUID(string: "2A24"), CBUUID(string: "2A29")]

    var penIndex: Int
    var penSeconds: Int64 = 4_000_000
    var battery: UInt8 = 87
    var authenticated: Bool
    /// The bonding packet that authenticates this pen (nil: it takes none).
    var acceptedBond: [UInt8]?
    /// The pen still says "not authenticated" after an accepted bonding packet.
    var staysUnauthenticated = false
    var records: [Int: [UInt8]] = [:]
    /// Which of the asked-for records the pen actually sends.
    var sends: (Int) -> Bool = { _ in true }
    /// The indications come before the pen's answer to the request write.
    var recordsBeforeAnswer = false
    private(set) var writes: [(uuid: CBUUID, bytes: [UInt8])] = []
    private var first = 0
    private var last = 0

    init(penIndex: Int, authenticated: Bool) {
        self.penIndex = penIndex
        self.authenticated = authenticated
    }

    private func value(of uuid: CBUUID) -> [UInt8]? {
        switch uuid {
        case InPenProtocol.authentication: return [authenticated && !staysUnauthenticated ? 0 : 1]
        case InPenProtocol.recordIndex: return BluetoothPenBytes.littleEndian16(penIndex)
        case InPenProtocol.penTime: return BluetoothPenBytes.littleEndian32(penSeconds)
        case InPenProtocol.battery: return [battery]
        case InPenProtocol.attachTime: return BluetoothPenBytes.littleEndian32(1_000)
        case InPenProtocol.remainingIndex: return [0x10, 0x00]
        default: return [0x41]
        }
    }

    private func deliverRecords(to session: inout InPenSession) -> [InPenSession.Command] {
        var commands: [InPenSession.Command] = []
        guard first <= last else { return commands }
        for index in first...last where sends(index) {
            if let record = records[index] { commands += session.didNotify(InPenProtocol.recordIndicate, value: record) }
        }
        return commands
    }

    func run(_ session: inout InPenSession, nowMillis: Int64) {
        var queue = session.start()
        var steps = 0
        while !queue.isEmpty && steps < 1000 {
            steps += 1
            switch queue.removeFirst() {
            case .read(let uuid):
                queue += session.didRead(uuid, value: value(of: uuid), nowMillis: nowMillis)
            case .subscribe(let uuid):
                queue += session.didSubscribe(uuid, ok: true)
            case .write(let uuid, let bytes):
                writes.append((uuid, bytes))
                if uuid == InPenProtocol.bondControl {
                    if let acceptedBond, bytes == acceptedBond {
                        authenticated = true
                        queue += session.didWrite(uuid, .ok)
                    } else {
                        queue += session.didWrite(uuid, .refused)
                    }
                } else if uuid == InPenProtocol.recordStart {
                    first = BluetoothPenBytes.u16LE(bytes, 0)
                    queue += session.didWrite(uuid, .ok)
                } else if uuid == InPenProtocol.recordEnd {
                    last = BluetoothPenBytes.u16LE(bytes, 0)
                    queue += session.didWrite(uuid, .ok)
                } else if uuid == InPenProtocol.recordRequest {
                    if recordsBeforeAnswer {
                        queue += deliverRecords(to: &session)
                        queue += session.didWrite(uuid, .ok)
                    } else {
                        queue += session.didWrite(uuid, .ok)
                        queue += deliverRecords(to: &session)
                    }
                } else {
                    queue += session.didWrite(uuid, .ok)
                }
            }
        }
    }
}

/// A Pendiq that checks every request it gets (framing, escaping, CRC) and answers like the pen does.
private final class ScriptedPendiq {
    var pin = "0000"
    var remaining = 123.25
    var rawOffset = 7200
    /// Newest first, in real epoch seconds.
    var log: [(seconds: Int64, units: Double)] = []
    /// After this many answers the pen says nothing more.
    var answersBeforeSilence = Int.max
    /// Answers the first requests with an error packet.
    var errorsToSend = 0
    private(set) var requests: [[UInt8]] = []
    private var stream = PendiqPacketStream()
    private var answered = 0
    private var nextLog = 0

    static func reply(_ body: [UInt8]) -> [UInt8] {
        var packet = BluetoothPenBytes.littleEndian32(Int64(4 + body.count + 2)) + body
        packet += PendiqProtocol.crc16CCITT(packet + [0, 0], skipLast: 2, skipFirst: false)
        return packet
    }

    static func wire(_ reply: [UInt8]) -> [[UInt8]] {
        PendiqProtocol.fragments(of: [PendiqProtocol.startOfMessage] + reply + [PendiqProtocol.endOfMessage])
    }

    static func statusReply(counter: Int, pin: String, lastDate: Int64, lastAmount: Double, remaining: Double) -> [UInt8] {
        var body = BluetoothPenBytes.littleEndian16(counter)
        body += [PendiqProtocol.resultPacket, 1, PendiqProtocol.statusClassifier]
        body += [1, 0]
        body += Array(pin.utf8)
        body += [1, 1, 3, 1]
        body += Array("en".utf8)
        body += BluetoothPenBytes.littleEndian32(lastDate)
        body += BluetoothPenBytes.littleEndian16(Int(lastAmount * 100))
        body += BluetoothPenBytes.littleEndian16(0)
        body += [2]
        body += BluetoothPenBytes.littleEndian16(Int(remaining * 100))
        body += [1, 0, 0]
        body += [0, 0, 0, 0, 0, 0]
        return reply(body)
    }

    static func logReply(counter: Int, localSeconds: Int64, units: Double, adjustment: Double, kind: UInt8) -> [UInt8] {
        var body = BluetoothPenBytes.littleEndian16(counter)
        body += [PendiqProtocol.resultPacket, 1, PendiqProtocol.insulinClassifier]
        body += BluetoothPenBytes.littleEndian32(localSeconds)
        body += [0, 0]
        body += BluetoothPenBytes.littleEndian16(Int((units * 100).rounded()))
        body += BluetoothPenBytes.littleEndian16(Int((adjustment * 100).rounded()))
        body += [kind]
        return reply(body)
    }

    /// "No more records": a result that is not OK.
    static func emptyLogReply(counter: Int) -> [UInt8] {
        reply(BluetoothPenBytes.littleEndian16(counter) + [PendiqProtocol.resultPacket, PendiqProtocol.notOK, PendiqProtocol.insulinClassifier])
    }

    static func progressReply(counter: Int) -> [UInt8] {
        reply(BluetoothPenBytes.littleEndian16(counter) + [PendiqProtocol.progressPacket, PendiqProtocol.ok, 0])
    }

    static func errorReply(counter: Int, code: UInt8) -> [UInt8] {
        reply(BluetoothPenBytes.littleEndian16(counter) + [PendiqProtocol.progressPacket, PendiqProtocol.notOK, code])
    }

    private func answer(_ packet: [UInt8]) -> [[UInt8]]? {
        guard answered < answersBeforeSilence else { return nil }
        answered += 1
        let counter = BluetoothPenBytes.u16LE(packet, 4)
        if errorsToSend > 0 {
            errorsToSend -= 1
            return Self.wire(Self.errorReply(counter: counter, code: 3))
        }
        switch packet[8] {
        case PendiqProtocol.opcodeGetStatus:
            return Self.wire(Self.statusReply(counter: counter, pin: pin, lastDate: 1_799_990_000, lastAmount: 4.5, remaining: remaining))
        case PendiqProtocol.opcodeSetInject, PendiqProtocol.opcodeSetTimeAlternative:
            return Self.wire(Self.progressReply(counter: counter))
        case PendiqProtocol.opcodeGetInsulinLog:
            guard nextLog < log.count else { return Self.wire(Self.emptyLogReply(counter: counter)) }
            let entry = log[nextLog]
            nextLog += 1
            return Self.wire(Self.logReply(counter: counter, localSeconds: entry.seconds + Int64(rawOffset), units: entry.units,
                                           adjustment: 0, kind: 1))
        default:
            return nil
        }
    }

    func run(_ session: inout PendiqSession, now: Date) {
        var queue = session.start()
        var steps = 0
        while !queue.isEmpty && steps < 200 {
            steps += 1
            switch queue.removeFirst() {
            case .subscribe:
                queue += session.didSubscribe(ok: true)
            case .send(let fragments, _):
                var replies: [[[UInt8]]] = []
                for piece in fragments {
                    for packet in stream.add(piece) {
                        requests.append(packet)
                        if let wire = answer(packet) { replies.append(wire) }
                    }
                }
                for wire in replies {
                    for piece in wire { queue += session.didReceive(piece, now: now) }
                }
            }
        }
    }
}

/// The InPen and Pendiq ports of xDrip+. The byte vectors come from `tools/ble_pen_reference.py`, an independent Python
/// port (AES through the `cryptography` package); the conversations are driven by scripted pens that answer as the
/// protocols describe. Never compared with a real pen.
final class BluetoothPenTests: XCTestCase {
    private let nowSeconds: Int64 = 1_800_000_000
    private let nowMillis: Int64 = 1_800_000_000_000
    private let flagBytes: [UInt8] = [0xA1, 0x7B, 0x3C, 0x5D]
    private let record1201 = "04B100003CE1F000041557000024CF05"
    private let record1202 = "04B200003CE20E000515570A00285FA0"
    private let record1203 = "04B300003CF000003CFD5613000CA912"
    private let record1204 = "04B402003CF064FFFA145600000059F1"

    private func bytes(_ hex: String) -> [UInt8] {
        var result: [UInt8] = []
        var index = hex.startIndex
        while index < hex.endIndex {
            let next = hex.index(index, offsetBy: 2)
            result.append(UInt8(hex[index..<next], radix: 16) ?? 0)
            index = next
        }
        return result
    }

    private func hex(_ bytes: [UInt8]) -> String { BluetoothPenBytes.hex(bytes) }

    /// A record built like the Python reference does (the checksum is the pen's CRC-16).
    private func inPenRecord(index: Int, seconds: Int64, halfUnits: Int, twentieths: UInt8 = 0) -> [UInt8] {
        var raw: [UInt8] = [UInt8(index >> 8), UInt8(index & 0xFF), 0]
        raw += [UInt8(truncatingIfNeeded: seconds >> 24), UInt8(truncatingIfNeeded: seconds >> 16),
                UInt8(truncatingIfNeeded: seconds >> 8), UInt8(truncatingIfNeeded: seconds)]
        raw += [UInt8(truncatingIfNeeded: halfUnits >> 8), UInt8(truncatingIfNeeded: halfUnits)]
        raw += [21, 87, twentieths, 0, 36]
        let crc = InPenProtocol.crc16(raw, length: 14)
        raw += [UInt8(crc >> 8), UInt8(crc & 0xFF)]
        return raw
    }

    private func inPenSession(cursor: Int64, advertisement: Bool = true, units: Double = 2.0) -> InPenSession {
        InPenSession(characteristics: ScriptedInPen.characteristics, cursor: cursor, flagBytes: advertisement ? flagBytes : nil,
                     bondUnits: units, random: { [UInt8](repeating: 0x55, count: 16) })
    }

    private func dose(_ index: Int64, _ units: Double, at seconds: Int64) -> PenDose {
        PenDose(relativeSeconds: index, timestampSeconds: seconds, tenths: Int((units * 10).rounded()), flags: 0)
    }

    // MARK: InPen bytes

    func testBondPacketMatchesThePythonReference() {
        let challenge = InPenProtocol.challenge(flagBytes: flagBytes) ?? []
        XCTAssertEqual(hex(challenge), "D01079DE971FE81F678D53F4995D3C7B")
        XCTAssertEqual(hex(InPenProtocol.formatted(challenge)), "2FEE84226CE511E7907BA6006A5D3C7B")
        let randomA = (0..<16).map { UInt8($0 + 0x10) }
        let randomB = (0..<16).map { UInt8($0 + 0xF0) }
        let expected: [(Double, String)] = [(2.0, "EAAE594CA6B9DE41D915E133EAE0B2AB"), (1.5, "75C6993F778EAB6F8D9EB131098B20FA"),
                                            (3.0, "2191E4EA87A8B729B2762F7C618C5D8A")]
        for (units, packet) in expected {
            // The random bytes cancel: the packet is the same for any of them.
            XCTAssertEqual(InPenProtocol.bondPacket(units: units, flagBytes: flagBytes, random: randomA).map(hex), packet)
            XCTAssertEqual(InPenProtocol.bondPacket(units: units, flagBytes: flagBytes, random: randomB).map(hex), packet)
        }
        XCTAssertNil(InPenProtocol.bondPacket(units: 2, flagBytes: [1, 2, 3], random: randomA))
        XCTAssertNil(InPenProtocol.bondPacket(units: 2, flagBytes: flagBytes, random: [1, 2, 3]))
        XCTAssertNil(InPenProtocol.challenge(flagBytes: [1]))
    }

    func testRecordsMatchThePythonReference() throws {
        XCTAssertEqual(hex(inPenRecord(index: 1201, seconds: 3_990_000, halfUnits: 4)), record1201)
        let first = try XCTUnwrap(InPenRecord.parse(bytes(record1201)))
        XCTAssertEqual([first.index, first.flags, first.halfUnits, first.temperature, first.battery, first.durationMillis], [1201, 0, 4, 21, 87, 1800])
        XCTAssertEqual(first.penClockMillis, 3_990_000_000)
        XCTAssertEqual(first.units, 2.0)
        XCTAssertTrue(first.checksumValid)
        let second = try XCTUnwrap(InPenRecord.parse(bytes(record1202)))
        XCTAssertEqual(second.penClockMillis, 3_990_030_500)
        XCTAssertEqual(second.units, 2.5)
        XCTAssertEqual(second.durationMillis, 2000)
        let third = try XCTUnwrap(InPenRecord.parse(bytes(record1203)))
        XCTAssertEqual([third.halfUnits, third.temperature, third.battery, third.durationMillis], [60, -3, 86, 600])
        XCTAssertEqual(third.penClockMillis, 3_993_600_950)
        let rewind = try XCTUnwrap(InPenRecord.parse(bytes(record1204)))
        XCTAssertTrue(rewind.isRewind)
        XCTAssertEqual(rewind.units, -3.0)
        XCTAssertEqual(rewind.flags, 2)
        // xDrip+ computes the checksum but never rejects on it.
        let corrupted = try XCTUnwrap(InPenRecord.parse(bytes("04B100003CE1F000041557000024CE05")))
        XCTAssertFalse(corrupted.checksumValid)
        XCTAssertEqual(corrupted.index, 1201)
        XCTAssertNil(InPenRecord.parse([1, 2, 3]))
    }

    func testPenTimeAndDosesMatchThePythonReference() throws {
        let time = try XCTUnwrap(InPenPenTime.parse(bytes("00093D00"), sampleMillis: nowMillis))
        XCTAssertEqual(time.penSeconds, 4_000_000)
        XCTAssertEqual(time.epochMillis, 1_796_000_000_000)
        let expected: [(Int64, Int, Int64)] = [(1201, 20, 1_799_990_000), (1202, 25, 1_799_990_030), (1203, 300, 1_799_993_600)]
        for (raw, wanted) in zip([record1201, record1202, record1203], expected) {
            let found = try XCTUnwrap(InPenRecord.parse(bytes(raw))?.dose(time: time, nowSeconds: nowSeconds))
            XCTAssertEqual(found.relativeSeconds, wanted.0)
            XCTAssertEqual(found.tenths, wanted.1)
            XCTAssertEqual(found.timestampSeconds, wanted.2)
        }
        // A rewind is no dose, nor is a moment after now, nor an amount no pen delivers.
        XCTAssertNil(InPenRecord.parse(bytes(record1204))?.dose(time: time, nowSeconds: nowSeconds))
        XCTAssertNil(InPenRecord.parse(inPenRecord(index: 5, seconds: 4_000_400, halfUnits: 4))?.dose(time: time, nowSeconds: nowSeconds))
        XCTAssertNil(InPenRecord.parse(inPenRecord(index: 6, seconds: 3_900_000, halfUnits: 130))?.dose(time: time, nowSeconds: nowSeconds))
        // A clock before May 2016 is no clock.
        XCTAssertNil(InPenPenTime.parse(bytes("00093D00"), sampleMillis: 1_000_000_000_000))
        XCTAssertNil(InPenPenTime.parse([1, 2, 3], sampleMillis: nowMillis))
    }

    func testRecordRangesMatchThePythonReference() {
        let cases: [(Int64, Int, ClosedRange<Int>?, Bool)] = [
            (0, 5, 1...5, false), (5, 5, nil, false), (4, 5, 5...5, false), (0, 200, 120...200, false),
            (1000, 1100, 1020...1100, false), (1000, 1041, 1001...1041, false), (120, 100, 20...100, true)]
        for (cursor, last, range, reset) in cases {
            let plan = InPenPlan.range(cursor: cursor, lastIndex: last)
            XCTAssertEqual(plan.range, range, "cursor \(cursor), pen index \(last)")
            XCTAssertEqual(plan.counterReset, reset, "cursor \(cursor), pen index \(last)")
        }
    }

    func testAdvertisementIsRebuiltInTheStandardOrder() {
        let advertisement: [String: Any] = [CBAdvertisementDataServiceUUIDsKey: [CBUUID(string: "BFD0")],
                                            CBAdvertisementDataLocalNameKey: "InPen"]
        let record = InPenAdvertisement.reconstructedRecord(advertisement)
        XCTAssertEqual(hex(record), "0201060303D0BF0609496E50656E")
        XCTAssertEqual(InPenAdvertisement.flagBytes(from: record).map(hex), "6E50656E")
        XCTAssertNil(InPenAdvertisement.flagBytes(from: [1, 2, 3]))
    }

    func testPrimeDetection() {
        var settings = InPenPrimeSettings()
        settings.detect = true
        let t: Int64 = 1_799_000_000
        // A priming dose and a real one within the window.
        var outcome = InPenPrimeDetection.classify([dose(1, 2.0, at: t), dose(2, 4.0, at: t + 60)], settings: settings, nowSeconds: nowSeconds)
        XCTAssertEqual(outcome.doses.map(\.priming), [true, false])
        XCTAssertEqual(outcome.doses.map(\.relativeSeconds), [1, 2])
        XCTAssertTrue(outcome.held.isEmpty)
        // Too far apart: the lone priming-sized dose counts as an air shot, or not, as the setting says.
        outcome = InPenPrimeDetection.classify([dose(1, 2.0, at: t), dose(2, 4.0, at: t + 300)], settings: settings, nowSeconds: nowSeconds)
        XCTAssertEqual(outcome.doses.map(\.priming), [true, false])
        settings.orphanIsPrime = false
        outcome = InPenPrimeDetection.classify([dose(1, 2.0, at: t), dose(2, 4.0, at: t + 300)], settings: settings, nowSeconds: nowSeconds)
        XCTAssertEqual(outcome.doses.map(\.priming), [false, false])
        settings.orphanIsPrime = true
        // A lone priming-sized dose that just happened may still be followed by the real one: held back.
        outcome = InPenPrimeDetection.classify([dose(3, 2.0, at: nowSeconds - 30)], settings: settings, nowSeconds: nowSeconds)
        XCTAssertTrue(outcome.doses.isEmpty)
        XCTAssertEqual(outcome.held.map(\.relativeSeconds), [3])
        outcome = InPenPrimeDetection.classify([dose(3, 2.0, at: nowSeconds - 600)], settings: settings, nowSeconds: nowSeconds)
        XCTAssertEqual(outcome.doses.map(\.priming), [true])
        // Another size is never a prime, and with detection off nothing is.
        outcome = InPenPrimeDetection.classify([dose(1, 3.0, at: t), dose(2, 4.0, at: t + 30)], settings: settings, nowSeconds: nowSeconds)
        XCTAssertEqual(outcome.doses.map(\.priming), [false, false])
        settings.detect = false
        outcome = InPenPrimeDetection.classify([dose(1, 2.0, at: t), dose(2, 4.0, at: t + 60)], settings: settings, nowSeconds: nowSeconds)
        XCTAssertEqual(outcome.doses.map(\.priming), [false, false])
    }

    // MARK: InPen conversations

    func testAnAuthenticatedPenIsReadFromTheCursor() {
        let pen = ScriptedInPen(penIndex: 1203, authenticated: true)
        pen.records = [1201: bytes(record1201), 1202: bytes(record1202), 1203: bytes(record1203)]
        var session = inPenSession(cursor: 1200)
        pen.run(&session, nowMillis: nowMillis)
        XCTAssertEqual(session.outcome, .completed)
        XCTAssertFalse(session.needsAuthentication)
        XCTAssertEqual(pen.writes.map { hex($0.bytes) }, ["B104", "B304", "C7"])
        let summary = session.summary(nowSeconds: nowSeconds)
        XCTAssertEqual(summary.readCursor, 1203)
        XCTAssertEqual(summary.doses.map(\.relativeSeconds), [1201, 1202, 1203])
        XCTAssertEqual(summary.doses.map(\.tenths), [20, 25, 300])
        XCTAssertEqual(summary.doses.map(\.timestampSeconds), [1_799_990_000, 1_799_990_030, 1_799_993_600])
        XCTAssertEqual(summary.battery, 87)
        XCTAssertFalse(summary.counterReset)
    }

    func testRecordsThatComeBeforeTheWriteAnswerAreStillTaken() {
        let pen = ScriptedInPen(penIndex: 1203, authenticated: true)
        pen.records = [1201: bytes(record1201), 1202: bytes(record1202), 1203: bytes(record1203)]
        pen.recordsBeforeAnswer = true
        var session = inPenSession(cursor: 1200)
        pen.run(&session, nowMillis: nowMillis)
        XCTAssertEqual(session.outcome, .completed)
        XCTAssertEqual(session.summary(nowSeconds: nowSeconds).doses.count, 3)
    }

    func testAnUnpairedPenIsBondedWithThePrimingDose() {
        let pen = ScriptedInPen(penIndex: 1201, authenticated: false)
        pen.acceptedBond = bytes("EAAE594CA6B9DE41D915E133EAE0B2AB")
        pen.records = [1201: bytes(record1201)]
        var session = inPenSession(cursor: 1200)
        pen.run(&session, nowMillis: nowMillis)
        XCTAssertEqual(session.outcome, .completed)
        XCTAssertTrue(session.needsAuthentication)
        XCTAssertEqual(pen.writes.prefix(2).map { hex($0.bytes) }, ["F1", "EAAE594CA6B9DE41D915E133EAE0B2AB"])
        XCTAssertEqual(pen.writes.prefix(2).map(\.uuid), [InPenProtocol.keepAlive, InPenProtocol.bondControl])
        XCTAssertEqual(session.summary(nowSeconds: nowSeconds).doses.map(\.tenths), [20])
    }

    func testAWrongPrimingDoseIsRefused() {
        let pen = ScriptedInPen(penIndex: 1201, authenticated: false)
        pen.acceptedBond = bytes("EAAE594CA6B9DE41D915E133EAE0B2AB")
        var session = inPenSession(cursor: 1200, units: 1.5)
        pen.run(&session, nowMillis: nowMillis)
        XCTAssertEqual(session.outcome, .bondRefused)
        XCTAssertEqual(hex(pen.writes.last?.bytes ?? []), "75C6993F778EAB6F8D9EB131098B20FA")
        XCTAssertTrue(session.summary(nowSeconds: nowSeconds).doses.isEmpty)
    }

    func testWithoutAnAdvertisementThePenCannotBeBonded() {
        let pen = ScriptedInPen(penIndex: 1201, authenticated: false)
        var session = inPenSession(cursor: 1200, advertisement: false)
        pen.run(&session, nowMillis: nowMillis)
        XCTAssertEqual(session.outcome, .notAuthenticated)
        XCTAssertEqual(pen.writes.map { hex($0.bytes) }, ["F1"])
    }

    func testAPenThatStaysUnauthenticatedIsNotRead() {
        let pen = ScriptedInPen(penIndex: 1201, authenticated: false)
        pen.acceptedBond = bytes("EAAE594CA6B9DE41D915E133EAE0B2AB")
        pen.staysUnauthenticated = true
        var session = inPenSession(cursor: 1200)
        pen.run(&session, nowMillis: nowMillis)
        XCTAssertEqual(session.outcome, .notAuthenticated)
        XCTAssertFalse(pen.writes.contains { $0.uuid == InPenProtocol.recordRequest })
    }

    func testALongBacklogGetsAKeepAliveAndIsReadInFull() {
        let pen = ScriptedInPen(penIndex: 200, authenticated: true)
        for index in 120...200 { pen.records[index] = inPenRecord(index: index, seconds: 3_900_000 + Int64(index) * 60, halfUnits: 2) }
        var session = inPenSession(cursor: 0)
        pen.run(&session, nowMillis: nowMillis)
        XCTAssertEqual(session.outcome, .completed)
        XCTAssertEqual(pen.writes.map { hex($0.bytes) }, ["F1", "7800", "C800", "C7"])
        let summary = session.summary(nowSeconds: nowSeconds)
        XCTAssertEqual(summary.doses.count, 81)
        XCTAssertEqual(summary.readCursor, 200)
    }

    func testALinkThatDropsMidReadKeepsWhatArrived() {
        let pen = ScriptedInPen(penIndex: 10, authenticated: true)
        for index in 1...10 { pen.records[index] = inPenRecord(index: index, seconds: 3_900_000 + Int64(index) * 60, halfUnits: 2) }
        pen.sends = { [1, 2, 3, 4, 6].contains($0) }
        var session = inPenSession(cursor: 0)
        pen.run(&session, nowMillis: nowMillis)
        XCTAssertNil(session.outcome)
        _ = session.ended()
        XCTAssertEqual(session.outcome, .partial)
        let summary = session.summary(nowSeconds: nowSeconds)
        // The next read starts after the last record of the unbroken run, and takes 6 again.
        XCTAssertEqual(summary.readCursor, 4)
        XCTAssertEqual(summary.doses.map(\.relativeSeconds), [1, 2, 3, 4, 6])
    }

    func testACounterThatWentBackStartsAgain() {
        let pen = ScriptedInPen(penIndex: 3, authenticated: true)
        for index in 1...3 { pen.records[index] = inPenRecord(index: index, seconds: 3_900_000 + Int64(index) * 60, halfUnits: 2) }
        var session = inPenSession(cursor: 5000)
        pen.run(&session, nowMillis: nowMillis)
        XCTAssertEqual(session.outcome, .completed)
        let summary = session.summary(nowSeconds: nowSeconds)
        XCTAssertTrue(summary.counterReset)
        XCTAssertEqual(summary.readCursor, 3)
        XCTAssertEqual(summary.doses.count, 3)
    }

    func testAPenWithNothingNewCompletesAtOnce() {
        let pen = ScriptedInPen(penIndex: 1203, authenticated: true)
        var session = inPenSession(cursor: 1203)
        pen.run(&session, nowMillis: nowMillis)
        XCTAssertEqual(session.outcome, .completed)
        XCTAssertTrue(pen.writes.isEmpty)
        XCTAssertEqual(session.summary(nowSeconds: nowSeconds).readCursor, 1203)
    }

    func testARewindIsCountedAndNoDose() {
        let pen = ScriptedInPen(penIndex: 1204, authenticated: true)
        pen.records = [1204: bytes(record1204)]
        var session = inPenSession(cursor: 1203)
        pen.run(&session, nowMillis: nowMillis)
        XCTAssertEqual(session.outcome, .completed)
        let summary = session.summary(nowSeconds: nowSeconds)
        XCTAssertTrue(summary.doses.isEmpty)
        XCTAssertEqual(summary.rewinds, 1)
        XCTAssertEqual(summary.readCursor, 1204)
    }

    func testAnUnreadableClockFailsTheRead() {
        let pen = ScriptedInPen(penIndex: 1201, authenticated: true)
        pen.penSeconds = 1_800_000_000
        var session = inPenSession(cursor: 1200)
        pen.run(&session, nowMillis: nowMillis)
        XCTAssertEqual(session.outcome, .failed)
    }

    // MARK: Pendiq bytes

    func testPendiqMessagesMatchThePythonReference() throws {
        XCTAssertEqual(hex(PendiqProtocol.statusRequest(counter: 7)), "020B000000070001010CE2A603")
        XCTAssertEqual(PendiqProtocol.fragments(of: PendiqProtocol.statusRequest(counter: 7)).map(hex), ["020B000000070001010CE2A60403"])
        XCTAssertEqual(hex(PendiqProtocol.insulinLogRequest(counter: 8)), "020F000000080001010F00000000957003")
        XCTAssertEqual(PendiqProtocol.fragments(of: PendiqProtocol.insulinLogRequest(counter: 8)).map(hex), ["020F000000080001010F0000000095700403"])
        let inject = PendiqProtocol.setInject(counter: 9, units: 4.5)
        XCTAssertEqual(hex(inject), "020E000000090001020500C201EE9403")
        XCTAssertEqual(PendiqProtocol.fragments(of: inject).map(hex), ["020E0000000900010607060A00C201EE940403"])
        // The pen's clock is the phone's standard time: the zone's offset without daylight saving, in winter or summer.
        let berlin = try XCTUnwrap(TimeZone(identifier: "Europe/Berlin"))
        let dubai = try XCTUnwrap(TimeZone(identifier: "Asia/Dubai"))
        let fixed = try XCTUnwrap(TimeZone(secondsFromGMT: 7200))
        let winter = Date(timeIntervalSince1970: 1_800_000_000)
        let summer = Date(timeIntervalSince1970: 1_815_000_000)
        for date in [winter, summer] {
            let set = PendiqProtocol.setTime(counter: 10, nowSeconds: 1_800_000_000, timeZone: berlin, at: date)
            XCTAssertEqual(PendiqProtocol.fragments(of: set).map(hex), ["02100000000A000106070E10E0496B01D8310403"])
        }
        XCTAssertEqual(PendiqProtocol.fragments(of: PendiqProtocol.setTime(counter: 10, nowSeconds: 1_800_000_000, timeZone: dubai, at: winter)).map(hex),
                       ["02100000000A000106070E400A4A6B00DA810403"])
        XCTAssertEqual(hex(PendiqProtocol.setTime(counter: 10, nowSeconds: 1_800_000_000, timeZone: fixed, at: winter)), "02100000000A0001020E20EE496B004D8F03")
        // A counter whose bytes are control characters is escaped.
        let escaping = PendiqProtocol.statusRequest(counter: 0x0302)
        XCTAssertEqual(hex(escaping), "020B000000020301010C691E03")
        XCTAssertEqual(hex(PendiqProtocol.escape(escaping)), "020B0000000607060801010C691E03")
        XCTAssertEqual(PendiqProtocol.fragments(of: escaping).map(hex), ["020B0000000607060801010C691E0403"])
        XCTAssertEqual(PendiqProtocol.unescape(PendiqProtocol.escape(escaping)), escaping)
        XCTAssertEqual(hex(PendiqProtocol.crc16CCITT(Array("123456789".utf8), skipLast: 0, skipFirst: false)), "C331")
        XCTAssertEqual(PendiqProtocol.sequence(forCounter: 1), 1)
        XCTAssertEqual(PendiqProtocol.sequence(forCounter: 9999), 0)
        XCTAssertEqual(PendiqProtocol.sequence(forCounter: 10_000), 1)
    }

    func testPendiqRepliesAreFramedLikeThePythonReference() {
        let status = ScriptedPendiq.statusReply(counter: 7, pin: "0000", lastDate: 1_799_990_000, lastAmount: 4.5, remaining: 123.25)
        XCTAssertEqual(hex(status), "2B000000070004010101003030303001010301656EF0AA496BC20100000225300100000000000000009DDA")
        XCTAssertEqual(ScriptedPendiq.wire(status).map(hex),
                       ["022B000000070006090101010030303030010503", "0201060801656EF0AA496BC20100000607250503", "02300100000000000000009DDA0403"])
        let log = ScriptedPendiq.logReply(counter: 8, localSeconds: 1_800_006_200, units: 4.5, adjustment: 0.5, kind: 2)
        XCTAssertEqual(hex(log), "16000000080004010438EA496B0000C2013200025F58")
        XCTAssertEqual(ScriptedPendiq.wire(log).map(hex), ["02160000000800060901060938EA496B00000503", "02C201320006075F580403"])
        XCTAssertEqual(hex(ScriptedPendiq.errorReply(counter: 9, code: 3)), "0B0000000900020203A694")
        XCTAssertEqual(hex(ScriptedPendiq.progressReply(counter: 9)), "0B000000090002010096F1")
    }

    func testPendiqPacketsAreReassembledAndChecked() {
        let status = ScriptedPendiq.statusReply(counter: 7, pin: "0000", lastDate: 1_799_990_000, lastAmount: 4.5, remaining: 123.25)
        var stream = PendiqPacketStream()
        let pieces = ScriptedPendiq.wire(status)
        XCTAssertTrue(stream.add(pieces[0]).isEmpty)
        XCTAssertTrue(stream.add(pieces[1]).isEmpty)
        XCTAssertEqual(stream.add(pieces[2]), [status])
        // Noise before a start byte is dropped, and a packet whose CRC fails is not passed on.
        XCTAssertEqual(stream.add([0x00, 0x7F] + pieces[0]).count, 0)
        XCTAssertEqual(stream.add(pieces[1] + pieces[2]), [status])
        let escaped = bytes("160000000503040104060504030000C80000000192EE")
        XCTAssertEqual(PendiqProtocol.hasValidCRC(escaped), true)
        var other = PendiqPacketStream()
        let wire = ScriptedPendiq.wire(escaped)
        XCTAssertEqual(wire.map(hex), ["0216000000060A06080609010609060B060A0503", "02060906080000C80000000192EE0403"])
        XCTAssertEqual(other.add(wire.flatMap { $0 }), [escaped])
        var corrupted = PendiqPacketStream()
        let bad = bytes("16000000080004010438EA496B0000C2013200025F59")
        XCTAssertFalse(PendiqProtocol.hasValidCRC(bad))
        XCTAssertTrue(corrupted.add(ScriptedPendiq.wire(bad).flatMap { $0 }).isEmpty)
    }

    func testPendiqPacketsAreClassified() throws {
        let zone = try XCTUnwrap(TimeZone(secondsFromGMT: 7200))
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        let status = ScriptedPendiq.statusReply(counter: 7, pin: "0000", lastDate: 1_799_990_000, lastAmount: 4.5, remaining: 123.25)
        guard case .status(let parsed) = PendiqPacket.classify(status, timeZone: zone, at: date) else { return XCTFail("a status answer") }
        XCTAssertEqual(parsed.pin, "0000")
        XCTAssertEqual(parsed.lastDoseSeconds, 1_799_990_000)
        XCTAssertEqual(parsed.lastAmount, 4.5)
        XCTAssertEqual(parsed.remainingUnits, 123.25)
        let log = ScriptedPendiq.logReply(counter: 8, localSeconds: 1_800_006_200, units: 4.5, adjustment: 0.5, kind: 2)
        guard case .insulinLog(let entry?) = PendiqPacket.classify(log, timeZone: zone, at: date) else { return XCTFail("a log record") }
        XCTAssertEqual(entry.timestampSeconds, 1_799_999_000)
        XCTAssertEqual(entry.insulin, 4.5)
        XCTAssertEqual(entry.adjustment, 0.5)
        XCTAssertEqual(entry.kind, 2)
        XCTAssertEqual(entry.dose.map(\.tenths), 45)
        XCTAssertEqual(PendiqPacket.classify(ScriptedPendiq.emptyLogReply(counter: 9), timeZone: zone, at: date), .insulinLog(nil))
        XCTAssertEqual(PendiqPacket.classify(ScriptedPendiq.errorReply(counter: 9, code: 3), timeZone: zone, at: date), .error(3))
        XCTAssertEqual(PendiqPacket.classify(ScriptedPendiq.progressReply(counter: 9), timeZone: zone, at: date), .progress)
        XCTAssertEqual(PendiqPacket.classify([1, 2, 3], timeZone: zone, at: date), .error(1))
    }

    func testPendiqNamesAreRecognised() {
        for name in ["Pendiq2", "PENDIQ2", "pendiq2", "0A1B2C3D", "12345678"] { XCTAssertTrue(PendiqProtocol.isPendiqName(name), name) }
        for name in ["InPen", "0a1b2c3d", "0A1B2C3", "0A1B2C3DE", "", "Pendiq"] { XCTAssertFalse(PendiqProtocol.isPendiqName(name), name) }
        XCTAssertFalse(PendiqProtocol.isPendiqName(nil))
        XCTAssertEqual(PendiqProtocol.service.uuidString, "0783B03E-8535-B5A0-7140-A304D2495CB7")
    }

    // MARK: Pendiq conversations

    private func pendiqSession(cursor: Int64 = 1_799_900_000, pin: String = "0000", dose: Double? = nil, counter: @escaping () -> Int16)
        -> PendiqSession {
        PendiqSession(cursor: cursor, pin: pin, timeZone: TimeZone(secondsFromGMT: 7200) ?? .current, doseToPrepare: dose, nextCounter: counter)
    }

    private func counterSource() -> () -> Int16 {
        var counter: Int16 = 0
        return {
            counter += 1
            return counter
        }
    }

    func testPendiqReadsTheLogNewestFirstUntilADoseItAlreadyHas() {
        let pen = ScriptedPendiq()
        pen.log = [(nowSeconds - 3600, 4.5), (nowSeconds - 7200, 2.0), (1_799_890_000, 3.0), (1_799_880_000, 1.0)]
        var session = pendiqSession(counter: counterSource())
        pen.run(&session, now: Date(timeIntervalSince1970: TimeInterval(nowSeconds)))
        XCTAssertEqual(session.outcome, .completed)
        // Status, the clock (the zone's standard offset), then one request per record until the known one.
        XCTAssertEqual(pen.requests.map { $0[8] }, [12, 14, 15, 15, 15])
        XCTAssertEqual(BluetoothPenBytes.u32LE(pen.requests[1], 9), nowSeconds + 7200)
        XCTAssertEqual(pen.requests[1][13], 0)
        XCTAssertEqual(pen.requests.map { BluetoothPenBytes.u16LE($0, 4) }, [1, 2, 3, 4, 5])
        let summary = session.summary()
        XCTAssertEqual(summary.doses.map(\.tenths), [20, 45])
        XCTAssertEqual(summary.doses.map(\.timestampSeconds), [nowSeconds - 7200, nowSeconds - 3600])
        XCTAssertEqual(summary.readCursor, nowSeconds - 3600)
        XCTAssertTrue(summary.complete)
        XCTAssertFalse(summary.dosePrepared)
        XCTAssertEqual(summary.remainingUnits, 123.25)
    }

    func testPendiqDoesNotTakeDosesOlderThanTwoDays() {
        let pen = ScriptedPendiq()
        pen.log = [(nowSeconds - 3600, 4.5), (nowSeconds - 200_000, 2.0)]
        var session = pendiqSession(cursor: 0, counter: counterSource())
        pen.run(&session, now: Date(timeIntervalSince1970: TimeInterval(nowSeconds)))
        XCTAssertEqual(session.outcome, .completed)
        XCTAssertEqual(session.summary().doses.map(\.tenths), [45])
        XCTAssertEqual(pen.requests.count, 4)
    }

    func testPendiqWithAnotherPinIsNotRead() {
        let pen = ScriptedPendiq()
        pen.pin = "1234"
        pen.log = [(nowSeconds - 3600, 4.5)]
        var session = pendiqSession(counter: counterSource())
        pen.run(&session, now: Date(timeIntervalSince1970: TimeInterval(nowSeconds)))
        XCTAssertEqual(session.outcome, .pinMismatch)
        XCTAssertEqual(pen.requests.map { $0[8] }, [12])
        XCTAssertTrue(session.summary().doses.isEmpty)
    }

    func testPendiqDialsADoseBeforeTheClockIsSet() {
        let pen = ScriptedPendiq()
        var session = pendiqSession(dose: 3.0, counter: counterSource())
        pen.run(&session, now: Date(timeIntervalSince1970: TimeInterval(nowSeconds)))
        XCTAssertEqual(session.outcome, .completed)
        XCTAssertEqual(pen.requests.map { $0[8] }, [12, 5, 14, 15])
        XCTAssertEqual(BluetoothPenBytes.u16LE(pen.requests[1], 10), 300)
        XCTAssertTrue(session.summary().dosePrepared)
    }

    func testPendiqSendsARequestAgainWithANewCounterAndThenGivesUp() {
        let pen = ScriptedPendiq()
        pen.answersBeforeSilence = 0
        var session = pendiqSession(counter: counterSource())
        pen.run(&session, now: Date(timeIntervalSince1970: TimeInterval(nowSeconds)))
        XCTAssertNil(session.outcome)
        var counters: [Int] = [BluetoothPenBytes.u16LE(pen.requests.first ?? [], 4)]
        XCTAssertTrue(pen.requests.isEmpty == false)
        for _ in 0..<3 {
            let commands = session.replyTimedOut()
            guard case .send(let fragments, let wakeUp)? = commands.first else { return XCTFail("the request is sent again") }
            XCTAssertFalse(wakeUp)
            var stream = PendiqPacketStream()
            let packets = fragments.flatMap { stream.add($0) }
            counters.append(BluetoothPenBytes.u16LE(packets.first ?? [], 4))
        }
        XCTAssertEqual(counters, [1, 2, 3, 4])
        XCTAssertTrue(session.replyTimedOut().isEmpty)
        XCTAssertEqual(session.outcome, .failed)
    }

    func testPendiqAnswersWithAnErrorAreRetriedWithAFreshCounter() {
        let pen = ScriptedPendiq()
        pen.errorsToSend = 1
        pen.log = [(nowSeconds - 3600, 4.5)]
        var session = pendiqSession(counter: counterSource())
        pen.run(&session, now: Date(timeIntervalSince1970: TimeInterval(nowSeconds)))
        XCTAssertEqual(session.outcome, .completed)
        XCTAssertEqual(pen.requests.map { $0[8] }, [12, 12, 14, 15, 15])
        XCTAssertEqual(pen.requests.map { BluetoothPenBytes.u16LE($0, 4) }, [1, 2, 3, 4, 5])
        XCTAssertEqual(session.summary().doses.map(\.tenths), [45])
    }

    func testPendiqThatGoesQuietMidLogKeepsWhatItSaidButNotTheCursor() {
        let pen = ScriptedPendiq()
        pen.log = [(nowSeconds - 3600, 4.5), (nowSeconds - 7200, 2.0)]
        pen.answersBeforeSilence = 3
        var session = pendiqSession(counter: counterSource())
        pen.run(&session, now: Date(timeIntervalSince1970: TimeInterval(nowSeconds)))
        XCTAssertNil(session.outcome)
        _ = session.ended()
        XCTAssertEqual(session.outcome, .partial)
        let summary = session.summary()
        XCTAssertEqual(summary.doses.map(\.tenths), [45])
        // Older doses may be missing, so the next read starts where this one did.
        XCTAssertEqual(summary.readCursor, 1_799_900_000)
        XCTAssertFalse(summary.complete)
    }

    func testPendiqWakesASleepingPenOnlyUntilItHasSpoken() {
        var session = pendiqSession(counter: counterSource())
        XCTAssertEqual(session.start(), [.subscribe(PendiqProtocol.incoming)])
        guard case .send(_, let first)? = session.didSubscribe(ok: true).first else { return XCTFail("the status request") }
        XCTAssertTrue(first)
        XCTAssertTrue(session.didSubscribe(ok: true).isEmpty)
        var refused = pendiqSession(counter: counterSource())
        _ = refused.start()
        XCTAssertTrue(refused.didSubscribe(ok: false).isEmpty)
        XCTAssertEqual(refused.outcome, .failed)
    }

    // MARK: Delivery

    private func read(_ doses: [PenDose], cursor: Int64, reset: Bool = false, complete: Bool = true) -> BluetoothPenRead {
        BluetoothPenRead(doses: doses, readCursor: cursor, counterReset: reset, complete: complete, battery: 80, remainingUnits: nil)
    }

    private func bluetoothPen(_ kind: BluetoothPenKind = .inPen) -> InsulinPen {
        var pen = InsulinPen(serial: kind.rawValue + ":TEST", insulin: InsulinProfile.aspart.rawValue, addedAt: Date(timeIntervalSince1970: 0))
        pen.kind = kind
        pen.name = "Test pen"
        return pen
    }

    func testTheInboxKeepsEveryDoseOnceAndMovesTheReadCursor() {
        var pen = bluetoothPen()
        pen.cursor = 10
        let now = Date(timeIntervalSince1970: TimeInterval(nowSeconds))
        pen = BluetoothPenInbox.apply(read([dose(9, 1, at: 100), dose(11, 3, at: 200), dose(12, 2, at: 300)], cursor: 12), to: pen, now: now)
        XCTAssertEqual(pen.pending?.map(\.relativeSeconds), [11, 12])
        XCTAssertEqual(pen.readCursor, 12)
        XCTAssertEqual(pen.battery, 80)
        XCTAssertEqual(pen.lastScanAt, now)
        pen = BluetoothPenInbox.apply(read([dose(12, 2, at: 300), dose(13, 4, at: 400)], cursor: 13), to: pen, now: now)
        XCTAssertEqual(pen.pending?.map(\.relativeSeconds), [11, 12, 13])
        // A pen whose counter was reset starts over: what waited belongs to the old counter.
        pen = BluetoothPenInbox.apply(read([dose(1, 5, at: 500)], cursor: 1, reset: true), to: pen, now: now)
        XCTAssertEqual(pen.cursor, 0)
        XCTAssertEqual(pen.pending?.map(\.relativeSeconds), [1])
        XCTAssertEqual(pen.readCursor, 1)
    }

    func testOnlyAnInPenHasAirShotsMarked() {
        var settings = InPenPrimeSettings()
        settings.detect = true
        let doses = [dose(1, 2.0, at: nowSeconds - 3000), dose(2, 4.0, at: nowSeconds - 2950)]
        var inPen = bluetoothPen(.inPen)
        inPen.pending = doses
        XCTAssertEqual(BluetoothPenInbox.ready(inPen, primeSettings: settings, nowSeconds: nowSeconds).doses.map(\.priming), [true, false])
        var pendiq = bluetoothPen(.pendiq)
        pendiq.pending = doses
        XCTAssertEqual(BluetoothPenInbox.ready(pendiq, primeSettings: settings, nowSeconds: nowSeconds).doses.map(\.priming), [false, false])
        // What the person already reviewed is not offered again.
        pendiq.cursor = 1
        XCTAssertEqual(BluetoothPenInbox.ready(pendiq, primeSettings: settings, nowSeconds: nowSeconds).doses.map(\.relativeSeconds), [2])
    }

    @MainActor
    func testDosesAreAddedToTheTreatmentsOnceAndNoLongerWait() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "BluetoothPenDeliveryTests"))
        defaults.removePersistentDomain(forName: "BluetoothPenDeliveryTests")
        let coreDataManager = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
        var pen = bluetoothPen()
        pen.pending = [dose(11, 3.0, at: nowSeconds - 7200), dose(12, 2.0, at: nowSeconds - 3600)]
        pen.cursor = 10
        InsulinPenStore.save(pen, defaults: defaults)
        let now = Date(timeIntervalSince1970: TimeInterval(nowSeconds))

        // With adding off the doses wait for the review.
        defaults.set(false, forKey: BluetoothPenSettings.autoAddKey)
        XCTAssertEqual(BluetoothPenInbox.process(pen, coreDataManager: coreDataManager, defaults: defaults, now: now),
                       BluetoothPenInbox.Delivery(added: 0, waiting: 2))
        XCTAssertEqual(InsulinPenStore.pen(serial: pen.serial, defaults: defaults)?.pending?.count, 2)

        defaults.set(true, forKey: BluetoothPenSettings.autoAddKey)
        XCTAssertEqual(BluetoothPenInbox.process(pen, coreDataManager: coreDataManager, defaults: defaults, now: now),
                       BluetoothPenInbox.Delivery(added: 2, waiting: 0))
        let stored = try XCTUnwrap(InsulinPenStore.pen(serial: pen.serial, defaults: defaults))
        XCTAssertEqual(stored.cursor, 12)
        XCTAssertNil(stored.pending)
        XCTAssertEqual(stored.importedCount, 2)
        let treatments = (try? coreDataManager.mainManagedObjectContext.fetch(TreatmentEntry.fetchRequest())) ?? []
        XCTAssertEqual(treatments.map(\.value).sorted(), [2.0, 3.0])
        XCTAssertEqual(Set(treatments.map(\.enteredBy)), [InsulinPenImport.enteredBy])
        // Nothing left to add the second time.
        XCTAssertEqual(BluetoothPenInbox.process(stored, coreDataManager: coreDataManager, defaults: defaults, now: now),
                       BluetoothPenInbox.Delivery(added: 0, waiting: 0))
        defaults.removePersistentDomain(forName: "BluetoothPenDeliveryTests")
    }

    // MARK: Records and settings

    func testABluetoothPenRoundTripsAndAnOldRecordStillLoads() throws {
        var pen = bluetoothPen(.pendiq)
        pen.peripheral = UUID(uuidString: "11111111-2222-3333-4444-555555555555")
        pen.advertisementFlags = flagBytes
        pen.readCursor = 1_799_996_400
        pen.pending = [dose(1_799_996_400, 4.5, at: 1_799_996_400)]
        pen.battery = 70
        pen.remainingUnits = 123.25
        let decoded = try JSONDecoder().decode(InsulinPen.self, from: JSONEncoder().encode(pen))
        XCTAssertEqual(decoded, pen)
        XCTAssertEqual(decoded.displayName, "Test pen")
        // A pen stored before Bluetooth pens existed has none of the new keys.
        let old = try JSONDecoder().decode(InsulinPen.self, from: Data(#"{"serial":"ABC123XY","addedAt":0,"cursor":5,"importedCount":2}"#.utf8))
        XCTAssertNil(old.kind)
        XCTAssertNil(old.pending)
        XCTAssertEqual(old.displayName, "ABC123XY")
        XCTAssertEqual(old.cursor, 5)
    }

    func testBluetoothPenSettings() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "BluetoothPenSettingsTests"))
        defaults.removePersistentDomain(forName: "BluetoothPenSettingsTests")
        XCTAssertTrue(BluetoothPenSettings.autoAdd(defaults: defaults))
        XCTAssertFalse(BluetoothPenSettings.keepConnecting(defaults: defaults))
        XCTAssertEqual(BluetoothPenSettings.pendiqPin(defaults: defaults), "0000")
        defaults.set("0", forKey: BluetoothPenSettings.pendiqPinKey)
        XCTAssertEqual(BluetoothPenSettings.pendiqPin(defaults: defaults), "0000")
        defaults.set("4711", forKey: BluetoothPenSettings.pendiqPinKey)
        XCTAssertEqual(BluetoothPenSettings.pendiqPin(defaults: defaults), "4711")
        XCTAssertEqual(BluetoothPenSettings.nextPendiqCounter(defaults: defaults), 1)
        XCTAssertEqual(BluetoothPenSettings.nextPendiqCounter(defaults: defaults), 2)
        XCTAssertEqual(BluetoothPenSettings.pendiqDoseUnits(defaults: defaults), 1.0)
        defaults.set(2.5, forKey: BluetoothPenSettings.pendiqDoseUnitsKey)
        XCTAssertEqual(BluetoothPenSettings.pendiqDoseUnits(defaults: defaults), 2.5)
        // The InPen defaults are xDrip+'s.
        var prime = InPenPrimeSettings.current(defaults: defaults)
        XCTAssertEqual([prime.units, Double(prime.gapSeconds)], [2.0, 120])
        XCTAssertFalse(prime.detect)
        XCTAssertTrue(prime.orphanIsPrime)
        defaults.set(true, forKey: BluetoothPenSettings.detectPrimingKey)
        defaults.set(1.5, forKey: BluetoothPenSettings.primeUnitsKey)
        defaults.set(3.0, forKey: BluetoothPenSettings.primeMinutesKey)
        defaults.set(false, forKey: BluetoothPenSettings.orphanPrimesKey)
        prime = InPenPrimeSettings.current(defaults: defaults)
        XCTAssertEqual([prime.units, Double(prime.gapSeconds)], [1.5, 180])
        XCTAssertTrue(prime.detect)
        XCTAssertFalse(prime.orphanIsPrime)
        defaults.removePersistentDomain(forName: "BluetoothPenSettingsTests")
    }
}

// MARK: - Insulin pen manual merge

/// The cases of JugglucoNG `PenManualMergeTests`, against the Swift `PenManualMergePlanner`.
final class PenManualMergeTests: XCTestCase {
    private let anchor: Int64 = 1_700_000_000

    private func dose(_ relative: Int64, _ units: Double, atMinute: Int64, priming: Bool = false) -> PenDose {
        PenDose(relativeSeconds: relative, timestampSeconds: anchor + atMinute * 60, tenths: Int((units * 10).rounded()), flags: 0, priming: priming)
    }

    private func entry(_ id: Int, _ units: Double, atMinute: Int64, insulin: InsulinProfile? = .aspart) -> ManualInsulinEntry {
        ManualInsulinEntry(id: id, timestampSeconds: anchor + atMinute * 60, units: units, insulin: insulin)
    }

    private func plan(_ doses: [PenDose], _ entries: [ManualInsulinEntry], penInsulin: InsulinProfile? = .aspart) -> PenManualMergePlanner.Plan {
        PenManualMergePlanner.plan(doses: doses, entries: entries, penInsulin: penInsulin)
    }

    func testADoseWrittenDownBeforeInjectingBecomesTheSameEntry() {
        let result = plan([dose(3600, 4, atMinute: 10)], [entry(42, 4, atMinute: 8)])
        XCTAssertEqual(result.merges, [PenManualMerge(entryID: 42, doseRelativeSeconds: 3600, timestampSeconds: anchor + 600)])
        XCTAssertNil(result.alignmentBreak)
    }

    func testThreeInARowMergeInOrderAndAirShotsDoNotShiftIt() {
        let result = plan([dose(100, 6, atMinute: 0), dose(150, 1, atMinute: 299, priming: true), dose(200, 4, atMinute: 300),
                           dose(300, 8, atMinute: 700)],
                          [entry(1, 6, atMinute: -2), entry(2, 4, atMinute: 297), entry(3, 8, atMinute: 695)])
        XCTAssertNil(result.alignmentBreak)
        XCTAssertEqual(result.merges.map(\.entryID), [1, 2, 3])
        XCTAssertEqual(result.merges.map(\.doseRelativeSeconds), [100, 200, 300])
    }

    func testAnEntryWithoutADoseStopsTheWalkAndTheRestPairsByTimeAndAmount() {
        let result = plan([dose(200, 4, atMinute: 300), dose(300, 8, atMinute: 700)],
                          [entry(1, 6, atMinute: 299), entry(2, 4, atMinute: 302), entry(3, 8, atMinute: 699)])
        XCTAssertEqual(result.alignmentBreak, 0)
        XCTAssertEqual(result.merges.map(\.entryID).sorted(), [2, 3])
        XCTAssertEqual(result.merges.map(\.doseRelativeSeconds).sorted(), [200, 300])
    }

    func testDisagreeingAmountsDistanceAnotherInsulinOrAnUnknownPenMergeNothing() {
        XCTAssertTrue(plan([dose(200, 4.5, atMinute: 300)], [entry(2, 4, atMinute: 298)]).merges.isEmpty)
        XCTAssertTrue(plan([dose(100, 4, atMinute: 0)], [entry(1, 4, atMinute: 20)]).merges.isEmpty)
        XCTAssertTrue(plan([dose(100, 4, atMinute: 0)], [entry(1, 4, atMinute: 1, insulin: .glargineU100)]).merges.isEmpty)
        XCTAssertTrue(plan([dose(100, 4, atMinute: 0)], [entry(1, 4, atMinute: 1)], penInsulin: nil).merges.isEmpty)
    }
}


// MARK: - Trend engine (JugglucoNG TrendEngine, CausalGlucoseFilter, TrendWindows)

/// Every expected number in this class was printed by JugglucoNG's own Kotlin (`TrendEngine.kt`,
/// `CausalGlucoseFilter.kt`, `TrendWindows.kt`, copied unchanged and run on the JVM) over the series
/// built below. The series use values that are exact in `Float`, so the Kotlin and Swift inputs are the
/// same numbers; velocities are compared to 1e-5, filter estimates to 1e-9.
final class TrendEngineTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    private func point(_ minute: Double, _ value: Double) -> TrendEngine.Point {
        TrendEngine.Point(date: t0.addingTimeInterval(minute * 60), mgDl: value)
    }

    private func series(_ minutes: [Double], _ values: [Double]) -> [TrendEngine.Point] {
        zip(minutes, values).map { TrendEngine.Point(date: t0.addingTimeInterval($0 * 60), mgDl: $1) }
    }

    private func everyMinute(_ count: Int, _ value: (Int) -> Double) -> [TrendEngine.Point] {
        (0..<count).map { point(Double($0), value($0)) }
    }

    private func jitter(_ i: Int) -> Double { 120.0 - 0.5 * Double(i) + Double((i * 7) % 5 - 2) * 1.5 }

    /// 100 + (i % 11) * 3 - (i % 7) * 2 + i / 3, integer arithmetic as in the Kotlin that produced the vectors.
    private func pattern(_ i: Int) -> Double {
        let value: Int = (i % 11) * 3 - (i % 7) * 2 + i / 3
        return 100.0 + Double(value)
    }

    private func assertTrend(_ points: [TrendEngine.Point], _ state: TrendEngine.TrendState, _ velocity: Float,
                             file: StaticString = #filePath, line: UInt = #line) {
        let result = TrendEngine.calculateTrend(history: points)
        XCTAssertEqual(result.state, state, file: file, line: line)
        XCTAssertEqual(result.velocity, velocity, accuracy: 1e-5, file: file, line: line)
        XCTAssertEqual(result.confidence, 1, file: file, line: line)
        XCTAssertEqual(result.acceleration, 0, file: file, line: line)
    }

    // MARK: Velocity

    func testSteadyFallReadsItsRate() {
        assertTrend(everyMinute(20) { 150.0 - 0.75 * Double($0) }, .fortyFiveDown, -0.75)
    }

    func testTurnOffAPlateauIsFollowed() {
        // 20 flat minutes, then +3 mg/dL per minute for ten: the weighting keeps most of the turn.
        assertTrend(everyMinute(30) { $0 < 20 ? 100.0 : 100.0 + 3.0 * Double($0 - 19) }, .doubleUp, 2.9441721)
    }

    func testJitterReadsAsFlatAndOrderDoesNotMatter() {
        let ascending = everyMinute(30) { jitter($0) }
        assertTrend(ascending, .flat, -0.36880907)
        assertTrend(Array(ascending.reversed()), .flat, -0.36880907)
    }

    func testFiveMinuteSensorUsesTwentyMinutes() {
        let values = [100.0, 102, 106, 112, 120, 130, 142, 156, 172, 190, 210]
        assertTrend(series((0...10).map { Double($0) * 5 }, values), .doubleUp, 3.4560812)
    }

    func testAJumpFasterThanTwentyPerMinuteEndsTheWindow() {
        // 100 for twelve minutes, +80 in one, then +1 per minute: only the segment after the jump counts.
        assertTrend(everyMinute(25) { $0 < 12 ? 100.0 : 180.0 + Double($0 - 12) }, .fortyFiveUp, 1.0)
    }

    func testValuesThatAreNotReadingsAreDroppedBeforeMeasuring() {
        let values = (0..<20).map { i -> Double in
            switch i {
            case 4: return 700
            case 8, 9: return 0
            default: return 110.0 + Double(i)
            }
        }
        assertTrend(series((0..<20).map { Double($0) }, values), .fortyFiveUp, 1.0)
    }

    func testTooFewReadingsGiveNoTrend() {
        let single = TrendEngine.calculateTrend(history: [point(0, 100)])
        XCTAssertEqual(single, TrendEngine.TrendResult.noTrend)
        XCTAssertEqual(single.state, .flat)
        XCTAssertEqual(single.confidence, 0)
        XCTAssertEqual(TrendEngine.calculateTrend(history: []), TrendEngine.TrendResult.noTrend)
        // All but one dropped as not a value.
        XCTAssertEqual(TrendEngine.calculateTrend(history: [point(0, 100), point(1, 0), point(2, 800)]), TrendEngine.TrendResult.noTrend)
        assertTrend([point(0, 100), point(1, 101)], .fortyFiveUp, 1.0)
    }

    func testSlowAndMixedCadences() {
        // 15-minute readings: the window is capped at 25 minutes, so two readings carry it.
        assertTrend(series([0, 15, 30, 45, 60], [100, 110, 125, 145, 170]), .singleUp, 1.6666666)
        // 15-minute history followed by one reading a minute: the median interval is one minute.
        let minutes = [0.0, 15, 30, 45] + (46...60).map { Double($0) }
        assertTrend(series(minutes, minutes.map { 100.0 + 0.75 * $0 }), .fortyFiveUp, 0.75)
    }

    // MARK: Arrow thresholds

    func testArrowThresholds() {
        let expected: [(Float, TrendEngine.TrendState)] = [
            (-2.5, .doubleDown), (-2.0, .doubleDown), (-1.9, .singleDown), (-1.0, .singleDown),
            (-0.75, .fortyFiveDown), (-0.5, .fortyFiveDown), (-0.25, .flat), (0, .flat), (0.25, .flat),
            (0.5, .flat), (0.75, .fortyFiveUp), (1.0, .fortyFiveUp), (1.5, .singleUp), (2.0, .singleUp),
            (2.5, .doubleUp)
        ]
        for (velocity, state) in expected {
            XCTAssertEqual(TrendEngine.state(forVelocity: velocity), state, "velocity \(velocity)")
        }
    }

    // MARK: Cadence and window

    func testWindowScalesWithTheCadenceAndIsClamped() {
        // cadence in minutes, then the window in milliseconds (Kotlin: 20 min * cbrt(cadence / 5), 8...25 min).
        let expected: [(Double, Int64)] = [
            (0.5, 556_990), (1, 701_764), (2, 884_167), (5, 1_200_000), (10, 1_500_000), (15, 1_500_000), (30, 1_500_000)
        ]
        for (cadence, windowMs) in expected {
            let newestFirst = (0..<20).map { point(-Double($0) * cadence, 100) }
            XCTAssertEqual(TrendEngine.cadenceMinutes(newestFirst: newestFirst), cadence, accuracy: 1e-9)
            XCTAssertEqual(Double(TrendEngine.trendWindowMillis(newestFirst: newestFirst)), Double(windowMs), accuracy: 1, "cadence \(cadence)")
        }
    }

    func testOneDisconnectDoesNotStretchTheWindow() {
        // Five readings a minute apart, a 21 minute hole, then more readings a minute apart.
        let newestFirst = (0..<30).map { point(-Double($0 < 5 ? $0 : $0 + 20), 100) }
        XCTAssertEqual(TrendEngine.cadenceMinutes(newestFirst: newestFirst), 1, accuracy: 1e-9)
        XCTAssertEqual(Double(TrendEngine.trendWindowMillis(newestFirst: newestFirst)), 701_764, accuracy: 1)
        XCTAssertEqual(TrendEngine.cadenceMinutes(newestFirst: []), 5, accuracy: 1e-9)
    }

    func testRecencyWeightedSlopeOverTheUsableReadings() throws {
        let values = [30.0, 27, 24, 27, 24, 21, 24, 21, 18, 21, 18, 15]
        let newestFirst = values.enumerated().map { point(-Double($0.offset), $0.element) }
        XCTAssertEqual(try XCTUnwrap(TrendEngine.recencyWeightedSlope(newestFirst: newestFirst)), 1.1433672, accuracy: 1e-5)
        XCTAssertEqual(try XCTUnwrap(TrendEngine.recencyWeightedSlope(newestFirst: newestFirst, usableCount: 5)), 1.3337764, accuracy: 1e-5)
        XCTAssertNil(TrendEngine.recencyWeightedSlope(newestFirst: newestFirst, usableCount: 1))
        XCTAssertNil(TrendEngine.recencyWeightedSlope(newestFirst: newestFirst, usableCount: 0))
        XCTAssertNil(TrendEngine.recencyWeightedSlope(newestFirst: []))
        XCTAssertNil(TrendEngine.recencyWeightedSlope(newestFirst: [point(0, .nan), point(-1, 100)]))
    }

    // MARK: Rows of a list (TrendWindows)

    private let jitterVelocities: [Float] = [
        0.0, 2.5, 2.5, -0.05919641, 0.11884706, -0.78232205, -0.5747263, -0.12466263, -0.45307648, -0.32747543,
        -0.64570034, -0.57295555, -0.3650081, -0.5334994, -0.36880907, -0.65972793, -0.57295555, -0.3650081,
        -0.5334994, -0.36880907, -0.65972793, -0.57295555, -0.3650081, -0.5334994, -0.36880907, -0.65972793,
        -0.57295555, -0.3650081, -0.5334994, -0.36880907
    ]

    func testSweepMatchesJugglucoVelocitiesAndTheObviousPerRowWindow() throws {
        let history = everyMinute(30) { jitter($0) }
        for windowMs in [TrendEngine.defaultWindowMs, TrendEngine.supplyWindowMs] {
            let trends = TrendEngine.trends(historyAscending: history, rows: history, windowMs: windowMs)
            XCTAssertEqual(trends.count, history.count)
            for (index, row) in history.enumerated() {
                let trend = trends[row.millis]
                XCTAssertEqual(try XCTUnwrap(trend).velocity, jitterVelocities[index], accuracy: 1e-5, "row \(index)")
                // The straightforward implementation: filter the history to the window ending at the row.
                let window = history.filter { $0.millis >= row.millis - windowMs && $0.millis <= row.millis }
                let naive = window.count >= 2 ? TrendEngine.calculateTrend(history: window) : TrendEngine.TrendResult.noTrend
                XCTAssertEqual(trend, naive, "row \(index)")
            }
        }
        XCTAssertTrue(TrendEngine.trends(historyAscending: [], rows: history).isEmpty)
        XCTAssertTrue(TrendEngine.trends(historyAscending: history, rows: []).isEmpty)
    }

    // MARK: Causal filter

    private func minutes(_ count: Int, step: Int64 = 1) -> [Int64] { (0..<count).map { Int64($0) * step * 60_000 } }

    private func estimate(_ times: [Int64], _ values: [Double], at: Int? = nil) -> CausalGlucoseFilter.Estimate? {
        CausalGlucoseFilter.estimateAt(timesMs: times, mgDl: values, at: at ?? times.count - 1)
    }

    private func assertEstimate(_ times: [Int64], _ values: [Double], at: Int? = nil, _ mgDl: Double, _ rate: Double,
                                file: StaticString = #filePath, line: UInt = #line) {
        guard let result = estimate(times, values, at: at) else { return XCTFail("no estimate", file: file, line: line) }
        XCTAssertEqual(result.mgDl, mgDl, accuracy: 1e-9, file: file, line: line)
        XCTAssertEqual(result.rateMgDlPerMin, rate, accuracy: 1e-9, file: file, line: line)
    }

    func testFilterEstimatesMatchJugglucoKotlin() {
        assertEstimate(minutes(30), [Double](repeating: 120, count: 30), 120.0, 0.0)
        assertEstimate(minutes(40), (0..<40).map { 100.0 + Double($0) }, 138.47003982330656, 0.80816291055923)
        let sawtooth = (0..<40).map { 100.0 + Double($0 % 7) * 3 }
        assertEstimate(minutes(40), sawtooth, at: 25, 108.48980763684162, -0.03636826762231937)
        assertEstimate(minutes(40), sawtooth, 108.48722333309638, -0.01352237556166025)
        var spike = [Double](repeating: 100, count: 31)
        spike[29] = 160
        assertEstimate(minutes(31), spike, at: 29, 102.28472711918177, 0.31519718089996746)
        assertEstimate(minutes(31), spike, at: 30, 101.76942044284391, 0.19421163047772638)
        let fall: [Double] = (0..<50).map { (index: Int) -> Double in
            if index < 20 { return 120.0 }
            let steps: Double = Double(index - 20 + 1)
            return 120.0 - steps * 2.0
        }
        assertEstimate(minutes(50), fall, 61.00253250075449, -1.62488858134874)
        let patternValues = (0..<90).map { pattern($0) }
        assertEstimate(minutes(90), patternValues, 137.99827242308785, -0.1025112963091791)
        assertEstimate(minutes(90), patternValues, at: 70, 127.14538814051082, -0.3792280233607436)
        let step = (0..<23).map { $0 < 20 ? 100.0 : 300.0 }
        assertEstimate(minutes(23), step, at: 20, 104.4373445286226, 0.6108193996261302)
        assertEstimate(minutes(23), step, at: 21, 110.69667939122355, 1.3410569517153559)
        assertEstimate(minutes(23), step, at: 22, 118.97232262646263, 2.169828416584016)
        // The two series are built term by term (one-line closures are too slow for the type checker);
        // the operations and their order are those of the Kotlin test.
        let waveRamp: [Double] = (0..<40).map { (index: Int) -> Double in
            let wave: Double = Double(index % 5) * 4
            var value: Double = 90.0
            value = value + wave
            value = value + Double(index)
            return value
        }
        assertEstimate(minutes(40, step: 2), waveRamp, 140.31178404406745, 0.837016430032155)
        let sagging: [Double] = (0..<24).map { (index: Int) -> Double in
            let drop: Double = Double(index) * 2
            let wave: Double = Double(index % 3) * 3
            var value: Double = 140.0
            value = value - drop
            value = value + wave
            return value
        }
        assertEstimate(minutes(24, step: 5), sagging, 98.95312838647905, -0.12058387613102628)
        assertEstimate(minutes(1), [95], 95.0, 0.0)
        // A repeated timestamp keeps the first sample.
        assertEstimate([0, 60_000, 60_000, 120_000], [100, 110, 150, 120], 112.40897304625574, 2.2529394754126604)
    }

    func testAHoleRestartsTheFilterAtTheFirstSampleAfterIt() {
        // Twenty readings, then one 30 minutes after the last: not bridged by prediction.
        var times: [Int64] = minutes(20)
        times.append(Int64(49) * 60_000)
        var values: [Double] = [Double](repeating: 100, count: 20)
        values.append(200)
        assertEstimate(times, values, 200.0, 0.0)
    }

    func testInvalidSamplesAreSkippedAndAnInvalidTargetHasNoEstimate() {
        var values = [Double](repeating: 110, count: 10)
        values[5] = 0
        values[6] = .nan
        assertEstimate(minutes(10), values, 110.0, 0.0)
        XCTAssertNil(estimate(minutes(10), values, at: 5))
        XCTAssertNil(estimate(minutes(10), values, at: 6))
        XCTAssertNil(CausalGlucoseFilter.estimateAt(timesMs: minutes(3), mgDl: [100, 100, 100], at: 3))
        XCTAssertNil(CausalGlucoseFilter.estimateAt(timesMs: minutes(3), mgDl: [100, 100, 100], at: -1))
    }

    func testFilterOnlyReadsThePastAndOnlyTheLastHour() {
        let values = (0..<40).map { 100.0 + Double($0 % 7) * 3 }
        let full = estimate(minutes(40), values, at: 25)
        let truncated = estimate(Array(minutes(40).prefix(26)), Array(values.prefix(26)), at: 25)
        XCTAssertEqual(full, truncated)

        // Two hours of one-minute samples; the first 50 minutes are far outside the one hour window.
        let a = (0..<120).map { 100.0 + Double($0 % 5) * 2 }
        var b = a
        for i in 0..<50 { b[i] = 300 }
        XCTAssertEqual(estimate(minutes(120), a)?.mgDl, estimate(minutes(120), b)?.mgDl)
    }

    func testALoneSpikeBarelyMovesTheEstimateAndASustainedFallIsFollowed() throws {
        var spike = [Double](repeating: 100, count: 31)
        spike[29] = 160
        XCTAssertLessThan(try XCTUnwrap(estimate(minutes(31), spike, at: 29)).mgDl, 110)
        XCTAssertEqual(try XCTUnwrap(estimate(minutes(31), spike, at: 30)).mgDl, 100, accuracy: 5)
        let fall: [Double] = (0..<50).map { (index: Int) -> Double in
            if index < 20 { return 120.0 }
            let steps: Double = Double(index - 20 + 1)
            return 120.0 - steps * 2.0
        }
        let end = try XCTUnwrap(estimate(minutes(50), fall))
        XCTAssertEqual(end.mgDl, 60, accuracy: 5)
        XCTAssertLessThan(end.rateMgDlPerMin, -1.5)
    }

    func testFilteredLane() {
        // Kotlin filterLane over 100 + (i % 6) * 4, as Float.
        let expected: [Double] = [
            100.0, 102.15498, 104.96359, 108.58898, 112.73241, 117.056, 111.86582, 109.54127, 109.22421, 110.29133,
            112.32293, 115.04115, 111.27608, 109.3558, 108.90724, 109.64733, 111.351074, 113.83198, 110.51318,
            108.75807, 108.36437, 109.13311, 110.87297, 113.404945, 110.18119, 108.494225, 108.1566, 108.97392,
            110.75567, 113.322754, 110.12844, 108.464745, 108.14481, 108.97498, 110.76558, 113.33835, 110.14824,
            108.48639, 108.16663, 108.99587, 110.784836, 113.35557, 110.16335, 108.49929, 108.17736, 109.004555,
            110.79168, 113.3608, 110.167206, 108.50198, 108.17911, 109.005554, 110.7921, 113.360794, 110.16689,
            108.50147, 108.178474, 109.00487, 110.791405, 113.36012
        ]
        let values = (0..<60).map { 100.0 + Double($0 % 6) * 4 }
        let lane = CausalGlucoseFilter.filterLane(timesMs: minutes(60), mgDl: values)
        XCTAssertEqual(lane.count, expected.count)
        for index in expected.indices { XCTAssertEqual(lane[index], expected[index], accuracy: 1e-4, "index \(index)") }
    }

    func testLaneKeepsAnInvalidPointAndRestartsAtASourceChange() {
        XCTAssertEqual(CausalGlucoseFilter.filterLane(timesMs: minutes(5), mgDl: [100, 100, 0, 100, 100]), [100, 100, 0, 100, 100])
        let values = (0..<12).map { $0 < 6 ? 100.0 : 200.0 }
        let split = CausalGlucoseFilter.filterLane(timesMs: minutes(12), mgDl: values, sameSource: { ($0 < 6) == ($1 < 6) })
        XCTAssertEqual(split, values)
        // Without the source change the second sensor is pulled toward the first one's level.
        XCTAssertLessThan(CausalGlucoseFilter.filterLane(timesMs: minutes(12), mgDl: values)[7], 200)
    }

    // MARK: How the fork applies it

    func testCausalOptionFeedsTheRegressionTheFilteredSeriesOnly() throws {
        // Kotlin: filterLane, then TrendWindows.velocities over the lane with a 25 minute window.
        let composedJitter: [Float] = [
            0.0, 1.3468628, 1.5647378, 0.686523, 0.43108, -0.06794824, -0.26196837, -0.21111794, -0.2955593,
            -0.30936733, -0.41824177, -0.47203255, -0.489281, -0.5265134, -0.49023247, -0.5403697, -0.55202174,
            -0.513599, -0.52412254, -0.482455, -0.52830714, -0.5423961, -0.50146705, -0.51102835, -0.4737711,
            -0.5206305, -0.53692037, -0.49527198, -0.50460374, -0.4685994
        ]
        let readings = (0..<30).map { (date: t0.addingTimeInterval(Double($0) * 60), mgDl: jitter($0)) }
        let causal = ExperimentalTrendEngine.velocities(readings: readings, causalFilter: true)
        let plain = ExperimentalTrendEngine.velocities(readings: readings, causalFilter: false)
        XCTAssertEqual(causal.count, 30)
        XCTAssertNil(causal[0])
        XCTAssertNil(plain[0])
        for index in 1..<30 {
            XCTAssertEqual(try XCTUnwrap(causal[index]), composedJitter[index], accuracy: 1e-4, "causal row \(index)")
            XCTAssertEqual(try XCTUnwrap(plain[index]), jitterVelocities[index], accuracy: 1e-5, "plain row \(index)")
        }

        // 90 readings: the causal window (one hour) and the trend window (25 minutes) both clip.
        let composed90: [Float] = [0.12391342, -0.25407156, -0.49473614, -0.60258377, -0.29723054, 0.22954415, 0.842684, 1.475252, 1.5931967, 1.1373682]
        let long = (0..<90).map { (date: t0.addingTimeInterval(Double($0) * 60), mgDl: pattern($0)) }
        let causalLong = ExperimentalTrendEngine.velocities(readings: long, causalFilter: true)
        for (offset, expected) in composed90.enumerated() {
            XCTAssertEqual(try XCTUnwrap(causalLong[80 + offset]), expected, accuracy: 1e-4, "causal row \(80 + offset)")
        }
        XCTAssertTrue(ExperimentalTrendEngine.velocities(readings: [], causalFilter: true).isEmpty)
    }

    func testAnySensorOfThisPhoneIsAffectedAndItIsOffByDefault() throws {
        for type in CGMTransmitterType.allCases {
            XCTAssertTrue(ExperimentalTrendEngine.appliesTo(isMaster: true, cgmTransmitterType: type), type.rawValue)
            XCTAssertFalse(ExperimentalTrendEngine.appliesTo(isMaster: false, cgmTransmitterType: type), type.rawValue)
        }
        XCTAssertFalse(ExperimentalTrendEngine.appliesTo(isMaster: true, cgmTransmitterType: nil))

        let defaults = try XCTUnwrap(UserDefaults(suiteName: "TrendEngineSettingsTests"))
        defaults.removePersistentDomain(forName: "TrendEngineSettingsTests")
        defaults.cgmTransmitterTypeAsString = CGMTransmitterType.sibionics2.rawValue
        XCTAssertFalse(defaults.experimentalTrendEngine)
        XCTAssertFalse(defaults.experimentalTrendEngineCausalFilter)
        XCTAssertFalse(ExperimentalTrendEngine.isActive(defaults: defaults))
        defaults.experimentalTrendEngine = true
        XCTAssertTrue(ExperimentalTrendEngine.isActive(defaults: defaults))
        defaults.cgmTransmitterTypeAsString = CGMTransmitterType.ottai.rawValue
        XCTAssertTrue(ExperimentalTrendEngine.isActive(defaults: defaults))
        defaults.isMaster = false
        XCTAssertFalse(ExperimentalTrendEngine.isActive(defaults: defaults))
    }
}

/// `ExperimentalTrendEngine.apply` on stored readings: only the slope of visible readings changes.
final class TrendEngineStoredReadingsTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 2_000_000_000)
    private var coreDataManager: CoreDataManager!

    override func setUp() {
        super.setUp()
        coreDataManager = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
    }

    override func tearDown() {
        coreDataManager = nil
        super.tearDown()
    }

    private func reading(minute: Int, value: Double) -> BgReading {
        let bgReading = BgReading(timeStamp: start.addingTimeInterval(Double(minute) * 60), sensor: nil, calibration: nil, rawData: value,
                                  deviceName: nil, nsManagedObjectContext: coreDataManager.mainManagedObjectContext)
        bgReading.calculatedValue = value
        return bgReading
    }

    private func jitter(_ i: Int) -> Double { 120.0 - 0.5 * Double(i) + Double((i * 7) % 5 - 2) * 1.5 }

    func testSlopeOfVisibleReadingsIsTheEnginesAndValuesAreUntouched() {
        // Kotlin TrendWindows.velocities (25 minute window) over the same 15 values.
        let expected: [Double] = [0.0, 2.5, 2.5, -0.05919641, 0.11884706, -0.78232205, -0.5747263, -0.12466263, -0.45307648,
                                  -0.32747543, -0.64570034, -0.57295555, -0.3650081, -0.5334994, -0.36880907]
        let readings = (0..<15).map { reading(minute: $0, value: jitter($0)) }
        // A slope xDrip had calculated before; the first reading has no engine trend and keeps it.
        for bgReading in readings { bgReading.calculatedValueSlope = 0.001; bgReading.hideSlope = true }
        // Minutes the five-minute cadence hides keep their slope but still feed the engine.
        for index in [3, 4, 6] { readings[index].isSuppressedByFiveMinuteCadence = true }

        ExperimentalTrendEngine.apply(to: readings, causalFilter: false)

        for (index, bgReading) in readings.enumerated() {
            XCTAssertEqual(bgReading.calculatedValue, jitter(index), "the value never changes")
            if index == 0 || [3, 4, 6].contains(index) {
                XCTAssertEqual(bgReading.calculatedValueSlope, 0.001, "reading \(index) keeps its slope")
                XCTAssertTrue(bgReading.hideSlope, "reading \(index) keeps its slope")
            } else {
                XCTAssertEqual(bgReading.calculatedValueSlope * 60_000, expected[index], accuracy: 1e-5, "reading \(index)")
                XCTAssertFalse(bgReading.hideSlope, "reading \(index)")
            }
        }
    }

    func testTheArrowKeepsXDripsThresholds() {
        // A turn off a plateau: the engine reads 2.944 mg/dL per minute (JugglucoNG's double arrow), and the
        // stored slope turns that into xDrip's single arrow up (2 < rate <= 3.5).
        let readings = (0..<30).map { reading(minute: $0, value: $0 < 20 ? 100.0 : 100.0 + 3.0 * Double($0 - 19)) }
        ExperimentalTrendEngine.apply(to: readings, causalFilter: false)
        let last = readings[29]
        XCTAssertEqual(last.calculatedValueSlope * 60_000, 2.9441721, accuracy: 1e-5)
        XCTAssertEqual(last.slopeArrow(), "\u{2191}")
        XCTAssertEqual(last.slopeName, "SingleUp")
        XCTAssertEqual(last.finalValue, 100 + 3 * 10)
    }
}

/// Bluetooth meter readings as calibrations (xDrip+ `bluetooth_meter_for_calibrations(_auto)`). The decision table comes from
/// `tools/meter_calibration_reference.py`, an independent Python port of the rules; times are seconds from the measurement.
final class MeterCalibrationTests: XCTestCase {
    private let measured = Date(timeIntervalSince1970: 1_800_000_000)

    private func decision(_ mode: MeterCalibrationMode, mgDl: Double, now: TimeInterval, latest: TimeInterval?, last: TimeInterval?,
                          stable: Bool, quiet: Bool) -> MeterCalibration.Decision {
        let candidate = MeterCalibrationCandidate(date: measured, mgDl: mgDl, meterName: "Test meter")
        let context = MeterCalibration.Context(
            mode: mode,
            now: measured.addingTimeInterval(now),
            latestReadingDate: latest.map { measured.addingTimeInterval($0) },
            lastCalibrationDate: last.map { measured.addingTimeInterval($0) },
            trendIsStable: stable,
            noiseIsAcceptable: quiet
        )
        return MeterCalibration.decide(candidate, in: context)
    }

    func testDecisionTableMatchesThePythonReference() {
        var failures: [String] = []
        func add(_ mode: MeterCalibrationMode, _ mgDl: Double, _ now: TimeInterval, _ latest: TimeInterval?, _ last: TimeInterval?,
                 _ stable: Bool, _ quiet: Bool, _ expected: MeterCalibration.Decision, line: UInt = #line) {
            let actual = decision(mode, mgDl: mgDl, now: now, latest: latest, last: last, stable: stable, quiet: quiet)
            if actual != expected { failures.append("line \(line): expected \(expected), got \(actual)") }
        }
        // off ignores everything
        add(.off, 120, 60, 60, nil, true, true, .discard(.off))
        // ask, a minute old
        add(.ask, 120, 60, 60, nil, true, true, .prompt)
        // ask, exactly at the window
        add(.ask, 120, 1200, 1200, nil, true, true, .prompt)
        // ask, one second past the window
        add(.ask, 120, 1201, 1201, nil, true, true, .discard(.tooLateForLatestReading))
        // ask, calibration made at the same moment
        add(.ask, 120, 60, 60, 0, true, true, .discard(.notNewerThanCalibration))
        // ask, calibration made a second earlier
        add(.ask, 120, 60, 60, -1, true, true, .prompt)
        // ask, meter clock 601 s ahead
        add(.ask, 120, -601, nil, nil, true, true, .discard(.future))
        // ask, meter clock 600 s ahead counts as now
        add(.ask, 120, -600, nil, nil, true, true, .prompt)
        // ask, 12 hours and a second old
        add(.ask, 120, 43201, 43201, nil, true, true, .discard(.tooOld))
        // ask, 39.9 mg/dL
        add(.ask, 39.9, 60, 60, nil, true, true, .discard(.valueOutOfRange))
        // ask, 40 mg/dL
        add(.ask, 40, 60, 60, nil, true, true, .prompt)
        // ask, 400 mg/dL
        add(.ask, 400, 60, 60, nil, true, true, .prompt)
        // ask, 400.1 mg/dL
        add(.ask, 400.1, 60, 60, nil, true, true, .discard(.valueOutOfRange))
        // ask needs no earlier calibration or steady trend
        add(.ask, 120, 600, nil, nil, false, false, .prompt)
        // automatic, no calibration yet
        add(.automatic, 120, 600, 600, nil, true, true, .discard(.noCalibration))
        // automatic, calibration 3599 s before now
        add(.automatic, 120, 600, 600, -2999, true, true, .discard(.recentCalibration))
        // automatic, calibration exactly an hour before now
        add(.automatic, 120, 600, 600, -3000, true, true, .calibrate)
        // automatic, no reading in the last half hour
        add(.automatic, 120, 600, nil, -7200, true, true, .wait)
        // automatic, latest reading 5 s before the window
        add(.automatic, 120, 600, 295, -7200, true, true, .wait)
        // automatic, latest reading at the start of the window
        add(.automatic, 120, 600, 300, -7200, true, true, .calibrate)
        // automatic, latest reading at the target
        add(.automatic, 120, 660, 600, -7200, true, true, .calibrate)
        // automatic, latest reading at the end of the window
        add(.automatic, 120, 900, 900, -7200, true, true, .calibrate)
        // automatic, latest reading a second past the window
        add(.automatic, 120, 901, 901, -7200, true, true, .discard(.missedWindow))
        // automatic, trend not steady
        add(.automatic, 120, 660, 600, -7200, false, true, .wait)
        // automatic, sensor noisy
        add(.automatic, 120, 660, 600, -7200, true, false, .wait)
        // automatic, 39.9 mg/dL
        add(.automatic, 39.9, 660, 600, -7200, true, true, .discard(.valueOutOfRange))
        // automatic, calibration after the measurement
        add(.automatic, 120, 660, 600, 30, true, true, .discard(.notNewerThanCalibration))
        XCTAssertEqual(failures, [])
    }

    func testOnlyDirectSensorsCanBeCalibratedFromAMeter() {
        for type in [CGMTransmitterType.sibionics2, .iCan, .aiDex, .anytime, .ottai, .careSensAir] {
            XCTAssertTrue(MeterCalibration.supports(type), "\(type)")
        }
        // MQ's driver applies the fingerstick itself; Dexcom, Libre and the rest keep the manual calibration only.
        for type in [CGMTransmitterType.mq, .dexcom, .dexcomG7, .miaomiao, .Libre2] {
            XCTAssertFalse(MeterCalibration.supports(type), "\(type)")
        }
    }

    private func isolatedDefaults(_ name: String) -> UserDefaults {
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    func testOfferKeepsOnlyTheNewestRecordAndOnlyWhenTheModeIsOn() {
        let defaults = isolatedDefaults("MeterCalibrationTests.offer")
        defer { defaults.removePersistentDomain(forName: "MeterCalibrationTests.offer") }
        let records = [GlucoseMeterRecord(sequence: 1, date: measured, mgDl: 100),
                       GlucoseMeterRecord(sequence: 3, date: measured.addingTimeInterval(600), mgDl: 130),
                       GlucoseMeterRecord(sequence: 2, date: measured.addingTimeInterval(300), mgDl: 110)]

        XCTAssertEqual(MeterCalibrationStore.mode(defaults: defaults), .off)
        XCTAssertFalse(MeterCalibrationStore.offer(records, meterName: "Meter", defaults: defaults))
        XCTAssertNil(MeterCalibrationStore.pending(defaults: defaults))

        MeterCalibrationStore.setMode(.automatic, defaults: defaults)
        XCTAssertEqual(MeterCalibrationStore.mode(defaults: defaults), .automatic)
        XCTAssertTrue(MeterCalibrationStore.offer(records, meterName: "Meter", defaults: defaults))
        XCTAssertEqual(MeterCalibrationStore.pending(defaults: defaults),
                       MeterCalibrationCandidate(date: measured.addingTimeInterval(600), mgDl: 130, meterName: "Meter"))
        // An older record does not replace a newer one that is waiting.
        XCTAssertTrue(MeterCalibrationStore.offer([records[0]], meterName: "Meter", defaults: defaults))
        XCTAssertEqual(MeterCalibrationStore.pending(defaults: defaults)?.mgDl, 130)
        XCTAssertFalse(MeterCalibrationStore.offer([], meterName: "Meter", defaults: defaults))
    }

    func testConcludedReadingIsNeverOfferedAgain() throws {
        let defaults = isolatedDefaults("MeterCalibrationTests.conclude")
        defer { defaults.removePersistentDomain(forName: "MeterCalibrationTests.conclude") }
        MeterCalibrationStore.setMode(.ask, defaults: defaults)
        let record = GlucoseMeterRecord(sequence: 1, date: measured, mgDl: 120)
        XCTAssertTrue(MeterCalibrationStore.offer([record], meterName: "Meter", defaults: defaults))
        let candidate = try XCTUnwrap(MeterCalibrationStore.pending(defaults: defaults))

        let now = measured.addingTimeInterval(90)
        MeterCalibrationStore.conclude(candidate, result: "asked", now: now, defaults: defaults)
        XCTAssertNil(MeterCalibrationStore.pending(defaults: defaults))
        XCTAssertEqual(MeterCalibrationStore.handledUntil(defaults: defaults), measured)
        XCTAssertEqual(MeterCalibrationStore.lastOutcome(defaults: defaults),
                       MeterCalibrationOutcome(result: "asked", measured: measured, mgDl: 120, recordedAt: now))

        // The same reading again (a deleted BG check that a later read brings back), and an older one: neither is offered.
        XCTAssertFalse(MeterCalibrationStore.offer([record], meterName: "Meter", defaults: defaults))
        XCTAssertFalse(MeterCalibrationStore.offer([GlucoseMeterRecord(sequence: 0, date: measured.addingTimeInterval(-60), mgDl: 99)],
                                                   meterName: "Meter", defaults: defaults))
        XCTAssertNil(MeterCalibrationStore.pending(defaults: defaults))
        // A newer one is.
        XCTAssertTrue(MeterCalibrationStore.offer([GlucoseMeterRecord(sequence: 2, date: measured.addingTimeInterval(1), mgDl: 99)],
                                                  meterName: "Meter", defaults: defaults))
    }

    func testEveryReasonHasATextAndEveryOutcomeAnImportedSentence() {
        let reasons: [MeterCalibration.Reason] = [.off, .future, .tooOld, .valueOutOfRange, .notNewerThanCalibration, .tooLateForLatestReading,
                                                  .noCalibration, .recentCalibration, .missedWindow, .unsupported]
        for reason in reasons {
            XCTAssertFalse(MeterCalibration.reasonText(reason).isEmpty, reason.rawValue)
            let outcome = MeterCalibrationOutcome(result: reason.rawValue, measured: measured, mgDl: 120, recordedAt: measured)
            XCTAssertTrue(MeterCalibration.outcomeText(outcome, glucose: "120 mg/dL", time: "14:03").contains("120 mg/dL"), reason.rawValue)
        }
        for result in ["calibrated", "asked", "failed"] {
            let outcome = MeterCalibrationOutcome(result: result, measured: measured, mgDl: 120, recordedAt: measured)
            XCTAssertTrue(MeterCalibration.outcomeText(outcome, glucose: "120 mg/dL", time: "14:03").contains("14:03"), result)
        }
    }
}

/// Offering a calibration after a blood glucose check entered in the journal: `JournalCalibration`.
final class JournalCalibrationTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_796_731_200)

    private func shouldOffer(minutesAgo: Double, mgDl: Double = 120, lastCalibrationMinutesAgo: Double? = nil,
                             lastMgDl: Double? = nil) -> Bool {
        JournalCalibration.shouldOffer(
            JournalCalibrationCandidate(date: now.addingTimeInterval(-minutesAgo * 60), mgDl: mgDl),
            in: JournalCalibration.Context(
                now: now,
                lastCalibrationDate: lastCalibrationMinutesAgo.map { now.addingTimeInterval(-$0 * 60) },
                lastCalibrationMgDl: lastMgDl
            )
        )
    }

    func testOnlyAFreshCheckInRangeIsOffered() {
        XCTAssertTrue(shouldOffer(minutesAgo: 0))
        XCTAssertTrue(shouldOffer(minutesAgo: 20))
        XCTAssertFalse(shouldOffer(minutesAgo: 21))
        // A check typed with a time a few minutes ahead still counts.
        XCTAssertTrue(shouldOffer(minutesAgo: -5))
        XCTAssertFalse(shouldOffer(minutesAgo: -6))
        XCTAssertTrue(shouldOffer(minutesAgo: 0, mgDl: 40))
        XCTAssertTrue(shouldOffer(minutesAgo: 0, mgDl: 400))
        XCTAssertFalse(shouldOffer(minutesAgo: 0, mgDl: 39))
        XCTAssertFalse(shouldOffer(minutesAgo: 0, mgDl: 401))
    }

    func testACheckThatIsAlreadyACalibrationIsNotOffered() {
        // Older than the last calibration, or the same value entered as a calibration a short while ago.
        XCTAssertFalse(shouldOffer(minutesAgo: 10, lastCalibrationMinutesAgo: 5, lastMgDl: 150))
        XCTAssertFalse(shouldOffer(minutesAgo: 1, lastCalibrationMinutesAgo: 5, lastMgDl: 121))
        XCTAssertFalse(shouldOffer(minutesAgo: 1, lastCalibrationMinutesAgo: 30, lastMgDl: 118))
        // Another value, or the same value a while later, is a new check.
        XCTAssertTrue(shouldOffer(minutesAgo: 1, lastCalibrationMinutesAgo: 5, lastMgDl: 130))
        XCTAssertTrue(shouldOffer(minutesAgo: 1, lastCalibrationMinutesAgo: 31, lastMgDl: 120))
        XCTAssertTrue(shouldOffer(minutesAgo: 1, lastCalibrationMinutesAgo: 60, lastMgDl: nil))
    }

    func testTheNewestCheckWaitsOnlyWhileTheOfferIsOn() throws {
        let name = "JournalCalibrationTests"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defaults.removePersistentDomain(forName: name)
        defer { defaults.removePersistentDomain(forName: name) }

        JournalCalibration.record(date: now, mgDl: 120, defaults: defaults)
        XCTAssertNil(JournalCalibration.pending(defaults: defaults))

        defaults.set(true, forKey: JournalCalibration.enabledKey)
        JournalCalibration.record(date: now, mgDl: 120, defaults: defaults)
        XCTAssertEqual(JournalCalibration.pending(defaults: defaults), JournalCalibrationCandidate(date: now, mgDl: 120))
        // An older check does not replace a newer one, a newer one does.
        JournalCalibration.record(date: now.addingTimeInterval(-60), mgDl: 90, defaults: defaults)
        XCTAssertEqual(JournalCalibration.pending(defaults: defaults)?.mgDl, 120)
        JournalCalibration.record(date: now.addingTimeInterval(60), mgDl: 140, defaults: defaults)
        XCTAssertEqual(JournalCalibration.pending(defaults: defaults)?.mgDl, 140)

        JournalCalibration.clear(defaults: defaults)
        XCTAssertNil(JournalCalibration.pending(defaults: defaults))
    }
}

// MARK: - Dose calculator and uncovered insulin (Glucy JournalDoseCalculator, IobCobRisk)

/// Glucy's parts and risk levels come from its unchanged code and tests (tools/dose_calculator_reference/run.py),
/// which also checks the Python port (port.py) that gave the fork's own gates and rounding.
final class ExperimentalDoseCalculatorTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func units(_ doseCarbs: Double, glucose: Double?, ratio: Double = 10, sensitivity: Double = 50,
                       target: Double = 120, onBoard: Double = 0) -> (food: Double, correction: Double, credit: Double)? {
        ExperimentalDoseCalculator.units(doseCarbs: doseCarbs, glucoseMgDl: glucose, carbRatio: ratio, sensitivityMgDl: sensitivity,
                                         targetMgDl: target, insulinOnBoard: onBoard)
    }

    /// A 45 g meal at 10 g and 54 mg/dL per unit, target 90, glucose 180 three minutes old, 0.5 U on board.
    private func meal(carbs: Double? = 45, reading: (age: TimeInterval, mgDl: Double)? = (180, 180), onBoard: Double? = 0.5,
                      mealDate: Date? = nil, ratio: Double = 10, step: Double = 0.5, hasOwnValues: Bool = true,
                      externalInsulin: Bool = false, macros: (Double, Double)? = nil) -> ExperimentalDoseCalculator.Request {
        ExperimentalDoseCalculator.Request(
            carbs: carbs, protein: macros?.0, fat: macros?.1, macrosEnabled: macros != nil, mealDate: mealDate ?? now,
            reading: reading.map { ExperimentalDoseCalculator.Reading(date: now.addingTimeInterval(-$0.age), mgDl: $0.mgDl) },
            insulinOnBoard: onBoard, carbRatio: ratio, sensitivityMgDl: 54, targetMgDl: 90, lowMgDl: 70, stepUnits: step,
            hasOwnValues: hasOwnValues, externalInsulin: externalInsulin)
    }

    private func suggestion(_ request: ExperimentalDoseCalculator.Request) throws -> ExperimentalDoseCalculator.Suggestion {
        let advice = ExperimentalDoseCalculator.advice(request, now: now)
        var found: ExperimentalDoseCalculator.Suggestion?
        if case .suggestion(let suggestion) = advice { found = suggestion }
        return try XCTUnwrap(found, "no suggestion: \(advice)")
    }

    func testFoodCorrectionAndInsulinOnBoardMatchGlucy() throws {
        let plain = try XCTUnwrap(units(43, glucose: nil))
        XCTAssertEqual(plain.food, 4.3, accuracy: 1e-9)
        XCTAssertEqual(plain.correction, 0)
        let credit = try XCTUnwrap(units(40, glucose: 220, onBoard: 1.25))
        XCTAssertEqual(credit.food, 4, accuracy: 1e-9)
        XCTAssertEqual(credit.correction, 0.75, accuracy: 1e-9)
        XCTAssertEqual(credit.credit, 1.25, accuracy: 1e-9)
        // Insulin on board never reduces the food part, and there is no negative correction.
        let plenty = try XCTUnwrap(units(30, glucose: 200, ratio: 12, target: 100, onBoard: 5))
        XCTAssertEqual(plenty.food, 2.5, accuracy: 1e-9)
        XCTAssertEqual(plenty.correction, 0)
        XCTAssertEqual(plenty.credit, 2, accuracy: 1e-9)
        let belowTarget = try XCTUnwrap(units(30, glucose: 75, sensitivity: 54, target: 90, onBoard: 2))
        XCTAssertEqual(belowTarget.food, 3, accuracy: 1e-9)
        XCTAssertEqual(belowTarget.correction, 0)
        XCTAssertNil(units(30, glucose: nil, ratio: 0))
        XCTAssertNil(units(30, glucose: .nan))
    }

    func testTheDoseIsRoundedDownToThePenStep() {
        // Glucy rounds 4.75 U to 5 and 0.2 U up to 0.5 U; here both go down.
        XCTAssertEqual(ExperimentalDoseCalculator.roundedDown(4.75, step: 0.5), 4.5, accuracy: 1e-9)
        XCTAssertEqual(ExperimentalDoseCalculator.roundedDown(4.75, step: 1), 4, accuracy: 1e-9)
        XCTAssertEqual(ExperimentalDoseCalculator.roundedDown(4.75, step: 0.25), 4.75, accuracy: 1e-9)
        XCTAssertEqual(ExperimentalDoseCalculator.roundedDown(4.3, step: 0.1), 4.3, accuracy: 1e-9)
        XCTAssertEqual(ExperimentalDoseCalculator.roundedDown(0.2, step: 0.5), 0)
        XCTAssertEqual(ExperimentalDoseCalculator.roundedDown(4.75, step: 0), 4.5, accuracy: 1e-9)
    }

    func testASuggestionForAMeal() throws {
        let full = try suggestion(meal())
        XCTAssertEqual(full.foodUnits, 4.5, accuracy: 1e-9)
        XCTAssertEqual(full.correctionUnits, 7.0 / 6, accuracy: 1e-9)
        XCTAssertEqual(full.creditUnits, 0.5, accuracy: 1e-9)
        XCTAssertEqual(full.totalUnits, 5.5, accuracy: 1e-9)
        XCTAssertEqual(full.glucoseMgDl, 180)
        XCTAssertEqual(full.insulinOnBoard, 0.5)
        XCTAssertEqual(try suggestion(meal(step: 1)).totalUnits, 5, accuracy: 1e-9)
        // Protein 30 g and fat 20 g add Glucy's carb-equivalent tail when macros are logged.
        let macros = try suggestion(meal(carbs: 40, reading: (60, 140), onBoard: 0, macros: (30, 20)))
        XCTAssertEqual(macros.foodUnits, 5.65, accuracy: 1e-9)
        XCTAssertEqual(macros.totalUnits, 6.5, accuracy: 1e-9)
        XCTAssertEqual(try suggestion(meal(carbs: 40, reading: (60, 140), onBoard: 0)).totalUnits, 4.5, accuracy: 1e-9)
        // A meal 15 minutes from now still counts as now.
        XCTAssertEqual(try suggestion(meal(mealDate: now.addingTimeInterval(15 * 60))).totalUnits, 5.5, accuracy: 1e-9)
    }

    private func calculation(_ request: ExperimentalDoseCalculator.Request) throws -> DoseCalculation {
        DoseCalculation(try suggestion(request), request: request)
    }

    /// 62 g at 10 g per unit, glucose 198 to target 90 at 54 mg/dL per unit, 1.2 U on board: 6.2 + (2 - 1.2) = 7.
    func testTheWrittenSumAddsUpToTheDose() throws {
        let sum = try calculation(meal(carbs: 62, reading: (60, 198), onBoard: 1.2))
        XCTAssertEqual(sum.food, 6.2)
        XCTAssertEqual(sum.fullCorrection, 2)
        XCTAssertEqual(sum.credit, 1.2)
        XCTAssertEqual(sum.correction, 0.8)
        XCTAssertEqual(sum.total, 7, accuracy: 1e-9)
        XCTAssertEqual(sum.tailCarbs, 0)
        // More on board than the correction takes: nothing is left of it, and the food stays whole.
        let covered = try calculation(meal(carbs: 62, reading: (60, 198), onBoard: 5))
        XCTAssertEqual(covered.credit, 2)
        XCTAssertEqual(covered.correction, 0)
        XCTAssertEqual(covered.total, 6, accuracy: 1e-9)
        // Protein 30 g and fat 20 g count as 16.5 g.
        XCTAssertEqual(try calculation(meal(carbs: 40, macros: (30, 20))).tailCarbs, 16.5, accuracy: 1e-9)
    }

    /// The insulin on board must not read as if it came off twice, whatever the numbers round to.
    func testTheWrittenSumAgreesWithTheDoseForManyMeals() throws {
        for carbs in stride(from: 7.0, through: 127, by: 15) {
            for glucose in stride(from: 75.0, through: 335, by: 13) {
                for onBoard in [0, 0.37, 1.2, 4] {
                    let sum = try calculation(meal(carbs: carbs, reading: (60, glucose), onBoard: onBoard, ratio: 7, step: 0.5))
                    XCTAssertEqual(sum.fullCorrection, sum.credit + sum.correction, accuracy: 1e-9)
                    XCTAssertLessThanOrEqual(sum.total, sum.food + sum.correction + 0.02)
                    XCTAssertGreaterThan(sum.total, sum.food + sum.correction - 0.52)
                }
            }
        }
    }

    func testWithoutARecentReadingOnlyTheFoodIsCounted() throws {
        for request in [meal(reading: nil), meal(reading: (16 * 60, 180))] {
            let food = try suggestion(request)
            XCTAssertNil(food.glucoseMgDl)
            XCTAssertEqual(food.correctionUnits, 0)
            XCTAssertEqual(food.creditUnits, 0)
            XCTAssertEqual(food.totalUnits, 4.5, accuracy: 1e-9)
        }
    }

    func testNoDoseWhenItShouldNotBeGiven() {
        func advice(_ request: ExperimentalDoseCalculator.Request) -> ExperimentalDoseCalculator.Advice {
            ExperimentalDoseCalculator.advice(request, now: now)
        }
        XCTAssertEqual(advice(meal(externalInsulin: true)), .externalInsulin)
        XCTAssertEqual(advice(meal(hasOwnValues: false)), .needsOwnValues)
        XCTAssertEqual(advice(meal(mealDate: now.addingTimeInterval(-16 * 60))), .notNow)
        XCTAssertEqual(advice(meal(onBoard: nil)), .noTreatments)
        // A low is treated first, with or without carbs.
        XCTAssertEqual(advice(meal(reading: (60, 65))), .low(mgDl: 65))
        XCTAssertEqual(advice(meal(carbs: nil, reading: (60, 65))), .low(mgDl: 65))
        XCTAssertEqual(advice(meal(carbs: nil)), .noCarbs)
        XCTAssertEqual(advice(meal(carbs: 300, ratio: 3)), .tooMuch)
        // At the low value itself it is not below it.
        XCTAssertNotEqual(advice(meal(reading: (60, 70))), .low(mgDl: 70))
    }

    func testOwnDoseValuesMeansBothWereSet() throws {
        let name = "ExperimentalDoseCalculatorTests"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defaults.removePersistentDomain(forName: name)
        defer { defaults.removePersistentDomain(forName: name) }
        XCTAssertFalse(defaults.experimentalDoseCalculatorEnabled)
        XCTAssertFalse(defaults.experimentalUncoveredInsulinWarning)
        XCTAssertFalse(defaults.experimentalHasOwnDoseValues)
        defaults.experimentalPredictionCarbRatio = 10
        XCTAssertFalse(defaults.experimentalHasOwnDoseValues)
        defaults.experimentalPredictionInsulinSensitivityMgDl = 54
        XCTAssertTrue(defaults.experimentalHasOwnDoseValues)
    }

    func testRiskLevelsMatchGlucy() {
        func classify(_ iob: Double, _ cob: Double, _ glucose: Double, ratio: Double = 10, sensitivity: Double = 50,
                      low: Double = 80, veryLow: Double = 54) -> ExperimentalIobCobRisk.Level {
            ExperimentalIobCobRisk.classify(iobUnits: iob, cobGrams: cob, carbRatio: ratio, sensitivityMgDl: sensitivity,
                                            glucoseMgDl: glucose, lowMgDl: low, veryLowMgDl: veryLow)
        }
        // IobCobRiskTests.kt.
        XCTAssertEqual(classify(2, 30, 110), .none)
        XCTAssertEqual(classify(3, 0, 250), .none)
        XCTAssertEqual(classify(1.6, 0, 150), .borderline)
        XCTAssertEqual(classify(2, 0, 120), .veryLow)
        XCTAssertEqual(classify(3, 20, 130), .none)
        XCTAssertEqual(classify(3.5, 20, 130), .borderline)
        XCTAssertEqual(classify(1, 80, 90), .none)
        XCTAssertEqual(classify(.nan, 0, 120), .none)
        XCTAssertEqual(classify(0, 0, 120), .none)
        XCTAssertEqual(classify(2, 0, .nan), .none)
        XCTAssertEqual(classify(2, 0, 0), .none)
        XCTAssertEqual(classify(2, .nan, 120), .veryLow)
        XCTAssertEqual(classify(1, 0, 100, sensitivity: 0, veryLow: 0), .veryLow)
        XCTAssertEqual(classify(3, 30, 100, ratio: 0), .none)
    }

    func testTheWarningComparesTheNextHalfHour() throws {
        let model = ExperimentalPredictionModel()
        func warning(_ treatments: [ExperimentalTreatment], glucose: Double, noCarbs: Bool) -> ExperimentalIobCobRisk.Warning? {
            ExperimentalIobCobRisk.warning(treatments: treatments, model: model, glucoseMgDl: glucose, lowMgDl: 70,
                                           veryLowMgDl: 54, includesNoCarbs: noCarbs, at: now)
        }
        let bolus = ExperimentalTreatment(date: now.addingTimeInterval(-30 * 60), amount: 10, kind: .bolus, notes: nil)
        // Without carbs on board it warns only when asked to.
        XCTAssertNil(warning([bolus], glucose: 120, noCarbs: false))
        let alone = try XCTUnwrap(warning([bolus], glucose: 120, noCarbs: true))
        XCTAssertEqual(alone.level, .veryLow)
        let next30 = PredictedLowEvidence.insulin(treatments: [bolus], model: model, at: now).next30
        XCTAssertEqual(alone.uncoveredUnits, next30, accuracy: 1e-9)
        // Carbs that absorb in the next half hour are counted against it: 35 g/h covers 1.75 U.
        let carbs = ExperimentalTreatment(date: now, amount: 210, kind: .carbs, notes: nil)
        XCTAssertEqual(PredictedLowEvidence.carbsOnBoard(treatments: [carbs], model: model, at: now.addingTimeInterval(30 * 60)),
                       192.5, accuracy: 1e-9)
        let covered = warning([bolus, carbs], glucose: 120, noCarbs: false)
        XCTAssertEqual(covered?.uncoveredUnits ?? 0, max(next30 - 1.75, 0), accuracy: 1e-9)
        // Carbs logged for later do not cover insulin now.
        let later = ExperimentalTreatment(date: now.addingTimeInterval(20 * 60), amount: 210, kind: .carbs, notes: nil)
        XCTAssertEqual(try XCTUnwrap(warning([bolus, later], glucose: 120, noCarbs: true)).uncoveredUnits, next30, accuracy: 1e-9)
    }

    func testInsulinOnBoardCountsTheForecastInsulins() {
        let model = ExperimentalPredictionModel()
        let treatments = [ExperimentalTreatment(date: now.addingTimeInterval(-3600), amount: 6, kind: .bolus, notes: nil),
                          ExperimentalTreatment(date: now.addingTimeInterval(-3600), amount: 20, kind: .basalInjection, notes: nil)]
        // Aspart after an hour has 4.5093 U left (testInsulinAndCarbsOnBoardForTheEvidence); basal does not count.
        XCTAssertEqual(ExperimentalDoseCalculator.insulinOnBoard(treatments: treatments, model: model, at: now), 4.5093, accuracy: 0.05)
    }
}

// MARK: - Logged meals

/// The numbers come from `tools/meals_and_custom_insulins_reference.py`.
final class MealCompositionTests: XCTestCase {
    private let table = "apple|11.4|0.3|0.2|piece:182,cup:109|Apple|Яблуко\nbanana|20.2|1.1|0.3|piece:118|Banana|Банан"
    private let logged = "Meal: Apple 182g C20.7 P0.5 F0.4; Banana 59g C11.9 P0.6 F0.2"

    private var foods: [FoodItem] { FoodLibrary.parseStaples(table, ukrainian: false) }

    private func appleAndBanana() throws -> MealComposition {
        try XCTUnwrap(MealComposition(ingredients: [MealIngredient(food: foods[0], grams: 182), MealIngredient(food: foods[1], grams: 59)]))
    }

    func testNotesKeepEveryFoodWithItsAmounts() throws {
        let meal = try appleAndBanana()
        XCTAssertEqual(meal.notes, logged)
        XCTAssertEqual(MealComposition(notes: meal.notes), meal)
        let notes = try XCTUnwrap(MealComposition.carbNotes(macros: "P:1.1 F:0.6", meal: meal))
        XCTAssertEqual(notes, "P:1.1 F:0.6 " + logged)
        XCTAssertEqual(MealComposition(notes: notes), meal)
        // The prediction still reads protein and fat from the tokens in front.
        let macros = try XCTUnwrap(ExperimentalTreatment(date: .distantPast, amount: 33, kind: .carbs, notes: notes).macros)
        XCTAssertEqual(macros.protein, 1.1, accuracy: 1e-9)
        XCTAssertEqual(macros.fat, 0.6, accuracy: 1e-9)
        XCTAssertEqual(MealComposition.carbNotes(macros: "P:6", meal: nil), "P:6")
        XCTAssertNil(MealComposition.carbNotes(macros: nil, meal: nil))
    }

    func testProteinAndFatComeFromTheTokensOrTheFoods() throws {
        let summed = try XCTUnwrap(MealComposition.macros(notes: logged))
        XCTAssertEqual(summed.protein, 1.1, accuracy: 1e-9)
        XCTAssertEqual(summed.fat, 0.6, accuracy: 1e-9)
        let typed = try XCTUnwrap(MealComposition.macros(notes: "P:20 F:15 " + logged))
        XCTAssertEqual(typed.protein, 20)
        XCTAssertEqual(typed.fat, 15)
        XCTAssertNil(MealComposition.macros(notes: nil))
        XCTAssertNil(MealComposition.macros(notes: "Meal: Sugar 5g C5 P0 F0"))
    }

    func testOtherNotesHoldNoMeal() {
        for notes in [nil, "", "P:5 F:2", "Meal: ", "Meal: something", "Meal: Apple 0g C0 P0 F0"] as [String?] {
            XCTAssertNil(MealComposition(notes: notes), notes ?? "nil")
        }
    }

    func testFoodNamesCannotBreakTheFormat() throws {
        XCTAssertEqual(MealComposition.storedName("Soup; tomato: home\nmade  "), "Soup, tomato home made")
        XCTAssertEqual(MealComposition.storedName(" "), "?")
        XCTAssertEqual(MealComposition.storedName(String(repeating: "a", count: 80)).count, MealComposition.maximumNameLength)
        let odd = try XCTUnwrap(MealComposition(items: [MealComposition.Item(name: "Milk 3g fat 2%", grams: 250, carbs: 12, protein: 8, fat: 5)]))
        XCTAssertEqual(MealComposition(notes: odd.notes), odd)
    }

    func testEditingAMealUsesTheLibraryFoodOrRebuildsIt() throws {
        let meal = try appleAndBanana()
        let known = meal.ingredients(library: foods)
        XCTAssertEqual(known.map(\.food.key), ["staple:apple", "staple:banana"])
        XCTAssertEqual(known.map(\.grams), [182, 59])
        // The library no longer gives what was logged: the logged amounts stay.
        var changed = foods
        changed[0].carbsPer100 = 14
        let rebuilt = meal.ingredients(library: changed)
        XCTAssertEqual(rebuilt[0].food.key, "meal:Apple")
        XCTAssertEqual(rebuilt[1].food.key, "staple:banana")
        // The logged 20.7 g of the apple, and the library's banana.
        XCTAssertEqual(MealTotals(rebuilt).carbs, 32.618, accuracy: 1e-9)
    }
}

// MARK: - Custom insulins

/// The numbers come from `tools/meals_and_custom_insulins_reference.py`.
final class CustomInsulinTests: XCTestCase {
    private let keys = [CustomInsulinStore.key, "experimentalBolusInsulin", "experimentalBasalInsulin"]
    private var previous: [Any?] = []
    private let start = Date(timeIntervalSince1970: 1_780_000_000)

    override func setUp() {
        super.setUp()
        previous = keys.map { UserDefaults.standard.object(forKey: $0) }
        keys.forEach { UserDefaults.standard.removeObject(forKey: $0) }
    }

    override func tearDown() {
        for (key, value) in zip(keys, previous) {
            if let value { UserDefaults.standard.set(value, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) }
        }
        super.tearDown()
    }

    private func insulin(_ name: String, basal: Bool = false, onset: Int = 20, peak: Int = 90, duration: Int = 360) -> CustomInsulin {
        CustomInsulin(name: name, isBasal: basal, countsTowardPrediction: !basal, onsetMinutes: onset, peakMinutes: peak, durationMinutes: duration)
    }

    func testNameAndCurveMustMakeSense() {
        var draft = insulin("")
        XCTAssertEqual(draft.problem(others: []), .name)
        draft.name = "42"
        XCTAssertEqual(draft.problem(others: []), .name)
        for taken in ["Fiasp", "tresiba", "Новорапід", "NovoLog"] {
            draft.name = taken
            XCTAssertEqual(draft.problem(others: []), .nameTaken, taken)
        }
        draft.name = "My insulin"
        XCTAssertNil(draft.problem(others: [draft]))
        XCTAssertEqual(draft.problem(others: [insulin("my INSULIN")]), .nameTaken)

        draft.onsetMinutes = 721
        XCTAssertEqual(draft.curveProblem, .onset)
        draft.onsetMinutes = 20
        draft.durationMinutes = 25 * 60
        XCTAssertEqual(draft.curveProblem, .duration, "an insulin counted in IOB ends within a day")
        draft.countsTowardPrediction = false
        XCTAssertNil(draft.curveProblem)
        draft.durationMinutes = 119
        XCTAssertEqual(draft.curveProblem, .duration)
        draft.durationMinutes = 360
        draft.peakMinutes = 24
        XCTAssertEqual(draft.curveProblem, .peak)
        draft.peakMinutes = 331
        XCTAssertEqual(draft.curveProblem, .peak)
        draft.peakMinutes = 330
        XCTAssertNil(draft.curveProblem)
        draft.peakMinutes = 25
        XCTAssertNil(draft.curveProblem)
    }

    func testCurveRisesToThePeakAndEnds() {
        let bolus = InsulinCurveCatalogue.customCurve(insulin("Mine"))
        XCTAssertEqual(bolus.map(\.minute), [0, 20, 52, 90, 166, 274, 360])
        XCTAssertEqual(bolus.map(\.activity), [0, 0.16, 0.62, 1, 0.65, 0.2, 0])
        let basal = InsulinCurveCatalogue.customCurve(insulin("Night", basal: true, onset: 90, peak: 480, duration: 1440))
        XCTAssertEqual(basal.map(\.minute), [0, 90, 266, 480, 749, 1133, 1440])
        XCTAssertEqual(basal.map(\.activity), [0, 0.16, 0.62, 1, 0.7, 0.42, 0])
        let shape = InsulinActivityStack.shape(for: .custom(insulin("Mine")), units: 4)
        XCTAssertEqual(InsulinActivityStack.remaining(units: 4, shape: shape, minutes: 90), 2.892756, accuracy: 1e-6)
        XCTAssertEqual(InsulinActivityStack.remaining(units: 4, shape: shape, minutes: 200), 0.859147, accuracy: 1e-6)
    }

    func testSavedInsulinIsOfferedAndFoundByItsName() {
        let mine = insulin("Mine")
        CustomInsulinStore.save(mine)
        XCTAssertEqual(CustomInsulinStore.active().map(\.name), ["Mine"])
        XCTAssertTrue(InsulinProfile.perDoseBolusChoices.contains(.custom(mine)))
        XCTAssertFalse(InsulinProfile.perDoseBasalChoices.contains(.custom(mine)))
        XCTAssertEqual(InsulinProfile(rawValue: "custom:" + mine.id), .custom(mine))
        XCTAssertEqual(InsulinProfile.matching(notes: "mine, before lunch"), .custom(mine))
        XCTAssertNil(InsulinProfile.matching(notes: "undermined"))
        CustomInsulinStore.save(insulin("Fiasp pen"))
        XCTAssertEqual(InsulinProfile.matching(notes: "Fiasp pen 3")?.shortName, "Fiasp pen")
        XCTAssertEqual(InsulinProfile.matching(notes: "Fiasp"), .fiasp)
    }

    func testRenamedAndDeletedInsulinsKeepTheirDoses() throws {
        var mine = insulin("Mine")
        CustomInsulinStore.save(mine)
        mine.name = "Mine new"
        CustomInsulinStore.save(mine)
        XCTAssertEqual(CustomInsulinStore.active().count, 1)
        XCTAssertEqual(InsulinProfile.matching(notes: "Mine")?.shortName, "Mine new")

        CustomInsulinStore.delete(id: mine.id)
        XCTAssertTrue(CustomInsulinStore.active().isEmpty)
        XCTAssertFalse(InsulinProfile.perDoseBolusChoices.contains(.custom(mine)))
        let old = try XCTUnwrap(InsulinProfile.matching(notes: "Mine new"))
        XCTAssertTrue(old.isArchived)
        let dose = ExperimentalTreatment(date: start, amount: 4, kind: .bolus, notes: "Mine new")
        let band = InsulinActivityStack.band(treatments: [dose], dates: [start.addingTimeInterval(3600)], bolusDefault: .aspart, basalDefault: .glargineU100)
        XCTAssertEqual(band.layers.map(\.insulin), [.custom(mine)])

        // A new insulin with a deleted one's name takes its place.
        CustomInsulinStore.save(insulin("mine new", duration: 300))
        XCTAssertEqual(CustomInsulinStore.all().count, 1)
        XCTAssertEqual(CustomInsulinStore.active().first?.id, mine.id)
        XCTAssertEqual(CustomInsulinStore.active().first?.durationMinutes, 300)
        XCTAssertEqual(InsulinProfile.matching(notes: "Mine")?.shortName, "mine new")
    }

    func testDeletedDefaultFallsBackAndALongInsulinIsLookedBackFor() {
        let night = insulin("Night", basal: true, onset: 90, peak: 480, duration: 1440)
        CustomInsulinStore.save(night)
        UserDefaults.standard.experimentalBasalInsulin = .custom(night)
        XCTAssertEqual(UserDefaults.standard.experimentalBasalInsulin, .custom(night))
        CustomInsulinStore.delete(id: night.id)
        XCTAssertEqual(UserDefaults.standard.experimentalBasalInsulin, .glargineU100)

        XCTAssertEqual(ExperimentalChartInputs.insulinLookBack(basal: .glargineU100), 2 * 86_400)
        CustomInsulinStore.save(insulin("Weekly", basal: true, onset: 720, peak: 2880, duration: 10 * 24 * 60))
        XCTAssertEqual(ExperimentalChartInputs.insulinLookBack(basal: .glargineU100), 10 * 86_400)
    }
}

// MARK: - Chart extremes and range colours

/// Glucy's lowest and highest reading labels. Layout numbers from `tools/chart_extremes_reference.py`, a Python port
/// of the same rules.
final class GlucoseChartExtremesTests: XCTestCase {

    private let start = Date(timeIntervalSince1970: 1_800_000_000)
    private let plot = CGRect(x: 0, y: 0, width: 300, height: 200)

    private func date(_ index: Int) -> Date { start.addingTimeInterval(TimeInterval(index * 300)) }

    private func marks(_ values: [Double]) -> [GlucoseChartExtremes.Mark] {
        GlucoseChartExtremes.marks(values: values, dates: values.indices.map(date)) { String(Int($0.rounded())) }
    }

    private func anchor(_ kind: GlucoseChartExtremes.Kind, x: CGFloat, y: CGFloat) -> GlucoseChartExtremes.Anchor {
        GlucoseChartExtremes.Anchor(kind: kind, point: CGPoint(x: x, y: y), labelWidth: 31.2)
    }

    /// The value's left and top edge, and where its line runs.
    private func assertPlacement(_ placement: GlucoseChartExtremes.Placement, x: CGFloat, y: CGFloat,
                                 line: (from: CGFloat, to: CGFloat)?, file: StaticString = #filePath, testLine: UInt = #line) {
        XCTAssertEqual(placement.label.minX, x, accuracy: 0.001, file: file, line: testLine)
        XCTAssertEqual(placement.label.minY, y, accuracy: 0.001, file: file, line: testLine)
        XCTAssertEqual(placement.line == nil, line == nil, file: file, line: testLine)
        if let drawn = placement.line, let line {
            XCTAssertEqual(drawn.lowerBound, line.from, accuracy: 0.001, file: file, line: testLine)
            XCTAssertEqual(drawn.upperBound, line.to, accuracy: 0.001, file: file, line: testLine)
        }
    }

    func testTheHighestAndTheFirstLowestReadingAreMarked() {
        XCTAssertEqual(marks([120, 180, 180, 90, 90, 150]),
                       [GlucoseChartExtremes.Mark(kind: .highest, date: date(1), mgDl: 180),
                        GlucoseChartExtremes.Mark(kind: .lowest, date: date(3), mgDl: 90)])
    }

    func testReadingsWithoutGlucoseAreSkippedAndAnEmptyWindowHasNoMarks() {
        XCTAssertEqual(marks([0, .nan, 100, -5]), [GlucoseChartExtremes.Mark(kind: .highest, date: date(2), mgDl: 100)])
        XCTAssertEqual(marks([]), [])
    }

    func testOneValueIsShownWhenBothReadTheSame() {
        XCTAssertEqual(marks([100.2, 100.4]).map(\.mgDl), [100.4])
    }

    func testValueWidthFollowsItsDigits() {
        XCTAssertEqual(GlucoseChartExtremes.labelWidth(of: "12.4"), 35.4, accuracy: 0.001)
        XCTAssertEqual(GlucoseChartExtremes.labelWidth(of: "100"), 31.2, accuracy: 0.001)
    }

    func testValuesSitAtTheLeftEdgeLevelWithTheirReadings() {
        let placed = GlucoseChartExtremes.placements([anchor(.highest, x: 150, y: 40), anchor(.lowest, x: 250, y: 160)], plot: plot)
        XCTAssertEqual(placed.map(\.lineY), [40, 160])
        assertPlacement(placed[0], x: 6, y: 32, line: (41.2, 150))
        assertPlacement(placed[1], x: 6, y: 152, line: (41.2, 250))
    }

    func testAValueLeavesTheReadingUnderItVisible() {
        let placed = GlucoseChartExtremes.placements([anchor(.highest, x: 10, y: 40), anchor(.lowest, x: 8, y: 160)], plot: plot)
        assertPlacement(placed[0], x: 6, y: 18, line: (6, 10))
        assertPlacement(placed[1], x: 6, y: 166, line: (6, 8))
        // No room above the reading: the value goes beside it.
        let top = GlucoseChartExtremes.placements([anchor(.highest, x: 10, y: 5)], plot: plot)
        assertPlacement(top[0], x: 16, y: 0, line: nil)
    }

    func testValuesOfCloseLinesMoveApart() {
        let close = GlucoseChartExtremes.placements([anchor(.highest, x: 200, y: 100), anchor(.lowest, x: 250, y: 104)], plot: plot)
        assertPlacement(close[0], x: 6, y: 85.5, line: (41.2, 200))
        assertPlacement(close[1], x: 6, y: 102.5, line: (41.2, 250))
        let top = GlucoseChartExtremes.placements([anchor(.highest, x: 200, y: 4), anchor(.lowest, x: 250, y: 6)], plot: plot)
        assertPlacement(top[0], x: 6, y: 0, line: (41.2, 200))
        assertPlacement(top[1], x: 6, y: 17, line: (6, 250))
    }
}

/// Workout bars and sensor start / site change lines (`GlucoseChartEventMarks`).
final class GlucoseChartEventMarksTests: XCTestCase {

    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    private func at(_ minutes: Double) -> Date { start.addingTimeInterval(minutes * 60) }

    private func entry(_ minutes: Double, duration: Double, notes: String? = nil) -> (date: Date, minutes: Double, notes: String?) {
        (date: at(minutes), minutes: duration, notes: notes)
    }

    func testAWorkoutBarRunsFromItsStartForItsMinutes() {
        let marks = GlucoseChartEventMarks.workouts([entry(60, duration: 45), entry(0, duration: 30, notes: "intensity:moderate")])
        XCTAssertEqual(marks.map(\.startDate), [at(0), at(60)])
        XCTAssertEqual(marks.map(\.endDate), [at(30), at(105)])
        XCTAssertEqual(marks.map(\.minutes), [30, 45])
        XCTAssertEqual(marks.map(\.intensity), [2, 0])
    }

    func testWorkoutsWithoutADurationAreLeftOutAndAbsurdOnesAreCapped() {
        let marks = GlucoseChartEventMarks.workouts([entry(0, duration: 0), entry(1, duration: -5), entry(2, duration: .nan),
                                                     entry(3, duration: 0.4), entry(4, duration: 5000)])
        XCTAssertEqual(marks.map(\.minutes), [1440])
    }

    func testTheIntensityComesFromTheNotes() {
        XCTAssertEqual(GlucoseChartEventMarks.intensity(inNotes: "Run P:1 Intensity:Light"), 1)
        XCTAssertEqual(GlucoseChartEventMarks.intensity(inNotes: "intensity:intense"), 3)
        XCTAssertEqual(GlucoseChartEventMarks.intensity(inNotes: "a hard run"), 0)
        XCTAssertEqual(GlucoseChartEventMarks.intensity(inNotes: nil), 0)
    }

    func testASensorStartReportedTwiceIsOneMark() {
        let marks = GlucoseChartEventMarks.events(sensorStarts: [at(0)], sensorStartTreatments: [at(20), at(-29)], siteChanges: [])
        XCTAssertEqual(marks.map(\.date), [at(0)])
        XCTAssertEqual(marks.map(\.kind), [.sensorStart])
        let apart = GlucoseChartEventMarks.events(sensorStarts: [at(0)], sensorStartTreatments: [at(31)], siteChanges: [])
        XCTAssertEqual(apart.map(\.date), [at(0), at(31)])
        // A follower has no sensor rows: the treatments alone give the marks, once each.
        let follower = GlucoseChartEventMarks.events(sensorStarts: [], sensorStartTreatments: [at(5), at(5), at(0)], siteChanges: [])
        XCTAssertEqual(follower.map(\.date), [at(0)])
    }

    func testSensorStartsAndSiteChangesComeOutInTimeOrder() {
        let marks = GlucoseChartEventMarks.events(sensorStarts: [at(120)], sensorStartTreatments: [], siteChanges: [at(60), at(180)])
        XCTAssertEqual(marks.map(\.kind), [.siteChange, .sensorStart, .siteChange])
        XCTAssertEqual(marks.map(\.date), [at(60), at(120), at(180)])
        XCTAssertEqual(Set(marks.map(\.id)).count, 3)
    }

    func testAWorkoutStaysWhileAnyPartOfItIsInTheWindow() {
        let marks = GlucoseChartEventMarks.workouts([entry(-60, duration: 30), entry(-20, duration: 30),
                                                     entry(50, duration: 30), entry(130, duration: 30)])
        let visible = GlucoseChartEventMarks.visible(marks, from: at(0), to: at(120))
        XCTAssertEqual(visible.map(\.startDate), [at(-20), at(50)])
    }
}

/// The chart state gathers the marks from Core Data (runs with the app, in CI).
final class GlucoseChartEventMarksStateTests: XCTestCase {

    @MainActor func testTheChartStateMergesItsSensorsWithTheTreatments() async throws {
        let coreDataManager = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
        let context = coreDataManager.mainManagedObjectContext
        let sensorStart = Date().addingTimeInterval(-3600)
        _ = Sensor(startDate: sensorStart, nsManagedObjectContext: context)
        _ = TreatmentEntry(date: sensorStart.addingTimeInterval(120), value: 0, treatmentType: .SensorStart, nightscoutEventType: "Sensor Start", enteredBy: "Test", nsManagedObjectContext: context)
        _ = TreatmentEntry(date: sensorStart.addingTimeInterval(600), value: 30, treatmentType: .Exercise, nightscoutEventType: nil, enteredBy: "Test", notes: "intensity:intense", nsManagedObjectContext: context)
        _ = TreatmentEntry(date: sensorStart.addingTimeInterval(900), value: 0, treatmentType: .SiteChange, nightscoutEventType: "Site Change", enteredBy: "Test", nsManagedObjectContext: context)
        XCTAssertTrue(coreDataManager.saveChanges())
        let chart = GlucoseChartStateManager(coreDataManager: coreDataManager,
                                             nightscoutSyncManager: NightscoutSyncManager(coreDataManager: coreDataManager, messageHandler: nil))
        let state: GlucoseChartState = await withCheckedContinuation { continuation in
            chart.updateState(endDate: Date(), startDate: Date().addingTimeInterval(-3 * 3600), forceReset: true, showTreatments: true) {
                continuation.resume(returning: $0)
            }
        }
        XCTAssertEqual(state.treatmentPoints.events.map(\.kind), [.sensorStart, .siteChange])
        XCTAssertEqual(try XCTUnwrap(state.treatmentPoints.events.first).date.timeIntervalSince(sensorStart), 0, accuracy: 0.001)
        XCTAssertEqual(state.treatmentPoints.workouts.map(\.minutes), [30])
        XCTAssertEqual(state.treatmentPoints.workouts.first?.intensity, 3)
    }
}

/// The glucose band colours and the dot size (`GlucoseRangePalette`, `GlucoseDotScale`). Preset values are Glucy's
/// `GlucoseRangeColors` (dark variants).
final class GlucoseRangePaletteTests: XCTestCase {

    func testAPickedColourIsClampedAndRounded() {
        XCTAssertEqual(GlucoseRangePalette.packed(red: 1.2, green: -0.1, blue: 0.5), 0xFF0080)
        XCTAssertEqual(GlucoseRangePalette.packed(red: 0, green: 1, blue: 0), 0x00FF00)
    }

    func testAGaugeStepOnAHighLimitStillCountsBelowIt() {
        func band(_ value: Double) -> GlucoseRangeBand {
            GlucoseRangeBand.gaugeStep(value: value, urgentLow: 54, low: 70, high: 180, urgentHigh: 250)
        }
        XCTAssertEqual(band(50), .urgentLow)
        XCTAssertEqual(band(54), .urgentLow)
        XCTAssertEqual(band(60), .low)
        XCTAssertEqual(band(70), .low)
        XCTAssertEqual(band(80), .inRange)
        XCTAssertEqual(band(180), .inRange)
        XCTAssertEqual(band(190), .high)
        XCTAssertEqual(band(250), .high)
        XCTAssertEqual(band(260), .urgentHigh)
    }

    private func band(_ value: Double) -> GlucoseRangeBand {
        GlucoseRangeBand.of(value: value, urgentLow: 55, low: 70, high: 180, urgentHigh: 250)
    }

    func testAValueOnALimitBelongsToTheBandBeyondIt() {
        XCTAssertEqual([54, 55, 56, 70, 71].map { band($0) }, [.urgentLow, .urgentLow, .low, .low, .inRange])
        XCTAssertEqual([179, 180, 249, 250].map { band($0) }, [.inRange, .high, .high, .urgentHigh])
    }

    func testTheStandardPaletteKeepsTheAppColours() {
        let palette = GlucoseRangePalette()
        XCTAssertTrue(palette.isStandard)
        XCTAssertEqual(GlucoseRangeBand.allCases.map { palette.rgb($0) }, [nil, nil, nil, nil, nil])
        XCTAssertEqual(palette.storageString, "standard")
        XCTAssertEqual(GlucoseRangePalette(storageString: nil), palette)
        XCTAssertEqual(GlucoseRangePalette(storageString: "nonsense"), palette)
    }

    func testThePresetsCarryGlucysColours() {
        XCTAssertEqual(GlucoseRangePalette.Preset.muted.colors, [0xC7655C, 0xC97970, 0x4E8A55, 0xD0A23A, 0xC56F33])
        XCTAssertEqual(GlucoseRangePalette.Preset.vibrant.colors, [0xEF5350, 0xE57373, 0x81C784, 0xFFCA28, 0xFFA726])
        XCTAssertEqual(GlucoseRangePalette.Preset.aurora.colors, [0xF06292, 0xFF8A80, 0x4DB6AC, 0xFFD54F, 0xFF8A65])
        XCTAssertEqual(GlucoseRangePalette.Preset.gdh.colors, [0xFF0000, 0xFFDC00, 0x00FF00, 0xFFDC00, 0xFF0000])
        XCTAssertEqual(GlucoseRangePalette.Preset.colorBlind.colors?.count, 5)
        XCTAssertNil(GlucoseRangePalette.Preset.standard.colors)
    }

    func testOwnColoursReplaceTheirBandsOnlyAndRoundTrip() {
        let palette = GlucoseRangePalette(preset: .vibrant, custom: [.urgentLow: 0xD55E00, .inRange: 0x0056B4])
        XCTAssertEqual(palette.storageString, "vibrant;urgentLow=D55E00;inRange=0056B4")
        XCTAssertEqual(GlucoseRangePalette(storageString: palette.storageString), palette)
        XCTAssertEqual(GlucoseRangeBand.allCases.map { palette.rgb($0) }, [0xD55E00, 0xE57373, 0x0056B4, 0xFFCA28, 0xFFA726])
        XCTAssertFalse(palette.isStandard)
    }

    func testBrokenPartsOfAStoredStringAreIgnored() {
        let palette = GlucoseRangePalette(storageString: "gdh;high=zzz;low=12;medium=112233;inRange=00ff7f;=")
        XCTAssertEqual(palette, GlucoseRangePalette(preset: .gdh, custom: [.inRange: 0x00FF7F]))
    }

    func testChoosingAPresetDropsTheOwnColours() {
        var palette = GlucoseRangePalette(preset: .muted, custom: [.high: 0x123456])
        palette.choose(.aurora)
        XCTAssertEqual(palette, GlucoseRangePalette(preset: .aurora))
    }

    func testTheDotSizeStaysWithinGlucysLimits() {
        XCTAssertEqual(GlucoseDotScale.clamped(nil), 1)
        XCTAssertEqual(GlucoseDotScale.clamped(.nan), 1)
        XCTAssertEqual(GlucoseDotScale.clamped(0.1), 0.5)
        XCTAssertEqual(GlucoseDotScale.clamped(1.3), 1.3)
        XCTAssertEqual(GlucoseDotScale.clamped(9), 2)
    }
}

final class GlucoseChartDateJumpTests: XCTestCase {

    func testAChosenDayIsCentredOnItsNoonAndNeverPastNow() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Kyiv")!
        let now = Date(timeIntervalSince1970: 1798621200)
        func end(_ day: TimeInterval, hours: Double) -> TimeInterval {
            GlucoseChartScrollCoordinator.endDate(centredOn: Date(timeIntervalSince1970: day), visibleTimeInterval: hours * 3600,
                                                  now: now, calendar: calendar).timeIntervalSince1970
        }
        // 29 March 2026 starts summer time and 25 October ends it; the last day is today, before noon.
        XCTAssertEqual(end(1774737000, hours: 5), 1774783800)
        XCTAssertEqual(end(1792962000, hours: 24), 1792965600)
        XCTAssertEqual(end(1798581600, hours: 3), 1798621200)
    }
}

final class TreatmentDeletionTests: XCTestCase {

    func testAnUndoneDeletionIsSentAgainWhereNightscoutAlreadyRemovedIt() {
        // The deletion was not sent yet: the entry is as it was.
        XCTAssertTrue(TreatmentDeletion.uploadedAfterUndo(uploadedNow: false, wasUploaded: true))
        XCTAssertFalse(TreatmentDeletion.uploadedAfterUndo(uploadedNow: false, wasUploaded: false))
        // Nightscout already removed it: send it again.
        XCTAssertFalse(TreatmentDeletion.uploadedAfterUndo(uploadedNow: true, wasUploaded: true))
        XCTAssertFalse(TreatmentDeletion.uploadedAfterUndo(uploadedNow: true, wasUploaded: false))
    }
}

final class TreatmentUndoStateTests: XCTestCase {

    @MainActor func testASwipedAwayTreatmentCanBePutBack() async {
        let coreDataManager = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
        let entry = TreatmentEntry(date: Date(), value: 3, treatmentType: .Insulin, nightscoutEventType: nil, enteredBy: "Test",
                                   nsManagedObjectContext: coreDataManager.mainManagedObjectContext)
        entry.uploaded = true
        XCTAssertTrue(coreDataManager.saveChangesSynchronously())
        let model = TreatmentsViewModel(coreDataManager: coreDataManager)

        model.deleteTreatment(TreatmentSnapshot(treatmentEntry: entry))
        XCTAssertTrue(entry.treatmentdeleted)
        XCTAssertEqual(model.undoableDeletion?.wasUploaded, true)
        model.undoDeletion()

        XCTAssertFalse(entry.treatmentdeleted)
        XCTAssertTrue(entry.uploaded)
        XCTAssertNil(model.undoableDeletion)
        await model.reloadTask?.value
    }

    @MainActor func testTheEditorRemembersWhatItDeleted() {
        let coreDataManager = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
        let entry = TreatmentEntry(date: Date(), value: 20, treatmentType: .Carbs, nightscoutEventType: nil, enteredBy: "Test",
                                   nsManagedObjectContext: coreDataManager.mainManagedObjectContext)
        XCTAssertTrue(coreDataManager.saveChangesSynchronously())
        let editor = TreatmentEditorViewModel(coreDataManager: coreDataManager, treatmentToEdit: entry)

        XCTAssertTrue(editor.deleteTreatment())

        XCTAssertEqual(editor.deletion, TreatmentDeletion(objectID: entry.objectID, wasUploaded: false))
    }
}

/// `SettingsRelevance`: Settings hides what the current source and sensor cannot use.
final class SettingsRelevanceTests: XCTestCase {
    private func relevance(isMaster: Bool = true, source: FollowerDataSourceType = .nightscout,
                           sensor: CGMTransmitterType?, showsEverything: Bool = false) -> SettingsRelevance {
        SettingsRelevance(isMaster: isMaster, followerDataSource: source, cgmTransmitterType: sensor, showsEverything: showsEverything)
    }

    func testSensorSettingsFollowTheSensor() {
        let sibionics = relevance(sensor: .sibionics2)
        XCTAssertTrue(sibionics.showsSibionicsSetting(isSetUp: false))
        XCTAssertTrue(sibionics.showsMeterCalibration(isSetUp: false))
        XCTAssertFalse(sibionics.showsDexcomShareUpload(isSetUp: false))

        let dexcom = relevance(sensor: .dexcomG7)
        XCTAssertTrue(dexcom.showsDexcomShareUpload(isSetUp: false))
        XCTAssertFalse(dexcom.showsSibionicsSetting(isSetUp: false))
        XCTAssertFalse(dexcom.showsMeterCalibration(isSetUp: false))

        let noSensor = relevance(sensor: nil)
        XCTAssertFalse(noSensor.showsDexcomShareUpload(isSetUp: false))
        XCTAssertTrue(noSensor.showsDexcomShareUpload(isSetUp: true))
        XCTAssertTrue(noSensor.showsSibionicsSetting(isSetUp: true))
        XCTAssertTrue(noSensor.showsMeterCalibration(isSetUp: true))
    }

    func testFollowerIgnoresTheLastSensorAndShowAdvancedShowsEverything() {
        let follower = relevance(isMaster: false, sensor: .sibionics2)
        XCTAssertNil(follower.sensor)
        XCTAssertFalse(follower.showsSibionicsSetting(isSetUp: false))
        XCTAssertFalse(follower.showsOwnSensorSettings)
        XCTAssertFalse(follower.showsNightscoutGlucoseUpload)
        XCTAssertTrue(follower.showsRemoteIob(isSetUp: false))
        XCTAssertTrue(relevance(isMaster: false, source: .libreLinkUp, sensor: nil).showsNightscoutGlucoseUpload)
        XCTAssertFalse(relevance(isMaster: false, source: .libreLinkUp, sensor: nil).showsRemoteIob(isSetUp: false))
        XCTAssertFalse(relevance(sensor: .dexcom).showsRemoteIob(isSetUp: false))

        let everything = relevance(isMaster: false, sensor: nil, showsEverything: true)
        XCTAssertTrue(everything.showsDexcomShareUpload(isSetUp: false))
        XCTAssertTrue(everything.showsSibionicsSetting(isSetUp: false))
        XCTAssertTrue(everything.showsMeterCalibration(isSetUp: false))
        XCTAssertTrue(everything.showsOwnSensorSettings)
        XCTAssertTrue(everything.showsNightscoutGlucoseUpload)
        XCTAssertTrue(everything.showsAlarm(.notlooping, importsAIDStatus: false, hasActiveSensor: false, receivedBattery: nil))
    }

    func testAlarmsThatCannotFireAreLeftOut() {
        let master = relevance(sensor: .sibionics2)
        let follower = relevance(isMaster: false, sensor: .sibionics2)
        func shows(_ relevance: SettingsRelevance, _ kind: AlertKind, aid: Bool = false, activeSensor: Bool = false,
                   battery: AlertKind? = nil) -> Bool {
            relevance.showsAlarm(kind, importsAIDStatus: aid, hasActiveSensor: activeSensor, receivedBattery: battery)
        }
        XCTAssertTrue(shows(master, .sensorTransmitterFailure))
        XCTAssertTrue(shows(master, .calibration))
        XCTAssertTrue(shows(master, .batterylow))
        XCTAssertFalse(shows(master, .notlooping))
        XCTAssertFalse(shows(follower, .sensorTransmitterFailure))
        XCTAssertFalse(shows(follower, .calibration))
        XCTAssertTrue(shows(follower, .calibration, activeSensor: true))
        XCTAssertFalse(shows(follower, .batterylow))
        XCTAssertTrue(shows(follower, .batterylow, battery: .batterylow))
        XCTAssertTrue(shows(follower, .notlooping, aid: true))
        XCTAssertTrue(shows(follower, .low))
        XCTAssertTrue(shows(follower, .missedreading))
        XCTAssertTrue(shows(follower, .phonebatterylow))
    }

    func testAlarmListReadsTheStoredSettings() throws {
        let suite = "SettingsRelevanceTests"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.cgmTransmitterTypeAsString = CGMTransmitterType.sibionics2.rawValue

        let master = AlertKind.settingsAlertKinds(hasActiveSensor: false, defaults: defaults)
        XCTAssertTrue(master.contains(.sensorTransmitterFailure))
        XCTAssertTrue(master.contains(.batterylow))
        XCTAssertFalse(master.contains(.notlooping))

        defaults.isMaster = false
        let follower = AlertKind.settingsAlertKinds(hasActiveSensor: false, defaults: defaults)
        XCTAssertFalse(follower.contains(.sensorTransmitterFailure))
        XCTAssertFalse(follower.contains(.calibration))
        XCTAssertFalse(follower.contains(.batterylow))
        XCTAssertTrue(follower.contains(.low))

        defaults.transmitterBatteryInfo = .percentage(percentage: 20)
        XCTAssertTrue(AlertKind.settingsAlertKinds(hasActiveSensor: false, defaults: defaults).contains(.batterylow))
    }

    @MainActor
    func testDexcomShareRowFollowsTheSensor() throws {
        let suite = "SettingsRelevanceRowTests"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }
        func isShown() -> Bool? {
            SettingsViewGroupedSettingsViewModel.sharingAndServices(uploadDefaults: defaults)
                .settingsRows(sectionID: 0).first { $0.id == "sharingServices.dexcomShare" }?.isVisible
        }
        defaults.cgmTransmitterTypeAsString = CGMTransmitterType.sibionics2.rawValue
        XCTAssertEqual(isShown(), false)
        defaults.dexcomShareUploadSerialNumber = "AB12345678"
        XCTAssertEqual(isShown(), true)
        defaults.dexcomShareUploadSerialNumber = nil
        defaults.cgmTransmitterTypeAsString = CGMTransmitterType.dexcom.rawValue
        XCTAssertEqual(isShown(), true)
        // A Share follower has the account but cannot upload.
        defaults.isMaster = false
        defaults.followerDataSourceType = .dexcomShare
        defaults.dexcomShareAccountName = "test-account"
        XCTAssertEqual(isShown(), false)
    }
}

// MARK: - Now marker

/// The line at "now" on the Home chart with its IOB and COB capsules. Numbers from `tools/chart_now_marker_reference.py`,
/// a Python port of the same rules.
final class GlucoseChartNowMarkerTests: XCTestCase {

    private let plot = CGRect(x: 0, y: 0, width: 360, height: 400)
    private let sizes = [CGSize(width: 80, height: 22), CGSize(width: 60, height: 22)]

    private func placement(anchorX: CGFloat = 250, insulinY: CGFloat? = nil, carbsY: CGFloat? = nil,
                           obstacles: [CGRect] = []) -> GlucoseChartNowMarker.Placement {
        GlucoseChartNowMarker.placement(GlucoseChartNowMarker.Geometry(plot: plot, anchorX: anchorX, insulinY: insulinY,
                                                                       carbsY: carbsY, obstacles: obstacles, minimumX: 46),
                                        sizes: sizes)
    }

    private func assert(_ placement: GlucoseChartNowMarker.Placement, at origins: [CGPoint], line: ClosedRange<CGFloat>,
                        file: StaticString = #filePath, testLine: UInt = #line) {
        XCTAssertEqual(placement.capsules.map(\.origin), origins, file: file, line: testLine)
        XCTAssertEqual(placement.line, line, file: file, line: testLine)
    }

    func testTheCapsulesStandAtTheBottomLeftOfTheLine() {
        let result = placement(insulinY: 370, carbsY: 385)
        assert(result, at: [CGPoint(x: 164, y: 350), CGPoint(x: 184, y: 375)], line: 346...400)
        XCTAssertEqual(result.capsules.map(\.size), sizes)
    }

    func testTheLineReachesAboveTheInsulinDot() {
        assert(placement(insulinY: 300, carbsY: 385), at: [CGPoint(x: 164, y: 350), CGPoint(x: 184, y: 375)], line: 296...400)
    }

    func testReadingsUnderTheCapsulesPushThemUp() {
        let low = [CGRect(x: 196, y: 366, width: 8, height: 8), CGRect(x: 216, y: 368, width: 8, height: 8),
                   CGRect(x: 236, y: 372, width: 8, height: 8)]
        assert(placement(insulinY: 370, obstacles: low), at: [CGPoint(x: 164, y: 317), CGPoint(x: 184, y: 342)], line: 313...400)
    }

    func testWhatOnlyTouchesTheStackOrIsAboveItLeavesItAtTheBottom() {
        for obstacle in [CGRect(x: 246, y: 366, width: 8, height: 8), CGRect(x: 200, y: 200, width: 30, height: 44)] {
            assert(placement(obstacles: [obstacle]), at: [CGPoint(x: 164, y: 350), CGPoint(x: 184, y: 375)], line: 346...400)
        }
    }

    func testNearTheLeftEdgeTheCapsulesGoRightOfTheLineAndClearTheForecast() {
        assert(placement(anchorX: 80), at: [CGPoint(x: 86, y: 350), CGPoint(x: 86, y: 375)], line: 346...400)
        assert(placement(anchorX: 60, obstacles: [CGRect(x: 70, y: 366, width: 6, height: 6)]),
               at: [CGPoint(x: 66, y: 317), CGPoint(x: 66, y: 342)], line: 313...400)
    }

    func testWhenNeitherSideFitsTheyKeepClearOfTheLeftEdge() {
        let narrow = GlucoseChartNowMarker.Geometry(plot: CGRect(x: 0, y: 0, width: 130, height: 200), anchorX: 90,
                                                    obstacles: [], minimumX: 46)
        assert(GlucoseChartNowMarker.placement(narrow, sizes: [CGSize(width: 80, height: 22)]),
               at: [CGPoint(x: 46, y: 175)], line: 171...200)
    }

    func testWithNoFreePlaceTheyStayAtTheBottom() {
        assert(placement(obstacles: [CGRect(x: 150, y: 0, width: 100, height: 400)]),
               at: [CGPoint(x: 164, y: 350), CGPoint(x: 184, y: 375)], line: 346...400)
    }

    func testAnAnchorPastThePlotIsKeptInside() {
        let geometry = GlucoseChartNowMarker.Geometry(plot: plot, anchorX: 400, obstacles: [], minimumX: 46)
        assert(GlucoseChartNowMarker.placement(geometry, sizes: [CGSize(width: 70, height: 22)]),
               at: [CGPoint(x: 284, y: 375)], line: 371...400)
    }

    func testTheLineStandsAtAReadingUpToTenMinutesOld() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let ages: [TimeInterval?] = [nil, 180, 600, 601, -30]
        XCTAssertEqual(ages.map { age in
            now.timeIntervalSince(GlucoseChartNowMarker.anchorDate(latestReading: age.map { now.addingTimeInterval(-$0) }, now: now))
        }, [0, 180, 600, 0, 0])
    }

    /// The owner chose the insulin's own curve (2.9) over the general model (3.79) for the blue capsule.
    func testWhichIobTheCapsuleShows() {
        func iob(curves: Bool = true, isLocal: Bool = true, units: Double? = 2.9, hasDoses: Bool = true,
                 showsMetric: Bool = true, metric: Double? = 3.79) -> GlucoseChartNowMarker.Amount {
            GlucoseChartNowMarker.iob(curves: curves, isLocal: isLocal, curveUnits: units, hasDoses: hasDoses,
                                      showsMetric: showsMetric, metric: metric)
        }
        XCTAssertEqual(iob(), .value(2.9))
        XCTAssertEqual(iob(units: nil), .hidden)
        XCTAssertEqual(iob(units: 0, hasDoses: false, metric: nil), .value(0))
        XCTAssertEqual(iob(units: 0, hasDoses: false, showsMetric: false, metric: nil), .hidden)
        // Basal only: nothing counts toward IOB, but the capsule stays for the list it opens.
        XCTAssertEqual(iob(units: 0, showsMetric: false, metric: nil), .value(0))
        XCTAssertEqual(iob(curves: false, units: nil, hasDoses: false), .value(3.79))
        XCTAssertEqual(iob(curves: false, units: nil, hasDoses: false, metric: nil), .unavailable)
        XCTAssertEqual(iob(curves: false, showsMetric: false), .hidden)
        // A pump or AID system owns insulin on board, or the numbers are the main phone's.
        XCTAssertEqual(iob(isLocal: false, metric: 1.5), .value(1.5))
    }

    func testTheDotsAreReadFromTheDrawnCurve() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let curve = [(0.0, 1.0, 0), (300, 2, 0), (600, 4, 0), (1800, 3, 1), (2100, 1, 1)].map {
            GlucoseChartNowMarker.CurvePoint(date: start.addingTimeInterval($0.0), value: $0.1, segment: $0.2)
        }
        let values = [0.0, 150, 450, 700, 900, 1200, 1950, 2400, 2401, -300, -301].map {
            GlucoseChartNowMarker.value(at: start.addingTimeInterval($0), on: curve)
        }
        XCTAssertEqual(values, [1, 1.5, 3, 4, 4, nil, 2, 1, nil, 1, nil])
        XCTAssertNil(GlucoseChartNowMarker.value(at: start, on: []))
    }
}

// MARK: - New look of the lists, alarms and the sensor's device screen

final class TreatmentListTests: XCTestCase {
    /// 1 January 2027, 00:00 UTC.
    private let day = Date(timeIntervalSince1970: 1_798_761_600)
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }

    private let coreData = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)

    private func item(_ type: TreatmentType, _ value: Double, atMinute minute: Double) -> TreatmentListItem {
        let entry = TreatmentEntry(date: day.addingTimeInterval(minute * 60), value: value, treatmentType: type, nightscoutEventType: nil,
                                   enteredBy: nil, notes: nil, nsManagedObjectContext: coreData.mainManagedObjectContext)
        return .treatment(TreatmentSnapshot(treatmentEntry: entry))
    }

    func testCarbsAndABolusWithinTwentyMinutesAreAMeal() {
        let cards = TreatmentListCard.cards(of: [
            item(.Insulin, 1, atMinute: 800), item(.Carbs, 45, atMinute: 620), item(.Insulin, 4.5, atMinute: 600),
            item(.Carbs, 10, atMinute: 579), item(.Note, 0, atMinute: 500)
        ])
        XCTAssertEqual(cards.map(\.isMeal), [false, true, false])
        XCTAssertEqual(cards.map(\.items.count), [1, 2, 2])
    }

    func testPartsOfTheDayAreNewestFirstWithWhatWasTaken() {
        let sections = TreatmentListSection.sections(of: [
            item(.Carbs, 30, atMinute: 1205), item(.Insulin, 2.5, atMinute: 1200), item(.BasalInjection, 12, atMinute: 1100),
            item(.Carbs, 20, atMinute: 400), item(.BgCheck, 110, atMinute: 390)
        ], calendar: calendar, now: day.addingTimeInterval(1202 * 60))
        XCTAssertEqual(sections.map(\.part), [.evening, .morning])
        // The carbs of 20:05 are planned for later than "now" and do not count yet.
        var evening = TreatmentTotals(), morning = TreatmentTotals()
        evening.bolus = 2.5
        evening.basal = 12
        morning.carbs = 20
        XCTAssertEqual(sections.map(\.totals), [evening, morning])
        XCTAssertNil(TreatmentTotals().text)
        // Bolus and basal insulin are two parts of the text, never one number.
        XCTAssertEqual(evening.text?.components(separatedBy: " · ").count, 2)
        XCTAssertEqual(evening.text?.contains(TreatmentTotals.amount(14.5)), false)
    }

    func testAPartOfTheDaySaysWhichDosesAreHidden() {
        let hidden = [item(.Insulin, 0.3, atMinute: 1210), item(.Insulin, 0.2, atMinute: 1190), item(.Insulin, 0.4, atMinute: 100)].compactMap(\.snapshot)
        let sections = TreatmentListSection.sections(of: [item(.Insulin, 2.5, atMinute: 1200), item(.Carbs, 20, atMinute: 400)],
                                                     hidden: hidden, calendar: calendar, now: day.addingTimeInterval(1440 * 60))
        XCTAssertEqual(sections.map(\.part), [.evening, .morning])
        XCTAssertEqual(sections[0].totals.bolus, 2.5)
        XCTAssertEqual(sections[0].hiddenTotals.bolus, 0.5, accuracy: 0.0001)
        XCTAssertEqual(sections[1].hiddenTotals, TreatmentTotals())
    }

    func testTheAgeOfTheSensorValueOnTheCalibrationScreen() {
        func value(secondsOld: TimeInterval) -> SensorManagementEnteredBgValue {
            SensorManagementEnteredBgValue(rawValue: "100", valueInMgDl: 100, timeStamp: day.addingTimeInterval(-secondsOld), now: day)
        }
        let limit = ActiveSensorStatus.staleAfter
        XCTAssertFalse(value(secondsOld: limit).isOld)
        XCTAssertTrue(value(secondsOld: limit + 1).isOld)
        XCTAssertEqual(value(secondsOld: 25 * 60 + 59).minutesOld, 25)
        XCTAssertEqual(value(secondsOld: -30).minutesOld, 0)
    }
}

final class GlucoseListTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    private func defaults() throws -> UserDefaults {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "GlucoseListTests"))
        defaults.removePersistentDomain(forName: "GlucoseListTests")
        return defaults
    }

    func testTheLineChangesColourWithTheRangeAndBreaksAtASilence() throws {
        let points = [(0.0, 100.0), (5, 110), (10, 200), (15, 120), (36, 125), (58, 130)].map {
            DayGlucosePoint(date: start.addingTimeInterval($0.0 * 60), mgDl: $0.1)
        }
        let runs = DayGlucoseCurve.runs(of: points, defaults: try defaults())
        XCTAssertEqual(runs.map(\.band), [.inRange, .high, .inRange, .inRange])
        // A run starts at the last point of the one before it, so that the line has no holes; 22 minutes break it.
        XCTAssertEqual(runs.map { $0.points.map(\.mgDl) }, [[100, 110], [110, 200], [200, 120, 125], [130]])
    }

    func testEpisodesAreRunsOnOneSideOfTheRange() {
        // Newest first.
        let minutes = [60.0, 55, 50, 45, 40, 10, 5]
        let bands: [GlucoseRangeBand] = [.low, .urgentLow, .inRange, .high, .low, .low, .urgentHigh]
        let ranges = BgReadingsDay.episodeRanges(dates: minutes.map { start.addingTimeInterval($0 * 60) }, bands: bands)
        XCTAssertEqual(ranges.map { $0.0 }, [0..<2, 3..<4, 4..<5, 5..<6, 6..<7])
        XCTAssertEqual(ranges.map { $0.1 }, [.low, .high, .low, .low, .high])
    }

    func testTheSensorStatusTurnsSilentAfterElevenMinutes() {
        var status = ActiveSensorStatus(startDate: start, expiryDate: start.addingTimeInterval(14 * 86400),
                                        warmupEnd: start.addingTimeInterval(3600), lastReadingAt: nil)
        func phase(_ minutes: Double) -> ActiveSensorStatus.Phase { status.phase(at: start.addingTimeInterval(minutes * 60)) }
        XCTAssertEqual(phase(59), .warmingUp(until: start.addingTimeInterval(3600)))
        XCTAssertEqual(phase(71), .waitingForFirstReading)
        XCTAssertEqual(phase(72), .silent(minutes: 12))
        status.lastReadingAt = start.addingTimeInterval(100 * 60)
        XCTAssertEqual(phase(111), .reading(minutesAgo: 11))
        XCTAssertEqual(phase(112), .silent(minutes: 12))
        XCTAssertEqual(status.remainingFraction(at: start.addingTimeInterval(7 * 86400)), 0.5)
        status.startDate = nil
        XCTAssertEqual(phase(0), .notStarted)
    }

    func testTheWorseOfTrendAndNoiseDecidesWhetherToCalibrate() {
        func level(_ trend: CalibrationReadinessLevel, _ noise: CalibrationReadinessLevel) -> CalibrationReadinessLevel {
            CalibrationReadiness(stableTrend: .init(level: trend, detail: ""), sensorNoise: .init(level: noise, detail: "")).conditionsLevel
        }
        XCTAssertEqual([level(.good, .good), level(.good, .caution), level(.bad, .caution), level(.good, .bad)], [.good, .caution, .bad, .bad])
    }
}

/// Numbers from a Python port of the same arithmetic.
final class AlarmSettingsLookTests: XCTestCase {
    func testAPeriodLastsUntilTheNextOne() {
        let steps = AlarmDayLine.steps(of: [(start: 0, mgDl: 70, sound: .silent), (start: 420, mgDl: 80, sound: .on), (start: 1380, mgDl: 70, sound: .off)])
        XCTAssertEqual(steps.map(\.end), [420, 1380, 1440])
        XCTAssertEqual(steps.map(\.sound), [.silent, .on, .off])
    }

    func testMinusAndPlusMoveTheShownValueByOneStep() {
        func step(_ value: Int, _ isMgDl: Bool) -> [Int?] { [true, false].map { AlertKind.low.steppedValue(from: value, up: $0, isMgDl: isMgDl) } }
        XCTAssertEqual(step(70, true), [71, 69])
        XCTAssertEqual(step(70, false), [72, 68])
        XCTAssertEqual(step(180, false), [182, 178])
        XCTAssertEqual(step(399, true), [nil, 398])
        var value = 70, shown = [Double]()
        for _ in 0..<8 {
            value = AlertKind.low.steppedValue(from: value, up: true, isMgDl: false) ?? 0
            shown.append(Double(value).mgDlToMmol(mgDl: false).round(toDecimalPlaces: 1))
        }
        XCTAssertEqual(shown, [4.0, 4.1, 4.2, 4.3, 4.4, 4.5, 4.6, 4.7])
        XCTAssertEqual(AlertKind.missedreading.steppedValue(from: 30, up: true, isMgDl: true), 35)
        XCTAssertNil(AlertKind.missedreading.steppedValue(from: 5, up: false, isMgDl: true))
    }

    func testHowOftenTheLimitWasPassed() {
        let readings: [(minute: Int, mgDl: Double)] = [(10, 80), (20, 68), (30, 72), (40, 66), (50, 85), (60, 69), (70, 0), (80, 90)]
        func times(_ minutes: Range<Int>) -> Int? { AlertKind.low.timesPast(limitMgDl: 70, readings: readings, minutes: minutes, isMgDl: true) }
        // 72 is not back by the margin of 9 mg/dL, so 66 belongs to the same episode.
        XCTAssertEqual(times(0..<1440), 2)
        // An episode under way when the period starts sounds in it.
        XCTAssertEqual(times(35..<1440), 2)
        XCTAssertEqual(times(0..<45), 1)
        XCTAssertEqual(AlertKind.high.timesPast(limitMgDl: 180, readings: [(10, 185), (20, 175), (30, 186), (40, 171), (50, 181)],
                                                minutes: 0..<1440, isMgDl: true), 2)
        XCTAssertNil(AlertKind.fastdrop.timesPast(limitMgDl: 70, readings: readings, minutes: 0..<1440, isMgDl: true))
    }

    func testThePeriodsFillTheStrip() {
        let widths = AlertEntryEditorView.widths(of: [420, 960, 60], total: 320)
        for (width, expected) in zip(widths, [98.8333, 169.3333, 51.8333]) { XCTAssertEqual(width, expected, accuracy: 0.001) }
        XCTAssertEqual(AlertEntryEditorView.widths(of: Array(repeating: 1, count: 10), total: 320), Array(repeating: 32, count: 10))
    }
}

final class BluetoothPeripheralDetailGroupTests: XCTestCase {
    private func section(_ id: String, _ rows: [String]) -> BluetoothPeripheralDetailSection {
        BluetoothPeripheralDetailSection(id: id, title: id, footer: id, rows: rows.map {
            BluetoothPeripheralDetailRow(id: $0, title: $0, detail: nil, detailIndicator: nil, detailSymbol: nil, detailLineLimit: 1,
                                         showsDisclosure: false, isEnabled: true, toggle: nil, action: nil)
        })
    }

    func testNoRowOfASibionicsSensorIsLost() {
        let sections = [
            section("bluetooth", ["name", "connection-date", "signal-strength"]),
            section("sibionics-device-info", ["sibionics-battery", "something-new"]),
            section("sibionics2-settings", ["sibionics-glucose-model", "sibionics2-probe-code", "sibionics2-reset", "sibionics2-auto-reset"]),
            section("sibionics-connection-log", ["sibionics-log-0"]),
            section("next-sensor", ["next"])
        ]
        let (screen, groups) = BluetoothPeripheralDetailGroup.make(from: sections)
        XCTAssertEqual(screen.map(\.id), ["next-sensor"])
        XCTAssertEqual(groups.map(\.kind), [.algorithm, .code, .sensorData, .log, .reset])
        XCTAssertEqual(groups.map { $0.rows.map(\.id) }, [
            ["sibionics-glucose-model"], ["sibionics2-probe-code"], ["name", "sibionics-battery", "something-new"],
            ["connection-date", "signal-strength", "sibionics-log-0"], ["sibionics2-reset", "sibionics2-auto-reset"]
        ])
        XCTAssertEqual(Set(screen.flatMap(\.rows).map(\.id) + groups.flatMap(\.rows).map(\.id)), Set(sections.flatMap(\.rows).map(\.id)))
        // The settings' footer explains the reset and stands with it alone.
        XCTAssertEqual(groups.first { $0.kind == .reset }?.sections.first?.footer, "sibionics2-settings")
        XCTAssertNil(groups.first { $0.kind == .algorithm }?.sections.first?.footer)
    }

    func testOtherDevicesKeepTheirSections() {
        let sections = [section("bluetooth", ["name"]), section("libre-2", ["serial"])]
        let (screen, groups) = BluetoothPeripheralDetailGroup.make(from: sections)
        XCTAssertEqual(screen.map(\.id), ["bluetooth", "libre-2"])
        XCTAssertTrue(groups.isEmpty)
    }
}

final class BgReadingStepTests: XCTestCase {
    func testTheStepsAddUpToTheShownValue() {
        let steps = BgReadingStep.steps(raw: 150, calibrated: 160, isCalibrated: true, adjusted: 158, smoothed: 155, final: 155, isMgDl: false)
        XCTAssertEqual(steps.map(\.kind), [.raw, .calibration, .adjustment, .smoothing])
        XCTAssertEqual(steps.map(\.value), [8.3, 8.9, 8.8, 8.6])
        XCTAssertEqual(steps.map(\.change), [nil, 0.6, -0.1, -0.2])
        XCTAssertEqual(steps.map(\.isApplied), [true, true, true, true])
    }

    func testAnUnusedStepChangesNothingAndAMissingRawValueIsNotShown() {
        let steps = BgReadingStep.steps(raw: 0, calibrated: 160, isCalibrated: false, adjusted: nil, smoothed: nil, final: 160, isMgDl: true)
        XCTAssertEqual(steps.map(\.value), [nil, 160, 160, 160])
        XCTAssertEqual(steps.map(\.change), [nil, nil, 0, 0])
        XCTAssertEqual(steps.map(\.isApplied), [true, false, false, false])
    }

    @MainActor func testTheCurveEndsNowForANewReading() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let old = now.addingTimeInterval(-10_000), new = now.addingTimeInterval(-60)
        XCTAssertEqual(BgReadingsDetailView.curveInterval(around: old, now: now),
                       DateInterval(start: old.addingTimeInterval(-7_200), end: old.addingTimeInterval(7_200)))
        XCTAssertEqual(BgReadingsDetailView.curveInterval(around: new, now: now), DateInterval(start: new.addingTimeInterval(-7_200), end: now))
    }

    func testTheLongestSilence() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func at(_ minutesAgo: Double) -> Date { now.addingTimeInterval(-minutesAgo * 60) }
        XCTAssertEqual(BluetoothSignalStrengthView.longestSilence(of: [at(40), at(35), at(15), at(10), at(5)], until: now, period: 300),
                       DateInterval(start: at(35), end: at(15)))
        // The silence may still last.
        XCTAssertEqual(BluetoothSignalStrengthView.longestSilence(of: [at(40), at(35), at(30)], until: now, period: 300),
                       DateInterval(start: at(30), end: now))
        // One reading late by two minutes is no silence.
        XCTAssertNil(BluetoothSignalStrengthView.longestSilence(of: [at(17), at(10), at(5)], until: now, period: 300))
        XCTAssertNil(BluetoothSignalStrengthView.longestSilence(of: [], until: now, period: 300))
    }
}

final class AddDeviceTests: XCTestCase {
    private let sensorTypes = BluetoothPeripheralType.allCases.filter { $0.category() == .CGM && $0 != .Libre2Gen2Type }

    func testEverySensorIsInOneBrandAndTheInternationalGs3ComesFirst() {
        let all = SensorChoice.choices(for: sensorTypes)
        XCTAssertEqual(all.count, sensorTypes.count + 1)
        XCTAssertEqual(Set(all.map(\.id)).count, all.count)
        let byBrand = SensorBrand.allCases.flatMap { brand in SensorChoice.choices(for: sensorTypes.filter { SensorBrand($0) == brand }) }
        XCTAssertEqual(Set(byBrand), Set(all))
        XCTAssertEqual(SensorChoice.choices(for: [.sibionicsGs3ChinaType]).map(\.isInternationalGs3), [true, false])
    }

    func testASearchByTheNameOnTheBox() {
        func found(_ search: String) -> Set<BluetoothPeripheralType> {
            Set(SensorChoice.choices(for: sensorTypes).filter { $0.matches(search) }.map(\.type))
        }
        XCTAssertEqual(found("libre 3"), [.Libre3Type])
        XCTAssertEqual(found("stelo"), [.DexcomG7Type])
        XCTAssertEqual(found("  ONE+ "), [.DexcomG7Type])
        XCTAssertEqual(found("accu-chek"), [.smartGuideType])
        XCTAssertEqual(found("nothing like this"), [])
    }

    func testAMeterIsFoundByTheNameOnTheBox() {
        for name in ["contour", "OneTouch", "one touch verio", "accu-chek", "CareSens", "glucomen", "satellite"] {
            XCTAssertTrue(SensorChoice.matches(name, in: AddDeviceView.meterNames), name)
        }
        XCTAssertFalse(SensorChoice.matches("libre", in: AddDeviceView.meterNames))
    }

    func testTheSourceOfTheReadingsNamesTheSensor() {
        XCTAssertEqual(SensorChoice(source: "Dexcom ONE+")?.type, .DexcomG7Type)
        XCTAssertEqual(SensorChoice(source: "Dexcom ONE")?.type, .DexcomType)
        XCTAssertEqual(SensorChoice(source: "Libre 2 Plus EU")?.type, .Libre2Type)
        XCTAssertEqual(SensorChoice(source: "Sibionics GS3"), SensorChoice(type: .Sibionics1Type, isInternationalGs3: true))
        XCTAssertEqual(SensorChoice(source: "Sibionics GS3 China")?.type, .sibionicsGs3ChinaType)
        XCTAssertNil(SensorChoice(source: "Something else"))
        for type in CGMTransmitterType.allCases {
            XCTAssertNotNil(SensorChoice(source: type.detailedDescription(transmitterID: nil)), type.rawValue)
        }
    }

    func testUsedTypesAreNewestFirstAndSavedOnesFollow() {
        func day(_ number: Double) -> Date { Date(timeIntervalSince1970: number * 86_400) }
        let used = UsedSensorType.make(sensors: [
            ("Libre 2 EU", day(10), false), ("Sibionics 2", day(20), false), ("Sibionics 2", day(40), true), ("?", day(50), false)
        ], savedTypes: [SensorChoice(type: .Sibionics2Type), SensorChoice(type: .iCanType)])
        XCTAssertEqual(used.map(\.choice.type), [.Sibionics2Type, .Libre2Type, .iCanType])
        XCTAssertEqual(used.map(\.count), [2, 1, 0])
        XCTAssertEqual(used.map(\.isWornNow), [true, false, false])
        XCTAssertEqual(used.map(\.lastStart), [day(40), day(10), nil])
    }

    func testOnlyAPrimaryG7AsksForTheCode() {
        XCTAssertEqual(AddDeviceProgress.mode(.DexcomG7Type, .primary), AddDeviceProgress(step: 1, count: 3))
        XCTAssertEqual(AddDeviceProgress.mode(.DexcomG7Type, .coexistence), AddDeviceProgress(step: 1, count: 2))
        XCTAssertEqual(AddDeviceProgress.search(.DexcomG7Type, .primary), AddDeviceProgress(step: 3, count: 3))
        XCTAssertEqual(AddDeviceProgress.search(.DexcomType, .primary), AddDeviceProgress(step: 2, count: 2))
    }
}

final class PensAndMetersTests: XCTestCase {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
        return calendar
    }()
    /// 2026-12-08 12:00 UTC.
    private let now = Date(timeIntervalSince1970: 1_796_731_200)

    func testWhatIsMissingTodayFromABasalPen() {
        func note(_ dose: TimeInterval?, _ read: TimeInterval?, _ kind: NovoPenPenKind = .basal) -> NovoPenActivity.BasalNote? {
            NovoPenActivity(lastDose: dose.map { .init(units: 14, date: now.addingTimeInterval(-$0 * 3600)) },
                            lastRead: read.map { now.addingTimeInterval(-$0 * 3600) })
                .basalNote(kind: kind, now: now, calendar: calendar)
        }
        XCTAssertEqual(note(14, 13), .notReadToday)
        XCTAssertEqual(note(14, 1), .noDoseToday)
        XCTAssertNil(note(3, 1))
        XCTAssertNil(note(nil, nil))
        XCTAssertNil(note(14, 13, .bolus))
    }

    func testTheNearestMealWithinHalfAnHour() {
        let meals = [-40.0, -25, 10].map { NovoPenDoseImporter.Meal(date: now.addingTimeInterval($0 * 60), carbs: abs($0)) }
        XCTAssertEqual(NovoPenDoseImporter.Meal.nearest(to: now, in: meals)?.carbs, 10)
        XCTAssertEqual(NovoPenDoseImporter.Meal.nearest(to: now.addingTimeInterval(-1_800), in: meals)?.carbs, 25)
        XCTAssertNil(NovoPenDoseImporter.Meal.nearest(to: now.addingTimeInterval(2_460), in: meals))
    }
}

final class WatchBigNumberTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private func at(_ minutesAgo: Double) -> Date { now.addingTimeInterval(-minutesAgo * 60) }

    func testThePeriodIsNamedOnlyForItsOwnChange() {
        // 155 and 153 mg/dL are 8.6 and 8.5 mmol/L.
        XCTAssertEqual(WatchBigNumber.changePeriod(dates: [at(1), at(6)], values: [155, 153], changeInUserUnit: 0.1, isMgDl: false), 5)
        XCTAssertEqual(WatchBigNumber.changePeriod(dates: [at(1), at(2)], values: [155, 153], changeInUserUnit: 2, isMgDl: true), 1)
        // The iPhone took the change from a reading that it did not send.
        XCTAssertNil(WatchBigNumber.changePeriod(dates: [at(1), at(6)], values: [155, 153], changeInUserUnit: 1, isMgDl: true))
        XCTAssertNil(WatchBigNumber.changePeriod(dates: [at(1), at(31)], values: [155, 153], changeInUserUnit: 2, isMgDl: true))
        XCTAssertNil(WatchBigNumber.changePeriod(dates: [at(1)], values: [155], changeInUserUnit: 0, isMgDl: true))
    }

    func testTheLastHourBreaksAtASilence() {
        let parts = WatchBigNumber.lastHour(dates: [at(2), at(7), at(30), at(35), at(61)], values: [150, 148, 9, 140, 130], now: now)
        // The value 9 is an error of the sensor, and the oldest reading is over an hour old.
        XCTAssertEqual(parts.map { $0.map(\.value) }, [[140], [148, 150]])
    }
}
