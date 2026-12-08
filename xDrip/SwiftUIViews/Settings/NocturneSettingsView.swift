//
//  NocturneSettingsView.swift
//  xdrip
//
//  Settings > Sharing and services > Nocturne: type the address of a Nocturne instance, approve the code it shows,
//  choose what is sent and see what was sent (Nocturne.swift, docs/nocturne.md).
//

import SwiftUI

/// The row of Sharing and services that opens the Nocturne screen.
struct NocturneSettingsProvider: SettingsNativeSectionProvider {
    static var screen: SettingsScreen {
        SettingsScreen(title: NocturneTexts.text("title", "Nocturne"),
                       introduction: { NocturneTexts.text("introduction", "Uploads glucose readings, insulin, carbs and BG checks to a Nocturne server (the new .NET Nightscout). Off until you sign in.") },
                       providers: { [NocturneSettingsProvider()] })
    }

    /// Shown on the Sharing and services row.
    static func summary() -> String? {
        let store = NocturneStore.shared
        guard store.session != nil else { return nil }
        return store.settings.enabled ? Texts_Common.enabled : Texts_Common.disabled
    }

    func sectionTitle() -> String? { nil }

    func sectionFooter() -> String? { nil }

    func settingsRows(sectionID: Int) -> [SettingsRow] {
        [
            SettingsRow(id: "nocturne.account", title: NocturneTexts.text("accountAndUpload", "Account and upload"), accessory: .none,
                        control: .custom(content: {
                            AnyView(NavigationLink {
                                NocturneSettingsView()
                            } label: {
                                LabeledContent(NocturneTexts.text("accountAndUpload", "Account and upload"),
                                               value: NocturneSettingsProvider.summary() ?? NocturneTexts.text("notSignedIn", "Not signed in"))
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

@MainActor final class NocturneSettingsModel: ObservableObject {
    @Published var settings: NocturneSettings
    @Published var state: NocturneState
    @Published var session: NocturneSession?
    /// What the person typed in the address field.
    @Published var instanceText: String
    /// An upload run is going on.
    @Published var busy = false
    /// The sign-in is waiting for the person to approve the code on Nocturne's page.
    @Published var signingIn = false
    @Published var authorization: NocturneDeviceAuthorization?
    @Published var message: String?

    private let store = NocturneStore.shared
    private let manager = NocturneManager.shared
    private var signInTask: Task<Void, Never>?

    init() {
        let current = NocturneStore.shared.settings
        settings = current
        state = NocturneStore.shared.state
        session = NocturneStore.shared.session
        instanceText = current.instanceURL
    }

    func reload() {
        settings = store.settings
        state = store.state
        session = store.session
    }

    func update(_ change: (inout NocturneSettings) -> Void) {
        var changed = settings
        change(&changed)
        settings = changed
        store.settings = changed
    }

    /// Starts the sign-in. The code to approve shows on the screen, and the page of the instance opens.
    func signIn() {
        guard !signingIn else { return }
        signingIn = true
        message = nil
        authorization = nil
        let typed = instanceText
        signInTask = Task { [weak self] in
            guard let self = self else { return }
            do {
                try await self.manager.signIn(instance: typed) { authorization in
                    self.authorization = authorization
                    if let url = authorization.approvalURL { UIApplication.shared.open(url) }
                }
                self.update { $0.enabled = true }
                self.instanceText = self.store.settings.instanceURL
            } catch let failure as NocturneFailure {
                if failure != .cancelled { self.message = failure.message }
            } catch {
                self.message = error.localizedDescription
            }
            self.signingIn = false
            self.authorization = nil
            self.signInTask = nil
            self.reload()
        }
    }

    func cancelSignIn() {
        signInTask?.cancel()
    }

    func openApprovalPage() {
        if let url = authorization?.approvalURL { UIApplication.shared.open(url) }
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
            var parts: [String] = []
            if result.readings > 0 { parts.append(String(format: NocturneTexts.text("resultReadings", "%d readings"), result.readings)) }
            if result.calibrations > 0 { parts.append(String(format: NocturneTexts.text("resultCalibrations", "%d calibrations"), result.calibrations)) }
            if result.treatments > 0 { parts.append(String(format: NocturneTexts.text("resultTreatments", "%d treatments"), result.treatments)) }
            if result.deleted > 0 { parts.append(String(format: NocturneTexts.text("resultDeleted", "%d deleted"), result.deleted)) }
            if result.statusSent > 0 { parts.append(NocturneTexts.text("resultStatus", "phone status")) }
            var text = String(format: NocturneTexts.text("resultUploaded", "Sent: %@."), parts.joined(separator: ", "))
            if result.rejected > 0 {
                text += " " + String(format: NocturneTexts.text("resultRejected", "Nocturne refused %d."), result.rejected)
            }
            message = text
        case .nothingNew:
            message = NocturneTexts.text("resultNothingNew", "Nothing new to send.")
        case .notSignedIn:
            message = NocturneFailure.notSignedIn.message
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
        days == 1 ? NocturneTexts.text("day1", "1 day") : String(format: NocturneTexts.text("days", "%d days"), days)
    }
}

// MARK: - Screen

struct NocturneSettingsView: View {
    @StateObject private var model = NocturneSettingsModel()

    var body: some View {
        Form {
            accountSection
            if model.session != nil {
                uploadSection
                    .disabled(model.busy)
                statusSection
                    .disabled(model.busy)
            }
        }
        .navigationTitle(NocturneTexts.text("title", "Nocturne"))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { model.reload() }
    }

    // MARK: Account

    private var accountSection: some View {
        Section {
            if let session = model.session {
                LabeledContent(NocturneTexts.text("instance", "Server"), value: session.instanceURL)
                Button(NocturneTexts.text("signOut", "Sign out"), role: .destructive) {
                    model.signOut()
                }
            } else if let authorization = model.authorization {
                VStack(alignment: .leading, spacing: 8) {
                    Text(NocturneTexts.text("codeHeader", "Enter this code on the Nocturne page"))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Text(authorization.userCode)
                        .font(.system(.title, design: .monospaced).weight(.semibold))
                        .textSelection(.enabled)
                }
                Button(NocturneTexts.text("openPage", "Open the Nocturne page")) {
                    model.openApprovalPage()
                }
                HStack {
                    ProgressView()
                    Text(NocturneTexts.text("waiting", "Waiting for your approval"))
                        .foregroundStyle(.secondary)
                }
                Button(NocturneTexts.text("cancel", "Cancel"), role: .cancel) {
                    model.cancelSignIn()
                }
            } else {
                TextField(NocturneTexts.text("address", "Server address"), text: $model.instanceText,
                          prompt: Text(verbatim: "https://nocturne.example.com"))
                    .keyboardType(.URL)
                    .textContentType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .disabled(model.signingIn)
                Button(NocturneTexts.text("signIn", "Sign in")) {
                    model.signIn()
                }
                .disabled(model.signingIn || model.instanceText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                if model.signingIn {
                    ProgressView()
                }
            }
            if let message = model.message {
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text(NocturneTexts.text("accountHeader", "Account"))
        } footer: {
            Text(NocturneTexts.text("accountFooter", "Nocturne shows a short code. You approve it on the Nocturne page, signed in there, so the app never sees your password. The sign-in is kept in the Keychain of this iPhone and is not part of backups."))
        }
    }

    // MARK: Upload

    private var uploadSection: some View {
        Section {
            Toggle(NocturneTexts.text("uploadEnabled", "Upload to Nocturne"), isOn: Binding(
                get: { model.settings.enabled },
                set: { value in model.update { $0.enabled = value } }
            ))
            Toggle(NocturneTexts.text("uploadReadings", "Glucose readings"), isOn: Binding(
                get: { model.settings.uploadReadings },
                set: { value in model.update { $0.uploadReadings = value } }
            ))
            Toggle(NocturneTexts.text("uploadTreatments", "Insulin, carbs, notes and sensor events"), isOn: Binding(
                get: { model.settings.uploadTreatments },
                set: { value in model.update { $0.uploadTreatments = value } }
            ))
            Toggle(NocturneTexts.text("uploadBgChecks", "BG checks"), isOn: Binding(
                get: { model.settings.uploadBgChecks },
                set: { value in model.update { $0.uploadBgChecks = value } }
            ))
            Toggle(NocturneTexts.text("uploadCalibrations", "Calibrations"), isOn: Binding(
                get: { model.settings.uploadCalibrations },
                set: { value in model.update { $0.uploadCalibrations = value } }
            ))
            Toggle(NocturneTexts.text("uploadPhoneStatus", "Phone status"), isOn: Binding(
                get: { model.settings.uploadPhoneStatus },
                set: { value in model.update { $0.uploadPhoneStatus = value } }
            ))
            Picker(NocturneTexts.text("backfill", "First upload covers"), selection: Binding(
                get: { model.settings.backfillDays },
                set: { value in model.update { $0.backfillDays = value } }
            )) {
                ForEach(NocturneDefaults.backfillChoices, id: \.self) { days in
                    Text(NocturneSettingsModel.daysText(days)).tag(days)
                }
            }
        } header: {
            Text(NocturneTexts.text("uploadHeader", "Upload"))
        } footer: {
            Text(NocturneTexts.text("uploadFooter", "Data is sent when the app receives a reading, at most once a minute, in the foreground or during a Bluetooth background wake. iOS has no background timer, so nothing is sent while no readings arrive. Sending the same data twice does not duplicate it in Nocturne. Treatments that came from Nocturne or Nightscout are never sent back. Calibrations and phone status are off by default."))
        }
    }

    // MARK: Status

    private var statusSection: some View {
        Section {
            LabeledContent(NocturneTexts.text("lastUpload", "Last upload"),
                           value: model.state.lastSuccessAt.map { $0.formatted(date: .abbreviated, time: .shortened) } ?? NocturneTexts.text("never", "Never"))
            LabeledContent(NocturneTexts.text("sent", "Records sent"), value: String(model.state.uploadedCount))
            if model.state.deletedCount > 0 {
                LabeledContent(NocturneTexts.text("deleted", "Records deleted"), value: String(model.state.deletedCount))
            }
            if model.state.rejectedCount > 0 {
                LabeledContent(NocturneTexts.text("refused", "Refused by Nocturne"), value: String(model.state.rejectedCount))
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
            if model.busy {
                ProgressView()
            }
            if let message = model.message {
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Button(NocturneTexts.text("uploadNow", "Upload now")) {
                Task { await model.uploadNow() }
            }
            Button(String(format: NocturneTexts.text("sendAgain", "Send the last %@ again"), NocturneSettingsModel.daysText(model.settings.backfillDays))) {
                Task { await model.sendAgain() }
            }
        } header: {
            Text(NocturneTexts.text("statusHeader", "Status"))
        } footer: {
            Text(NocturneTexts.text("statusFooter", "A record that Nocturne refuses is skipped and counted, the rest is sent."))
        }
    }
}
