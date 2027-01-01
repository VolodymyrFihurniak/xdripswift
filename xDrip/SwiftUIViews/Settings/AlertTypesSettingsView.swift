//
//  AlertTypesSettingsView.swift
//  xdrip
//
//  Created by Paul Plant on 22/6/26.
//  Copyright © 2026 Johan Degraeve. All rights reserved.
//

import SwiftUI
import AudioToolbox
import CoreData
import UniformTypeIdentifiers
import Combine

// Alert-type Core Data and validation behavior is owned by the list and editor models.
@MainActor
final class AlertTypesSettingsViewModel: ObservableObject {
    @Published var reloadToken = UUID()

    private let coreDataManager: CoreDataManager
    private let alertTypesAccessor: AlertTypesAccessor
    /// The type being listened to, played by the same code as in its editor.
    private var preview: (id: NSManagedObjectID, player: AlertTypeEditorViewModel)?
    private var previewChanges: AnyCancellable?

    /// Keeps the Core Data accessor inside the SwiftUI list model so the list can
    /// reload itself after child editors make changes.
    init(coreDataManager: CoreDataManager) {
        self.coreDataManager = coreDataManager
        self.alertTypesAccessor = AlertTypesAccessor(coreDataManager: coreDataManager)
    }

    /// Reads the current alert types from Core Data each time the list refreshes.
    /// This keeps the SwiftUI screen in sync with edits made in the pushed editor.
    var alertTypes: [AlertType] {
        alertTypesAccessor.getAllAlertTypes()
    }

    /// Refreshes the SwiftUI list after an alert type is added, edited or deleted.
    /// The list reads directly from Core Data through AlertTypesAccessor.
    func reload() {
        stopPreview()
        reloadToken = UUID()
    }

    func isPlaying(_ alertType: AlertType) -> Bool {
        preview?.id == alertType.objectID && preview?.player.isPreviewPlaying == true
    }

    /// Plays the type as it would sound, or stops it.
    func togglePreview(_ alertType: AlertType) {
        let wasPlaying = isPlaying(alertType)
        stopPreview()
        guard !wasPlaying else { return }
        let player = AlertTypeEditorViewModel(alertType: alertType, coreDataManager: coreDataManager, close: {})
        previewChanges = player.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
        preview = (alertType.objectID, player)
        player.togglePreview()
    }

    func stopPreview() {
        preview?.player.stopSoundPlayerIfPlaying()
        previewChanges = nil
        preview = nil
        objectWillChange.send()
    }
}

/// Texts of the alarm types (AlertTypesSettingsView table, `types.` keys).
enum AlertTypeTexts {
    static func text(_ key: String, _ english: String) -> String {
        NSLocalizedString("types." + key, tableName: "AlertTypesSettingsView", bundle: .main, value: english, comment: "")
    }
}

/// What an alarm type means, in a few words: who uses it, how it sounds, whether the mute switch silences it.
struct AlertTypeSummary {
    struct Chip: Hashable {
        enum Look { case plain, good, caution, faint }
        let text: String
        var look = Look.plain
    }

    let usage: String
    let chips: [Chip]

    init(_ alertType: AlertType) {
        self.init(kinds: (alertType.alertEntries?.allObjects ?? []).compactMap { AlertKind(rawValue: Int(($0 as? AlertEntry)?.alertkind ?? -1)) },
                  enabled: alertType.enabled, soundName: alertType.soundname, vibrate: alertType.vibrate,
                  overrideMute: alertType.overridemute, repeatSound: alertType.repeatSound)
    }

    init(kinds: [AlertKind], enabled: Bool, soundName: String?, vibrate: Bool, overrideMute: Bool, repeatSound: Bool) {
        usage = Self.usage(kinds)
        guard enabled else {
            chips = [Chip(text: AlertTypeTexts.text("off", "off"), look: .faint)]
            return
        }
        var chips: [Chip] = []
        let hasSound = soundName != ""
        chips.append(hasSound ? Chip(text: soundName ?? Texts_AlertTypeSettingsView.alertTypeDefaultIOSSound)
                     : Chip(text: AlertTypeTexts.text("silent", "no sound"), look: .faint))
        if vibrate { chips.append(Chip(text: AlertTypeTexts.text("vibrates", "vibration"))) }
        if hasSound {
            if overrideMute && repeatSound { chips.append(Chip(text: AlertTypeTexts.text("repeats", "repeats"))) }
            chips.append(overrideMute ? Chip(text: AlertTypeTexts.text("always", "heard when muted"), look: .good)
                         : Chip(text: AlertTypeTexts.text("muted", "silent when muted"), look: .caution))
        }
        self.chips = chips
    }

    /// The alarms of the type by name; an alarm with several times of day is named once.
    static func usage(_ kinds: [AlertKind]) -> String {
        let names = Set(kinds).sorted { $0.rawValue < $1.rawValue }.map { $0.alertTitle() }
        guard !names.isEmpty else { return AlertTypeTexts.text("unused", "no alarm uses it") }
        return String(format: AlertTypeTexts.text("usedBy", "for: %@"), ExperimentalOverview.shortList(names))
    }
}

private struct AlertTypeCard: View {
    let alertType: AlertType
    let isPlaying: Bool
    let open: () -> Void
    let play: () -> Void

    var body: some View {
        let summary = AlertTypeSummary(alertType)
        let canPlay = alertType.enabled && (alertType.soundname != "" || alertType.vibrate)
        let isSilent = !alertType.enabled || alertType.soundname == ""
        let color = isSilent ? ConstantsAppColors.secondaryText : alertType.overridemute ? ConstantsAppColors.urgent : ConstantsAppColors.accent
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Button(action: open) {
                    HStack(spacing: 12) {
                        Image(systemName: isSilent ? "bell.slash" : "bell.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(color)
                            .frame(width: 36, height: 36)
                            .background(color.opacity(0.18), in: Circle())
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(alertType.name)
                                .font(.headline)
                                .foregroundStyle(alertType.enabled ? ConstantsAppColors.primaryText : ConstantsAppColors.secondaryText)
                            Text(summary.usage)
                                .font(.footnote)
                                .foregroundStyle(ConstantsAppColors.secondaryText)
                        }
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                Button(action: play) {
                    Image(systemName: isPlaying ? "stop.fill" : "play.fill")
                        .font(.subheadline)
                        .foregroundStyle(canPlay ? ConstantsAppColors.accent : ConstantsAppColors.disabledText)
                        .frame(width: 44, height: 44)
                        .background(Color(uiColor: .tertiarySystemFill), in: Circle())
                }
                .buttonStyle(.plain)
                .disabled(!canPlay)
                .accessibilityLabel(Texts_AlertTypeSettingsView.previewAlert)
            }
            Button(action: open) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 6) { chips(summary) }
                    VStack(alignment: .leading, spacing: 6) { chips(summary) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.vertical, 6)
    }

    private func chips(_ summary: AlertTypeSummary) -> some View {
        ForEach(summary.chips, id: \.self) { chip in
            Text(chip.text)
                .font(.caption.weight(.medium))
                .foregroundStyle(color(chip.look))
                .lineLimit(1)
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(Color(uiColor: .tertiarySystemFill), in: Capsule())
                .fixedSize()
        }
    }

    private func color(_ look: AlertTypeSummary.Chip.Look) -> Color {
        switch look {
        case .plain: return ConstantsAppColors.primaryText
        case .good: return ConstantsAppColors.normal
        case .caution: return ConstantsAppColors.caution
        case .faint: return ConstantsAppColors.secondaryText
        }
    }
}

struct AlertTypesSettingsView: View {
    @ObservedObject var viewModel: AlertTypesSettingsViewModel

    let openAlertType: (AlertType?) -> Void
    @State private var showsOwnSounds = false

    var body: some View {
        List {
            ForEach(viewModel.alertTypes, id: \.objectID) { alertType in
                Section {
                    AlertTypeCard(alertType: alertType, isPlaying: viewModel.isPlaying(alertType), open: { openAlertType(alertType) }, play: { viewModel.togglePreview(alertType) })
                }
            }
            Section(header: Text(AlertTypeTexts.text("sounds", "Sounds"))) {
                SettingsStaticRowView(
                    title: Texts_AlertTypeSettingsView.ownSounds,
                    subtitle: String(format: AlertTypeTexts.text("ownSoundCount", "files: %d; the first 30 seconds are played"), CustomAlarmSounds.names().count),
                    detail: nil, isEnabled: true, showsDisclosure: true,
                    icon: SettingsIcon(symbolName: "speaker.wave.2.fill", color: ConstantsAppColors.accent, backgroundColor: ConstantsAppColors.accent.opacity(0.18)),
                    action: {
                        viewModel.stopPreview()
                        showsOwnSounds = true
                    }
                )
            }
        }
        .listSectionSpacing(.compact)
        .id(viewModel.reloadToken)
        .settingsListStyle(title: Texts_AlertTypeSettingsView.alertTypesScreenTitle, titleDisplayMode: .large)
        .onDisappear(perform: viewModel.stopPreview)
        .sheet(isPresented: $showsOwnSounds, onDismiss: viewModel.reload) {
            AlarmOwnSoundsView()
        }
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button {
                    openAlertType(nil)
                } label: {
                    Image(systemName: "plus")
                }
                .tint(ConstantsAppColors.toolbarAction)
                .accessibilityLabel(AlertTypeTexts.text("add", "New alarm type"))
            }
        }
    }
}

enum AlertTypeEditorSetting: Int, CaseIterable {
    case enabled
    case name
    case vibrate
    case soundName
    case ownSounds
    case overrideMute
    case repeatSound
    case previewAlert
    case snoozeViaNotification
    case defaultSnoozePeriod
}

@MainActor
final class AlertTypeEditorViewModel: ObservableObject {
    @Published var enabled = ConstantsDefaultAlertTypeSettings.enabled {
        didSet { if enabled != oldValue { stopSoundPlayerIfPlaying() } }
    }
    @Published var name = ConstantsDefaultAlertTypeSettings.name
    @Published var overrideMute = ConstantsDefaultAlertTypeSettings.overrideMute {
        didSet { if overrideMute != oldValue { stopSoundPlayerIfPlaying() } }
    }
    @Published var repeatSound = ConstantsDefaultAlertTypeSettings.repeatSound {
        didSet { if repeatSound != oldValue { stopSoundPlayerIfPlaying() } }
    }
    @Published var snooze = ConstantsDefaultAlertTypeSettings.snooze
    @Published var snoozePeriod = ConstantsDefaultAlertTypeSettings.snoozePeriod
    @Published var vibrate = ConstantsDefaultAlertTypeSettings.vibrate {
        didSet { if vibrate != oldValue { stopSoundPlayerIfPlaying() } }
    }
    @Published var soundName = ConstantsDefaultAlertTypeSettings.soundName {
        didSet { if soundName != oldValue { stopSoundPlayerIfPlaying() } }
    }
    @Published var alert: SettingsAlertContent?
    @Published var confirmation: SettingsConfirmationContent?
    @Published var textEntry: SettingsTextEntryContent?
    @Published var selectionList: SettingsSelectionListContent?
    @Published var showsOwnSounds = false

    private var alertType: AlertType?
    private let coreDataManager: CoreDataManager
    private let soundPlayer: SoundPlayer
    @Published private(set) var isPreviewPlaying = false
    private var previewIsPaused = false

    private struct Snapshot: Equatable {
        let enabled: Bool
        let name: String
        let overrideMute: Bool
        let repeatSound: Bool
        let snooze: Bool
        let snoozePeriod: Int16
        let vibrate: Bool
        let soundName: String?
    }

    private var original: Snapshot?

    private var snapshot: Snapshot {
        Snapshot(enabled: enabled, name: name, overrideMute: overrideMute, repeatSound: repeatSound,
                 snooze: snooze, snoozePeriod: snoozePeriod, vibrate: vibrate, soundName: soundName)
    }

    /// Reverted edits must disable Save and restore the normal Back button.
    var hasChanges: Bool { original.map { $0 != snapshot } ?? false }

    var canPreview: Bool { enabled && (soundName != "" || vibrate) }
    private let close: () -> Void

    init(
        alertType: AlertType?,
        coreDataManager: CoreDataManager,
        soundPlayer: SoundPlayer? = nil,
        close: @escaping () -> Void
    ) {
        // Keep edits in the draft until Save is tapped.
        self.alertType = alertType
        self.coreDataManager = coreDataManager
        if let soundPlayer {
            self.soundPlayer = soundPlayer
        } else {
            self.soundPlayer = SoundPlayer()
        }
        self.close = close

        if let alertType {
            enabled = alertType.enabled
            name = alertType.name
            overrideMute = alertType.overridemute
            repeatSound = alertType.repeatSound
            snooze = alertType.snooze
            snoozePeriod = alertType.snoozeperiod
            vibrate = alertType.vibrate
            soundName = alertType.soundname
        }
        original = snapshot
        quickSounds = Self.quickSounds(opened: soundName)
    }

    /// A few sounds to choose right on the screen: the one in use, the xDrip sound, and the first others. Nil is the iOS sound.
    private(set) var quickSounds: [String?] = []
    static let quickSoundCount = 3

    static func quickSounds(opened: String?) -> [String?] {
        var sounds: [String?] = []
        let candidates: [String?] = [ConstantsSounds.getSoundName(forSound: .xdripalert), opened] + ConstantsSounds.allSoundsBySoundNameAndFileName().soundNames
        for sound in candidates where sound != "" && !sounds.contains(sound) && sounds.count < quickSoundCount {
            sounds.append(sound)
        }
        return sounds
    }

    /// The quick sounds and, in front of them, a sound chosen from the full list; "no sound" has a row of its own.
    var shownSounds: [String?] {
        soundName == "" || quickSounds.contains(soundName) ? quickSounds : [soundName] + quickSounds
    }

    /// How many sounds the full list has beyond the ones shown.
    var otherSoundCount: Int {
        max(ConstantsSounds.allCases.count + CustomAlarmSounds.names().count - shownSounds.count, 0)
    }

    func soundTitle(_ sound: String?) -> String {
        guard let sound else { return Texts_AlertTypeSettingsView.alertTypeDefaultIOSSound }
        return sound.isEmpty ? Texts_AlertTypeSettingsView.alertTypeNoSound : sound
    }

    /// Chooses a sound and lets it be heard, as the full list does.
    func chooseSound(_ sound: String?) {
        stopSoundPlayerIfPlaying()
        soundName = sound
        guard let sound, !sound.isEmpty else { return }
        soundPlayer.playSound(soundFileName: AlarmSoundFiles.fileName(forSoundName: sound))
    }

    /// The alarms that use the type, or nil for a new one.
    var usage: String? {
        alertType.map { AlertTypeSummary($0).usage }
    }

    var isNew: Bool { alertType == nil }

    /// What the play button will let be heard.
    var previewText: String {
        var parts = [soundTitle(soundName)]
        if vibrate { parts.append(AlertTypeTexts.text("vibrates", "vibration")) }
        if overrideMute && repeatSound && soundName != "" { parts.append(AlertTypeTexts.text("repeats", "repeats")) }
        return parts.joined(separator: ", ")
    }

    /// Hides advanced rows when the alert type is disabled.
    var rows: [AlertTypeEditorSetting] {
        guard enabled else { return [.enabled, .name] }
        return AlertTypeEditorSetting.allCases.filter {
            $0 != .repeatSound || (overrideMute && soundName != "")
        }
    }

    /// Alert types that are still used by alarms cannot be deleted.
    var canDelete: Bool {
        guard let alertType else { return false }

        return (alertType.alertEntries?.count ?? 0) == 0
    }

    /// Validates the alert type name, writes the edited values to Core Data and
    /// closes the editor. New alert types are created with the same defaults as the
    /// standard Settings defaults.
    func save() {
        guard hasChanges else { return }
        stopSoundPlayerIfPlaying()
        let alertTypesAccessor = AlertTypesAccessor(coreDataManager: coreDataManager)
        for storedAlertType in alertTypesAccessor.getAllAlertTypes() {
            if storedAlertType.name == name && (alertType == nil || storedAlertType != alertType) {
                alert = SettingsAlertContent(
                    title: Texts_Common.warning,
                    message: Texts_AlertTypeSettingsView.alertTypeNameAlreadyExistsMessage,
                    actionTitle: Texts_Common.Ok,
                    action: nil
                )
                return
            }
        }

        if let alertType {
            alertType.name = name
            alertType.enabled = enabled
            alertType.overridemute = overrideMute
            alertType.repeatSound = repeatSound
            alertType.snooze = snooze
            alertType.snoozeperiod = snoozePeriod
            alertType.vibrate = vibrate
            alertType.soundname = soundName
        } else {
            alertType = AlertType(
                enabled: enabled,
                name: name,
                overrideMute: overrideMute,
                snooze: snooze,
                snoozePeriod: Int(snoozePeriod),
                vibrate: vibrate,
                soundName: soundName,
                alertEntries: nil,
                nsManagedObjectContext: coreDataManager.mainManagedObjectContext,
                repeatSound: repeatSound
            )
        }

        coreDataManager.saveChanges()
        original = snapshot
        close()
    }

    /// Shows the delete confirmation before removing an unused alert type from Core Data.
    func requestDelete() {
        guard let alertType else {
            close()
            return
        }

        confirmation = SettingsConfirmationContent(
            title: Texts_AlertTypeSettingsView.confirmDeletionAlertType + alertType.name + "?",
            message: nil,
            action: { [weak self] in
                guard let self else { return }

                self.coreDataManager.mainManagedObjectContext.delete(alertType)
                self.coreDataManager.saveChanges()
                self.close()
            },
            cancel: nil
        )
    }

    /// Opens the pushed editor or picker for rows that need extra input.
    /// Toggle rows update their state directly and do not need any action here.
    func select(_ setting: AlertTypeEditorSetting) {
        switch setting {
        case .name:
            textEntry = SettingsTextEntryContent(
                title: Texts_AlertTypeSettingsView.alertTypeName,
                message: Texts_AlertTypeSettingsView.alertTypeGiveAName,
                keyboardType: .alphabet,
                text: name,
                placeholder: nil,
                fieldTitle: nil,
                unitText: nil,
                actionTitle: Texts_Common.Ok,
                cancelTitle: Texts_Common.Cancel,
                action: { [weak self] text in
                    self?.name = text
                },
                cancel: nil,
                validator: nil
            )

        case .soundName:
            showSoundSelection()

        case .ownSounds:
            stopSoundPlayerIfPlaying()
            showsOwnSounds = true

        case .previewAlert:
            togglePreview()

        case .enabled, .vibrate, .overrideMute, .repeatSound, .snoozeViaNotification, .defaultSnoozePeriod:
            break
        }
    }

    /// Returns the localized row title for the editor setting.
    /// Keeping this in the view model gives every row the same derived title.
    func title(for setting: AlertTypeEditorSetting) -> String {
        switch setting {
        case .enabled:
            return Texts_Common.enable
        case .name:
            return Texts_AlertTypeSettingsView.alertTypeName
        case .vibrate:
            return Texts_AlertTypeSettingsView.alertTypeVibrate
        case .soundName:
            return Texts_AlertTypeSettingsView.alertTypeSound
        case .ownSounds:
            return Texts_AlertTypeSettingsView.ownSounds
        case .previewAlert:
            return Texts_AlertTypeSettingsView.previewAlert
        case .repeatSound:
            return Texts_AlertTypeSettingsView.alertTypeRepeatSound
        case .overrideMute:
            return Texts_AlertTypeSettingsView.alertTypeOverrideMute
        case .snoozeViaNotification:
            return Texts_AlertTypeSettingsView.alertTypeSnoozeViaNotification
        case .defaultSnoozePeriod:
            return Texts_AlertTypeSettingsView.alertTypeDefaultSnoozePeriod
        }
    }

    /// Returns the right-hand detail text for rows that show a current value.
    /// The sound row distinguishes nil, empty and named sounds.
    func detail(for setting: AlertTypeEditorSetting) -> String? {
        switch setting {
        case .enabled:
            return enabled ? nil : ConstantsAlerts.disabledAlertSymbol
        case .name:
            return name
        case .soundName:
            if let soundName {
                return soundName.isEmpty ? Texts_AlertTypeSettingsView.alertTypeNoSound : soundName
            }

            return Texts_AlertTypeSettingsView.alertTypeDefaultIOSSound
        case .defaultSnoozePeriod:
            return snoozePeriodLabel
        case .vibrate, .ownSounds, .overrideMute, .repeatSound, .previewAlert, .snoozeViaNotification:
            return nil
        }
    }

    /// Builds the sound picker and plays preview sounds as the user moves through
    /// the list. The first two rows represent no sound and the default iOS sound.
    /// The imported sounds come before the built-in ones.
    private func showSoundSelection() {
        var sounds = ConstantsSounds.allSoundsBySoundNameAndFileName()
        let imported = CustomAlarmSounds.names()
        sounds.soundNames.insert(contentsOf: imported, at: 0)
        sounds.fileNames.insert(contentsOf: imported.map { CustomAlarmSounds.fileName(for: $0) }, at: 0)
        sounds.soundNames.insert(Texts_AlertTypeSettingsView.alertTypeDefaultIOSSound, at: 0)
        sounds.soundNames.insert(Texts_AlertTypeSettingsView.alertTypeNoSound, at: 0)

        var selectedRow = 0
        if soundName == nil {
            selectedRow = 1
        } else if let soundName, !soundName.isEmpty {
            // A sound that no longer exists is played as the xDrip sound, so that one is selected.
            selectedRow = sounds.soundNames.firstIndex(of: soundName)
                ?? sounds.soundNames.firstIndex(of: ConstantsSounds.getSoundName(forSound: .xdripalert)) ?? 0
        }

        selectionList = SettingsSelectionListContent(
            title: Texts_AlertTypeSettingsView.alertTypePickSoundName,
            data: sounds.soundNames,
            selectedRow: selectedRow,
            actionTitle: Texts_Common.Ok,
            cancelTitle: Texts_Common.Cancel,
            action: { [weak self] index in
                guard let self else { return }

                self.stopSoundPlayerIfPlaying()

                if index == 1 {
                    self.soundName = nil
                } else if index == 0 {
                    self.soundName = ""
                } else {
                    self.soundName = sounds.soundNames[index]
                }
            },
            cancel: { [weak self] in
                self?.stopSoundPlayerIfPlaying()
            },
            didSelectRow: { [weak self] index in
                guard let self else { return }

                self.stopSoundPlayerIfPlaying()
                if index > 1 {
                    self.soundPlayer.playSound(soundFileName: sounds.fileNames[index - 2])
                }
            }
        )
    }

    /// Shows the same localized text in the detail row as the picker uses in its
    /// option list. If an older unsupported value is still present, display the
    /// nearest supported value that will be selected when the picker opens.
    private var snoozePeriodLabel: String {
        ConstantsAlerts.snoozeValueStrings[snoozePeriodSelectedRow]
    }

    /// Maps the stored snooze period onto the reduced supported list. This mirrors
    /// the Core Data migration rule: round down to the nearest supported duration,
    /// except values below the minimum are clamped to the first option.
    private var snoozePeriodSelectedRow: Int {
        let currentValue = Int(snoozePeriod)

        if let exactIndex = ConstantsAlerts.snoozeValueMinutes.firstIndex(of: currentValue) {
            return exactIndex
        }

        if let lowerIndex = ConstantsAlerts.snoozeValueMinutes.lastIndex(where: { $0 <= currentValue }) {
            return lowerIndex
        }

        return 0
    }

    /// Adapts the stored minute value to the fixed native menu-picker options.
    var snoozePeriodPickerIndex: Int {
        get { snoozePeriodSelectedRow }
        set {
            guard ConstantsAlerts.snoozeValueMinutes.indices.contains(newValue) else { return }
            snoozePeriod = Int16(ConstantsAlerts.snoozeValueMinutes[newValue])
        }
    }

    /// Preview the draft using a separate player so real alarm audio remains independent.
    func togglePreview() {
        guard canPreview else { return }
        if isPreviewPlaying {
            soundPlayer.pausePlaying()
            isPreviewPlaying = false
            previewIsPaused = true
            return
        }
        if previewIsPaused {
            previewIsPaused = false
            isPreviewPlaying = true
            soundPlayer.resumePlaying()
            return
        }

        stopSoundPlayerIfPlaying()
        if vibrate { AudioServicesPlaySystemSound(kSystemSoundID_Vibrate) }
        guard soundName != "" else { return }
        let fileName = soundName.map { AlarmSoundFiles.fileName(forSoundName: $0) } ?? "xdripalert.aif"
        isPreviewPlaying = true
        let repeatVibration: (() -> Void)? = vibrate ? { [weak self] in
            if self?.vibrate == true { AudioServicesPlaySystemSound(kSystemSoundID_Vibrate) }
        } : nil
        soundPlayer.playSound(soundFileName: fileName, repeatSound: overrideMute && repeatSound, repeatVibration: repeatVibration) { [weak self] in
            self?.isPreviewPlaying = false
            self?.previewIsPaused = false
        }
    }

    /// Stops a preview sound before another sound is played or the picker closes.
    func stopSoundPlayerIfPlaying() {
        soundPlayer.stopPlaying()
        isPreviewPlaying = false
        previewIsPaused = false
    }
}

struct AlertTypeEditorView: View {
    @StateObject private var viewModel: AlertTypeEditorViewModel
    @State private var showsUnsavedChanges = false
    private let close: () -> Void

    init(
        alertType: AlertType?,
        coreDataManager: CoreDataManager,
        close: @escaping () -> Void
    ) {
        self.close = close
        // The editor owns its view model so pushed screens keep their in-progress
        // edits even while selection and text-entry child screens are opened.
        _viewModel = StateObject(wrappedValue: AlertTypeEditorViewModel(
            alertType: alertType,
            coreDataManager: coreDataManager,
            close: close
        ))
    }

    var body: some View {
        List {
            Section {
                row(for: .name)
                row(for: .enabled)
            } footer: {
                if let usage = viewModel.usage { Text(usage) }
            }
            if viewModel.enabled {
                Section { previewCard }
                Section(header: Text(Texts_AlertTypeSettingsView.alertTypeSound)) { soundRows }
                Section(header: Text(AlertTypeTexts.text("how", "How it sounds"))) {
                    ForEach(viewModel.rows.filter { [.vibrate, .overrideMute, .repeatSound].contains($0) }, id: \.rawValue) { setting in
                        row(for: setting)
                    }
                }
                Section(header: Text(Texts_Alerts.snooze)) {
                    row(for: .snoozeViaNotification)
                    snoozeChoices
                }
            }
            if !viewModel.isNew {
                Section {
                    Button(role: .destructive, action: viewModel.requestDelete) {
                        Text(AlertTypeTexts.text("delete", "Delete the type"))
                            .frame(maxWidth: .infinity)
                    }
                    .disabled(!viewModel.canDelete)
                } footer: {
                    if !viewModel.canDelete {
                        Text(AlertTypeTexts.text("cannotDelete", "Only a type that no alarm uses can be deleted."))
                    }
                }
            }
        }
        .onDisappear { viewModel.stopSoundPlayerIfPlaying() }
        .settingsListStyle(title: viewModel.isNew ? AlertTypeTexts.text("add", "New alarm type") : viewModel.name, titleDisplayMode: .large)
        // Replace Back while there are unsaved changes so swiping cannot discard the draft.
        .navigationBarBackButtonHidden(viewModel.hasChanges)
        .toolbar {
            ToolbarItemGroup(placement: .navigationBarLeading) {
                if viewModel.hasChanges {
                    Button {
                        showsUnsavedChanges = true
                    } label: {
                        Image(systemName: "chevron.backward")
                    }
                    .accessibilityLabel(Texts_Common.back)
                    .alert(isPresented: $showsUnsavedChanges) {
                        Alert(
                            title: Text(Texts_Common.unsavedChanges),
                            primaryButton: .default(Text(Texts_Common.save), action: viewModel.save),
                            secondaryButton: .destructive(Text(Texts_Common.discardChanges), action: {
                                viewModel.stopSoundPlayerIfPlaying()
                                close()
                            })
                        )
                    }
                }
            }

            ToolbarItem(placement: .navigationBarTrailing) {
                Button(Texts_Common.save, action: viewModel.save)
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.capsule)
                    .tint(ConstantsAppColors.accent)
                    .disabled(!viewModel.hasChanges)
            }
        }
        .alert(item: $viewModel.alert) { alert in
            Alert(
                title: Text(alert.title),
                message: alert.message.map { Text($0) },
                dismissButton: .default(Text(alert.actionTitle)) {
                    alert.action?()
                }
            )
        }
        .alert(item: $viewModel.confirmation) { confirmation in
            Alert(
                title: Text(confirmation.title ?? ""),
                message: confirmation.message.map { Text($0) },
                primaryButton: .destructive(Text(Texts_Common.delete), action: confirmation.action),
                secondaryButton: .cancel(Text(Texts_Common.Cancel)) {
                    confirmation.cancel?()
                }
            )
        }
        .settingsPushPresentation(
            textEntry: $viewModel.textEntry,
            selectionList: $viewModel.selectionList
        )
        .sheet(isPresented: $viewModel.showsOwnSounds) {
            AlarmOwnSoundsView()
        }
    }

    private var previewCard: some View {
        Button(action: viewModel.togglePreview) {
            HStack(spacing: 14) {
                Image(systemName: viewModel.isPreviewPlaying ? "pause.fill" : "play.fill")
                    .font(.title2)
                    .foregroundStyle(.white)
                    .frame(width: 54, height: 54)
                    .background(viewModel.canPreview ? ConstantsAppColors.accent : ConstantsAppColors.disabledText, in: Circle())
                VStack(alignment: .leading, spacing: 3) {
                    Text(AlertTypeTexts.text("listen", "Hear how it sounds"))
                        .font(.headline)
                        .foregroundStyle(ConstantsAppColors.primaryText)
                    Text(viewModel.previewText)
                        .font(.subheadline)
                        .foregroundStyle(ConstantsAppColors.secondaryText)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!viewModel.canPreview)
    }

    @ViewBuilder private var soundRows: some View {
        ForEach(viewModel.shownSounds, id: \.self) { sound in soundRow(sound) }
        soundRow("")
        Button { viewModel.select(.soundName) } label: {
            HStack {
                Text(String(format: AlertTypeTexts.text("moreSounds", "All sounds, %d more"), viewModel.otherSoundCount))
                    .foregroundStyle(ConstantsAppColors.accent)
                Spacer()
                SettingsDisclosureIndicator()
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        row(for: .ownSounds)
    }

    private func soundRow(_ sound: String?) -> some View {
        let isSelected = viewModel.soundName == sound
        return Button { viewModel.chooseSound(sound) } label: {
            HStack {
                Text(viewModel.soundTitle(sound))
                    .fontWeight(isSelected ? .semibold : .regular)
                    .foregroundStyle(ConstantsAppColors.primaryText)
                Spacer()
                if isSelected {
                    Image(systemName: "checkmark")
                        .fontWeight(.semibold)
                        .foregroundStyle(ConstantsAppColors.accent)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    /// The usual times at once, every other one in a menu.
    private var snoozeChoices: some View {
        let usual = [15, 30, 60, 120].compactMap { ConstantsAlerts.snoozeValueMinutes.firstIndex(of: $0) }
        let selected = viewModel.snoozePeriodPickerIndex
        let isUsual = usual.contains(selected)
        return VStack(alignment: .leading, spacing: 8) {
            Text(viewModel.title(for: .defaultSnoozePeriod))
                .foregroundStyle(ConstantsAppColors.rowTitleText)
            HStack(spacing: 4) {
                ForEach(usual, id: \.self) { index in
                    Button { viewModel.snoozePeriodPickerIndex = index } label: {
                        snoozeChip(ConstantsAlerts.snoozeValueStrings[index], isSelected: index == selected)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(index == selected ? .isSelected : [])
                }
                Menu {
                    Picker(viewModel.title(for: .defaultSnoozePeriod), selection: $viewModel.snoozePeriodPickerIndex) {
                        ForEach(ConstantsAlerts.snoozeValueStrings.indices, id: \.self) { index in
                            Text(ConstantsAlerts.snoozeValueStrings[index]).tag(index)
                        }
                    }
                } label: {
                    snoozeChip(isUsual ? AlertTypeTexts.text("otherTime", "other") : ConstantsAlerts.snoozeValueStrings[selected], isSelected: !isUsual)
                }
            }
        }
        .padding(.vertical, 4)
    }

    private func snoozeChip(_ title: String, isSelected: Bool) -> some View {
        Text(title)
            .font(.subheadline.weight(isSelected ? .semibold : .regular))
            .foregroundStyle(isSelected ? Color.white : ConstantsAppColors.primaryText)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .frame(maxWidth: .infinity, minHeight: 36)
            .background(isSelected ? ConstantsAppColors.accent : Color(uiColor: .tertiarySystemFill), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }

    /// Builds the SwiftUI row for each alert type editor setting.
    /// Toggle rows bind directly to editor state. Value rows use the pushed Settings
    /// editors so all Settings value rows use the same navigation behavior.
    @ViewBuilder
    private func row(for setting: AlertTypeEditorSetting) -> some View {
        switch setting {
        case .enabled:
            Toggle(isOn: $viewModel.enabled) {
                SettingsRowTextView(title: viewModel.title(for: setting), detail: viewModel.detail(for: setting), isEnabled: true)
            }
            .tint(.green)

        case .vibrate:
            Toggle(isOn: $viewModel.vibrate) {
                SettingsRowTextView(title: viewModel.title(for: setting), detail: nil, isEnabled: true)
            }
            .tint(.green)

        case .overrideMute:
            Toggle(isOn: $viewModel.overrideMute) {
                SettingsRowTextView(title: viewModel.title(for: setting), subtitle: viewModel.overrideMute
                                    ? AlertTypeTexts.text("overrideOn", "the switch on the side does not silence it")
                                    : AlertTypeTexts.text("overrideOff", "the switch on the side silences it"), detail: nil, isEnabled: true)
            }
            .tint(.green)

        case .repeatSound:
            Toggle(isOn: $viewModel.repeatSound) {
                SettingsRowTextView(title: viewModel.title(for: setting), detail: nil, isEnabled: true)
            }
            .tint(.green)

        case .snoozeViaNotification:
            Toggle(isOn: $viewModel.snooze) {
                SettingsRowTextView(title: viewModel.title(for: setting), detail: nil, isEnabled: true)
            }
            .tint(.green)

        case .name, .soundName, .ownSounds, .previewAlert, .defaultSnoozePeriod:
            SettingsStaticRowView(
                title: viewModel.title(for: setting),
                detail: viewModel.detail(for: setting),
                isEnabled: true,
                showsDisclosure: true,
                action: { viewModel.select(setting) }
            )
        }
    }
}

/// The alarm sounds imported from files. They appear at the top of the sound list of every alarm type.
struct AlarmOwnSoundsView: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var model = AlarmOwnSoundsModel()
    @State private var isImporting = false

    var body: some View {
        NavigationStack {
            List {
                Section(footer: Text(Texts_AlertTypeSettingsView.ownSoundsFooter)) {
                    ForEach(model.names, id: \.self) { name in
                        Button {
                            model.play(name)
                        } label: {
                            Label(name, systemImage: "play.circle")
                        }
                        .swipeActions(allowsFullSwipe: false) {
                            Button(role: .destructive) {
                                model.pendingDelete = name
                            } label: {
                                Label(Texts_Common.delete, systemImage: "trash")
                            }
                        }
                    }
                    Button {
                        isImporting = true
                    } label: {
                        Label(Texts_AlertTypeSettingsView.addSoundFromFile, systemImage: "plus")
                    }
                }
            }
            .navigationTitle(Texts_AlertTypeSettingsView.ownSounds)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(Texts_Common.Ok) { dismiss() }
                }
            }
            .fileImporter(isPresented: $isImporting, allowedContentTypes: [.audio]) { result in
                model.importSound(result)
            }
            .alert(Texts_AlertTypeSettingsView.ownSounds, isPresented: model.showsFailure) {
                Button(Texts_Common.Ok) { model.failure = nil }
            } message: {
                Text(model.failure ?? "")
            }
            .alert(String(format: Texts_AlertTypeSettingsView.deleteOwnSound, model.pendingDelete ?? ""),
                   isPresented: model.showsDeleteConfirmation) {
                Button(Texts_Common.delete, role: .destructive) { model.deletePending() }
                Button(Texts_Common.Cancel, role: .cancel) {}
            } message: {
                Text(Texts_AlertTypeSettingsView.deleteOwnSoundMessage)
            }
        }
        .onDisappear { model.stop() }
    }
}

@MainActor
final class AlarmOwnSoundsModel: ObservableObject {
    @Published private(set) var names: [String]
    @Published var failure: String?
    @Published var pendingDelete: String?

    private let directory: URL
    private lazy var player = SoundPlayer()

    init(directory: URL = AlarmSoundFiles.importedDirectory) {
        self.directory = directory
        names = CustomAlarmSounds.names(in: directory)
    }

    var showsFailure: Binding<Bool> {
        Binding(get: { self.failure != nil }, set: { if !$0 { self.failure = nil } })
    }

    var showsDeleteConfirmation: Binding<Bool> {
        Binding(get: { self.pendingDelete != nil }, set: { if !$0 { self.pendingDelete = nil } })
    }

    func play(_ name: String) {
        player.playSound(soundFileName: CustomAlarmSounds.fileName(for: name))
    }

    func stop() {
        player.stopPlaying()
    }

    func importSound(_ result: Result<URL, Error>) {
        do {
            _ = try CustomAlarmSounds.importSound(from: result.get(), reserved: [
                Texts_AlertTypeSettingsView.alertTypeNoSound, Texts_AlertTypeSettingsView.alertTypeDefaultIOSSound
            ], into: directory)
        } catch {
            failure = Texts_AlertTypeSettingsView.ownSoundImportFailed
        }
        names = CustomAlarmSounds.names(in: directory)
    }

    func deletePending() {
        guard let name = pendingDelete else { return }
        pendingDelete = nil
        stop()
        CustomAlarmSounds.delete(name, from: directory)
        names = CustomAlarmSounds.names(in: directory)
    }
}
