//
//  WidgetSharedUserDefaultsModel.swift
//  xDrip Widget Extension
//
//  Created by Paul Plant on 4/3/24.
//  Copyright © 2024 Johan Degraeve. All rights reserved.
//

import Foundation
#if canImport(AppIntents)
import AppIntents
#endif

/// model of the data we'll store in the shared app group to pass from the watch app to the widgets
struct WidgetSharedUserDefaultsModel: Codable, Equatable {
    private static let widgetDataKeyPrefix = "widgetSharedUserDefaults"
    private static let keepAliveDisabledMessageKeyPrefix = "widgetKeepAliveDisabledMessage"

    static func widgetDataKey(for bundleIdentifier: String) -> String {
        "\(widgetDataKeyPrefix).\(bundleIdentifier)"
    }

    static func keepAliveDisabledMessageKey(for bundleIdentifier: String) -> String {
        "\(keepAliveDisabledMessageKeyPrefix).\(bundleIdentifier)"
    }

    var bgReadingValues: [Double]
    var bgReadingDatesAsDouble: [Double]
    var isMgDl: Bool
    var slopeOrdinal: Int
    var deltaValueInUserUnit: Double
    var urgentLowLimitInMgDl: Double
    var lowLimitInMgDl: Double
    var highLimitInMgDl: Double
    var urgentHighLimitInMgDl: Double
    var dataSourceDescription: String
    var followerPatientName: String?
    
    var aidStatus: AIDStatus?
    var therapyMetrics: TherapyMetricsSnapshot? = nil
    
    var allowStandByHighContrast: Bool
    var forceStandByBigNumbers: Bool

    /// Experimental forecast; optional so data written by older builds still decodes.
    var experimentalForecast: ExperimentalCompanionForecast? = nil
    /// Experimental line style for glucose (Settings > Experimental); optional for the same reason.
    var experimentalGlucoseLine: Bool? = nil
    /// Adaptive Status widget: the last 24 hours and insulin on board; optional for the same reason.
    var adaptiveDaySummary: AdaptiveDaySummary? = nil
    var adaptiveActiveInsulin: AdaptiveActiveInsulin? = nil
}

/// Remember completed publications, not requests which may still be queued or replaced.
struct CompanionPublicationCache<Value: Equatable> {
    private var value: Value?
    private var refreshAt: Date?

    func shouldPublish(_ value: Value, at date: Date, force: Bool = false) -> Bool {
        force || self.value != value || refreshAt.map { date >= $0 } == true
    }

    // Remember only the next future boundary. A successful refresh consumes earlier deadlines.
    mutating func record(_ value: Value, at date: Date, refreshDates: [Date]) {
        self.value = value
        refreshAt = refreshDates.filter { $0 > date }.min()
    }
}

extension TherapyMetricsSnapshot {
    /// Empty local snapshots get a new reference date on every fetch. That date cannot change
    /// their presentation. Keep all timestamps for metrics which can appear or expire.
    var publicationValue: Self {
        var value = self
        if value.iob.amount == nil, value.iob.expiresAt == nil, value.iob.visibilityDeadline == nil,
           value.iob.reason == .noTreatments || value.iob.reason == .disabled {
            value.iob.referenceDate = .distantPast
        }
        if value.cob.amount == nil, value.cob.expiresAt == nil, value.cob.visibilityDeadline == nil,
           value.cob.reason == .noTreatments || value.cob.reason == .disabled {
            value.cob.referenceDate = .distantPast
        }
        return value
    }
}

/// An unchanged payload can still need publishing when a reading or status ages. These are
/// checked on existing requests; no timer or additional background wake is introduced.
func companionPublicationRefreshDates(readingDate: Date?, aidStatus: AIDStatus?, therapyMetrics: TherapyMetricsSnapshot?) -> [Date] {
    var dates: [Date] = []
    if let readingDate {
        dates += [readingDate.addingTimeInterval(ConstantsWidgetExtension.bgReadingDateStaleInMinutes),
                  readingDate.addingTimeInterval(ConstantsWidgetExtension.bgReadingDateVeryStaleInMinutes)]
    }
    for date in [aidStatus?.statusUpdatedAt, aidStatus?.lastActivityAt].compactMap({ $0 }) {
        dates += [date.addingTimeInterval(-ConstantsHomeView.aidStatusFutureTolerance),
                  date.addingTimeInterval(ConstantsHomeView.loopShowWarningAfterMinutes),
                  date.addingTimeInterval(ConstantsHomeView.loopShowNoDataAfterMinutes)]
    }
    if let therapyMetrics {
        for metric in [therapyMetrics.iob, therapyMetrics.cob] {
            dates += [metric.referenceDate.addingTimeInterval(-60)]
            dates += [metric.expiresAt, metric.visibilityDeadline].compactMap { $0 }
        }
    }
    return dates
}

// MARK: - Control Center (iOS 18)

/// What the Control Center controls show (docs/control-center.md). The app writes it to the app group,
/// the widget extension reads it.
struct ControlCenterState: Codable, Equatable {
    var snoozeAllUntil: Date?
    var quietWindowUntil: Date?
    var speakReadings = false
    /// Restricted mode is on: the quiet window control may end a window, not start one.
    var quietWindowLocked = false

    static func key(for bundleIdentifier: String) -> String {
        "controlCenterState.\(bundleIdentifier)"
    }

    /// What a reader sees: everything off when nothing usable is stored.
    static func load(from defaults: UserDefaults?, bundleIdentifier: String) -> ControlCenterState {
        guard let data = defaults?.data(forKey: key(for: bundleIdentifier)),
              let state = try? JSONDecoder().decode(ControlCenterState.self, from: data) else {
            return ControlCenterState()
        }
        return state
    }

    /// Writes the state when it differs from what a reader sees, and says whether it did.
    @discardableResult
    func save(to defaults: UserDefaults?, bundleIdentifier: String) -> Bool {
        guard let defaults,
              self != Self.load(from: defaults, bundleIdentifier: bundleIdentifier),
              let data = try? JSONEncoder().encode(self) else { return false }
        defaults.set(data, forKey: Self.key(for: bundleIdentifier))
        return true
    }

    /// Without the ends that have passed, so that a window which ran out equals no window.
    func normalized(at date: Date) -> ControlCenterState {
        var state = self
        if let until = state.snoozeAllUntil, until <= date { state.snoozeAllUntil = nil }
        if let until = state.quietWindowUntil, until <= date { state.quietWindowUntil = nil }
        return state
    }

    func snoozeAllSwitch(at date: Date, duration: ControlCenterDuration) -> ControlCenterSwitch {
        let until = normalized(at: date).snoozeAllUntil
        return ControlCenterSwitch(isOn: until != nil, until: until, duration: duration)
    }

    func quietWindowSwitch(at date: Date, duration: ControlCenterDuration) -> ControlCenterSwitch {
        let until = normalized(at: date).quietWindowUntil
        return ControlCenterSwitch(isOn: until != nil, until: until, isLocked: until == nil && quietWindowLocked,
                                   duration: duration)
    }
}

/// What a toggle control shows.
struct ControlCenterSwitch: Equatable {
    var isOn = false
    var until: Date?
    /// Off, and restricted mode keeps it off.
    var isLocked = false
    /// How long turning it on lasts, as set in the control's configuration.
    var duration = ControlCenterDuration.standard
}

/// What flipping a toggle does.
enum ControlCenterChange: Equatable {
    case start, end, nothing

    init(turnOn: Bool, isRunning: Bool, isLocked: Bool = false) {
        if turnOn {
            self = isLocked ? .nothing : .start
        } else {
            self = isRunning ? .end : .nothing
        }
    }
}

/// How long a toggle lasts when turned on, in minutes: the quiet window screen's four choices.
enum ControlCenterDuration: Int, CaseIterable {
    case thirtyMinutes = 30
    case oneHour = 60
    case twoHours = 120
    case threeHours = 180

    static let standard = ControlCenterDuration.oneHour
}

#if canImport(AppIntents)

/// What the controls ask of the app. Their intents run in the app's process, where it registers
/// the handler at launch.
@MainActor protocol ControlCenterHandling: AnyObject {
    func setSnoozeAll(_ isOn: Bool, minutes: Int)
    func setQuietWindow(_ isOn: Bool, minutes: Int)
    func setSpeakReadings(_ isOn: Bool)
    func openCarbsEntry()
}

@MainActor enum ControlCenterBridge {
    static var handler: ControlCenterHandling?

    /// Fails rather than report a change that did not happen.
    static func requireHandler() throws -> ControlCenterHandling {
        guard let handler else { throw ControlCenterUnavailable() }
        return handler
    }
}

struct ControlCenterUnavailable: Error {}

extension ControlCenterDuration: AppEnum {
    static var typeDisplayRepresentation: TypeDisplayRepresentation {
        TypeDisplayRepresentation(name: LocalizedStringResource("controlCenter.duration", defaultValue: "Duration", table: "Common"))
    }

    static var caseDisplayRepresentations: [ControlCenterDuration: DisplayRepresentation] = [
        .thirtyMinutes: DisplayRepresentation(title: LocalizedStringResource("controlCenter.minutes30", defaultValue: "30 minutes", table: "Common")),
        .oneHour: DisplayRepresentation(title: LocalizedStringResource("controlCenter.hour1", defaultValue: "1 hour", table: "Common")),
        .twoHours: DisplayRepresentation(title: LocalizedStringResource("controlCenter.hours2", defaultValue: "2 hours", table: "Common")),
        .threeHours: DisplayRepresentation(title: LocalizedStringResource("controlCenter.hours3", defaultValue: "3 hours", table: "Common"))
    ]
}

/// The configuration of the snooze all and quiet window controls.
@available(iOS 18.0, *)
struct ControlCenterDurationIntent: ControlConfigurationIntent {
    static var title: LocalizedStringResource = LocalizedStringResource("controlCenter.duration", defaultValue: "Duration", table: "Common")
    static let isDiscoverable: Bool = false

    @Parameter(title: LocalizedStringResource("controlCenter.duration", defaultValue: "Duration", table: "Common"), default: .oneHour)
    var duration: ControlCenterDuration
}

/// Snooze All, as on the app's snooze screen. Silencing alarms needs an unlocked device.
@available(iOS 18.0, *)
struct SetSnoozeAllControlIntent: SetValueIntent, LiveActivityIntent {
    static var title: LocalizedStringResource = LocalizedStringResource("controlCenter.snoozeAllName", defaultValue: "Snooze all alarms", table: "Common")
    static let isDiscoverable: Bool = false
    static var authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @Parameter(title: LocalizedStringResource("controlCenter.snoozeAllName", defaultValue: "Snooze all alarms", table: "Common"))
    var value: Bool

    @Parameter(title: LocalizedStringResource("controlCenter.duration", defaultValue: "Duration", table: "Common"))
    var duration: ControlCenterDuration

    init() {}

    init(duration: ControlCenterDuration) {
        self.duration = duration
    }

    @MainActor func perform() async throws -> some IntentResult {
        try ControlCenterBridge.requireHandler().setSnoozeAll(value, minutes: duration.rawValue)
        return .result()
    }
}

/// The quiet window, Glucy's quick settings tile. Silencing alarms needs an unlocked device.
@available(iOS 18.0, *)
struct SetQuietWindowControlIntent: SetValueIntent, LiveActivityIntent {
    static var title: LocalizedStringResource = LocalizedStringResource("controlCenter.quietWindow", defaultValue: "Quiet window", table: "Common")
    static let isDiscoverable: Bool = false
    static var authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @Parameter(title: LocalizedStringResource("controlCenter.quietWindow", defaultValue: "Quiet window", table: "Common"))
    var value: Bool

    @Parameter(title: LocalizedStringResource("controlCenter.duration", defaultValue: "Duration", table: "Common"))
    var duration: ControlCenterDuration

    init() {}

    init(duration: ControlCenterDuration) {
        self.duration = duration
    }

    @MainActor func perform() async throws -> some IntentResult {
        try ControlCenterBridge.requireHandler().setQuietWindow(value, minutes: duration.rawValue)
        return .result()
    }
}

@available(iOS 18.0, *)
struct SetSpeakReadingsControlIntent: SetValueIntent, LiveActivityIntent {
    static var title: LocalizedStringResource = LocalizedStringResource("controlCenter.speakReadings", defaultValue: "Speak readings", table: "Common")
    static let isDiscoverable: Bool = false

    @Parameter(title: LocalizedStringResource("controlCenter.speakReadings", defaultValue: "Speak readings", table: "Common"))
    var value: Bool

    @MainActor func perform() async throws -> some IntentResult {
        try ControlCenterBridge.requireHandler().setSpeakReadings(value)
        return .result()
    }
}

enum ControlCenterScreen: String, AppEnum {
    case carbs

    static var typeDisplayRepresentation: TypeDisplayRepresentation {
        TypeDisplayRepresentation(name: LocalizedStringResource("controlCenter.screen", defaultValue: "Screen", table: "Common"))
    }

    static var caseDisplayRepresentations: [ControlCenterScreen: DisplayRepresentation] = [
        .carbs: DisplayRepresentation(title: LocalizedStringResource("controlCenter.logCarbs", defaultValue: "Log carbs", table: "Common"))
    ]
}

/// Opens the app on the carbs entry.
@available(iOS 18.0, *)
struct LogCarbsControlIntent: OpenIntent {
    static var title: LocalizedStringResource = LocalizedStringResource("controlCenter.logCarbs", defaultValue: "Log carbs", table: "Common")
    static let isDiscoverable: Bool = false

    @Parameter(title: LocalizedStringResource("controlCenter.screen", defaultValue: "Screen", table: "Common"))
    var target: ControlCenterScreen

    init() {
        target = .carbs
    }

    @MainActor func perform() async throws -> some IntentResult {
        try ControlCenterBridge.requireHandler().openCarbsEntry()
        return .result()
    }
}

#endif
