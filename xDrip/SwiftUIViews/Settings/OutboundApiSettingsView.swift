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
        .onChange(of: destination) { persist() }
        .onChange(of: secrets) { persist() }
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
    @State private var locationDenied = false
    @State private var busy = false
    @State private var resultText: String?
    @State private var confirmHelp = false
    @State private var showsExplanation = false

    var body: some View {
        Form {
            Section { hero }
            if settings.enabled {
                alarmsSection
                destinationsSection
                actionsSection
                messageSection
            }
        }
        .navigationTitle(AlarmEscalationTexts.text("screen.title", "If I do not answer"))
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button { showsExplanation = true } label: { Image(systemName: "questionmark") }
                    .accessibilityLabel(AlarmEscalationTexts.text("screen.explain", "How it works"))
            }
        }
        .sheet(isPresented: $showsExplanation) { explanation }
        .onChange(of: settings) {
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

    // MARK: What will happen

    private var hero: some View {
        VStack(alignment: .leading, spacing: 14) {
            Toggle(isOn: $settings.enabled) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(settings.enabled ? Texts_Common.enabled : Texts_Common.disabled)
                        .font(.headline)
                        .foregroundStyle(settings.enabled ? ConstantsAppColors.normal : ConstantsAppColors.primaryText)
                    Text(settings.enabled
                         ? String(format: AlarmEscalationTexts.text("screen.onBehalfFormat", "a message about: %@"), settings.resolvedName)
                         : AlarmEscalationTexts.text("screen.offDetail", "nobody is told when you do not answer an alarm"))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            if let waiting = state.episodes.values.map({ $0.startedAt }).min() {
                Label(String(format: AlarmEscalationTexts.text("waiting", "An alarm has not been answered since %@."), waiting.formatted(date: .omitted, time: .shortened)),
                      systemImage: "clock.badge.exclamationmark")
                    .font(.subheadline)
                    .foregroundStyle(ConstantsAppColors.caution)
            }
            if let example = AlarmEscalationExample(settings: settings) {
                timeline(example)
                    .opacity(settings.enabled ? 1 : 0.5)
                Text(AlarmEscalationTexts.text("screen.exampleNote", "An example night. The time is checked with each new reading, so the message can go a few minutes later."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else if settings.enabled {
                Label(AlarmEscalationTexts.text("screen.noAlarm", "No alarm is chosen, so nothing is sent."), systemImage: "exclamationmark.triangle")
                    .font(.subheadline)
                    .foregroundStyle(ConstantsAppColors.caution)
            }
        }
        .padding(.vertical, 4)
    }

    private func timeline(_ example: AlarmEscalationExample) -> some View {
        let receivers = receiverNames
        return VStack(alignment: .leading, spacing: 0) {
            AlarmEscalationStep(symbol: "bell.fill", color: Self.color(example.reason),
                                title: String(format: AlarmEscalationTexts.text("screen.alarmFormat", "“%@” goes off"), Self.name(example.reason)),
                                detail: limitText(example.reason), time: Self.clock(AlarmEscalationExample.alarmMinute), isLast: false)
            AlarmEscalationStep(symbol: "clock", color: ConstantsAppColors.caution,
                                title: String(format: AlarmEscalationTexts.text("screen.waitFormat", "%@ without an answer"), OutboundApiDestinationEditor.minutesText(example.waitingMinutes)),
                                detail: AlarmEscalationTexts.text("screen.waitDetail", "nobody snoozed it or opened the app"),
                                time: Self.clock(example.messageMinute), isLast: false)
            AlarmEscalationStep(symbol: "paperplane.fill", color: receivers.isEmpty ? ConstantsAppColors.caution : ConstantsAppColors.accent,
                                title: AlarmEscalationTexts.text("screen.message", "One message goes out"),
                                detail: receivers.isEmpty
                                    ? AlarmEscalationTexts.text("screen.messageNobody", "to nobody yet: choose below who gets it")
                                    : receivers.joined(separator: ", ") + (settings.includeLocation ? ", " + AlarmEscalationTexts.text("screen.withPlace", "with the place on a map") : ""),
                                time: Self.clock(example.messageMinute), isLast: true)
        }
    }

    /// The destinations a message would reach now.
    private var receiverNames: [String] {
        destinations.filter { $0.receivesEscalations && $0.preset != .influxDB && configIssue(of: $0) == nil }.map(\.resolvedName)
    }

    private func configIssue(of destination: OutboundApiDestination) -> OutboundApiConfigIssue? {
        OutboundApiValidation.issue(for: destination, secrets: OutboundApiStore.shared.secrets(id: destination.id))
    }

    private static func clock(_ minuteOfDay: Int) -> String {
        let date = Calendar.current.date(bySettingHour: minuteOfDay / 60, minute: minuteOfDay % 60, second: 0, of: Date()) ?? Date()
        return date.formatted(date: .omitted, time: .shortened)
    }

    private static func name(_ reason: AlarmEscalationReason) -> String {
        switch reason {
        case .lowestNotAcknowledged: return AlarmEscalationTexts.text("screen.lowest", "Urgent low")
        case .highNotAcknowledged: return AlarmEscalationTexts.text("screen.high", "High")
        default: return AlarmEscalationTexts.text("screen.low", "Low")
        }
    }

    private static func color(_ reason: AlarmEscalationReason) -> Color {
        reason == .highNotAcknowledged ? ConstantsAppColors.warning : ConstantsAppColors.urgent
    }

    /// "glucose below 3.0", with the limit of this time of day; nil while that alarm is off.
    private func limitText(_ reason: AlarmEscalationReason) -> String? {
        let kind: AlertKind = reason == .lowestNotAcknowledged ? .verylow : reason == .lowNotAcknowledged ? .low : .high
        guard let limit = AlarmLimitLookup.currentMgDl(kind) else { return nil }
        let value = limit.mgDlToMmolAndToString(mgDl: UserDefaults.standard.bloodGlucoseUnitIsMgDl)
        return String(format: kind == .high ? AlarmEscalationTexts.text("screen.aboveFormat", "glucose above %@") : AlarmEscalationTexts.text("screen.belowFormat", "glucose below %@"), value)
    }

    // MARK: After which alarms

    private var alarmsSection: some View {
        Section(header: Text(AlarmEscalationTexts.text("screen.alarms", "After which alarms"))) {
            alarmRow(.lowestNotAcknowledged, isOn: $settings.lowestEnabled, minutes: $settings.lowestMinutes, range: AlarmEscalationSettings.lowRange)
            alarmRow(.lowNotAcknowledged, isOn: $settings.lowEnabled, minutes: $settings.lowMinutes, range: AlarmEscalationSettings.lowRange)
            alarmRow(.highNotAcknowledged, isOn: $settings.highEnabled, minutes: $settings.highMinutes, range: AlarmEscalationSettings.highRange)
        }
    }

    /// Name, minutes and switch in one row; the minutes go under the name when the text is large.
    private func alarmRow(_ reason: AlarmEscalationReason, isOn: Binding<Bool>, minutes: Binding<Int>, range: ClosedRange<Int>) -> some View {
        HStack(spacing: 10) {
            Circle()
                .fill(isOn.wrappedValue ? Self.color(reason) : ConstantsAppColors.disabledText)
                .frame(width: 9, height: 9)
                .accessibilityHidden(true)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    Text(Self.name(reason)).lineLimit(1)
                    Spacer(minLength: 4)
                    if isOn.wrappedValue { AlarmEscalationMinutes(name: Self.name(reason), minutes: minutes, range: range) }
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text(Self.name(reason))
                    if isOn.wrappedValue { AlarmEscalationMinutes(name: Self.name(reason), minutes: minutes, range: range) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Toggle(Self.name(reason), isOn: isOn)
                .labelsHidden()
        }
    }

    // MARK: To whom

    private var destinationsSection: some View {
        Section(header: Text(AlarmEscalationTexts.text("screen.toWhom", "To whom"))) {
            if destinations.allSatisfy({ $0.preset == .influxDB }) {
                Text(OutboundApiTexts.text("none", "No destination yet."))
                    .foregroundStyle(.secondary)
            }
            ForEach(destinations.filter { $0.preset != .influxDB }) { destination in
                Toggle(isOn: destinationBinding(id: destination.id)) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(destination.resolvedName)
                        checkText(destination)
                            .font(.footnote)
                    }
                }
            }
            NavigationLink(AlarmEscalationTexts.text("manageDestinations", "Manage destinations")) {
                OutboundApiDestinationsView()
            }
        }
    }

    /// When a message last went to it and whether it arrived.
    private func checkText(_ destination: OutboundApiDestination) -> Text {
        if let problem = configIssue(of: destination) {
            return Text(OutboundApiDestinationEditor.text(for: problem)).foregroundColor(ConstantsAppColors.caution)
        }
        switch AlarmEscalationCheck(OutboundApiStore.shared.state(id: destination.id)) {
        case .never:
            return Text(AlarmEscalationTexts.text("screen.neverChecked", "not checked yet: send a test")).foregroundColor(ConstantsAppColors.secondaryText)
        case .reached(let date):
            return Text(String(format: AlarmEscalationTexts.text("screen.reachedFormat", "last message %@, it arrived"), Self.day(date))).foregroundColor(ConstantsAppColors.normal)
        case .failed(let date, let error):
            let text = String(format: AlarmEscalationTexts.text("screen.failedFormat", "last message %@, it did not arrive"), Self.day(date))
            return Text(error.isEmpty ? text : text + ". " + error).foregroundColor(ConstantsAppColors.urgent)
        }
    }

    private static func day(_ date: Date) -> String {
        Calendar.current.isDateInToday(date) ? date.formatted(date: .omitted, time: .shortened) : date.formatted(.dateTime.day().month(.wide))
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

    private var showsFailure: Bool {
        destinations.contains { destination in
            if case .failed = AlarmEscalationCheck(OutboundApiStore.shared.state(id: destination.id)) { return true }
            return false
        }
    }

    // MARK: Test and help

    private var actionsSection: some View {
        Section {
            HStack(spacing: 10) {
                actionButton(AlarmEscalationTexts.text("screen.test", "Send a test"), color: ConstantsAppColors.accent, action: runTest)
                actionButton(AlarmEscalationTexts.text("screen.help", "Ask for help"), color: ConstantsAppColors.urgent) { confirmHelp = true }
            }
            .disabled(busy || !hasDestination)
            .opacity(busy || !hasDestination ? 0.5 : 1)
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
        } footer: {
            VStack(alignment: .leading, spacing: 4) {
                if busy {
                    ProgressView()
                } else if let resultText {
                    Text(resultText).foregroundStyle(ConstantsAppColors.primaryText)
                } else if let outcome = state.lastOutcome {
                    Text(String(format: AlarmEscalationTexts.text("screen.lastFormat", "Last message %1$@, reached %2$d of %3$d."),
                                outcome.at.formatted(date: .abbreviated, time: .shortened), outcome.delivered, outcome.total))
                    // A destination that is still here shows its own error above.
                    if let error = outcome.error, !error.isEmpty, !showsFailure {
                        Text(error).foregroundStyle(ConstantsAppColors.urgent)
                    }
                }
                if !hasDestination {
                    Text(AlarmEscalationTexts.text("noDestination", "Choose at least one destination first.")).foregroundStyle(ConstantsAppColors.caution)
                }
                Text(AlarmEscalationTexts.text("screen.helpNote", "Help is asked for at once, whatever is set above. The app asks you to confirm first."))
            }
        }
    }

    private func actionButton(_ title: String, color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.headline)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .foregroundStyle(color)
                .frame(maxWidth: .infinity)
                .frame(minHeight: 48)
                .background(color.opacity(0.15), in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.borderless)
    }

    // MARK: The message

    private var messageSection: some View {
        Section(header: Text(AlarmEscalationTexts.text("screen.inMessage", "In the message"))) {
            LabeledContent(AlarmEscalationTexts.text("name", "Your name")) {
                TextField(AlarmEscalationTexts.text("nameNotSet", "Name not set"), text: $settings.userName)
                    .multilineTextAlignment(.trailing)
                    .autocorrectionDisabled()
            }
            Toggle(AlarmEscalationTexts.text("location", "Include the location of this iPhone"), isOn: locationBinding)
            if settings.includeLocation, locationDenied {
                Text(AlarmEscalationTexts.text("locationDenied", "Location access is off for this app. Allow it in the iPhone settings, otherwise the message has no place."))
                    .font(.footnote)
                    .foregroundStyle(ConstantsAppColors.caution)
                Button(AlarmEscalationTexts.text("openSettings", "Open the iPhone settings")) {
                    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                }
            }
        }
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

    // MARK: The rules in full

    private var explanation: some View {
        NavigationStack {
            List {
                Text(AlarmEscalationTexts.text("enabledFooter", "When a low or high alarm goes off and nobody snoozes it or opens the app for the time you set, one message goes to the destinations you chose, at most once in three hours for low alarms and once for high alarms. Glucose coming back in range ends the wait."))
                Text(AlarmEscalationTexts.text("sendWhenFooter", "The time runs from the first time the alarm went off. Snoozing the alarm, tapping its notification, opening the app or snoozing all alarms answers it; swiping the notification away does not."))
                Text(AlarmEscalationTexts.text("sendToFooter", "Telegram bots and webhooks of the Outbound API. A destination can get alarm escalations without getting the readings."))
                Text(AlarmEscalationTexts.text("actionsFooter", "The test message says it is a test. Asking for help sends the message at once, whatever the settings say."))
                Text(AlarmEscalationTexts.text("locationFooter", "Adds the address and a map link. The permission is \"while using the app\": a message sent while the app is in the background may have no fresh fix, then the last place seen with the app open is used (at most six hours old) and its time is written in the message. Only on a phone in master mode, not in follower mode."))
            }
            .navigationTitle(AlarmEscalationTexts.text("screen.explain", "How it works"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(Texts_Common.Ok) { showsExplanation = false }
                }
            }
        }
    }

    // MARK: Actions

    @MainActor private func refreshLocationStatus() {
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

/// One step of the course of an unanswered alarm.
private struct AlarmEscalationStep: View {
    let symbol: String
    let color: Color
    let title: String
    let detail: String?
    let time: String
    let isLast: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(spacing: 2) {
                Image(systemName: symbol)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(color)
                    .frame(width: 34, height: 34)
                    .background(color.opacity(0.2), in: Circle())
                if !isLast {
                    Rectangle()
                        .fill(ConstantsAppColors.tertiaryText.opacity(0.5))
                        .frame(width: 2)
                        .frame(maxHeight: .infinity)
                }
            }
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                if let detail {
                    Text(detail)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.top, 2)
            .padding(.bottom, isLast ? 0 : 16)
            Spacer(minLength: 4)
            Text(time)
                .font(.footnote)
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .padding(.top, 4)
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }
}

/// The waiting time of one alarm between a minus and a plus, in steps of five minutes.
private struct AlarmEscalationMinutes: View {
    let name: String
    @Binding var minutes: Int
    let range: ClosedRange<Int>

    var body: some View {
        HStack(spacing: 6) {
            button("minus", by: -5)
            Text(OutboundApiDestinationEditor.minutesText(minutes))
                .monospacedDigit()
                .lineLimit(1)
                .frame(minWidth: 52)
            button("plus", by: 5)
        }
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name)
        .accessibilityValue(OutboundApiDestinationEditor.minutesText(minutes))
        .accessibilityAdjustableAction { direction in
            change(by: direction == .increment ? 5 : -5)
        }
    }

    private func change(by step: Int) {
        minutes = min(max(minutes + step, range.lowerBound), range.upperBound)
    }

    private func button(_ symbol: String, by step: Int) -> some View {
        Button { change(by: step) } label: {
            Image(systemName: symbol)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(ConstantsAppColors.primaryText)
                .frame(width: 32, height: 32)
                .background(ConstantsAppColors.secondCard, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.borderless)
        .buttonRepeatBehavior(.enabled)
        .disabled(step < 0 ? minutes <= range.lowerBound : minutes >= range.upperBound)
    }
}
