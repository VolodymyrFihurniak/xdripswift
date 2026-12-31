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
// providers. SettingsRootSection defines the
// order of the top-level Settings sections, and each case creates the view model
// that owns that section. The view model then exposes its SwiftUI rows through
// settingsRows(sectionID:), which should be near the top of the view model file so
// the row order, row ids and visibility rules are easy to inspect.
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
            dexcomShareUploadActions: dexcomShareUploadActions,
            presenter: presenter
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
        .colorScheme(.dark)
        .onAppear {
            UserDefaults.standard.showDeveloperSettings = false
            listModel.reload(.all)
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
            SettingsScreenDestinationView(settingsScreen: settingsScreen, presenter: presenter)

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
            TroubleshootingLogView(coreDataManager: coreDataManager)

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
        .background(ConstantsUI.listBackGroundColor.ignoresSafeArea())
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

    init(settingsScreen: SettingsScreen, presenter: SettingsActionPresenter) {
        self.presenter = presenter
        self.introduction = settingsScreen.introduction
        self.title = settingsScreen.title
        self.onlineHelpTopic = settingsScreen.onlineHelpTopic
        self.toolbarActions = settingsScreen.toolbarActions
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
        AlertsSettingsView(viewModel: viewModel) { request in
            router.show(.alertEditor(.edit(
                alertEntry: request.alertEntry,
                minimumStart: request.minimumStart,
                maximumStart: request.maximumStart
            ), viewModel))
        }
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

/// Displays the root Settings sections supplied by `SettingsListModel`, with a search field that
/// finds rows on every screen reachable from here (JugglucoNG settings search).
struct SettingsView: View {
    @ObservedObject var listModel: SettingsListModel
    @ObservedObject var presenter: SettingsActionPresenter
    @State private var query = ""
    @State private var searchIndex: [SettingsSearchEntry]?

    var body: some View {
        Group {
            if SettingsSearchIndex.words(query).isEmpty {
                SettingsListView(
                    listModel: listModel,
                    presenter: presenter,
                    title: Texts_SettingsView.screenTitle,
                    titleDisplayMode: .large,
                    headerView: { AnyView(SettingsAppBannerView()) }
                )
            } else {
                SettingsSearchResultsView(results: SettingsSearchIndex.matches(searchIndex ?? [], query: query)) { entry in
                    query = ""
                    if !entry.screens.isEmpty { presenter.show(settingsScreens: entry.screens) }
                }
            }
        }
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .automatic), prompt: Texts_SettingsView.searchPrompt)
        .onChange(of: query) { _, newValue in
            // Built once per search, so it reflects the settings as they are now.
            if SettingsSearchIndex.words(newValue).isEmpty {
                searchIndex = nil
            } else if searchIndex == nil {
                searchIndex = SettingsSearchIndex.build(sections: listModel.sections, presenter: presenter)
            }
        }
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
    static let maximumDepth = 4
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
            for row in section.rows where row.isVisible && !row.title.isEmpty {
                // Unique even when one section is shown on two screens.
                let id = String(entries.count) + "|" + (location + [row.id]).joined(separator: "/")
                if case let .settingsScreen(makeScreen) = row.action {
                    let screen = makeScreen()
                    entries.append(SettingsSearchEntry(id: id, title: row.title, location: place, screens: screens + [screen]))
                    if depth < maximumDepth {
                        walk(sections: screen.makeSections(presenter), location: location + [screen.title], screens: screens + [screen],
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
        .navigationTitle(Texts_SettingsView.screenTitle)
    }
}

private struct SettingsAppBannerView: View {
    var body: some View {
        HStack(spacing: 18) {
            appIcon

            VStack(alignment: .leading, spacing: 4) {
                Text(ConstantsHomeView.applicationName)
                    .font(.title3)
                    .fontWeight(.bold)
                    .foregroundStyle(Color(.colorPrimary))

                Text(Texts_SettingsView.appBannerVersion(appVersion))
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
            return SettingsViewGroupedSettingsViewModel.glucoseDisplay()
        case .alertsAndNotifications:
            return SettingsViewGroupedSettingsViewModel.alertsAndNotifications()
        case .sharingAndServices:
            return SettingsViewGroupedSettingsViewModel.sharingAndServices(dexcomShareUploadActions: dexcomShareUploadActions, coreDataManager: coreDataManager)
        case .dataManagement:
            return SettingsViewDataManagementSettingsViewModel(coreDataManager: coreDataManager)
        case .troubleshooting:
            // Consumer troubleshooting remains visible in the root menu. Developer e-mail reports
            // are intentionally exposed only by Show Advanced in the Advanced Settings section.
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

    static func glucoseDisplay() -> SettingsViewGroupedSettingsViewModel {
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
                            providers: { [SettingsViewHomeScreenSettingsViewModel(rowGroup: .glucoseRanges)] }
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
                                    SettingsViewNightscoutSettingsViewModel(rowGroup: .connectionSettings),
                                    SettingsViewNightscoutSettingsViewModel(rowGroup: .actions),
                                    SettingsViewNightscoutSettingsViewModel(rowGroup: .uploadSchedule)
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
            return SettingsIndicator(color: .yellow)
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

@MainActor
enum SettingsListFactory {
    /// Builds the root Settings sections and connects each view model to the presenter.
    static func makeRootSections(
        coreDataManager: CoreDataManager?,
        selectedFollowerActions: SelectedFollowerActions,
        dexcomShareUploadActions: DexcomShareUploadActions = .none,
        presenter: SettingsActionPresenter
    ) -> [SettingsSectionModel] {
        SettingsRootSection.allCases.flatMap { section -> [SettingsSectionModel] in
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

                return (0 ..< 2).map { offset in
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
