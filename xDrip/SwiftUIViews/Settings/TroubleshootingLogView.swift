import Combine
import SwiftUI
import UIKit

/// Main-actor bridge between the queue-confined store and SwiftUI.
///
/// The store posts only after a useful record changes. Observing on the main queue gives an already
/// open screen live updates without exposing the store's mutable cache or file queue to the view.
@MainActor
final class TroubleshootingLogViewModel: ObservableObject {
    @Published private(set) var report: TroubleshootingLogReportBuilder
    @Published private(set) var reportText: String?
    @Published private(set) var digest = ActivityDigest()

    private let reportQueue = DispatchQueue(label: "com.faifly.xdrip.troubleshooting-report", qos: .userInitiated)
    private var reloadInProgress = false
    private var reloadRequested = false

    private let store: TroubleshootingLogStore
    private let appInfoProvider: () -> TroubleshootingLogAppInfo
    private var changeObserver: NSObjectProtocol?

    init(
        store: TroubleshootingLogStore = .shared,
        appInfoProvider: @escaping () -> TroubleshootingLogAppInfo = { .current() }
    ) {
        self.store = store
        self.appInfoProvider = appInfoProvider
        report = TroubleshootingLogReportBuilder(
            entries: [], usesMgDl: UserDefaults.standard.bloodGlucoseUnitIsMgDl,
            appInfo: appInfoProvider(), generatedAt: Date(), timeZone: .current
        )
        // Snapshotting waits behind queued store writes. Do that work and export formatting away
        // from main so opening or resuming an overnight Activity Log cannot block scene updates.
        reload()
        changeObserver = NotificationCenter.default.addObserver(
            forName: .troubleshootingLogDidChange,
            object: store,
            queue: .main
        ) { [weak self] _ in
            // NotificationCenter's closure is not actor-annotated even when its delivery queue is
            // `.main`. Make the actor hop explicit so future strict-concurrency builds preserve the
            // same guarantee rather than relying on an implementation detail of the callback queue.
            Task { @MainActor [weak self] in
                self?.reload()
            }
        }
    }

    deinit {
        if let changeObserver {
            NotificationCenter.default.removeObserver(changeObserver)
        }
    }

    func reload() {
        // Coalesce live updates while a report is being built. At most one follow-up snapshot is
        // needed, and an older build must never overwrite a newer snapshot or its export text.
        guard !reloadInProgress else {
            reloadRequested = true
            return
        }
        reloadInProgress = true
        let store = store
        // Configuration can query main-context Core Data, so capture it before crossing queues.
        let appInfo = appInfoProvider()
        let usesMgDl = UserDefaults.standard.bloodGlucoseUnitIsMgDl
        let timeZone = TimeZone.current
        reportQueue.async(execute: DispatchWorkItem { [weak self] in
            let report = TroubleshootingLogReportBuilder(
                entries: store.snapshot(), usesMgDl: usesMgDl, appInfo: appInfo,
                generatedAt: Date(), timeZone: timeZone
            )
            let text = report.reportText
            let digest = ActivityDigest(entries: report.entries, now: report.generatedAt, usesMgDl: usesMgDl, otherText: report.message(for:))
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.report = report
                self.reportText = text
                self.digest = digest
                self.reloadInProgress = false
                if self.reloadRequested {
                    self.reloadRequested = false
                    self.reload()
                }
            }
        })
    }
}

/// Consumer-facing view of the safe activity history.
///
/// Every retained troubleshooting entry is available, with an optional presentation-only text
/// filter over the same controlled sentence shown in each row. The typed query is applied only when
/// the user submits Search so the keyboard can be dismissed before they read the results. Copy and
/// Share deliberately retain the complete report so a temporary screen filter cannot silently
/// produce incomplete support information. App and device information remains export-only, and
/// developer trace attachments remain on the parent Troubleshooting screen and are never read here.
struct TroubleshootingLogView: View {
    @StateObject private var viewModel: TroubleshootingLogViewModel
    @State private var copied = false
    @StateObject private var sharing = ActivityLogSharing()
    @State private var filterText = ""
    @State private var appliedFilterText = ""
    @FocusState private var filterFieldIsFocused: Bool

    init(
        store: TroubleshootingLogStore = .shared,
        coreDataManager: CoreDataManager? = nil
    ) {
        _viewModel = StateObject(wrappedValue: Self.makeViewModel(store: store, coreDataManager: coreDataManager))
    }

    /// The model of this log and of the summary that opens it.
    static func makeViewModel(store: TroubleshootingLogStore = .shared, coreDataManager: CoreDataManager?) -> TroubleshootingLogViewModel {
        // Reuse the production cadence detector instead of guessing from a source name. This
        // manager instance is read-only in this view: the report asks it only for recent cadence,
        // so opening Activity Log cannot reprocess or otherwise modify glucose history.
        let bgPostProcessingManager = coreDataManager.map {
            BgPostProcessingManager(coreDataManager: $0, nightscoutSyncManager: nil, healthKitManager: nil)
        }
        return TroubleshootingLogViewModel(
            store: store,
            appInfoProvider: {
                // Read the complete active Dexcom context for each report snapshot. Both channel
                // accessors apply their default in memory without materializing it merely by
                // opening this view. G6 has no disposable sensor code, while G7-family sensors add
                // the scanned code that was used for Primary authentication.
                let dexcomContext = coreDataManager.flatMap { coreDataManager in
                    let activePeripheral = BLEPeripheralAccessor(coreDataManager: coreDataManager)
                        .getBLEPeripherals()
                        .first(where: { $0.shouldconnect && ($0.dexcomG5 != nil || $0.dexcomG7 != nil) })

                    if let dexcomG5 = activePeripheral?.dexcomG5 {
                        return TroubleshootingDexcomContext(
                            useOtherApp: dexcomG5.useOtherApp,
                            bluetoothChannel: TroubleshootingDexcomBluetoothChannel(
                                dexcomG5.effectiveDexcomG6BluetoothSlot()
                            ),
                            sensorCode: nil,
                            voltageA: Int(dexcomG5.voltageA),
                            voltageB: Int(dexcomG5.voltageB),
                            batteryFamily: .g5
                        )
                    }
                    if let dexcomG7 = activePeripheral?.dexcomG7 {
                        return TroubleshootingDexcomContext(
                            useOtherApp: dexcomG7.useOtherApp,
                            bluetoothChannel: TroubleshootingDexcomBluetoothChannel(
                                dexcomG7.effectiveDexcomG7BluetoothSlot()
                            ),
                            sensorCode: dexcomG7.sensorCode,
                            voltageA: Int(dexcomG7.voltageA),
                            voltageB: Int(dexcomG7.voltageB),
                            batteryFamily: .g7
                        )
                    }
                    return nil
                }
                return .current(
                    currentSourceCanUseFiveMinuteReadings: bgPostProcessingManager?.currentSourceCanUseFiveMinuteReadings(),
                    dexcomContext: dexcomContext
                )
            }
        )
    }

    var body: some View {
        // Filtering formats every candidate through the same controlled report sentence. Capture the
        // grouped result once per body update so an empty-state check does not repeat that work.
        let visibleDayGroups = dayGroups

        VStack(spacing: 0) {
            filterField

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    if viewModel.reportText == nil {
                        ProgressView().frame(maxWidth: .infinity)
                    } else if report.entries.isEmpty {
                        emptyState
                    } else if visibleDayGroups.isEmpty {
                        noResultsState
                    } else {
                        ForEach(visibleDayGroups) { group in
                            daySection(group)
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .background(ConstantsUI.listBackGroundColor.ignoresSafeArea())
        // The parent destination is already named Troubleshooting. Naming the viewer Activity Log
        // preserves that hierarchy instead of repeating "Troubleshooting" on consecutive screens.
        .navigationTitle(Texts_SettingsView.activityLogSectionTitle)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .navigationBarTrailing) {
                OnlineHelpButton(topic: .activityLog)

                Button(action: copyReport) {
                    Image(systemName: copied ? "checkmark" : "doc.on.doc")
                }
                .tint(ConstantsAppColors.toolbarAction)
                .accessibilityLabel(copied ? "Copied" : "Copy Troubleshooting Log")
                .disabled(viewModel.reportText == nil)

                Button { sharing.share(viewModel.reportText) } label: {
                    Image(systemName: "square.and.arrow.up")
                }
                .tint(ConstantsAppColors.toolbarAction)
                .accessibilityLabel("Share Troubleshooting Log")
                .disabled(viewModel.reportText == nil || sharing.isBusy)
            }
        }
        .modifier(ActivityLogSharePresentation(sharing: sharing))
        .onAppear(perform: viewModel.reload)
        .onDisappear { sharing.cancel() }
    }

    /// Lives outside the `ScrollView` so the user can always refine or clear the query, including
    /// when the submitted text matches no entries. Editing does not repeatedly rebuild a covered
    /// list. The keyboard Search action applies the completed query and then reveals the results.
    private var filterField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(Color(.colorSecondary))
                .accessibilityHidden(true)

            TextField(Texts_SettingsView.activityLogFilterPlaceholder, text: $filterText)
                .textInputAutocapitalization(.never)
                .disableAutocorrection(true)
                .submitLabel(.search)
                .focused($filterFieldIsFocused)
                .onSubmit(applyFilter)
                .onChange(of: filterText) { newValue in
                    // Clearing the field has only one useful interpretation, so restore the complete
                    // list immediately instead of requiring Search to submit an empty query.
                    if newValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        appliedFilterText = ""
                    }
                }
        }
        .padding(.horizontal, 12)
        .frame(minHeight: 40)
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .padding(.horizontal, 16)
        .padding(.top, 12)
    }

    private func applyFilter() {
        appliedFilterText = filterText.trimmingCharacters(in: .whitespacesAndNewlines)
        filterFieldIsFocused = false
    }

    /// Single wording source for visible rows and both complete export actions.
    ///
    /// The filter derives matches from `message(for:)` without replacing this builder's full entry
    /// list. `appInfo` is supplied even though it is export-only because Copy and Share place that
    /// context at the top of the plain text sent to support.
    private var report: TroubleshootingLogReportBuilder {
        viewModel.report
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "text.page")
                .font(.system(size: 34, weight: .light))
                .foregroundStyle(Color(.colorTertiary))

            Text("No troubleshooting information was recorded during the previous 24 hours.")
                .multilineTextAlignment(.center)
                .foregroundStyle(Color(.colorSecondary))
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 36)
        .accessibilityElement(children: .combine)
    }

    /// Distinguishes a valid search with no matches from an Activity Log that has no retained history.
    /// Keep this intentionally brief and visually consistent with native unavailable-content states.
    private var noResultsState: some View {
        VStack(spacing: 12) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 34, weight: .light))
                .foregroundStyle(Color(.colorTertiary))

            Text(Texts_SettingsView.activityLogNoResults)
                .multilineTextAlignment(.center)
                .foregroundStyle(Color(.colorSecondary))
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 36)
        .accessibilityElement(children: .combine)
    }

    /// Groups the newest-first visible entries without changing their order inside each local day.
    private var dayGroups: [TroubleshootingLogDayGroup] {
        var groups = [TroubleshootingLogDayGroup]()
        let calendar = Calendar.current

        for entry in report.entries(matching: appliedFilterText) {
            let day = calendar.startOfDay(for: entry.timestamp)
            if groups.last?.day == day {
                groups[groups.count - 1].entries.append(entry)
            } else {
                groups.append(TroubleshootingLogDayGroup(day: day, entries: [entry]))
            }
        }
        return groups
    }

    private func daySection(_ group: TroubleshootingLogDayGroup) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if let first = group.entries.first {
                Text(report.dayText(for: first))
                    .font(.headline)
                    .foregroundStyle(Color(.colorPrimary))
                    .padding(.horizontal, 4)
                    .padding(.bottom, 8)
            }

            // A day can contain thousands of readings. Keep its rows lazy as well as the outer
            // day list so resuming this screen formats only the rows needed for the visible area.
            LazyVStack(spacing: 0) {
                ForEach(Array(group.entries.enumerated()), id: \.element.id) { index, entry in
                    troubleshootingRow(entry)
                    if index < group.entries.count - 1 {
                        Divider().padding(.leading, 8)
                    }
                }
            }
            .background(Color(.secondarySystemGroupedBackground))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }

    private func troubleshootingRow(_ entry: TroubleshootingLogEntry) -> some View {
        // These items deliberately use SwiftUI's standard HStack spacing. Fixed icon and timestamp
        // columns introduced invisible trailing space inside both views, which made the row appear
        // to have several unrelated gaps even though its declared stack spacing was small.
        HStack(alignment: .firstTextBaseline) {
            // Temporarily hide the semantic row symbol while evaluating the denser text-first layout.
            // Keep the mapping below intact so restoring the symbols after device testing is trivial.
//            Image(systemName: symbol(for: entry))
//                .font(compactRowFont.weight(.semibold))
//                .foregroundStyle(color(for: entry))

            Text(report.timeText(for: entry))
                .font(compactRowFont.monospacedDigit())
                .foregroundStyle(Color(.colorSecondary))

            Text(report.message(for: entry))
                .font(compactRowFont)
                .foregroundStyle(Color(.colorPrimary))
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 7)
        .accessibilityElement(children: .combine)
        // VoiceOver receives the same controlled sentence as Copy and Share, with the visual columns
        // combined into one natural utterance.
        .accessibilityLabel("\(report.timeText(for: entry)), \(report.message(for: entry))")
    }

    /// A semantic caption keeps the visible timestamp and message compact while continuing to follow
    /// the user's Dynamic Type setting. No fixed widths are imposed, so scaling cannot create
    /// artificial whitespace. The hidden symbol uses this same font when enabled again.
    private var compactRowFont: Font { .caption }

    private func symbol(for entry: TroubleshootingLogEntry) -> String {
        switch entry.kind {
        case .glucoseAccepted: return "drop.fill"
        case let .bluetooth(activity):
            switch activity {
            case .connectionFailed, .connectionTimedOut, .poweredOff, .unauthorized, .pairingFailed:
                return "antenna.radiowaves.left.and.right.slash"
            case .scanning, .connecting, .connected, .connectionRestored, .disconnected,
                 .pairingRequested, .pairingSucceeded:
                return "antenna.radiowaves.left.and.right"
            }
        case .bluetoothDevice: return "antenna.radiowaves.left.and.right"
        case .cgm: return "sensor.tag.radiowaves.forward.fill"
        case let .follower(_, activity):
            switch activity {
            case .loginStarted: return "person.crop.circle"
            case .loginSucceeded, .recovered: return "person.crop.circle.badge.checkmark"
            case .loginFailed: return "person.crop.circle.badge.xmark"
            case .loggedOut: return "rectangle.portrait.and.arrow.right"
            case .sessionExpired: return "person.crop.circle.badge.clock"
            case .downloadStarted, .downloadSucceeded, .downloadFailed, .noReadings, .retryScheduled:
                return "network"
            }
        case .sensor: return "sensor.tag.radiowaves.forward.fill"
        case .sensorLabelScan: return "barcode.viewfinder"
        case .sensorNoise: return "waveform.path.ecg"
        case .sensorHealthAlert: return "exclamationmark.triangle.fill"
        case .transmitterReadSuccess: return "antenna.radiowaves.left.and.right"
        case let .dexcomBattery(_, status, _, _):
            return dexcomBatterySystemName(status: status)
        case .calibrationAccepted, .transmitterCalibration: return "scope"
        case let .alert(_, activity):
            return activity == .notificationsDenied || activity == .suppressedBySnooze || activity == .notificationDismissed || activity == .disabled ? "bell.slash.fill" : "bell.fill"
        case let .integration(.watch, activity):
            switch activity {
            case .failed, .permissionDenied:
                return "exclamationmark.applewatch"
            case .succeeded, .recovered:
                // The checked Watch symbol requires iOS 17. The event text still describes success on iOS 16.
                if #available(iOS 17.0, *) {
                    return "checkmark.applewatch"
                }
                return "applewatch"
            case .started, .noData, .restarted, .ended:
                return "applewatch"
            }
        case let .integration(name, _):
            switch name {
            case .nightscout, .nightscoutImport, .nightscoutBackfill: return "cloud.fill"
            case .healthKit: return "heart.text.square.fill"
            case .liveActivity: return "iphone"
            case .calendar: return "calendar"
            case .contactImage: return "person.crop.circle"
            case .dexcomShareUpload, .dexcomShareUploadAccount: return "icloud.and.arrow.up"
            case .osAid: return "arrow.left.arrow.right"
            case .watch: return "applewatch"
            }
        case .heartbeatReceived: return "heart.circle.fill"
        case let .configuration(activity):
            switch activity {
            case .modeChanged: return "person.2.fill"
            case .followerSourceChanged: return "arrow.triangle.branch"
            case .cgmSourceChanged, .cgmSourceDisconnected: return "sensor.tag.radiowaves.forward.fill"
            case .keepAliveChanged: return "gearshape.2.fill"
            case .dexcomConnectionModeChanged: return "person.2.fill"
            case .dexcomBluetoothChannelChanged: return "antenna.radiowaves.left.and.right"
            case .therapySourceChanged: return "cross.case.fill"
            case .liveActivityChanged: return "iphone"
            case .dexcomShareUploadChanged: return "icloud.and.arrow.up"
            case .aidFollowerChanged: return "waveform.path.ecg"
            case .patientAliasChanged: return "person.text.rectangle.fill"
            case .credentialChanged: return "key.fill"
            case .followerVersionChanged: return "number.circle.fill"
            case .postProcessingWarningAcknowledged, .postProcessingSettings: return "waveform.path.ecg.rectangle"
            case .heartbeatSubscriptionsChanged: return "antenna.radiowaves.left.and.right"
            }
        case let .dataManagement(activity):
            switch activity {
            case .deletionCompleted, .cleanupCompleted: return "trash.fill"
            case .automaticCleanupChanged, .retentionChanged, .backupCreated, .backupRestored: return "externaldrive.fill"
            case .operationFailed: return "externaldrive.badge.exclamationmark"
            }
        case let .glucoseManagement(activity):
            switch activity {
            case .changed: return "pencil"
            case .deleted: return "trash.fill"
            }
        case let .novoPen(activity):
            switch activity {
            case .scan, .scanFailed, .penNotRegistered: return "wave.3.forward.circle"
            case .added: return "plus.circle.fill"
            case .forgotten: return "trash.fill"
            case .typeChanged, .insulinChanged: return "pencil"
            }
        case let .treatment(activity):
            switch activity {
            case .added: return "plus.circle.fill"
            case .edited: return "pencil"
            case .deleted: return "trash.fill"
            }
        case .app: return "text.document"
        case .previousRunEnded: return "arrow.clockwise.circle"
        case .systemExits: return "memorychip"
        case .systemHangs: return "hourglass"
        }
    }

    /// Uses the same modern battery symbols as the device details view while retaining its existing
    /// fallback names for iOS 16. This keeps older supported phones readable instead of requesting
    /// an SF Symbol that did not exist on their system version.
    private func dexcomBatterySystemName(status: DexcomBatteryStatus) -> String {
        if #available(iOS 17.0, *) {
            switch status {
            case .unknown, .red: return "battery.0percent"
            case .yellow: return "battery.25percent"
            case .green: return "battery.100percent"
            }
        }

        switch status {
        case .unknown, .red: return "minus.plus.batteryblock.slash"
        case .yellow: return "minus.plus.batteryblock"
        case .green: return "minus.plus.batteryblock.fill"
        }
    }

    private func color(for entry: TroubleshootingLogEntry) -> Color {
        switch entry.kind {
        case let .bluetooth(activity) where [.connectionFailed, .connectionTimedOut, .poweredOff, .unauthorized, .pairingFailed].contains(activity):
            return .orange
        case let .cgm(_, activity) where [
            .nfcScanFailed, .nfcScanTimedOut, .nfcUnavailable, .authenticationFailed, .recoveryRequired,
            .credentialsUnavailable, .accountLookupFailed, .sensorCheckRequired
        ].contains(activity):
            return .orange
        case let .follower(_, activity) where activity == .loginFailed || activity == .downloadFailed:
            return .orange
        case let .integration(_, activity) where activity == .failed || activity == .permissionDenied:
            return .orange
        case .novoPen(.scanFailed), .novoPen(.penNotRegistered), .novoPen(.scan(_, _, false, _, _)):
            return .orange
        case .previousRunEnded(cause: .unexplained, lastActivity: _), .systemExits, .systemHangs:
            return .orange
        case .sensorLabelScan(.failed):
            return .orange
        case let .alert(_, activity) where activity == .notificationsDenied:
            return .orange
        case .dataManagement(.operationFailed):
            return .orange
        case let .calibrationAccepted(_, readiness):
            switch readiness?.overall {
            case .good: return ConstantsAppColors.normal
            case .caution: return ConstantsAppColors.caution
            case .bad: return ConstantsAppColors.urgent
            case nil: return ConstantsAppColors.navigationTint
            }
        case let .transmitterCalibration(activity):
            switch activity {
            case .processing, .completedHigh: return ConstantsAppColors.normal
            case .completedLow: return ConstantsAppColors.caution
            case .rejected, .notPermitted: return ConstantsAppColors.urgent
            }
        case let .dexcomBattery(_, status, _, _):
            switch status {
            case .unknown: return ConstantsAppColors.navigationTint
            case .green: return ConstantsAppColors.normal
            case .yellow: return ConstantsAppColors.caution
            case .red: return ConstantsAppColors.urgent
            }
        default:
            return ConstantsAppColors.navigationTint
        }
    }

    private func copyReport() {
        // Copy and Share use the same complete text prepared with the visible snapshot. Neither
        // action should format thousands of retained entries synchronously on the main thread.
        guard let text = viewModel.reportText else { return }
        UIPasteboard.general.string = text
        copied = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            copied = false
        }
    }
}

/// Lightweight presentation grouping only. It is never persisted as a second history format.
private struct TroubleshootingLogDayGroup: Identifiable {
    let day: Date
    var entries: [TroubleshootingLogEntry]

    var id: Date { day }
}

/// Hands the complete log to the system share sheet, from the log and from its summary.
@MainActor
final class ActivityLogSharing: ObservableObject {
    @Published var reportShare: SettingsReportShare?
    @Published var hasFailed = false
    @Published private var preparation: Task<Void, Never>?
    private var directory: URL?

    var isBusy: Bool { preparation != nil || reportShare != nil }

    func share(_ text: String?) {
        guard let text, preparation == nil else { return }
        preparation = Task {
            defer { preparation = nil }
            let share = await Task.detached(priority: .utility) {
                let attachment = SettingsReportAttachment(name: ConstantsTrace.activityLogFileName, data: Data(text.utf8))
                return try? SettingsIssueReportFiles.createShare([attachment])
            }.value
            if Task.isCancelled {
                if let share { try? FileManager.default.removeItem(at: share.directory) }
            } else if let share {
                directory = share.directory
                reportShare = share
            } else {
                hasFailed = true
            }
        }
    }

    func cancel() { preparation?.cancel() }

    func clear() {
        if let directory { try? FileManager.default.removeItem(at: directory) }
        directory = nil
    }
}

private struct ActivityLogSharePresentation: ViewModifier {
    @ObservedObject var sharing: ActivityLogSharing

    func body(content: Content) -> some View {
        content
            .sheet(item: $sharing.reportShare, onDismiss: sharing.clear) { share in
                SettingsTraceShareView(files: share.files)
            }
            .alert(Texts_Common.warning, isPresented: $sharing.hasFailed) {
                Button(Texts_Common.Ok, role: .cancel) {}
            } message: {
                Text(Texts_SettingsView.reportShareFailed)
            }
    }
}

// MARK: - What happened

/// The texts of the summary of the last day (SettingsViews table, `activity.` keys).
enum ActivityTexts {
    static func text(_ key: String, _ english: String) -> String {
        NSLocalizedString("activity." + key, tableName: "SettingsViews", bundle: .main, value: english, comment: "")
    }
}

enum ActivityTopic: CaseIterable {
    case all, failures, sensor, alarms, exchange

    var title: String {
        switch self {
        case .all: return ActivityTexts.text("topic.all", "All")
        case .failures: return ActivityTexts.text("topic.failures", "Failures")
        case .sensor: return ActivityTexts.text("topic.sensor", "Sensor")
        case .alarms: return ActivityTexts.text("topic.alarms", "Alarms")
        case .exchange: return ActivityTexts.text("topic.exchange", "Sharing")
        }
    }
}

/// One line of the summary: an event, or a run of equal ones.
struct ActivityEvent: Identifiable {
    enum Look { case good, info, alarm, warning, failure }

    let id: UUID
    var start: Date
    var end: Date
    let topic: ActivityTopic
    let look: Look
    let symbolName: String
    var title: String
    var detail: String? = nil
    /// Counts among the failures of the day.
    var isFailure = false
    /// A failure that has not passed yet.
    var isOpen = false
}

/// The log of the last day in a few lines: equal readings folded into one, every failure with how long it lasted,
/// and what is routine left to the full log. Built from the same entries, so it can hold nothing the log does not.
struct ActivityDigest {
    /// A pause between two readings longer than this is a gap: two readings of a five-minute sensor and a little.
    static let gapLimit: TimeInterval = 11 * 60
    /// Bluetooth tries again by itself; only what lasted this long is a failure.
    static let bluetoothPatience: TimeInterval = 5 * 60

    /// Newest first.
    private(set) var events: [ActivityEvent] = []
    /// Of the time since the first reading of the day, the part with readings. Nil without readings.
    private(set) var readingCoverage: Double?
    /// The sensor or the followed service was silent for the whole day.
    private(set) var hasNoReadings = false

    var failures: Int { events.filter { $0.isFailure }.count }
    var openFailures: Int { events.filter { $0.isOpen }.count }

    func events(of topic: ActivityTopic) -> [ActivityEvent] {
        switch topic {
        case .all: return events
        case .failures: return events.filter { $0.isFailure || $0.look == .failure || $0.look == .warning }
        default: return events.filter { $0.topic == topic }
        }
    }

    init() {}

    /// - Parameter entries: newest first, as the store returns them.
    init(entries: [TroubleshootingLogEntry], now: Date, usesMgDl: Bool, otherText: @escaping (TroubleshootingLogEntry) -> String) {
        var builder = Builder(usesMgDl: usesMgDl, otherText: otherText)
        for entry in entries.reversed() { builder.add(entry) }
        builder.finish(now: now)
        events = builder.events.sorted { $0.end > $1.end }
        readingCoverage = builder.coverage(now: now)
        hasNoReadings = builder.lastContact == nil
    }

    static func duration(_ seconds: TimeInterval) -> String {
        ExperimentalSettingsViewModel.minutesText(max(1, Int((seconds / 60).rounded())))
    }

    static func glucose(_ mgDl: Double, usesMgDl: Bool) -> String {
        mgDl.mgDlToMmol(mgDl: usesMgDl).bgValueRounded(mgDl: usesMgDl).bgValueToString(mgDl: usesMgDl)
    }

    // MARK: Building

    private struct Builder {
        let usesMgDl: Bool
        let otherText: (TroubleshootingLogEntry) -> String
        var events: [ActivityEvent] = []
        private var readingRun: (index: Int, count: Int)?
        private var readingTimes: [Date] = []
        /// The last reading that came, also one that was late.
        private(set) var lastContact: Date?
        private var lastGlucoseMgDl: Double?
        /// Failures still going on, by what failed.
        private var open: [String: Int] = [:]
        private var lastAlarm: (kind: Int, index: Int, count: Int)?

        init(usesMgDl: Bool, otherText: @escaping (TroubleshootingLogEntry) -> String) {
            self.usesMgDl = usesMgDl
            self.otherText = otherText
        }

        func coverage(now: Date) -> Double? {
            guard let first = readingTimes.first, now > first else { return nil }
            var missing: TimeInterval = 0
            for (earlier, later) in zip(readingTimes, readingTimes.dropFirst() + [now]) {
                let pause = later.timeIntervalSince(earlier)
                if pause > ActivityDigest.gapLimit { missing += pause }
            }
            return min(max(1 - missing / now.timeIntervalSince(first), 0), 1)
        }

        private mutating func append(_ entry: TroubleshootingLogEntry, _ topic: ActivityTopic, _ look: ActivityEvent.Look, _ symbolName: String,
                                     _ title: String, _ detail: String? = nil, isFailure: Bool = false) {
            events.append(ActivityEvent(id: entry.id, start: entry.timestamp, end: entry.timestamp, topic: topic, look: look, symbolName: symbolName,
                                        title: title, detail: detail, isFailure: isFailure))
            readingRun = nil
        }

        /// Starts a failure, unless the same one is still going on.
        private mutating func fail(_ key: String, _ entry: TroubleshootingLogEntry, _ topic: ActivityTopic, _ symbolName: String, _ title: String, _ detail: String? = nil) {
            guard open[key] == nil else { return }
            append(entry, topic, .warning, symbolName, title, detail, isFailure: true)
            events[events.count - 1].isOpen = true
            open[key] = events.count - 1
        }

        /// Ends the failure with how long it lasted. Returns whether there was one.
        @discardableResult
        private mutating func pass(_ key: String, at date: Date) -> Bool {
            guard let index = open.removeValue(forKey: key) else { return false }
            events[index].isOpen = false
            let lasted = String(format: ActivityTexts.text("lasted", "lasted %@"), ActivityDigest.duration(date.timeIntervalSince(events[index].start)))
            events[index].detail = [events[index].detail, lasted].compactMap { $0 }.joined(separator: ", ")
            return true
        }

        mutating func finish(now: Date) {
            if let last = lastContact, now.timeIntervalSince(last) > ActivityDigest.gapLimit {
                events.append(ActivityEvent(id: UUID(), start: last, end: now, topic: .sensor, look: .failure, symbolName: "exclamationmark.triangle.fill",
                                            title: String(format: ActivityTexts.text("gapNow", "No readings for %@"), ActivityDigest.duration(now.timeIntervalSince(last))),
                                            detail: ActivityTexts.text("still", "still going on"), isFailure: true, isOpen: true))
            }
            // Bluetooth that was back soon, or has been away only for a moment, is not worth a line.
            if let index = open["bluetooth"], now.timeIntervalSince(events[index].start) < ActivityDigest.bluetoothPatience { drop(index) }
            events.removeAll { $0.id == Self.dropped }
            for index in events.indices where events[index].isOpen && events[index].detail == nil {
                events[index].detail = ActivityTexts.text("still", "still going on")
            }
        }

        private static let dropped = UUID()

        private mutating func drop(_ index: Int) {
            let event = events[index]
            events[index] = ActivityEvent(id: Self.dropped, start: event.start, end: event.end, topic: event.topic, look: .info, symbolName: "", title: "")
        }

        private mutating func bluetoothIsBack(at date: Date) {
            guard let index = open["bluetooth"] else { return }
            if date.timeIntervalSince(events[index].start) < ActivityDigest.bluetoothPatience {
                open["bluetooth"] = nil
                drop(index)
            } else {
                pass("bluetooth", at: date)
            }
        }

        private mutating func reading(_ mgDl: Double, _ entry: TroubleshootingLogEntry, measuredAt: Date, isBackfill: Bool) {
            lastGlucoseMgDl = mgDl
            lastContact = entry.timestamp
            // Readings that come disprove a lost connection, also where the log has no line for its return.
            if !isBackfill { bluetoothIsBack(at: entry.timestamp) }
            if !isBackfill, let last = readingTimes.last, entry.timestamp.timeIntervalSince(last) > ActivityDigest.gapLimit {
                append(entry, .sensor, .failure, "exclamationmark.triangle.fill",
                       String(format: ActivityTexts.text("gap", "%@ without readings"), ActivityDigest.duration(entry.timestamp.timeIntervalSince(last))),
                       String(format: ActivityTexts.text("gapBack", "they came back by themselves at %@"), entry.timestamp.formatted(date: .omitted, time: .shortened)),
                       isFailure: true)
                events[events.count - 1].start = last
            }
            if !isBackfill { readingTimes.append(entry.timestamp) }
            if let run = readingRun {
                readingRun = (run.index, run.count + 1)
                events[run.index].end = entry.timestamp
            } else {
                append(entry, .sensor, .good, "drop.fill", "")
                readingRun = (events.count - 1, 1)
            }
            guard let run = readingRun else { return }
            events[run.index].title = String(format: ActivityTexts.text("readings", "Readings received: %d"), run.count)
            events[run.index].detail = String(format: ActivityTexts.text("lastReading", "the last one %@"), ActivityDigest.glucose(mgDl, usesMgDl: usesMgDl))
        }

        mutating func add(_ entry: TroubleshootingLogEntry) {
            switch entry.kind {
            case let .glucoseAccepted(mgDl, _, measuredAt, _, isBackfill):
                reading(mgDl, entry, measuredAt: measuredAt, isBackfill: isBackfill == true)
            case let .bluetooth(activity): bluetooth(activity, entry)
            case .bluetoothDevice: return
            case let .cgm(source, activity): cgm(source, activity, entry)
            case let .follower(source, activity): follower(source, activity, entry)
            case let .integration(name, activity): integration(name, activity, entry)
            case let .alert(kind, activity): alarm(kind, activity, entry)
            case let .sensor(activity): sensor(activity, entry)
            case .sensorLabelScan(.failed):
                append(entry, .sensor, .warning, "barcode.viewfinder", ActivityTexts.text("labelFailed", "The sensor label was not read"))
            case let .sensorHealthAlert(alert):
                let look: ActivityEvent.Look = alert == .dexcomSensorFailure || alert == .dexcomTransmitterFailure || alert == .libreSensorFailure ? .failure : .warning
                append(entry, .sensor, look, "waveform.path.ecg", Self.healthTitle(alert), isFailure: look == .failure)
            case let .dexcomBattery(source, status, _, _) where status == .red:
                append(entry, .sensor, .warning, "battery.25percent", ActivityTexts.text("transmitterBattery", "The transmitter battery is low"), source.name)
            case let .calibrationAccepted(mgDl, _):
                append(entry, .sensor, .info, "scope", String(format: ActivityTexts.text("calibrated", "Calibrated with %@"), ActivityDigest.glucose(mgDl, usesMgDl: usesMgDl)))
            case .transmitterCalibration(.rejected), .transmitterCalibration(.notPermitted):
                append(entry, .sensor, .warning, "scope", ActivityTexts.text("calibrationRejected", "The transmitter did not take the calibration"))
            case let .previousRunEnded(cause, _): previousRun(cause, entry)
            case let .systemExits(counts, _, _):
                append(entry, .all, .warning, "memorychip", String(format: ActivityTexts.text("exits", "iOS closed the app, times: %d"), counts.total),
                       ActivityTexts.text("iosReport", "from the iOS report of the last days"))
            case let .systemHangs(count, _, _, _):
                append(entry, .all, .warning, "hourglass", String(format: ActivityTexts.text("hangs", "The app froze, times: %d"), count),
                       ActivityTexts.text("iosReport", "from the iOS report of the last days"))
            case let .dataManagement(activity): dataManagement(activity, entry)
            case let .configuration(activity): configuration(activity, entry)
            case let .glucoseManagement(activity):
                if case .deleted = activity {
                    append(entry, .sensor, .info, "trash.fill", ActivityTexts.text("readingDeleted", "A reading was deleted"))
                } else {
                    append(entry, .sensor, .info, "pencil", ActivityTexts.text("readingChanged", "A reading was changed"))
                }
            case .novoPen(.scanFailed), .novoPen(.penNotRegistered):
                append(entry, .exchange, .warning, "wave.3.forward.circle", ActivityTexts.text("pen", "The insulin pen was not read"), otherText(entry))
            case .app, .sensorNoise, .transmitterReadSuccess, .heartbeatReceived, .treatment, .novoPen, .sensorLabelScan, .dexcomBattery, .transmitterCalibration:
                // Routine: the full log has it.
                return
            }
        }

        private mutating func bluetooth(_ activity: TroubleshootingBluetoothActivity, _ entry: TroubleshootingLogEntry) {
            let symbolName = "antenna.radiowaves.left.and.right.slash"
            switch activity {
            case .connected, .connectionRestored: bluetoothIsBack(at: entry.timestamp)
            case .poweredOff: fail("bluetooth", entry, .sensor, symbolName, ActivityTexts.text("bluetoothOff", "Bluetooth is off"))
            case .unauthorized: fail("bluetooth", entry, .sensor, symbolName, ActivityTexts.text("bluetoothDenied", "xDrip may not use Bluetooth"))
            case .connectionFailed, .connectionTimedOut, .pairingFailed:
                fail("bluetooth", entry, .sensor, symbolName, ActivityTexts.text("bluetoothFailed", "No connection to the sensor"))
            case .scanning, .connecting, .disconnected, .pairingRequested, .pairingSucceeded: return
            }
        }

        private mutating func cgm(_ source: TroubleshootingLogSource, _ activity: TroubleshootingCGMActivity, _ entry: TroubleshootingLogEntry) {
            let symbolName = "sensor.tag.radiowaves.forward.fill"
            switch activity {
            case .connected, .authenticationSucceeded, .authenticationRecovered, .credentialsReady, .accountLookupSucceeded, .sensorOkay, .nfcScanSucceeded:
                if activity == .connected { bluetoothIsBack(at: entry.timestamp) }
                pass("cgm." + source.rawValue, at: entry.timestamp)
            case .authenticationFailed, .recoveryRequired, .credentialsUnavailable, .accountLookupFailed:
                fail("cgm." + source.rawValue, entry, .sensor, symbolName, ActivityTexts.text("sensorSignIn", "The sensor did not accept the connection"), source.name)
            case .nfcScanFailed, .nfcScanTimedOut, .nfcUnavailable:
                append(entry, .sensor, .warning, "wave.3.forward.circle", ActivityTexts.text("nfcFailed", "The sensor was not scanned"), source.name)
            case .sensorCheckRequired:
                append(entry, .sensor, .warning, symbolName, ActivityTexts.text("sensorCheck", "The sensor asks to be checked"), source.name)
            case .sensorExpired:
                append(entry, .sensor, .info, symbolName, ActivityTexts.text("sensorEnded", "The sensor's time is over"), source.name)
            case .removed:
                append(entry, .sensor, .info, symbolName, ActivityTexts.text("sensorRemoved", "The sensor was removed"), source.name)
            case .addingStarted, .connectionRequested, .disconnected, .nfcScanStarted, .nfcScanCancelled, .authenticationStarted, .accountLookupStarted,
                 .accountLookupCancelled: return
            }
        }

        private mutating func follower(_ source: TroubleshootingLogSource, _ activity: TroubleshootingFollowerActivity, _ entry: TroubleshootingLogEntry) {
            let key = "follower." + source.rawValue
            switch activity {
            case .sessionExpired where source != .careLink: return // Signs in again by itself.
            case .loginFailed, .sessionExpired:
                fail(key, entry, .exchange, "person.crop.circle.badge.xmark", String(format: ActivityTexts.text("signInFailed", "%@: sign-in failed"), source.name))
            case .downloadFailed:
                fail(key, entry, .exchange, "icloud.slash", String(format: ActivityTexts.text("noAnswer", "%@ did not answer"), source.name))
            case .recovered, .loginSucceeded, .downloadSucceeded:
                back(key, source.name, entry)
            case .loggedOut:
                append(entry, .exchange, .info, "rectangle.portrait.and.arrow.right", String(format: ActivityTexts.text("signedOut", "%@: signed out"), source.name))
            case .downloadStarted, .loginStarted, .noReadings, .retryScheduled: return
            }
        }

        private mutating func back(_ key: String, _ name: String, _ entry: TroubleshootingLogEntry) {
            guard pass(key, at: entry.timestamp) else { return }
            append(entry, .exchange, .good, "checkmark.icloud", String(format: ActivityTexts.text("answersAgain", "%@ answers again"), name))
        }

        private mutating func integration(_ name: TroubleshootingIntegration, _ activity: TroubleshootingIntegrationActivity, _ entry: TroubleshootingLogEntry) {
            let key = "integration." + name.rawValue
            switch activity {
            case .failed: fail(key, entry, .exchange, "icloud.slash", String(format: ActivityTexts.text("noAnswer", "%@ did not answer"), name.name))
            case .permissionDenied: fail(key, entry, .exchange, "lock", String(format: ActivityTexts.text("noPermission", "%@: no permission"), name.name))
            case .succeeded, .recovered: back(key, name.name, entry)
            case .started, .noData, .restarted, .ended: return
            }
        }

        private mutating func alarm(_ rawValue: Int, _ activity: TroubleshootingAlertActivity, _ entry: TroubleshootingLogEntry) {
            switch activity {
            case .raised:
                let name = AlertKind(rawValue: rawValue)?.alertTitle() ?? ""
                let value = lastGlucoseMgDl.map { ActivityDigest.glucose($0, usesMgDl: usesMgDl) + " " + (usesMgDl ? Texts_Common.mgdl : Texts_Common.mmol) }
                if let last = lastAlarm, last.kind == rawValue, events.indices.contains(last.index), entry.timestamp.timeIntervalSince(events[last.index].end) < 3600 {
                    lastAlarm = (rawValue, last.index, last.count + 1)
                    events[last.index].end = entry.timestamp
                    events[last.index].detail = [value, String(format: ActivityTexts.text("times", "times: %d"), last.count + 1)].compactMap { $0 }.joined(separator: ", ")
                    return
                }
                append(entry, .alarms, .alarm, "bell.fill", String(format: ActivityTexts.text("alarm", "Alarm “%@”"), name), value)
                lastAlarm = (rawValue, events.count - 1, 1)
            case let .snoozed(minutes):
                guard let last = lastAlarm, last.kind == rawValue, events.indices.contains(last.index) else { return }
                let snoozed = String(format: ActivityTexts.text("snoozed", "snoozed for %@"), ActivityDigest.duration(TimeInterval(minutes * 60)))
                events[last.index].detail = [events[last.index].detail, snoozed].compactMap { $0 }.joined(separator: ", ")
            case .notificationsDenied:
                append(entry, .alarms, .failure, "bell.slash.fill", ActivityTexts.text("alarmsDenied", "iOS does not show xDrip's alarms"),
                       ActivityTexts.text("alarmsDeniedDetail", "notifications are not allowed"), isFailure: true)
            case .scheduled, .preSnoozed, .notificationDismissed, .disabled, .suppressedBySnooze: return
            }
        }

        private mutating func sensor(_ activity: TroubleshootingSensorActivity, _ entry: TroubleshootingLogEntry) {
            let symbolName = "sensor.tag.radiowaves.forward.fill"
            switch activity {
            case .started, .startedWithCode, .detected:
                append(entry, .sensor, .info, symbolName, ActivityTexts.text("sensorStarted", "Sensor started"))
            case .stopped:
                append(entry, .sensor, .info, symbolName, ActivityTexts.text("sensorStopped", "Sensor stopped"))
            case .notDetected:
                append(entry, .sensor, .warning, symbolName, ActivityTexts.text("sensorMissing", "No sensor was found"))
            case .unusableReading:
                let title = ActivityTexts.text("unusable", "An unusable reading was left out")
                if let last = events.last, last.title == title {
                    events[events.count - 1].end = entry.timestamp
                    return
                }
                append(entry, .sensor, .warning, "drop.triangle", title)
            case .libre3NFC, .libre3ReceiverID, .warmingUp: return
            }
        }

        private mutating func previousRun(_ cause: TroubleshootingRunEndCause, _ entry: TroubleshootingLogEntry) {
            switch cause {
            case .phoneRestarted: append(entry, .all, .info, "arrow.clockwise.circle", ActivityTexts.text("phoneRestarted", "The phone restarted"))
            case .appUpdated: append(entry, .all, .info, "arrow.down.app", ActivityTexts.text("appUpdated", "xDrip was updated"))
            case .unexplained:
                append(entry, .all, .warning, "arrow.clockwise.circle", ActivityTexts.text("appEnded", "xDrip had been closed"),
                       ActivityTexts.text("appEndedDetail", "by iOS, by a crash or by a swipe; it runs again"), isFailure: true)
            }
        }

        private mutating func dataManagement(_ activity: TroubleshootingDataManagementActivity, _ entry: TroubleshootingLogEntry) {
            switch activity {
            case .backupCreated: append(entry, .exchange, .info, "externaldrive.fill", ActivityTexts.text("backupCreated", "A backup was made"))
            case .backupRestored: append(entry, .exchange, .info, "externaldrive.fill", ActivityTexts.text("backupRestored", "A backup was restored"))
            case let .deletionCompleted(itemCount):
                append(entry, .all, .info, "trash.fill", String(format: ActivityTexts.text("deleted", "Records deleted: %d"), itemCount))
            case .operationFailed:
                append(entry, .all, .failure, "externaldrive.badge.exclamationmark", ActivityTexts.text("dataFailed", "Work on the data did not finish"), isFailure: true)
            case .automaticCleanupChanged, .retentionChanged, .cleanupCompleted: return
            }
        }

        private mutating func configuration(_ activity: TroubleshootingConfigurationActivity, _ entry: TroubleshootingLogEntry) {
            let title: String
            switch activity {
            case let .cgmSourceChanged(source): title = String(format: ActivityTexts.text("sourceChanged", "Data now come from %@"), source.name)
            case let .followerSourceChanged(source): title = String(format: ActivityTexts.text("sourceChanged", "Data now come from %@"), source.name)
            case .cgmSourceDisconnected: title = ActivityTexts.text("sourceRemoved", "The sensor was disconnected")
            case let .modeChanged(isMaster):
                title = isMaster ? ActivityTexts.text("master", "This phone now reads the sensor") : ActivityTexts.text("follower", "This phone now follows another one")
            case .postProcessingWarningAcknowledged: return
            default: title = ActivityTexts.text("settings", "Settings were changed")
            }
            // Several changes in one sitting are one line.
            if let last = events.last, last.title == title, entry.timestamp.timeIntervalSince(last.end) < 600 {
                events[events.count - 1].end = entry.timestamp
                return
            }
            append(entry, .all, .info, "gearshape.fill", title)
        }

        private static func healthTitle(_ alert: TroubleshootingSensorHealthAlert) -> String {
            switch alert {
            case .persistentNoise, .dexcomExcessNoise: return ActivityTexts.text("noise", "The sensor is noisy")
            case .possibleFlatline: return ActivityTexts.text("flatline", "The readings do not change")
            case .dexcomTemporarySensorIssue, .dexcomQuestionMarks, .libreTemporarySensorIssue: return ActivityTexts.text("sensorPause", "The sensor paused for a while")
            case .dexcomSensorFailure, .libreSensorFailure: return ActivityTexts.text("sensorFailed", "The sensor failed")
            case .dexcomTransmitterFailure: return ActivityTexts.text("transmitterFailed", "The transmitter failed")
            case .dexcomTransmitterBatteryFailure: return ActivityTexts.text("transmitterBattery", "The transmitter battery is low")
            }
        }
    }
}

extension ActivityDigest {
    /// The day in one sentence.
    var title: String {
        if hasNoReadings { return ActivityTexts.text("summary.noReadings", "No readings in the last 24 hours") }
        return failureTitle
    }

    private var failureTitle: String {
        guard failures > 0 else { return ActivityTexts.text("summary.none", "No failures in the last day") }
        if openFailures > 0 { return String(format: ActivityTexts.text("summary.open", "Failures in the last day: %d, still going on: %d"), failures, openFailures) }
        return String(format: ActivityTexts.text("summary.passed", "Failures in the last day: %d, all over"), failures)
    }

    /// The same for a settings row.
    var shortTitle: String {
        if hasNoReadings { return ActivityTexts.text("summary.shortNoReadings", "no readings in the last 24 hours") }
        return failures > 0 ? String(format: ActivityTexts.text("summary.short", "failures in the last day: %d"), failures)
            : ActivityTexts.text("summary.shortNone", "no failures in the last day")
    }

    /// Under the title: how full the day is, or the failures where the title speaks of the missing readings.
    var coverageText: String? {
        if hasNoReadings { return failures > 0 ? failureTitle : nil }
        // Rounded down, so that 100 % means no gap at all.
        return readingCoverage.map { String(format: ActivityTexts.text("coverage", "readings came for %d%% of the time"), Int($0 * 100)) }
    }

    var color: Color {
        openFailures > 0 ? ConstantsAppColors.urgent : failures > 0 || hasNoReadings ? ConstantsAppColors.caution : ConstantsAppColors.normal
    }
}

/// What happened in the last day: the day in a sentence, topics, and a line for each event. The full log is one tap further.
struct ActivityDigestView: View {
    private let coreDataManager: CoreDataManager?
    @StateObject private var viewModel: TroubleshootingLogViewModel
    @StateObject private var sharing = ActivityLogSharing()
    @State private var topic = ActivityTopic.all

    init(coreDataManager: CoreDataManager?) {
        self.coreDataManager = coreDataManager
        _viewModel = StateObject(wrappedValue: TroubleshootingLogView.makeViewModel(coreDataManager: coreDataManager))
    }

    private struct Day: Identifiable {
        let id: Date
        var events: [ActivityEvent]
    }

    private var days: [Day] {
        var days: [Day] = []
        for event in viewModel.digest.events(of: topic) {
            let day = Calendar.current.startOfDay(for: event.end)
            if days.last?.id == day { days[days.count - 1].events.append(event) } else { days.append(Day(id: day, events: [event])) }
        }
        return days
    }

    var body: some View {
        List {
            if viewModel.reportText == nil {
                Section { ProgressView().frame(maxWidth: .infinity) }
            } else {
                Section { summary }
                Section { chips }
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                let days = days
                if days.isEmpty {
                    Section {
                        Text(viewModel.digest.events.isEmpty ? ActivityTexts.text("empty", "Nothing was recorded in the last 24 hours.")
                             : ActivityTexts.text("emptyTopic", "Nothing on this topic in the last 24 hours."))
                            .foregroundStyle(ConstantsAppColors.secondaryText)
                    }
                }
                ForEach(days) { day in
                    Section(dayTitle(day.id)) {
                        ForEach(day.events) { event in row(event) }
                    }
                }
            }
            Section {
                NavigationLink(ActivityTexts.text("fullLog", "The full log, line by line")) {
                    TroubleshootingLogView(coreDataManager: coreDataManager)
                }
                Button {
                    sharing.share(viewModel.reportText)
                } label: {
                    Label(ActivityTexts.text("share", "Share the log"), systemImage: "square.and.arrow.up")
                }
                .disabled(viewModel.reportText == nil || sharing.isBusy)
            } footer: {
                Text(ActivityTexts.text("footer", "Kept for 24 hours. It holds glucose values, and no account details."))
            }
        }
        .navigationTitle(ActivityTexts.text("title", "What happened"))
        .navigationBarTitleDisplayMode(.large)
        .onlineHelp(.activityLog)
        .modifier(ActivityLogSharePresentation(sharing: sharing))
        .onAppear(perform: viewModel.reload)
        .onDisappear { sharing.cancel() }
    }

    private var summary: some View {
        let digest = viewModel.digest
        return HStack(spacing: 14) {
            Image(systemName: digest.failures > 0 || digest.hasNoReadings ? "exclamationmark.triangle.fill" : "checkmark")
                .font(.title3.weight(.semibold))
                .foregroundStyle(digest.color)
                .frame(width: 44, height: 44)
                .background(digest.color.opacity(0.18), in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(digest.title)
                    .font(.headline)
                    .foregroundStyle(ConstantsAppColors.primaryText)
                if let coverage = digest.coverageText {
                    Text(coverage)
                        .font(.subheadline)
                        .foregroundStyle(ConstantsAppColors.secondaryText)
                }
            }
        }
        .padding(.vertical, 6)
        .accessibilityElement(children: .combine)
    }

    private var chips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(ActivityTopic.allCases, id: \.self) { choice in
                    Button { topic = choice } label: {
                        Text(choice.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(choice == topic ? Color(uiColor: .systemBackground) : ConstantsAppColors.primaryText)
                            .padding(.horizontal, 14)
                            .frame(minHeight: 36)
                            .background(choice == topic ? ConstantsAppColors.primaryText : Color(uiColor: .secondarySystemGroupedBackground), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(choice == topic ? .isSelected : [])
                }
            }
        }
    }

    private func dayTitle(_ day: Date) -> String {
        let date = day.formatted(.dateTime.day().month(.wide))
        if Calendar.current.isDateInToday(day) { return String(format: ActivityTexts.text("today", "Today, %@"), date) }
        if Calendar.current.isDateInYesterday(day) { return String(format: ActivityTexts.text("yesterday", "Yesterday, %@"), date) }
        return date
    }

    private func row(_ event: ActivityEvent) -> some View {
        let color = Self.color(event.look)
        return HStack(spacing: 12) {
            Image(systemName: event.symbolName)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(color)
                .frame(width: 30, height: 30)
                .background(color.opacity(0.18), in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(event.title)
                    .foregroundStyle(ConstantsAppColors.primaryText)
                if let detail = event.detail {
                    Text(detail)
                        .font(.footnote)
                        .foregroundStyle(ConstantsAppColors.secondaryText)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(timeText(event))
                .font(.footnote.monospacedDigit())
                .foregroundStyle(ConstantsAppColors.secondaryText)
        }
        .accessibilityElement(children: .combine)
    }

    private func timeText(_ event: ActivityEvent) -> String {
        let start = event.start.formatted(date: .omitted, time: .shortened)
        let end = event.end.formatted(date: .omitted, time: .shortened)
        return start == end ? end : start + "–" + end
    }

    private static func color(_ look: ActivityEvent.Look) -> Color {
        switch look {
        case .good: return ConstantsAppColors.normal
        case .info: return ConstantsAppColors.accent
        case .alarm, .warning: return ConstantsAppColors.caution
        case .failure: return ConstantsAppColors.urgent
        }
    }
}

/// The Help row that opens the summary, with how the last day went.
struct ActivityLogSettingsRow: View {
    let open: () -> Void
    @State private var digest: ActivityDigest?

    var body: some View {
        SettingsStaticRowView(title: Texts_SettingsView.viewActivityLog, subtitle: digest?.shortTitle ?? ActivityTexts.text("rowHint", "readings, failures, alarms"), detail: nil,
                                    isEnabled: true, showsDisclosure: true,
                                    icon: SettingsIcon(symbolName: "clock.arrow.circlepath", color: digest?.color ?? ConstantsAppColors.accent,
                                                       backgroundColor: (digest?.color ?? ConstantsAppColors.accent).opacity(0.18)),
                                    action: open)
            .task {
                let usesMgDl = UserDefaults.standard.bloodGlucoseUnitIsMgDl
                // The snapshot waits behind queued writes, so it is read away from the main thread.
                digest = await Task.detached(priority: .utility) {
                    ActivityDigest(entries: TroubleshootingLogStore.shared.snapshot(), now: Date(), usesMgDl: usesMgDl, otherText: { _ in "" })
                }.value
            }
    }
}
