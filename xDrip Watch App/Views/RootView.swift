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

            // sensor status and recent readings
            WatchReadingsView()
                .tag(WatchAppPage.readings.rawValue)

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
    case readings = 5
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
            Section(Texts_WatchApp.watchLogTitle) {
                action(Texts_WatchApp.watchLogCarbs, symbol: GlucoseChartTreatmentStyle.carbsSymbol, color: GlucoseChartTreatmentStyle.carbsColor,
                       note: lastText(.carbs, format: Texts_WatchApp.watchLastCarbsFormat, in: rows)) { entryKind = .carbs }
                action(Texts_WatchApp.watchLogInsulin, symbol: GlucoseChartTreatmentStyle.bolusSymbol, color: GlucoseChartTreatmentStyle.bolusColor,
                       note: lastText(.insulin, format: Texts_WatchApp.watchLastInsulinFormat, in: rows)) { entryKind = .insulin }
                alarmsButton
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

    private func action(_ title: String, symbol: String, color: Color, note: String?, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            HStack(spacing: 10) {
                Image(systemName: symbol)
                    .font(.footnote)
                    .foregroundStyle(color)
                    .frame(width: 30, height: 30)
                    .background(color.opacity(0.28), in: Circle())
                VStack(alignment: .leading, spacing: 0) {
                    Text(title)
                        .font(.headline)
                    if let note {
                        Text(note)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .minimumScaleFactor(0.8)
                    }
                }
            }
        }
    }

    private func lastText(_ kind: WatchTreatment.Kind, format: String, in rows: [WatchTreatmentJournal.Row]) -> String {
        guard let last = rows.first(where: { $0.treatment.kind == kind })?.treatment else { return Texts_WatchApp.watchLastNone }
        return String(format: format, watchState.amountText(last.value, kind),
                      Date(timeIntervalSince1970: last.date).formatted(date: .omitted, time: .shortened))
    }

    private var alarmsButton: some View {
        let state = WatchAlarmState(alarms: watchState.alarms, snoozeAllUntil: watchState.snoozeAllUntil, now: Date())
        let note: String?, symbol: String, color: Color
        switch state {
        case .unknown:
            (note, symbol, color) = (nil, "bell", .gray)
        case let .allSnoozed(until):
            let time = until.formatted(date: Calendar.current.isDateInToday(until) ? .omitted : .abbreviated, time: .shortened)
            (note, symbol, color) = ("\(Texts_WatchApp.watchSnoozedUntil) \(time)", "bell.slash.fill", .red)
        case let .snoozed(titles):
            (note, symbol, color) = (String(format: Texts_WatchApp.watchAlarmsSilentFormat, titles.joined(separator: ", ")), "bell.badge.slash", .yellow)
        case let .on(count):
            (note, symbol, color) = (String(format: Texts_WatchApp.watchAlarmsOnFormat, count), "bell", .green)
        }
        return action(Texts_WatchApp.watchAlarms, symbol: symbol, color: color, note: note) { showsAlarms = true }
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

/// Carbs or insulin, set with the buttons or the Digital Crown. The button that saves names the amount.
struct WatchTreatmentEntryView: View {
    @EnvironmentObject var watchState: WatchStateModel
    @Environment(\.dismiss) private var dismiss
    @State private var kind: WatchTreatment.Kind
    // Kept apart, so that a look at the other kind does not lose the amount.
    @State private var carbs = WatchTreatmentInput.defaultAmount(.carbs)
    @State private var insulin = WatchTreatmentInput.defaultAmount(.insulin)
    @FocusState private var crownIsFocused: Bool

    private let isSmallScreen = ConstantsAppleWatch.isSmallScreen()

    init(kind: WatchTreatment.Kind) {
        _kind = State(initialValue: kind)
    }

    var body: some View {
        VStack(spacing: isSmallScreen ? 3 : 5) {
            HStack(spacing: 6) {
                kindButton(.carbs, title: Texts_WatchApp.watchLogCarbs)
                kindButton(.insulin, title: Texts_WatchApp.watchLogInsulin)
            }
            HStack(spacing: 4) {
                stepButton(up: false)
                VStack(spacing: 0) {
                    HStack(alignment: .firstTextBaseline, spacing: 3) {
                        Text(WatchTreatmentInput.rounded(amount.wrappedValue, kind).formatted(.number.precision(.fractionLength(0...1))))
                            .font(.system(size: isSmallScreen ? 32 : 40, weight: .semibold).monospacedDigit())
                            .foregroundStyle(color)
                        Text(kind == .insulin ? Texts_WatchApp.watchLogUnits : Texts_WatchApp.watchLogGrams)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    if !isSmallScreen {
                        Text(String(format: Texts_WatchApp.watchCrownStepFormat, watchState.amountText(WatchTreatmentInput.crownStep(kind), kind)))
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                }
                .frame(maxWidth: .infinity)
                .focusable()
                .focused($crownIsFocused)
                .digitalCrownRotation(amount, from: WatchTreatmentInput.range(kind).lowerBound,
                                      through: WatchTreatmentInput.range(kind).upperBound,
                                      by: WatchTreatmentInput.crownStep(kind), sensitivity: .medium,
                                      isContinuous: false, isHapticFeedbackEnabled: true)
                // The crown's range belongs to the kind, so each kind gets a field of its own.
                .id(kind)
                .onAppear { crownIsFocused = true }
                stepButton(up: true)
            }
            Text(nowText)
                .font(.system(size: isSmallScreen ? 11 : 13))
                .foregroundStyle(watchState.minutesWithoutReading() == nil ? Color.primary : .red)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Button {
                watchState.logTreatment(kind, value: amount.wrappedValue)
                #if os(watchOS)
                WKInterfaceDevice.current().play(.success)
                #endif
                dismiss()
            } label: {
                Text("\(Texts_WatchApp.watchLogSave) \(watchState.amountText(WatchTreatmentInput.rounded(amount.wrappedValue, kind), kind))")
                    .fontWeight(.semibold)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .buttonStyle(.borderedProminent)
            .tint(color)
        }
    }

    private var amount: Binding<Double> { kind == .insulin ? $insulin : $carbs }
    private var color: Color { color(of: kind) }

    private func color(of kind: WatchTreatment.Kind) -> Color {
        kind == .insulin ? GlucoseChartTreatmentStyle.bolusColor : GlucoseChartTreatmentStyle.carbsColor
    }

    private func kindButton(_ option: WatchTreatment.Kind, title: String) -> some View {
        let isSelected = option == kind
        return Button { kind = option } label: {
            Text(title)
                .font(.system(size: isSmallScreen ? 12 : 14, weight: .medium))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity, minHeight: isSmallScreen ? 26 : 30)
                .background(isSelected ? color(of: option).opacity(0.32) : Color.white.opacity(0.14), in: Capsule())
                .overlay { if isSelected { Capsule().strokeBorder(color(of: option), lineWidth: 1.5) } }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func stepButton(up: Bool) -> some View {
        Button { amount.wrappedValue = WatchTreatmentInput.stepped(amount.wrappedValue, kind, up: up) } label: {
            Image(systemName: up ? "plus" : "minus")
                .font(.system(size: 18, weight: .semibold))
                .frame(width: isSmallScreen ? 36 : 42, height: isSmallScreen ? 36 : 42)
                .background(Color.white.opacity(0.16), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel((up ? "+" : "−") + watchState.amountText(WatchTreatmentInput.buttonStep(kind), kind))
    }

    /// "Now 8.6 → · 2.3 U active". A value that is no longer current is given with its time.
    private var nowText: String {
        let glucose: String?
        if watchState.minutesWithoutReading() != nil {
            glucose = watchState.lastValueText()
        } else {
            glucose = watchState.bgReadingDate() == nil ? nil
                : "\(Texts_WatchApp.watchNow) \(watchState.bgValueStringInUserChosenUnit()) \(watchState.trendArrow())"
        }
        let iob = watchState.resolvedTherapyMetrics.iob
        let active = iob.value() == nil ? nil : String(format: Texts_WatchApp.watchActiveFormat, watchState.aidStatusIOBString())
        return [glucose, active].compactMap { $0 }.joined(separator: " · ")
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

// MARK: - Readings, sensor status and calibration

/// The sensor's state and Glucy's Wear "Readings", with a fingerstick calibration when the iPhone can take one.
struct WatchReadingsView: View {
    @EnvironmentObject var watchState: WatchStateModel
    @State private var showsCalibration = false
    /// Sent once the entry sheet is gone, so that the answer's alert can be shown.
    @State private var confirmedCalibration: Double?

    /// How many readings stand above the calibration button.
    private static let firstReadings = 3

    var body: some View {
        let rows = WatchReadingRow.rows(dates: watchState.bgReadingDates, values: watchState.bgReadingValues)
        List {
            Section(Texts_WatchApp.watchSensor) {
                TimelineView(.periodic(from: .now, by: 30)) { timeline in
                    sensorCard(now: timeline.date)
                }
                .listRowBackground(Color.clear)
                if let issue = watchState.sensorIssue {
                    Label(issue, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.yellow)
                }
                // Raw noise states from elevated upwards, as the iPhone shows them.
                if let noise = watchState.sensorNoiseStateRawValue, noise >= 2 {
                    Label(Texts_WatchApp.watchNoisySignal, systemImage: "waveform.path")
                        .foregroundStyle(.yellow)
                }
            }
            Section(Texts_WatchApp.watchReadings) {
                ForEach(rows.prefix(Self.firstReadings)) { readingRow($0) }
                if watchState.calibrationOffer != nil {
                    Button { showsCalibration = true } label: {
                        Label(Texts_WatchApp.watchCalibrate, systemImage: "drop.fill")
                            .foregroundStyle(.blue)
                            .frame(maxWidth: .infinity)
                    }
                }
                ForEach(rows.dropFirst(Self.firstReadings)) { readingRow($0) }
            }
        }
        .sheet(isPresented: $showsCalibration, onDismiss: sendConfirmedCalibration) {
            WatchCalibrationView(latestMgDl: watchState.bgReadingValues.first, isMgDl: watchState.isMgDl) {
                confirmedCalibration = $0
            }
            .environmentObject(watchState)
        }
        .alert(watchState.calibrationResult ?? "",
               isPresented: Binding(get: { watchState.calibrationResult != nil },
                                    set: { if !$0 { watchState.calibrationResult = nil } })) {
            Button("OK", role: .cancel) {}
        }
    }

    private func sendConfirmedCalibration() {
        guard let value = confirmedCalibration else { return }
        confirmedCalibration = nil
        watchState.calibrate(value: value)
    }

    /// The term as a ring, the day it ends and whether readings arrive.
    private func sensorCard(now: Date) -> some View {
        let hasTerm = watchState.sensorAgeInMinutes > 0 && watchState.sensorMaxAgeInMinutes > 0
        return HStack(spacing: 12) {
            if hasTerm {
                let progress = watchState.activeSensorProgress()
                ZStack {
                    Circle().stroke(Color.white.opacity(0.2), lineWidth: 6)
                    Circle().trim(from: 0, to: CGFloat(progress.progress))
                        .stroke(ringColor(now: now), style: StrokeStyle(lineWidth: 6, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    VStack(spacing: -1) {
                        Text(watchState.activeSensorLifetimeText())
                            .font(.system(size: 13, weight: .semibold))
                        Text(watchState.preferSensorCountdown ? Texts_WatchApp.watchSensorRemaining : Texts_WatchApp.watchSensorAge)
                            .font(.system(size: 9))
                            .foregroundStyle(.secondary)
                    }
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .padding(.horizontal, 8)
                }
                .frame(width: 62, height: 62)
                .padding(3)
            }
            VStack(alignment: .leading, spacing: 2) {
                if !watchState.activeSensorDescription.isEmpty {
                    Text(watchState.activeSensorDescription)
                        .font(.headline)
                        .lineLimit(2)
                        .minimumScaleFactor(0.8)
                }
                if hasTerm {
                    Text(endText(now: now))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                dataText(now: now)
                    .font(.footnote.weight(.medium))
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func remainingMinutes(now: Date) -> Double { watchState.sensorEndDate().timeIntervalSince(now) / 60 }

    private func ringColor(now: Date) -> Color {
        let remainingMinutes = remainingMinutes(now: now)
        // The age of the last contact does not know yet that the term is over.
        guard remainingMinutes > 0 else { return ConstantsHomeView.sensorProgressExpiredSwiftUI }
        // The color of the text is white while there is time.
        return remainingMinutes > ConstantsHomeView.sensorProgressViewWarningInMinutes ? .green : watchState.activeSensorProgress().textColor
    }

    private func endText(now: Date) -> String {
        let remainingMinutes = remainingMinutes(now: now)
        guard remainingMinutes > 0 else { return Texts_WatchApp.watchSensorEnded }
        let end = watchState.sensorEndDate()
        // In the last two days the hour matters too.
        let text = remainingMinutes < 2 * 24 * 60
            ? end.formatted(.dateTime.day().month(.abbreviated).hour().minute())
            : end.formatted(.dateTime.day().month(.wide))
        return String(format: Texts_WatchApp.watchSensorUntilFormat, text)
    }

    private func dataText(now: Date) -> Text {
        guard watchState.bgReadingDate() != nil else { return Text(Texts_WatchApp.watchNoReadings).foregroundColor(.red) }
        guard let minutes = watchState.minutesWithoutReading(at: now) else { return Text(Texts_WatchApp.watchDataComing).foregroundColor(.green) }
        return Text("\(Double(minutes).minutesToDaysAndHours()) \(Texts_WatchApp.watchNoReading)").foregroundColor(.red)
    }

    private func readingRow(_ row: WatchReadingRow) -> some View {
        HStack {
            Text(row.date, style: .time)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(row.value.mgDlToMmolAndToString(mgDl: watchState.isMgDl))
                .font(.body.weight(.semibold).monospacedDigit())
                .foregroundStyle(color(row.value))
            Text(row.change.map(changeText) ?? "")
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
    }

    private func changeText(_ change: Double) -> String {
        let value = change.mgDlToMmol(mgDl: watchState.isMgDl)
        return value.formatted(.number.precision(.fractionLength(watchState.isMgDl ? 0 : 1)).sign(strategy: .always(includingZero: false)))
    }

    private func color(_ value: Double) -> Color {
        if value <= watchState.urgentLowLimitInMgDl || value >= watchState.urgentHighLimitInMgDl { return .red }
        if value <= watchState.lowLimitInMgDl || value >= watchState.highLimitInMgDl { return .yellow }
        return .green
    }
}

struct WatchCalibrationView: View {
    let isMgDl: Bool
    let onConfirm: (Double) -> Void
    @EnvironmentObject var watchState: WatchStateModel
    @Environment(\.dismiss) private var dismiss
    @State private var value: Double
    @State private var confirming = false

    init(latestMgDl: Double?, isMgDl: Bool, onConfirm: @escaping (Double) -> Void) {
        self.isMgDl = isMgDl
        self.onConfirm = onConfirm
        let latest = latestMgDl.map { $0.mgDlToMmol(mgDl: isMgDl) } ?? .nan
        _value = State(initialValue: WatchCalibrationInput.rounded(latest, isMgDl: isMgDl))
    }

    var body: some View {
        VStack(spacing: 8) {
            Text(Texts_WatchApp.watchCalibrate)
                .font(.headline)
            HStack {
                Button { step(by: -1) } label: { Image(systemName: "minus") }
                Text(valueText)
                    .font(.title3.monospacedDigit())
                    .frame(maxWidth: .infinity)
                    .focusable()
                    .digitalCrownRotation($value, from: WatchCalibrationInput.range(isMgDl: isMgDl).lowerBound,
                                          through: WatchCalibrationInput.range(isMgDl: isMgDl).upperBound,
                                          by: WatchCalibrationInput.step(isMgDl: isMgDl), sensitivity: .medium,
                                          isContinuous: false, isHapticFeedbackEnabled: true)
                Button { step(by: 1) } label: { Image(systemName: "plus") }
            }
            Button(Texts_WatchApp.watchCalibrate) { confirming = true }
                .buttonStyle(.borderedProminent)
        }
        .confirmationDialog("\(Texts_WatchApp.watchCalibrate) \(valueText)?", isPresented: $confirming, titleVisibility: .visible) {
            Button(Texts_WatchApp.watchCalibrate) {
                onConfirm(WatchCalibrationInput.rounded(value, isMgDl: isMgDl))
                dismiss()
            }
        } message: {
            // The iPhone's readiness checks: what makes this moment a poor one to calibrate.
            if let warning = watchState.calibrationOffer?.warning {
                Text(warning)
            }
        }
    }

    private func step(by steps: Double) {
        value = WatchCalibrationInput.rounded(value + steps * WatchCalibrationInput.step(isMgDl: isMgDl), isMgDl: isMgDl)
    }

    private var valueText: String {
        WatchCalibrationInput.rounded(value, isMgDl: isMgDl).formatted(.number.precision(.fractionLength(isMgDl ? 0 : 1)))
    }
}
