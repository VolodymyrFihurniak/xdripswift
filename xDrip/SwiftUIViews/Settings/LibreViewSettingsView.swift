//
//  LibreViewSettingsView.swift
//  xdrip
//
//  Settings > Sharing and services > LibreView: the sign-in, the switch and what was last sent
//  (LibreViewManager.swift, docs/libreview-upload.md).
//

import Combine
import SwiftUI

/// The row of Sharing and services that opens the LibreView screen.
struct LibreViewSettingsProvider: SettingsNativeSectionProvider {
    static var screen: SettingsScreen {
        SettingsScreen(title: LibreViewTexts.text("title", "LibreView"),
                       introduction: { LibreViewTexts.text("introduction", "Sends the readings of a Libre 2 or Libre 3 sensor to your LibreView account, so people you invited in LibreLinkUp see them. Off until you switch it on.") },
                       providers: { [LibreViewSettingsProvider()] })
    }

    /// Shown on the Sharing and services row. Reads the stores themselves, which any thread may do.
    static func summary() -> String? {
        guard LibreViewKeychainSecretStore().load() != nil else { return nil }
        return LibreViewDefaultsStateStore().load().enabledSince != nil ? Texts_Common.enabled : Texts_Common.disabled
    }

    func sectionTitle() -> String? { nil }

    func sectionFooter() -> String? { nil }

    func settingsRows(sectionID: Int) -> [SettingsRow] {
        [
            SettingsRow(id: "libreView.account", title: LibreViewTexts.text("accountAndUpload", "Account and upload"), accessory: .none,
                        control: .custom(content: {
                            AnyView(NavigationLink {
                                LibreViewSettingsView()
                            } label: {
                                LabeledContent(LibreViewTexts.text("accountAndUpload", "Account and upload"),
                                               value: LibreViewSettingsProvider.summary() ?? LibreViewTexts.text("notSignedIn", "Not signed in"))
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

@MainActor final class LibreViewSettingsModel: ObservableObject {
    @Published var state = LibreViewState()
    @Published var email: String?
    @Published var country: LibreViewCountry?
    @Published var newEmail = ""
    @Published var newPassword = ""
    @Published var message: String?

    private let manager = LibreViewManager.shared

    func reload() {
        state = manager.state
        email = manager.email
        country = manager.country
    }

    func signIn() {
        do {
            try manager.signIn(email: newEmail, password: newPassword)
            newPassword = ""
            message = nil
        } catch {
            message = error.localizedDescription
        }
        reload()
    }

    func signOut() {
        manager.signOut()
        newEmail = ""
        newPassword = ""
        message = nil
        reload()
    }

    func setEnabled(_ enabled: Bool) {
        manager.setEnabled(enabled)
        reload()
    }

    func setCountry(_ value: LibreViewCountry?) {
        manager.country = value
        reload()
    }

    func retry() {
        manager.retry()
        reload()
    }
}

// MARK: - Screen

struct LibreViewSettingsView: View {
    @StateObject private var model = LibreViewSettingsModel()
    @State private var confirmsUpload = false
    private let refresh = Timer.publish(every: 5, on: .main, in: .common).autoconnect()

    var body: some View {
        Form {
            uploadSection
            accountSection
            serverSection
            if model.state.enabledSince != nil {
                statusSection
            }
        }
        .navigationTitle(LibreViewTexts.text("title", "LibreView"))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { model.reload() }
        .onReceive(refresh) { _ in model.reload() }
        .alert(LibreViewTexts.text("confirmTitle", "Upload to LibreView?"), isPresented: $confirmsUpload) {
            Button(LibreViewTexts.text("confirmUpload", "Upload")) { model.setEnabled(true) }
            Button(Texts_Common.Cancel, role: .cancel) {}
        } message: {
            Text(LibreViewTexts.text("confirmMessage", "Readings of your Libre 2 or 3 sensor go to your LibreView account from now on. LibreView may move the account to this app, which signs Abbott's app out of it. Don't send the same readings from two apps. This app cannot delete what it has sent."))
        }
    }

    private var uploadSection: some View {
        Section {
            Toggle(LibreViewTexts.text("uploadEnabled", "Upload to LibreView"), isOn: Binding(
                get: { model.state.enabledSince != nil },
                set: { value in
                    if value { confirmsUpload = true } else { model.setEnabled(false) }
                }
            ))
            .disabled(model.email == nil)
        } footer: {
            Text(LibreViewTexts.text("uploadFooter", "Unofficial: Abbott can block it at any time."))
        }
    }

    private var accountSection: some View {
        Section {
            if let email = model.email {
                LabeledContent(LibreViewTexts.text("account", "Account"), value: email)
                Button(LibreViewTexts.text("signOut", "Sign out"), role: .destructive) { model.signOut() }
            } else {
                TextField(LibreViewTexts.text("email", "E-mail"), text: $model.newEmail)
                    .keyboardType(.emailAddress)
                    .textContentType(.username)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                SecureField(LibreViewTexts.text("password", "Password"), text: $model.newPassword)
                    .textContentType(.password)
                Button(LibreViewTexts.text("save", "Save sign-in")) { model.signIn() }
                    .disabled(model.newEmail.isEmpty || model.newPassword.isEmpty)
            }
            if let message = model.message {
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(.red)
            }
        } header: {
            Text(LibreViewTexts.text("accountHeader", "LibreView account"))
        } footer: {
            Text(LibreViewTexts.text("accountFooter", "Kept in this iPhone's Keychain, not in backups."))
        }
    }

    private var serverSection: some View {
        Section {
            Picker(LibreViewTexts.text("region", "Libre 2 server region"), selection: Binding(
                get: { model.country },
                set: { model.setCountry($0) }
            )) {
                Text(LibreViewTexts.text("regionAutomatic", "Automatic")).tag(LibreViewCountry?.none)
                ForEach(LibreViewCountry.allCases, id: \.self) { country in
                    Text(country.rawValue).tag(LibreViewCountry?.some(country))
                }
            }
        }
    }

    private var statusSection: some View {
        Section {
            LabeledContent(LibreViewTexts.text("lastUpload", "Last upload"),
                           value: model.state.lastSuccess.map { $0.formatted(date: .abbreviated, time: .shortened) }
                               ?? LibreViewTexts.text("never", "Never"))
            if let error = model.state.lastError {
                Text(error.message)
                    .font(.footnote)
                    .foregroundStyle(.red)
                Button(LibreViewTexts.text("tryAgain", "Try again at the next reading")) { model.retry() }
            }
            if let locked = model.state.lockedUntil, locked > Date() {
                LabeledContent(LibreViewTexts.text("lockedUntil", "Waiting until"),
                               value: locked.formatted(date: .omitted, time: .shortened))
            }
        } header: {
            Text(LibreViewTexts.text("statusHeader", "Status"))
        }
    }
}
