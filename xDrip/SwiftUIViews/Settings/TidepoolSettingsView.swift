//
//  TidepoolSettingsView.swift
//  xdrip
//
//  Settings > Sharing and services > Tidepool: sign in with Tidepool, switch the upload on, see what was sent
//  (Tidepool.swift, docs/tidepool.md).
//

import SwiftUI

/// The row of Sharing and services that opens the Tidepool screen.
struct TidepoolSettingsProvider: SettingsNativeSectionProvider {
    static var screen: SettingsScreen {
        SettingsScreen(title: TidepoolTexts.text("title", "Tidepool"),
                       introduction: { TidepoolTexts.text("introduction", "Uploads glucose readings, BG checks, insulin and carbs to your Tidepool account. Off until you sign in.") },
                       providers: { [TidepoolSettingsProvider()] })
    }

    /// Shown on the Sharing and services row.
    static func summary() -> String? {
        let store = TidepoolStore.shared
        guard store.session != nil else { return nil }
        return store.settings.enabled ? Texts_Common.enabled : Texts_Common.disabled
    }

    func sectionTitle() -> String? { nil }

    func sectionFooter() -> String? { nil }

    func settingsRows(sectionID: Int) -> [SettingsRow] {
        [
            SettingsRow(id: "tidepool.account", title: TidepoolTexts.text("accountAndUpload", "Account and upload"), accessory: .none,
                        control: .custom(content: {
                            AnyView(NavigationLink {
                                TidepoolSettingsView()
                            } label: {
                                LabeledContent(TidepoolTexts.text("accountAndUpload", "Account and upload"),
                                               value: TidepoolSettingsProvider.summary() ?? TidepoolTexts.text("notSignedIn", "Not signed in"))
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

// MARK: - Model

@MainActor final class TidepoolSettingsModel: ObservableObject {
    @Published var settings: TidepoolSettings
    @Published var state: TidepoolState
    @Published var session: TidepoolSession?
    @Published var busy = false
    @Published var message: String?

    private let store = TidepoolStore.shared
    private let manager = TidepoolManager.shared

    init() {
        settings = TidepoolStore.shared.settings
        state = TidepoolStore.shared.state
        session = TidepoolStore.shared.session
    }

    func reload() {
        settings = store.settings
        state = store.state
        session = store.session
    }

    func update(_ change: (inout TidepoolSettings) -> Void) {
        var changed = settings
        change(&changed)
        settings = changed
        store.settings = changed
    }

    func signIn(forceLogin: Bool) async {
        busy = true
        message = nil
        do {
            try await manager.signIn(forceLogin: forceLogin)
            update { $0.enabled = true }
        } catch let failure as TidepoolFailure {
            if failure != .cancelled { message = failure.message }
        } catch {
            message = error.localizedDescription
        }
        busy = false
        reload()
    }

    func signOut() {
        manager.signOut()
        update { $0.enabled = false }
        message = nil
        reload()
    }

    func uploadNow() async {
        busy = true
        message = nil
        let result = await manager.uploadNow()
        busy = false
        switch result.outcome {
        case .uploaded:
            var text = String(format: TidepoolTexts.text("resultUploaded", "Sent %d readings and %d treatments."), result.readings, result.treatments)
            if result.rejected > 0 {
                text += " " + String(format: TidepoolTexts.text("resultRejected", "Tidepool refused %d."), result.rejected)
            }
            message = text
        case .nothingNew:
            message = TidepoolTexts.text("resultNothingNew", "Nothing new to send.")
        case .notSignedIn:
            message = TidepoolFailure.signedOut.message
        case .failed(let text):
            message = text
        }
        reload()
    }

    func sendAgain() async {
        manager.sendAgain()
        await uploadNow()
    }

    static func daysText(_ days: Int) -> String {
        days == 1 ? TidepoolTexts.text("day1", "1 day") : String(format: TidepoolTexts.text("days", "%d days"), days)
    }
}

// MARK: - Screen

struct TidepoolSettingsView: View {
    @StateObject private var model = TidepoolSettingsModel()

    var body: some View {
        Form {
            accountSection
            if model.session != nil {
                uploadSection
                statusSection
            }
            advancedSection
        }
        .navigationTitle(TidepoolTexts.text("title", "Tidepool"))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { model.reload() }
        .disabled(model.busy)
    }

    // MARK: Account

    private var accountSection: some View {
        Section {
            if let session = model.session {
                LabeledContent(TidepoolTexts.text("account", "Account"), value: session.email ?? TidepoolTexts.text("signedIn", "Signed in"))
                Button(TidepoolTexts.text("otherAccount", "Sign in with another account")) {
                    Task { await model.signIn(forceLogin: true) }
                }
                Button(TidepoolTexts.text("signOut", "Sign out"), role: .destructive) {
                    model.signOut()
                }
            } else {
                Button(TidepoolTexts.text("signIn", "Sign in with Tidepool")) {
                    Task { await model.signIn(forceLogin: false) }
                }
            }
            if model.busy {
                ProgressView()
            }
            if let message = model.message {
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text(TidepoolTexts.text("accountHeader", "Account"))
        } footer: {
            Text(TidepoolTexts.text("accountFooter", "Tidepool's own sign-in page opens, so the app never sees your e-mail or password. The sign-in is kept in the Keychain of this iPhone and is not part of backups."))
        }
    }

    // MARK: Upload

    private var uploadSection: some View {
        Section {
            Toggle(TidepoolTexts.text("uploadEnabled", "Upload to Tidepool"), isOn: Binding(
                get: { model.settings.enabled },
                set: { value in model.update { $0.enabled = value } }
            ))
            Toggle(TidepoolTexts.text("uploadTreatments", "Include insulin, carbs and BG checks"), isOn: Binding(
                get: { model.settings.uploadTreatments },
                set: { value in model.update { $0.uploadTreatments = value } }
            ))
            Picker(TidepoolTexts.text("backfill", "First upload covers"), selection: Binding(
                get: { model.settings.backfillDays },
                set: { value in model.update { $0.backfillDays = value } }
            )) {
                ForEach(TidepoolDefaults.backfillChoices, id: \.self) { days in
                    Text(TidepoolSettingsModel.daysText(days)).tag(days)
                }
            }
        } header: {
            Text(TidepoolTexts.text("uploadHeader", "Upload"))
        } footer: {
            Text(TidepoolTexts.text("uploadFooter", "Readings, BG checks, insulin and carbs are sent when the app receives a reading, at most every 15 minutes, in the foreground or during a Bluetooth background wake. iOS has no background timer, so nothing is sent while no readings arrive. Sending the same data twice does not duplicate it in Tidepool."))
        }
    }

    // MARK: Status

    private var statusSection: some View {
        Section {
            LabeledContent(TidepoolTexts.text("lastUpload", "Last upload"),
                           value: model.state.lastSuccessAt.map { $0.formatted(date: .abbreviated, time: .shortened) } ?? TidepoolTexts.text("never", "Never"))
            LabeledContent(TidepoolTexts.text("sent", "Data points sent"), value: String(model.state.uploadedCount))
            if model.state.rejectedCount > 0 {
                LabeledContent(TidepoolTexts.text("refused", "Refused by Tidepool"), value: String(model.state.rejectedCount))
                if let rejection = model.state.lastRejection {
                    Text(rejection)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            if let error = model.state.lastError {
                Text(error)
                    .font(.footnote)
                    .foregroundStyle(.red)
            }
            Button(TidepoolTexts.text("uploadNow", "Upload now")) {
                Task { await model.uploadNow() }
            }
            Button(String(format: TidepoolTexts.text("sendAgain", "Send the last %@ again"), TidepoolSettingsModel.daysText(model.settings.backfillDays))) {
                Task { await model.sendAgain() }
            }
        } header: {
            Text(TidepoolTexts.text("statusHeader", "Status"))
        } footer: {
            Text(TidepoolTexts.text("statusFooter", "A data point that Tidepool refuses is skipped and counted, the rest is sent."))
        }
    }

    // MARK: Advanced

    private var advancedSection: some View {
        Section {
            Picker(TidepoolTexts.text("server", "Server"), selection: Binding(
                get: { model.settings.environment },
                set: { value in model.update { $0.environment = value } }
            )) {
                ForEach(TidepoolEnvironment.allCases, id: \.self) { environment in
                    Text(environment.title).tag(environment)
                }
            }
            TextField(TidepoolTexts.text("clientId", "Client ID"), text: Binding(
                get: { model.settings.clientId },
                set: { value in model.update { $0.clientId = value } }
            ), prompt: Text(TidepoolDefaults.clientId))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            TextField(TidepoolTexts.text("redirect", "Redirect address"), text: Binding(
                get: { model.settings.redirectURI },
                set: { value in model.update { $0.redirectURI = value } }
            ), prompt: Text(TidepoolDefaults.redirectURI))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
        } header: {
            Text(TidepoolTexts.text("advancedHeader", "Advanced"))
        } footer: {
            Text(TidepoolTexts.text("advancedFooter", "By default the app signs in with the Tidepool client of xDrip+ (client ID xdrip). A different client ID and redirect address, or the Tidepool test server, apply to the next sign-in."))
        }
    }
}
