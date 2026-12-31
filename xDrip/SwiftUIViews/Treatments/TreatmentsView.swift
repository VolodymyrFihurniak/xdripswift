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

    // MARK: - initialization

    init(coreDataManager: CoreDataManager, novoPenDevices: NovoPenDevicesModel) {
        self.novoPenDevices = novoPenDevices
        _viewModel = StateObject(wrappedValue: TreatmentsViewModel(coreDataManager: coreDataManager))
        _novoPenScan = StateObject(wrappedValue: NovoPenScanModel(importer: NovoPenDoseImporter(coreDataManager: coreDataManager),
                                                                 read: {
            try await NovoPenScanModel.nfcRead(isKnown: $0, rejectedPenMessage: Texts_NovoPen.unregisteredPen)
        }))
    }

    // MARK: - private functions

    /// A blood glucose check saved in the sheet that just closed may be offered as a calibration. The prompt is the app's root
    /// alert, which cannot open over a sheet.
    private func offerJournalCalibration() {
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
                            if let firstItem = viewModel.listItems.first {
                                scrollProxy.scrollTo(firstItem.id, anchor: .top)
                            } else {
                                scrollProxy.scrollTo(topScrollAnchorID, anchor: .top)
                            }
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
                    OnlineHelpButton(topic: .treatments)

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

    private var phoneContent: some View {
        VStack(spacing: 8) {
            controlsCard
                .padding(.horizontal, 16)
                .padding(.top, 8)

            treatmentList(horizontalPadding: 16)
        }
    }

    private var ipadContent: some View {
        HStack(alignment: .top, spacing: 18) {
            VStack(spacing: 16) {
                controlsCard

                VStack(alignment: .leading, spacing: 8) {
                    Label(
                        viewModel.selectedDateDayName,
                        systemImage: "calendar"
                    )
                    .font(.headline)

                    Text("\(viewModel.filteredTreatments.count) \(Texts_TreatmentsView.treatmentsTitle.lowercased())")
                        .font(.subheadline)
                        .foregroundStyle(Color(.colorSecondary))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
                .background(Color(.secondarySystemGroupedBackground))
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))

                Spacer()
            }
            .frame(width: 310)

            treatmentList(horizontalPadding: 0)
                .frame(maxWidth: 920)
        }
        .frame(maxWidth: .infinity, alignment: .center)
        .padding(.horizontal, 24)
        .padding(.vertical, 12)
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

    private var controlsCard: some View {
        TreatmentsControlsCard(viewModel: viewModel)
            .id(topScrollAnchorID)
            .onAppear { showScrollToTopButton = false }
    }

    private func treatmentList(horizontalPadding: CGFloat) -> some View {
        let items = viewModel.listItems
        return List {
            if !items.isEmpty {
                ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                    listRow(for: item)
                        .id(item.id)
                        .onAppear {
                            if index == 0 {
                                showScrollToTopButton = false
                            } else if index >= scrollToTopButtonThresholdIndex {
                                showScrollToTopButton = true
                            }
                        }
                }
                .listRowBackground(Color(.secondarySystemGroupedBackground))
            } else {
                Text(Texts_TreatmentsView.noTreatmentsToShow)
                    .foregroundStyle(Color(.colorSecondary))
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(Color(.systemGroupedBackground))
        .padding(.horizontal, horizontalPadding)
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    /// A treatment swipes to delete; a blood pressure measurement belongs to Apple Health and only shows.
    @ViewBuilder private func listRow(for item: TreatmentListItem) -> some View {
        switch item {
        case .treatment(let treatment):
            treatmentRow(for: treatment)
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

    @ViewBuilder private func treatmentRow(for treatment: TreatmentSnapshot) -> some View {
        if treatment.isEditable {
            Button {
                onSelectTreatment(treatment)
            } label: {
                TreatmentRowView(treatment: treatment)
            }
            .buttonStyle(.plain)
        } else {
            TreatmentRowView(treatment: treatment)
        }
    }
}

/// Persistent top controls for date selection and treatment filters.
private struct TreatmentsControlsCard: View {
    @AppStorage(UserDefaults.Key.smallBolusTreatmentThreshold.rawValue)
    private var smallBolusTreatmentThreshold = ConstantsGlucoseChart.defaultSmallBolusTreatmentThreshold

    @ObservedObject var viewModel: TreatmentsViewModel

    var body: some View {
        VStack(spacing: 0) {
            DatePicker(selection: Binding(get: {
                viewModel.selectedDate
            }, set: { newDate in
                viewModel.selectedDateChanged(newDate)
            }), in: ...latestSelectableDate, displayedComponents: .date) {
                HStack {
                    Text(Texts_BgReadings.date)
                    Spacer()
                    Text(viewModel.selectedDateDayName)
                        .foregroundStyle(Color(.colorSecondary))
                }
            }
            .id(viewModel.datePickerReset)
            .tint(ConstantsAppColors.navigationTint)
            .padding(.horizontal, 16)
            .padding(.vertical, 14)

            Divider()
                .overlay(Color(.separator))
                .padding(.horizontal, 16)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: TreatmentFilterLayout.spacing) {
                    TreatmentFilterChip(
                        systemImage: GlucoseChartTreatmentStyle.bolusSymbol,
                        tintColor: ConstantsGlucoseChart.bolusTreatmentColor,
                        isSelected: viewModel.showBolusTreatments
                    ) {
                        viewModel.toggleBolusFilter()
                    }

                    // With no threshold there are no small boluses to filter.
                    if smallBolusTreatmentThreshold > 0 {
                        TreatmentFilterChip(
                            systemImage: GlucoseChartTreatmentStyle.bolusSymbol,
                            tintColor: ConstantsGlucoseChart.bolusTreatmentColor,
                            isSelected: viewModel.showSmallBolusTreatments,
                            isEnabled: viewModel.showBolusTreatments,
                            symbolScale: .medium,
                            symbolFont: .system(size: TreatmentFilterLayout.symbolSize * GlucoseChartTreatmentStyle.smallBolusScale, weight: .regular)
                        ) {
                            viewModel.toggleSmallBolusFilter()
                        }
                    }

                    // Basal injections sit beside the bolus filters.
                    TreatmentFilterChip(
                        systemImage: TreatmentType.BasalInjection.iconSystemName,
                        tintColor: ConstantsGlucoseChart.basalInjectionTreatmentColor,
                        isSelected: viewModel.showBasalInjectionTreatments
                    ) {
                        viewModel.toggleBasalInjectionFilter()
                    }
                    .accessibilityLabel(Texts_TreatmentsView.basalInjection)

                    TreatmentFilterChip(
                        systemImage: GlucoseChartTreatmentStyle.carbsSymbol,
                        tintColor: ConstantsGlucoseChart.carbsTreatmentColor,
                        isSelected: viewModel.showCarbsTreatments
                    ) {
                        viewModel.toggleCarbsFilter()
                    }

                    TreatmentFilterChip(
                        systemImage: GlucoseChartTreatmentStyle.bgCheckSymbol,
                        tintColor: ConstantsGlucoseChart.bgCheckTreatmentColorInner,
                        isSelected: viewModel.showBgCheckTreatments
                    ) {
                        viewModel.toggleBgCheckFilter()
                    }

                    TreatmentFilterChip(
                        systemImage: TreatmentType.Ketones.iconSystemName,
                        tintColor: TreatmentType.Ketones.iconColor,
                        isSelected: viewModel.showKetoneTreatments
                    ) {
                        viewModel.toggleKetoneFilter()
                    }
                    .accessibilityLabel(Texts_TreatmentsView.ketones)

                    TreatmentFilterChip(
                        systemImage: GlucoseChartTreatmentStyle.noteSymbol,
                        tintColor: ConstantsGlucoseChart.noteTreatmentColor,
                        isSelected: viewModel.showNoteTreatments
                    ) {
                        viewModel.toggleNoteFilter()
                    }

                    if viewModel.showBloodPressureFilter {
                        TreatmentFilterChip(
                            systemImage: "heart.text.square.fill",
                            tintColor: ConstantsGlucoseChartSwiftUI.experimentalBloodPressureColor,
                            isSelected: viewModel.showBloodPressure
                        ) {
                            viewModel.toggleBloodPressureFilter()
                        }
                        .accessibilityLabel(GlucoseChartExperimentalPlots.bloodPressureTitle)
                    }

                    if viewModel.showBasalFilter {
                        TreatmentFilterChip(
                            systemImage: "chart.bar.fill",
                            tintColor: ConstantsGlucoseChart.basalTreatmentColor,
                            isSelected: viewModel.showBasalTreatments
                        ) {
                            viewModel.toggleBasalFilter()
                        }
                    }
                }
                .padding(.vertical, 4)
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 12)
        }
        .background(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
    }

    /// Last selectable timestamp for the date-only picker.
    /// This keeps tomorrow disabled without making today's selected value invalid by a few milliseconds.
    private var latestSelectableDate: Date {
        Calendar.current.date(byAdding: DateComponents(day: 1, second: -1), to: Date().toMidnight()) ?? Date()
    }
}

/// One treatment row using the same symbols and units as the glucose chart.
private struct TreatmentRowView: View {
    let treatment: TreatmentSnapshot

    var body: some View {
        HStack(spacing: 12) {
            // Keep equal gaps around the symbol without hidden padding from a fixed time width.
            HStack(spacing: 8) {
                Text(treatment.timeString)
                    .font(.body)
                    .foregroundStyle(treatment.primaryTextColor)
                    .fixedSize(horizontal: true, vertical: false)

                treatment.treatmentType.iconView(size: treatment.iconSize)
                    .opacity(treatment.date > Date() ? 0.5 : 1)
                    .frame(width: 16)

                VStack(alignment: .leading, spacing: 2) {
                    treatmentTitleView
                        .lineLimit(treatment.treatmentType == .Note ? 2 : 1)
                        .truncationMode(.tail)
                    mealDetailView
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .layoutPriority(1)

            if let valueText = treatment.valueText, let unitText = treatment.unitText {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(valueText)
                        .foregroundStyle(Color(.colorSecondary))

                    Text(unitText)
                        .foregroundStyle(Color(.colorTertiary))
                }
                .fixedSize(horizontal: true, vertical: false)
            }

            if treatment.isEditable {
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Color(.colorTertiary))
            }
        }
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
        var title = Text(treatment.typeText)
            .foregroundColor(Color(.colorPrimary))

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
            HStack(spacing: 8) {
                Text(reading.date.toStringInUserLocale(timeStyle: .short, dateStyle: .none))
                    .font(.body)
                    .foregroundStyle(Color(.colorPrimary))
                    .fixedSize(horizontal: true, vertical: false)

                Image(systemName: "heart.text.square.fill")
                    .font(.system(size: 14))
                    .foregroundStyle(ConstantsGlucoseChartSwiftUI.experimentalBloodPressureColor)
                    .frame(width: 16)

                title
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .layoutPriority(1)

            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(reading.valueText)
                    .foregroundStyle(Color(.colorSecondary))

                Text(ExperimentalTexts.text("healthActivity.mmHg", "mmHg"))
                    .foregroundStyle(Color(.colorTertiary))
            }
            .fixedSize(horizontal: true, vertical: false)
        }
    }

    /// "Blood pressure", then the pulse and the app that recorded the measurement.
    private var title: Text {
        let name = Text(GlucoseChartExperimentalPlots.bloodPressureTitle)
            .foregroundColor(Color(.colorPrimary))
        var details = [reading.sourceName]
        if let pulse = reading.pulse {
            details.insert(String(format: ChartCursorCard.heartRateFormat, String(pulse)), at: 0)
        }
        let secondary = Text(details.joined(separator: " · "))
            .font(.subheadline)
            .foregroundColor(Color(.colorTertiary))
        return Text("\(name) \(secondary)")
    }
}

/// Filter sizing for the horizontally scrolling treatment controls.
private enum TreatmentFilterLayout {
    static let diameter: CGFloat = 36
    static let symbolSize: CGFloat = 16
    static let spacing: CGFloat = 6
    static let tapWidth: CGFloat = 40
}

/// Compact circular button used to enable or disable one treatment category.
private struct TreatmentFilterChip: View {
    let systemImage: String
    let tintColor: Color
    let isSelected: Bool
    let isEnabled: Bool
    let symbolScale: Image.Scale
    let symbolFont: Font?
    let action: () -> Void

    init(
        systemImage: String,
        tintColor: Color,
        isSelected: Bool,
        isEnabled: Bool = true,
        symbolScale: Image.Scale = .medium,
        symbolFont: Font? = nil,
        action: @escaping () -> Void
    ) {
        self.systemImage = systemImage
        self.tintColor = tintColor
        self.isSelected = isSelected
        self.isEnabled = isEnabled
        self.symbolScale = symbolScale
        self.symbolFont = symbolFont
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            ZStack(alignment: .bottomTrailing) {
                Image(systemName: displayAsSelected ? systemImage : systemImage.replacingOccurrences(of: ".fill", with: ""))
                    .font(symbolFont ?? .system(size: TreatmentFilterLayout.symbolSize))
                    .imageScale(symbolScale)
                    .frame(width: TreatmentFilterLayout.diameter, height: TreatmentFilterLayout.diameter)
                    .background(chipBackgroundColor)
                    .foregroundStyle(chipForegroundColor)
                    .clipShape(Circle())
                    .overlay(
                        Circle()
                            .stroke(chipBorderColor.opacity(isEnabled || isSelected ? 1.0 : 0.6), lineWidth: 1)
                    )

                if displayAsSelected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.black, .green)
                        .offset(x: 2, y: 2)
                }
            }
            // Keep extra tappable space around each circle.
            .frame(width: TreatmentFilterLayout.tapWidth, height: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
    }

    private var displayAsSelected: Bool {
        isEnabled && isSelected
    }

    private var chipBackgroundColor: Color {
        if displayAsSelected {
            return tintColor.opacity(0.22)
        }

        return ThemeColor.ink.opacity(0.14)
    }

    private var chipForegroundColor: Color {
        if displayAsSelected {
            return tintColor
        }

        return Color(.colorSecondary)
    }

    private var chipBorderColor: Color {
        if displayAsSelected {
            return tintColor
        }

        return Color(.colorSecondary)
    }
}
