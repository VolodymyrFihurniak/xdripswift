//
//  OutboundApiSettingsView.swift
//  xdrip
//
//  Settings > Sharing and services > Outbound API: Telegram bot, JSON webhook and InfluxDB
//  destinations that get each new reading (OutboundApi.swift, docs/outbound-api.md).
//

import SwiftUI

/// The row of Sharing and services that opens the destinations.
struct OutboundApiSettingsProvider: SettingsNativeSectionProvider {
    static var screen: SettingsScreen {
        SettingsScreen(title: OutboundApiTexts.text("title", "Outbound API"),
                       introduction: { OutboundApiTexts.text("introduction", "Sends each new reading to a Telegram bot, to a web address (webhook) of your own, or to an InfluxDB database. Off until you add a destination.") },
                       providers: { [OutboundApiSettingsProvider()] })
    }

    /// Shown on the Sharing and services row.
    static func summary() -> String? {
        let count = OutboundApiStore.shared.destinations.filter { $0.enabled }.count
        return count == 0 ? nil : String(count)
    }

    func sectionTitle() -> String? { nil }

    func sectionFooter() -> String? {
        OutboundApiTexts.text("footer", "A reading is sent when the app receives it, in the foreground or during a Bluetooth background wake. iOS has no background timer, so nothing is sent while no readings arrive. A failed send is not repeated: the next reading is sent as usual (an InfluxDB write also carries the readings it missed). Bot tokens, web addresses, headers and database passwords are kept in the Keychain of this iPhone and are not part of backups.")
    }

    func settingsRows(sectionID: Int) -> [SettingsRow] {
        [
            SettingsRow(id: "outboundApi.destinations", title: OutboundApiTexts.text("destinations", "Destinations"), accessory: .none,
                        control: .custom(content: {
                            AnyView(NavigationLink {
                                OutboundApiDestinationsView()
                            } label: {
                                LabeledContent(OutboundApiTexts.text("destinations", "Destinations"),
                                               value: OutboundApiSettingsProvider.summary() ?? Texts_Common.off)
                            })
                        }))
        ]
    }

    private func row(at index: Int) -> SettingsRow? {
        let rows = settingsRows(sectionID: 0)
        return rows.indices.contains(index) ? rows[index] : nil
    }

    func settingsRowText(index: Int) -> String { row(at: index)?.title ?? "" }
    func accessoryType(index: Int) -> SettingsAccessory { .none }
    func detailedText(index: Int) -> String? { nil }
    func numberOfRows() -> Int { settingsRows(sectionID: 0).count }
    func onRowSelect(index: Int) -> SettingsSelectedRowAction { .nothing }
    func isEnabled(index: Int) -> Bool { true }
    func completeSettingsViewRefreshNeeded(index: Int) -> Bool { false }
    func storeMessageHandler(messageHandler: @escaping ((String, String) -> Void)) {}
    func storeRowReloadClosure(rowReloadClosure: @escaping ((Int) -> Void)) {}
}

// MARK: - Destinations

struct OutboundApiDestinationsView: View {
    @State private var destinations = OutboundApiStore.shared.destinations

    var body: some View {
        List {
            Section {
                if destinations.isEmpty {
                    Text(OutboundApiTexts.text("none", "No destination yet."))
                        .foregroundStyle(.secondary)
                }
                ForEach(destinations) { destination in
                    NavigationLink {
                        OutboundApiDestinationEditor(destinationId: destination.id)
                    } label: {
                        OutboundApiDestinationRow(destination: destination)
                    }
                }
            }
            Section {
                Button(OutboundApiTexts.text("addTelegram", "Add a Telegram bot")) { add(.telegramBot) }
                Button(OutboundApiTexts.text("addWebhook", "Add a JSON webhook")) { add(.customJSON) }
                Button(OutboundApiTexts.text("addInflux", "Add an InfluxDB database")) { add(.influxDB) }
            }
        }
        .navigationTitle(OutboundApiTexts.text("destinations", "Destinations"))
        .onAppear { destinations = OutboundApiStore.shared.destinations }
    }

    private func add(_ preset: OutboundApiPreset) {
        OutboundApiStore.shared.upsert(OutboundApiDestination.make(preset: preset), secrets: OutboundApiSecrets())
        destinations = OutboundApiStore.shared.destinations
    }
}

private struct OutboundApiDestinationRow: View {
    let destination: OutboundApiDestination

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(destination.resolvedName)
            Text(statusText.text)
                .font(.footnote)
                .foregroundStyle(statusText.color)
        }
    }

    private var statusText: (text: String, color: Color) {
        let store = OutboundApiStore.shared
        if let issue = OutboundApiValidation.issue(for: destination, secrets: store.secrets(id: destination.id)) {
            return (OutboundApiDestinationEditor.text(for: issue), Color.orange)
        }
        if !destination.enabled {
            return destination.receivesEscalations
                ? (AlarmEscalationTexts.text("destinationOnly", "Alarm escalation only"), Color.secondary)
                : (Texts_Common.off, Color.secondary)
        }
        let state = store.state(id: destination.id)
        if state.lastError != nil { return (OutboundApiTexts.text("statusFailed", "The last send failed"), Color.red) }
        if let success = state.lastSuccessAt {
            return (String(format: OutboundApiTexts.text("statusSent", "Last sent %@"), success.formatted(date: .abbreviated, time: .shortened)), Color.secondary)
        }
        return (OutboundApiTexts.text("statusWaiting", "Waiting for the next reading"), Color.secondary)
    }
}

// MARK: - One destination

struct OutboundApiDestinationEditor: View {
    let destinationId: String
    @Environment(\.dismiss) private var dismiss
    @State private var destination: OutboundApiDestination
    @State private var secrets: OutboundApiSecrets
    @State private var state: OutboundApiDestinationState
    @State private var testing = false
    @State private var testMessage: String?
    @State private var confirmDelete = false
    @State private var deleted = false

    init(destinationId: String) {
        self.destinationId = destinationId
        let store = OutboundApiStore.shared
        _destination = State(initialValue: store.destination(id: destinationId) ?? OutboundApiDestination.make(preset: .customJSON))
        _secrets = State(initialValue: store.secrets(id: destinationId))
        _state = State(initialValue: store.state(id: destinationId))
    }

    private var isMmol: Bool { !UserDefaults.standard.bloodGlucoseUnitIsMgDl }
    private var issue: OutboundApiConfigIssue? { OutboundApiValidation.issue(for: destination, secrets: secrets) }
    private var isTelegram: Bool { destination.preset == .telegramBot }
    private var isInflux: Bool { destination.preset == .influxDB }

    var body: some View {
        Form {
            generalSection
            targetSection
            if !isInflux {
                messageSection
            }
            triggerSection
            if isTelegram {
                telegramSection
            }
            testSection
            statusSection
            deleteSection
        }
        .navigationTitle(destination.resolvedName)
        .onChange(of: destination) { _ in persist() }
        .onChange(of: secrets) { _ in persist() }
        .onDisappear { persist() }
        .confirmationDialog(OutboundApiTexts.text("deleteConfirm", "Delete this destination?"), isPresented: $confirmDelete, titleVisibility: .visible) {
            Button(OutboundApiTexts.text("delete", "Delete destination"), role: .destructive) {
                deleted = true
                OutboundApiStore.shared.remove(id: destinationId)
                dismiss()
            }
        }
    }

    // MARK: Sections

    private var generalSection: some View {
        Section(footer: Text(AlarmEscalationTexts.text("destinationFooter", "A destination can get the readings, the message of an alarm that nobody answered (Settings > Alerts and notifications > Alarm escalation), or both."))) {
            Toggle(OutboundApiTexts.text("enabled", "Send readings"), isOn: $destination.enabled)
            if !isInflux {
                Toggle(AlarmEscalationTexts.text("destinationToggle", "Send alarm escalations"), isOn: $destination.receivesEscalations)
            }
            TextField(OutboundApiTexts.text("name", "Name"), text: $destination.name)
        }
    }

    @ViewBuilder private var targetSection: some View {
        if isTelegram {
            Section(footer: Text(OutboundApiTexts.text("telegramFooter", "Create a bot with @BotFather and paste its token. Then write to the bot (or add it to a group or channel) and enter the chat ID: a number, negative for groups and channels, or @channelname. Several chats can be separated by commas."))) {
                SecureField(OutboundApiTexts.text("botToken", "Bot token"), text: $secrets.token)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                TextField(OutboundApiTexts.text("chatId", "Chat ID"), text: $destination.chatId)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                if let issue = issue {
                    Text(Self.text(for: issue)).foregroundStyle(Color.orange).font(.footnote)
                }
            }
        } else if isInflux {
            Section(footer: Text(OutboundApiTexts.text("influxFooter", "Writes with the InfluxDB HTTP API (POST /write), like xDrip+. Enter the server address, for example http://192.168.1.20:8086, and the name of a database that exists. A user name and password are optional and sent as HTTP Basic credentials. For an InfluxDB 2 server use a header such as Authorization: Token ... and a database that is mapped to a bucket. Plain http works only for addresses on your local network; use https for anything else."))) {
                TextField(OutboundApiTexts.text("influxURL", "Server address (URL)"), text: $secrets.url)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                TextField(OutboundApiTexts.text("influxDatabase", "Database"), text: $destination.influxDatabase)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                TextField(OutboundApiTexts.text("influxRetention", "Retention policy (optional)"), text: $destination.influxRetentionPolicy)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                TextField(OutboundApiTexts.text("influxUsername", "User name (optional)"), text: $secrets.username)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                SecureField(OutboundApiTexts.text("influxPassword", "Password (optional)"), text: $secrets.password)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                TextField(OutboundApiTexts.text("headers", "Headers (optional)"), text: $secrets.headers, axis: .vertical)
                    .lineLimit(2...6)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                if let issue = issue {
                    Text(Self.text(for: issue)).foregroundStyle(Color.orange).font(.footnote)
                }
            }
        } else {
            Section(footer: Text(OutboundApiTexts.text("webhookFooter", "The reading is sent to this address with POST and a JSON body. Use https: iOS refuses plain http to most servers. One header per line, as Name: value (for example Authorization: Bearer ...). Content-Type is always JSON."))) {
                TextField(OutboundApiTexts.text("webhookURL", "Web address (URL)"), text: $secrets.url)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                TextField(OutboundApiTexts.text("headers", "Headers (optional)"), text: $secrets.headers, axis: .vertical)
                    .lineLimit(2...6)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                if let issue = issue {
                    Text(Self.text(for: issue)).foregroundStyle(Color.orange).font(.footnote)
                }
            }
        }
    }

    private var templateFooter: String {
        let tokens = OutboundApiTemplate.tokenNames.map { "{" + $0 + "}" }.joined(separator: " ")
        let intro = OutboundApiTexts.text("templateFooter", "Placeholders, replaced by the reading:")
        let notes = OutboundApiTexts.text("templateFooter2", "{value} follows your unit; {mgdl} is always mg/dL and {mmol} always mmol/L. {time} is the time of the reading. {message} is only for a body template.")
        // the two insulins in use, so their spelling does not have to be guessed
        let insulins = [UserDefaults.standard.experimentalBolusInsulin, UserDefaults.standard.experimentalBasalInsulin]
            .map { "{" + OutboundApiInsulinTokens.slug(of: $0) + "_iob}" }
        let perInsulin = String(format: OutboundApiTexts.text("insulinTokens", "Each insulin also has its own, for example %@."),
                                insulins.joined(separator: " "))
        return intro + " " + tokens + "\n\n" + notes + " " + perInsulin
    }

    private var messageSection: some View {
        Section(footer: Text(templateFooter)) {
            TextField(destination.preset.defaultTemplate, text: $destination.messageTemplate, axis: .vertical)
                .lineLimit(1...5)
                .autocorrectionDisabled()
            if !isTelegram {
                VStack(alignment: .leading, spacing: 4) {
                    Text(OutboundApiTexts.text("bodyTemplate", "Body template (optional)"))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    TextField(#"{"bg": {mgdl}, "text": "{message}"}"#, text: $destination.bodyTemplate, axis: .vertical)
                        .lineLimit(2...8)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Text(OutboundApiTexts.text("bodyHint", "Empty sends the standard body (schema xdrip.outbound.glucose.v1). A body template is sent as it is, so it must be valid JSON; values are escaped for you, put quotes around text placeholders."))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var triggerFooter: String {
        if isInflux {
            return OutboundApiTexts.text("influxTriggerFooter", "Every write carries the new reading, the earlier readings the server has not accepted yet (up to the last 24 hours) and the calibrations and meter values entered since the last write. The interval is counted between readings; 0 writes every reading. While Power saving applies, at most one reading per 5 minutes is written, except when glucose is out of range.")
        }
        return OutboundApiTexts.text("triggerFooter", "The interval is counted between readings, so 5 minutes sends every reading of a sensor that reads every 5 minutes; 0 sends every reading. While Power saving applies, at most one reading per 5 minutes is sent, except when glucose is out of range.")
    }

    private var triggerSection: some View {
        Section(footer: Text(triggerFooter)) {
            Picker(OutboundApiTexts.text("trigger", "Send"), selection: $destination.triggerMode) {
                ForEach(OutboundApiTriggerMode.allCases, id: \.self) { mode in
                    Text(Self.title(for: mode)).tag(mode)
                }
            }
            if destination.triggerMode == .atOrBelow || destination.triggerMode == .outsideRange {
                Stepper(value: thresholdBinding(\.triggerLowMgdl), in: isMmol ? 2.0...11.0 : 40.0...200.0, step: isMmol ? 0.5 : 5) {
                    Text(OutboundApiTexts.text("lowAt", "At or below") + " " + thresholdText(destination.triggerLowMgdl))
                }
            }
            if destination.triggerMode == .atOrAbove || destination.triggerMode == .outsideRange {
                Stepper(value: thresholdBinding(\.triggerHighMgdl), in: isMmol ? 5.0...22.0 : 100.0...400.0, step: isMmol ? 0.5 : 5) {
                    Text(OutboundApiTexts.text("highAt", "At or above") + " " + thresholdText(destination.triggerHighMgdl))
                }
            }
            Stepper(value: $destination.minIntervalMinutes, in: 0...180) {
                Text(OutboundApiTexts.text("interval", "At most every") + " " + intervalText)
            }
        }
    }

    private var telegramSection: some View {
        Section(footer: Text(OutboundApiTexts.text("bubbleFooter", "Editing keeps a chat from filling with one message per reading; Telegram does not notify for an edit. The stale and missed notes cannot be sent on time: iOS has no background timer, so while readings are missing nothing can be sent. The note is posted just before the next reading that arrives, saying how long none came."))) {
            Toggle(OutboundApiTexts.text("refreshInPlace", "Edit the last message"), isOn: $destination.refreshInPlaceEnabled)
            if destination.refreshInPlaceEnabled {
                Stepper(value: $destination.refreshWindowMinutes, in: 1...60) {
                    Text(OutboundApiTexts.text("refreshWindow", "For") + " " + OutboundApiDestinationEditor.minutesText(destination.refreshWindowMinutes))
                }
                Toggle(OutboundApiTexts.text("skipUnchanged", "Skip a reading that did not change"), isOn: skipUnchangedBinding)
            }
            Toggle(OutboundApiTexts.text("staleEnabled", "Note a gap in the readings"), isOn: $destination.staleEnabled)
            if destination.staleEnabled {
                Stepper(value: $destination.staleThresholdMinutes, in: 1...120) {
                    Text(OutboundApiTexts.text("staleAfter", "Stale after") + " " + OutboundApiDestinationEditor.minutesText(destination.staleThresholdMinutes))
                }
                Stepper(value: $destination.missedThresholdMinutes, in: (destination.staleThresholdMinutes + 1)...240) {
                    Text(OutboundApiTexts.text("missedAfter", "Missed after") + " " + OutboundApiDestinationEditor.minutesText(destination.missedThresholdMinutes))
                }
            }
        }
    }

    private var testSection: some View {
        Section(footer: Text(testMessage ?? OutboundApiTexts.text("testFooter", "Sends the newest reading now, whatever the trigger and interval say."))) {
            Button {
                runTest()
            } label: {
                HStack {
                    Text(isInflux ? OutboundApiTexts.text("testInflux", "Write the newest reading") : OutboundApiTexts.text("test", "Send a test message"))
                    if testing {
                        Spacer()
                        ProgressView()
                    }
                }
            }
            .disabled(testing || issue != nil)
        }
    }

    private var statusSection: some View {
        Section {
            LabeledContent(OutboundApiTexts.text("lastSent", "Last sent"), value: dateText(state.lastSuccessAt))
            LabeledContent(OutboundApiTexts.text("lastAttempt", "Last attempt"), value: dateText(state.lastAttemptAt))
            if state.lastResponseCode != 0 {
                LabeledContent(OutboundApiTexts.text("lastCode", "Last answer"), value: String(state.lastResponseCode))
            }
            if let error = state.lastError, !error.isEmpty {
                Text(error).foregroundStyle(Color.red).font(.footnote)
            }
        }
    }

    private var deleteSection: some View {
        Section {
            Button(OutboundApiTexts.text("delete", "Delete destination"), role: .destructive) { confirmDelete = true }
        }
    }

    // MARK: Helpers

    private func persist() {
        guard !deleted else { return }
        OutboundApiStore.shared.upsert(destination, secrets: secrets)
    }

    private func runTest() {
        persist()
        testing = true
        testMessage = nil
        Task { @MainActor in
            let outcome = await OutboundApiManager.shared.sendTest(destinationId: destinationId)
            testing = false
            testMessage = (outcome == .sent && destination.preset == .influxDB)
                ? OutboundApiTexts.text("testInfluxWritten", "The newest reading was written.")
                : Self.text(for: outcome)
            state = OutboundApiStore.shared.state(id: destinationId)
        }
    }

    /// The trigger thresholds are stored in mg/dL and edited in the user's unit.
    private func thresholdBinding(_ keyPath: WritableKeyPath<OutboundApiDestination, Int>) -> Binding<Double> {
        Binding(get: { OutboundApiValidation.displayThreshold(mgdl: destination[keyPath: keyPath], isMmol: isMmol) },
                set: { destination[keyPath: keyPath] = OutboundApiValidation.thresholdMgdl(display: $0, isMmol: isMmol) })
    }

    private var skipUnchangedBinding: Binding<Bool> {
        Binding(get: { destination.suppressDeltaBelowMgdl > 0 },
                set: { destination.suppressDeltaBelowMgdl = $0 ? OutboundApiDefaults.suppressDeltaBelowMgdl : 0 })
    }

    private func thresholdText(_ mgdl: Int) -> String {
        let value = OutboundApiValidation.displayThreshold(mgdl: mgdl, isMmol: isMmol)
        return (isMmol ? String(format: "%.1f", value) : String(Int(value))) + " " + (isMmol ? "mmol/L" : "mg/dL")
    }

    private var intervalText: String {
        destination.minIntervalMinutes == 0
            ? OutboundApiTexts.text("everyReading", "every reading")
            : Self.minutesText(destination.minIntervalMinutes)
    }

    private func dateText(_ date: Date?) -> String {
        date?.formatted(date: .abbreviated, time: .shortened) ?? OutboundApiTexts.text("never", "Never")
    }

    static func minutesText(_ minutes: Int) -> String {
        DateComponentsFormatter.localizedString(from: DateComponents(minute: minutes), unitsStyle: .short) ?? String(minutes)
    }

    static func title(for mode: OutboundApiTriggerMode) -> String {
        switch mode {
        case .always: return OutboundApiTexts.text("triggerAlways", "Every reading")
        case .atOrBelow: return OutboundApiTexts.text("triggerLow", "Only when low")
        case .atOrAbove: return OutboundApiTexts.text("triggerHigh", "Only when high")
        case .outsideRange: return OutboundApiTexts.text("triggerOutside", "Only when low or high")
        }
    }

    static func text(for issue: OutboundApiConfigIssue) -> String {
        switch issue {
        case .missingToken: return OutboundApiTexts.text("issueMissingToken", "Enter the bot token.")
        case .invalidToken: return OutboundApiTexts.text("issueInvalidToken", "The bot token is not valid.")
        case .missingChatId: return OutboundApiTexts.text("issueMissingChatId", "Enter a chat ID.")
        case .invalidChatId: return OutboundApiTexts.text("issueInvalidChatId", "A chat ID is a number or @channelname.")
        case .missingURL: return OutboundApiTexts.text("issueMissingURL", "Enter the web address.")
        case .invalidURL: return OutboundApiTexts.text("issueInvalidURL", "The web address is not valid.")
        case .missingDatabase: return OutboundApiTexts.text("issueMissingDatabase", "Enter the database name.")
        }
    }

    static func text(for outcome: OutboundApiTestOutcome) -> String {
        switch outcome {
        case .sent: return OutboundApiTexts.text("testSent", "Test message sent.")
        case .notConfigured(let issue): return text(for: issue)
        case .noReading: return OutboundApiTexts.text("testNoReading", "There is no recent reading yet. Try again when one has arrived.")
        case .failed(let message):
            return message.isEmpty ? OutboundApiTexts.text("testFailed", "The message could not be sent.") : message
        }
    }
}

// MARK: - Alarm escalation

/// The row of Alerts and notifications that opens the alarm escalation.
struct AlarmEscalationSettingsProvider: SettingsNativeSectionProvider {
    static var screen: SettingsScreen {
        SettingsScreen(title: AlarmEscalationTexts.text("title", "Alarm escalation"),
                       introduction: { AlarmEscalationTexts.text("introduction", "Sends a message to a Telegram bot or a web address when a low or high alarm has not been answered for a time you choose, so that someone else can help. Off until you switch it on.") },
                       providers: { [AlarmEscalationSettingsProvider()] })
    }

    /// Shown on the row.
    static func summary() -> String? {
        AlarmEscalationStore.shared.settings.enabled ? Texts_Common.enabled : nil
    }

    func sectionTitle() -> String? { nil }

    func sectionFooter() -> String? {
        AlarmEscalationTexts.text("footer", "iOS cannot send an SMS in the background, so the message goes to the destinations of the Outbound API that you set to get it. It is checked when a reading has been checked for alarms, in the foreground or during a Bluetooth background wake. There is no background timer: while no readings arrive, nothing is sent.")
    }

    func settingsRows(sectionID: Int) -> [SettingsRow] {
        [
            SettingsRow(id: "alarmEscalation.settings", title: AlarmEscalationTexts.text("title", "Alarm escalation"), accessory: .none,
                        control: .custom(content: {
                            AnyView(NavigationLink {
                                AlarmEscalationSettingsView()
                            } label: {
                                LabeledContent(AlarmEscalationTexts.text("title", "Alarm escalation"),
                                               value: AlarmEscalationSettingsProvider.summary() ?? Texts_Common.off)
                            })
                        }))
        ]
    }

    private func row(at index: Int) -> SettingsRow? {
        let rows = settingsRows(sectionID: 0)
        return rows.indices.contains(index) ? rows[index] : nil
    }

    func settingsRowText(index: Int) -> String { row(at: index)?.title ?? "" }
    func accessoryType(index: Int) -> SettingsAccessory { .none }
    func detailedText(index: Int) -> String? { nil }
    func numberOfRows() -> Int { settingsRows(sectionID: 0).count }
    func onRowSelect(index: Int) -> SettingsSelectedRowAction { .nothing }
    func isEnabled(index: Int) -> Bool { true }
    func completeSettingsViewRefreshNeeded(index: Int) -> Bool { false }
    func storeMessageHandler(messageHandler: @escaping ((String, String) -> Void)) {}
    func storeRowReloadClosure(rowReloadClosure: @escaping ((Int) -> Void)) {}
}

struct AlarmEscalationSettingsView: View {
    @State private var settings = AlarmEscalationStore.shared.settings
    @State private var destinations = OutboundApiStore.shared.destinations
    @State private var state = AlarmEscalationStore.shared.state
    @State private var locationAuthorized = false
    @State private var locationDenied = false
    @State private var busy = false
    @State private var resultText: String?
    @State private var confirmHelp = false

    var body: some View {
        Form {
            Section(footer: Text(AlarmEscalationTexts.text("enabledFooter", "When a low or high alarm goes off and nobody snoozes it or opens the app for the time set below, one message goes to the destinations chosen further down, at most once in three hours for low alarms and once for high alarms. Glucose coming back in range ends the wait."))) {
                Toggle(AlarmEscalationTexts.text("enabled", "Escalate unanswered alarms"), isOn: $settings.enabled)
                TextField(AlarmEscalationTexts.text("name", "Your name"), text: $settings.userName)
                    .autocorrectionDisabled()
            }
            if settings.enabled {
                alarmsSection
                locationSection
                destinationsSection
                actionsSection
                statusSection
            }
        }
        .navigationTitle(AlarmEscalationTexts.text("title", "Alarm escalation"))
        .onChange(of: settings) { _ in
            AlarmEscalationStore.shared.updateSettings { $0 = settings }
            state = AlarmEscalationStore.shared.state
        }
        .onAppear {
            settings = AlarmEscalationStore.shared.settings
            destinations = OutboundApiStore.shared.destinations
            state = AlarmEscalationStore.shared.state
            Task { @MainActor in refreshLocationStatus() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .alarmEscalationLocationAuthorizationChanged)) { _ in
            Task { @MainActor in refreshLocationStatus() }
        }
        .confirmationDialog(AlarmEscalationTexts.text("helpConfirm", "Send a message asking for help to every destination that gets alarm escalations?"), isPresented: $confirmHelp, titleVisibility: .visible) {
            Button(AlarmEscalationTexts.text("help", "Ask for help now"), role: .destructive) { runHelp() }
        }
    }

    // MARK: Sections

    private var alarmsSection: some View {
        Section(header: Text(AlarmEscalationTexts.text("sendWhen", "Send when")),
                footer: Text(AlarmEscalationTexts.text("sendWhenFooter", "The time runs from the first time the alarm went off. Snoozing the alarm, tapping its notification, opening the app or snoozing all alarms answers it; swiping the notification away does not."))) {
            reasonRows(AlarmEscalationTexts.text("lowest", "An urgent low alarm is not answered"), isOn: $settings.lowestEnabled,
                       minutes: $settings.lowestMinutes, range: AlarmEscalationSettings.lowRange)
            reasonRows(AlarmEscalationTexts.text("low", "A low alarm is not answered"), isOn: $settings.lowEnabled,
                       minutes: $settings.lowMinutes, range: AlarmEscalationSettings.lowRange)
            reasonRows(AlarmEscalationTexts.text("high", "A high alarm is not answered"), isOn: $settings.highEnabled,
                       minutes: $settings.highMinutes, range: AlarmEscalationSettings.highRange)
        }
    }

    @ViewBuilder private func reasonRows(_ title: String, isOn: Binding<Bool>, minutes: Binding<Int>, range: ClosedRange<Int>) -> some View {
        Toggle(title, isOn: isOn)
        if isOn.wrappedValue {
            Stepper(value: minutes, in: range, step: 5) {
                Text(AlarmEscalationTexts.text("after", "After") + " " + OutboundApiDestinationEditor.minutesText(minutes.wrappedValue))
            }
        }
    }

    private var locationSection: some View {
        Section(footer: Text(locationFooter)) {
            Toggle(AlarmEscalationTexts.text("location", "Include the location of this iPhone"), isOn: locationBinding)
            if settings.includeLocation, locationDenied {
                Button(AlarmEscalationTexts.text("openSettings", "Open the iPhone settings")) {
                    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                }
            }
        }
    }

    private var locationFooter: String {
        if settings.includeLocation, locationDenied {
            return AlarmEscalationTexts.text("locationDenied", "Location access is off for this app. Allow it in the iPhone settings, otherwise the message has no place.")
        }
        return AlarmEscalationTexts.text("locationFooter", "Adds the address and a map link. The permission is \"while using the app\": a message sent while the app is in the background may have no fresh fix, then the last place seen with the app open is used (at most six hours old) and its time is written in the message. Only on a phone in master mode, not in follower mode.")
    }

    private var locationBinding: Binding<Bool> {
        Binding(get: { settings.includeLocation },
                set: { newValue in
                    settings.includeLocation = newValue
                    if newValue {
                        Task { @MainActor in
                            AlarmEscalationLocator.shared.requestPermission()
                            refreshLocationStatus()
                        }
                    }
                })
    }

    private var destinationsSection: some View {
        Section(header: Text(AlarmEscalationTexts.text("sendTo", "Send to")),
                footer: Text(AlarmEscalationTexts.text("sendToFooter", "Telegram bots and webhooks of the Outbound API. A destination can get alarm escalations without getting the readings."))) {
            if destinations.allSatisfy({ $0.preset == .influxDB }) {
                Text(OutboundApiTexts.text("none", "No destination yet."))
                    .foregroundStyle(.secondary)
            }
            ForEach(destinations.filter { $0.preset != .influxDB }) { destination in
                Toggle(isOn: destinationBinding(id: destination.id)) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(destination.resolvedName)
                        if let issue = OutboundApiValidation.issue(for: destination, secrets: OutboundApiStore.shared.secrets(id: destination.id)) {
                            Text(OutboundApiDestinationEditor.text(for: issue)).font(.footnote).foregroundStyle(Color.orange)
                        }
                    }
                }
            }
            NavigationLink(AlarmEscalationTexts.text("manageDestinations", "Manage destinations")) {
                OutboundApiDestinationsView()
            }
        }
    }

    private func destinationBinding(id: String) -> Binding<Bool> {
        Binding(get: { destinations.first { $0.id == id }?.receivesEscalations ?? false },
                set: { newValue in
                    guard var current = OutboundApiStore.shared.destination(id: id) else { return }
                    current.receivesEscalations = newValue
                    OutboundApiStore.shared.upsert(current)
                    destinations = OutboundApiStore.shared.destinations
                })
    }

    private var hasDestination: Bool {
        destinations.contains { $0.receivesEscalations && $0.preset != .influxDB }
    }

    private var actionsSection: some View {
        Section(footer: Text(resultText ?? AlarmEscalationTexts.text("actionsFooter", "The test message says it is a test. Asking for help sends the message at once, whatever the settings say."))) {
            Button {
                runTest()
            } label: {
                HStack {
                    Text(AlarmEscalationTexts.text("test", "Send a test message"))
                    if busy {
                        Spacer()
                        ProgressView()
                    }
                }
            }
            .disabled(busy || !hasDestination)
            Button(AlarmEscalationTexts.text("help", "Ask for help now"), role: .destructive) { confirmHelp = true }
                .disabled(busy || !hasDestination)
        }
    }

    private var statusSection: some View {
        Section(header: Text(AlarmEscalationTexts.text("status", "Status"))) {
            if let waiting = state.episodes.values.map({ $0.startedAt }).min() {
                Text(String(format: AlarmEscalationTexts.text("waiting", "An alarm has not been answered since %@."), waiting.formatted(date: .omitted, time: .shortened)))
                    .foregroundStyle(Color.orange)
            }
            if let outcome = state.lastOutcome {
                LabeledContent(AlarmEscalationTexts.text("lastMessage", "Last message"), value: outcome.at.formatted(date: .abbreviated, time: .shortened))
                LabeledContent(AlarmEscalationTexts.text("deliveredTo", "Reached"),
                               value: String(format: AlarmEscalationTexts.text("deliveredCount", "%d of %d"), outcome.delivered, outcome.total))
                if let error = outcome.error, !error.isEmpty {
                    Text(error).foregroundStyle(Color.red).font(.footnote)
                }
            } else {
                Text(AlarmEscalationTexts.text("noMessage", "No message has been sent yet."))
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: Actions

    @MainActor private func refreshLocationStatus() {
        locationAuthorized = AlarmEscalationLocator.shared.isAuthorized
        locationDenied = AlarmEscalationLocator.shared.isDenied
    }

    private func runTest() {
        busy = true
        resultText = nil
        Task { @MainActor in
            let outcome = await AlarmEscalationManager.shared.sendTest()
            finish(outcome)
        }
    }

    private func runHelp() {
        busy = true
        resultText = nil
        Task { @MainActor in
            let outcome = await AlarmEscalationManager.shared.requestAssistance()
            finish(outcome)
        }
    }

    @MainActor private func finish(_ outcome: AlarmEscalationSendOutcome) {
        busy = false
        resultText = Self.text(for: outcome)
        state = AlarmEscalationStore.shared.state
        destinations = OutboundApiStore.shared.destinations
    }

    static func text(for outcome: AlarmEscalationSendOutcome) -> String {
        switch outcome {
        case .sent(let delivered, let total):
            return String(format: AlarmEscalationTexts.text("sentCount", "Message sent to %d of %d destinations."), delivered, total)
        case .noDestination:
            return AlarmEscalationTexts.text("noDestination", "Choose at least one destination first.")
        case .failed(let message):
            return message.isEmpty ? AlarmEscalationTexts.text("failed", "The message could not be sent.") : message
        }
    }
}
