//
//  xDripWidgetBundle.swift
//  XDripWidget
//
//  Created by Paul Plant on 30/12/23.
//  Copyright © 2023 Johan Degraeve. All rights reserved.
//

import AppIntents
import SwiftUI
import WidgetKit

@main
struct XDripWidgetBundle: WidgetBundle {
    var body: some Widget {
        XDripWidget()
        if #available(iOSApplicationExtension 17.0, *) {
            AdaptiveStatusWidget()
        }
        XDripWidgetLiveActivity()
        if #available(iOS 18.0, *) {
            LogCarbsControlWidget()
            SnoozeAllControlWidget()
            QuietWindowControlWidget()
            SpeakReadingsControlWidget()
        }
    }
}

// MARK: - Control Center (iOS 18)
// The controls for Control Center, the Lock Screen and the Action button (docs/control-center.md).
// Their values come from the state the app writes to the app group; their intents run in the app.

/// The controls' status words, in the Common table.
private enum ControlCenterText {
    static var on: String { String(localized: "controlCenter.on", defaultValue: "On", table: "Common") }
    static var off: String { String(localized: "controlCenter.off", defaultValue: "Off", table: "Common") }
    static var locked: String { String(localized: "controlCenter.locked", defaultValue: "Locked", table: "Common") }
    static var until: String { String(localized: "controlCenter.until", defaultValue: "Until %@", table: "Common") }
    static var logCarbs: String { String(localized: "controlCenter.logCarbs", defaultValue: "Log carbs", table: "Common") }
}

private extension ControlCenterState {
    static func stored() -> ControlCenterState {
        load(from: UserDefaults(suiteName: Bundle.main.appGroupSuiteName),
             bundleIdentifier: Bundle.main.mainAppBundleIdentifier)
    }
}

/// "Until 14:30" while on (no time right after turning on), "Locked" when restricted mode keeps it off.
private func controlStatus(_ value: ControlCenterSwitch, isOn: Bool) -> String {
    if isOn {
        guard value.isOn, let until = value.until else { return ControlCenterText.on }
        return String(format: ControlCenterText.until, until.formatted(date: .omitted, time: .shortened))
    }
    return value.isLocked ? ControlCenterText.locked : ControlCenterText.off
}

@available(iOS 18.0, *)
struct LogCarbsControlWidget: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "xdripControlLogCarbs") {
            ControlWidgetButton(action: LogCarbsControlIntent()) {
                Label(ControlCenterText.logCarbs, systemImage: "fork.knife")
            }
        }
        .displayName(LocalizedStringResource("controlCenter.logCarbs", defaultValue: "Log carbs", table: "Common"))
        .description(LocalizedStringResource("controlCenter.logCarbsDescription", defaultValue: "Opens the app to enter carbs.", table: "Common"))
    }
}

@available(iOS 18.0, *)
struct SnoozeAllControlWidget: ControlWidget {
    var body: some ControlWidgetConfiguration {
        AppIntentControlConfiguration(kind: "xdripControlSnoozeAll", provider: Provider()) { value in
            ControlWidgetToggle(
                LocalizedStringResource("controlCenter.snoozeAll", defaultValue: "Snooze all", table: "Common"),
                isOn: value.isOn,
                action: SetSnoozeAllControlIntent(duration: value.duration),
                valueLabel: { isOn in
                    Label(controlStatus(value, isOn: isOn), systemImage: isOn ? "bell.slash.fill" : "bell")
                }
            )
        }
        .displayName(LocalizedStringResource("controlCenter.snoozeAllName", defaultValue: "Snooze all alarms", table: "Common"))
        .description(LocalizedStringResource("controlCenter.snoozeAllDescription", defaultValue: "Silences alarms for the chosen time, like Snooze All in the app.", table: "Common"))
    }

    struct Provider: AppIntentControlValueProvider {
        func previewValue(configuration: ControlCenterDurationIntent) -> ControlCenterSwitch {
            ControlCenterSwitch(duration: configuration.duration)
        }

        func currentValue(configuration: ControlCenterDurationIntent) async throws -> ControlCenterSwitch {
            ControlCenterState.stored().snoozeAllSwitch(at: Date(), duration: configuration.duration)
        }
    }
}

@available(iOS 18.0, *)
struct QuietWindowControlWidget: ControlWidget {
    var body: some ControlWidgetConfiguration {
        AppIntentControlConfiguration(kind: "xdripControlQuietWindow", provider: Provider()) { value in
            ControlWidgetToggle(
                LocalizedStringResource("controlCenter.quietWindow", defaultValue: "Quiet window", table: "Common"),
                isOn: value.isOn,
                action: SetQuietWindowControlIntent(duration: value.duration),
                valueLabel: { isOn in
                    Label(controlStatus(value, isOn: isOn), systemImage: isOn ? "moon.zzz.fill" : "moon.zzz")
                }
            )
        }
        .displayName(LocalizedStringResource("controlCenter.quietWindow", defaultValue: "Quiet window", table: "Common"))
        .description(LocalizedStringResource("controlCenter.quietWindowDescription", defaultValue: "Holds back alarm sounds for the chosen time. Lows still break through after a few minutes.", table: "Common"))
    }

    struct Provider: AppIntentControlValueProvider {
        func previewValue(configuration: ControlCenterDurationIntent) -> ControlCenterSwitch {
            ControlCenterSwitch(duration: configuration.duration)
        }

        func currentValue(configuration: ControlCenterDurationIntent) async throws -> ControlCenterSwitch {
            ControlCenterState.stored().quietWindowSwitch(at: Date(), duration: configuration.duration)
        }
    }
}

@available(iOS 18.0, *)
struct SpeakReadingsControlWidget: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "xdripControlSpeakReadings", provider: Provider()) { isSpeaking in
            ControlWidgetToggle(
                LocalizedStringResource("controlCenter.speakReadings", defaultValue: "Speak readings", table: "Common"),
                isOn: isSpeaking,
                action: SetSpeakReadingsControlIntent(),
                valueLabel: { isOn in
                    Label(isOn ? ControlCenterText.on : ControlCenterText.off,
                          systemImage: isOn ? "speaker.wave.2.fill" : "speaker.slash")
                }
            )
        }
        .displayName(LocalizedStringResource("controlCenter.speakReadings", defaultValue: "Speak readings", table: "Common"))
        .description(LocalizedStringResource("controlCenter.speakReadingsDescription", defaultValue: "Reads new glucose values aloud.", table: "Common"))
    }

    struct Provider: ControlValueProvider {
        var previewValue: Bool { false }

        func currentValue() async throws -> Bool {
            ControlCenterState.stored().speakReadings
        }
    }
}
