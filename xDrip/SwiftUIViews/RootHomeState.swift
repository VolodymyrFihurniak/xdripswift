//
//  RootHomeState.swift
//  xdrip
//
//  Created by Paul Plant on 11/7/26.
//  Copyright © 2026 Johan Degraeve. All rights reserved.
//

import Foundation
import SwiftUI

// MARK: - Presentation State

/// Complete presentation state for the SwiftUI home screen.
///
/// The values are independent of any individual view and can be shared by portrait and landscape.
struct RootHomeState {

    var glucose = RootHomeGlucoseState()
    var pump = RootHomePumpState()
    var loop = RootHomeLoopState()
    var statistics = RootHomeStatisticsState()
    var sensor = RootHomeSensorState()
    var sensorNoise = RootHomeSensorNoiseState()
    var dataSource = RootHomeDataSourceState()
    var visibility = RootHomeVisibilityState()
    var controls = RootHomeControlsState()
    var isScreenLocked = false
    var usesScreenLockNightLayout = false
    var chartRevision = 0
    var chartResetToNowRevision = 0
    var meterImportRevision = 0

}

/// Formatted glucose value, age and delta shown by portrait and landscape Home views.
struct RootHomeGlucoseState {
    var valueText = "---"
    var valueColor = ConstantsAppColors.disabledText
    var valueHasStrikethrough = false
    var minutesText = ""
    var minutesAgoText = ""
    var minutesColor = ConstantsAppColors.primaryText
    var deltaText = ""
    var deltaUnitText = ""
    var deltaColor = ConstantsAppColors.primaryText
    var liveSmoothedReadingDate: Date?
    // The phone's Home shows the parts apart: the number, its arrow, the range in words and the age.
    var numberText = "---"
    var slopeArrow = ""
    var statusText = ""
    var statusColor = ConstantsAppColors.secondaryText
    var ageText = ""
    /// A reading young enough to act on is shown.
    var isFresh = false

    /// The arrow as SF Symbols, twice for a fast change.
    var arrowSymbols: [String] {
        slopeArrow.compactMap { Self.arrowSymbolNames[$0] }
    }

    private static let arrowSymbolNames: [Character: String] = [
        "\u{2191}": "arrow.up", "\u{2197}": "arrow.up.right", "\u{2192}": "arrow.right",
        "\u{2198}": "arrow.down.right", "\u{2193}": "arrow.down"
    ]

    /// "just now", or "5 min ago".
    static func ageText(minutes: Int) -> String {
        minutes < 1 ? Texts_HomeView.justNow : String(format: Texts_HomeView.minutesAgo, minutes)
    }
}

/// Pump metrics displayed beside the current glucose reading.
struct RootHomePumpState {
    var basal = RootHomeMetricState(title: "Basal", value: "-")
    var reservoir = RootHomeMetricState(title: Texts_HomeView.pumpReservoir, value: "-")
    var battery = RootHomeMetricState(title: Texts_HomeView.pumpBattery, value: "-")
    // A missing site-change date means there is no CAGE row to display.
    var cage: RootHomeMetricState? = nil
    var isHistorical = false
}

/// Loop status and optional uploader-battery presentation.
struct RootHomeLoopState {
    var iob = RootHomeMetricState(title: "IOB", value: "- U")
    var cob = RootHomeMetricState(title: "COB", value: "- g")
    var showsCOB = true
    var showsIOB = true
    var showsAIDStatus = true
    var therapyMetrics: TherapyMetricsSnapshot? = nil
    var statusTitle = "-"
    // Carry the shared symbol into the Home strip, landscape and night-lock views without string lookups.
    var statusSymbol: AIDStatusSymbol?
    var statusColor = ConstantsAppColors.secondaryText
    var statusTimeAgo = ""
    var showsStatusTimeAgo = false
    var showsActivityIndicator = false
    var showsUploaderBattery = false
    var uploaderBatterySystemImage = "battery.75"
    var uploaderBatteryColor = ConstantsAppColors.primaryText
    var isHistorical = false
}

// we removed the original easter egg during the SwiftUI migration, but users asked for it back.
// let's bring back the sunglasses and Christmas present, with a few more seasonal surprises.
/// a little surprise when all available readings are in range
enum RootHomeStatisticsEasterEgg: String, CaseIterable {
    case sunglasses = "😎"
    case newYear = "🥳"
    case halloween = "🎃"
    case christmas = "🎁"
}

/// checks when we can show the easter egg and which emoji to use
enum RootHomeStatisticsEasterEggPolicy {
    static func easterEgg(low: Double, inRange: Double, high: Double, days: Int,
                           now: Date, calendar: Calendar,
                           enabled: Bool = ConstantsStatistics.showInRangeEasterEgg,
                           minimumHour: Double = ConstantsStatistics.minimumHoursInDayBeforeShowingEasterEgg) -> RootHomeStatisticsEasterEgg? {
        // use the exact values, as a rounded 100% can still include a few readings outside the range
        guard enabled, low == 0, high == 0, inRange.isFinite, inRange > 0 else { return nil }

        // Today waits until 16:00 local time, even on days when the clocks change. Longer periods don't need to wait.
        let components = calendar.dateComponents([.hour, .minute, .second], from: now)
        let hour = Double(components.hour ?? 0) + Double(components.minute ?? 0) / 60 + Double(components.second ?? 0) / 3600
        guard days > 0 || hour >= minimumHour else { return nil }
        return seasonalEasterEgg(now: now, calendar: calendar)
    }

    /// use today's date for the seasonal surprise, regardless of the selected statistics period
    static func seasonalEasterEgg(now: Date, calendar: Calendar) -> RootHomeStatisticsEasterEgg {
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = calendar.timeZone
        let date = gregorian.dateComponents([.month, .day], from: now)
        if date.month == 1 && date.day == 1 { return .newYear }
        if date.month == 10 && date.day == 31 { return .halloween }
        if date.month == 12, let day = date.day, (23...31).contains(day) { return .christmas }
        return .sunglasses
    }
}

/// keeps track of the settings and local day used when we requested the statistics
struct RootHomeStatisticsContext: Equatable {
    let days: Int
    let range: Int
    let lowLimit: Double
    let highLimit: Double
    let isMgDl: Bool
    let day: Date?
    let timeZone: String

    init(days: Int, range: Int, lowLimit: Double, highLimit: Double, isMgDl: Bool,
         now: Date, calendar: Calendar) {
        self.days = days
        self.range = range
        self.lowLimit = lowLimit
        self.highLimit = highLimit
        self.isMgDl = isMgDl
        // only Today needs a new calculation when we cross midnight
        day = days == 0 ? calendar.startOfDay(for: now) : nil
        timeZone = calendar.timeZone.identifier
    }
}

/// Calculated statistics and their loading state for the selected period.
struct RootHomeStatisticsState {
    var low = RootHomeMetricState(title: Texts_Common.lowStatistics, value: "-")
    var inRange = RootHomeMetricState(title: UserDefaults.standard.timeInRangeType.title, value: "-")
    var high = RootHomeMetricState(title: Texts_Common.highStatistics, value: "-")
    /// Exact values retained for pie geometry. Display text uses the jointly allocated integers.
    var lowPercentage = 0.0
    var inRangePercentage = 0.0
    var highPercentage = 0.0
    var average = RootHomeMetricState(title: Texts_Common.averageStatistics, value: "-")
    var gmi = RootHomeMetricState(title: UserDefaults.standard.statisticsUseHbA1c ? Texts_Common.a1cStatistics : Texts_Common.statisticsGMI, value: "-")
    var cv = RootHomeMetricState(title: Texts_Common.cvStatistics, value: "-")
    var lowLimitText = ""
    var highLimitText = ""
    var showsActivityIndicator = false
    var easterEgg: RootHomeStatisticsEasterEgg?
    var hasData = false
    /// "3.9–10.0": the limits the percentages are counted by.
    var limitsText = ""
    /// "little data: 1 h", while there is too little for the numbers to say much.
    var littleDataText: String?
    var showsGMI = false
}

/// When the statistics rest on too few readings, and how that is said.
enum RootHomeStatisticsCoverage {
    /// Below this many hours a percentage says little about any period.
    static let minimumHours: Double = 3
    /// The consensus share of a period that readings must cover (https://doi.org/10.2337/dci19-0028).
    static let minimumShare: Double = 0.7
    /// GMI is an average over days: it is left out for less than a day.
    static let minimumHoursForGMI: Double = 16

    static func isLittle(hours: Double, period: Double) -> Bool {
        hours < minimumHours || hours < period * minimumShare
    }

    static func showsGMI(hours: Double, period: Double) -> Bool {
        !isLittle(hours: hours, period: period) && hours >= minimumHoursForGMI
    }
}

/// A length of time in one unit, in the app's language: "22 days", "5 hours".
enum RootHomeDuration {
    /// Whole days from two days up, whole hours from one hour up, else minutes.
    static func components(minutes: Double) -> DateComponents {
        let minutes = max(minutes, 0)
        if minutes >= 2 * 24 * 60 { return DateComponents(day: Int((minutes / (24 * 60)).rounded())) }
        if minutes >= 60 { return DateComponents(hour: Int((minutes / 60).rounded())) }
        return DateComponents(minute: Int(minutes.rounded()))
    }

    static func text(minutes: Double, style: DateComponentsFormatter.UnitsStyle) -> String {
        var calendar = Calendar.current
        calendar.locale = Bundle.main.preferredLocalizations.first.map(Locale.init(identifier:)) ?? .current
        let formatter = DateComponentsFormatter()
        formatter.calendar = calendar
        formatter.unitsStyle = style
        formatter.allowedUnits = [.day, .hour, .minute]
        let length = components(minutes: minutes)
        // 24 to 47 hours stay hours instead of becoming a day.
        if length.hour != nil { formatter.allowedUnits = [.hour] }
        return formatter.string(from: length) ?? ""
    }
}

/// Picker values and labels for the selected statistics calculation period.
enum RootHomeStatisticsPeriod {
    static let options = [0, 1, 7, 30, 90]

    static func title(for days: Int) -> String {
        switch days {
        case 0:
            return Texts_Common.today
        case 1:
            return "1 \(Texts_Common.day)"
        default:
            return "\(days) \(Texts_Common.days)"
        }
    }
}

/// Active sensor lifetime presentation.
struct RootHomeSensorState {
    var title = ""
    var currentAge = ""
    var maxAge = ""
    var currentAgeColor = ConstantsAppColors.primaryText
    var progressColor = ConstantsAppColors.disabledText
    var progress: Double = 0
    var countsDown = false
    /// What the pill in the phone's header says under the sensor's name.
    var pillText = ""
    /// The sensor ends within 24 hours: the pill turns orange.
    var isInLastDay = false

    /// Not for a sensor that has ended already, which says so.
    static func isLastDay(minutesLeft: Double) -> Bool {
        minutesLeft > 0 && minutesLeft <= 24 * 60
    }
}

/// The sensor pill in the phone's header.
struct RootHomeSensorPill {
    var title: String
    var detail: String
    var detailColor: Color
    var dotColor: Color
    var isHighlighted = false
}

/// The alarm pill in the phone's header: which alarm is silent and until when.
struct RootHomeAlarmPill: Equatable {
    struct Snoozed: Equatable {
        let title: String
        let until: Date
    }

    let title: String
    let detail: String
    /// Every silent alarm with its time, for VoiceOver.
    var spokenDetail: String

    /// - parameters:
    ///     - snoozed : the alarms snoozed one by one
    ///     - allUntil : the end of "snooze all"
    ///     - time : how a time is written
    init(status: AlertSnoozeStatus, snoozed: [Snoozed], allUntil: Date?, now: Date = Date(), time: (Date) -> String) {
        let silent = snoozed.filter { $0.until > now }
        func until(_ date: Date) -> String { String(format: Texts_HomeView.untilFormat, time(date)) }

        switch status {
        case .inactive:
            title = Texts_HomeView.alarms
            detail = Texts_HomeView.alarmsNotSnoozed
            spokenDetail = detail
            return
        case .allSnoozed:
            title = Texts_HomeView.alarmsAllSilent
            detail = allUntil.map(until) ?? Texts_HomeView.alarmsAllSnoozed
            spokenDetail = detail
            return
        case .urgent, .notUrgent:
            break
        }

        switch silent.count {
        case 0:
            // Only alarms that are switched off are snoozed, or the snooze has just ended.
            title = Texts_HomeView.alarms
            detail = Texts_HomeView.alarmsSomeSnoozed
        case 1:
            title = silent[0].title
            detail = String(format: Texts_HomeView.silentUntilFormat, time(silent[0].until))
        default:
            title = String(format: Texts_HomeView.alarmsSilentCountFormat, silent.count)
            // The times from the earliest on, each once.
            let times = silent.map(\.until).sorted().map(time).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
            if times.count == 2 {
                detail = String(format: Texts_HomeView.untilTwoTimesFormat, times[0], times[1])
            } else if times.count == 1 {
                detail = String(format: Texts_HomeView.untilFormat, times[0])
            } else {
                detail = String(format: Texts_HomeView.untilLastFormat, times[times.count - 1])
            }
        }
        spokenDetail = silent.isEmpty ? detail : silent.map { $0.title + " " + until($0.until) }.joined(separator: ", ")
    }
}

extension RootHomeState {

    /// The sensor's name with the time it has left, or what keeps readings from coming.
    var sensorPill: RootHomeSensorPill {
        let isFollower = dataSource.showsConnectionIcon
        let dotColor: Color
        if sensorNoise.showsIndicator {
            dotColor = sensorNoise.indicatorColor
        } else if isFollower {
            dotColor = dataSource.connectionColor
        } else if sensor.title.isEmpty {
            dotColor = ConstantsAppColors.disabledText
        } else {
            dotColor = glucose.isFresh ? ConstantsAppColors.normal : ConstantsAppColors.warning
        }

        if isFollower {
            let showsSensor = !sensor.pillText.isEmpty
            return RootHomeSensorPill(title: dataSource.title,
                                      detail: showsSensor ? sensor.pillText : dataSource.detail,
                                      detailColor: !showsSensor ? dataSource.detailColor
                                          : sensor.isInLastDay ? ConstantsAppColors.caution : sensor.currentAgeColor,
                                      dotColor: dotColor, isHighlighted: showsSensor && sensor.isInLastDay)
        }
        guard !sensor.title.isEmpty else {
            // The full sentence is in the row under the statistics; its leading symbol has no place here.
            let detail = String(dataSource.title.drop { !$0.isLetter })
            return RootHomeSensorPill(title: Texts_HomeView.sensor, detail: detail,
                                      detailColor: ConstantsAppColors.secondaryText, dotColor: dotColor)
        }
        if controls.bluetoothIsOff {
            return RootHomeSensorPill(title: sensor.title, detail: Texts_HomeView.bluetoothIsOff,
                                      detailColor: ConstantsAppColors.urgent, dotColor: ConstantsAppColors.urgent)
        }
        return RootHomeSensorPill(title: sensor.title, detail: sensor.pillText,
                                  detailColor: sensor.isInLastDay ? ConstantsAppColors.caution : sensor.currentAgeColor,
                                  dotColor: dotColor, isHighlighted: sensor.isInLastDay)
    }

    /// The data source row stays under the statistics on the phone only for what the pill cannot say: a follower's
    /// connection, a missing source, and the marks of an offset, vehicle mode, Dexcom's role or the watch.
    var showsPhoneDataSourceRow: Bool {
        guard visibility.showsDataSource else { return false }
        return dataSource.showsConnectionIcon || sensor.title.isEmpty || dataSource.adjustmentOffsetText != nil
            || dataSource.showsVehicleModeIcon || dataSource.dexcomConnectionMode != nil || dataSource.showsWatchCollectorIcon
    }
}

/// Current sensor-noise indicator for fresh master-mode readings.
struct RootHomeSensorNoiseState {
    var showsIndicator = false
    var indicatorColor = ConstantsAppColors.secondaryText
    var indicatorAccessibilityLabel = ""
}

/// Current data-source description and connection indicators.
struct RootHomeDataSourceState {
    var adjustmentOffsetText: String?
    var adjustmentOffsetColor = Color(.colorTertiary)
    var adjustmentSystemImage = "dial.medium"
    var adjustmentOffsetAccessibilityLabel = ""
    var title = ""
    var showsWatchCollectorIcon = false
    var watchCollectorHealth: DirectWatchReadingStatus = .off
    /// Vehicle mode is on: a car symbol before the title.
    var showsVehicleModeIcon = false
    var dexcomConnectionMode: DexcomConnectionMode?
    var detail = ""
    var detailColor = ConstantsAppColors.secondaryText
    var detailSystemImage: String?
    var detailSystemImageColor = ConstantsAppColors.secondaryText
    var detailSystemImageAccessibilityLabel = ""
    var showsConnectionIcon = false
    var connectionColor = ConstantsAppColors.urgent
    var showsKeepAliveIcon = false
    var keepAliveSystemImage = "antenna.radiowaves.left.and.right"
    var keepAliveColor = ConstantsAppColors.secondaryText
}

/// Controls which optional Home sections are included in the current layout.
struct RootHomeVisibilityState {
    var showsPump = false
    var showsLoop = false
    var showsMiniChart = false
    var showsStatistics = false
    var showsSensor = false
    var showsDataSource = false
    var showsClock = false
}

/// Values used by Home controls which are not part of the clinical status sections.
struct RootHomeControlsState {
    var statisticsDays = UserDefaults.standard.daysToUseStatistics
    var clockText = ""
    var sensorButtonEnabled = UserDefaults.standard.isMaster
    var postProcessingSystemImage = "dial.medium"
    var postProcessingEnabled = false
    var snoozeSystemImage = "speaker.wave.2"
    var snoozeStatus = AlertSnoozeStatus.inactive
    /// The alarms snoozed one by one, and the end of "snooze all".
    var snoozedAlarms: [RootHomeAlarmPill.Snoozed] = []
    var allAlarmsSnoozedUntil: Date?
    var bluetoothIsOff = false
}

/// One title, value and color used by the compact Home metric views.
struct RootHomeMetricState: Identifiable {
    var title: String
    var value: String
    var valueColor = ConstantsAppColors.primaryText
    /// The value is the main phone's, read from Nightscout (`ExperimentalRemoteIob`), not computed here.
    var isRemote = false

    var id: String {
        title
    }
}

// MARK: - State Model

/// Main state model for the SwiftUI home screen.
///
/// `RootApplicationCoordinator` owns long-lived services and calls `refresh` from application,
/// glucose and follower callbacks. This model calculates presentation values directly from those
/// services and publishes one consistent Home state.
final class RootHomeStateModel: ObservableObject {

    @Published private(set) var state = RootHomeState()

    private var followerURLHiddenUntil: Date?
    private var showsFollowerURLHidingMessage = false
    private var bgReadingsAccessor: BgReadingsAccessor?
    private var treatmentEntryAccessor: TreatmentEntryAccessor?
    private var nightscoutSyncManager: NightscoutSyncManager?
    private var bluetoothPeripheralManager: BluetoothPeripheralManager?
    private weak var singleLinkCoordinator: DirectWatchSingleLinkPhoneCoordinator?
    private var alertManager: AlertManager?
    private var bgPostProcessingManager: BgPostProcessingManager?

    // MARK: - Configuration and Refresh

    /// Attaches the existing application services without taking ownership of them.
    func configure(
        bgReadingsAccessor: BgReadingsAccessor,
        treatmentEntryAccessor: TreatmentEntryAccessor,
        nightscoutSyncManager: NightscoutSyncManager,
        bluetoothPeripheralManager: BluetoothPeripheralManager,
        singleLinkCoordinator: DirectWatchSingleLinkPhoneCoordinator?,
        alertManager: AlertManager,
        bgPostProcessingManager: BgPostProcessingManager
    ) {
        self.bgReadingsAccessor = bgReadingsAccessor
        self.treatmentEntryAccessor = treatmentEntryAccessor
        self.nightscoutSyncManager = nightscoutSyncManager
        self.bluetoothPeripheralManager = bluetoothPeripheralManager
        self.singleLinkCoordinator = singleLinkCoordinator
        self.alertManager = alertManager
        self.bgPostProcessingManager = bgPostProcessingManager
    }

    /// Rebuilds the complete lightweight presentation state from the latest manager values.
    @MainActor func refresh(activeSensor: Sensor?, isScreenLocked: Bool, usesScreenLockNightLayout: Bool) {
        // Bluetooth wakes still process readings, but Home can wait until activation.
        guard UIApplication.shared.applicationState == .active else { return }

        let latestReadings = bgReadingsAccessor?.get2LatestBgReadings(minimumTimeIntervalInMinutes: 4) ?? []
        let latestSiteChangeDate = treatmentEntryAccessor?.latestSiteChangeDate()
        let dataFlowPolicy = UserDefaults.standard.dataFlowPolicy
        let careLinkSnapshot = CareLinkAccountState.shared.snapshot
        let deviceStatus = dataFlowPolicy.importsTherapyFromCareLink
            ? careLinkSnapshot.pump.homeDeviceStatus(metadata: careLinkSnapshot.metadata, checkedAt: careLinkSnapshot.lastCheckAt)
            : nightscoutSyncManager?.deviceStatus as? NightscoutDeviceStatus
        let cgmTransmitter = bluetoothPeripheralManager?.getCGMTransmitter()
        let cgmConnectionStatus: BluetoothPeripheralDisplayStatus?
        if let cgmTransmitter = cgmTransmitter as? BluetoothTransmitter,
           let cgmPeripheral = bluetoothPeripheralManager?.getBluetoothPeripheral(for: cgmTransmitter) {
            cgmConnectionStatus = BluetoothPeripheralDisplayStatus(
                bluetoothTransmitter: cgmTransmitter,
                bluetoothPeripheral: cgmPeripheral
            )
        } else {
            cgmConnectionStatus = nil
        }

        var newState = state
        newState.glucose = glucoseState(from: latestReadings, bluetoothIsOff: bluetoothIsOffForMasterCGM)
        newState.pump = pumpState(deviceStatus: deviceStatus, latestSiteChangeDate: latestSiteChangeDate)
        if dataFlowPolicy.importsTherapyFromCareLink {
            newState.loop = careLinkLoopState(snapshot: careLinkSnapshot)
        } else if dataFlowPolicy.importsStatusFromNightscout {
            newState.loop = loopState(deviceStatus: deviceStatus)
        } else {
            newState.loop = RootHomeLoopState()
        }
        newState.sensor = sensorState(activeSensor: activeSensor, cgmTransmitter: cgmTransmitter)
        newState.sensorNoise = sensorNoiseState(activeSensor: activeSensor)
        newState.dataSource = dataSourceState(
            sensorState: newState.sensor,
            activeSensor: activeSensor,
            cgmTransmitter: cgmTransmitter,
            connectionStatus: cgmConnectionStatus
        )
        newState.visibility = visibilityState(
            sensorState: newState.sensor,
            careLinkSnapshot: careLinkSnapshot,
            usesScreenLockNightLayout: usesScreenLockNightLayout
        )
        newState.controls = controlsState(alertManager: alertManager, bgPostProcessingManager: bgPostProcessingManager)
        newState.isScreenLocked = isScreenLocked
        newState.usesScreenLockNightLayout = usesScreenLockNightLayout

        applyTherapyMetrics(to: &newState.loop)
        newState.visibility.showsLoop = !usesScreenLockNightLayout && (newState.loop.showsIOB || newState.loop.showsCOB || newState.visibility.showsLoop)
        publish(newState)
    }

    /// Refreshes cloud pump presentation without recalculating unrelated Home controls.
    ///
    /// Pump followers can publish several state changes during one request. Keeping this update
    /// focused avoids repeatedly evaluating alert snooze state for pump-only changes.
    func refreshPumpAndLoopStatus() {
        guard Thread.isMainThread else {
            DispatchQueue.main.async {
                self.refreshPumpAndLoopStatus()
            }

            return
        }

        guard UIApplication.shared.applicationState == .active else { return }

        let dataFlowPolicy = UserDefaults.standard.dataFlowPolicy
        let careLinkSnapshot = CareLinkAccountState.shared.snapshot
        let deviceStatus = dataFlowPolicy.importsTherapyFromCareLink
            ? careLinkSnapshot.pump.homeDeviceStatus(metadata: careLinkSnapshot.metadata, checkedAt: careLinkSnapshot.lastCheckAt)
            : nightscoutSyncManager?.deviceStatus as? NightscoutDeviceStatus
        let latestSiteChangeDate = treatmentEntryAccessor?.latestSiteChangeDate()

        updateState { state in
            state.pump = self.pumpState(
                deviceStatus: deviceStatus,
                latestSiteChangeDate: latestSiteChangeDate
            )
            if dataFlowPolicy.importsTherapyFromCareLink {
                state.loop = self.careLinkLoopState(snapshot: careLinkSnapshot)
                // A CareLink poll can change from unknown to pump, IOB-only or glucose-only without
                // rebuilding the rest of Home, so update both dependent visibility flags here too.
                state.visibility.showsPump = careLinkSnapshot.pump.isReported && !state.usesScreenLockNightLayout
                state.visibility.showsLoop = careLinkSnapshot.aidStatus != nil && !state.usesScreenLockNightLayout
            } else if dataFlowPolicy.importsStatusFromNightscout {
                state.loop = self.loopState(deviceStatus: deviceStatus)
            } else {
                state.loop = RootHomeLoopState()
            }
            self.applyTherapyMetrics(to: &state.loop)
            state.visibility.showsLoop = !state.usesScreenLockNightLayout && (state.loop.showsIOB || state.loop.showsCOB || state.loop.showsAIDStatus)
        }
    }

    @MainActor func refreshWatchCollectorStatus() {
        let health = watchCollectorStatus()
        let isVisible = health != .off
        guard state.dataSource.showsWatchCollectorIcon != isVisible
                || state.dataSource.watchCollectorHealth != health else { return }
        updateState {
            $0.dataSource.showsWatchCollectorIcon = isVisible
            $0.dataSource.watchCollectorHealth = health
        }
    }

    @MainActor private func watchCollectorStatus() -> DirectWatchReadingStatus {
        if let health = singleLinkCoordinator?.singleLinkReadingStatus(), health != .off { return health }
        guard DirectWatchDexcomPhone.hasActiveWatchSource(peripheralManager: bluetoothPeripheralManager) else { return .off }
        return DirectWatchSettings.readingStatus()
    }

    func applyTherapyMetrics(to loop: inout RootHomeLoopState, at date: Date = .now, external: AIDStatus? = nil, historical: Bool = false) {
        let metrics = TherapyMetricsManager.shared.snapshot(at: date, external: external, historical: historical, includesRemoteIob: true)
        loop.therapyMetrics = metrics
        loop.showsIOB = metrics.iob.isVisible(at: date)
        loop.showsCOB = metrics.cob.isVisible(at: date)
        loop.showsAIDStatus = UserDefaults.standard.dataFlowPolicy.showsTherapyStatus
        loop.iob.value = metrics.iob.formatted(isIOB: true, at: date)
        loop.cob.value = metrics.cob.formatted(isIOB: false, at: date)
        // The main phone's numbers say so on the row, so they are never taken for this phone's own.
        loop.iob.isRemote = metrics.iob.source == .remote
        loop.cob.isRemote = metrics.cob.source == .remote
        loop.iob.title = loop.iob.isRemote ? ExperimentalTexts.text("remoteIobTitle", "Remote IOB") : "IOB"
        loop.cob.title = loop.cob.isRemote ? ExperimentalTexts.text("remoteCobTitle", "Remote COB") : "COB"
    }

    func setStatisticsLoading() {
        updateState { state in
            state.statistics.easterEgg = nil
            state.statistics.showsActivityIndicator = state.statistics.average.value != "-"
            state.statistics.low.value = "-"
            state.statistics.inRange.value = "-"
            state.statistics.high.value = "-"
            state.statistics.lowPercentage = 0
            state.statistics.inRangePercentage = 0
            state.statistics.highPercentage = 0
            state.statistics.average.value = "-"
            state.statistics.gmi.title = UserDefaults.standard.statisticsUseHbA1c ? Texts_Common.a1cStatistics : Texts_Common.statisticsGMI
            state.statistics.gmi.value = "-"
            state.statistics.cv.value = "-"
        }
    }

    func updateStatistics(_ statistics: StatisticsManager.Statistics) {
        let isMgDl = UserDefaults.standard.bloodGlucoseUnitIsMgDl
        let hasData = statistics.averageStatisticValue.value > 0
        let glucoseUnit = isMgDl ? Texts_Common.mgdl : Texts_Common.mmol
        let averageValue = hasData
            ? statistics.averageStatisticValue.bgValueToString(mgDl: isMgDl) + " " + glucoseUnit
            : "-"
        let useHbA1c = UserDefaults.standard.statisticsUseHbA1c
        let gmiValue = GlucoseReportFormatting.gmi(useHbA1c ? statistics.estimatedHbA1cPercentage : statistics.gmiPercentage,
            usesIFCC: UserDefaults.standard.useIFCCA1C, compactUnit: true)
        let rangeDistribution = GlucoseRangeDistribution(
            below: statistics.lowStatisticValue,
            inRange: statistics.inRangeStatisticValue,
            above: statistics.highStatisticValue
        )
        let wholePercentages = rangeDistribution.wholePercentages

        updateState { state in
            var newStatistics = RootHomeStatisticsState(
                low: RootHomeMetricState(title: Texts_Common.lowStatistics, value: "\(wholePercentages[0])%", valueColor: ConstantsAppColors.statisticsLow),
                inRange: RootHomeMetricState(title: UserDefaults.standard.timeInRangeType.title, value: "\(wholePercentages[1])%", valueColor: ConstantsAppColors.statisticsInRange),
                high: RootHomeMetricState(title: Texts_Common.highStatistics, value: "\(wholePercentages[2])%", valueColor: ConstantsAppColors.statisticsHigh),
                lowPercentage: rangeDistribution.belowPercentage,
                inRangePercentage: rangeDistribution.inRangePercentage,
                highPercentage: rangeDistribution.abovePercentage,
                average: RootHomeMetricState(title: Texts_Common.averageStatistics, value: averageValue),
                gmi: RootHomeMetricState(title: useHbA1c ? Texts_Common.a1cStatistics : Texts_Common.statisticsGMI, value: gmiValue),
                cv: RootHomeMetricState(title: Texts_Common.cvStatistics, value: statistics.cVStatisticValue.value > 0 ? "\(Int(statistics.cVStatisticValue.round(toDecimalPlaces: 0)))%" : "-"),
                lowLimitText: "(<\(self.formattedLimit(statistics.lowLimitForTIR, isMgDl: isMgDl)))",
                highLimitText: "(>\(self.formattedLimit(statistics.highLimitForTIR, isMgDl: isMgDl)))",
                showsActivityIndicator: false
            )
            newStatistics.hasData = hasData
            newStatistics.limitsText = self.formattedLimit(statistics.lowLimitForTIR, isMgDl: isMgDl) + "–"
                + self.formattedLimit(statistics.highLimitForTIR, isMgDl: isMgDl)
            let isLittle = RootHomeStatisticsCoverage.isLittle(hours: statistics.hoursOfData, period: statistics.hoursInPeriod)
            if hasData && isLittle {
                let duration = RootHomeDuration.text(minutes: statistics.hoursOfData * 60, style: .short)
                newStatistics.littleDataText = String(format: Texts_HomeView.littleData, duration)
            }
            newStatistics.showsGMI = hasData
                && RootHomeStatisticsCoverage.showsGMI(hours: statistics.hoursOfData, period: statistics.hoursInPeriod)
            state.statistics = newStatistics
        }
    }

    /// recheck the easter egg when the time changes, without recalculating the statistics
    func updateStatisticsEasterEgg(days: Int, now: Date, calendar: Calendar) {
        updateState { state in
            let statistics = state.statistics
            state.statistics.easterEgg = statistics.showsActivityIndicator ? nil : RootHomeStatisticsEasterEggPolicy.easterEgg(
                low: statistics.lowPercentage, inRange: statistics.inRangePercentage,
                high: statistics.highPercentage, days: days, now: now, calendar: calendar
            )
        }
    }

    func updateClock() {
        updateState { state in
            state.controls.clockText = Date.now.formatted(date: .omitted, time: .shortened)
        }
    }

    func invalidateCharts() {
        updateState { state in
            state.chartRevision &+= 1
        }
    }

    func resetChartsToNow() {
        updateState { state in
            state.chartResetToNowRevision &+= 1
        }
    }

    func refreshChartAfterMeterImport() {
        updateState { state in
            state.meterImportRevision &+= 1
        }
    }

    func hideFollowerURL() {
        guard !UserDefaults.standard.isMaster,
              UserDefaults.standard.nightscoutEnabled,
              UserDefaults.standard.followerDataSourceType == .nightscout,
              UserDefaults.standard.nightscoutUrl != nil,
              UserDefaults.standard.followerPatientName == nil
        else {
            return
        }

        updateState { state in
            state.dataSource.detail = Texts_HomeView.hidingUrlForXSeconds
            state.dataSource.detailColor = ConstantsAppColors.urgent
        }
        showsFollowerURLHidingMessage = true
        followerURLHiddenUntil = Date().addingTimeInterval(1 + Double(ConstantsHomeView.hideUrlDuringTimeInSeconds))

        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            self.showsFollowerURLHidingMessage = false
            self.updateState { state in
                state.dataSource.detail = ""
            }
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 1 + Double(ConstantsHomeView.hideUrlDuringTimeInSeconds)) {
            self.followerURLHiddenUntil = nil
            let url = UserDefaults.standard.nightscoutUrl ?? ""
            self.updateState { state in
                state.dataSource.detail = url.count > 36 ? String(url.prefix(33)) + "..." : url
                state.dataSource.detailColor = ConstantsAppColors.dataSourceText
            }
        }
    }

    func landscapeGlucoseState() -> RootHomeGlucoseState {
        let latestReadings = bgReadingsAccessor?.get2LatestBgReadings(minimumTimeIntervalInMinutes: 4) ?? []

        return glucoseState(from: latestReadings, bluetoothIsOff: bluetoothIsOffForMasterCGM)
    }

    // MARK: - Glucose

    /// The phone's Bluetooth is switched off while a Bluetooth CGM is the master data source.
    private var bluetoothIsOffForMasterCGM: Bool {
        guard UserDefaults.standard.isMaster,
              let transmitter = bluetoothPeripheralManager?.getCGMTransmitter() as? BluetoothTransmitter
        else { return false }

        return transmitter.isBluetoothPoweredOff
    }

    /// `bluetoothIsOff`: the phone's Bluetooth is switched off while a Bluetooth CGM is the master source. Home says so
    /// instead of leaving "---" (or an old reading) without a reason; the reading itself is not touched.
    private func glucoseState(from latestReadings: [BgReading], bluetoothIsOff: Bool = false) -> RootHomeGlucoseState {
        guard let latestReading = latestReadings.first else {
            var noReading = RootHomeGlucoseState()
            if bluetoothIsOff {
                noReading.minutesText = "⚠️ " + Texts_HomeView.bluetoothIsOff
                noReading.minutesColor = ConstantsAppColors.warning
            }
            noReading.statusText = bluetoothIsOff ? Texts_HomeView.bluetoothIsOff : Texts_HomeView.noReadings
            noReading.statusColor = bluetoothIsOff ? ConstantsAppColors.warning : ConstantsAppColors.secondaryText
            return noReading
        }

        let isMgDl = UserDefaults.standard.bloodGlucoseUnitIsMgDl
        let isStale = latestReading.timeStamp < Date(timeIntervalSinceNow: -60 * 11)
        var valueText = latestReading.unitizedString(unitIsMgDl: isMgDl)

        if !isStale && !latestReading.hideSlope {
            valueText += " \(latestReading.slopeArrow())"
        }

        let valueColor: Color
        if isStale {
            valueColor = ConstantsAppColors.disabledText
        } else {
            // Keep range classification in one place so the reading and thresholds are always
            // compared in the same unit before the Home view maps the result to presentation colors.
            let standardColor: Color
            switch latestReading.bgRangeDescription() {
            case .urgent:
                standardColor = ConstantsAppColors.urgent
            case .notUrgent:
                standardColor = ConstantsAppColors.warning
            case .inRange:
                standardColor = ConstantsAppColors.normal
            }
            valueColor = GlucoseRangePalette.current().color(mgDl: latestReading.finalValue, standard: standardColor)
        }

        let minutesAgo = max(0, -Int(latestReading.timeStamp.timeIntervalSinceNow) / 60)
        let previousReading = latestReadings.count > 1 ? latestReadings[1] : nil
        // JugglucoNG "sensor reach": say plainly that the sensor is not being heard, instead of
        // only greying the value out after 11 minutes.
        let outOfReach = UserDefaults.standard.isMaster && RootHomeSensorReach.isOutOfReach(
            minutesSinceReading: Double(-latestReading.timeStamp.timeIntervalSinceNow) / 60,
            transmitterType: UserDefaults.standard.cgmTransmitterType)
        let agoText = "\(minutesAgo == 1 ? Texts_Common.minute : Texts_Common.minutes) \(Texts_HomeView.ago)"

        let statusText: String
        if bluetoothIsOff {
            statusText = Texts_HomeView.bluetoothIsOff
        } else if outOfReach || isStale {
            statusText = Texts_HomeView.noFreshReadings
        } else {
            statusText = rangeText(for: latestReading)
        }

        return RootHomeGlucoseState(
            valueText: valueText,
            valueColor: valueColor,
            valueHasStrikethrough: isStale,
            minutesText: String(minutesAgo),
            minutesAgoText: bluetoothIsOff ? agoText + " · " + Texts_HomeView.bluetoothIsOff : (outOfReach ? agoText + " · " + Texts_HomeView.sensorOutOfReach : agoText),
            minutesColor: (outOfReach || bluetoothIsOff) ? ConstantsAppColors.warning : ConstantsAppColors.primaryText,
            deltaText: latestReading.unitizedDeltaString(previousBgReading: previousReading, showUnit: false, highGranularity: true, mgDl: isMgDl),
            deltaUnitText: isMgDl ? Texts_Common.mgdl : Texts_Common.mmol,
            deltaColor: ConstantsAppColors.primaryText,
            liveSmoothedReadingDate: !isStale && latestReading.latestSmoothingChangesDisplayedValue(unitIsMgDl: isMgDl) ? latestReading.timeStamp : nil,
            numberText: latestReading.unitizedString(unitIsMgDl: isMgDl),
            slopeArrow: !isStale && !latestReading.hideSlope ? latestReading.slopeArrow() : "",
            statusText: statusText,
            statusColor: bluetoothIsOff || outOfReach || isStale ? ConstantsAppColors.warning : valueColor,
            ageText: RootHomeGlucoseState.ageText(minutes: minutesAgo),
            isFresh: !isStale && !outOfReach
        )
    }

    /// The reading's range in words, by the same rule as its colour.
    private func rangeText(for reading: BgReading) -> String {
        let defaults = UserDefaults.standard
        let value = reading.finalValue.mgDlToMmol(mgDl: defaults.bloodGlucoseUnitIsMgDl)
        switch reading.bgRangeDescription() {
        case .inRange:
            return Texts_HomeView.rangeInRange
        case .notUrgent:
            return value >= defaults.highMarkValueInUserChosenUnit ? Texts_HomeView.rangeHigh : Texts_HomeView.rangeLow
        case .urgent:
            return value >= defaults.urgentHighMarkValueInUserChosenUnit ? Texts_HomeView.rangeVeryHigh : Texts_HomeView.rangeVeryLow
        }
    }

    // MARK: - Pump and Loop

    func pumpState(
        deviceStatus: NightscoutDeviceStatus?,
        latestSiteChangeDate: Date?,
        referenceDate: Date = .now,
        usesRelativeCageTime: Bool = true,
        defaultTextColor: Color = ConstantsAppColors.primaryText
    ) -> RootHomePumpState {
        let hasRecentData = deviceStatus?.lastCheckedDate != .distantPast
            && (deviceStatus?.createdAt ?? .distantPast) <= referenceDate.addingTimeInterval(60)
            && (deviceStatus?.createdAt ?? .distantPast) > referenceDate.addingTimeInterval(-ConstantsHomeView.loopShowNoDataAfterMinutes)
        let basal = hasRecentData ? deviceStatus?.rate?.round(toDecimalPlaces: 1) : nil
        let reservoirText: String

        if hasRecentData, deviceStatus?.pumpReservoir == ConstantsNightscout.omniPodReservoirFlagNumber {
            reservoirText = "50+ U"
        } else if hasRecentData, let reservoir = deviceStatus?.pumpReservoir {
            reservoirText = "\(reservoir.round(toDecimalPlaces: reservoir < ConstantsHomeView.pumpReservoirUrgent ? 1 : 0).stringWithoutTrailingZeroes) U"
        } else {
            reservoirText = "- U"
        }

        let batteryText = hasRecentData ? deviceStatus?.pumpBatteryPercent.map { "\($0) %" } ?? "- %" : "- %"

        return RootHomePumpState(
            basal: RootHomeMetricState(title: "Basal", value: basal.map { "\($0) U/hr" } ?? "? U/hr", valueColor: defaultTextColor),
            reservoir: RootHomeMetricState(title: Texts_HomeView.pumpReservoir, value: reservoirText, valueColor: hasRecentData ? deviceStatus?.pumpReservoirColor() ?? defaultTextColor : defaultTextColor),
            battery: RootHomeMetricState(title: Texts_HomeView.pumpBattery, value: batteryText, valueColor: hasRecentData ? deviceStatus?.pumpBatteryPercentColor() ?? defaultTextColor : defaultTextColor),
            cage: latestSiteChangeDate.map { siteChangeDate in
                RootHomeMetricState(
                    title: "CAGE",
                    value: cageText(siteChangeDate, referenceDate: referenceDate, usesRelativeCageTime: usesRelativeCageTime),
                    valueColor: cageColor(siteChangeDate, referenceDate: referenceDate, defaultColor: defaultTextColor)
                )
            }
        )
    }

    func loopState(
        deviceStatus: NightscoutDeviceStatus?,
        referenceDate: Date = .now,
        usesRelativeStatusTime: Bool = true,
        defaultTextColor: Color = ConstantsAppColors.primaryText
    ) -> RootHomeLoopState {
        guard let deviceStatus else { return RootHomeLoopState() }

        let aidStatus = deviceStatus.aidStatus
        let presentation = aidStatus.presentation(referenceDate: referenceDate)
        let uploaderBattery = presentation.hasFreshData && !UserDefaults.standard.isMaster
            ? deviceStatus.uploaderBatteryStatusStyle()
            : nil

        return rootHomeLoopState(
            aidStatus: aidStatus,
            referenceDate: referenceDate,
            usesRelativeStatusTime: usesRelativeStatusTime,
            defaultTextColor: defaultTextColor,
            uploaderBattery: uploaderBattery
        )
    }

    /// Presents CareLink pump activity without pretending it is a Nightscout OS-AID loop record.
    func careLinkLoopState(snapshot: CareLinkStatusSnapshot, referenceDate: Date = .now) -> RootHomeLoopState {
        guard let aidStatus = snapshot.aidStatus else { return RootHomeLoopState() }
        return rootHomeLoopState(aidStatus: aidStatus, referenceDate: referenceDate)
    }

    /// Applies source capabilities after a status has been selected for the historical strip.
    ///
    /// Historical CareLink pump activity is stored in the shared Nightscout-shaped device-status
    /// model. That normalized model presents itself as a Loop status and would otherwise restore
    /// the COB field. The resolved analytics source remains authoritative because it describes
    /// whether the provider supplies calculated active carbohydrates. Applying the capability to
    /// the completed view state also covers historical ranges where no device-status record exists.
    func historicalLoopState(
        _ loopState: RootHomeLoopState,
        aidAnalyticsSource: AIDAnalyticsSource?
    ) -> RootHomeLoopState {
        var loopState = loopState
        loopState.isHistorical = true

        if let aidAnalyticsSource {
            loopState.showsCOB = loopState.showsCOB && aidAnalyticsSource.supportsCOB
        }

        return loopState
    }

    private func rootHomeLoopState(
        aidStatus: AIDStatus,
        referenceDate: Date,
        usesRelativeStatusTime: Bool = true,
        defaultTextColor: Color = ConstantsAppColors.primaryText,
        uploaderBattery: (systemImage: String, color: Color)? = nil
    ) -> RootHomeLoopState {
        let presentation = aidStatus.presentation(referenceDate: referenceDate)
        let statusTimeAgo: String

        if presentation.showsActivityAge, let lastActivityAt = aidStatus.lastActivityAt {
            statusTimeAgo = usesRelativeStatusTime
                ? lastActivityAt.daysAndHoursAgo()
                : lastActivityAt.formatted(date: .omitted, time: .shortened)
        } else if presentation.showsActivityAge {
            statusTimeAgo = "-m"
        } else {
            statusTimeAgo = ""
        }

        return RootHomeLoopState(
            iob: RootHomeMetricState(
                title: "IOB",
                value: presentation.hasFreshData ? aidStatus.iob.map { "\($0.round(toDecimalPlaces: 2)) U" } ?? "- U" : "- U",
                valueColor: defaultTextColor
            ),
            cob: RootHomeMetricState(
                title: "COB",
                value: presentation.hasFreshData ? "\(aidStatus.cob?.round(toDecimalPlaces: 0).stringWithoutTrailingZeroes ?? "-") g" : "- g",
                valueColor: defaultTextColor
            ),
            // CareLink exposes entered meal grams, not a decaying active-carb value. Keep the
            // metric for Nightscout loops, whose device status contains algorithm-calculated COB.
            showsCOB: aidStatus.supportsCOB,
            statusTitle: presentation.title,
            statusSymbol: presentation.symbol,
            statusColor: presentation.color,
            statusTimeAgo: statusTimeAgo,
            showsStatusTimeAgo: !statusTimeAgo.isEmpty,
            showsActivityIndicator: presentation.showsActivityIndicator,
            showsUploaderBattery: uploaderBattery != nil,
            uploaderBatterySystemImage: uploaderBattery?.systemImage ?? "battery.75",
            uploaderBatteryColor: uploaderBattery?.color ?? defaultTextColor
        )
    }

    private func cageText(_ siteChangeDate: Date?, referenceDate: Date, usesRelativeCageTime: Bool) -> String {
        guard let siteChangeDate else { return "-" }
        guard !usesRelativeCageTime else { return siteChangeDate.daysAndHoursAgo() }

        return max(0, referenceDate.timeIntervalSince(siteChangeDate).minutes).minutesToDaysAndHours()
    }

    private func cageColor(_ siteChangeDate: Date?, referenceDate: Date = .now, defaultColor: Color = ConstantsAppColors.primaryText) -> Color {
        guard let siteChangeDate else { return defaultColor }

        let maximumAge = TimeInterval(UserDefaults.standard.CAGEMaxHours * 60 * 60)
        let currentAge = referenceDate.timeIntervalSince(siteChangeDate)

        if currentAge > maximumAge {
            return ConstantsAppColors.urgent
        } else if currentAge > maximumAge - ConstantsHomeView.CAGEUrgentTimeIntervalBeforeMaxHours {
            return ConstantsAppColors.caution
        } else if currentAge > maximumAge - ConstantsHomeView.CAGEWarningTimeIntervalBeforeMaxHours {
            return ConstantsAppColors.warning
        }

        return defaultColor
    }

    // MARK: - Sensor and Data Source

    private func sensorState(activeSensor: Sensor?, cgmTransmitter: CGMTransmitter?) -> RootHomeSensorState {
        let sensorStartDate = activeSensor?.startDate ?? UserDefaults.standard.activeSensorStartDate
        let maximumAgeInDays = cgmTransmitter?.maxSensorAgeInDays() ?? UserDefaults.standard.activeSensorMaxSensorAgeInDays ?? 0
        let maximumAgeInMinutes = maximumAgeInDays * 24 * 60

        guard let sensorStartDate, maximumAgeInMinutes > 0 else { return RootHomeSensorState() }

        let sensorAgeInMinutes = Double(Calendar.current.dateComponents([.minute], from: sensorStartDate, to: Date()).minute ?? 0)
        let timeLeftInMinutes = maximumAgeInMinutes - sensorAgeInMinutes
        let description = UserDefaults.standard.activeSensorDescription ?? cgmTransmitter?.cgmTransmitterType().detailedDescription() ?? ""
        let sensorType = cgmTransmitter?.cgmTransmitterType().sensorType()
        let warmUpMinutes: Double?

        if !UserDefaults.standard.isMaster,
           UserDefaults.standard.followerDataSourceType == .libreLinkUp,
           sensorAgeInMinutes < ConstantsLibreLinkUp.sensorWarmUpRequiredInMinutesForLibre {
            warmUpMinutes = ConstantsLibreLinkUp.sensorWarmUpRequiredInMinutesForLibre
        } else if UserDefaults.standard.isMaster,
                  sensorType == .Libre {
            // Use the same sensor-reported duration as Sensor Management and glucose gating.
            // Native Libre 3/3 Plus reports 60 minutes. Older Libre sources keep their fallback.
            let requiredMinutes = cgmTransmitter?.sensorWarmupDurationInMinutes() ?? ConstantsMaster.minimumSensorWarmUpRequiredInMinutes
            warmUpMinutes = sensorAgeInMinutes < requiredMinutes ? requiredMinutes : nil
        } else if UserDefaults.standard.isMaster,
                  cgmTransmitter?.cgmTransmitterType() == .dexcomG7 {
            let requiredMinutes = ConstantsMaster.minimumSensorWarmUpRequiredInMinutesDexcomG7
            warmUpMinutes = sensorAgeInMinutes < requiredMinutes ? requiredMinutes : nil
        } else if UserDefaults.standard.isMaster, sensorType == .Dexcom {
            let requiredMinutes = cgmTransmitter?.isAnubisG6() == true
                ? ConstantsMaster.minimumSensorWarmUpRequiredInMinutesDexcomG6Anubis
                : ConstantsMaster.minimumSensorWarmUpRequiredInMinutesDexcomG5G6
            warmUpMinutes = sensorAgeInMinutes < requiredMinutes ? requiredMinutes : nil
        } else {
            warmUpMinutes = nil
        }

        let currentAge: String
        let maximumAge: String
        let countsDown = UserDefaults.standard.preferSensorCountdown
        // The phone's header says how long the sensor still has.
        let timeLeftText = timeLeftInMinutes > 0
            ? String(format: Texts_HomeView.timeLeft, RootHomeDuration.text(minutes: timeLeftInMinutes, style: .full))
            : Texts_HomeView.sensorTimeOver
        var pillText = timeLeftText
        let isInLastDay = warmUpMinutes == nil && RootHomeSensorState.isLastDay(minutesLeft: timeLeftInMinutes)
        if let warmUpMinutes {
            currentAge = ""
            let readyDate = sensorStartDate.addingTimeInterval(warmUpMinutes * 60)
            maximumAge = "\(Texts_BluetoothPeripheralView.warmingUpUntil) \(readyDate.toStringInUserLocale(timeStyle: .short, dateStyle: .none))"
            pillText = maximumAge
        } else if UserDefaults.standard.isMaster,
                  let transmitter = cgmTransmitter as? CGMG5Transmitter,
                  transmitter.sensorWarmupConfirmationUntil(for: sensorStartDate) != nil {
            currentAge = ""
            maximumAge = Texts_Common.sensorWaitingForReading
            pillText = maximumAge
        } else if !countsDown, UserDefaults.standard.experimentalSensorDayCounter,
                  let counter = SensorDayCounter.days(ageMinutes: sensorAgeInMinutes, lifetimeDays: maximumAgeInDays) {
            // Experimental: JugglucoNG's "day N / T".
            currentAge = String(format: ExperimentalTexts.text("sensorDay", "Day %ld"), counter.day)
            maximumAge = " / \(counter.total)"
            // "Day 14 / 14" does not say that it ends tonight.
            pillText = isInLastDay ? timeLeftText : currentAge + maximumAge
        } else {
            currentAge = countsDown
                ? Texts_HomeView.sensorLifetimeRemaining(max(timeLeftInMinutes, 0).minutesToDaysAndHours())
                : sensorStartDate.daysAndHoursAgo()
            maximumAge = " / \(maximumAgeInMinutes.minutesToDaysAndHours())"
        }

        return RootHomeSensorState(
            title: cgmTransmitter?.isAnubisG6() == true ? DexcomProductNameResolver.anubisTitle : description,
            currentAge: currentAge,
            maxAge: maximumAge,
            currentAgeColor: sensorAgeColor(timeLeftInMinutes: timeLeftInMinutes),
            progressColor: ConstantsAppColors.sensorProgress,
            progress: min(max(countsDown ? timeLeftInMinutes / maximumAgeInMinutes : 1 - (timeLeftInMinutes / maximumAgeInMinutes), 0), 1),
            countsDown: countsDown,
            pillText: pillText,
            isInLastDay: isInLastDay
        )
    }

    @MainActor private func dataSourceState(
        sensorState: RootHomeSensorState,
        activeSensor: Sensor?,
        cgmTransmitter: CGMTransmitter?,
        connectionStatus: BluetoothPeripheralDisplayStatus?
    ) -> RootHomeDataSourceState {
        let isMaster = UserDefaults.standard.isMaster
        var title = sensorState.title
        var detail = sensorState.maxAge
        var detailColor = ConstantsAppColors.dataSourceText
        var detailSystemImage: String?
        var detailSystemImageColor = ConstantsAppColors.secondaryText
        var detailSystemImageAccessibilityLabel = ""
        let dexcomConnectionMode: DexcomConnectionMode?

        if activeSensor == nil {
            dexcomConnectionMode = nil
        } else if let transmitter = cgmTransmitter as? CGMG5Transmitter {
            dexcomConnectionMode = DexcomConnectionMode(useOtherApp: transmitter.useOtherApp)
        } else if let transmitter = cgmTransmitter as? CGMG7Transmitter {
            dexcomConnectionMode = DexcomConnectionMode(useOtherApp: transmitter.useOtherApp)
        } else {
            dexcomConnectionMode = nil
        }

        if isMaster, sensorState.title.isEmpty {
            if cgmTransmitter?.cgmTransmitterType().sensorType() == .Libre, activeSensor?.startDate != nil {
                title = " ⚠️  " + Texts_HomeView.reconnectLibreDataSource
            } else if cgmTransmitter != nil {
                switch connectionStatus {
                case .some(.connected):
                    title = " ⏳  " + Texts_HomeView.waitingForDataSource
                case .some(.waitingForNextReading):
                    title = " ⏳  " + Texts_BluetoothPeripheralView.waiting
                case .some(.reconnecting):
                    title = " ⏳  " + Texts_HomeView.reconnectingToCGM
                case .some(.discovering), .some(.connecting), .some(.notScanning), .none:
                    title = " ⏳  " + Texts_HomeView.connectingToCGM
                }
            } else {
                title = " ⚠️  " + Texts_HomeView.noDataSourceConnected
            }
        } else if !isMaster {
            title = UserDefaults.standard.followerDataSourceType.description

            switch UserDefaults.standard.followerDataSourceType {
            case .nightscout:
                if let hiddenUntil = followerURLHiddenUntil, hiddenUntil > Date() {
                    detail = showsFollowerURLHidingMessage ? Texts_HomeView.hidingUrlForXSeconds : ""
                    detailColor = showsFollowerURLHidingMessage ? ConstantsAppColors.urgent : ConstantsAppColors.dataSourceText
                } else if !UserDefaults.standard.nightscoutEnabled {
                    detail = Texts_HomeView.nightscoutNotEnabled
                    detailColor = ConstantsAppColors.urgent
                } else if UserDefaults.standard.nightscoutUrl == nil {
                    detail = Texts_HomeView.nightscoutURLMissing
                    detailColor = ConstantsAppColors.urgent
                } else if let patientName = UserDefaults.standard.followerPatientName {
                    detail = patientName
                } else {
                    let url = UserDefaults.standard.nightscoutUrl ?? ""
                    detail = url.count > 36 ? String(url.prefix(33)) + "..." : url
                }
            case .libreLinkUp, .libreLinkUpRussia:
                if UserDefaults.standard.libreLinkUpEmail == nil || UserDefaults.standard.libreLinkUpPassword == nil {
                    detail = Texts_HomeView.followerAccountCredentialsMissing
                    detailColor = ConstantsAppColors.urgent
                } else if UserDefaults.standard.libreLinkUpPreventLogin {
                    detail = Texts_HomeView.followerAccountCredentialsInvalid
                    detailColor = ConstantsAppColors.urgent
                } else {
                    detail = UserDefaults.standard.followerPatientName ?? ""
                }
            case .medtrumEasyView:
                if UserDefaults.standard.medtrumEasyViewEmail == nil || UserDefaults.standard.medtrumEasyViewPassword == nil {
                    detail = Texts_HomeView.followerAccountCredentialsMissing
                    detailColor = ConstantsAppColors.urgent
                } else if UserDefaults.standard.medtrumEasyViewPreventLogin {
                    detail = Texts_HomeView.followerAccountCredentialsInvalid
                    detailColor = ConstantsAppColors.urgent
                } else {
                    detail = UserDefaults.standard.followerPatientName ?? ""
                }
            case .dexcomShare:
                if UserDefaults.standard.dexcomShareAccountName == nil || UserDefaults.standard.dexcomSharePassword == nil {
                    detail = Texts_HomeView.followerAccountCredentialsMissing
                    detailColor = ConstantsAppColors.urgent
                } else if UserDefaults.standard.dexcomShareRegion == .none {
                    detail = Texts_HomeView.followerAccountCredentialsInvalid
                    detailColor = ConstantsAppColors.urgent
                } else {
                    detail = UserDefaults.standard.followerPatientName ?? ""
                }
            case .calendar:
                if UserDefaults.standard.calendarFollowCalendarId == nil {
                    detail = Texts_SettingsView.valueIsRequired
                    detailColor = ConstantsAppColors.urgent
                } else {
                    detail = UserDefaults.standard.followerPatientName ?? UserDefaults.standard.calendarFollowCalendarId ?? ""
                }
            case .jsonURL:
                if UserDefaults.standard.jsonFollowerHost == nil {
                    detail = Texts_SettingsView.valueIsRequired
                    detailColor = ConstantsAppColors.urgent
                } else {
                    detail = UserDefaults.standard.followerPatientName ?? UserDefaults.standard.jsonFollowerHost ?? ""
                }
            case .careLink:
                // CareLink exposes a native observable state instead of a public status-page API.
                let snapshot = CareLinkAccountState.shared.snapshot
                let patientName = snapshot.selectedPatient?.displayName ?? snapshot.metadata.patientName
                let showsPatient = snapshot.status == .active || snapshot.status == .connecting && patientName != nil
                if showsPatient {
                    detail = patientName ?? ""
                    if let remainingMinutes = snapshot.metadata.sensorRemainingMinutes {
                        let indicator = ConstantsHomeView.careLinkSensorIndicator(remainingMinutes: remainingMinutes)
                        detailSystemImage = indicator.systemImage
                        detailSystemImageColor = indicator.color
                        detailSystemImageAccessibilityLabel = Texts_HomeView.sensorLifetimeRemaining(Double(remainingMinutes).minutesToDaysAndHours())
                    }
                } else {
                    detail = snapshot.status.title
                    if snapshot.status != .connecting {
                        detailColor = snapshot.status.indicatorColor
                    }
                }
            }
        }

        // The phone's Bluetooth is off: say so in the data source row too, replacing the sensor age
        // (and the misleading "connecting" wording) until Bluetooth is back on.
        if isMaster, let transmitter = cgmTransmitter as? BluetoothTransmitter, transmitter.isBluetoothPoweredOff {
            if sensorState.title.isEmpty {
                title = " ⚠️  " + Texts_HomeView.bluetoothIsOff
            } else {
                detail = "⚠️ " + Texts_HomeView.bluetoothIsOff
                detailColor = ConstantsAppColors.urgent
            }
        }

        let watchHealth = isMaster && activeSensor != nil ? watchCollectorStatus() : .off
        var dataSource = RootHomeDataSourceState(
            title: title,
            showsWatchCollectorIcon: watchHealth != .off,
            watchCollectorHealth: watchHealth,
            dexcomConnectionMode: isMaster ? dexcomConnectionMode : nil,
            detail: detail,
            detailColor: detailColor,
            detailSystemImage: detailSystemImage,
            detailSystemImageColor: detailSystemImageColor,
            detailSystemImageAccessibilityLabel: detailSystemImageAccessibilityLabel,
            showsConnectionIcon: !isMaster,
            connectionColor: followerConnectionColor,
            showsKeepAliveIcon: !isMaster,
            keepAliveSystemImage: UserDefaults.standard.followerBackgroundKeepAliveType.keepAliveImageString,
            keepAliveColor: followerKeepAliveColor
        )

        dataSource.showsVehicleModeIcon = VehicleMode.isActive

        if UserDefaults.standard.enableAdjustment,
           let manager = bgPostProcessingManager,
           manager.shouldAllowBgAdjustmentForCurrentSource(),
           let adjustment = manager.latestActiveBgAdjustment(),
           adjustment.intercept.isFinite, abs(adjustment.intercept) > 0.0001 {
            let isMgDl = UserDefaults.standard.bloodGlucoseUnitIsMgDl
            let signedOffset = (adjustment.intercept < 0 ? "-" : "+") + abs(adjustment.intercept).mgDlToMmolAndToString(mgDl: isMgDl)
            dataSource.adjustmentOffsetText = signedOffset
            dataSource.adjustmentSystemImage = postProcessingSystemImage(adjustment: adjustment)
            dataSource.adjustmentOffsetColor = ConstantsBgAdjustment.offsetNeedsWarning(adjustment.intercept) ? ConstantsAppColors.warning : Color(.colorTertiary)
            dataSource.adjustmentOffsetAccessibilityLabel = String(format: Texts_HomeView.postProcessingOffsetAccessibility, signedOffset + " " + (isMgDl ? Texts_Common.mgdl : Texts_Common.mmol))
        }

        return dataSource
    }

    private func sensorAgeColor(timeLeftInMinutes: Double) -> Color {
        if timeLeftInMinutes < 0 {
            return ConstantsAppColors.sensorExpired
        } else if timeLeftInMinutes <= ConstantsHomeView.sensorProgressViewUrgentInMinutes {
            return ConstantsAppColors.sensorUrgent
        } else if timeLeftInMinutes <= ConstantsHomeView.sensorProgressViewWarningInMinutes {
            return ConstantsAppColors.sensorWarning
        }

        return ConstantsAppColors.sensorText
    }

    private func sensorNoiseState(activeSensor: Sensor?) -> RootHomeSensorNoiseState {
        guard UserDefaults.standard.isMaster,
              UserDefaults.standard.showSensorNoise,
              let activeSensor,
              activeSensor.noiseAlgorithmVersion == ConstantsSensorNoise.algorithmVersion,
              let latestReadingAt = activeSensor.noiseLatestReadingAt
        else {
            return RootHomeSensorNoiseState()
        }

        let readingAge = Date().timeIntervalSince(latestReadingAt)
        guard readingAge >= -TimeInterval(minutes: 5),
              readingAge <= ConstantsSensorNoise.rootWarningFreshness else {
            return RootHomeSensorNoiseState()
        }

        let rawState = SensorNoiseState(rawValue: activeSensor.noiseStateRaw) ?? .collecting
        let sensitivity = UserDefaults.standard.sensorNoiseSensitivity
        let persistedState = ConstantsSensorNoise.displayState(
            rawState: rawState,
            shortTermNoise: activeSensor.shortTermNoise?.doubleValue,
            longTermNoise: activeSensor.longTermNoise?.doubleValue,
            sensitivity: sensitivity
        )
        return RootHomeSensorNoiseState(
            showsIndicator: true,
            indicatorColor: persistedState.displayColor,
            indicatorAccessibilityLabel: Texts_HomeView.sensorManagementNoiseTitle + ": " + persistedState.localizedTitle
        )
    }

    private var followerConnectionIsRecent: Bool {
        guard let lastConnection = UserDefaults.standard.timeStampOfLastFollowerConnection else { return false }

        return lastConnection > Date().addingTimeInterval(-Double(UserDefaults.standard.followerDataSourceType.secondsUntilFollowerDisconnectWarning))
    }

    private var followerConnectionColor: Color {
        // CareLink publishes account and connection state directly. A previous successful reading
        // must not keep Home green after the retained browser session requires a new login.
        if UserDefaults.standard.followerDataSourceType == .careLink {
            return CareLinkAccountState.shared.snapshot.status.indicatorColor
        }

        // Calendar Follow has its own payload status. Use this instead of the
        // generic follower connection timestamp so the Home dot matches Settings.
        if UserDefaults.standard.followerDataSourceType == .calendar {
            switch CalendarShareStatus(rawValue: UserDefaults.standard.calendarFollowStatus) ?? .notConfigured {
            case .active:
                return ConstantsAppColors.normal
            case .waiting:
                return ConstantsAppColors.warning
            case .noData, .notConfigured:
                return .gray
            case .stale:
                return .orange
            case .error:
                return ConstantsAppColors.urgent
            }
        }

        return followerConnectionIsRecent ? ConstantsAppColors.normal : ConstantsAppColors.urgent
    }

    private var followerKeepAliveColor: Color {
        guard UserDefaults.standard.followerBackgroundKeepAliveType == .heartbeat,
              let lastHeartbeat = UserDefaults.standard.timeStampOfLastHeartBeat,
              let warningInterval = UserDefaults.standard.secondsUntilHeartBeatDisconnectWarning
        else {
            return ConstantsAppColors.secondaryText
        }

        return lastHeartbeat > Date().addingTimeInterval(-warningInterval) ? ConstantsAppColors.normal : ConstantsAppColors.urgent
    }

    // MARK: - Visibility and Controls

    private func visibilityState(
        sensorState: RootHomeSensorState,
        careLinkSnapshot: CareLinkStatusSnapshot,
        usesScreenLockNightLayout: Bool
    ) -> RootHomeVisibilityState {
        let dataFlowPolicy = UserDefaults.standard.dataFlowPolicy
        // CareLink capabilities come from each response: pump, IOB-only and glucose-only accounts
        // share one follower selection but must not reserve the same Home rows.
        let showsPump = dataFlowPolicy.importsTherapyFromCareLink
            ? careLinkSnapshot.pump.isReported
            : dataFlowPolicy.showsPumpData
        let showsTherapyStatus = dataFlowPolicy.importsTherapyFromCareLink
            ? careLinkSnapshot.aidStatus != nil
            : dataFlowPolicy.showsTherapyStatus

        return RootHomeVisibilityState(
            showsPump: showsPump && !usesScreenLockNightLayout,
            showsLoop: showsTherapyStatus && !usesScreenLockNightLayout,
            showsMiniChart: UserDefaults.standard.showMiniChart && !usesScreenLockNightLayout,
            showsStatistics: UserDefaults.standard.showStatistics && !usesScreenLockNightLayout,
            showsSensor: !sensorState.maxAge.isEmpty && !usesScreenLockNightLayout,
            showsDataSource: !usesScreenLockNightLayout,
            showsClock: usesScreenLockNightLayout && UserDefaults.standard.showClockWhenScreenIsLocked
        )
    }

    private func controlsState(alertManager: AlertManager?, bgPostProcessingManager: BgPostProcessingManager?) -> RootHomeControlsState {
        let adjustment = UserDefaults.standard.enableAdjustment ? bgPostProcessingManager?.latestActiveBgAdjustment() : nil
        return RootHomeControlsState(
            statisticsDays: UserDefaults.standard.daysToUseStatistics,
            clockText: state.controls.clockText,
            sensorButtonEnabled: UserDefaults.standard.isMaster,
            postProcessingSystemImage: postProcessingSystemImage(adjustment: adjustment),
            postProcessingEnabled: UserDefaults.standard.enableAdjustment || UserDefaults.standard.enableSmoothing ||
                UserDefaults.standard.enableLatestReadingSmoothing,
            snoozeSystemImage: snoozeSystemImage(alertManager: alertManager),
            snoozeStatus: alertManager?.snoozeStatus() ?? .inactive,
            snoozedAlarms: alertManager?.snoozedAlarms().map { RootHomeAlarmPill.Snoozed(title: $0.kind.shortTitle, until: $0.until) } ?? [],
            allAlarmsSnoozedUntil: UserDefaults.standard.snoozeAllAlertsUntilDate,
            bluetoothIsOff: bluetoothIsOffForMasterCGM
        )
    }

    private func postProcessingSystemImage(adjustment: BgAdjustment?) -> String {
        let symbolBaseName: String

        if !UserDefaults.standard.enableAdjustment {
            symbolBaseName = "dial.low"
        } else if let adjustment, adjustment.slope.round(toDecimalPlaces: 2) != 1 {
            symbolBaseName = "dial.high"
        } else {
            symbolBaseName = "dial.medium"
        }

        return UserDefaults.standard.enableSmoothing ? symbolBaseName + ".fill" : symbolBaseName
    }

    private func snoozeSystemImage(alertManager: AlertManager?) -> String {
        switch alertManager?.snoozeStatus() {
        case .allSnoozed:
            return "speaker.slash.fill"
        case .urgent, .notUrgent:
            return "speaker.slash"
        default:
            return "speaker.wave.2"
        }
    }

    // MARK: - Publishing

    private func updateState(_ update: @escaping (inout RootHomeState) -> Void) {
        guard Thread.isMainThread else {
            DispatchQueue.main.async {
                self.updateState(update)
            }

            return
        }

        var newState = state
        update(&newState)
        publish(newState)
    }

    private func publish(_ state: RootHomeState) {
        var transaction = Transaction()
        transaction.animation = nil
        withTransaction(transaction) {
            self.state = state
        }
    }

    private func formattedLimit(_ value: Double, isMgDl: Bool) -> String {
        value.bgValueToString(mgDl: isMgDl)
    }

}

// MARK: - View Actions

/// Commands emitted by controls in the SwiftUI home screen.
///
/// RootTabView supplies navigation and presentation commands. The remaining service commands are
/// supplied by RootApplicationCoordinator while its presentation responsibilities are extracted.
struct RootHomeActions {
    var showSnooze: () -> Void = {}
    var queueSensorHealthTest: (SensorHealthTestKind) -> Void = { _ in }
    var showBgReadings: () -> Void = {}
    var showSensorManagement: () -> Void = {}
    var showCalibration: () -> Void = {}
    var showBgAdjustments: () -> Void = {}
    var toolbarLongPressActivated: () -> Void = {}
    var showHideItems: () -> Void = {}
    var toggleScreenLock: () -> Void = {}
    var keepScreenAwake: () -> Void = {}
    var refreshPumpAndLoopStatus: () -> Void = {}
    var statisticsDaysChanged: (Int) -> Void = { _ in }
    var cycleStatisticsType: () -> Void = {}
    var hideFollowerUrl: () -> Void = {}
    var showAIDStatus: () -> Void = {}
    var showBluetooth: () -> Void = {}
    /// The entry panel over Home opened or closed.
    var entryPanelChanged: (Bool) -> Void = { _ in }
}

/// When Home says the sensor is not being heard (JugglucoNG "sensor reach").
enum RootHomeSensorReach {
    /// Sensors that send a reading every minute are missed after three; the others after
    /// two missed five-minute readings, when Home already greys the value out.
    static func thresholdMinutes(for transmitterType: CGMTransmitterType?) -> Double {
        switch transmitterType {
        case .Libre2, .Libre3, .sibionics2, .sibionicsGs3China, .sibionicsGs1Pro: return 3
        default: return 11
        }
    }

    static func isOutOfReach(minutesSinceReading: Double, transmitterType: CGMTransmitterType?) -> Bool {
        minutesSinceReading >= thresholdMinutes(for: transmitterType)
    }
}
