//
//  SettingsView.swift
//  xdrip
//
//  Created by Paul Plant on 22/6/26.
//  Copyright © 2026 Johan Degraeve. All rights reserved.
//

import SwiftUI
import UIKit
import MessageUI

// This file is the starting point for the Settings screen.
//
// The important idea is that the Settings menu is now built from small section
// providers. SettingsRootGroup defines the rows of the short root and their order;
// each row opens a screen with the SettingsRootSection cases of that group, and each
// case creates the view model that owns that section. The view model then exposes its
// SwiftUI rows through settingsRows(sectionID:), which should be near the top of the
// view model file so the row order, row ids and visibility rules are easy to inspect.
//
// Stable Settings logic remains in the existing view models. Row titles, detail
// text, enabled state and tap actions can come from the indexed
// settingsRowText, detailedText, isEnabled and onRowSelect functions. The
// nativeSettingsRow helper adapts that logic into a SettingsRow.
//
// For new or changed sections, start by editing settingsRows(sectionID:) in the
// relevant view model. Use nativeSettingsRow(...) when the existing row logic
// should be reused. Use a full SettingsRow(...) when a row is easier to describe
// directly, for example when it needs custom visibility,
// indicators, colours, a toggle, a text-entry action or a child Settings screen.
//
// Grouped child screens should be opened with SettingsScreen and the
// .settingsScreen row action. A grouped screen is just a title plus one or more
// existing section providers, so sections like Nightscout, HealthKit or Dexcom
// Share can be moved under a future "Services" menu without moving their actual
// logic out of their current view models.
//
// SettingsSharedUtilities.swift contains the shared row model, rendering code and
// native navigation destinations used throughout the Settings flow.

// MARK: - Navigation

/// Owns the Settings navigation path and the system sheets requested by settings actions.
struct SettingsNavigationView: View {
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var router: SettingsRouter
    @StateObject private var presenter: SettingsActionPresenter
    @StateObject private var listModel: SettingsListModel

    private let coreDataManager: CoreDataManager
    private let soundPlayer: SoundPlayer
    private let incomingBackupRequest: IncomingBackupRequest?
    private let consumeIncomingBackup: (UUID) -> Void

    init(
        coreDataManager: CoreDataManager,
        soundPlayer: SoundPlayer,
        selectedFollowerActions: SelectedFollowerActions,
        dexcomShareUploadActions: DexcomShareUploadActions,
        incomingBackupRequest: IncomingBackupRequest?,
        consumeIncomingBackup: @escaping (UUID) -> Void
    ) {
        let router = SettingsRouter()
        let presenter = SettingsActionPresenter(router: router)
        let sections = SettingsListFactory.makeRootSections(
            coreDataManager: coreDataManager,
            selectedFollowerActions: selectedFollowerActions,
            dexcomShareUploadActions: dexcomShareUploadActions
        )

        self.coreDataManager = coreDataManager
        self.soundPlayer = soundPlayer
        self.incomingBackupRequest = incomingBackupRequest
        self.consumeIncomingBackup = consumeIncomingBackup
        _router = StateObject(wrappedValue: router)
        _presenter = StateObject(wrappedValue: presenter)
        _listModel = StateObject(wrappedValue: SettingsListModel(sections: sections))
    }

    var body: some View {
        navigationContent
        .environment(\.settingsNavigationActions, navigationActions)
        .sheet(isPresented: $router.showsTraceEmail, onDismiss: presenter.cancelTraceEmailPreparation) {
            SettingsTraceMailView(isPresented: $router.showsTraceEmail, attachments: presenter.traceEmailAttachments) {
                presenter.showMessage(title: Texts_Common.warning, message: Texts_SettingsView.failedToSendEmail)
            }
        }
        .sheet(item: $presenter.traceShare, onDismiss: presenter.clearTraceShare) { share in
            SettingsTraceShareView(files: share.files)
        }
        .tint(ConstantsAppColors.navigationTint)
        .onAppear {
            UserDefaults.standard.showDeveloperSettings = false
            listModel.reload(.all)
            // A group screen stays pushed across tab switches and has to hide the advanced rows too.
            presenter.objectWillChange.send()
            openIncomingBackupIfNeeded()
        }
        .onChange(of: incomingBackupRequest?.id) { _ in
            openIncomingBackupIfNeeded()
        }
        .onDisappear { presenter.cancelTraceEmailPreparation() }
        .onChange(of: scenePhase) { phase in
            if phase == .background { presenter.cancelTraceEmailPreparation() }
        }
        .onChange(of: router.path) { path in
            presenter.traceReportNavigationChanged()
            if path.isEmpty {
                listModel.reload(.all)
            }
        }
    }

    @ViewBuilder private var navigationContent: some View {
        if UIDevice.current.userInterfaceIdiom == .pad {
            NavigationSplitView {
                SettingsIPadSidebarView(listModel: listModel, presenter: presenter)
                    .navigationSplitViewColumnWidth(min: 300, ideal: 350, max: 430)
            } detail: {
                NavigationStack(path: $router.path) {
                    SettingsIPadPlaceholderView()
                        .navigationDestination(for: SettingsRoute.self, destination: destination)
                }
            }
            .navigationSplitViewStyle(.balanced)
        } else {
            NavigationStack(path: $router.path) {
                SettingsView(listModel: listModel, presenter: presenter)
                    .navigationDestination(for: SettingsRoute.self, destination: destination)
            }
        }
    }

    /// Replaces any existing Settings path with the restore screen requested by iOS.
    private func openIncomingBackupIfNeeded() {
        guard let incomingBackupRequest else { return }

        router.path = [SettingsRoute(.incomingBackup(incomingBackupRequest))]
    }

    private var navigationActions: SettingsNavigationActions {
        SettingsNavigationActions { title, content in
            router.show(.custom(title: title, content: content))
        }
    }

    @ViewBuilder private func destination(for route: SettingsRoute) -> some View {
        switch route.destination {
        case let .settingsScreen(settingsScreen):
            // A replaced path (an iPad sidebar row, a search result) must not reuse the old screen's models.
            SettingsScreenDestinationView(settingsScreen: settingsScreen, presenter: presenter)
                .id(route.id)

        case let .textEntry(textEntry):
            SettingsTextEntryView(textEntry: textEntry, close: router.closeCurrentView)

        case let .selectionList(selectionList):
            SettingsSelectionListView(selectionList: selectionList, close: router.closeCurrentView)

        case let .datePicker(datePicker):
            SettingsDatePickerView(datePicker: datePicker, close: router.closeCurrentView)

        case .alertTypes:
            NativeAlertTypesSettingsView(coreDataManager: coreDataManager, router: router)
                .onlineHelp(.alertsAndNotifications)

        case let .alertTypeEditor(alertType, listViewModel):
            AlertTypeEditorView(
                alertType: alertType,
                coreDataManager: coreDataManager,
                close: {
                    router.closeCurrentView()
                    listViewModel.reload()
                }
            )

        case .alerts:
            NativeAlertsSettingsView(coreDataManager: coreDataManager, router: router)
                .onlineHelp(.alertsAndNotifications)

        case let .alertEditor(mode, listViewModel):
            AlertEntryEditorView(
                mode: mode,
                coreDataManager: coreDataManager,
                close: {
                    router.closeCurrentView()
                    listViewModel.reload()
                },
                openNewAlert: { newMode in
                    router.show(.alertEditor(newMode, listViewModel))
                }
            )

        case .m5Stack:
            SettingsScreenDestinationView(
                settingsScreen: SettingsScreen(title: Texts_SettingsView.m5StackSettingsViewScreenTitle, onlineHelpTopic: .m5Stack) { presenter in
                    SettingsListFactory.makeM5StackSections(presenter: presenter)
                },
                presenter: presenter
            )

        case let .timeSchedule(timeSchedule):
            TimeScheduleView(timeSchedule: timeSchedule)


        case let .dataManagement(flow):
            DataManagementView(coreDataManager: coreDataManager, flow: flow)
                .navigationTitle(flow.navigationTitle)
                .navigationBarTitleDisplayMode(.large)
                .onlineHelp(.dataManagement)

        case .troubleshootingLog:
            ActivityDigestView(coreDataManager: coreDataManager)

        case let .incomingBackup(request):
            DataManagementView(
                coreDataManager: coreDataManager,
                flow: .restore,
                initialBackupURL: request.url,
                initialBackupDidOpen: { consumeIncomingBackup(request.id) }
            )
                .navigationTitle(DataManagementFlow.restore.navigationTitle)
                .navigationBarTitleDisplayMode(.large)
                .onlineHelp(.dataManagement)

        case let .custom(title, content):
            content(router.closeCurrentView)
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
        }
    }
}

/// Calm detail placeholder shown before an iPad Settings category is selected.
private struct SettingsIPadPlaceholderView: View {
    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "gearshape.2")
                .font(.system(size: 44, weight: .light))
                .foregroundStyle(Color(.colorTertiary))

            Text(Texts_SettingsView.screenTitle)
                .font(.title2.weight(.semibold))
                .foregroundStyle(Color(.colorPrimary))

            Text(Texts_SettingsView.selectCategory)
                .font(.body)
                .foregroundStyle(Color(.colorSecondary))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(ConstantsUI.listBackGroundColor.ignoresSafeArea())
        .accessibilityElement(children: .combine)
    }
}

/// Adds iPad navigation chrome around the unchanged Settings list. Row construction and styling
/// remain shared with iPhone so the split view cannot introduce platform-specific value colors.
private struct SettingsIPadSidebarView: View {
    @ObservedObject var listModel: SettingsListModel
    @ObservedObject var presenter: SettingsActionPresenter

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Text(Texts_SettingsView.screenTitle)
                    .font(.largeTitle.weight(.bold))
                    .foregroundStyle(Color(.colorPrimary))

                Spacer()

                OnlineHelpButton(topic: .settings)
                    .font(.title3)
                    .frame(width: 44, height: 44)
                    .buttonStyle(.plain)
                    .foregroundStyle(ConstantsAppColors.toolbarAction)
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 4)

            SettingsView(listModel: listModel, presenter: presenter)
                .frame(maxWidth: 780)
                .frame(maxWidth: .infinity)
        }
        .background(SettingsRootPalette.background.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
    }

}

/// Creates a fresh list model for one grouped child Settings screen.
struct SettingsScreenDestinationView: View {
    @StateObject private var listModel: SettingsListModel
    @ObservedObject private var presenter: SettingsActionPresenter
    private let introduction: (() -> String)?
    private let title: String
    private let onlineHelpTopic: OnlineHelpTopic?
    private let toolbarActions: @MainActor () -> [SettingsToolbarAction]
    private let searchPrompt: String?

    init(settingsScreen: SettingsScreen, presenter: SettingsActionPresenter) {
        self.presenter = presenter
        self.introduction = settingsScreen.introduction
        self.title = settingsScreen.title
        self.onlineHelpTopic = settingsScreen.onlineHelpTopic
        self.toolbarActions = settingsScreen.toolbarActions
        self.searchPrompt = settingsScreen.searchPrompt
        _listModel = StateObject(wrappedValue: SettingsListModel(
            sections: settingsScreen.makeSections(presenter)
        ))
    }

    var body: some View {
        SettingsListView(
            listModel: listModel,
            presenter: presenter,
            title: title,
            titleDisplayMode: .large,
            showsSectionHeaders: true,
            introduction: introduction
        )
        .modifier(SettingsScreenSearch(prompt: searchPrompt, title: title, listModel: listModel, presenter: presenter))
        .onAppear {
            listModel.reload(.all)
        }
        .toolbar {
            ToolbarItemGroup(placement: .navigationBarTrailing) {
                if let onlineHelpTopic {
                    OnlineHelpButton(topic: onlineHelpTopic)
                }

                ForEach(toolbarActions()) { action in
                    Button(action: action.action) {
                        Image(systemName: action.symbolName)
                    }
                    .tint(action.tint)
                    .disabled(!action.isEnabled())
                    .accessibilityLabel(action.title)
                }
            }
        }
    }
}

/// A search field over one screen and the screens it opens, for a screen that asks for it.
private struct SettingsScreenSearch: ViewModifier {
    let prompt: String?
    let title: String
    let listModel: SettingsListModel
    let presenter: SettingsActionPresenter
    @State private var query = ""
    @State private var index: [SettingsSearchEntry] = []

    func body(content: Content) -> some View {
        if let prompt {
            ZStack {
                if SettingsSearchIndex.words(query).isEmpty {
                    content
                } else {
                    SettingsSearchResultsView(title: title, results: SettingsSearchIndex.matches(index, query: query)) { entry in
                        query = ""
                        presenter.push(settingsScreens: entry.screens)
                    }
                }
            }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: prompt)
            .onChange(of: query) { old, new in
                // Built when a search begins, so it reflects the settings as they are now.
                guard SettingsSearchIndex.words(old).isEmpty, !SettingsSearchIndex.words(new).isEmpty else { return }
                index = SettingsSearchIndex.build(sections: listModel.sections, presenter: presenter)
            }
        } else {
            content
        }
    }
}

// MARK: - Native Destinations

/// Bridges the existing alert-type manager into its native SwiftUI destination.
private struct NativeAlertTypesSettingsView: View {
    @StateObject private var viewModel: AlertTypesSettingsViewModel
    @ObservedObject private var router: SettingsRouter

    init(coreDataManager: CoreDataManager, router: SettingsRouter) {
        self.router = router
        _viewModel = StateObject(wrappedValue: AlertTypesSettingsViewModel(coreDataManager: coreDataManager))
    }

    var body: some View {
        AlertTypesSettingsView(viewModel: viewModel) { alertType in
            router.show(.alertTypeEditor(alertType, viewModel))
        }
        .onAppear(perform: viewModel.reload)
    }
}

/// Bridges the existing alert manager into its native SwiftUI destination.
private struct NativeAlertsSettingsView: View {
    @StateObject private var viewModel: AlertsSettingsViewModel
    @ObservedObject private var router: SettingsRouter

    init(coreDataManager: CoreDataManager, router: SettingsRouter) {
        self.router = router
        _viewModel = StateObject(wrappedValue: AlertsSettingsViewModel(coreDataManager: coreDataManager))
    }

    var body: some View {
        AlertsSettingsView(viewModel: viewModel, openAlertEntry: { request in
            router.show(.alertEditor(.edit(
                alertEntry: request.alertEntry,
                minimumStart: request.minimumStart,
                maximumStart: request.maximumStart
            ), viewModel))
        }, openAlertTypes: { router.show(.alertTypes) })
        .onAppear(perform: viewModel.reload)
    }
}

// MARK: - System Presentation

/// Presents the report files in the system share sheet.
struct SettingsTraceShareView: UIViewControllerRepresentable {
    let files: [URL]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: files, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

/// Presents the mail composer with the report files attached.
private struct SettingsTraceMailView: UIViewControllerRepresentable {
    @Binding var isPresented: Bool
    let attachments: [SettingsReportAttachment]
    let onFailure: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(isPresented: $isPresented, onFailure: onFailure)
    }

    func makeUIViewController(context: Context) -> MFMailComposeViewController {
        let mailViewController = MFMailComposeViewController()
        mailViewController.mailComposeDelegate = context.coordinator
        mailViewController.setToRecipients([ConstantsTrace.traceFileDestinationAddress])
        mailViewController.setMessageBody(Texts_SettingsView.emailbodyText, isHTML: true)

        for file in attachments {
            mailViewController.addAttachmentData(file.data, mimeType: file.mimeType, fileName: file.name)
        }

        return mailViewController
    }

    func updateUIViewController(_ uiViewController: MFMailComposeViewController, context: Context) {}

    final class Coordinator: NSObject, MFMailComposeViewControllerDelegate {
        @Binding private var isPresented: Bool
        private let onFailure: () -> Void

        init(isPresented: Binding<Bool>, onFailure: @escaping () -> Void) {
            _isPresented = isPresented
            self.onFailure = onFailure
        }

        func mailComposeController(
            _ controller: MFMailComposeViewController,
            didFinishWith result: MFMailComposeResult,
            error: Error?
        ) {
            isPresented = false

            if result == .failed || error != nil {
                onFailure()
            }
        }
    }
}

// MARK: - Root Settings View

/// Displays the root Settings cards supplied by `SettingsListModel`, with a search field that
/// finds rows on every screen reachable from here (JugglucoNG settings search).
struct SettingsView: View {
    @ObservedObject var listModel: SettingsListModel
    @ObservedObject var presenter: SettingsActionPresenter
    @State private var query = ""
    @State private var searchIndex: [SettingsSearchEntry]?

    var body: some View {
        Group {
            if SettingsSearchIndex.words(query).isEmpty {
                SettingsRootView(listModel: listModel, presenter: presenter)
            } else {
                SettingsSearchResultsView(results: SettingsSearchIndex.matches(searchIndex ?? [], query: query)) { entry in
                    query = ""
                    if !entry.screens.isEmpty { presenter.show(settingsScreens: entry.screens) }
                }
            }
        }
        // Always shown: the root fits one screen, so the field has nothing to scroll away from.
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: Texts_SettingsView.searchPrompt)
        .onChange(of: query) { _, newValue in
            // Built once per search, so it reflects the settings as they are now.
            if SettingsSearchIndex.words(newValue).isEmpty {
                searchIndex = nil
            } else if searchIndex == nil {
                searchIndex = SettingsSearchIndex.build(sections: listModel.sections, presenter: presenter)
            }
        }
        // The only help button of the root, shown over the search results too. The iPad sidebar
        // hides the navigation bar and draws its own.
        .onlineHelp(.settings)
    }
}

/// One row reachable from the Settings root.
struct SettingsSearchEntry: Identifiable {
    let id: String
    let title: String
    /// Screen and section titles from the root to the row.
    let location: [String]
    /// Screens to push, root first: the screen that shows the row, or for a row that opens a
    /// screen, that screen itself. Empty for a row on the root list.
    let screens: [SettingsScreen]
}

/// Walks the Settings tree through rows that open a child screen, as far as `maximumDepth`.
@MainActor
enum SettingsSearchIndex {
    /// One more than the screens need, because every root row opens a group screen first.
    static let maximumDepth = 5
    nonisolated static let maximumResults = 60

    static func build(sections: [SettingsSectionModel], presenter: SettingsActionPresenter) -> [SettingsSearchEntry] {
        var entries: [SettingsSearchEntry] = []
        walk(sections: sections, location: [], screens: [], depth: 0, presenter: presenter, into: &entries)
        return entries
    }

    private static func walk(sections: [SettingsSectionModel], location: [String], screens: [SettingsScreen], depth: Int,
                             presenter: SettingsActionPresenter, into entries: inout [SettingsSearchEntry]) {
        for model in sections {
            let section = model.section()
            let place = location + [section.title].compactMap { $0 }.filter { !$0.isEmpty }
            // A tile opens a screen just as a row does.
            let rows = section.rows.filter { $0.isVisible && $0.isSearchable }.flatMap { row -> [SettingsRow] in
                guard case let .tiles(tiles)? = row.control else { return [row] }
                return tiles().map { SettingsRow(id: $0.id, title: $0.title, isEnabled: $0.isEnabled, action: $0.action) }
            }
            for row in rows {
                for term in row.searchTerms {
                    entries.append(SettingsSearchEntry(id: String(entries.count) + "|" + (location + [row.id, term]).joined(separator: "/"),
                                                       title: term, location: place, screens: screens))
                }
                guard !row.title.isEmpty else { continue }
                // Unique even when one section is shown on two screens.
                let id = String(entries.count) + "|" + (location + [row.id]).joined(separator: "/")
                if case let .settingsScreen(makeScreen) = row.action {
                    let screen = makeScreen()
                    entries.append(SettingsSearchEntry(id: id, title: row.title, location: place, screens: screens + [screen]))
                    if depth < maximumDepth {
                        // A root row is found under its own name, not under its screen's shorter title.
                        let name = depth == 0 ? row.title : screen.title
                        walk(sections: screen.makeSections(presenter), location: location + [name], screens: screens + [screen],
                             depth: depth + 1, presenter: presenter, into: &entries)
                    }
                } else {
                    entries.append(SettingsSearchEntry(id: id, title: row.title, location: place, screens: screens))
                }
            }
        }
    }

    /// Lowercased words without diacritics.
    nonisolated static func words(_ text: String) -> [String] {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: .current)
            .split(whereSeparator: { $0.isWhitespace || $0.isPunctuation }).map(String.init)
    }

    /// Entries whose title, or title and location together, hold every word of the query: titles
    /// that start with the query first, then other title matches, then location matches.
    nonisolated static func matches(_ entries: [SettingsSearchEntry], query: String) -> [SettingsSearchEntry] {
        let queryWords = words(query)
        guard !queryWords.isEmpty else { return [] }
        let phrase = queryWords.joined(separator: " ")
        var seen = Set<String>()
        let ranked: [(rank: Int, index: Int, entry: SettingsSearchEntry)] = entries.enumerated().compactMap { index, entry in
            let title = words(entry.title).joined(separator: " ")
            let everything = title + " " + entry.location.flatMap(words).joined(separator: " ")
            let rank: Int
            if title.hasPrefix(phrase) { rank = 0 }
            else if queryWords.allSatisfy({ title.contains($0) }) { rank = 1 }
            else if queryWords.allSatisfy({ everything.contains($0) }) { rank = 2 }
            else { return nil }
            return (rank, index, entry)
        }
        return ranked.sorted { ($0.rank, $0.index) < ($1.rank, $1.index) }
            .map(\.entry)
            // The same row can be reachable twice (a section shown on two screens): keep the first.
            .filter { seen.insert($0.title + "|" + $0.location.joined(separator: "/")).inserted }
            .prefix(maximumResults).map { $0 }
    }
}

private struct SettingsSearchResultsView: View {
    var title = Texts_SettingsView.screenTitle
    let results: [SettingsSearchEntry]
    let open: (SettingsSearchEntry) -> Void
    @Environment(\.dismissSearch) private var dismissSearch

    var body: some View {
        List {
            if results.isEmpty {
                Text(Texts_SettingsView.searchNoResults)
                    .foregroundStyle(Color(.colorSecondary))
            }
            ForEach(results) { entry in
                Button {
                    dismissSearch()
                    open(entry)
                } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(entry.title)
                            .foregroundStyle(Color(.colorPrimary))
                        if !entry.location.isEmpty {
                            Text(entry.location.joined(separator: " › "))
                                .font(.caption)
                                .foregroundStyle(Color(.colorSecondary))
                        }
                    }
                }
            }
        }
        .navigationTitle(title)
    }
}

// MARK: - Short Root

/// The colours of the short Settings root, from the approved design, for dark and light.
enum SettingsRootPalette {
    static let background = adaptive(light: 0xF2F2F7, dark: 0x000000)
    static let card = adaptive(light: 0xFFFFFF, dark: 0x1A1A1C)
    static let text = adaptive(light: 0x111114, dark: 0xF2F2F7)
    static let secondaryText = adaptive(light: 0x6B6B73, dark: 0xA1A1AA)

    static func color(_ rgb: Int) -> Color {
        Color(uiColor: uiColor(rgb))
    }

    private static func adaptive(light: Int, dark: Int) -> Color {
        Color(uiColor: UIColor { traits in
            Self.uiColor(traits.userInterfaceStyle == .dark ? dark : light)
        })
    }

    private static func uiColor(_ rgb: Int) -> UIColor {
        UIColor(red: CGFloat((rgb >> 16) & 0xFF) / 255,
                green: CGFloat((rgb >> 8) & 0xFF) / 255,
                blue: CGFloat(rgb & 0xFF) / 255,
                alpha: 1)
    }
}

/// The short Settings root: the app banner and one row per group, in cards that fit one screen.
private struct SettingsRootView: View {
    @ObservedObject var listModel: SettingsListModel
    @ObservedObject var presenter: SettingsActionPresenter

    var body: some View {
        // Read so that a reload, such as coming back from a group, draws the current values.
        let _ = listModel.reloadToken

        ScrollView {
            VStack(spacing: 12) {
                SettingsRootCard {
                    SettingsAppBannerView()
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                }

                ForEach(listModel.sections) { model in
                    SettingsRootCard {
                        card(rows: model.section().rows.filter(\.isVisible))
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(maxWidth: 780)
            .frame(maxWidth: .infinity)
        }
        .background(SettingsRootPalette.background.ignoresSafeArea())
        // The same title and appearance as every other Settings screen.
        .settingsListStyle(title: Texts_SettingsView.screenTitle)
        .settingsPresentation(presenter: presenter)
    }

    private func card(rows: [SettingsRow]) -> some View {
        ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
            if index > 0 {
                Divider()
                    .padding(.leading, 54)
            }
            SettingsRootRowView(row: row) { openGroup(row) }
        }
    }

    private func openGroup(_ row: SettingsRow) {
        guard case let .settingsScreen(makeScreen) = row.action else { return }
        // Replaces the path, so on iPad another sidebar row swaps the screen shown beside it.
        presenter.show(settingsScreens: [makeScreen()])
    }
}

private struct SettingsRootCard<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(spacing: 0) { content() }
            .background(SettingsRootPalette.card)
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}

private struct SettingsRootRowView: View {
    let row: SettingsRow
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                if let icon = row.icon {
                    Image(systemName: icon.symbolName)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(icon.color ?? .white)
                        .frame(width: 30, height: 30)
                        .background(icon.backgroundColor ?? .gray, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .accessibilityHidden(true)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(row.title)
                        .font(.callout)
                        .foregroundStyle(SettingsRootPalette.text)

                    if let subtitle = row.subtitle {
                        Text(subtitle)
                            .font(.caption)
                            .foregroundStyle(SettingsRootPalette.secondaryText)
                    }
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)

                if let detail = row.detail {
                    Text(detail)
                        .font(.subheadline)
                        .foregroundStyle(SettingsRootPalette.secondaryText)
                }

                SettingsDisclosureIndicator()
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .frame(minHeight: 52)
            .contentShape(Rectangle())
        }
        .buttonStyle(SettingsRootButtonStyle())
    }
}

/// Shades a root row while it is pressed, as a list row does.
private struct SettingsRootButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(configuration.isPressed ? Color.primary.opacity(0.08) : Color.clear)
    }
}

struct SettingsAppBannerView: View {
    /// Build and installation date on the Help screen; the version number on the root.
    var detail: String? = nil

    var body: some View {
        HStack(spacing: 18) {
            appIcon

            VStack(alignment: .leading, spacing: 4) {
                Text(detail == nil ? ConstantsHomeView.applicationName : ConstantsHomeView.applicationName + " " + appVersion)
                    .font(.title3)
                    .fontWeight(.bold)
                    .foregroundStyle(Color(.colorPrimary))

                Text(detail ?? Texts_SettingsView.appBannerVersion(appVersion))
                    .font(.subheadline)
                    .fontWeight(.semibold)
                    .foregroundStyle(Color(.colorSecondary))
            }

        }
        .padding(.vertical, 4)
    }

    private var appIcon: some View {
        Image("AppIconPreview")
            .resizable()
        .frame(width: 58, height: 58)
        .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
    }

    private var appVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "unknown"
    }
}

enum SettingsAppInfo {
    static func releaseNotesURL(version: String) -> URL? {
        let releaseURL = ConstantsHomeView.gitHubURL + "/releases/tag/" + version
        let fallbackURL = ConstantsHomeView.gitHubURL + "/releases"

        return URL(string: releaseURL) ?? URL(string: fallbackURL)
    }
}

/// The rows of the short Settings root. Each opens a screen with the sections that belong to it, so
/// every setting stays one tap further in.
enum SettingsRootGroup: String, CaseIterable {
    case appearance
    case general
    case alertsAndNotifications
    case dataSource
    case sharingAndServices
    case dataManagement
    case experimental
    case aboutAndHelp

    /// The root cards, top to bottom.
    static let cards: [[SettingsRootGroup]] = [
        [.appearance, .general, .alertsAndNotifications],
        [.dataSource, .sharingAndServices],
        [.dataManagement, .experimental, .aboutAndHelp]
    ]

    var rowID: String { "settingsRoot." + rawValue }

    /// The sections on the group's screen, top to bottom.
    var sections: [SettingsRootSection] {
        switch self {
        case .appearance:
            // Its screen is AppearanceSettingsProvider's own.
            return []
        case .general:
            return [.glucoseDisplay]
        case .alertsAndNotifications:
            return [.alertsAndNotifications]
        case .dataSource:
            return [.dataSource]
        case .sharingAndServices:
            return [.sharingAndServices]
        case .dataManagement:
            return [.dataManagement]
        case .experimental:
            return [.experimental]
        case .aboutAndHelp:
            return [.troubleshooting, .about, .advanced]
        }
    }

    /// The row title on the root.
    var title: String {
        switch self {
        case .appearance:
            return AppearanceText.title
        case .general:
            return Texts_SettingsView.glucoseDisplaySectionTitle
        case .alertsAndNotifications:
            return Texts_SettingsView.alertsAndNotificationsSectionTitle
        case .dataSource:
            return Texts_SettingsView.sectionTitleDataSource
        case .sharingAndServices:
            return Texts_SettingsView.sharingAndServicesSectionTitle
        case .dataManagement:
            return Texts_SettingsView.sectionTitleHousekeeper
        case .experimental:
            return ExperimentalTexts.text("sectionTitle", "Experimental features")
        case .aboutAndHelp:
            return Texts_SettingsView.rootAboutAndHelpTitle
        }
    }

    /// The large title of the group's screen: the row title, or a shorter one where that would be cut off.
    var screenTitle: String {
        switch self {
        case .alertsAndNotifications:
            return Texts_SettingsView.rootAlertsScreenTitle
        case .experimental:
            return Texts_SettingsView.rootExperimentalScreenTitle
        case .aboutAndHelp:
            return Texts_SettingsView.rootHelpScreenTitle
        case .appearance, .general, .dataSource, .sharingAndServices, .dataManagement:
            return title
        }
    }

    /// What the group holds, under the row title.
    var subtitle: String? {
        switch self {
        case .appearance:
            return nil
        case .general:
            return Texts_SettingsView.rootGeneralSubtitle
        case .alertsAndNotifications:
            return Texts_SettingsView.rootAlertsSubtitle
        case .dataSource:
            return nil
        case .sharingAndServices:
            return Texts_SettingsView.rootSharingSubtitle
        case .dataManagement:
            return Texts_SettingsView.rootDataManagementSubtitle
        case .experimental:
            return Texts_SettingsView.rootExperimentalSubtitle
        case .aboutAndHelp:
            return Texts_SettingsView.rootAboutAndHelpSubtitle
        }
    }

    /// The current value on the right of the row.
    var detail: String? {
        switch self {
        case .appearance:
            return AppearanceSettings.summary
        case .dataSource:
            return UserDefaults.standard.isMaster ? Texts_SettingsView.master : Texts_SettingsView.follower
        case .general, .alertsAndNotifications, .sharingAndServices, .dataManagement, .experimental, .aboutAndHelp:
            return nil
        }
    }

    var symbolName: String {
        switch self {
        case .appearance:
            return "circle.lefthalf.filled"
        case .aboutAndHelp:
            return SettingsRootSection.about.iconSymbolName
        case .general, .alertsAndNotifications, .dataSource, .sharingAndServices, .dataManagement, .experimental:
            return sections[0].iconSymbolName
        }
    }

    /// The colour of the square behind the row's symbol.
    var color: Color {
        switch self {
        case .appearance:
            return SettingsRootPalette.color(0x5E5CE6)
        case .general:
            return SettingsRootPalette.color(0x0A84FF)
        case .alertsAndNotifications:
            return SettingsRootPalette.color(0xFF453A)
        case .dataSource:
            return SettingsRootPalette.color(0x30A14E)
        case .sharingAndServices:
            return SettingsRootPalette.color(0x0F8F9E)
        case .dataManagement:
            return SettingsRootPalette.color(0x7D6B57)
        case .experimental:
            return SettingsRootPalette.color(0xB0518F)
        case .aboutAndHelp:
            return SettingsRootPalette.color(0x6B6B73)
        }
    }

    var onlineHelpTopic: OnlineHelpTopic {
        switch self {
        case .alertsAndNotifications:
            return .alertsAndNotifications
        case .dataManagement:
            return .dataManagement
        case .appearance, .general, .dataSource, .sharingAndServices, .experimental, .aboutAndHelp:
            return .settings
        }
    }

    /// The group's screen. Its view models are created when the screen is.
    func screen(
        coreDataManager: CoreDataManager?,
        selectedFollowerActions: SelectedFollowerActions,
        dexcomShareUploadActions: DexcomShareUploadActions
    ) -> SettingsScreen {
        if self == .appearance { return AppearanceSettingsProvider.screen }
        var screen = SettingsScreen(title: screenTitle, onlineHelpTopic: onlineHelpTopic) { presenter in
            SettingsListFactory.makeGroupSections(
                self,
                coreDataManager: coreDataManager,
                selectedFollowerActions: selectedFollowerActions,
                dexcomShareUploadActions: dexcomShareUploadActions,
                presenter: presenter
            )
        }
        if self == .experimental {
            screen.searchPrompt = ExperimentalTexts.text("searchPrompt", "Find: forecast, pen, battery")
        }
        return screen
    }
}

enum SettingsRootSection: Int, CaseIterable, SettingsProtocol {
    case dataSource
    case glucoseDisplay
    case alertsAndNotifications
    case sharingAndServices
    case dataManagement
    case troubleshooting
    case experimental
    case about
    case advanced

    var iconSymbolName: String {
        switch self {
        case .dataSource:
            return ConstantsSettingsIcons.dataSourceSettingsIcon
        case .glucoseDisplay:
            return ConstantsSettingsIcons.glucoseDisplaySettingsIcon
        case .alertsAndNotifications:
            return ConstantsSettingsIcons.notificationsSettingsIcon
        case .sharingAndServices:
            return ConstantsSettingsIcons.sharingAndServicesSettingsIcon
        case .dataManagement:
            return "externaldrive.badge.timemachine"
        case .troubleshooting:
            return ConstantsSettingsIcons.troubleshootingSettingsIcon
        case .experimental:
            return "testtube.2"
        case .about:
            return ConstantsSettingsIcons.infoSettingsIcon
        case .advanced:
            return ConstantsSettingsIcons.developerSettingsIcon
        }
    }

    /// Creates the Settings view model for this root section.
    func viewModel(coreDataManager: CoreDataManager?) -> SettingsViewModelProtocol {
        viewModel(coreDataManager: coreDataManager, selectedFollowerActions: .none)
    }

    func viewModel(
        coreDataManager: CoreDataManager?,
        selectedFollowerActions: SelectedFollowerActions = .none,
        dexcomShareUploadActions: DexcomShareUploadActions = .none
    ) -> SettingsViewModelProtocol {
        switch self {
        case .dataSource:
            return SettingsViewDataSourceSettingsViewModel(
                coreDataManager: coreDataManager,
                selectedFollowerActions: selectedFollowerActions
            )
        case .glucoseDisplay:
            return SettingsViewGroupedSettingsViewModel.glucoseDisplay(coreDataManager: coreDataManager)
        case .alertsAndNotifications:
            return SettingsViewGroupedSettingsViewModel.alertsAndNotifications()
        case .sharingAndServices:
            return SettingsViewGroupedSettingsViewModel.sharingAndServices(dexcomShareUploadActions: dexcomShareUploadActions, coreDataManager: coreDataManager)
        case .dataManagement:
            return SettingsViewDataManagementSettingsViewModel(coreDataManager: coreDataManager)
        case .troubleshooting:
            // Consumer troubleshooting is always on the About and help screen. Developer e-mail
            // reports are intentionally exposed only by Show Advanced in the Advanced Settings section.
            return SettingsViewTraceSettingsViewModel()
        case .experimental:
            return SettingsViewGroupedSettingsViewModel.experimental()
        case .about:
            return SettingsViewInfoViewModel()
        case .advanced:
            return SettingsViewDevelopmentSettingsViewModel()
        }
    }
}

struct SettingsGroupedRow {
    let id: String
    let title: String
    var isVisible: Bool = true
    /// Asked at every reload, unlike `isVisible`: false hides a row the current source or sensor cannot use.
    var isRelevant: (() -> Bool)? = nil
    var isEnabled: (() -> Bool)? = nil
    var detail: (() -> String?)? = nil
    var detailColor: (() -> Color?)? = nil
    var detailIndicator: (() -> SettingsIndicator?)? = nil
    let settingsScreen: () -> SettingsScreen
}

/// Creates parent Settings sections whose rows open grouped child sections.
struct SettingsViewGroupedSettingsViewModel: SettingsViewModelProtocol, SettingsNativeSectionProvider {
    private let title: String
    private let rows: [SettingsGroupedRow]
    private let leadingRows: () -> [SettingsRow]
    private let uploadRefresh: DexcomShareUploadSettingsRefresh?

    init(title: String, rows: [SettingsGroupedRow], leadingRows: @escaping () -> [SettingsRow] = { [] }, uploadRefreshState: DexcomShareUploadState? = nil, uploadDefaults: UserDefaults = .standard) {
        uploadRefresh = uploadRefreshState.map { DexcomShareUploadSettingsRefresh(state: $0, defaults: uploadDefaults) }
        self.title = title
        self.rows = rows.filter(\.isVisible)
        self.leadingRows = leadingRows
    }

    static func glucoseDisplay(coreDataManager: CoreDataManager? = nil) -> SettingsViewGroupedSettingsViewModel {
        SettingsViewGroupedSettingsViewModel(
            title: Texts_SettingsView.glucoseDisplaySectionTitle,
            rows: [
                SettingsGroupedRow(
                    id: "glucoseDisplay.homeScreen",
                    title: Texts_SettingsView.sectionTitleHomeScreen,
                    settingsScreen: {
                        SettingsScreen(
                            title: Texts_SettingsView.sectionTitleHomeScreen,
                            onlineHelpTopic: .homeScreen,
                            providers: {
                                [
                                    SettingsViewHomeScreenSettingsViewModel(rowGroup: .layout),
                                    SettingsViewHomeScreenSettingsViewModel(rowGroup: .mainChart),
                                    SettingsViewHomeScreenSettingsViewModel(rowGroup: .treatments),
                                    SettingsViewHomeScreenSettingsViewModel(rowGroup: .screenLockLink)
                                ]
                            }
                        )
                    }
                ),
                SettingsGroupedRow(
                    id: "glucoseDisplay.glucoseRanges",
                    title: Texts_SettingsView.glucoseRangesSectionTitle,
                    settingsScreen: {
                        SettingsScreen(
                            title: Texts_SettingsView.glucoseRangesSectionTitle,
                            onlineHelpTopic: .glucoseRanges,
                            providers: {
                                [
                                    SettingsViewHomeScreenSettingsViewModel(rowGroup: .glucoseRanges),
                                    SettingsViewHomeScreenSettingsViewModel(rowGroup: .glucoseRangesDay, coreDataManager: coreDataManager),
                                    SettingsViewHomeScreenSettingsViewModel(rowGroup: .glucoseTarget),
                                    SettingsViewHomeScreenSettingsViewModel(rowGroup: .glucoseUnit)
                                ]
                            }
                        )
                    }
                ),
                SettingsGroupedRow(
                    id: "general.treatmentSettings",
                    title: TherapyTexts.text("treatmentSettings"),
                    settingsScreen: { TreatmentSettingsViewModel.screen }
                ),
                SettingsGroupedRow(
                    id: "glucoseDisplay.statistics",
                    title: Texts_SettingsView.sectionTitleStatistics,
                    settingsScreen: {
                        SettingsScreen(
                            title: Texts_SettingsView.sectionTitleStatistics,
                            onlineHelpTopic: .statisticsSettings,
                            providers: { [SettingsViewStatisticsSettingsViewModel()] }
                        )
                    }
                )
            ],
            leadingRows: {
                [
                    SettingsRow(
                        id: "display.bloodGlucoseUnit",
                        title: Texts_SettingsView.labelSelectBgUnit,
                        detail: UserDefaults.standard.bloodGlucoseUnitIsMgDl ? Texts_Common.mgdl : Texts_Common.mmol,
                        accessory: .none,
                        control: .menu(options: {
                            [
                                SettingsMenuOption(title: Texts_Common.mgdl, isSelected: UserDefaults.standard.bloodGlucoseUnitIsMgDl),
                                SettingsMenuOption(title: Texts_Common.mmol, isSelected: !UserDefaults.standard.bloodGlucoseUnitIsMgDl)
                            ]
                        }),
                        reloadScope: .all,
                        action: .run {
                            UserDefaults.standard.bloodGlucoseUnitIsMgDl.toggle()
                        }
                    )
                ]
            }
        )
    }

    static func alertsAndNotifications() -> SettingsViewGroupedSettingsViewModel {
        SettingsViewGroupedSettingsViewModel(
            title: Texts_SettingsView.alertsAndNotificationsSectionTitle,
            rows: [
                SettingsGroupedRow(
                    id: "alertsAndNotifications.notifications",
                    title: Texts_SettingsView.sectionTitleNotifications,
                    settingsScreen: {
                        SettingsScreen(
                            title: Texts_SettingsView.sectionTitleNotifications,
                            onlineHelpTopic: .alertsAndNotifications,
                            providers: {
                                [
                                    SettingsViewNotificationsSettingsViewModel(),
                                    SettingsViewNotificationsSettingsViewModel(rowGroup: .appBadge),
                                    SettingsViewNotificationsSettingsViewModel(rowGroup: .liveActivities),
                                    SettingsViewNotificationsSettingsViewModel(rowGroup: .carPlay)
                                ]
                            }
                        )
                    }
                ),
                SettingsGroupedRow(
                    id: "alertsAndNotifications.alerts",
                    title: Texts_SettingsView.sectionTitleAlerting,
                    settingsScreen: {
                        SettingsScreen(
                            title: Texts_SettingsView.sectionTitleAlerting,
                            onlineHelpTopic: .alertsAndNotifications,
                            providers: {
                                [
                                    SettingsViewAlertSettingsViewModel(rowGroup: .alertTypes),
                                    SettingsViewAlertSettingsViewModel(rowGroup: .alerts),
                                    SettingsViewAlertSettingsViewModel(rowGroup: .behaviour),
                                    SettingsViewAlertSettingsViewModel(rowGroup: .sensorHealth),
                                    SettingsViewAlertSettingsViewModel(rowGroup: .volumeTests)
                                ]
                            }
                        )
                    }
                ),
                SettingsGroupedRow(
                    id: "alertsAndNotifications.reliability",
                    title: AlarmReliabilityTexts.text("title", "Reliability check"),
                    detail: {
                        AlarmReliabilitySettingsProvider.summary()
                    },
                    detailIndicator: {
                        AlarmReliabilitySettingsProvider.indicator()
                    },
                    settingsScreen: {
                        AlarmReliabilitySettingsProvider.screen
                    }
                ),
                SettingsGroupedRow(
                    id: "alertsAndNotifications.vehicleMode",
                    title: VehicleModeText.text("title", "Vehicle mode"),
                    detail: {
                        VehicleModeSettingsProvider.summary()
                    },
                    settingsScreen: {
                        VehicleModeSettingsProvider.screen
                    }
                ),
                SettingsGroupedRow(
                    id: "alertsAndNotifications.escalation",
                    title: AlarmEscalationTexts.text("title", "Alarm escalation"),
                    detail: {
                        AlarmEscalationSettingsProvider.summary()
                    },
                    settingsScreen: {
                        AlarmEscalationSettingsProvider.screen
                    }
                ),
                SettingsGroupedRow(
                    id: "alertsAndNotifications.customReminders",
                    title: CustomReminderTexts.text("title", "Reminders"),
                    detail: {
                        CustomRemindersSettingsProvider.summary()
                    },
                    settingsScreen: {
                        CustomRemindersSettingsProvider.screen
                    }
                )
            ]
        )
    }

    static func sharingAndServices(dexcomShareUploadActions: DexcomShareUploadActions = .none, uploadDefaults: UserDefaults = .standard, coreDataManager: CoreDataManager? = nil) -> SettingsViewGroupedSettingsViewModel {
        SettingsViewGroupedSettingsViewModel(
            title: Texts_SettingsView.sharingAndServicesSectionTitle,
            rows: [
                SettingsGroupedRow(
                    id: "sharingServices.nightscout",
                    title: Texts_SettingsView.sectionTitleNightscout,
                    detail: {
                        groupedStatusDetail(isEnabled: UserDefaults.standard.nightscoutEnabled)
                    },
                    detailIndicator: {
                        nightscoutConnectionIndicator()
                    },
                    settingsScreen: {
                        SettingsScreen(
                            title: Texts_SettingsView.sectionTitleNightscout,
                            onlineHelpTopic: .nightscoutService,
                            providers: {
                                [
                                    SettingsViewNightscoutSettingsViewModel(rowGroup: .nightscout),
                                    SettingsViewNightscoutSettingsViewModel(rowGroup: .access),
                                    SettingsViewNightscoutSettingsViewModel(rowGroup: .upload),
                                    SettingsViewNightscoutSettingsViewModel(rowGroup: .schedule),
                                    SettingsViewNightscoutSettingsViewModel(rowGroup: .more)
                                ]
                            }
                        )
                    }
                ),
                SettingsGroupedRow(
                    id: "sharingServices.dexcomShare",
                    title: Texts_SettingsView.sectionTitleDexcomShareUpload,
                    // Set up means switched on or a receiver serial number: the account is shared with Share follower mode.
                    isRelevant: {
                        uploadDefaults.settingsRelevance.showsDexcomShareUpload(
                            isSetUp: uploadDefaults.uploadReadingstoDexcomShare || uploadDefaults.dexcomShareUploadSerialNumber?.isEmpty == false)
                    },
                    detail: {
                        guard uploadDefaults.uploadReadingstoDexcomShare else { return nil }
                        return Texts_Common.enabled
                    },
                    detailIndicator: {
                        DexcomShareUploadPresentation.resolve(defaults: uploadDefaults, state: dexcomShareUploadActions.state).indicator
                    },
                    settingsScreen: {
                        SettingsScreen(
                            title: Texts_SettingsView.sectionTitleDexcomShareUpload,
                            onlineHelpTopic: .dexcomShareService,
                            providers: {
                                DexcomShareUploadRowGroup.allCases.map {
                                    SettingsViewDexcomShareUploadSettingsViewModel(rowGroup: $0, actions: dexcomShareUploadActions, defaults: uploadDefaults)
                                }
                            }
                        )
                    }
                ),
                SettingsGroupedRow(
                    id: "sharingServices.healthKit",
                    title: Texts_SettingsView.sectionTitleHealthKit,
                    detail: {
                        groupedStatusDetail(isEnabled: UserDefaults.standard.storeReadingsInHealthkit)
                    },
                    settingsScreen: {
                        SettingsScreen(
                            title: Texts_SettingsView.sectionTitleHealthKit,
                            onlineHelpTopic: .appleHealth,
                            providers: { [SettingsViewHealthKitSettingsViewModel()] }
                        )
                    }
                ),
                SettingsGroupedRow(
                    id: "sharingServices.calendarEvents",
                    title: Texts_SettingsView.calendarEventsSectionTitle,
                    isEnabled: {
                        calendarShareRowIsEnabled()
                    },
                    detail: {
                        calendarShareStatusDetail()
                    },
                    detailIndicator: {
                        calendarShareStatusIndicator()
                    },
                    settingsScreen: {
                        SettingsScreen(
                            title: Texts_SettingsView.calendarEventsSectionTitle,
                            onlineHelpTopic: .calendarShare,
                            providers: {
                                [
                                    SettingsViewCalendarEventsSettingsViewModel(rowGroup: .connection),
                                    SettingsViewCalendarEventsSettingsViewModel(rowGroup: .status),
                                    SettingsViewCalendarEventsSettingsViewModel(rowGroup: .preview),
                                    SettingsViewCalendarEventsSettingsViewModel(rowGroup: .settings)
                                ]
                            }
                        )
                    }
                ),
                SettingsGroupedRow(
                    id: "sharingServices.contactImage",
                    title: Texts_SettingsView.contactImageSectionTitle,
                    detail: {
                        groupedStatusDetail(isEnabled: UserDefaults.standard.enableContactImage)
                    },
                    settingsScreen: {
                        SettingsScreen(
                            title: Texts_SettingsView.contactImageSectionTitle,
                            onlineHelpTopic: .contactImage,
                            providers: { [SettingsViewContactImageSettingsViewModel()] }
                        )
                    }
                ),
                SettingsGroupedRow(
                    id: "sharingServices.osAidLoopShare",
                    title: Texts_SettingsView.osAidLoopShareSectionTitle,
                    // Releaser builds with Loop share disabled should not show this feature at all.
                    isVisible: !Bundle.main.disableLoopShare,
                    detail: {
                        guard UserDefaults.standard.canConfigureOSAidSharing else {
                            return Texts_Common.disabled
                        }
                        let shareType = UserDefaults.standard.loopShareType
                        return shareType == .disabled ? nil : shareType.description
                    },
                    settingsScreen: {
                        SettingsScreen(
                            title: Texts_SettingsView.osAidLoopShareSectionTitle,
                            onlineHelpTopic: .osAidShare,
                            providers: {
                                [
                                    SettingsViewDevelopmentSettingsViewModel(rowGroup: .osAidLoopShare),
                                    SettingsViewDevelopmentSettingsViewModel(rowGroup: .osAidLoopShareWarning)
                                ]
                            }
                        )
                    }
                ),
                SettingsGroupedRow(
                    id: "sharingServices.speakReadings",
                    title: Texts_SettingsView.sectionTitleSpeak,
                    detail: {
                        UserDefaults.standard.speakReadings ? Texts_Common.enabled : Texts_Common.disabled
                    },
                    detailIndicator: {
                        SettingsIndicator(color: SettingsViewSpeakSettingsViewModel.speechStatus(isParent: true).color)
                    },
                    settingsScreen: {
                        SettingsScreen(
                            title: Texts_SettingsView.sectionTitleSpeak,
                            onlineHelpTopic: .speakGlucose,
                            makeSections: { presenter in
                                let viewModel = SettingsViewSpeakSettingsViewModel(coreDataManager: coreDataManager)
                                return SettingsListFactory.makeSections(providers: [viewModel], presenter: presenter)
                                    + [SettingsSectionModel(id: 1) { SettingsViewSpeakSettingsViewModel.scheduleSection() }]
                            }
                        )
                    }
                ),
                SettingsGroupedRow(
                    id: "sharingServices.outboundApi",
                    title: OutboundApiTexts.text("title", "Outbound API"),
                    detail: {
                        OutboundApiSettingsProvider.summary()
                    },
                    settingsScreen: {
                        OutboundApiSettingsProvider.screen
                    }
                ),
                SettingsGroupedRow(
                    id: "sharingServices.tidepool",
                    title: TidepoolTexts.text("title", "Tidepool"),
                    detail: {
                        TidepoolSettingsProvider.summary()
                    },
                    settingsScreen: {
                        TidepoolSettingsProvider.screen
                    }
                ),
                SettingsGroupedRow(
                    id: "sharingServices.nocturne",
                    title: NocturneTexts.text("title", "Nocturne"),
                    detail: {
                        NocturneSettingsProvider.summary()
                    },
                    settingsScreen: {
                        NocturneSettingsProvider.screen
                    }
                ),
                SettingsGroupedRow(
                    id: "sharingServices.libreView",
                    title: LibreViewTexts.text("title", "LibreView"),
                    detail: {
                        LibreViewSettingsProvider.summary()
                    },
                    settingsScreen: {
                        LibreViewSettingsProvider.screen
                    }
                ),
                SettingsGroupedRow(
                    id: "sharingServices.m5Stack",
                    title: "M5Stack",
                    settingsScreen: {
                        SettingsScreen(title: "M5Stack", onlineHelpTopic: .m5Stack) { presenter in
                            SettingsListFactory.makeM5StackSections(presenter: presenter)
                        }
                    }
                )
            ],
            uploadRefreshState: dexcomShareUploadActions.state, uploadDefaults: uploadDefaults
        )
    }

    /// Shows an enabled summary while leaving disabled parent rows uncluttered.
    private static func groupedStatusDetail(isEnabled: Bool) -> String? {
        isEnabled ? Texts_Common.enabled : nil
    }

    /// Adds the same last-known-good Nightscout connection marker used in the
    /// Nightscout child screen, but only when the parent row is showing Enabled.
    private static func nightscoutConnectionIndicator() -> SettingsIndicator? {
        guard UserDefaults.standard.nightscoutEnabled,
              let lastConnection = UserDefaults.standard.timeStampOfLastFollowerConnection else {
            return nil
        }

        guard lastConnection > .distantPast else {
            return SettingsIndicator(color: ConstantsAppColors.urgent)
        }

        let connectionIsRecent = lastConnection > Date().addingTimeInterval(-Double(ConstantsFollower.secondsUntilFollowerDisconnectWarningNightscout))
        return SettingsIndicator(color: connectionIsRecent ? ConstantsAppColors.normal : ConstantsAppColors.urgent)
    }

    /// Shows why Calendar Share is unavailable in Calendar Follow mode, otherwise the share status.
    private static func calendarShareStatusDetail() -> String? {
        guard calendarShareRowIsEnabled() else { return Texts_Common.disabled }
        guard UserDefaults.standard.createCalendarEvent else { return nil }
        // Match the other parent rows for normal operation, while retaining useful problem states.
        let status = calendarShareStatus()
        return status == .active ? Texts_Common.enabled : status.description
    }

    /// Adds the same status dot used by the Calendar Share child status row.
    private static func calendarShareStatusIndicator() -> SettingsIndicator? {
        guard calendarShareRowIsEnabled() else { return nil }
        guard UserDefaults.standard.createCalendarEvent else { return nil }

        switch calendarShareStatus() {
        case .active:
            return SettingsIndicator(color: .green)
        case .waiting:
            return SettingsIndicator(color: ConstantsAppColors.warning)
        case .noData:
            return SettingsIndicator(color: .gray)
        case .stale:
            return SettingsIndicator(color: .orange)
        case .error:
            return SettingsIndicator(color: .red)
        case .notConfigured:
            return SettingsIndicator(color: .gray)
        }
    }

    private static func calendarShareRowIsEnabled() -> Bool {
        !(UserDefaults.standard.followerDataSourceType == .calendar && !UserDefaults.standard.isMaster)
    }

    private static func calendarShareStatus() -> CalendarShareStatus {
        guard UserDefaults.standard.calenderId != nil else { return .notConfigured }
        return CalendarShareStatus(rawValue: UserDefaults.standard.calendarShareStatus) ?? .notConfigured
    }

    func sectionTitle() -> String? {
        title
    }

    func settingsRows(sectionID: Int) -> [SettingsRow] {
        leadingRows() + rows.map { row in
            SettingsRow(
                id: row.id,
                title: row.title,
                detail: row.detail?(),
                detailColor: row.detailColor?(),
                detailIndicator: row.detailIndicator?(),
                accessory: .disclosure,
                isEnabled: row.isEnabled?() ?? true,
                isVisible: row.isRelevant?() ?? true,
                action: .settingsScreen(row.settingsScreen)
            )
        }
    }

    func settingsRowText(index: Int) -> String {
        rows[index].title
    }

    func accessoryType(index: Int) -> SettingsAccessory {
        .disclosure
    }

    func detailedText(index: Int) -> String? {
        rows[index].detail?()
    }


    func numberOfRows() -> Int {
        rows.count
    }

    func onRowSelect(index: Int) -> SettingsSelectedRowAction {
        .nothing
    }

    func isEnabled(index: Int) -> Bool {
        true
    }

    func completeSettingsViewRefreshNeeded(index: Int) -> Bool {
        false
    }

    func storeMessageHandler(messageHandler: @escaping ((String, String) -> Void)) {}


    func storeSectionReloadClosure(sectionReloadClosure: @escaping () -> Void) {
        uploadRefresh?.reload = sectionReloadClosure
    }

    func storeRowReloadClosure(rowReloadClosure: @escaping ((Int) -> Void)) {}
}

/// The Sharing screen: what works now with its last result, and the services that are off as small cards by purpose.
enum SharingOverview {
    enum Purpose: CaseIterable {
        case care, family, ownApps

        var title: String {
            switch self {
            case .care: return SettingsPageTexts.text("sharing.care", "For the doctor and the cloud")
            case .family: return SettingsPageTexts.text("sharing.family", "For family and displays")
            case .ownApps: return SettingsPageTexts.text("sharing.ownApps", "For your own apps")
            }
        }
    }

    struct State {
        let isOn: Bool
        /// How the last send went, where the service says so.
        var text: String? = nil
        var color: Color = ConstantsAppColors.normal
    }

    struct Service {
        let purpose: Purpose
        let symbolName: String
        let color: Color
    }

    /// Services that this table does not name are listed with the own apps.
    static func service(_ id: String) -> Service {
        switch id {
        case "sharingServices.nightscout": return Service(purpose: .care, symbolName: "cloud.fill", color: ConstantsAppColors.accent)
        case "sharingServices.healthKit": return Service(purpose: .care, symbolName: "heart.fill", color: ConstantsAppColors.urgent)
        case "sharingServices.dexcomShare": return Service(purpose: .care, symbolName: "dot.radiowaves.left.and.right", color: ConstantsAppColors.normal)
        case "sharingServices.tidepool", "sharingServices.nocturne", "sharingServices.libreView":
            return Service(purpose: .care, symbolName: "chart.xyaxis.line", color: ConstantsAppColors.accent)
        case "sharingServices.calendarEvents": return Service(purpose: .family, symbolName: "calendar", color: ConstantsAppColors.urgent)
        case "sharingServices.contactImage": return Service(purpose: .family, symbolName: "person.crop.circle", color: ConstantsAppColors.accent)
        case "sharingServices.speakReadings": return Service(purpose: .family, symbolName: "speaker.wave.2.fill", color: ConstantsAppColors.caution)
        case "sharingServices.m5Stack": return Service(purpose: .family, symbolName: "rectangle.on.rectangle", color: ConstantsAppColors.secondaryText)
        case "sharingServices.osAidLoopShare": return Service(purpose: .ownApps, symbolName: "arrow.triangle.2.circlepath", color: ConstantsAppColors.normal)
        default: return Service(purpose: .ownApps, symbolName: "curlybraces", color: ConstantsAppColors.accent)
        }
    }

    static func state(_ id: String, dexcomShareUploadState: DexcomShareUploadState, defaults: UserDefaults = .standard) -> State {
        switch id {
        case "sharingServices.nightscout":
            let status = NightscoutConnectionStatus.current(defaults: defaults)
            let sends = defaults.isMaster || defaults.followerDataSourceType != .nightscout
            return State(isOn: status != .off, text: [status.title, sentText(sends ? defaults.timeStampLatestNightscoutUploadedBgReading : nil)]
                            .compactMap { $0 }.joined(separator: ", "), color: status.color)
        case "sharingServices.healthKit":
            return State(isOn: defaults.storeReadingsInHealthkit, text: defaults.timeStampLatestHealthKitStoreBgReading.map {
                String(format: SettingsPageTexts.text("sharing.stored", "last written %@"), time($0))
            })
        case "sharingServices.dexcomShare":
            let presentation = DexcomShareUploadPresentation.resolve(defaults: defaults, state: dexcomShareUploadState)
            return State(isOn: defaults.uploadReadingstoDexcomShare, text: presentation.title, color: presentation.color)
        case "sharingServices.calendarEvents":
            return calendarState(defaults: defaults)
        case "sharingServices.contactImage":
            return State(isOn: defaults.enableContactImage)
        case "sharingServices.speakReadings":
            return State(isOn: defaults.speakReadings,
                         text: defaults.shouldSpeakReadings() ? nil : SettingsPageTexts.text("sharing.speakPaused", "on, paused by its schedule"),
                         color: SettingsViewSpeakSettingsViewModel.speechStatus().color)
        case "sharingServices.osAidLoopShare":
            return State(isOn: defaults.canConfigureOSAidSharing && defaults.loopShareType != .disabled, text: defaults.loopShareType.description)
        case "sharingServices.outboundApi":
            let store = OutboundApiStore.shared
            let destinations = store.destinations.filter { $0.enabled }
            if let failed = destinations.first(where: { store.state(id: $0.id).lastError != nil }) {
                return State(isOn: true, text: failed.name + ": " + SettingsPageTexts.text("sharing.failed", "the last send failed"), color: ConstantsAppColors.caution)
            }
            let sent = destinations.compactMap { store.state(id: $0.id).lastSuccessAt }.max()
            return State(isOn: !destinations.isEmpty, text: [destinations.map { $0.name }.joined(separator: ", "), sentText(sent)].compactMap { $0 }.joined(separator: ", "))
        case "sharingServices.tidepool":
            let store = TidepoolStore.shared
            return upload(isOn: store.session != nil && store.settings.enabled, sent: store.state.lastSuccessAt, failed: store.state.lastError != nil)
        case "sharingServices.nocturne":
            let store = NocturneStore.shared
            return upload(isOn: store.session != nil && store.settings.enabled, sent: store.state.lastSuccessAt, failed: store.state.lastError != nil)
        case "sharingServices.libreView":
            let state = LibreViewDefaultsStateStore().load()
            return upload(isOn: LibreViewKeychainSecretStore().load() != nil && state.enabledSince != nil, sent: state.lastSuccess, failed: state.lastError != nil)
        default:
            return State(isOn: false)
        }
    }

    /// How the last event went, as the calendar screen says it.
    private static func calendarState(defaults: UserDefaults) -> State {
        // A follower of a calendar writes none of its own.
        guard defaults.createCalendarEvent, defaults.isMaster || defaults.followerDataSourceType != .calendar else { return State(isOn: false) }
        let status = defaults.calenderId == nil ? CalendarShareStatus.notConfigured : CalendarShareStatus(rawValue: defaults.calendarShareStatus) ?? .notConfigured
        switch status {
        case .active: return State(isOn: true)
        case .notConfigured: return State(isOn: true, text: SettingsPageTexts.text("sharing.calendarSetUp", "choose a calendar"), color: ConstantsAppColors.caution)
        case .waiting, .noData:
            return State(isOn: true, text: SettingsPageTexts.text("sharing.calendarWaiting", "waits for a reading"), color: ConstantsAppColors.warning)
        case .stale: return State(isOn: true, text: SettingsPageTexts.text("sharing.calendarStale", "the last reading is too old to write"), color: ConstantsAppColors.caution)
        case .error: return State(isOn: true, text: SettingsPageTexts.text("sharing.calendarFailed", "the last event was not written"), color: ConstantsAppColors.urgent)
        }
    }

    private static func upload(isOn: Bool, sent: Date?, failed: Bool) -> State {
        failed ? State(isOn: isOn, text: SettingsPageTexts.text("sharing.failed", "the last send failed"), color: ConstantsAppColors.caution)
            : State(isOn: isOn, text: sentText(sent))
    }

    private static func sentText(_ date: Date?) -> String? {
        date.map { String(format: SettingsPageTexts.text("sharing.sent", "last sent %@"), time($0)) }
    }

    static func time(_ date: Date) -> String {
        date.formatted(date: Calendar.current.isDateInToday(date) ? .omitted : .abbreviated, time: .shortened)
    }

    /// - Parameter usesM5Stack: an M5Stack is stored among the devices. It has no switch of its own here.
    @MainActor static func sections(of services: SettingsViewGroupedSettingsViewModel, sectionIDBase: Int, usesM5Stack: Bool,
                                    dexcomShareUploadState: @escaping @autoclosure () -> DexcomShareUploadState) -> [SettingsSectionModel] {
        func split() -> (on: [(row: SettingsRow, state: State)], off: [SettingsRow]) {
            var on: [(row: SettingsRow, state: State)] = []
            var off: [SettingsRow] = []
            for row in services.settingsRows(sectionID: sectionIDBase) where row.isVisible {
                let state = row.id == "sharingServices.m5Stack"
                    ? State(isOn: usesM5Stack, text: SettingsPageTexts.text("sharing.m5Stack", "one of your devices"))
                    : state(row.id, dexcomShareUploadState: dexcomShareUploadState())
                if state.isOn { on.append((row, state)) } else { off.append(row) }
            }
            return (on, off)
        }
        let working = SettingsSectionModel(id: sectionIDBase) {
            SettingsSection(title: services.sectionTitle(), rows: split().on.map { item in
                let service = service(item.row.id)
                var row = item.row
                row.icon = SettingsIcon(symbolName: service.symbolName, color: service.color, backgroundColor: service.color.opacity(0.18))
                row.subtitle = item.state.text.flatMap { $0.isEmpty ? nil : $0 } ?? Texts_Common.enabled
                row.subtitleIndicator = SettingsIndicator(color: item.state.color)
                row.detail = nil
                row.detailIndicator = nil
                return row
            })
        }
        let rest = Purpose.allCases.enumerated().map { offset, purpose in
            SettingsSectionModel(id: sectionIDBase + 1 + offset) {
                let rows = split().off.filter { service($0.id).purpose == purpose }
                let isLast = purpose == Purpose.allCases.last
                return SettingsSection(
                    title: purpose.title,
                    footer: isLast ? SettingsPageTexts.text("sharing.plus", "The plus opens the settings. Nothing is switched on by itself.") : nil,
                    rows: rows.isEmpty ? [] : [SettingsRow(id: "sharing.tiles.\(offset)", title: "", control: .tiles {
                        rows.compactMap { row in
                            row.action.map { SettingsTile(id: row.id, title: row.title, symbolName: service(row.id).symbolName, isEnabled: row.isEnabled, action: $0) }
                        }
                    })]
                )
            }
        }
        return [working] + rest
    }
}

/// The Help screen: the version, what to look at when something is wrong, the report, and the app itself.
@MainActor
enum HelpOverview {
    static func sections(presenter: SettingsActionPresenter) -> [SettingsSectionModel] {
        let info = SettingsViewInfoViewModel()
        let trace = SettingsViewTraceSettingsViewModel()
        SettingsListFactory.configure(viewModel: info, presenter: presenter)
        SettingsListFactory.configure(viewModel: trace, presenter: presenter)
        let about = SettingsRootSection.about.rawValue * 10
        let troubleshooting = SettingsRootSection.troubleshooting.rawValue * 10

        func icon(_ symbolName: String, _ color: Color) -> SettingsIcon {
            SettingsIcon(symbolName: symbolName, color: color, backgroundColor: color.opacity(0.18))
        }
        return [
            SettingsSectionModel(id: about) { SettingsSection(rows: [info.versionRow(sectionID: about)]) },
            SettingsSectionModel(id: troubleshooting) {
                let reliability = SettingsRow(
                    id: "help.reliability", title: SettingsPageTexts.text("help.check", "Check the settings"),
                    subtitle: SettingsPageTexts.text("help.checkDetail", "notifications, Bluetooth, background"),
                    subtitleIndicator: AlarmReliabilitySettingsProvider.indicator(),
                    icon: icon("checklist", ConstantsAppColors.normal), accessory: .disclosure,
                    action: .settingsScreen { AlarmReliabilitySettingsProvider.screen }
                )
                return SettingsSection(title: SettingsPageTexts.text("help.trouble", "Something is wrong"), rows: trace.settingsRows(sectionID: troubleshooting) + [reliability])
            },
            SettingsSectionModel(id: troubleshooting + 1) { SettingsViewTraceSettingsViewModel.issueReportSection(presenter: presenter) },
            SettingsSectionModel(id: about + 1) {
                SettingsSection(title: info.sectionTitle(), rows: info.linkRows(sectionID: about + 1, icon: icon))
            }
        ]
    }
}

@MainActor
enum SettingsListFactory {
    /// Builds the root cards: one row per group, which opens that group's screen.
    static func makeRootSections(
        coreDataManager: CoreDataManager?,
        selectedFollowerActions: SelectedFollowerActions,
        dexcomShareUploadActions: DexcomShareUploadActions = .none
    ) -> [SettingsSectionModel] {
        // The data source view model is now created only with its screen, so the root does the check
        // that it made when Settings opened.
        SettingsViewDataSourceSettingsViewModel.validateStoredFollowerSource()

        return SettingsRootGroup.cards.enumerated().map { index, groups in
            SettingsSectionModel(id: index) {
                SettingsSection(rows: groups.map { group in
                    SettingsRow(
                        id: group.rowID,
                        title: group.title,
                        detail: group.detail,
                        subtitle: group.subtitle,
                        icon: SettingsIcon(symbolName: group.symbolName, color: .white, backgroundColor: group.color),
                        accessory: .disclosure,
                        action: .settingsScreen {
                            group.screen(
                                coreDataManager: coreDataManager,
                                selectedFollowerActions: selectedFollowerActions,
                                dexcomShareUploadActions: dexcomShareUploadActions
                            )
                        }
                    )
                })
            }
        }
    }

    /// Builds the sections on one group's screen and connects each view model to the presenter.
    static func makeGroupSections(
        _ group: SettingsRootGroup,
        coreDataManager: CoreDataManager?,
        selectedFollowerActions: SelectedFollowerActions,
        dexcomShareUploadActions: DexcomShareUploadActions = .none,
        presenter: SettingsActionPresenter
    ) -> [SettingsSectionModel] {
        if group == .aboutAndHelp {
            return HelpOverview.sections(presenter: presenter) + makeSectionModels(
                .advanced,
                coreDataManager: coreDataManager,
                selectedFollowerActions: selectedFollowerActions,
                dexcomShareUploadActions: dexcomShareUploadActions,
                presenter: presenter
            )
        }

        let models = group.sections.flatMap { section in
            makeSectionModels(
                section,
                coreDataManager: coreDataManager,
                selectedFollowerActions: selectedFollowerActions,
                dexcomShareUploadActions: dexcomShareUploadActions,
                presenter: presenter
            )
        }

        // A screen with one group of settings is named after it, so that section does not repeat the name.
        // The Experimental screen opens with what is on, which its title does not say.
        guard group.sections.count == 1, group != .experimental, let first = models.first else { return models }

        let untitled = SettingsSectionModel(id: first.id) {
            let section = first.section()
            return SettingsSection(footer: section.footer, footerIndicator: section.footerIndicator, rows: section.rows)
        }
        return [untitled] + models.dropFirst()
    }

    private static func makeSectionModels(
        _ section: SettingsRootSection,
        coreDataManager: CoreDataManager?,
        selectedFollowerActions: SelectedFollowerActions,
        dexcomShareUploadActions: DexcomShareUploadActions,
        presenter: SettingsActionPresenter
    ) -> [SettingsSectionModel] {
        let viewModel = section.viewModel(
            coreDataManager: coreDataManager,
            selectedFollowerActions: selectedFollowerActions,
            dexcomShareUploadActions: dexcomShareUploadActions
        )

        configure(viewModel: viewModel, presenter: presenter)

        if section == .advanced, let advanced = viewModel as? SettingsViewDevelopmentSettingsViewModel {
            let groups: [SettingsViewDevelopmentSettingsRowGroup] = [.advanced, .issueReporting, .advancedOptions]
            return groups.enumerated().map { offset, group in
                let provider = offset == 0 ? advanced
                    : SettingsViewDevelopmentSettingsViewModel(rowGroup: group)
                configure(viewModel: provider, presenter: presenter)
                let id = section.rawValue * 10 + offset
                return SettingsSectionModel(id: id) {
                    SettingsSection(title: offset == 0 ? provider.sectionTitle() : nil,
                                    iconSymbolName: offset == 0 ? section.iconSymbolName : nil,
                                    rows: provider.settingsRows(sectionID: id))
                }
            }
        }

        if let dataSourceViewModel = viewModel as? SettingsViewDataSourceSettingsViewModel {
            let sectionIDBase = section.rawValue * 10

            return dataSourceViewModel.settingsSections(sectionIDBase: sectionIDBase).indices.map { offset in
                let sectionID = sectionIDBase + offset

                return SettingsSectionModel(id: sectionID) {
                    let settingsSection = dataSourceViewModel.settingsSections(sectionIDBase: sectionIDBase)[offset]

                    return SettingsSection(
                        title: settingsSection.title,
                        iconSymbolName: offset == 0 ? section.iconSymbolName : nil,
                        footer: settingsSection.footer,
                        rows: settingsSection.rows
                    )
                }
            }
        }

        if section == .sharingAndServices, let services = viewModel as? SettingsViewGroupedSettingsViewModel {
            let usesM5Stack = coreDataManager.map { BLEPeripheralAccessor(coreDataManager: $0).getBLEPeripherals().contains { $0.m5Stack != nil } } ?? false
            return SharingOverview.sections(of: services, sectionIDBase: section.rawValue * 10, usesM5Stack: usesM5Stack,
                                            dexcomShareUploadState: dexcomShareUploadActions.state)
        }

        if section == .experimental, let themes = viewModel as? SettingsViewGroupedSettingsViewModel {
            return ExperimentalOverview.sections(of: themes, sectionIDBase: section.rawValue * 10)
        }

        if let dataManagement = viewModel as? SettingsViewDataManagementSettingsViewModel {
            return SettingsViewDataManagementSettingsViewModel.Group.allCases.enumerated().map { offset, group in
                SettingsSectionModel(id: section.rawValue * 10 + offset) { dataManagement.section(group) }
            }
        }

        let sectionID = section.rawValue * 10

        return [SettingsSectionModel(id: sectionID) {
            guard let nativeProvider = viewModel as? SettingsNativeSectionProvider else {
                fatalError("Settings view model must provide a native Settings section")
            }

            let settingsSection = nativeProvider.settingsSection(sectionID: sectionID)

            return SettingsSection(
                title: settingsSection.title,
                iconSymbolName: section.iconSymbolName,
                footer: settingsSection.footer,
                rows: settingsSection.rows
            )
        }]
    }

    /// Builds the M5Stack child sections from their existing section providers.
    static func makeM5StackSections(presenter: SettingsActionPresenter) -> [SettingsSectionModel] {
        M5StackSettingsSection.allCases.map { section in
            let viewModel = section.viewModel(coreDataManager: nil)
            configure(viewModel: viewModel, presenter: presenter)

            return SettingsSectionModel(id: section.rawValue) {
                guard let nativeProvider = viewModel as? SettingsNativeSectionProvider else {
                    fatalError("M5Stack Settings view model must provide a native Settings section")
                }

                return nativeProvider.settingsSection(sectionID: section.rawValue)
            }
        }
    }

    /// Builds section models from existing native section providers. This is the
    /// common path for grouped Settings screens, where a simple parent row can
    /// open one or more existing sections without moving their logic.
    static func makeSections(
        providers: [SettingsNativeSectionProvider],
        presenter: SettingsActionPresenter
    ) -> [SettingsSectionModel] {
        providers.enumerated().map { offset, viewModel in
            configure(viewModel: viewModel, presenter: presenter)

            return SettingsSectionModel(id: offset) {
                viewModel.settingsSection(sectionID: offset)
            }
        }
    }

    /// Connects view-model message and row-reload callbacks to the Settings presenter.
    static func configure(viewModel: SettingsViewModelProtocol, presenter: SettingsActionPresenter) {
        viewModel.storeMessageHandler { title, message in
            DispatchQueue.main.async {
                presenter.showMessage(title: title, message: message)
            }
        }

        viewModel.storeRowReloadClosure { _ in
            DispatchQueue.main.async {
                presenter.objectWillChange.send()
            }
        }

        viewModel.storeSectionReloadClosure {
            DispatchQueue.main.async {
                presenter.objectWillChange.send()
            }
        }
    }
}

enum M5StackSettingsSection: Int, CaseIterable, SettingsProtocol {
    case general
    case bluetooth

    /// Creates the M5Stack Settings view model for the selected subsection.
    /// The unused Core Data parameter is kept so this enum still matches SettingsProtocol.
    func viewModel(coreDataManager: CoreDataManager?) -> SettingsViewModelProtocol {
        switch self {
        case .general:
            return SettingsViewM5StackGeneralSettingsViewModel()
        case .bluetooth:
            return SettingsViewM5StackBluetoothSettingsViewModel()
        }
    }
}
