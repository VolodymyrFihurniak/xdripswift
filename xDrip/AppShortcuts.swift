//
//  AppShortcuts.swift
//  xdrip
//
//  Created by Guy Shaviv on 31/12/2023.
//  Copyright © 2023 Johan Degraeve. All rights reserved.
//

import AppIntents
import Foundation
import os
import UIKit
import WidgetKit

struct AppsShortcuts: AppShortcutsProvider {
    @AppShortcutsBuilder
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: GlucoseIntent(),
            phrases: [
                "What is my glucose in \(.applicationName)",
                "What's my glucose in \(.applicationName)",
                "What is my glucose level in \(.applicationName)",
                "What's my glucose level in \(.applicationName)",
                "What is my \(.applicationName) glucose",
                "What's my \(.applicationName) glucose",
                "What is my \(.applicationName) glucose level",
                "What's my \(.applicationName) glucose level",
          ],
            shortTitle: "Blood Glucose",
            systemImageName: "drop"
        )
        AppShortcut(
            intent: LogCarbsIntent(),
            phrases: ["Log carbs in \(.applicationName)", "Add carbs in \(.applicationName)"],
            shortTitle: "Log carbs",
            systemImageName: "fork.knife"
        )
        AppShortcut(
            intent: LogInsulinIntent(),
            phrases: ["Log insulin in \(.applicationName)", "Add insulin in \(.applicationName)"],
            shortTitle: "Log insulin",
            systemImageName: "syringe"
        )
        AppShortcut(
            intent: LogTreatmentFromTextIntent(),
            phrases: ["Log a treatment in \(.applicationName)", "Add a treatment in \(.applicationName)"],
            shortTitle: "Log treatment",
            systemImageName: "text.bubble"
        )
        AppShortcut(
            intent: EnableSpeakReadingsIntent(),
            phrases: ["Enable Speak Readings in \(.applicationName)"],
            shortTitle: "Enable Speak Readings",
            systemImageName: "speaker.wave.2"
        )
        AppShortcut(
            intent: DisableSpeakReadingsIntent(),
            phrases: ["Disable Speak Readings in \(.applicationName)"],
            shortTitle: "Disable Speak Readings",
            systemImageName: "speaker.slash"
        )
    }
}

/// Sets an explicit state so repeating an exercise automation never reverses its intended effect.
/// Runs without opening the app or requiring unlock, and returns without a dialog so the next
/// Shortcuts action can proceed. The shared preference also updates Settings and Home Screen actions.
struct EnableSpeakReadingsIntent: AppIntent {
    static var title: LocalizedStringResource = "Enable Speak Readings"
    static var description = IntentDescription("Enable automatic speech for subsequent glucose readings using your existing speech settings.", categoryName: "Speech")
    static var openAppWhenRun = false
    static var authenticationPolicy = IntentAuthenticationPolicy.alwaysAllowed

    @MainActor
    func perform() async throws -> some IntentResult {
        // Set only the master switch. BGReadingSpeaker still applies the daily schedule and
        // existing speech settings to new readings; this does not announce the current value.
        UserDefaults.standard.speakReadings = true
        return .result()
    }
}

/// The matching background action for ending an automation; repeated calls leave speech disabled.
/// Like the existing Settings toggle, this prevents future announcements rather than cancelling
/// an utterance already in progress. No dialog or foreground presentation interrupts the sequence.
struct DisableSpeakReadingsIntent: AppIntent {
    static var title: LocalizedStringResource = "Disable Speak Readings"
    static var description = IntentDescription("Disable automatic speech for subsequent glucose readings without changing your other speech settings.", categoryName: "Speech")
    static var openAppWhenRun = false
    static var authenticationPolicy = IntentAuthenticationPolicy.alwaysAllowed

    @MainActor
    func perform() async throws -> some IntentResult {
        UserDefaults.standard.speakReadings = false
        return .result()
    }
}

/// Logs a treatment typed by the person, as the treatment editor does: a new entry, entered by
/// xDrip, saved to disk before returning, marked for the next Nightscout sync. Uses the app's
/// store when the app is running.
enum QuickTreatmentLog {
    static let carbRange = 1.0...300.0
    static let insulinRange = 0.1...50.0

    @MainActor
    private static func resolvedCoreDataManager() async -> CoreDataManager {
        if let configured = TherapyMetricsManager.shared.configuredCoreDataManager {
            return configured
        }
        return await CoreDataManager.create(for: ConstantsCoreData.modelName)
    }

    /// Saves the entries of a dictated sentence (`TreatmentDictationParser`) the same way, all or none.
    @MainActor
    static func log(dictated treatments: [DictatedTreatment], isMgDl: Bool) async -> Bool {
        let coreDataManager = await resolvedCoreDataManager()
        return TreatmentDictationSaver.save(treatments, isMgDl: isMgDl, enteredBy: nil,
                                            coreDataManager: coreDataManager, synchronously: true)
    }

    @MainActor
    static func log(type: TreatmentType, value: Double, date: Date = Date()) async -> Bool {
        let coreDataManager = await resolvedCoreDataManager()
        _ = TreatmentEntry(date: date, value: value, treatmentType: type, nightscoutEventType: nil, enteredBy: nil,
                           nsManagedObjectContext: coreDataManager.mainManagedObjectContext)
        // An intent's process can end right after its dialog, so the entry must be on disk before
        // success is reported and the Nightscout sync is requested.
        guard coreDataManager.saveChangesSynchronously() else { return false }
        UserDefaults.standard.timeStampLatestNightscoutSyncRequest = .now
        UserDefaults.standard.nightscoutSyncRequired = true
        return true
    }
}

/// Logs carbs now from Siri, Shortcuts or the Action button. Needs an unlocked phone.
struct LogCarbsIntent: AppIntent {
    static var title: LocalizedStringResource = "Log carbs"
    static var description = IntentDescription("Adds a carbs entry now, as the treatment editor does.", categoryName: "Treatments")
    static var openAppWhenRun = false
    static var authenticationPolicy = IntentAuthenticationPolicy.requiresAuthentication

    @Parameter(title: "Grams")
    var grams: Double

    static var parameterSummary: some ParameterSummary {
        Summary("Log \(\.$grams) g of carbs")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard QuickTreatmentLog.carbRange.contains(grams) else {
            throw IntentError.message(String(localized: "Carbs must be between 1 and 300 g."))
        }
        guard await QuickTreatmentLog.log(type: .Carbs, value: grams) else {
            throw IntentError.message(String(localized: "The entry could not be saved."))
        }
        let amount = ExperimentalPredictionModel.compact(grams)
        return .result(dialog: "Logged \(amount) g of carbs")
    }
}

/// Logs a bolus now from Siri, Shortcuts or the Action button, with the default bolus insulin.
/// Always asks first, with the amount: a misheard dose would be counted as insulin on board. Needs an unlocked phone.
struct LogInsulinIntent: AppIntent {
    static var title: LocalizedStringResource = "Log insulin"
    static var description = IntentDescription("Adds a bolus entry now, as the treatment editor does. It records a dose already given; it does not deliver insulin.", categoryName: "Treatments")
    static var openAppWhenRun = false
    static var authenticationPolicy = IntentAuthenticationPolicy.requiresAuthentication

    @Parameter(title: "Units")
    var units: Double

    static var parameterSummary: some ParameterSummary {
        Summary("Log \(\.$units) U of insulin")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard QuickTreatmentLog.insulinRange.contains(units) else {
            throw IntentError.message(String(localized: "Insulin must be between 0.1 and 50 U."))
        }
        let amount = ExperimentalPredictionModel.compact(units)
        let now = Date()
        // Throws when the person says no or gives no answer, so nothing is saved.
        try await requestConfirmation(result: .result(dialog: "Log \(amount) U of insulin?"), confirmationActionName: .log)
        guard await QuickTreatmentLog.log(type: .Insulin, value: units, date: now) else {
            throw IntentError.message(String(localized: "The entry could not be saved."))
        }
        return .result(dialog: "Logged \(amount) U of insulin")
    }
}

/// Logs treatments said or typed as one sentence, for example "30 grams carbs and 4 units insulin at 14:30", from Siri,
/// Shortcuts or the Action button. The parser never guesses: if any number is not understood or any amount is outside the
/// limits of the treatment editor, nothing is saved and the problem is spoken. A sentence with insulin is read back and
/// saved only after a yes. Needs an unlocked phone.
struct LogTreatmentFromTextIntent: AppIntent {
    static var title: LocalizedStringResource = "Log treatment"
    static var description = IntentDescription("Adds the entries described in a sentence, such as \"30 grams carbs and 4 units insulin\", as the treatment editor does. Add a time such as \"at 14:30\" or \"20 minutes ago\"; without one the entries are for now. It records what already happened; it does not deliver insulin.", categoryName: "Treatments")
    static var openAppWhenRun = false
    static var authenticationPolicy = IntentAuthenticationPolicy.requiresAuthentication

    @Parameter(title: "Text", requestValueDialog: "What did you eat, inject or do?")
    var text: String

    static var parameterSummary: some ParameterSummary {
        Summary("Log \(\.$text)")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let now = Date()
        let isMgDl = UserDefaults.standard.bloodGlucoseUnitIsMgDl
        let result = TreatmentDictationParser.parse(text, now: now)
        guard !result.treatments.isEmpty else {
            throw IntentError.message(String(localized: "No amount was understood. Say what and how much, for example 30 g carbs."))
        }
        guard result.unrecognised.isEmpty else {
            throw IntentError.message(String(localized: "Some numbers were not understood, so nothing was saved. Say what each number is, for example 30 g carbs."))
        }
        for treatment in result.treatments {
            if let problem = TreatmentDictationValidator.problem(for: treatment, isMgDl: isMgDl, now: now) {
                throw IntentError.message(problem.message)
            }
        }
        // "four units insulin": an amount said as a word is not read, and the person must hear it.
        let missing = TreatmentDictationFormat.withoutAmount(result.withoutAmount)
        if result.treatments.contains(where: { $0.kind == .insulin }) {
            let question = TreatmentDictationFormat.question(result.treatments, isMgDl: isMgDl, now: now)
            // Throws when the person says no or gives no answer, so nothing is saved.
            try await requestConfirmation(result: .result(dialog: "Log \(question)?"), confirmationActionName: .log)
        }
        guard await QuickTreatmentLog.log(dictated: result.treatments, isMgDl: isMgDl) else {
            throw IntentError.message(String(localized: "The entry could not be saved."))
        }
        var summary = result.treatments.map { TreatmentDictationFormat.summary($0, isMgDl: isMgDl) }.joined(separator: ", ")
        if let missing { summary += ". " + missing }
        return .result(dialog: "Logged \(summary)")
    }
}

// MARK: - Control Center (iOS 18)

/// Carries out what the Control Center controls ask and publishes the state they show (docs/control-center.md).
/// The controls' intents reach it through `ControlCenterBridge`, in the app's process.
@MainActor final class ControlCenterController: NSObject, ControlCenterHandling {
    static let shared = ControlCenterController()

    /// The settings whose change can alter what a control shows.
    private static let observedKeys = [
        UserDefaults.Key.snoozeAllAlertsUntilDate.rawValue,
        UserDefaults.Key.speakReadings.rawValue,
        ExperimentalQuietWindow.untilKey,
        RestrictedMode.pinKey
    ]

    private let defaults: UserDefaults
    private let sharedDefaults: UserDefaults?
    private let bundleIdentifier: String
    private let log = OSLog(subsystem: ConstantsLog.subSystem, category: ConstantsLog.categoryAlertManager)

    /// Presents the carbs entry. Set by `start`.
    weak var rootTabStateModel: RootTabStateModel?

    init(defaults: UserDefaults = .standard,
         sharedDefaults: UserDefaults? = UserDefaults(suiteName: Bundle.main.appGroupSuiteName),
         bundleIdentifier: String = Bundle.main.mainAppBundleIdentifier) {
        self.defaults = defaults
        self.sharedDefaults = sharedDefaults
        self.bundleIdentifier = bundleIdentifier
        super.init()
    }

    /// Called once at launch, before a control's intent can run.
    func start(rootTabStateModel: RootTabStateModel) {
        self.rootTabStateModel = rootTabStateModel
        ControlCenterBridge.handler = self
        for key in Self.observedKeys {
            defaults.addObserver(self, forKeyPath: key, options: .new, context: nil)
        }
        NotificationCenter.default.addObserver(self, selector: #selector(applicationDidBecomeActive),
                                               name: UIApplication.didBecomeActiveNotification, object: nil)
        publishState()
    }

    nonisolated override func observeValue(forKeyPath keyPath: String?, of object: Any?,
                                           change: [NSKeyValueChangeKey: Any]?, context: UnsafeMutableRawPointer?) {
        Task { @MainActor [weak self] in self?.publishState() }
    }

    @objc private func applicationDidBecomeActive() {
        publishState()
    }

    /// Writes what the controls show to the app group, and reloads them when that changed. Also called with
    /// every reading, so that a window which ran out is shown as off.
    func publishState(now: Date = Date()) {
        let state = ControlCenterState(
            snoozeAllUntil: defaults.snoozeAllAlertsUntilDate,
            quietWindowUntil: ExperimentalQuietWindow.until(now: now, defaults: defaults),
            speakReadings: defaults.speakReadings,
            quietWindowLocked: RestrictedMode.pin(defaults: defaults) != nil
        ).normalized(at: now)
        guard state.save(to: sharedDefaults, bundleIdentifier: bundleIdentifier) else { return }
        if #available(iOS 18.0, *) {
            ControlCenter.shared.reloadAllControls()
        }
    }

    /// As the Snooze All switch of the snooze screen.
    func setSnoozeAll(_ isOn: Bool, minutes: Int) {
        let now = Date()
        let isRunning = (defaults.snoozeAllAlertsUntilDate ?? .distantPast) > now
        switch ControlCenterChange(turnOn: isOn, isRunning: isRunning) {
        case .start:
            defaults.snoozeAllAlertsFromDate = now
            defaults.snoozeAllAlertsUntilDate = now.addingTimeInterval(TimeInterval(minutes * 60))
            // The alert manager answers the escalation when it sees this change; it may not exist yet when
            // the control launched the app.
            AlarmEscalationStore.shared.acknowledge(kinds: nil)
            trace("control center: snooze all on for %{public}@ minutes", log: log, category: ConstantsLog.categoryAlertManager, type: .info, minutes.description)
        case .end:
            defaults.snoozeAllAlertsFromDate = nil
            defaults.snoozeAllAlertsUntilDate = nil
            trace("control center: snooze all off", log: log, category: ConstantsLog.categoryAlertManager, type: .info)
        case .nothing:
            break
        }
        publishState()
    }

    /// As the quiet window screen; restricted mode keeps a window from being started here.
    func setQuietWindow(_ isOn: Bool, minutes: Int) {
        let change = ControlCenterChange(turnOn: isOn,
                                         isRunning: ExperimentalQuietWindow.until(defaults: defaults) != nil,
                                         isLocked: RestrictedMode.pin(defaults: defaults) != nil)
        switch change {
        case .start:
            QuietWindowNotice.started(until: ExperimentalQuietWindow.start(minutes: minutes, defaults: defaults))
            trace("control center: quiet window on for %{public}@ minutes", log: log, category: ConstantsLog.categoryAlertManager, type: .info, minutes.description)
        case .end:
            ExperimentalQuietWindow.end(defaults: defaults)
            QuietWindowNotice.ended()
            trace("control center: quiet window off", log: log, category: ConstantsLog.categoryAlertManager, type: .info)
        case .nothing:
            break
        }
        publishState()
    }

    func setSpeakReadings(_ isOn: Bool) {
        defaults.speakReadings = isOn
        publishState()
    }

    func openCarbsEntry() {
        rootTabStateModel?.requestCarbsEntry()
    }
}
