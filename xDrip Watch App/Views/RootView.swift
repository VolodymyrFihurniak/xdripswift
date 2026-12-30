//
//  RootView.swift
//  xDrip Watch App
//
//  Created by Paul Plant on 21/7/24.
//  Copyright © 2024 Johan Degraeve. All rights reserved.
//

import SwiftUI
import Combine
#if canImport(WatchKit)
import WatchKit
#endif

struct RootView: View {
    var onCollectedReadings: () -> Void = {}
    var onAlerts: () -> Void = {}
    @EnvironmentObject var watchState: WatchStateModel
    @Environment(\.scenePhase) private var scenePhase

    // save the last selected tab on the Watch so re-opening the app returns to the same page
    @AppStorage("watchAppSelectedPage") private var selectedPage = WatchAppPage.main.rawValue

    // keep both main pages on the same chart range so swiping between them only changes whether
    // the AGP background is visible. The chart content should not jump between pages.
    @State private var hoursToShowIndex = ConstantsAppleWatch.hoursToShowDefaultIndex
    @State private var chartEndDate = Date()
    @State private var lastWatchStateRequest = Date.distantPast
    private let phoneLinkProbeTimer = Timer.publish(every: 5, on: .main, in: .common).autoconnect()
    
    var body: some View {
        TabView(selection: $selectedPage) {
            // treatment log, one swipe above the main page
            WatchJournalView()
                .tag(WatchAppPage.journal.rawValue)

            // normal main page
            MainView(hoursToShowIndex: $hoursToShowIndex, chartRangeEndDate: $chartEndDate)
                .modifier(DirectWatchCollectionGesture())
                .tag(WatchAppPage.main.rawValue)

            // same main page layout, but with the AGP background enabled in the chart
            MainView(showsAGPBackground: true, hoursToShowIndex: $hoursToShowIndex, chartRangeEndDate: $chartEndDate)
                .modifier(DirectWatchCollectionGesture())
                .tag(WatchAppPage.agp.rawValue)

            // large number page
            BigNumberView()
                .modifier(DirectWatchCollectionGesture())
                .tag(WatchAppPage.bigNumber.rawValue)

            if watchState.watchCollectionViewAvailable {
                DirectWatchCollectionView(collector: watchState.directWatchCollector, onCollectedReadings: onCollectedReadings, onAlerts: onAlerts)
                    .tag(WatchAppPage.directWatch.rawValue)
            }
        }
        .modifier(RootViewTabViewStyleModifier())
        .environmentObject(watchState)
        .onReceive(watchState.timer) { date in
            guard scenePhase == .active else { return }
            // Advance both charts together without redrawing them on every timer tick.
            if date.timeIntervalSince(chartEndDate) >= 30 { chartEndDate = date }
            guard watchState.updatedDate.timeIntervalSince(date) < -5,
                  date.timeIntervalSince(lastWatchStateRequest) >= 10 else { return }
            refreshWatchState(at: date)
        }
        .onChange(of: watchState.bgReadingDate()) { _, readingDate in
            if let readingDate, readingDate > chartEndDate { chartEndDate = readingDate }
        }
        .onChange(of: selectedPage, initial: true) { _, page in
            if page == WatchAppPage.agp.rawValue && scenePhase == .active { requestAGP() }
        }
        // A new or removed mark must not wait for the next chart advance.
        .onChange(of: watchState.treatmentJournal) { _, _ in
            chartEndDate = max(chartEndDate, Date())
        }
        .onChange(of: watchState.watchCollectionViewAvailable) { _, available in
            if !available && selectedPage == WatchAppPage.directWatch.rawValue {
                selectedPage = WatchAppPage.main.rawValue
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                let now = Date()
                chartEndDate = max(now, watchState.bgReadingDate() ?? now)
                refreshWatchState(at: now)
                watchState.sendTreatmentCommands()
                if selectedPage == WatchAppPage.agp.rawValue { requestAGP() }
                watchState.directWatchCollector.foreground()
                if watchState.watchCollectionConfigured && !watchState.directWatchCollector.isPaused {
                    watchState.beginForegroundPhoneLinkCheck()
                    watchState.probePhoneLink()
                }
            }
            else { watchState.directWatchCollector.background() }
        }
        .onReceive(phoneLinkProbeTimer) { _ in
            if scenePhase == .active && watchState.watchCollectionConfigured && !watchState.directWatchCollector.isPaused { watchState.probePhoneLink() }
        }
        .onAppear {
            if scenePhase == .active {
                refreshWatchState(at: Date())
                watchState.directWatchCollector.foreground()
                if watchState.watchCollectionConfigured && !watchState.directWatchCollector.isPaused {
                    watchState.beginForegroundPhoneLinkCheck()
                    watchState.probePhoneLink()
                }
            }
            // if a saved tab value from an older build is invalid, fall back to the normal main page
            if WatchAppPage(rawValue: selectedPage) == nil
                || (!watchState.watchCollectionViewAvailable && selectedPage == WatchAppPage.directWatch.rawValue) {
                selectedPage = WatchAppPage.main.rawValue
            }
        }
    }

    private func refreshWatchState(at date: Date) {
        lastWatchStateRequest = date
        watchState.requestWatchStateUpdate()
    }

    private func requestAGP() {
        let start = chartEndDate.addingTimeInterval(-ConstantsAppleWatch.hoursToShow[hoursToShowIndex] * 3600)
        let end = chartEndDate.addingTimeInterval(MainView.chartTrailingAGPExtension)
        watchState.requestAGPBackground(startDate: start, endDate: end)
    }
}

private enum WatchAppPage: Int {
    case main = 0
    case agp = 1
    case bigNumber = 2
    case directWatch = 3
    case journal = 4
}

#if os(watchOS)
struct RootViewTabViewStyleModifier: ViewModifier {
    
    func body(content: Content) -> some View {
        content.tabViewStyle(.carousel)
    }
}
#else
struct RootViewTabViewStyleModifier: ViewModifier {
    
    func body(content: Content) -> some View {
        content.tabViewStyle(.page)
    }
}
#endif

#Preview {
    RootView()
}

// MARK: - Treatment log (Glucy #1248)

extension WatchTreatment.Kind: Identifiable {
    var id: String { rawValue }
}

/// Carbs and insulin logged on the watch, above the last 12 hours of treatments.
struct WatchJournalView: View {
    @EnvironmentObject var watchState: WatchStateModel
    @State private var entryKind: WatchTreatment.Kind?
    @State private var deletion: WatchTreatment?
    @State private var showsAlarms = false

    var body: some View {
        let rows = watchState.treatmentJournal.rows(now: Date())
        List {
            Button { entryKind = .carbs } label: {
                Label(Texts_WatchApp.watchLogCarbs, systemImage: GlucoseChartTreatmentStyle.carbsSymbol)
                    .foregroundStyle(GlucoseChartTreatmentStyle.carbsColor)
            }
            Button { entryKind = .insulin } label: {
                Label(Texts_WatchApp.watchLogInsulin, systemImage: GlucoseChartTreatmentStyle.bolusSymbol)
                    .foregroundStyle(GlucoseChartTreatmentStyle.bolusColor)
            }
            Button { showsAlarms = true } label: {
                Label(Texts_WatchApp.watchAlarms,
                      systemImage: watchState.snoozeAllUntil.map { $0 > Date() } == true ? "bell.slash.fill" : "bell.fill")
            }
            if rows.isEmpty {
                Text(Texts_WatchApp.watchLogEmpty)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            ForEach(rows) { row in
                WatchJournalRow(row: row)
                    .onTapGesture {
                        // Only entries logged on this watch can be deleted from it.
                        if row.treatment.commandID != nil { deletion = row.treatment }
                    }
            }
        }
        .sheet(item: $entryKind) { WatchTreatmentEntryView(kind: $0).environmentObject(watchState) }
        .sheet(isPresented: $showsAlarms) { WatchAlarmsView().environmentObject(watchState) }
        .confirmationDialog(Texts_WatchApp.watchLogDeleteEntry,
                            isPresented: Binding(get: { deletion != nil }, set: { if !$0 { deletion = nil } }),
                            presenting: deletion) { treatment in
            Button(Texts_WatchApp.watchLogDelete, role: .destructive) {
                if let commandID = treatment.commandID { watchState.deleteTreatment(commandID: commandID) }
            }
        }
    }
}

struct WatchJournalRow: View {
    let row: WatchTreatmentJournal.Row
    @EnvironmentObject var watchState: WatchStateModel

    var body: some View {
        HStack {
            Image(systemName: symbol)
                .foregroundStyle(color)
            VStack(alignment: .leading) {
                Text(title)
                if row.isPending {
                    Text(Texts_WatchApp.watchLogWaiting)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            Text(Date(timeIntervalSince1970: row.treatment.date), style: .time)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    private var title: String {
        let treatment = row.treatment
        switch treatment.kind {
        case .carbs:
            return "\(treatment.value.formatted(.number.precision(.fractionLength(0)))) \(Texts_WatchApp.watchLogGrams)"
        case .insulin:
            return "\(treatment.value.formatted(.number.precision(.fractionLength(0...2)))) \(Texts_WatchApp.watchLogUnits)"
        case .basalInjection:
            return "\(Texts_WatchApp.watchLogBasal) \(treatment.value.formatted(.number.precision(.fractionLength(0...2)))) \(Texts_WatchApp.watchLogUnits)"
        case .bgCheck:
            return "\(Texts_WatchApp.watchLogBgCheck) \(treatment.value.mgDlToMmolAndToString(mgDl: watchState.isMgDl))"
        case .note:
            return treatment.note ?? Texts_WatchApp.watchLogNote
        }
    }

    private var symbol: String {
        switch row.treatment.kind {
        case .carbs: return GlucoseChartTreatmentStyle.carbsSymbol
        case .insulin: return GlucoseChartTreatmentStyle.bolusSymbol
        case .basalInjection: return GlucoseChartTreatmentStyle.basalInjectionSymbol
        case .bgCheck: return GlucoseChartTreatmentStyle.bgCheckSymbol
        case .note: return GlucoseChartTreatmentStyle.noteSymbol
        }
    }

    private var color: Color {
        switch row.treatment.kind {
        case .carbs: return GlucoseChartTreatmentStyle.carbsColor
        case .insulin: return GlucoseChartTreatmentStyle.bolusColor
        case .basalInjection: return GlucoseChartTreatmentStyle.basalInjectionColor
        case .bgCheck: return GlucoseChartTreatmentStyle.bgCheckInnerColor
        case .note: return GlucoseChartTreatmentStyle.noteColor
        }
    }
}

/// One amount, set with the buttons or the Digital Crown.
struct WatchTreatmentEntryView: View {
    let kind: WatchTreatment.Kind
    @EnvironmentObject var watchState: WatchStateModel
    @Environment(\.dismiss) private var dismiss
    @State private var amount: Double

    init(kind: WatchTreatment.Kind) {
        self.kind = kind
        _amount = State(initialValue: WatchTreatmentInput.defaultAmount(kind))
    }

    var body: some View {
        VStack(spacing: 8) {
            Text(kind == .insulin ? Texts_WatchApp.watchLogInsulin : Texts_WatchApp.watchLogCarbs)
                .font(.headline)
            HStack {
                Button { amount = WatchTreatmentInput.stepped(amount, kind, up: false) } label: {
                    Image(systemName: "minus")
                }
                Text(amountText)
                    .font(.title3.monospacedDigit())
                    .frame(maxWidth: .infinity)
                    .focusable()
                    .digitalCrownRotation($amount, from: WatchTreatmentInput.range(kind).lowerBound,
                                          through: WatchTreatmentInput.range(kind).upperBound,
                                          by: WatchTreatmentInput.crownStep(kind), sensitivity: .medium,
                                          isContinuous: false, isHapticFeedbackEnabled: true)
                Button { amount = WatchTreatmentInput.stepped(amount, kind, up: true) } label: {
                    Image(systemName: "plus")
                }
            }
            Button(Texts_WatchApp.watchLogSave) {
                watchState.logTreatment(kind, value: amount)
                #if os(watchOS)
                WKInterfaceDevice.current().play(.success)
                #endif
                dismiss()
            }
            .buttonStyle(.borderedProminent)
        }
    }

    private var amountText: String {
        let value = WatchTreatmentInput.rounded(amount, kind)
        let unit = kind == .insulin ? Texts_WatchApp.watchLogUnits : Texts_WatchApp.watchLogGrams
        return "\(value.formatted(.number.precision(.fractionLength(0...1)))) \(unit)"
    }
}

// MARK: - Alarm snooze

private struct WatchSnoozeTarget {
    /// `AlertKind` raw value; nil for all alarms.
    var kind: Int?
    var title: String
    var isSnoozed: Bool
}

/// The iPhone's enabled alarms; tapping one snoozes it there.
struct WatchAlarmsView: View {
    @EnvironmentObject var watchState: WatchStateModel
    @State private var target: WatchSnoozeTarget?

    var body: some View {
        List {
            row(title: Texts_WatchApp.watchAllAlarms, until: watchState.snoozeAllUntil, kind: nil)
            ForEach(watchState.alarms) { alarm in
                row(title: alarm.title, until: alarm.snoozedUntil.map { Date(timeIntervalSince1970: $0) }, kind: alarm.id)
            }
        }
        .confirmationDialog(target?.title ?? "",
                            isPresented: Binding(get: { target != nil }, set: { if !$0 { target = nil } }),
                            titleVisibility: .visible, presenting: target) { target in
            ForEach([15, 30, 60, 120, 240], id: \.self) { minutes in
                Button(duration(minutes)) { watchState.snoozeAlarm(target.kind, minutes: minutes) }
            }
            if target.isSnoozed {
                Button(Texts_WatchApp.watchEndSnooze) { watchState.snoozeAlarm(target.kind, minutes: 0) }
            }
        }
        .alert(Texts_WatchApp.watchPhoneUnreachable, isPresented: $watchState.snoozeFailed) {
            Button("OK", role: .cancel) {}
        }
    }

    private func row(title: String, until: Date?, kind: Int?) -> some View {
        let snoozed = until.map { $0 > Date() } ?? false
        return Button { target = WatchSnoozeTarget(kind: kind, title: title, isSnoozed: snoozed) } label: {
            VStack(alignment: .leading) {
                Label(title, systemImage: snoozed ? "bell.slash.fill" : "bell")
                if snoozed, let until {
                    Text("\(Texts_WatchApp.watchSnoozedUntil) \(until.formatted(date: Calendar.current.isDateInToday(until) ? .omitted : .abbreviated, time: .shortened))")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func duration(_ minutes: Int) -> String {
        minutes < 60 ? "\(minutes) \(Texts_WatchApp.watchMinutes)" : "\(minutes / 60) \(Texts_WatchApp.watchHours)"
    }
}
