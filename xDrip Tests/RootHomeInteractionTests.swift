//
//  RootHomeInteractionTests.swift
//  xdripTests
//
//  Created by Paul Plant on 9/8/26.
//  Copyright © 2026 Johan Degraeve. All rights reserved.
//

import SwiftUI
import XCTest
@testable import xdrip

final class RootHomeInteractionTests: XCTestCase {

    @MainActor
    func testLandscapeChartDefersBackgroundReadingsAndReloadsSelectedDay() async {
        let core = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
        let sync = NightscoutSyncManager(coreDataManager: core, messageHandler: nil)
        let model = LandscapeChartStateModel(coreDataManager: core, nightscoutSyncManager: sync)
        model.moveBackOneDay()
        let yesterday = model.selectedDate
        let date = yesterday.addingTimeInterval(.hours(12))

        func chart(_ phase: ScenePhase, revision: Int) -> some View {
            Color.clear
                .modifier(LandscapeChartRefresh(stateModel: model, revision: revision))
                .environment(\.scenePhase, phase)
        }

        let host = UIHostingController(rootView: chart(.active, revision: 0))
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 874, height: 402))
        window.rootViewController = host
        window.isHidden = false
        defer { window.isHidden = true }

        let loaded = expectation(description: "Selected day loaded")
        let initial = model.$displayedDate.first { $0 == yesterday }.sink { _ in loaded.fulfill() }
        await fulfillment(of: [loaded], timeout: 5)
        initial.cancel()
        host.rootView = chart(.background, revision: 0)
        host.view.layoutIfNeeded()

        let reading = BgReading(timeStamp: date, sensor: nil, calibration: nil, rawData: 125,
                                deviceName: "Test", nsManagedObjectContext: core.mainManagedObjectContext)
        reading.calculatedValue = 125
        XCTAssertTrue(core.saveChangesSynchronously())
        let deferred = expectation(description: "No background publication")
        deferred.isInverted = true
        let background = model.$chartState.dropFirst().sink { _ in deferred.fulfill() }
        host.rootView = chart(.background, revision: 1)
        await fulfillment(of: [deferred], timeout: 0.3)
        background.cancel()

        let refreshed = expectation(description: "Backfill visible on return")
        let foreground = model.$chartState.first { $0.bgReadingDates.contains(date) }.sink { _ in refreshed.fulfill() }
        host.rootView = chart(.inactive, revision: 1)
        host.view.layoutIfNeeded()
        host.rootView = chart(.active, revision: 1)
        await fulfillment(of: [refreshed], timeout: 5)
        foreground.cancel()
        XCTAssertEqual(model.displayedDate, yesterday)
    }

    func testOriginalChartPeekReplacesEveryPointWithoutChangingTheSourceState() {
        let latest = Date()
        let earlier = latest.addingTimeInterval(-300)
        var source = GlucoseChartState.empty(startDate: earlier, endDate: latest)
        source.bgReadingDates = [earlier, latest]
        source.bgReadingValues = [110, 122]
        source.additionalBgReadingDataSets = [
            GlucoseChartDataSet(bgReadingValues: [112, 130], bgReadingDates: [earlier, latest],
                                seriesIdentifier: "original", lineColor: nil, pointColor: nil,
                                lineWidth: 0, dash: [], showLine: false, showPoints: true,
                                pointSizeMultiplier: 1, pointBorderColor: nil, pointBorderSizeMultiplier: nil)
        ]

        let peek = source.displayingOriginalReadings(peekColor: .white, overlay: false)
        XCTAssertTrue(peek.bgReadingValues.isEmpty)
        XCTAssertTrue(peek.bgReadingDates.isEmpty)
        XCTAssertEqual(peek.additionalBgReadingDataSets.first?.bgReadingValues, [112, 130])
        XCTAssertEqual(peek.additionalBgReadingDataSets.first?.bgReadingDates, [earlier, latest])
        XCTAssertEqual(source.bgReadingValues, [110, 122])
        XCTAssertEqual(source.displayingOriginalReadings(peekColor: nil, overlay: false).bgReadingValues, [110, 122])
        XCTAssertTrue(source.displayingOriginalReadings(peekColor: nil, overlay: false).additionalBgReadingDataSets.isEmpty)
    }

    func testIPadLayoutClassRespondsToWindowWidth() {
        XCTAssertEqual(IPadLayoutClass.resolve(isPad: false, width: 1_366, usesAccessibilityText: false), .compact)
        XCTAssertEqual(IPadLayoutClass.resolve(isPad: true, width: 500, usesAccessibilityText: false), .compact)
        XCTAssertEqual(IPadLayoutClass.resolve(isPad: true, width: 744, usesAccessibilityText: false), .regular)
        XCTAssertEqual(IPadLayoutClass.resolve(isPad: true, width: 1_024, usesAccessibilityText: false), .wide)
    }

    func testIPadLayoutClassUsesCompactCompositionForAccessibilityText() {
        XCTAssertEqual(IPadLayoutClass.resolve(isPad: true, width: 1_366, usesAccessibilityText: true), .compact)
    }

    func testIPadOrientationPolicyAllowsAllTabsToRotate() {
        XCTAssertEqual(
            RootOrientationPolicy.supportedOrientations(isPad: true, isHome: false, allowsHomeRotation: false),
            .all
        )
        XCTAssertEqual(
            RootOrientationPolicy.supportedOrientations(isPad: false, isHome: false, allowsHomeRotation: true),
            .portrait
        )
    }

    func testChartRangesStepShorterWithoutWrapping() {
        XCTAssertNil(RootHomeChartRange.threeHours.nextShorterRange)
        XCTAssertEqual(RootHomeChartRange.fiveHours.nextShorterRange, .threeHours)
        XCTAssertEqual(RootHomeChartRange.eightHours.nextShorterRange, .fiveHours)
        XCTAssertEqual(RootHomeChartRange.twelveHours.nextShorterRange, .eightHours)
        XCTAssertEqual(RootHomeChartRange.twentyFourHours.nextShorterRange, .twelveHours)
    }

    func testChartRangesStepLongerWithoutWrapping() {
        XCTAssertEqual(RootHomeChartRange.threeHours.nextLongerRange, .fiveHours)
        XCTAssertEqual(RootHomeChartRange.fiveHours.nextLongerRange, .eightHours)
        XCTAssertEqual(RootHomeChartRange.eightHours.nextLongerRange, .twelveHours)
        XCTAssertEqual(RootHomeChartRange.twelveHours.nextLongerRange, .twentyFourHours)
        XCTAssertNil(RootHomeChartRange.twentyFourHours.nextLongerRange)
    }

    func testStatisticsPeriodOptionsUseFullLocalizedLabels() {
        XCTAssertEqual(RootHomeStatisticsPeriod.options, [0, 1, 7, 30, 90])
        XCTAssertEqual(RootHomeStatisticsPeriod.title(for: 0), Texts_Common.today)
        XCTAssertEqual(RootHomeStatisticsPeriod.title(for: 1), "1 \(Texts_Common.day)")
        XCTAssertEqual(RootHomeStatisticsPeriod.title(for: 7), "7 \(Texts_Common.days)")
        XCTAssertEqual(RootHomeStatisticsPeriod.title(for: 30), "30 \(Texts_Common.days)")
        XCTAssertEqual(RootHomeStatisticsPeriod.title(for: 90), "90 \(Texts_Common.days)")
    }

    /// The Home sensor bar starts at, and keeps, its current progress: `presentationProgress` is what it
    /// shows for a state and the user's elapsed/countdown preference (0.25 and 0.75 are exact in binary).
    func testSensorLifetimeProgressFollowsTheCountdownPreference() {
        var elapsed = RootHomeSensorState()
        elapsed.progress = 0.25
        elapsed.countsDown = false

        var countdown = RootHomeSensorState()
        countdown.progress = 0.75
        countdown.countsDown = true

        // state and preference agree: the value is shown as it is
        XCTAssertEqual(RootHomeSensorLifetimeView.presentationProgress(elapsed, preferSensorCountdown: false), 0.25)
        XCTAssertEqual(RootHomeSensorLifetimeView.presentationProgress(countdown, preferSensorCountdown: true), 0.75)

        // the preference changed before Home refreshed its state: the same sensor age, mirrored
        XCTAssertEqual(RootHomeSensorLifetimeView.presentationProgress(elapsed, preferSensorCountdown: true), 0.75)
        XCTAssertEqual(RootHomeSensorLifetimeView.presentationProgress(countdown, preferSensorCountdown: false), 0.25)
    }

    func testSensorLifetimeProgressIsClamped() {
        var beyondEnd = RootHomeSensorState()
        beyondEnd.progress = 1.5
        beyondEnd.countsDown = false

        var beforeStart = RootHomeSensorState()
        beforeStart.progress = -0.5
        beforeStart.countsDown = false

        XCTAssertEqual(RootHomeSensorLifetimeView.presentationProgress(beyondEnd, preferSensorCountdown: false), 1)
        XCTAssertEqual(RootHomeSensorLifetimeView.presentationProgress(beyondEnd, preferSensorCountdown: true), 0)
        XCTAssertEqual(RootHomeSensorLifetimeView.presentationProgress(beforeStart, preferSensorCountdown: false), 0)
        XCTAssertEqual(RootHomeSensorLifetimeView.presentationProgress(beforeStart, preferSensorCountdown: true), 1)
    }

    func testCareLinkSensorIndicatorUsesHomeLifetimeThresholds() {
        let expired = ConstantsHomeView.careLinkSensorIndicator(remainingMinutes: 0)
        let urgent = ConstantsHomeView.careLinkSensorIndicator(
            remainingMinutes: Int(ConstantsHomeView.sensorProgressViewUrgentInMinutes)
        )
        let warning = ConstantsHomeView.careLinkSensorIndicator(
            remainingMinutes: Int(ConstantsHomeView.sensorProgressViewWarningInMinutes)
        )
        let normal = ConstantsHomeView.careLinkSensorIndicator(
            remainingMinutes: Int(ConstantsHomeView.sensorProgressViewWarningInMinutes) + 1
        )

        XCTAssertEqual(expired.systemImage, "sensor.tag.radiowaves.forward.fill")
        XCTAssertEqual(urgent.systemImage, expired.systemImage)
        XCTAssertEqual(warning.systemImage, expired.systemImage)
        XCTAssertEqual(normal.systemImage, expired.systemImage)
        XCTAssertEqual(expired.color, ConstantsAppColors.sensorExpired)
        XCTAssertEqual(urgent.color, ConstantsAppColors.sensorUrgent)
        XCTAssertEqual(warning.color, ConstantsAppColors.sensorWarning)
        XCTAssertEqual(normal.color, ConstantsAppColors.normal)
    }

    func testBatteryIndicatorMatchesLoopStatusBuckets() {
        XCTAssertNil(ConstantsHomeView.batteryIndicator(percent: nil))
        XCTAssertEqual(ConstantsHomeView.batteryIndicator(percent: 10)?.color, ConstantsAppColors.urgent)
        XCTAssertEqual(ConstantsHomeView.batteryIndicator(percent: 11)?.color, ConstantsAppColors.warning)
        XCTAssertEqual(ConstantsHomeView.batteryIndicator(percent: 26)?.color, ConstantsAppColors.secondaryText)
        XCTAssertEqual(ConstantsHomeView.batteryIndicator(percent: 66)?.color, ConstantsAppColors.secondaryText)
        XCTAssertEqual(ConstantsHomeView.batteryIndicator(percent: 91)?.color, ConstantsAppColors.secondaryText)

        if #available(iOS 17.0, *) {
            XCTAssertEqual(ConstantsHomeView.batteryIndicator(percent: 10)?.systemImage, "battery.0percent")
            XCTAssertEqual(ConstantsHomeView.batteryIndicator(percent: 11)?.systemImage, "battery.25percent")
            XCTAssertEqual(ConstantsHomeView.batteryIndicator(percent: 26)?.systemImage, "battery.50percent")
            XCTAssertEqual(ConstantsHomeView.batteryIndicator(percent: 66)?.systemImage, "battery.75percent")
            XCTAssertEqual(ConstantsHomeView.batteryIndicator(percent: 91)?.systemImage, "battery.100percent")
        }
    }
}

final class RootHomeStatisticsEasterEggTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Madrid")!
        return calendar
    }

    private func date(_ month: Int, _ day: Int, hour: Int = 16, minute: Int = 0, year: Int = 2026) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    private func easterEgg(_ date: Date, days: Int = 0, low: Double = 0, inRange: Double = 100,
                            high: Double = 0, enabled: Bool = true) -> RootHomeStatisticsEasterEgg? {
        RootHomeStatisticsEasterEggPolicy.easterEgg(low: low, inRange: inRange, high: high,
            days: days, now: date, calendar: calendar, enabled: enabled)
    }

    func testRequiresExactInRangeData() {
        let now = date(9, 10)
        XCTAssertEqual(easterEgg(now), .sunglasses)
        XCTAssertNil(easterEgg(now, low: 0.1, inRange: 99.9))
        XCTAssertNil(easterEgg(now, inRange: 99.9, high: 0.1))
        XCTAssertNil(easterEgg(now, inRange: 0))
        XCTAssertNil(easterEgg(now, inRange: .nan))
        XCTAssertNil(easterEgg(now, enabled: false))
    }

    func testTodayThresholdAndMidnight() {
        XCTAssertNil(easterEgg(date(9, 10, hour: 15, minute: 59)))
        XCTAssertEqual(easterEgg(date(9, 10)), .sunglasses)
        XCTAssertEqual(easterEgg(date(9, 10, hour: 23, minute: 59)), .sunglasses)
        XCTAssertNil(easterEgg(date(9, 11, hour: 0)))
        for days in [1, 7, 30, 90] {
            XCTAssertEqual(easterEgg(date(9, 10, hour: 0), days: days), .sunglasses)
        }
    }

    func testSeasonalDatesAndAdjacentDays() {
        for (month, day, expected) in [
            (1, 1, RootHomeStatisticsEasterEgg.newYear),
            (1, 2, .sunglasses),
            (10, 30, .sunglasses), (10, 31, .halloween), (11, 1, .sunglasses),
            (12, 22, .sunglasses), (12, 23, .christmas), (12, 31, .christmas)
        ] {
            XCTAssertEqual(easterEgg(date(month, day)), expected)
            XCTAssertNil(easterEgg(date(month, day, hour: 15)))
            XCTAssertEqual(easterEgg(date(month, day, hour: 0), days: 7), expected)
        }
        XCTAssertEqual(easterEgg(date(1, 1, year: 2027), days: 7), .newYear)
    }

    func testThresholdUsesWallClockAcrossDaylightSavingChanges() {
        for (month, day) in [(3, 29), (10, 25)] {
            XCTAssertNil(easterEgg(date(month, day, hour: 15, minute: 59)))
            XCTAssertEqual(easterEgg(date(month, day)), .sunglasses)
        }
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        XCTAssertNil(RootHomeStatisticsEasterEggPolicy.easterEgg(low: 0, inRange: 100, high: 0,
            days: 0, now: date(9, 10), calendar: utc))
    }

    func testLoadingClearsEasterEggAndTimeRefreshDoesNotRestoreIt() {
        let model = RootHomeStateModel()
        model.updateStatistics(StatisticsManager.Statistics(lowStatisticValue: 0, highStatisticValue: 0,
            inRangeStatisticValue: 100, averageStatisticValue: 100, gmiPercentage: 5,
            cVStatisticValue: 0, lowLimitForTIR: 70, highLimitForTIR: 180, numberOfDaysUsed: 1))
        model.updateStatisticsEasterEgg(days: 0, now: date(9, 10), calendar: calendar)
        XCTAssertEqual(model.state.statistics.easterEgg, .sunglasses)
        model.setStatisticsLoading()
        XCTAssertNil(model.state.statistics.easterEgg)
        model.updateStatisticsEasterEgg(days: 0, now: date(9, 10), calendar: calendar)
        XCTAssertNil(model.state.statistics.easterEgg)
    }

    func testTimeRefreshHandlesForegroundReturnAndSeasonChange() {
        let model = RootHomeStateModel()
        model.updateStatistics(StatisticsManager.Statistics(lowStatisticValue: 0, highStatisticValue: 0,
            inRangeStatisticValue: 100, averageStatisticValue: 100, gmiPercentage: 5,
            cVStatisticValue: 0, lowLimitForTIR: 70, highLimitForTIR: 180, numberOfDaysUsed: 1))
        model.updateStatisticsEasterEgg(days: 0, now: date(9, 10, hour: 15), calendar: calendar)
        XCTAssertNil(model.state.statistics.easterEgg)
        model.updateStatisticsEasterEgg(days: 0, now: date(9, 10), calendar: calendar)
        XCTAssertEqual(model.state.statistics.easterEgg, .sunglasses)
        model.updateStatisticsEasterEgg(days: 0, now: date(9, 11, hour: 0), calendar: calendar)
        XCTAssertNil(model.state.statistics.easterEgg)
        model.updateStatisticsEasterEgg(days: 7, now: date(12, 31), calendar: calendar)
        XCTAssertEqual(model.state.statistics.easterEgg, .christmas)
        model.updateStatisticsEasterEgg(days: 7, now: date(1, 1, hour: 0, year: 2027), calendar: calendar)
        XCTAssertEqual(model.state.statistics.easterEgg, .newYear)
    }

    func testRequestContextRejectsChangedPeriodRangeDayAndTimeZone() {
        func context(days: Int = 0, range: Int = 0, low: Double = 70, high: Double = 180,
                     now: Date, calendar: Calendar) -> RootHomeStatisticsContext {
            RootHomeStatisticsContext(days: days, range: range, lowLimit: low, highLimit: high,
                isMgDl: true, now: now, calendar: calendar)
        }
        let now = date(9, 10)
        let original = context(now: now, calendar: calendar)
        XCTAssertEqual(original, context(now: date(9, 10, hour: 23), calendar: calendar))
        XCTAssertNotEqual(original, context(now: date(9, 11, hour: 0), calendar: calendar))
        XCTAssertNotEqual(original, context(days: 7, now: now, calendar: calendar))
        XCTAssertNotEqual(original, context(range: 1, now: now, calendar: calendar))
        XCTAssertNotEqual(original, context(high: 140, now: now, calendar: calendar))
        XCTAssertNotEqual(original, context(low: 80, now: now, calendar: calendar))
        var utc = calendar
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        XCTAssertNotEqual(original, context(now: now, calendar: utc))
        XCTAssertEqual(context(days: 7, now: now, calendar: calendar),
                       context(days: 7, now: date(9, 11), calendar: calendar))
    }
}

// MARK: - Appearance (Settings > Appearance)

/// Numbers from tools/appearance_reference.py (Europe/Kyiv; sun times agree with astral within two minutes).
final class AppearancePolicyTests: XCTestCase {
    private var kyiv: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Kyiv")!
        return calendar
    }

    private func at(_ epoch: TimeInterval) -> Date { Date(timeIntervalSince1970: epoch) }

    private var noon: Date { at(1_798_797_600) } // 2027-01-01 12:00
    private var tenPM: Date { at(1_798_833_600) } // 2027-01-01 22:00

    private var scheduled: AppearanceConfiguration {
        var configuration = AppearanceConfiguration()
        configuration.isAutomatic = true
        return configuration
    }

    func testDarkIsTheDefaultLook() {
        let configuration = AppearanceConfiguration()
        XCTAssertEqual(AppearancePolicy.theme(for: configuration, at: noon, calendar: kyiv), .dark)
        XCTAssertFalse(configuration.isAutomatic)
        XCTAssertFalse(configuration.followsSystem)
    }

    func testCustomHoursAndTheNextChange() {
        let cases: [(at: TimeInterval, theme: AppearanceTheme, next: TimeInterval, nextTheme: AppearanceTheme)] = [
            (1_798_779_540, .dark, 1_798_779_600, .light), // 06:59
            (1_798_779_600, .light, 1_798_830_000, .dark), // 07:00
            (1_798_829_940, .light, 1_798_830_000, .dark), // 20:59
            (1_798_830_000, .dark, 1_798_866_000, .light) // 21:00
        ]
        for entry in cases {
            XCTAssertEqual(AppearancePolicy.theme(for: scheduled, at: at(entry.at), calendar: kyiv), entry.theme, "\(entry.at)")
            XCTAssertEqual(AppearancePolicy.nextChange(for: scheduled, after: at(entry.at), calendar: kyiv),
                           AppearanceChange(date: at(entry.next), theme: entry.nextTheme), "\(entry.at)")
        }
    }

    func testLightHoursPastMidnightAndEqualHours() {
        var configuration = scheduled
        configuration.lightStartMinutes = 22 * 60
        configuration.darkStartMinutes = 6 * 60
        let halfPastEleven = at(1_798_839_000)
        XCTAssertEqual(AppearancePolicy.theme(for: configuration, at: halfPastEleven, calendar: kyiv), .light)
        XCTAssertEqual(AppearancePolicy.nextChange(for: configuration, after: halfPastEleven, calendar: kyiv),
                       AppearanceChange(date: at(1_798_862_400), theme: .dark))
        XCTAssertEqual(AppearancePolicy.theme(for: configuration, at: noon, calendar: kyiv), .dark)
        XCTAssertEqual(AppearancePolicy.nextChange(for: configuration, after: noon, calendar: kyiv),
                       AppearanceChange(date: tenPM, theme: .light))
        configuration.lightStartMinutes = 8 * 60
        configuration.darkStartMinutes = 8 * 60
        XCTAssertEqual(AppearancePolicy.theme(for: configuration, at: noon, calendar: kyiv), .light)
        XCTAssertNil(AppearancePolicy.nextChange(for: configuration, after: noon, calendar: kyiv))
    }

    func testSunriseAndSunset() {
        let day = SolarTimes.day(containing: at(1_798_711_200), location: AppearanceLocation(latitude: 50.45, longitude: 30.52))
        guard case .normal(let sunrise, let sunset) = day else { return XCTFail("\(day)") }
        XCTAssertEqual(sunrise.timeIntervalSince1970, 1_798_696_780, accuracy: 2)
        XCTAssertEqual(sunset.timeIntervalSince1970, 1_798_725_830, accuracy: 2)
        let tromso = AppearanceLocation(latitude: 69.65, longitude: 18.96)
        XCTAssertEqual(SolarTimes.day(containing: at(1_813_572_000), location: tromso), .alwaysUp) // 21 June
        XCTAssertEqual(SolarTimes.day(containing: at(1_798_714_800), location: tromso), .alwaysDown) // 31 December
    }

    func testSunsetToSunrise() {
        var configuration = scheduled
        configuration.scheduleKind = .sunsetToSunrise
        // Without a place the custom hours apply.
        XCTAssertFalse(configuration.usesSunTimes)
        XCTAssertEqual(AppearancePolicy.theme(for: configuration, at: at(1_798_711_200), calendar: kyiv), .light)
        configuration.location = AppearanceLocation(latitude: 50.45, longitude: 30.52)
        let midday = at(1_798_711_200) // 31 December 12:00
        XCTAssertEqual(AppearancePolicy.theme(for: configuration, at: midday, calendar: kyiv), .light)
        let sunset = AppearancePolicy.nextChange(for: configuration, after: midday, calendar: kyiv)
        XCTAssertEqual(sunset?.theme, .dark)
        XCTAssertEqual(sunset?.date.timeIntervalSince1970 ?? 0, 1_798_725_830, accuracy: 2)
        let evening = at(1_798_740_000) // 31 December 20:00
        XCTAssertEqual(AppearancePolicy.theme(for: configuration, at: evening, calendar: kyiv), .dark)
        let sunrise = AppearancePolicy.nextChange(for: configuration, after: evening, calendar: kyiv)
        XCTAssertEqual(sunrise?.theme, .light)
        XCTAssertEqual(sunrise?.date.timeIntervalSince1970 ?? 0, 1_798_783_179, accuracy: 2)
        configuration.location = AppearanceLocation(latitude: 69.65, longitude: 18.96)
        XCTAssertEqual(AppearancePolicy.theme(for: configuration, at: at(1_813_572_000), calendar: kyiv), .light)
        XCTAssertNil(AppearancePolicy.nextChange(for: configuration, after: at(1_813_572_000), calendar: kyiv))
    }

    func testATappedLookHoldsUntilTheNextChange() {
        var configuration = scheduled
        configuration.select(.light, at: tenPM, calendar: kyiv)
        XCTAssertEqual(configuration.overrideTheme, .light)
        XCTAssertEqual(configuration.overrideUntil, at(1_798_866_000)) // 07:00 on 2 January
        XCTAssertEqual(AppearancePolicy.theme(for: configuration, at: at(1_798_837_200), calendar: kyiv), .light) // 23:00
        XCTAssertEqual(AppearancePolicy.scheduledTheme(for: configuration, at: at(1_798_837_200), calendar: kyiv), .dark)
        XCTAssertEqual(AppearancePolicy.theme(for: configuration, at: at(1_798_871_400), calendar: kyiv), .light) // 08:30
        configuration.select(.dark, at: tenPM, calendar: kyiv)
        XCTAssertNil(configuration.overrideTheme)
        XCTAssertTrue(configuration.isAutomatic)
    }

    func testAutomaticAndSameAsIPhoneExcludeEachOther() {
        var configuration = scheduled
        configuration.setFollowsSystem(true, shown: .dark)
        XCTAssertFalse(configuration.isAutomatic)
        XCTAssertNil(AppearancePolicy.theme(for: configuration, at: noon, calendar: kyiv))
        configuration.setFollowsSystem(false, shown: .light)
        XCTAssertEqual(AppearancePolicy.theme(for: configuration, at: noon, calendar: kyiv), .light)
        configuration.setFollowsSystem(true, shown: .light)
        configuration.select(.dark, at: noon, calendar: kyiv)
        XCTAssertFalse(configuration.followsSystem)
        XCTAssertEqual(configuration.theme, .dark)
        configuration.setFollowsSystem(true, shown: .dark)
        configuration.setAutomatic(true, shown: .dark)
        XCTAssertFalse(configuration.followsSystem)
        XCTAssertEqual(AppearancePolicy.theme(for: configuration, at: noon, calendar: kyiv), .light)
        configuration.setAutomatic(false, shown: .light)
        XCTAssertEqual(AppearancePolicy.theme(for: configuration, at: tenPM, calendar: kyiv), .light)
    }

    func testSettingsSurviveARoundTrip() {
        let suite = "AppearancePolicyTests"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = AppearanceStore(defaults: defaults)
        XCTAssertEqual(store.configuration, AppearanceConfiguration())
        var configuration = scheduled
        configuration.scheduleKind = .sunsetToSunrise
        configuration.lightStartMinutes = 6 * 60 + 30
        configuration.darkStartMinutes = 20 * 60
        configuration.location = AppearanceLocation(latitude: 49.84, longitude: 24.03)
        configuration.select(.light, at: tenPM, calendar: kyiv)
        store.save(configuration)
        XCTAssertEqual(store.configuration, configuration)
        configuration.location = nil
        configuration.clearOverride()
        store.save(configuration)
        XCTAssertNil(defaults.object(forKey: AppearanceStore.Key.latitude))
        XCTAssertNil(defaults.object(forKey: AppearanceStore.Key.overrideTheme))
        XCTAssertEqual(store.configuration, configuration)
    }
}

/// The phone's Home: how much data the statistics rest on, the bar's parts, lengths of time and the values written
/// beside the chart's line. The expected numbers were computed by running this code with Swift on Linux and by hand.
final class RootHomePhoneLayoutTests: XCTestCase {

    private let start = Date(timeIntervalSince1970: 1_800_000_000)
    private let plot = CGRect(x: 0, y: 0, width: 360, height: 400)

    private func minute(_ value: Int) -> Date { start.addingTimeInterval(TimeInterval(value * 60)) }

    // MARK: Statistics

    func testHoursOfDataLeaveOutTheGaps() {
        XCTAssertEqual(StatisticsManager.hoursOfData(dates: []), 0)
        XCTAssertEqual(StatisticsManager.hoursOfData(dates: [start]), 0)
        // One hour of five-minute readings, four hours without, then half an hour of one-minute readings.
        var dates: [Date] = stride(from: 0, through: 60, by: 5).map { minute($0) }
        dates += stride(from: 300, through: 330, by: 1).map { minute($0) }
        XCTAssertEqual(StatisticsManager.hoursOfData(dates: dates), 1.5, accuracy: 0.0001)
        // Fifteen minutes still join two readings, sixteen do not.
        XCTAssertEqual(StatisticsManager.hoursOfData(dates: [minute(0), minute(15), minute(31)]), 0.25, accuracy: 0.0001)
    }

    func testLittleDataAndGMI() {
        // A new sensor in the evening, and a full morning.
        XCTAssertTrue(RootHomeStatisticsCoverage.isLittle(hours: 1, period: 21))
        XCTAssertFalse(RootHomeStatisticsCoverage.isLittle(hours: 7.5, period: 8))
        // The first hours after midnight are little even without a gap.
        XCTAssertTrue(RootHomeStatisticsCoverage.isLittle(hours: 2, period: 2))
        XCTAssertFalse(RootHomeStatisticsCoverage.showsGMI(hours: 7.5, period: 8))
        XCTAssertTrue(RootHomeStatisticsCoverage.showsGMI(hours: 20, period: 24))
        XCTAssertFalse(RootHomeStatisticsCoverage.showsGMI(hours: 100, period: 168))
        XCTAssertTrue(RootHomeStatisticsCoverage.showsGMI(hours: 120, period: 168))
    }

    @MainActor
    func testRangeBarWidths() {
        XCTAssertEqual(RootHomeRangeBar.widths(shares: [0, 0, 0], total: 100), [0, 0, 0])
        XCTAssertEqual(RootHomeRangeBar.widths(shares: [0, 100, 0], total: 100), [0, 100, 0])
        XCTAssertEqual(RootHomeRangeBar.widths(shares: [0, 75, 25], total: 104), [0, 75, 25])
        // One percent low keeps five points, and the largest part gives them.
        let widths = RootHomeRangeBar.widths(shares: [1, 74, 25], total: 108)
        XCTAssertEqual(widths[0], 5, accuracy: 0.0001)
        XCTAssertEqual(widths[1], 70, accuracy: 0.0001)
        XCTAssertEqual(widths[2], 25, accuracy: 0.0001)
    }

    // MARK: Sensor time

    func testLengthsOfTimeUseOneUnit() {
        XCTAssertEqual(RootHomeDuration.components(minutes: 21.96 * 24 * 60), DateComponents(day: 22))
        XCTAssertEqual(RootHomeDuration.components(minutes: 48 * 60), DateComponents(day: 2))
        XCTAssertEqual(RootHomeDuration.components(minutes: 47 * 60), DateComponents(hour: 47))
        XCTAssertEqual(RootHomeDuration.components(minutes: 62), DateComponents(hour: 1))
        XCTAssertEqual(RootHomeDuration.components(minutes: 59), DateComponents(minute: 59))
        XCTAssertEqual(RootHomeDuration.components(minutes: -5), DateComponents(minute: 0))
        XCTAssertTrue(RootHomeDuration.text(minutes: 22 * 24 * 60, style: .full).contains("22"))
        XCTAssertTrue(RootHomeDuration.text(minutes: 30 * 60, style: .full).contains("30"))
    }

    // MARK: Glucose

    func testArrowSymbols() {
        var state = RootHomeGlucoseState()
        XCTAssertEqual(state.arrowSymbols, [])
        state.slopeArrow = "\u{2192}"
        XCTAssertEqual(state.arrowSymbols, ["arrow.right"])
        state.slopeArrow = "\u{2193}\u{2193}"
        XCTAssertEqual(state.arrowSymbols, ["arrow.down", "arrow.down"])
    }

    func testForecastEndFollowsTheVisibleSpan() {
        var plots = GlucoseChartExperimentalPlots()
        XCTAssertNil(plots.shownForecastEnd(from: minute(-180), to: start, now: start))
        plots.prediction = (0...24).map { GlucoseChartExperimentalPlots.PredictionPoint(date: minute($0 * 5), mgDl: 150 - Double($0) * 2) }
        // A quarter of three hours is 45 minutes, which is nine steps.
        XCTAssertEqual(plots.shownForecastEnd(from: minute(-180), to: start, now: start)?.date, minute(45))
        XCTAssertEqual(plots.shownForecastEnd(from: minute(-180), to: start, now: start)?.mgDl ?? 0, 132, accuracy: 0.0001)
        // At least half an hour, and never past the forecast itself.
        XCTAssertEqual(plots.shownForecastEnd(from: minute(-60), to: start, now: start)?.date, minute(30))
        XCTAssertEqual(plots.shownForecastEnd(from: minute(-1440), to: start, now: start)?.date, minute(120))
        // Scrolled back, no forecast is drawn.
        XCTAssertNil(plots.shownForecastEnd(from: minute(-400), to: minute(-220), now: start))
    }

    // MARK: Values beside the line

    private func extreme(_ kind: GlucoseChartExtremes.Kind, at point: CGPoint, line: [CGPoint] = [], avoiding: [CGRect] = []) -> CGRect {
        GlucoseChartHomeLabels.extremeFrame(kind, at: point, text: "14.4", plot: plot, line: line, avoiding: avoiding)
    }

    func testTheHighestValueStandsAboveItsReadingAndTheLowestBelow() {
        // "14.4" is 3 + 3 * 7.4 + 3.6 = 28.8 points wide and 14 high.
        let highest = extreme(.highest, at: CGPoint(x: 100, y: 60))
        XCTAssertEqual(highest.minX, 85.6, accuracy: 0.001)
        XCTAssertEqual(highest.maxY, 55, accuracy: 0.001)
        XCTAssertEqual(highest.width, 28.8, accuracy: 0.001)
        XCTAssertEqual(extreme(.lowest, at: CGPoint(x: 100, y: 300)).minY, 305, accuracy: 0.001)
    }

    func testAValueMovesBesideItsReadingToKeepTheLineAndOtherLabelsVisible() {
        let point = CGPoint(x: 200, y: 60)
        let name = CGRect(x: 150, y: 30, width: 90, height: 20)
        let left = extreme(.highest, at: point, avoiding: [name])
        XCTAssertEqual(left.maxX, 191, accuracy: 0.001)
        XCTAssertEqual(left.midY, 60, accuracy: 0.001)
        let right = extreme(.highest, at: point, line: [CGPoint(x: 180, y: 62)], avoiding: [name])
        XCTAssertEqual(right.minX, 209, accuracy: 0.001)
    }

    func testValuesStayInsideThePlot() {
        for point in [CGPoint(x: 0, y: 2), CGPoint(x: 360, y: 398), CGPoint(x: 359, y: 1)] {
            XCTAssertTrue(plot.contains(extreme(.highest, at: point)))
            XCTAssertTrue(plot.contains(extreme(.lowest, at: point)))
        }
    }

    func testTheForecastValueKeepsOffTheLine() {
        let end = CGPoint(x: 340, y: 200)
        func frame(_ line: [CGPoint]) -> CGRect {
            GlucoseChartHomeLabels.forecastFrame(end: end, text: "4.8", plot: plot, line: line, avoiding: [])
        }
        // Steep: level with the end. Flat: under it. Rising gently: over it.
        XCTAssertEqual(frame([CGPoint(x: 320, y: 160), CGPoint(x: 330, y: 180), end]).midY, 200, accuracy: 0.001)
        XCTAssertEqual(frame([CGPoint(x: 320, y: 200), CGPoint(x: 330, y: 200), end]).minY, 205, accuracy: 0.001)
        XCTAssertEqual(frame([CGPoint(x: 315, y: 212), CGPoint(x: 325, y: 206), end]).maxY, 195, accuracy: 0.001)
    }

    func testTheSensorNameStandsLeftOfItsLineUnlessTheEdgeIsNear() {
        // "new sensor" is 10 * 6 + 14 = 74 points wide.
        XCTAssertEqual(GlucoseChartHomeLabels.sensorStartFrame(lineX: 200, text: "new sensor", plot: plot),
                       CGRect(x: 120, y: 4, width: 74, height: 20))
        XCTAssertEqual(GlucoseChartHomeLabels.sensorStartFrame(lineX: 50, text: "new sensor", plot: plot),
                       CGRect(x: 56, y: 4, width: 74, height: 20))
    }

    func testNoiseIsNamedOnlyWhereTheWordFits() {
        func frame(_ start: CGFloat, _ end: CGFloat, _ taken: [CGRect] = []) -> CGRect? {
            GlucoseChartHomeLabels.noiseFrame(from: start, to: end, text: "noise", plot: plot, avoiding: taken)
        }
        XCTAssertEqual(frame(100, 160), CGRect(x: 113, y: 3, width: 34, height: 14))
        XCTAssertNil(frame(100, 130))
        XCTAssertNil(frame(100, 160, [CGRect(x: 90, y: 4, width: 74, height: 20)]))
    }
}

/// The alarm pill names what is silent and until when, and the sensor pill stands out on its last day.
final class RootHomePillTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func snoozed(_ title: String, _ minutes: Double) -> RootHomeAlarmPill.Snoozed {
        RootHomeAlarmPill.Snoozed(title: title, until: now.addingTimeInterval(minutes * 60))
    }

    /// Times are written as minutes from now.
    private func pill(_ status: AlertSnoozeStatus, _ snoozed: [RootHomeAlarmPill.Snoozed] = [], allMinutes: Double? = nil) -> RootHomeAlarmPill {
        RootHomeAlarmPill(status: status, snoozed: snoozed, allUntil: allMinutes.map { now.addingTimeInterval($0 * 60) }, now: now,
                          time: { "T\(Int($0.timeIntervalSince(self.now) / 60))" })
    }

    func testOneSnoozedAlarmIsNamedWithItsTime() {
        let one = pill(.notUrgent, [snoozed("High", 70)])
        XCTAssertEqual(one.title, "High")
        XCTAssertEqual(one.detail, String(format: Texts_HomeView.silentUntilFormat, "T70"))
    }

    func testSeveralSnoozedAlarmsAreCountedAndAllAreSpoken() {
        let two = pill(.urgent, [snoozed("Low", 580), snoozed("High", 70)])
        XCTAssertEqual(two.title, String(format: Texts_HomeView.alarmsSilentCountFormat, 2))
        XCTAssertEqual(two.detail, String(format: Texts_HomeView.untilTwoTimesFormat, "T70", "T580"))
        XCTAssertTrue(two.spokenDetail.contains("Low"))
        XCTAssertTrue(two.spokenDetail.contains("High"))
        XCTAssertEqual(pill(.urgent, [snoozed("Low", 70), snoozed("High", 70)]).detail, String(format: Texts_HomeView.untilFormat, "T70"))
        XCTAssertEqual(pill(.urgent, [snoozed("A", 90), snoozed("B", 30), snoozed("C", 60)]).detail,
                       String(format: Texts_HomeView.untilLastFormat, "T90"))
    }

    func testWithoutNamesThePillSaysWhatItDidBefore() {
        XCTAssertEqual(pill(.inactive, [snoozed("High", 70)]).detail, Texts_HomeView.alarmsNotSnoozed)
        // The snooze of the only alarm has just ended.
        XCTAssertEqual(pill(.notUrgent, [snoozed("High", -1)]).detail, Texts_HomeView.alarmsSomeSnoozed)
        XCTAssertEqual(pill(.allSnoozed, allMinutes: 45).detail, String(format: Texts_HomeView.untilFormat, "T45"))
        XCTAssertEqual(pill(.allSnoozed).detail, Texts_HomeView.alarmsAllSnoozed)
    }

    func testTheSensorsLastDay() {
        XCTAssertFalse(RootHomeSensorState.isLastDay(minutesLeft: 24 * 60 + 1))
        XCTAssertTrue(RootHomeSensorState.isLastDay(minutesLeft: 24 * 60))
        XCTAssertTrue(RootHomeSensorState.isLastDay(minutesLeft: 1))
        // It has ended, and the pill says that.
        XCTAssertFalse(RootHomeSensorState.isLastDay(minutesLeft: 0))
    }
}

/// The landscape chart's lane with IOB, COB and the doses of the day.
final class LandscapeTherapyLaneTests: XCTestCase {
    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Kyiv")!
        return calendar
    }()

    func testOnlyTheLargerOfTwoCloseDosesShowsItsAmount() {
        let doses = AGPTherapyLane.doses([(700, 1.5), (480, 4.5), (500, 6), (900, 2)])
        XCTAssertEqual(doses.map(\.minute), [480, 500, 700, 900])
        XCTAssertEqual(doses.map(\.showsAmount), [false, true, true, true])
        // The same size: the earlier one.
        XCTAssertEqual(AGPTherapyLane.doses([(480, 4), (500, 4)]).map(\.showsAmount), [true, false])
        XCTAssertTrue(AGPTherapyLane.doses([]).isEmpty)
    }

    func testCurvesShareOneScaleAndNegativeInsulinStaysAtZero() {
        func points(_ amounts: [Double]) -> [AGPTherapyLane.Point] {
            amounts.enumerated().map { AGPTherapyLane.Point(id: $0.offset, minute: Double($0.offset), amount: $0.element, segment: 0) }
        }
        let gramsPerUnit = ConstantsGlucoseChartSwiftUI.therapyPlotCarbsPerInsulinUnit
        let lane = AGPTherapyLane(iob: points([-0.5, 2, 6]), cob: points([gramsPerUnit * 8]))
        XCTAssertEqual(lane.maximumUnits, 8, accuracy: 1e-9)
        XCTAssertEqual(AGPTherapyLane.share(of: 6, isIOB: true, maximumUnits: 8), 0.75, accuracy: 1e-9)
        XCTAssertEqual(AGPTherapyLane.share(of: gramsPerUnit * 8, isIOB: false, maximumUnits: 8), 1, accuracy: 1e-9)
        XCTAssertEqual(AGPTherapyLane.share(of: -0.5, isIOB: true, maximumUnits: 8), 0)
        // A small amount does not fill the lane.
        XCTAssertEqual(AGPTherapyLane(iob: points([0.3])).maximumUnits, 4)
        XCTAssertTrue(AGPTherapyLane().isEmpty)
    }

    func testPointsKeepTheSecondsAndLeaveOutOtherDays() throws {
        let day = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 31)))
        let series = [
            TherapyChartPoint(date: day.addingTimeInterval(-60), amount: 1, segment: 0),
            TherapyChartPoint(date: day.addingTimeInterval(8 * 3600 + 30), amount: 2, segment: 1)
        ]
        let points = LandscapeTherapy.points(series, on: day, calendar: calendar)
        XCTAssertEqual(points.count, 1)
        XCTAssertEqual(try XCTUnwrap(points.first).minute, 480.5, accuracy: 1e-6)
        XCTAssertEqual(points.first?.segment, 1)
    }

    func testAMissingLoopValueBreaksTheCurve() {
        func point(_ minute: Int, _ iob: Double?) -> GlucoseReportLoopalyzerPoint {
            GlucoseReportLoopalyzerPoint(minuteOfDay: minute, glucoseMgDl: nil, scheduledBasalRate: nil, basalDeltaRate: nil, iob: iob, cob: nil)
        }
        let points = LandscapeTherapy.points([point(0, 1), point(15, nil), point(30, 2), point(45, 3)], amount: \.iob)
        XCTAssertEqual(points.map(\.minute), [7.5, 37.5, 52.5])
        XCTAssertEqual(points.map(\.segment), [0, 1, 1])
    }

    func testFourteenDaysCanBeChosen() {
        XCTAssertEqual(LandscapeComparisonPeriod.allCases.map(\.rawValue), [0, 3, 7, 14, 30, 60, 90])
    }
}
