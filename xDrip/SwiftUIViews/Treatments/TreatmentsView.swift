//
//  TreatmentsView.swift
//  xdrip
//
//  Created by Paul Plant on 18/6/26.
//  Copyright © 2026 Johan Degraeve. All rights reserved.
//

import Foundation
import SwiftUI
import Combine

/// Owns the treatment list model and presents the add/edit sheet.
struct TreatmentsView: View {
    // MARK: - private properties

    @StateObject private var viewModel: TreatmentsViewModel
    @StateObject private var novoPenScan: NovoPenScanModel
    @ObservedObject private var novoPenDevices: NovoPenDevicesModel
    @State private var treatmentEditorState: TreatmentEditorState?
    @State private var showsDictation = false
    /// Opened on a day from another screen's sheet, which offers the calibration itself once it closes.
    private let isInSheet: Bool

    // MARK: - initialization

    /// - Parameter day: the day to open on when another screen shows the list in its sheet.
    init(coreDataManager: CoreDataManager, novoPenDevices: NovoPenDevicesModel, day: Date? = nil) {
        self.novoPenDevices = novoPenDevices
        isInSheet = day != nil
        _viewModel = StateObject(wrappedValue: TreatmentsViewModel(coreDataManager: coreDataManager, day: day))
        _novoPenScan = StateObject(wrappedValue: NovoPenScanModel(importer: NovoPenDoseImporter(coreDataManager: coreDataManager),
                                                                 read: {
            try await NovoPenScanModel.nfcRead(isKnown: $0, rejectedPenMessage: Texts_NovoPen.unregisteredPen)
        }))
    }

    // MARK: - private functions

    /// A blood glucose check saved in the sheet that just closed may be offered as a calibration. The prompt is the app's root
    /// alert, which cannot open over a sheet.
    private func offerJournalCalibration() {
        guard !isInSheet else { return }
        NotificationCenter.default.post(name: .journalCalibrationCandidateAvailable, object: nil)
    }

    // MARK: - SwiftUI views

    var body: some View {
        TreatmentsListView(
            viewModel: viewModel,
            isScanningNovoPen: novoPenScan.isScanning,
            onScanNovoPen: NovoPenDevicesModel.canScan && !novoPenDevices.pens.isEmpty
                ? { Task { await novoPenScan.scan() } }
                : nil,
            onAddTreatment: {
                treatmentEditorState = .add
            },
            onDictateTreatment: {
                showsDictation = true
            },
            onSelectTreatment: { treatment in
                treatmentEditorState = .edit(treatment)
            }
        )
        .sheet(item: $novoPenScan.review) { review in
            NovoPenImportScanView(review: review) { novoPenScan.confirmReview(importing: $0) }
        }
        .modifier(NovoPenResultAlert(scan: novoPenScan))
        .sheet(item: $treatmentEditorState, onDismiss: offerJournalCalibration) { editorState in
            TreatmentEditorContainerView(
                coreDataManager: viewModel.coreDataManager,
                editorState: editorState,
                onSave: {
                    viewModel.reloadTreatments()
                    treatmentEditorState = nil
                },
                onCancel: {
                    treatmentEditorState = nil
                },
                onDelete: { viewModel.offerUndo($0) }
            )
        }
        .sheet(isPresented: $showsDictation, onDismiss: offerJournalCalibration) {
            TreatmentDictationView(
                coreDataManager: viewModel.coreDataManager,
                onSave: {
                    viewModel.reloadTreatments()
                    showsDictation = false
                },
                onCancel: {
                    showsDictation = false
                }
            )
        }
    }
}

/// Displays treatments for one day with the persisted treatment filters.
struct TreatmentsListView: View {
    // MARK: - private properties

    @ObservedObject var viewModel: TreatmentsViewModel
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(UserDefaults.Key.smallBolusTreatmentThreshold.rawValue)
    private var smallBolusTreatmentThreshold = ConstantsGlucoseChart.defaultSmallBolusTreatmentThreshold
    @Environment(\.openURL) private var openURL
    @State private var showScrollToTopButton = false
    private let topScrollAnchorID = "treatmentsTop"
    private let scrollToTopButtonThresholdIndex = 4

    let isScanningNovoPen: Bool
    let onScanNovoPen: (() -> Void)?
    let onAddTreatment: () -> Void
    let onDictateTreatment: () -> Void
    let onSelectTreatment: (TreatmentSnapshot) -> Void

    // MARK: - SwiftUI views

    var body: some View {
        ScrollViewReader { scrollProxy in
            ZStack(alignment: .bottomTrailing) {
                GeometryReader { geometry in
                    if IPadLayoutClass.resolve(
                        isPad: UIDevice.current.userInterfaceIdiom == .pad,
                        width: geometry.size.width,
                        usesAccessibilityText: dynamicTypeSize.isAccessibilitySize
                    ) != .compact {
                        ipadContent
                    } else {
                        phoneContent
                    }
                }
                .background(Color(.systemGroupedBackground).ignoresSafeArea())

                if showScrollToTopButton {
                    Button {
                        withAnimation {
                            scrollProxy.scrollTo(topScrollAnchorID, anchor: .top)
                        }
                    } label: {
                        Image(systemName: "arrow.up")
                            .font(.title3.weight(.bold))
                            .foregroundStyle(ConstantsAppColors.toolbarAction)
                            .frame(width: 48, height: 48)
                            .background(Color(.secondarySystemGroupedBackground), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .shadow(color: .black.opacity(0.25), radius: 10, x: 0, y: 4)
                    .padding(.trailing, 20)
                    .padding(.bottom, 20)
                    .transition(.scale.combined(with: .opacity))
                }

                if let deletion = viewModel.undoableDeletion {
                    undoBanner(deletion)
                        .padding(.horizontal, 20)
                        // Above the scroll-to-top button when it shows.
                        .padding(.bottom, showScrollToTopButton ? 80 : 20)
                        .frame(maxWidth: .infinity)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(.easeInOut(duration: 0.2), value: showScrollToTopButton)
            .animation(.easeInOut(duration: 0.2), value: viewModel.undoableDeletion)
            .navigationTitle(Texts_TreatmentsView.treatmentsTitle)
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItemGroup(placement: .navigationBarTrailing) {
                    Button(action: onDictateTreatment) {
                        Image(systemName: "mic")
                    }
                    .tint(ConstantsAppColors.toolbarAction)
                    .accessibilityLabel(TreatmentDictationTexts.text("title", "Dictate treatment"))

                    if let onScanNovoPen {
                        Button(action: onScanNovoPen) {
                            if isScanningNovoPen {
                                ProgressView()
                            } else {
                                Image(systemName: "wave.3.forward.circle")
                            }
                        }
                        .accessibilityLabel(Texts_NovoPen.scanPen)
                        .tint(ConstantsAppColors.toolbarAction)
                        .disabled(isScanningNovoPen)
                    }

                    Button(action: onAddTreatment) {
                        Image(systemName: "plus")
                    }
                    .tint(ConstantsAppColors.toolbarAction)
                    .accessibilityLabel(Texts_TreatmentsView.addTreatmentTitle)

                    moreMenu
                }
            }
            .onAppear {
                viewModel.initializeViewIfNeeded()
            }
            .onChange(of: scenePhase) { phase in
                if phase == .active {
                    viewModel.initializeViewIfNeeded()
                }
            }
            // Also advance the date if the Treatments tab stays open across midnight.
            .onReceive(
                NotificationCenter.default.publisher(for: .NSCalendarDayChanged).receive(on: RunLoop.main)
            ) { _ in
                viewModel.initializeViewIfNeeded()
            }
            .onReceive(
                NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification).receive(on: RunLoop.main)
            ) { _ in
                viewModel.handleUserDefaultsDidChange()
            }
        }
    }

    /// Help, and which entries the whole list shows. The named filters under the day card cover the everyday ones.
    private var moreMenu: some View {
        Menu {
            Section(Texts_TreatmentsView.showInList) {
                filterToggle(Texts_TreatmentsView.insulin, GlucoseChartTreatmentStyle.bolusSymbol,
                             isOn: viewModel.showBolusTreatments, viewModel.toggleBolusFilter)
                // With no threshold there are no small boluses to filter.
                if smallBolusTreatmentThreshold > 0 {
                    filterToggle(Texts_TreatmentsView.smallBoluses, GlucoseChartTreatmentStyle.bolusSymbol,
                                 isOn: viewModel.showBolusTreatments && viewModel.showSmallBolusTreatments, viewModel.toggleSmallBolusFilter)
                        .disabled(!viewModel.showBolusTreatments)
                }
                filterToggle(Texts_TreatmentsView.basalInjection, TreatmentType.BasalInjection.iconSystemName,
                             isOn: viewModel.showBasalInjectionTreatments, viewModel.toggleBasalInjectionFilter)
                filterToggle(Texts_TreatmentsView.carbs, GlucoseChartTreatmentStyle.carbsSymbol,
                             isOn: viewModel.showCarbsTreatments, viewModel.toggleCarbsFilter)
                filterToggle(Texts_TreatmentsView.bgCheck, GlucoseChartTreatmentStyle.bgCheckSymbol,
                             isOn: viewModel.showBgCheckTreatments, viewModel.toggleBgCheckFilter)
                filterToggle(Texts_TreatmentsView.ketones, TreatmentType.Ketones.iconSystemName,
                             isOn: viewModel.showKetoneTreatments, viewModel.toggleKetoneFilter)
                filterToggle(Texts_TreatmentsView.note, GlucoseChartTreatmentStyle.noteSymbol,
                             isOn: viewModel.showNoteTreatments, viewModel.toggleNoteFilter)
                if viewModel.showBloodPressureFilter {
                    filterToggle(GlucoseChartExperimentalPlots.bloodPressureTitle, "heart.text.square.fill",
                                 isOn: viewModel.showBloodPressure, viewModel.toggleBloodPressureFilter)
                }
                if viewModel.showBasalFilter {
                    filterToggle(Texts_TreatmentsView.pumpBasal, "chart.bar.fill",
                                 isOn: viewModel.showBasalTreatments, viewModel.toggleBasalFilter)
                }
            }
            Section {
                Button {
                    OnlineHelp.open(.treatments) { openURL($0) }
                } label: {
                    Label(Texts_SettingsView.showOnlineHelp, systemImage: "questionmark.circle")
                }
            }
        } label: {
            Image(systemName: "ellipsis")
        }
        .tint(ConstantsAppColors.toolbarAction)
        .accessibilityLabel(Texts_Common.more)
    }

    private func filterToggle(_ title: String, _ symbol: String, isOn: Bool, _ toggle: @escaping () -> Void) -> some View {
        Toggle(isOn: Binding(get: { isOn }, set: { _ in toggle() })) {
            Label(title, systemImage: symbol)
        }
    }

    private var phoneContent: some View {
        treatmentList(showsDay: true)
    }

    private var ipadContent: some View {
        HStack(alignment: .top, spacing: 18) {
            ScrollView {
                dayControls
            }
            .frame(width: 340)
            .padding(.top, 12)

            treatmentList(showsDay: false)
                .frame(maxWidth: 920)
        }
        .frame(maxWidth: .infinity, alignment: .center)
        .padding(.horizontal, 24)
    }

    /// The day, its sums with the glucose curve, and the named filters.
    private var dayControls: some View {
        VStack(spacing: 12) {
            DayNavigator(day: Binding(get: { viewModel.selectedDate }, set: { viewModel.selectedDateChanged($0) }))
            TreatmentsDayCard(totals: viewModel.dayTotals, glucose: viewModel.dayGlucose, marks: viewModel.dayMarks,
                              day: viewModel.selectedDate)
            TreatmentsFocusBar(focus: viewModel.focus, select: viewModel.select)
        }
    }

    /// A swipe or the editor deleted an entry: a few seconds to take it back.
    private func undoBanner(_ deletion: TreatmentDeletion) -> some View {
        HStack(spacing: 16) {
            Text(Texts_TreatmentsView.treatmentDeleted)
            Spacer(minLength: 0)
            Button(Texts_TreatmentsView.undoDelete) {
                viewModel.undoDeletion()
            }
            .fontWeight(.semibold)
            .tint(ConstantsAppColors.toolbarAction)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .shadow(color: .black.opacity(0.25), radius: 10, x: 0, y: 4)
        .task(id: deletion) {
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled else { return }
            viewModel.expireUndo(deletion)
        }
        // Leaving the list ends the offer, so it does not come back later.
        .onDisappear {
            viewModel.expireUndo(deletion)
        }
    }

    private func treatmentList(showsDay: Bool) -> some View {
        let sections = viewModel.listSections
        let indices = rowIndices(sections)
        return List {
            if showsDay {
                Section {
                    dayControls
                        .id(topScrollAnchorID)
                        .onAppear { showScrollToTopButton = false }
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                }
            }

            ForEach(sections) { section in
                ForEach(Array(section.cards.enumerated()), id: \.element.id) { position, card in
                    Section {
                        ForEach(Array(card.items.enumerated()), id: \.element.id) { row, item in
                            listRow(for: item, link: link(row: row, in: card))
                                .id(item.id)
                                .listRowInsets(EdgeInsets(top: 0, leading: 14, bottom: 0, trailing: 14))
                                .listRowSeparator(card.isMeal ? .hidden : .automatic)
                                .listRowBackground(Color(.secondarySystemGroupedBackground))
                                .onAppear { rowAppeared(indices[item.id] ?? 0) }
                        }
                    } header: {
                        if position == 0 {
                            sectionHeader(section)
                        }
                    }
                }
            }

            if sections.isEmpty {
                Text(Texts_TreatmentsView.noTreatmentsToShow)
                    .foregroundStyle(Color(.colorSecondary))
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
            }

            if let hiddenText = viewModel.hiddenText {
                Text(hiddenText)
                    .font(.footnote)
                    .foregroundStyle(Color(.colorSecondary))
                    .frame(maxWidth: .infinity)
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
            }
        }
        .listStyle(.insetGrouped)
        .listSectionSpacing(10)
        .scrollContentBackground(.hidden)
        .background(Color(.systemGroupedBackground))
    }

    /// Where each row stands from the top, for the scroll-to-top button.
    private func rowIndices(_ sections: [TreatmentListSection]) -> [AnyHashable: Int] {
        let items = sections.flatMap(\.cards).flatMap(\.items)
        return Dictionary(items.enumerated().map { ($0.element.id, $0.offset) }, uniquingKeysWith: { first, _ in first })
    }

    private func rowAppeared(_ index: Int) {
        if index == 0 {
            showScrollToTopButton = false
        } else if index >= scrollToTopButtonThresholdIndex {
            showScrollToTopButton = true
        }
    }

    /// "Evening" and what was taken in it, with the doses that the "…" menu hides apart.
    private func sectionHeader(_ section: TreatmentListSection) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(section.part.title)
                .font(.headline)
                .foregroundStyle(Color(.colorPrimary))
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                if let totals = section.totals.text {
                    Text(totals)
                        .font(.subheadline)
                }
                if let hidden = section.hiddenTotals.text {
                    Text(String(format: Texts_TreatmentsView.hiddenAmountFormat, hidden))
                        .font(.footnote)
                }
            }
            .foregroundStyle(Color(.colorSecondary))
            .multilineTextAlignment(.trailing)
        }
        .textCase(nil)
        .accessibilityElement(children: .combine)
    }

    /// The line that joins the rows of a meal.
    private func link(row: Int, in card: TreatmentListCard) -> TreatmentRowLink {
        guard card.isMeal else { return [] }
        var link: TreatmentRowLink = []
        if row > 0 { link.insert(.above) }
        if row < card.items.count - 1 { link.insert(.below) }
        return link
    }

    /// A treatment swipes to delete; a blood pressure measurement belongs to Apple Health and only shows.
    @ViewBuilder private func listRow(for item: TreatmentListItem, link: TreatmentRowLink) -> some View {
        switch item {
        case .treatment(let treatment):
            treatmentRow(for: treatment, link: link)
                .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                    Button(role: .destructive) {
                        viewModel.deleteTreatment(treatment)
                    } label: {
                        Label(Texts_Common.delete, systemImage: "trash")
                    }
                    .tint(.red)
                }
        case .bloodPressure(let reading):
            BloodPressureRowView(reading: reading)
        }
    }

    @ViewBuilder private func treatmentRow(for treatment: TreatmentSnapshot, link: TreatmentRowLink) -> some View {
        if treatment.isEditable {
            Button {
                onSelectTreatment(treatment)
            } label: {
                TreatmentRowView(treatment: treatment, link: link)
            }
            .buttonStyle(.plain)
        } else {
            TreatmentRowView(treatment: treatment, link: link)
        }
    }
}

// MARK: - Day card and filters

/// What was taken in the day, over its glucose.
private struct TreatmentsDayCard: View {
    let totals: TreatmentTotals
    let glucose: [DayGlucosePoint]
    let marks: [TreatmentSnapshot]
    let day: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                total(Texts_TreatmentsView.insulin, .Insulin, totals.bolus, Texts_TreatmentsView.insulinUnit)
                total(Texts_TreatmentsView.basalTotal, .BasalInjection, totals.basal, Texts_TreatmentsView.insulinUnit)
                total(Texts_TreatmentsView.carbs, .Carbs, totals.carbs, Texts_TreatmentsView.carbsUnit)
            }

            let interval = DayGlucoseCurve.interval(of: day)
            VStack(spacing: 4) {
                DayGlucoseCurve(points: glucose, interval: interval)
                    .frame(height: 84)
                TreatmentMarksRow(marks: marks, interval: interval)
                DayHourLabels()
            }
            .accessibilityHidden(true)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private func total(_ title: String, _ type: TreatmentType, _ value: Double, _ unit: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 5) {
                Image(systemName: type.iconSystemName)
                    .font(.system(size: 10))
                    .foregroundStyle(type.iconColor)
                Text(title)
                    .font(.footnote)
                    .foregroundStyle(Color(.colorSecondary))
            }
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(TreatmentTotals.amount(value))
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(Color(.colorPrimary))
                Text(unit)
                    .font(.footnote)
                    .foregroundStyle(Color(.colorSecondary))
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// The day's doses and carbs at their time, under the curve.
private struct TreatmentMarksRow: View {
    let marks: [TreatmentSnapshot]
    let interval: DateInterval

    var body: some View {
        GeometryReader { geometry in
            ForEach(marks, id: \.objectID) { mark in
                mark.treatmentType.iconView(size: mark.isSmallBolus ? 7 : 10)
                    .opacity(mark.date > Date() ? 0.5 : 1)
                    .position(x: geometry.size.width * interval.fraction(of: mark.date), y: geometry.size.height / 2)
            }
        }
        .frame(height: 14)
    }
}

/// Everything, or one family of entries with one tap.
private struct TreatmentsFocusBar: View {
    let focus: TreatmentFocus
    let select: (TreatmentFocus) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(TreatmentFocus.allCases) { item in
                    FilterCapsule(title: title(item), isSelected: focus == item) {
                        if let type = type(item) {
                            type.iconView(size: 11)
                        }
                    } action: {
                        select(item)
                    }
                }
            }
        }
    }

    private func title(_ focus: TreatmentFocus) -> String {
        switch focus {
        case .all: return Texts_TreatmentsView.filterAll
        case .insulin: return Texts_TreatmentsView.filterInsulin
        case .carbs: return Texts_TreatmentsView.carbs
        case .measurements: return Texts_TreatmentsView.filterMeasurements
        }
    }

    private func type(_ focus: TreatmentFocus) -> TreatmentType? {
        switch focus {
        case .all: return nil
        case .insulin: return .Insulin
        case .carbs: return .Carbs
        case .measurements: return .BgCheck
        }
    }
}

// MARK: - Rows

/// Which neighbours of its meal a row is joined to.
private struct TreatmentRowLink: OptionSet {
    let rawValue: Int
    static let above = TreatmentRowLink(rawValue: 1)
    static let below = TreatmentRowLink(rawValue: 2)
}

/// The round symbol at the start of a row, with the line to the other rows of its meal.
private struct TreatmentRowIcon<Symbol: View>: View {
    private static var diameter: CGFloat { 34 }

    let color: Color
    var link: TreatmentRowLink = []
    @ViewBuilder let symbol: Symbol

    var body: some View {
        ZStack {
            VStack(spacing: 0) {
                line(link.contains(.above))
                Color.clear.frame(height: Self.diameter)
                line(link.contains(.below))
            }
            symbol
                .frame(width: Self.diameter, height: Self.diameter)
                .background(color.opacity(0.2), in: Circle())
        }
        .frame(width: Self.diameter)
        .accessibilityHidden(true)
    }

    private func line(_ isShown: Bool) -> some View {
        Rectangle()
            .fill(isShown ? Color(.colorTertiary) : .clear)
            .frame(width: 1.5)
    }
}

/// One treatment row using the same symbols and units as the glucose chart.
private struct TreatmentRowView: View {
    let treatment: TreatmentSnapshot
    let link: TreatmentRowLink

    var body: some View {
        HStack(spacing: 12) {
            TreatmentRowIcon(color: treatment.treatmentType.iconColor, link: link) {
                treatment.treatmentType.iconView(size: treatment.iconSize)
            }
            .opacity(treatment.date > Date() ? 0.5 : 1)

            VStack(alignment: .leading, spacing: 2) {
                treatmentTitleView
                    .lineLimit(2)
                    .truncationMode(.tail)
                mealDetailView
            }
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)

            if let valueText = treatment.valueText {
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Text(valueText)
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(treatment.date > Date() ? Color(.colorTertiary) : treatment.valueColor)

                    if let unitText = treatment.unitText {
                        Text(unitText)
                            .font(.footnote)
                            .foregroundStyle(Color(.colorSecondary))
                    }
                }
                .fixedSize(horizontal: true, vertical: false)
            }

            Text(treatment.timeString)
                .font(.subheadline)
                .monospacedDigit()
                .foregroundStyle(Color(.colorSecondary))
                .fixedSize(horizontal: true, vertical: false)
        }
        .frame(minHeight: 54)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    /// Under a meal: its foods, then its protein and fat.
    @ViewBuilder private var mealDetailView: some View {
        if let foods = treatment.mealFoodsText {
            Text(foods)
                .font(.footnote)
                .foregroundStyle(Color(.colorSecondary))
                .lineLimit(2)
        }
        if let macros = treatment.mealMacrosText {
            Text(macros)
                .font(.footnote)
                .foregroundStyle(Color(.colorTertiary))
                .lineLimit(1)
        }
    }

    private var treatmentTitleView: Text {
        var title = Text(treatment.treatmentType == .BgCheck ? Texts_TreatmentsView.fingerstick : treatment.typeText)
            .foregroundColor(treatment.primaryTextColor)

        if treatment.isNovoPenDose {
            let syringe = Text(Image(systemName: "syringe"))
                .font(.footnote)
                .foregroundColor(Color(.colorSecondary))
            title = Text("\(title) \(syringe)")
        } else if treatment.isMeterReading {
            let meter = Text(Image("glucose-meter", label: Text(CareSensDual.name)))
                .font(.footnote)
                .foregroundColor(Color(.colorSecondary))
            title = Text("\(title) \(meter)")
        }

        if let secondaryText = treatment.secondaryText {
            let separator = treatment.treatmentType == .Note ? ": " : " "
            title = title + Text(separator + secondaryText) // swiftlint:disable:this shorthand_operator
                .font(.subheadline)
                .foregroundColor(Color(.colorTertiary))
        }

        return title
    }
}

/// A blood pressure measurement from Apple Health: read only, so nothing to open or swipe away.
private struct BloodPressureRowView: View {
    let reading: HealthBloodPressureReading

    var body: some View {
        HStack(spacing: 12) {
            TreatmentRowIcon(color: ConstantsGlucoseChartSwiftUI.experimentalBloodPressureColor) {
                Image(systemName: "heart.text.square.fill")
                    .font(.system(size: 14))
                    .foregroundStyle(ConstantsGlucoseChartSwiftUI.experimentalBloodPressureColor)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(GlucoseChartExperimentalPlots.bloodPressureTitle)
                    .foregroundStyle(Color(.colorPrimary))
                Text(details)
                    .font(.footnote)
                    .foregroundStyle(Color(.colorSecondary))
            }
            .lineLimit(1)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)

            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(reading.valueText)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(Color(.colorPrimary))

                Text(ExperimentalTexts.text("healthActivity.mmHg", "mmHg"))
                    .font(.footnote)
                    .foregroundStyle(Color(.colorSecondary))
            }
            .fixedSize(horizontal: true, vertical: false)

            Text(reading.date.toStringInUserLocale(timeStyle: .short, dateStyle: .none))
                .font(.subheadline)
                .monospacedDigit()
                .foregroundStyle(Color(.colorSecondary))
                .fixedSize(horizontal: true, vertical: false)
        }
        .frame(minHeight: 54)
        .accessibilityElement(children: .combine)
    }

    /// The pulse and the app that recorded the measurement.
    private var details: String {
        var details = [reading.sourceName]
        if let pulse = reading.pulse {
            details.insert(String(format: ChartCursorCard.heartRateFormat, String(pulse)), at: 0)
        }
        return details.joined(separator: " · ")
    }
}

// MARK: - Pieces shared by the screens of one day

/// A named filter: filled when it is the chosen one.
struct FilterCapsule<Symbol: View>: View {
    let title: String
    let isSelected: Bool
    @ViewBuilder let symbol: Symbol
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                symbol
                Text(title)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)
            }
            .foregroundStyle(isSelected ? Color(.systemBackground) : Color(.colorPrimary))
            .padding(.horizontal, 14)
            .frame(minHeight: 36)
            .background(isSelected ? Color(.colorPrimary) : Color(.secondarySystemGroupedBackground), in: Capsule())
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// "‹ Today, Thursday 31 December ›": a day back or forward, and a calendar behind the date.
struct DayNavigator: View {
    @Binding var day: Date
    @State private var showsCalendar = false

    private var calendar: Calendar { .current }
    private var isToday: Bool { calendar.isDateInToday(day) }

    var body: some View {
        HStack(spacing: 0) {
            stepButton(-1, symbol: "chevron.left", label: Texts_Common.previousDay)
            Button {
                showsCalendar = true
            } label: {
                Text(title)
                    .font(.headline)
                    .foregroundStyle(Color(.colorPrimary))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            stepButton(1, symbol: "chevron.right", label: Texts_Common.nextDay)
                .disabled(isToday)
                .opacity(isToday ? 0.3 : 1)
        }
        .background(Color(.secondarySystemGroupedBackground), in: Capsule())
        .sheet(isPresented: $showsCalendar) {
            DatePicker("", selection: Binding(get: { day }, set: { newDay in
                day = calendar.startOfDay(for: newDay)
                showsCalendar = false
            }), in: ...Self.latestSelectableDate, displayedComponents: .date)
                .datePickerStyle(.graphical)
                .labelsHidden()
                .tint(ConstantsAppColors.navigationTint)
                .padding()
                .presentationDetents([.medium])
        }
    }

    private func stepButton(_ days: Int, symbol: String, label: String) -> some View {
        Button {
            if let newDay = calendar.date(byAdding: .day, value: days, to: day) {
                day = calendar.startOfDay(for: min(newDay, Date()))
            }
        } label: {
            Image(systemName: symbol)
                .font(.body.weight(.semibold))
                .foregroundStyle(Color(.colorSecondary))
                .frame(width: 52, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private var title: String {
        let formatter = DateFormatter()
        let isThisYear = calendar.isDate(day, equalTo: Date(), toGranularity: .year)
        formatter.setLocalizedDateFormatFromTemplate(isThisYear ? "EEEEdMMMM" : "EEEdMMMMyyyy")
        let date = formatter.string(from: day)
        return isToday ? "\(Texts_Common.today), \(date)" : date.prefix(1).capitalized + date.dropFirst()
    }

    /// Last selectable timestamp for the date-only picker.
    /// This keeps tomorrow disabled without making today's selected value invalid by a few milliseconds.
    private static var latestSelectableDate: Date {
        Calendar.current.date(byAdding: DateComponents(day: 1, second: -1), to: Date().toMidnight()) ?? Date()
    }
}

/// One reading of a day's curve.
struct DayGlucosePoint: Equatable {
    let date: Date
    let mgDl: Double
}

extension DateInterval {
    /// Where `date` stands in the interval, 0 to 1.
    func fraction(of date: Date) -> Double {
        duration > 0 ? min(1, max(0, date.timeIntervalSince(start) / duration)) : 0
    }
}

/// A day's glucose as one line in the colours of its ranges, over the target band.
struct DayGlucoseCurve: View {
    /// A longer silence breaks the line.
    static let maximumGap = TimeInterval(ConstantsBGGraphBuilder.maxSlopeInMinutes * 60)

    /// Oldest first.
    let points: [DayGlucosePoint]
    let interval: DateInterval
    /// The reading under the finger, with a vertical line.
    var cursor: DayGlucosePoint?
    /// Times marked behind the line.
    var highlights: [DateInterval] = []
    /// The low and high limits in numbers, in the room that `limitsWidth` takes from the line.
    var showsLimits = false
    static let limitsWidth: CGFloat = 34

    private let low = UserDefaults.standard.lowMarkValueInUserChosenUnit
        .mmolToMgdl(mgDl: UserDefaults.standard.bloodGlucoseUnitIsMgDl)
    private let high = UserDefaults.standard.highMarkValueInUserChosenUnit
        .mmolToMgdl(mgDl: UserDefaults.standard.bloodGlucoseUnitIsMgDl)

    init(points: [DayGlucosePoint], interval: DateInterval, cursor: DayGlucosePoint? = nil,
         highlights: [DateInterval] = [], showsLimits: Bool = false) {
        self.points = points
        self.interval = interval
        self.cursor = cursor
        self.highlights = highlights
        self.showsLimits = showsLimits
    }

    static func interval(of day: Date, calendar: Calendar = .current) -> DateInterval {
        calendar.dateInterval(of: .day, for: day) ?? DateInterval(start: day, duration: 24 * 60 * 60)
    }

    var body: some View {
        Canvas { context, size in
            let values = points.map(\.mgDl)
            let bottom = min(values.min() ?? low, low) - 10
            let top = max(values.max() ?? high, high) + 10
            let width = size.width - (showsLimits ? Self.limitsWidth : 0)
            func x(_ date: Date) -> Double { width * interval.fraction(of: date) }
            func y(_ mgDl: Double) -> Double { size.height * (1 - (mgDl - bottom) / (top - bottom)) }

            let palette = GlucoseRangePalette.current()
            let band = CGRect(x: 0, y: y(high), width: width, height: y(low) - y(high))
            context.fill(Path(band), with: .color(palette.color(.inRange).opacity(0.16)))

            for highlight in highlights {
                let start = x(highlight.start)
                let mark = CGRect(x: start - 2, y: 0, width: max(4, x(highlight.end) - start + 4), height: size.height)
                context.fill(Path(roundedRect: mark, cornerRadius: 3), with: .color(ThemeColor.caution.opacity(0.22)))
            }

            if showsLimits {
                let isMgDl = UserDefaults.standard.bloodGlucoseUnitIsMgDl
                for limit in [low, high] {
                    context.draw(Text(limit.mgDlToMmolAndToString(mgDl: isMgDl)).font(.caption2).foregroundColor(Color(.colorSecondary)),
                                 at: CGPoint(x: size.width, y: y(limit)), anchor: .trailing)
                }
            }

            let style = StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round)
            for run in Self.runs(of: points) {
                var path = Path()
                path.addLines(run.points.map { CGPoint(x: x($0.date), y: y($0.mgDl)) })
                context.stroke(path, with: .color(palette.color(run.band)), style: style)
            }

            if let cursor {
                var line = Path()
                line.move(to: CGPoint(x: x(cursor.date), y: 0))
                line.addLine(to: CGPoint(x: x(cursor.date), y: size.height))
                context.stroke(line, with: .color(Color(.colorTertiary)), lineWidth: 1)
            }
            if let dot = cursor ?? points.last {
                let center = CGPoint(x: x(dot.date), y: y(dot.mgDl))
                let color = palette.rangeColor(mgDl: dot.mgDl)
                context.fill(Path(ellipseIn: CGRect(x: center.x - 7, y: center.y - 7, width: 14, height: 14)), with: .color(color.opacity(0.3)))
                context.fill(Path(ellipseIn: CGRect(x: center.x - 3.5, y: center.y - 3.5, width: 7, height: 7)), with: .color(color))
            }
        }
    }

    /// The line in pieces of one colour. Each piece starts at the last point of the one before, unless a gap parts them.
    static func runs(of points: [DayGlucosePoint], defaults: UserDefaults = .standard) -> [(band: GlucoseRangeBand, points: [DayGlucosePoint])] {
        var runs = [(band: GlucoseRangeBand, points: [DayGlucosePoint])]()
        var previous: DayGlucosePoint?
        for point in points {
            let band = GlucoseRangeBand.of(mgDl: point.mgDl, defaults: defaults)
            if let previous, point.date.timeIntervalSince(previous.date) <= maximumGap {
                if runs[runs.count - 1].band == band {
                    runs[runs.count - 1].points.append(point)
                } else {
                    runs.append((band, [previous, point]))
                }
            } else {
                runs.append((band, [point]))
            }
            previous = point
        }
        return runs
    }
}

/// The hours under a day's curve: every sixth.
struct DayHourLabels: View {
    var body: some View {
        HStack {
            ForEach([0, 6, 12, 18, 24], id: \.self) { hour in
                Text(String(format: "%02d", hour))
                if hour < 24 { Spacer(minLength: 0) }
            }
        }
        .font(.caption2)
        .foregroundStyle(Color(.colorSecondary))
    }
}
