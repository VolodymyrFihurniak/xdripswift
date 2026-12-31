//
//  ConstantsAppColors.swift
//  xdrip
//
//  Created by Paul Plant on 11/7/26.
//  Copyright © 2026 Johan Degraeve. All rights reserved.
//

import CoreLocation
import SwiftUI
import UIKit

/// Shared semantic colour palette for the application interface.
///
/// The `theme…` colours live in `Resources/Assets.xcassets` with a light variant; their dark value is the
/// look the app always had. Widgets, the Live Activity and the watch force the dark value.
enum ConstantsAppColors {

    // MARK: - Base

    static let background = ThemeColor.background
    static let groupedBackground = Color("themeGroupedBackground")
    static let primaryText = Color("colorPrimary")
    static let secondaryText = Color("colorSecondary")
    static let tertiaryText = Color("colorTertiary")
    static let disabledText = Color.gray

    // MARK: - Conventional rows

    /// Default text hierarchy for ordinary title/detail rows. Semantic status and indicator
    /// colours remain owned by their individual presentations.
    static let rowTitleText = primaryText
    static let rowDetailText = secondaryText

    // MARK: - Status

    static let normal = ThemeColor.normal
    static let warning = ThemeColor.warning
    static let caution = ThemeColor.caution
    static let urgent = ThemeColor.urgent
    static let accent = Color.blue

    // MARK: - Home

    static let homePanelBackground = Color("themePanel")
    static let card = ThemeColor.card
    static let secondCard = ThemeColor.secondCard
    static let forecast = ThemeColor.forecast
    static let insulinOnBoard = ThemeColor.insulinOnBoard
    static let carbsOnBoard = ThemeColor.carbsOnBoard
    static let toolbarIcon = ThemeColor.ink
    static let toolbarLockedIcon = urgent
    static let toolbarAction = Color("themeAction")
    static let toolbarDestructiveAction = urgent
    static let toolbarNeutralAction = primaryText
    static let navigationTint = accent
    static let selectedTab = navigationTint
    static let clockText = Color.gray
    static let dataSourceText = secondaryText

    // MARK: - Sensor

    static let sensorText = ThemeColor.ink.opacity(0.67)
    static let sensorProgress = Color.gray
    static let sensorWarning = warning
    static let sensorUrgent = caution
    static let sensorExpired = urgent

    // MARK: - Dexcom connection modes

    static let dexcomPrimaryMode = Color(red: 0.20, green: 0.82, blue: 0.96)
    static let dexcomCoexistenceMode = Color(red: 0.72, green: 0.40, blue: 1.0)

    // MARK: - Statistics

    /// SwiftUI-native statistics colours used by pie charts and TIR value labels.
    static let statisticsLow = urgent
    static let statisticsInRange = normal
    static let statisticsHigh = warning

    // MARK: - AGP

    /// Shared on-screen AGP palette. Printable reports retain their separate print-optimised colours.
    static let agpTargetFill = statisticsInRange.opacity(0.12)
    static let agpTargetRule = statisticsInRange.opacity(0.28)
    static let agpOuterBand = Color.cyan.opacity(0.18)
    static let agpInnerBand = Color.cyan.opacity(0.36)
    static let agpMedian = Color.cyan.opacity(0.85)
    static let agpXAxisGridLine = ThemeColor.ink.opacity(0.168)
    static let agpYAxisGridLine = ThemeColor.ink.opacity(0.126)
    static let agpObjectiveGridLine = ThemeColor.ink.opacity(0.35)
    static let agpPlotBorder = Color(.separator).opacity(0.45)

}

extension DexcomConnectionMode {
    var color: Color {
        switch self {
        case .primary: return ConstantsAppColors.dexcomPrimaryMode
        case .coexistence: return ConstantsAppColors.dexcomCoexistenceMode
        }
    }
}

// MARK: - Appearance policy
//
// Settings > Appearance: light, dark, by schedule, or as the iPhone. Foundation only, so that
// AppearancePolicyTests also run on Linux.

/// The two looks of the app. Raw values are stored in UserDefaults.
enum AppearanceTheme: String {
    case light
    case dark
}

/// How Automatic changes the look.
enum AppearanceScheduleKind: String {
    case sunsetToSunrise
    case custom
}

struct AppearanceLocation: Equatable {
    var latitude: Double
    var longitude: Double
}

/// Everything that decides the look.
struct AppearanceConfiguration: Equatable {
    /// The look picked by hand. Dark is what the app always looked like, so it is the default.
    var theme = AppearanceTheme.dark
    var followsSystem = false
    var isAutomatic = false
    var scheduleKind = AppearanceScheduleKind.custom
    /// The custom hours, in minutes after midnight.
    var lightStartMinutes = 7 * 60
    var darkStartMinutes = 21 * 60
    /// Where the phone was when sunrise and sunset were last looked up.
    var location: AppearanceLocation?
    /// A look tapped while Automatic is on. It holds until the next scheduled change.
    var overrideTheme: AppearanceTheme?
    var overrideUntil: Date?

    /// Sunset to sunrise needs a place; without one the custom hours are used.
    var usesSunTimes: Bool { scheduleKind == .sunsetToSunrise && location != nil }

    /// A thumbnail was tapped. With Automatic on, the tapped look holds until the next change.
    mutating func select(_ selected: AppearanceTheme, at date: Date, calendar: Calendar) {
        if followsSystem || !isAutomatic {
            followsSystem = false
            theme = selected
            clearOverride()
        } else if selected == AppearancePolicy.scheduledTheme(for: self, at: date, calendar: calendar) {
            clearOverride()
        } else {
            overrideTheme = selected
            overrideUntil = AppearancePolicy.nextChange(for: self, after: date, calendar: calendar)?.date ?? .distantFuture
        }
    }

    /// `shown` is the look on screen now; turning Automatic off keeps it.
    mutating func setAutomatic(_ isOn: Bool, shown: AppearanceTheme) {
        if isOn {
            followsSystem = false
        } else if isAutomatic {
            theme = shown
        }
        isAutomatic = isOn
        clearOverride()
    }

    /// "Same as iPhone" and Automatic exclude each other.
    mutating func setFollowsSystem(_ isOn: Bool, shown: AppearanceTheme) {
        if isOn {
            isAutomatic = false
        } else if followsSystem {
            theme = shown
        }
        followsSystem = isOn
        clearOverride()
    }

    mutating func clearOverride() {
        overrideTheme = nil
        overrideUntil = nil
    }
}

struct AppearanceChange: Equatable {
    let date: Date
    let theme: AppearanceTheme
}

enum AppearancePolicy {
    /// The look at `date`; nil when the app follows the iPhone.
    static func theme(for configuration: AppearanceConfiguration, at date: Date, calendar: Calendar) -> AppearanceTheme? {
        if configuration.followsSystem { return nil }
        guard configuration.isAutomatic else { return configuration.theme }
        if let override = configuration.overrideTheme, let until = configuration.overrideUntil, date < until {
            return override
        }
        return scheduledTheme(for: configuration, at: date, calendar: calendar)
    }

    /// What the schedule says at `date`, without a tapped override.
    static func scheduledTheme(for configuration: AppearanceConfiguration, at date: Date, calendar: Calendar) -> AppearanceTheme {
        if configuration.usesSunTimes, let location = configuration.location {
            return sunTheme(at: date, location: location, calendar: calendar)
        }
        let components = calendar.dateComponents([.hour, .minute], from: date)
        let minutes = (components.hour ?? 0) * 60 + (components.minute ?? 0)
        let light = configuration.lightStartMinutes
        let dark = configuration.darkStartMinutes
        let isLight: Bool
        if light < dark {
            isLight = minutes >= light && minutes < dark
        } else {
            // Light hours that run past midnight; equal hours mean light all day.
            isLight = light == dark || minutes >= light || minutes < dark
        }
        return isLight ? .light : .dark
    }

    /// The next time the schedule changes the look; nil when it does not.
    static func nextChange(for configuration: AppearanceConfiguration, after date: Date, calendar: Calendar) -> AppearanceChange? {
        if configuration.usesSunTimes, let location = configuration.location {
            let current = sunTheme(at: date, location: location, calendar: calendar)
            return sunChanges(around: date, location: location, calendar: calendar)
                .first { $0.date > date && $0.theme != current }
        }
        guard configuration.lightStartMinutes != configuration.darkStartMinutes else { return nil }
        let starts: [(minutes: Int, theme: AppearanceTheme)] = [(configuration.lightStartMinutes, .light),
                                                              (configuration.darkStartMinutes, .dark)]
        return starts.compactMap { start -> AppearanceChange? in
            let components = DateComponents(hour: start.minutes / 60, minute: start.minutes % 60)
            guard let next = calendar.nextDate(after: date, matching: components, matchingPolicy: .nextTime) else { return nil }
            return AppearanceChange(date: next, theme: start.theme)
        }
        .min { $0.date < $1.date }
    }

    private static func sunTheme(at date: Date, location: AppearanceLocation, calendar: Calendar) -> AppearanceTheme {
        let changes = sunChanges(around: date, location: location, calendar: calendar)
        if let last = changes.last(where: { $0.date <= date }) { return last.theme }
        // No sunrise or sunset yet: before a sunrise it is night, before a sunset it is day.
        if let first = changes.first { return first.theme == .light ? .dark : .light }
        // Polar day or night.
        return SolarTimes.day(containing: noon(of: date, calendar: calendar), location: location) == .alwaysUp ? .light : .dark
    }

    /// Sunrises and sunsets from the day before `date` to two days after it, in time order.
    private static func sunChanges(around date: Date, location: AppearanceLocation, calendar: Calendar) -> [AppearanceChange] {
        let today = noon(of: date, calendar: calendar)
        return (-1 ... 2).flatMap { offset -> [AppearanceChange] in
            guard let day = calendar.date(byAdding: .day, value: offset, to: today),
                  case .normal(let sunrise, let sunset) = SolarTimes.day(containing: day, location: location) else { return [] }
            return [AppearanceChange(date: sunrise, theme: .light), AppearanceChange(date: sunset, theme: .dark)]
        }
        .sorted { $0.date < $1.date }
    }

    private static func noon(of date: Date, calendar: Calendar) -> Date {
        calendar.date(bySettingHour: 12, minute: 0, second: 0, of: date) ?? date
    }
}

/// Sunrise and sunset by the sunrise equation, good to a minute or two.
enum SolarTimes {
    enum Day: Equatable {
        case normal(sunrise: Date, sunset: Date)
        case alwaysUp
        case alwaysDown
    }

    /// `noon` is the local noon of the day asked for. East longitudes are positive.
    static func day(containing noon: Date, location: AppearanceLocation) -> Day {
        let julianNoon = noon.timeIntervalSince1970 / 86_400 + 2_440_587.5
        let dayNumber = (julianNoon - 2_451_545 + location.longitude / 360).rounded()
        let meanTime = dayNumber + 0.0008 - location.longitude / 360
        let anomaly = (357.5291 + 0.98560028 * meanTime).truncatingRemainder(dividingBy: 360)
        let center = 1.9148 * sine(anomaly) + 0.0200 * sine(2 * anomaly) + 0.0003 * sine(3 * anomaly)
        let ecliptic = (anomaly + center + 180 + 102.9372).truncatingRemainder(dividingBy: 360)
        let transit = 2_451_545 + meanTime + 0.0053 * sine(anomaly) - 0.0069 * sine(2 * ecliptic)
        let sineDeclination = sine(ecliptic) * sine(23.4397)
        let cosineDeclination = (1 - sineDeclination * sineDeclination).squareRoot()
        let cosineHourAngle = (sine(-0.833) - sine(location.latitude) * sineDeclination)
            / (cosine(location.latitude) * cosineDeclination)
        if cosineHourAngle > 1 { return .alwaysDown }
        if cosineHourAngle < -1 { return .alwaysUp }
        let halfDay = acos(cosineHourAngle) / (2 * Double.pi)
        return .normal(sunrise: date(julian: transit - halfDay), sunset: date(julian: transit + halfDay))
    }

    private static func sine(_ degrees: Double) -> Double { sin(degrees * Double.pi / 180) }

    private static func cosine(_ degrees: Double) -> Double { cos(degrees * Double.pi / 180) }

    private static func date(julian: Double) -> Date { Date(timeIntervalSince1970: (julian - 2_440_587.5) * 86_400) }
}

/// The appearance settings in UserDefaults.
struct AppearanceStore {
    enum Key {
        static let theme = "appearanceTheme"
        static let followsSystem = "appearanceFollowsSystem"
        static let automatic = "appearanceAutomatic"
        static let scheduleKind = "appearanceScheduleKind"
        static let lightStart = "appearanceLightStartMinutes"
        static let darkStart = "appearanceDarkStartMinutes"
        static let overrideTheme = "appearanceOverrideTheme"
        static let overrideUntil = "appearanceOverrideUntil"
        static let latitude = "appearanceLatitude"
        static let longitude = "appearanceLongitude"
        /// Where this phone is, and a tap that ends at the next change: not part of a settings backup.
        static let excludedFromBackups: Set<String> = [overrideTheme, overrideUntil, latitude, longitude]
    }

    let defaults: UserDefaults

    var configuration: AppearanceConfiguration {
        var configuration = AppearanceConfiguration()
        configuration.theme = defaults.string(forKey: Key.theme).flatMap(AppearanceTheme.init(rawValue:)) ?? configuration.theme
        configuration.followsSystem = defaults.bool(forKey: Key.followsSystem)
        configuration.isAutomatic = defaults.bool(forKey: Key.automatic)
        configuration.scheduleKind = defaults.string(forKey: Key.scheduleKind).flatMap(AppearanceScheduleKind.init(rawValue:)) ?? configuration.scheduleKind
        configuration.lightStartMinutes = minutes(Key.lightStart) ?? configuration.lightStartMinutes
        configuration.darkStartMinutes = minutes(Key.darkStart) ?? configuration.darkStartMinutes
        if let latitude = defaults.object(forKey: Key.latitude) as? Double,
           let longitude = defaults.object(forKey: Key.longitude) as? Double,
           (-90 ... 90).contains(latitude), (-180 ... 180).contains(longitude) {
            configuration.location = AppearanceLocation(latitude: latitude, longitude: longitude)
        }
        configuration.overrideTheme = defaults.string(forKey: Key.overrideTheme).flatMap(AppearanceTheme.init(rawValue:))
        configuration.overrideUntil = defaults.object(forKey: Key.overrideUntil) as? Date
        return configuration
    }

    func save(_ configuration: AppearanceConfiguration) {
        defaults.set(configuration.theme.rawValue, forKey: Key.theme)
        defaults.set(configuration.followsSystem, forKey: Key.followsSystem)
        defaults.set(configuration.isAutomatic, forKey: Key.automatic)
        defaults.set(configuration.scheduleKind.rawValue, forKey: Key.scheduleKind)
        defaults.set(configuration.lightStartMinutes, forKey: Key.lightStart)
        defaults.set(configuration.darkStartMinutes, forKey: Key.darkStart)
        defaults.set(configuration.location?.latitude, forKey: Key.latitude)
        defaults.set(configuration.location?.longitude, forKey: Key.longitude)
        defaults.set(configuration.overrideTheme?.rawValue, forKey: Key.overrideTheme)
        defaults.set(configuration.overrideUntil, forKey: Key.overrideUntil)
    }

    private func minutes(_ key: String) -> Int? {
        guard let value = defaults.object(forKey: key) as? Int, (0 ..< 24 * 60).contains(value) else { return nil }
        return value
    }
}

// MARK: - Appearance controller

extension Notification.Name {
    /// The appearance settings or the look changed.
    static let appearanceDidChange = Notification.Name("appearanceDidChange")
}

/// Puts the chosen look on every window of the app and follows the schedule while the app runs.
/// Widgets, the Live Activity, the watch and the notification views keep their own dark look.
@MainActor final class AppearanceController {
    static let shared = AppearanceController()

    let store = AppearanceStore(defaults: .standard)
    private var isNightLocked = false
    private var timer: Timer?
    private var observers: [NSObjectProtocol] = []

    var configuration: AppearanceConfiguration { store.configuration }

    /// The look on screen: the chosen or scheduled one, the iPhone's when the app follows it.
    var shownTheme: AppearanceTheme {
        AppearancePolicy.theme(for: configuration, at: Date(), calendar: .current) ?? systemTheme
    }

    /// The iPhone's look, which the app's window override does not change.
    private var systemTheme: AppearanceTheme {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        return scene?.screen.traitCollection.userInterfaceStyle == .light ? .light : .dark
    }

    /// Called once at launch.
    func start() {
        guard observers.isEmpty else { return }
        let names = [UIApplication.didBecomeActiveNotification, UIApplication.significantTimeChangeNotification,
                     UIWindow.didBecomeVisibleNotification, Notification.Name.NSSystemTimeZoneDidChange]
        observers = names.map { name in
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.apply() }
            }
        }
        apply()
    }

    /// Stores a change made in Settings and applies it at once.
    func update(_ change: (inout AppearanceConfiguration) -> Void) {
        var configuration = store.configuration
        change(&configuration)
        store.save(configuration)
        apply()
        NotificationCenter.default.post(name: .appearanceDidChange, object: nil)
    }

    /// The night lock is dark whatever look was chosen.
    func setNightLock(_ isLocked: Bool) {
        guard isNightLocked != isLocked else { return }
        isNightLocked = isLocked
        apply()
    }

    func apply(now: Date = Date()) {
        let configuration = store.configuration
        let theme: AppearanceTheme? = isNightLocked ? .dark : AppearancePolicy.theme(for: configuration, at: now, calendar: .current)
        let style: UIUserInterfaceStyle
        switch theme {
        case .light?: style = .light
        case .dark?: style = .dark
        case nil: style = .unspecified
        }
        var changed = false
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            for window in scene.windows where window.overrideUserInterfaceStyle != style {
                window.overrideUserInterfaceStyle = style
                changed = true
            }
        }
        if changed { NotificationCenter.default.post(name: .appearanceDidChange, object: nil) }
        scheduleNextCheck(configuration, now: now)
        AppearanceLocator.shared.refreshIfNeeded(for: configuration, now: now)
    }

    private func scheduleNextCheck(_ configuration: AppearanceConfiguration, now: Date) {
        timer?.invalidate()
        timer = nil
        guard !configuration.followsSystem, configuration.isAutomatic,
              let change = AppearancePolicy.nextChange(for: configuration, after: now, calendar: .current) else { return }
        // At most an hour ahead, so that a change missed for a clock reason corrects itself.
        let interval = min(max(change.date.timeIntervalSince(now) + 0.5, 1), 3600)
        timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.apply() }
        }
    }
}

/// One "while using the app" fix for sunset to sunrise. Only about a kilometre is kept.
@MainActor final class AppearanceLocator: NSObject, CLLocationManagerDelegate {
    static let shared = AppearanceLocator()
    private let manager = CLLocationManager()
    private var lastRequest: Date?

    override private init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyKilometer
    }

    var isDenied: Bool {
        manager.authorizationStatus == .denied || manager.authorizationStatus == .restricted
    }

    private var isAuthorized: Bool {
        manager.authorizationStatus == .authorizedWhenInUse || manager.authorizationStatus == .authorizedAlways
    }

    /// Asks for the permission the first time, then for the place.
    func locate() {
        lastRequest = nil
        if manager.authorizationStatus == .notDetermined {
            manager.requestWhenInUseAuthorization()
        } else if isAuthorized {
            lastRequest = Date()
            manager.requestLocation()
        }
    }

    /// Looks the place up again when the sun schedule is in use and the last look is six hours old.
    func refreshIfNeeded(for configuration: AppearanceConfiguration, now: Date) {
        guard configuration.isAutomatic, configuration.scheduleKind == .sunsetToSunrise, isAuthorized,
              lastRequest.map({ now.timeIntervalSince($0) >= 6 * 3600 }) ?? true,
              UIApplication.shared.applicationState != .background else { return }
        lastRequest = now
        manager.requestLocation()
    }

    private func received(_ location: CLLocation) {
        let place = AppearanceLocation(latitude: (location.coordinate.latitude * 100).rounded() / 100,
                                       longitude: (location.coordinate.longitude * 100).rounded() / 100)
        guard AppearanceController.shared.configuration.location != place else { return }
        AppearanceController.shared.update { $0.location = place }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let location = locations.last else { return }
        Task { @MainActor [weak self] in self?.received(location) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {}

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            if self.isAuthorized, AppearanceController.shared.configuration.scheduleKind == .sunsetToSunrise {
                self.lastRequest = Date()
                self.manager.requestLocation()
            }
            NotificationCenter.default.post(name: .appearanceDidChange, object: nil)
        }
    }
}
