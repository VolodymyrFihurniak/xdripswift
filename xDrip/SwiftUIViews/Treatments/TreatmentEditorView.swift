//
//  TreatmentEditorView.swift
//  xdrip
//
//  Created by Paul Plant on 18/6/26.
//  Copyright © 2026 Johan Degraeve. All rights reserved.
//

import Foundation
import SwiftUI

/// A new entry opens as a short panel on the iPhone and as the type list on the iPad; an existing one opens its form.
struct TreatmentEditorContainerView: View {
    let coreDataManager: CoreDataManager
    let editorState: TreatmentEditorState
    let onSave: () -> Void
    let onCancel: () -> Void
    /// A deletion that can be undone, reported before `onSave`.
    var onDelete: ((TreatmentDeletion) -> Void)?
    /// Set by Home, which stays visible and usable behind the panel and marks the entry on its chart.
    var draftChanged: ((TreatmentDraftMark?) -> Void)?

    private var usesPanel: Bool { UIDevice.current.userInterfaceIdiom == .phone }

    var body: some View {
        switch editorState {
        case .add where usesPanel:
            panel(.Insulin)
        case .new(let type) where usesPanel:
            panel(type)
        default:
            form
        }
    }

    private func panel(_ type: TreatmentType) -> some View {
        TreatmentEntryPanel(coreDataManager: coreDataManager, initialType: type, onSave: onSave, onCancel: onCancel,
                            draftChanged: draftChanged)
    }

    private var form: some View {
        NavigationStack {
            switch editorState {
            case .add:
                List {
                    Section(Texts_TreatmentsView.treatmentType) {
                        ForEach(TreatmentEditorViewModel.supportedTreatmentTypes, id: \.rawValue) { treatmentType in
                            NavigationLink {
                                TreatmentEditorScreen(
                                    coreDataManager: coreDataManager,
                                    treatmentToEdit: nil,
                                    initialType: treatmentType,
                                    onSave: onSave
                                )
                            } label: {
                                HStack(spacing: 12) {
                                    treatmentType.iconView()
                                        .frame(width: 24)
                                        .accessibilityHidden(true)
                                    Text(treatmentType.asString())
                                        .foregroundStyle(ConstantsAppColors.rowTitleText)
                                }
                            }
                        }
                    }
                }
                .listStyle(.insetGrouped)
                .ipadReadableContentWidth(720)
                .navigationTitle(Texts_TreatmentsView.addTreatmentTitle)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .navigationBarLeading) {
                        Button(Texts_Common.Cancel, action: onCancel)
                            .foregroundStyle(ConstantsAppColors.toolbarNeutralAction)
                    }
                }
            case .new(let type):
                TreatmentEditorScreen(
                    coreDataManager: coreDataManager,
                    treatmentToEdit: nil,
                    initialType: type,
                    onSave: onSave,
                    onCancel: onCancel
                )
            case .edit(let treatment):
                // A stale or deleted row must not open an empty editor in add mode.
                if let entry = TreatmentEntryAccessor(coreDataManager: coreDataManager)
                    .getTreatment(objectID: treatment.objectID), !entry.isDeleted, !entry.treatmentdeleted {
                    TreatmentEditorScreen(
                        coreDataManager: coreDataManager,
                        treatmentToEdit: entry,
                        onSave: onSave,
                        onCancel: onCancel,
                        onDelete: onDelete
                    )
                } else {
                    Text(Texts_TreatmentsView.noTreatmentsToShow)
                        .navigationTitle(Texts_TreatmentsView.editTreatmentTitle)
                        .toolbar {
                            ToolbarItem(placement: .navigationBarLeading) {
                                Button(Texts_Common.Cancel, action: onCancel)
                            }
                        }
                }
            }
        }
    }
}

/// Owns a separate draft for each entry form, so choosing another type starts fresh.
private struct TreatmentEditorScreen: View {
    @StateObject private var viewModel: TreatmentEditorViewModel

    let onSave: () -> Void
    let onCancel: (() -> Void)?
    let onDelete: ((TreatmentDeletion) -> Void)?

    init(
        coreDataManager: CoreDataManager,
        treatmentToEdit: TreatmentEntry?,
        initialType: TreatmentType = .Carbs,
        onSave: @escaping () -> Void,
        onCancel: (() -> Void)? = nil,
        onDelete: ((TreatmentDeletion) -> Void)? = nil
    ) {
        _viewModel = StateObject(wrappedValue: TreatmentEditorViewModel(
            coreDataManager: coreDataManager,
            treatmentToEdit: treatmentToEdit,
            initialType: initialType
        ))
        self.onSave = onSave
        self.onCancel = onCancel
        self.onDelete = onDelete
    }

    var body: some View {
        TreatmentEditorView(
            viewModel: viewModel,
            onDelete: {
                if viewModel.deleteTreatment() {
                    if let deletion = viewModel.deletion { onDelete?(deletion) }
                    onSave()
                }
            }
        )
        .navigationTitle(viewModel.navigationTitle)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let onCancel = onCancel {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button(Texts_Common.Cancel, action: onCancel)
                        .foregroundStyle(ConstantsAppColors.toolbarNeutralAction)
                }
            }

            ToolbarItem(placement: .navigationBarTrailing) {
                Button(Texts_TreatmentsView.saveTreatment) {
                    if viewModel.saveTreatment() {
                        onSave()
                    }
                }
                .tint(ConstantsAppColors.toolbarAction)
                .disabled(!viewModel.canSaveTreatment)
            }
        }
    }
}

/// Native form used to add or edit a treatment.
struct TreatmentEditorView: View {
    // MARK: - private properties

    @ObservedObject var viewModel: TreatmentEditorViewModel

    let onDelete: (() -> Void)?
    /// Lets a new entry change its type here; nil shows the type only.
    var selectType: ((TreatmentType) -> Void)?

    @State private var showsFoodLibrary = false
    @State private var showsFoodPhoto = false
    @Environment(\.scenePhase) private var scenePhase

    // MARK: - SwiftUI views

    /// A grams entry row matching the value editor (experimental protein and fat).
    private func gramsField(_ title: String, text: Binding<String>) -> some View {
        LabeledContent(title) {
            HStack(spacing: 6) {
                TextField("0", text: text)
                    .keyboardType(.decimalPad)
                    .multilineTextAlignment(.trailing)
                    .textFieldStyle(.plain)
                    .foregroundStyle(Color(.colorSecondary))
                    .frame(minWidth: 72, maxWidth: 96, alignment: .trailing)
                Text("g").foregroundStyle(Color(.colorTertiary))
            }
            .fixedSize(horizontal: true, vertical: false)
        }
    }

    private func typeLabel(showsMenu: Bool) -> some View {
        HStack(spacing: 8) {
            viewModel.selectedType.iconView()
                .accessibilityHidden(true)
            Text(viewModel.selectedType.asString())
                .foregroundStyle(Color(.colorSecondary))
            if showsMenu {
                Image(systemName: "chevron.up.chevron.down")
                    .font(.footnote)
                    .foregroundStyle(Color(.colorTertiary))
                    .accessibilityHidden(true)
            }
        }
    }

    /// The foods of the meal, as they were picked, with what each one holds.
    @ViewBuilder private func mealSection() -> some View {
        if viewModel.selectedType == .Carbs, let meal = viewModel.mealComposition {
            Section(header: Text(ExperimentalTexts.text("food.meal", "Meal"))) {
                ForEach(Array(meal.items.enumerated()), id: \.offset) { _, item in
                    VStack(alignment: .leading, spacing: 2) {
                        LabeledContent(item.name, value: MealComposition.gramsText(item.grams))
                        Text(String(format: ExperimentalTexts.text("food.totals", "Carbs %@ · protein %@ · fat %@"),
                                    MealComposition.gramsText(item.carbs), MealComposition.gramsText(item.protein), MealComposition.gramsText(item.fat)))
                            .font(.caption)
                            .foregroundStyle(Color(.colorTertiary))
                    }
                }
                Button(role: .destructive) {
                    viewModel.mealComposition = nil
                } label: {
                    Text(ExperimentalTexts.text("food.removeList", "Remove the food list"))
                }
            }
        }
    }

    var body: some View {
        Form {
            Section(footer: editorFooterView()) {
                HStack {
                    Text(Texts_TreatmentsView.type)
                    Spacer()
                    if let selectType {
                        TreatmentTypeMenu(select: selectType) { typeLabel(showsMenu: true) }
                    } else {
                        typeLabel(showsMenu: false)
                    }
                }

                DatePicker(selection: $viewModel.selectedDate, in: ...viewModel.latestSelectableDate, displayedComponents: [.date, .hourAndMinute]) {
                    Text(Texts_BgReadings.date)
                        .foregroundStyle(Color(.colorPrimary))
                }
                .foregroundStyle(Color(.colorSecondary))
                .disabled(viewModel.isMeterReading)

                if viewModel.showsNumericValueEditor {
                    LabeledContent(Texts_TreatmentsView.value) {
                        HStack(spacing: 6) {
                            TextField(viewModel.valuePlaceholder, text: $viewModel.enteredValue)
                                .keyboardType(.decimalPad)
                                .disabled(viewModel.isMeterReading)
                                .multilineTextAlignment(.trailing)
                                .textFieldStyle(.plain)
                                .foregroundStyle(Color(.colorSecondary))
                                .frame(maxWidth: .infinity, alignment: .trailing)

                            Text(viewModel.unitText)
                                .foregroundStyle(Color(.colorTertiary))
                        }
                    }

                    // JugglucoNG amount assist: steps learned from the person's own entries.
                    if let habit = viewModel.amountHabit {
                        HStack(spacing: 12) {
                            if let usual = habit.usual {
                                Button {
                                    viewModel.useUsualAmount()
                                } label: {
                                    Text(String(format: ExperimentalTexts.text("assist.usual", "Usual: %@"),
                                                usual.stringWithoutTrailingZeroes + " " + viewModel.unitText))
                                }
                                .buttonStyle(.bordered)
                            }
                            Spacer()
                            Button {
                                viewModel.stepAmount(-1)
                            } label: {
                                Image(systemName: "minus")
                                    .frame(width: 28, height: 22)
                            }
                            .buttonStyle(.bordered)
                            .accessibilityLabel(String(format: ExperimentalTexts.text("assist.less", "%@ less"),
                                                       habit.step.stringWithoutTrailingZeroes + " " + viewModel.unitText))
                            Button {
                                viewModel.stepAmount(1)
                            } label: {
                                Image(systemName: "plus")
                                    .frame(width: 28, height: 22)
                            }
                            .buttonStyle(.bordered)
                            .accessibilityLabel(String(format: ExperimentalTexts.text("assist.more", "%@ more"),
                                                       habit.step.stringWithoutTrailingZeroes + " " + viewModel.unitText))
                        }
                    }

                    if let carbs = viewModel.uncoveredCarbs {
                        Label(String(format: ExperimentalTexts.text("assist.uncovered", "%@ g of carbs in the last 90 minutes have no bolus yet."),
                                     carbs.stringWithoutTrailingZeroes), systemImage: "fork.knife")
                            .font(.footnote)
                            .foregroundStyle(Color(.colorSecondary))
                    }
                }

                // Food library: adds up a meal and fills in its carbs (and protein and fat when those are logged).
                if viewModel.selectedType == .Carbs {
                    Button {
                        showsFoodLibrary = true
                    } label: {
                        Label(ExperimentalTexts.text("food.library", "Food library"), systemImage: "fork.knife")
                    }
                    .sheet(isPresented: $showsFoodLibrary) {
                        // An entry that already has a meal opens it, so that it can be corrected.
                        FoodPickerView(initialMeal: viewModel.mealComposition?.ingredients(library: FoodLibrary.all()) ?? []) { totals in
                            viewModel.applyMeal(totals)
                        }
                    }

                    // Food photo: depth camera and a model estimate the meal; the person checks it in the meal editor.
                    if UserDefaults.standard.experimentalFoodPhotoEnabled {
                        Button {
                            showsFoodPhoto = true
                        } label: {
                            Label(ExperimentalTexts.text("foodPhoto.button", "Estimate from a photo"), systemImage: "camera.viewfinder")
                        }
                        .fullScreenCover(isPresented: $showsFoodPhoto) {
                            FoodPhotoFlowView { totals in viewModel.applyMeal(totals) }
                        }
                    }
                }

                if viewModel.showsInsulinDescriptionEditor {
                    let isBasal = viewModel.selectedType == .BasalInjection
                    LabeledContent(isBasal ? Texts_TreatmentsView.insulinDescription : Texts_NovoPen.insulinName) {
                        TextField(isBasal ? Texts_TreatmentsView.insulinDescriptionPlaceholder : Texts_NovoPen.insulinNamePlaceholder,
                                  text: $viewModel.enteredInsulinDescription)
                            .multilineTextAlignment(.trailing)
                            .textFieldStyle(.plain)
                            .foregroundStyle(Color(.colorSecondary))
                    }
                }

                // Experimental prediction inputs, stored in the treatment's notes.
                if viewModel.showsExperimentalMacros {
                    gramsField(ExperimentalTexts.text("protein", "Protein"), text: $viewModel.enteredProtein)
                    gramsField(ExperimentalTexts.text("fat", "Fat"), text: $viewModel.enteredFat)
                }

                if viewModel.showsExperimentalIntensity {
                    Picker(ExperimentalTexts.text("intensity", "Intensity"), selection: $viewModel.selectedIntensity) {
                        Text(ExperimentalTexts.text("intensityNotSet", "Not set")).tag(ExperimentalExerciseIntensity?.none)
                        ForEach(ExperimentalExerciseIntensity.allCases, id: \.self) { intensity in
                            Text(intensity.title).tag(ExperimentalExerciseIntensity?.some(intensity))
                        }
                    }
                    .foregroundStyle(Color(.colorPrimary))
                }

                // Experimental insulin support: the insulin is named in the treatment's notes.
                if viewModel.showsExperimentalInsulinChoice {
                    if viewModel.selectedType == .Insulin {
                        Picker(ExperimentalTexts.text("insulin", "Insulin"), selection: $viewModel.selectedBolusInsulin) {
                            Text(String(format: ExperimentalTexts.text("insulinDefault", "Default (%@)"),
                                        UserDefaults.standard.experimentalBolusInsulin.shortName))
                                .tag(InsulinProfile?.none)
                            ForEach(viewModel.bolusInsulinChoices, id: \.self) { insulin in
                                Text(insulin.shortName).tag(InsulinProfile?.some(insulin))
                            }
                        }
                        .foregroundStyle(Color(.colorPrimary))
                    } else {
                        Menu {
                            ForEach(InsulinProfile.perDoseBasalChoices, id: \.self) { insulin in
                                Button(insulin.displayName) { viewModel.enteredInsulinDescription = insulin.shortName }
                            }
                        } label: {
                            Label(ExperimentalTexts.text("chooseInsulin", "Choose an insulin"), systemImage: "list.bullet")
                        }
                    }
                }

                if viewModel.showsNotesEditor {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(Texts_TreatmentsView.notes)
                        TextEditor(text: $viewModel.enteredNotesValue)
                            .frame(minHeight: 120)
                            .padding(6)
                            .background(ConstantsAppColors.groupedBackground)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                            .foregroundStyle(Color(.colorSecondary))
                            .overlay(alignment: .topLeading) {
                                if viewModel.enteredNotesValue.isEmpty {
                                    Text(Texts_TreatmentsView.notePlaceholder)
                                        .foregroundStyle(Color(.placeholderText))
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 14)
                                }
                            }
                    }
                }
            }

            mealSection()
            if viewModel.showsDoseCalculator {
                DoseCalculatorSection(viewModel: viewModel)
            }

            Section {
                LabeledContent(Texts_TreatmentsView.enteredBy) {
                    TextField(Texts_Common.unknown, text: $viewModel.enteredByValue)
                        .disabled(viewModel.isMeterReading)
                        .multilineTextAlignment(.trailing)
                        .textFieldStyle(.plain)
                        .foregroundStyle(Color(.colorSecondary))
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
            }

            if let onDelete = onDelete, !viewModel.isAddMode {
                Section {
                    Button(role: .destructive, action: onDelete) {
                        Text(Texts_TreatmentsView.deleteTreatment)
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .ipadReadableContentWidth(720)
        .alert(item: $viewModel.alertMessage) { message in
            Alert(
                title: Text(message.title),
                message: Text(message.message),
                dismissButton: .default(Text(Texts_Common.Ok))
            )
        }
        .onAppear {
            viewModel.validateSelectedDateIfNeeded()
            viewModel.refreshDoseInputs()
        }
        .onChange(of: scenePhase) { _, phase in
            // Glucose and insulin on board age while the app is in the background.
            if phase == .active { viewModel.refreshDoseInputs() }
        }
        .onChange(of: viewModel.selectedType) { _ in
            viewModel.validateSelectedDateIfNeeded()
        }
        .onChange(of: viewModel.selectedDate) { _ in
            viewModel.validateSelectedDateIfNeeded()
        }
    }

    @ViewBuilder private func editorFooterView() -> some View {
        if viewModel.selectedType == .BasalInjection, viewModel.didPrefillBasalInjection {
            Text(Texts_TreatmentsView.basalInjectionCopiedFooter)
        }

        if let helperText = viewModel.helperText {
            Text(helperText)
                .foregroundStyle(Color(.systemRed))
        }
    }
}

/// The dose calculator under a new carb entry (Experimental, off by default): arithmetic on the logged
/// treatments and the model's numbers, never medical advice. The suggestion is written out as a sum (mock-up 17).
private struct DoseCalculatorSection: View {
    @ObservedObject var viewModel: TreatmentEditorViewModel

    var body: some View {
        if let warning = viewModel.doseWarning {
            let color = warning.level == .veryLow ? Color(.systemRed) : Color(.systemOrange)
            Section {
                Label {
                    Text(UncoveredInsulinChip.text(units: warning.uncoveredUnits, isVeryLow: warning.level == .veryLow))
                        .foregroundStyle(ConstantsAppColors.primaryText)
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(color)
                }
                .font(.subheadline)
                .listRowBackground(tintedCard(color))
            } header: {
                title
            }
        }
        Section {
            if let advice = viewModel.doseAdvice {
                content(advice)
            }
            if viewModel.logsSuggestedInsulin || offersInsulin {
                insulinRows
            }
        } header: {
            if viewModel.doseWarning == nil { title }
        } footer: {
            Label(ExperimentalTexts.text("doseCalculatorFooter", "Not medical advice. Check it against your own rules."), systemImage: "info.circle")
        }
    }

    private var title: some View {
        Text(ExperimentalTexts.text("doseCalculator", "Dose calculator"))
    }

    private func tintedCard(_ color: Color) -> some View {
        ZStack {
            ConstantsAppColors.card
            color.opacity(0.14)
        }
    }

    @ViewBuilder private var insulinRows: some View {
        Toggle(ExperimentalTexts.text("doseAlsoLog", "Also log this insulin"), isOn: $viewModel.logsSuggestedInsulin)
        if viewModel.logsSuggestedInsulin {
            LabeledContent(ExperimentalTexts.text("insulin", "Insulin")) {
                HStack(spacing: 6) {
                    TextField("0", text: Binding(get: { viewModel.suggestedInsulinAmount },
                                                 set: { viewModel.editSuggestedInsulinAmount($0) }))
                        .keyboardType(.decimalPad)
                        .multilineTextAlignment(.trailing)
                        .textFieldStyle(.plain)
                        .foregroundStyle(Color(.colorSecondary))
                        .frame(maxWidth: .infinity, alignment: .trailing)
                    Text(TreatmentType.Insulin.unit()).foregroundStyle(Color(.colorTertiary))
                }
            }
        }
    }

    private var offersInsulin: Bool {
        if case .suggestion(let suggestion)? = viewModel.doseAdvice { return suggestion.totalUnits > 0 }
        return false
    }

    // MARK: Texts, the entry panel says the same in one line

    static func lowText(_ mgDl: Double) -> String {
        String(format: ExperimentalTexts.text("doseLow", "Glucose is %@: treat the low first. No dose is suggested."),
               glucose(mgDl) + " " + glucoseUnit)
    }

    static var tooMuchText: String {
        ExperimentalTexts.text("doseTooMuch", "The result is over 50 U: check the carbs and your numbers.")
    }

    /// "Suggested dose: 7 U (food 6.2, correction 0.8)". The insulin on board is already off the correction.
    static func suggestionText(_ calculation: DoseCalculation) -> String {
        let total = ExperimentalTexts.text("doseSuggested", "Suggested dose") + ": " + units(calculation.total)
        guard calculation.correction > 0 else { return total }
        return total + " " + String(format: ExperimentalTexts.text("doseParts", "(food %@, correction %@)"),
                                    number(calculation.food), number(calculation.correction))
    }

    static func number(_ value: Double) -> String { value.formatted(.number.precision(.fractionLength(0...2))) }

    static func units(_ value: Double) -> String {
        String(format: ExperimentalTexts.text("unitsValue", "%@ U"), number(value))
    }

    private static func glucose(_ mgDl: Double) -> String {
        mgDl.mgDlToMmolAndToString(mgDl: UserDefaults.standard.bloodGlucoseUnitIsMgDl)
    }

    private static var glucoseUnit: String {
        UserDefaults.standard.bloodGlucoseUnitIsMgDl ? Texts_Common.mgdl : Texts_Common.mmol
    }

    // MARK: Advice

    @ViewBuilder private func content(_ advice: ExperimentalDoseCalculator.Advice) -> some View {
        switch advice {
        case .suggestion(let suggestion):
            if let calculation = viewModel.doseCalculation, let request = viewModel.doseRequest {
                foodRow(calculation, request)
                correctionRow(calculation, suggestion, request)
                totalRow(calculation)
            }
        case .low(let mgDl):
            lowRow(mgDl)
        case .needsOwnValues:
            note(ExperimentalTexts.text("doseNeedsValues", "Set your carb ratio and insulin sensitivity first: Settings > Experimental features > Treatments and devices > Dose calculator."))
        case .externalInsulin:
            note(ExperimentalTexts.text("doseExternalInsulin", "Your pump or loop system owns insulin on board, so no dose is worked out here."))
        case .notNow:
            note(ExperimentalTexts.text("doseNotNow", "A dose is suggested only for a meal within 15 minutes of now."))
        case .noTreatments:
            note(ExperimentalTexts.text("doseNoTreatments", "The treatments could not be read."))
        case .noCarbs:
            note(ExperimentalTexts.text("doseNoCarbs", "Enter the carbs for a suggestion."))
        case .tooMuch:
            note(Self.tooMuchText, color: Color(.systemRed))
        }
    }

    private func note(_ text: String, color: Color = Color(.colorSecondary)) -> some View {
        Text(text).font(.footnote).foregroundStyle(color)
    }

    private func foodRow(_ calculation: DoseCalculation, _ request: ExperimentalDoseCalculator.Request) -> some View {
        var carbs = MealComposition.gramsText(request.carbs ?? 0)
        if calculation.tailCarbs > 0 {
            carbs += " " + String(format: ExperimentalTexts.text("doseTail", "and %@ for protein and fat"), MealComposition.gramsText(calculation.tailCarbs))
        }
        let detail = String(format: ExperimentalTexts.text("doseFoodDetail", "%@, %@ per unit"), carbs, MealComposition.gramsText(request.carbRatio))
        return part(.Carbs, title: ExperimentalTexts.text("doseFoodTitle", "Food"), detail: detail) { amount(calculation.food) }
            .accessibilityElement(children: .combine)
    }

    /// The correction in full, the insulin on board taken off it, and what is left. One line when nothing is taken off.
    private func correctionRow(_ calculation: DoseCalculation, _ suggestion: ExperimentalDoseCalculator.Suggestion,
                               _ request: ExperimentalDoseCalculator.Request) -> some View {
        VStack(spacing: 8) {
            part(.BgCheck, title: ExperimentalTexts.text("doseCorrectionTitle", "Correction"),
                 detail: correctionDetail(calculation, suggestion, request)) {
                if calculation.credit > 0 {
                    step(calculation.fullCorrection)
                } else {
                    amount(calculation.correction)
                }
            }
            if calculation.credit > 0 {
                HStack {
                    Text(creditTitle(calculation, suggestion))
                    Spacer(minLength: 8)
                    step(-calculation.credit, color: ConstantsAppColors.insulinOnBoard)
                }
                .font(.subheadline)
                .padding(.leading, SumLayout.textIndent)
                Divider()
                    .padding(.leading, SumLayout.textIndent)
                HStack {
                    Text(ExperimentalTexts.text("doseCorrectionLeft", "correction left"))
                        .font(.subheadline)
                        .foregroundStyle(Color(.colorSecondary))
                    Spacer(minLength: 8)
                    amount(calculation.correction)
                }
                .padding(.leading, SumLayout.textIndent)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func correctionDetail(_ calculation: DoseCalculation, _ suggestion: ExperimentalDoseCalculator.Suggestion,
                                  _ request: ExperimentalDoseCalculator.Request) -> String {
        guard let mgDl = suggestion.glucoseMgDl else {
            return ExperimentalTexts.text("doseNoReading", "No reading in the last 15 minutes: food only, no correction.")
        }
        let target = Self.glucose(request.targetMgDl)
        if calculation.fullCorrection > 0 {
            let text = String(format: ExperimentalTexts.text("doseAboveTarget", "%@ to target %@, %@ per unit"),
                              Self.glucose(mgDl), target, Self.glucose(request.sensitivityMgDl))
            return calculation.credit > 0 ? text : text + ", " + onBoard(suggestion)
        }
        return String(format: ExperimentalTexts.text("doseNotAboveTarget", "%@, not above target %@"), Self.glucose(mgDl), target)
            + ", " + onBoard(suggestion)
    }

    private func onBoard(_ suggestion: ExperimentalDoseCalculator.Suggestion) -> String {
        String(format: ExperimentalTexts.text("doseOnBoard", "%@ on board"), Self.units(suggestion.insulinOnBoard))
    }

    /// Says how much is on board when only a part of it is needed here.
    private func creditTitle(_ calculation: DoseCalculation, _ suggestion: ExperimentalDoseCalculator.Suggestion) -> String {
        let title = ExperimentalTexts.text("doseMinusOnBoard", "minus insulin on board")
        guard suggestion.insulinOnBoard - calculation.credit >= 0.01 else { return title }
        return title + " " + String(format: ExperimentalTexts.text("doseOfOnBoard", "(%@ in all)"), Self.units(suggestion.insulinOnBoard))
    }

    private func totalRow(_ calculation: DoseCalculation) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(ExperimentalTexts.text("doseSuggested", "Suggested dose"))
                    .font(.headline)
                Text(String(format: ExperimentalTexts.text("doseRounding", "%@ + %@, rounded down to %@ steps"), Self.number(calculation.food),
                            Self.number(calculation.correction), Self.units(calculation.step)))
                    .font(.caption)
                    .foregroundStyle(Color(.colorSecondary))
            }
            Spacer(minLength: 8)
            Text(Self.units(calculation.total))
                .font(.largeTitle.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(ConstantsAppColors.insulinOnBoard)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
        .accessibilityElement(children: .combine)
    }

    /// No dose below the low value: the glucose, that value and the insulin still to act instead.
    private func lowRow(_ mgDl: Double) -> some View {
        let red = Color(.systemRed)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.title2)
                    .foregroundStyle(red)
                VStack(alignment: .leading, spacing: 2) {
                    Text(ExperimentalTexts.text("doseLowTitle", "Treat the low first"))
                        .font(.headline)
                        .foregroundStyle(red)
                    Text(ExperimentalTexts.text("doseLowNoDose", "No dose is suggested."))
                        .font(.subheadline)
                }
            }
            HStack(spacing: 10) {
                Text(Self.glucose(mgDl))
                    .font(.system(size: 46, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(red)
                VStack(alignment: .leading, spacing: 2) {
                    Text(Self.glucoseUnit + readingAge)
                    if let request = viewModel.doseRequest {
                        Text(String(format: ExperimentalTexts.text("doseLowLimit", "limit %@"), Self.glucose(request.lowMgDl)))
                    }
                }
                .font(.footnote)
                .foregroundStyle(Color(.colorSecondary))
            }
            if let insulin = viewModel.doseRequest?.insulinOnBoard {
                LabeledContent(ExperimentalTexts.text("doseOnBoardTitle", "Insulin on board")) {
                    Text(Self.units(insulin))
                        .monospacedDigit()
                        .foregroundStyle(ConstantsAppColors.insulinOnBoard)
                }
                .font(.subheadline)
            }
            note(ExperimentalTexts.text("doseCarbsCanBeSaved", "The carbs can be saved."))
        }
        .accessibilityElement(children: .combine)
        .listRowBackground(tintedCard(red))
    }

    /// ", 3 min ago"; nothing for a reading of the last minute.
    private var readingAge: String {
        guard let date = viewModel.doseRequest?.reading?.date else { return "" }
        let minutes = Int(Date().timeIntervalSince(date) / 60)
        return minutes > 0 ? ", " + String(format: Texts_TreatmentsView.entryMinutesAgo, minutes) : ""
    }

    // MARK: Parts of the sum

    private enum SumLayout {
        static let iconWidth: CGFloat = 26
        static let textIndent: CGFloat = iconWidth + 10
    }

    private func part<Amount: View>(_ type: TreatmentType, title: String, detail: String, @ViewBuilder amount: () -> Amount) -> some View {
        HStack(spacing: 10) {
            type.iconView()
                .frame(width: SumLayout.iconWidth)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(Color(.colorSecondary))
            }
            Spacer(minLength: 8)
            amount()
        }
    }

    /// An amount that goes into the total.
    private func amount(_ value: Double) -> some View {
        Text(Self.number(value))
            .font(.title3.weight(.semibold))
            .monospacedDigit()
    }

    /// An amount on the way to one, set back from the column that adds up.
    private func step(_ value: Double, color: Color = Color(.colorSecondary)) -> some View {
        Text(Self.number(value))
            .monospacedDigit()
            .foregroundStyle(color)
            .padding(.trailing, 44)
    }
}

// MARK: - Entry panel

/// The short panel a new entry opens as on the iPhone (mock-up 9 of `new-entry-design`, the owner's choice): the type
/// as a menu, the amount with a ruler under it, and a button that says what will be saved. Home keeps its chart above
/// the panel. "More" opens the full form with the same draft, so every field of the form stays reachable.
enum TreatmentEntryPanelLayout {
    /// The panel's height at the default text size, without the bottom safe area.
    static let height: CGFloat = 322
    /// How much of the panel lies over the tab bar, which Home's content ends above.
    static let tabBarOverlap: CGFloat = 44
}

/// The colour of an entry in the panel and on Home's chart.
enum TreatmentEntryColors {
    /// The colours of the chart's IOB and COB capsules for insulin and carbs, the type's own colour for the rest.
    static func tint(for type: TreatmentType) -> Color {
        switch type {
        case .Insulin: return ConstantsAppColors.insulinOnBoard
        case .Carbs: return ConstantsAppColors.carbsOnBoard
        case .Note: return ConstantsAppColors.accent
        default: return type.iconColor
        }
    }

    /// Black on the dark theme's bright orange and pale pink, white on everything else.
    static func text(on type: TreatmentType) -> Color {
        switch type {
        case .Carbs, .BasalInjection: return Color(.systemBackground)
        default: return .white
        }
    }
}

/// The types of a new entry, as a menu behind any label.
private struct TreatmentTypeMenu<Content: View>: View {
    let select: (TreatmentType) -> Void
    @ViewBuilder let label: () -> Content

    var body: some View {
        Menu {
            ForEach(TreatmentEditorViewModel.supportedTreatmentTypes, id: \.rawValue) { type in
                Button {
                    select(type)
                } label: {
                    Label(type.asString(), systemImage: type.iconSystemName)
                }
            }
        } label: {
            label()
        }
        .menuOrder(.fixed)
        .accessibilityHint(Texts_TreatmentsView.treatmentType)
    }
}

/// Owns the sheet: its height, the chosen type, and a fresh draft for each type, as the type list did. A number typed
/// as grams never becomes units. Only a time the person picked goes along to the next type.
private struct TreatmentEntryPanel: View {
    let coreDataManager: CoreDataManager
    let onSave: () -> Void
    let onCancel: () -> Void
    let draftChanged: ((TreatmentDraftMark?) -> Void)?

    @State private var type: TreatmentType
    @State private var pickedDate: Date?
    @State private var showsForm = false
    @ScaledMetric(relativeTo: .body) private var height = TreatmentEntryPanelLayout.height
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    init(coreDataManager: CoreDataManager, initialType: TreatmentType, onSave: @escaping () -> Void,
         onCancel: @escaping () -> Void, draftChanged: ((TreatmentDraftMark?) -> Void)?) {
        self.coreDataManager = coreDataManager
        self.onSave = onSave
        self.onCancel = onCancel
        self.draftChanged = draftChanged
        _type = State(initialValue: initialType)
    }

    /// The panel has no room for accessibility text sizes or for a phone on its side.
    private var needsForm: Bool { dynamicTypeSize.isAccessibilitySize || verticalSizeClass == .compact }

    var body: some View {
        let isForm = showsForm || needsForm
        let detents: Set<PresentationDetent> = isForm ? [.large] : [.height(height)]

        TreatmentEntryDraftView(
            coreDataManager: coreDataManager,
            type: type,
            pickedDate: pickedDate,
            isForm: isForm,
            canLeaveForm: !needsForm,
            showForm: { showsForm = $0 },
            selectType: { newType, date in
                pickedDate = date
                type = newType
            },
            onSave: onSave,
            onCancel: onCancel,
            draftChanged: draftChanged
        )
        .id(type)
        .presentationDetents(detents)
        .presentationDragIndicator(.hidden)
        .presentationBackground(isForm ? ConstantsAppColors.groupedBackground : ConstantsAppColors.card)
        // Home's chart can still be moved. Other screens wait behind the panel.
        .presentationBackgroundInteraction(draftChanged != nil && !isForm ? .enabled : .automatic)
    }
}

/// One draft, shown as the panel or as the form.
private struct TreatmentEntryDraftView: View {
    @StateObject private var viewModel: TreatmentEditorViewModel

    let coreDataManager: CoreDataManager
    let pickedDate: Date?
    let isForm: Bool
    let canLeaveForm: Bool
    let showForm: (Bool) -> Void
    /// The new type, and the time when the person picked one.
    let selectType: (TreatmentType, Date?) -> Void
    let onSave: () -> Void
    let onCancel: () -> Void
    let draftChanged: ((TreatmentDraftMark?) -> Void)?

    @State private var openedAt = Date()
    @State private var hasPickedDate = false
    @State private var isPrepared = false
    /// A second tap while the sheet closes must not save a second entry.
    @State private var isSaved = false
    @State private var showsFoodLibrary = false
    @State private var showsFoodPhoto = false
    @State private var showsDictation = false
    @State private var showsDatePicker = false
    @FocusState private var focus: Field?
    @Environment(\.scenePhase) private var scenePhase

    private enum Field { case amount, note }

    init(coreDataManager: CoreDataManager, type: TreatmentType, pickedDate: Date?, isForm: Bool, canLeaveForm: Bool,
         showForm: @escaping (Bool) -> Void, selectType: @escaping (TreatmentType, Date?) -> Void,
         onSave: @escaping () -> Void, onCancel: @escaping () -> Void, draftChanged: ((TreatmentDraftMark?) -> Void)?) {
        _viewModel = StateObject(wrappedValue: TreatmentEditorViewModel(
            coreDataManager: coreDataManager,
            treatmentToEdit: nil,
            initialType: type
        ))
        self.coreDataManager = coreDataManager
        self.pickedDate = pickedDate
        self.isForm = isForm
        self.canLeaveForm = canLeaveForm
        self.showForm = showForm
        self.selectType = selectType
        self.onSave = onSave
        self.onCancel = onCancel
        self.draftChanged = draftChanged
    }

    var body: some View {
        ZStack {
            if isForm {
                formScreen
            } else {
                panel
            }
        }
        .onAppear(perform: prepare)
        .onChange(of: draftMark, initial: true) { _, mark in
            draftChanged?(mark)
        }
    }

    /// Once per draft: the time picked for the previous type, and the keyboard for what the ruler cannot enter.
    private func prepare() {
        guard !isPrepared else { return }
        isPrepared = true
        if let pickedDate {
            hasPickedDate = true
            viewModel.selectedDate = pickedDate
        }
        viewModel.validateSelectedDateIfNeeded()
        viewModel.refreshDoseInputs()
        guard !isForm else { return }
        if viewModel.selectedType == .Note {
            focus = .note
        } else if rulerStep == nil {
            focus = .amount
        }
    }

    private func save() {
        guard !isSaved, viewModel.saveTreatment() else { return }
        isSaved = true
        onSave()
    }

    private func chooseType(_ type: TreatmentType) {
        guard type != viewModel.selectedType else { return }
        // The form's date field sets the time without telling the panel.
        let isPicked = hasPickedDate || abs(viewModel.selectedDate.timeIntervalSince(openedAt)) > 30
        selectType(type, isPicked ? viewModel.selectedDate : nil)
    }

    // MARK: - What is being entered

    private var unitText: String {
        // The type's own unit for a basal injection is the untranslated "U" that Nightscout gets.
        viewModel.selectedType == .BasalInjection ? Texts_TreatmentsView.insulinUnit : viewModel.unitText
    }

    private var amountWithUnit: String? {
        viewModel.amountToSaveText.map { $0 + " " + unitText }
    }

    private var draftMark: TreatmentDraftMark {
        TreatmentDraftMark(type: viewModel.selectedType, date: viewModel.selectedDate, amount: amountWithUnit)
    }

    private var rulerStep: Double? {
        TreatmentAmountRuler.step(for: viewModel.selectedType, habitStep: viewModel.amountHabit?.step)
    }

    private var tint: Color { TreatmentEntryColors.tint(for: viewModel.selectedType) }

    private var saveTitle: String {
        if viewModel.selectedType == .Note { return Texts_TreatmentsView.entrySaveNote }
        guard let amount = amountWithUnit else { return Texts_TreatmentsView.saveTreatment }
        switch viewModel.selectedType {
        case .Insulin: return String(format: Texts_TreatmentsView.entrySaveBolus, amount)
        case .BasalInjection: return String(format: Texts_TreatmentsView.entrySaveBasal, amount)
        case .BgCheck: return String(format: Texts_TreatmentsView.entrySaveBgCheck, amount)
        case .Exercise: return String(format: Texts_TreatmentsView.entrySaveExercise, amount)
        case .Ketones: return String(format: Texts_TreatmentsView.entrySaveKetones, amount)
        case .Carbs:
            if let insulin = viewModel.pairedInsulinText {
                return String(format: Texts_TreatmentsView.entrySaveCarbsAndBolus, amount, insulin + " " + Texts_TreatmentsView.insulinUnit)
            }
            return String(format: Texts_TreatmentsView.entrySaveCarbs, amount)
        default: return Texts_TreatmentsView.saveTreatment
        }
    }

    // MARK: - Form

    private var formScreen: some View {
        NavigationStack {
            TreatmentEditorView(viewModel: viewModel, onDelete: nil, selectType: chooseType)
                .navigationTitle(viewModel.navigationTitle)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .navigationBarLeading) {
                        if canLeaveForm {
                            Button {
                                showForm(false)
                            } label: {
                                Image(systemName: "chevron.down")
                            }
                            .foregroundStyle(ConstantsAppColors.toolbarNeutralAction)
                            .accessibilityLabel(Texts_TreatmentsView.entryLess)
                        } else {
                            Button(Texts_Common.Cancel, action: onCancel)
                                .foregroundStyle(ConstantsAppColors.toolbarNeutralAction)
                        }
                    }
                    ToolbarItem(placement: .navigationBarTrailing) {
                        Button(Texts_TreatmentsView.saveTreatment, action: save)
                            .tint(ConstantsAppColors.toolbarAction)
                            .disabled(!viewModel.canSaveTreatment || isSaved)
                    }
                }
        }
    }

    // MARK: - Panel

    private var panel: some View {
        VStack(spacing: 0) {
            header
            Spacer(minLength: 4)
            if viewModel.selectedType == .Note {
                noteField
            } else {
                amountField
                if let step = rulerStep {
                    TreatmentAmountRulerView(
                        name: viewModel.selectedType.asString(),
                        value: amountWithUnit,
                        amount: viewModel.enteredAmount,
                        step: step,
                        maximum: TreatmentAmountRuler.maximum(for: viewModel.selectedType),
                        tint: tint,
                        amountChanged: viewModel.enterAmount
                    )
                }
            }
            Spacer(minLength: 4)
            infoLine
            Spacer(minLength: 4)
            chips
            saveButton
                .padding(.top, 10)
        }
        .padding(.horizontal, 16)
        .padding(.top, 14)
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            // A tap beside the controls puts the keyboard away.
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture { focus = nil }
        }
        .alert(item: $viewModel.alertMessage) { message in
            Alert(
                title: Text(message.title),
                message: Text(message.message),
                dismissButton: .default(Text(Texts_Common.Ok))
            )
        }
        .onChange(of: viewModel.selectedDate) { _, _ in
            viewModel.validateSelectedDateIfNeeded()
        }
        .onChange(of: scenePhase) { _, phase in
            // Glucose and insulin on board age while the app is in the background.
            if phase == .active { viewModel.refreshDoseInputs() }
        }
        .sheet(isPresented: $showsDictation) {
            TreatmentDictationView(coreDataManager: coreDataManager, onSave: onSave, onCancel: { showsDictation = false })
        }
        .sheet(isPresented: $showsDatePicker) { dateSheet }
    }

    private var header: some View {
        HStack(spacing: 10) {
            TreatmentTypeMenu(select: chooseType) {
                HStack(spacing: 8) {
                    Image(systemName: viewModel.selectedType.iconSystemName)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(tint)
                    Text(viewModel.selectedType.asString())
                        .font(.headline)
                        .foregroundStyle(ConstantsAppColors.primaryText)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(ConstantsAppColors.secondaryText)
                }
                .frame(minHeight: 36)
                .contentShape(Rectangle())
            }
            Spacer(minLength: 0)
            if focus == nil {
                roundButton("mic", label: TreatmentDictationTexts.text("title", "Dictate treatment")) { showsDictation = true }
            } else {
                roundButton("keyboard.chevron.compact.down", label: Texts_TreatmentsView.entryHideKeyboard) { focus = nil }
            }
            roundButton("xmark", label: Texts_Common.Cancel, action: onCancel)
        }
    }

    private func roundButton(_ systemImage: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(ConstantsAppColors.primaryText)
                .frame(width: 34, height: 34)
                .background(ConstantsAppColors.secondCard, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    /// The amount is as wide as its digits, so that the unit stays beside it.
    private var amountField: some View {
        let shown = viewModel.enteredValue.isEmpty ? viewModel.valuePlaceholder : viewModel.enteredValue
        return HStack(alignment: .firstTextBaseline, spacing: 2) {
            Text(shown)
                .opacity(0)
                .accessibilityHidden(true)
                .padding(.horizontal, 6)
                .overlay {
                    TextField(viewModel.valuePlaceholder, text: $viewModel.enteredValue)
                        .keyboardType(.decimalPad)
                        .multilineTextAlignment(.center)
                        .textFieldStyle(.plain)
                        .focused($focus, equals: .amount)
                        .accessibilityLabel(viewModel.selectedType.asString())
                }
            Text(unitText)
                .font(.title3.weight(.medium))
                .foregroundStyle(ConstantsAppColors.secondaryText)
        }
        .font(.system(size: 52, weight: .semibold))
        .monospacedDigit()
        .foregroundStyle(tint)
        .lineLimit(1)
        .minimumScaleFactor(0.5)
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
        .onTapGesture { focus = .amount }
    }

    private var noteField: some View {
        TextField(Texts_TreatmentsView.notePlaceholder, text: $viewModel.enteredNotesValue, axis: .vertical)
            .lineLimit(3 ... 4)
            .textFieldStyle(.plain)
            .foregroundStyle(ConstantsAppColors.primaryText)
            .focused($focus, equals: .note)
            .padding(12)
            .background(ConstantsAppColors.secondCard, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    // MARK: Information

    private struct Info {
        let text: String
        var systemImage: String?
        var color = ConstantsAppColors.secondaryText
        /// The form explains the calculator's line and holds its switch.
        var opensForm = false
    }

    /// The most important thing to know before saving. The form shows all of them.
    private var info: Info? {
        if let helper = viewModel.helperText {
            return Info(text: helper, color: Color(.systemRed))
        }
        if viewModel.showsDoseCalculator {
            if let warning = viewModel.doseWarning {
                let isVeryLow = warning.level == .veryLow
                return Info(text: UncoveredInsulinChip.text(units: warning.uncoveredUnits, isVeryLow: isVeryLow),
                            systemImage: "exclamationmark.triangle.fill",
                            color: isVeryLow ? Color(.systemRed) : Color(.systemOrange), opensForm: true)
            }
            switch viewModel.doseAdvice {
            case .low(let mgDl)?:
                return Info(text: DoseCalculatorSection.lowText(mgDl), color: Color(.systemRed), opensForm: true)
            case .tooMuch?:
                return Info(text: DoseCalculatorSection.tooMuchText, color: Color(.systemRed), opensForm: true)
            case .suggestion?:
                if let calculation = viewModel.doseCalculation {
                    return Info(text: DoseCalculatorSection.suggestionText(calculation), systemImage: "function", opensForm: true)
                }
            default:
                break
            }
        }
        if let carbs = viewModel.uncoveredCarbs {
            return Info(text: String(format: ExperimentalTexts.text("assist.uncovered", "%@ g of carbs in the last 90 minutes have no bolus yet."),
                                     carbs.stringWithoutTrailingZeroes), systemImage: "fork.knife")
        }
        if viewModel.selectedType == .Carbs, let meal = viewModel.mealComposition {
            return Info(text: meal.summary, systemImage: "fork.knife")
        }
        if viewModel.selectedType == .BasalInjection, viewModel.didPrefillBasalInjection {
            return Info(text: Texts_TreatmentsView.basalInjectionCopiedFooter)
        }
        return nil
    }

    @ViewBuilder private var infoLine: some View {
        if let info {
            if info.opensForm {
                Button {
                    showForm(true)
                } label: {
                    HStack(spacing: 6) {
                        infoLabel(info)
                        Image(systemName: "chevron.right")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(ConstantsAppColors.secondaryText)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            } else {
                infoLabel(info)
            }
        }
    }

    private func infoLabel(_ info: Info) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            if let systemImage = info.systemImage {
                Image(systemName: systemImage)
            }
            Text(info.text)
                .lineLimit(2)
                .minimumScaleFactor(0.85)
        }
        .font(.footnote)
        .foregroundStyle(info.color)
    }

    // MARK: Chips

    private var chips: some View {
        HStack(spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    timeChip
                    typeChips
                    usualChip
                }
            }
            chip(Texts_TreatmentsView.entryMore) { showForm(true) }
        }
        .frame(height: 36)
    }

    private func chip(_ title: String, systemImage: String? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) { chipLabel(title, systemImage: systemImage) }
            .buttonStyle(.plain)
    }

    private func chipLabel(_ title: String, systemImage: String? = nil, color: Color = ConstantsAppColors.primaryText) -> some View {
        HStack(spacing: 5) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.system(size: 12, weight: .medium))
            }
            Text(title)
                .font(.subheadline.weight(.medium))
                .lineLimit(1)
        }
        .foregroundStyle(color)
        .padding(.horizontal, 13)
        .frame(height: 36)
        .background(ConstantsAppColors.secondCard, in: Capsule())
        .contentShape(Capsule())
    }

    private var timeChip: some View {
        Menu {
            Button(Texts_TreatmentsView.entryNow) { pickDate(Date()) }
            ForEach([10, 20, 30, 45, 60], id: \.self) { minutes in
                Button(String(format: Texts_TreatmentsView.entryMinutesAgo, minutes)) {
                    pickDate(Date().addingTimeInterval(TimeInterval(-minutes * 60)))
                }
            }
            Button(Texts_TreatmentsView.entryOtherTime) { showsDatePicker = true }
        } label: {
            chipLabel(timeText, systemImage: "clock")
        }
        .menuOrder(.fixed)
        .accessibilityLabel(Texts_BgReadings.date)
        .accessibilityValue(timeText)
    }

    private var timeText: String {
        let now = Date()
        guard abs(viewModel.selectedDate.timeIntervalSince(now)) >= 60 else { return Texts_TreatmentsView.entryNow }
        return TreatmentDictationFormat.timeText(viewModel.selectedDate, now: now)
    }

    private func pickDate(_ date: Date) {
        hasPickedDate = true
        viewModel.selectedDate = date
    }

    private var dateSheet: some View {
        NavigationStack {
            DatePicker(Texts_BgReadings.date,
                       selection: Binding(get: { viewModel.selectedDate }, set: { pickDate($0) }),
                       in: ...viewModel.latestSelectableDate, displayedComponents: [.date, .hourAndMinute])
                .datePickerStyle(.graphical)
                .padding(.horizontal)
                .frame(maxHeight: .infinity, alignment: .top)
                .navigationTitle(Texts_TreatmentsView.entryOtherTime)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(Texts_Common.Ok) { showsDatePicker = false }
                            .tint(ConstantsAppColors.toolbarAction)
                    }
                }
        }
        .presentationDetents([.large])
    }

    @ViewBuilder private var usualChip: some View {
        if let usual = viewModel.amountHabit?.usual {
            chip(String(format: ExperimentalTexts.text("assist.usual", "Usual: %@"), TreatmentAmountRuler.text(usual) + " " + unitText)) {
                viewModel.enterAmount(usual)
            }
        }
    }

    @ViewBuilder private var typeChips: some View {
        switch viewModel.selectedType {
        case .Insulin:
            if viewModel.showsExperimentalInsulinChoice { bolusInsulinChip }
        case .BasalInjection:
            basalInsulinChip
        case .Carbs:
            foodChips
        case .Exercise:
            if viewModel.showsExperimentalIntensity { intensityChip }
        default:
            EmptyView()
        }
    }

    private var bolusInsulinChip: some View {
        let standard = UserDefaults.standard.experimentalBolusInsulin
        return Menu {
            Button(String(format: ExperimentalTexts.text("insulinDefault", "Default (%@)"), standard.shortName)) {
                viewModel.selectedBolusInsulin = nil
            }
            ForEach(viewModel.bolusInsulinChoices, id: \.self) { insulin in
                Button(insulin.shortName) { viewModel.selectedBolusInsulin = insulin }
            }
        } label: {
            chipLabel((viewModel.selectedBolusInsulin ?? standard).shortName)
        }
        .accessibilityLabel(ExperimentalTexts.text("insulin", "Insulin"))
    }

    /// A basal injection is not saved without its insulin, so a missing one stands out. The name is typed in the form
    /// unless the insulins are on.
    @ViewBuilder private var basalInsulinChip: some View {
        let name = viewModel.enteredInsulinDescription.trimmingCharacters(in: .whitespacesAndNewlines)
        let label = chipLabel(name.isEmpty ? Texts_TreatmentsView.insulinDescription : name,
                              systemImage: name.isEmpty ? "exclamationmark.circle" : nil,
                              color: name.isEmpty ? ConstantsAppColors.caution : ConstantsAppColors.primaryText)
        if viewModel.showsExperimentalInsulinChoice {
            Menu {
                ForEach(InsulinProfile.perDoseBasalChoices, id: \.self) { insulin in
                    Button(insulin.displayName) { viewModel.enteredInsulinDescription = insulin.shortName }
                }
            } label: {
                label
            }
        } else {
            Button {
                showForm(true)
            } label: {
                label
            }
            .buttonStyle(.plain)
        }
    }

    @ViewBuilder private var foodChips: some View {
        chip(Texts_TreatmentsView.entryFood, systemImage: "fork.knife") { showsFoodLibrary = true }
            .accessibilityLabel(ExperimentalTexts.text("food.library", "Food library"))
            .sheet(isPresented: $showsFoodLibrary) {
                // An entry that already has a meal opens it, so that it can be corrected.
                FoodPickerView(initialMeal: viewModel.mealComposition?.ingredients(library: FoodLibrary.all()) ?? []) { totals in
                    viewModel.applyMeal(totals)
                }
            }
        if UserDefaults.standard.experimentalFoodPhotoEnabled {
            chip(Texts_TreatmentsView.entryPhoto, systemImage: "camera.viewfinder") { showsFoodPhoto = true }
                .accessibilityLabel(ExperimentalTexts.text("foodPhoto.button", "Estimate from a photo"))
                .fullScreenCover(isPresented: $showsFoodPhoto) {
                    FoodPhotoFlowView { totals in viewModel.applyMeal(totals) }
                }
        }
    }

    private var intensityChip: some View {
        let notSet = ExperimentalTexts.text("intensityNotSet", "Not set")
        let title = ExperimentalTexts.text("intensity", "Intensity")
        return Menu {
            Button(notSet) { viewModel.selectedIntensity = nil }
            ForEach(ExperimentalExerciseIntensity.allCases, id: \.self) { intensity in
                Button(intensity.title) { viewModel.selectedIntensity = intensity }
            }
        } label: {
            chipLabel(viewModel.selectedIntensity?.title ?? title)
        }
        .accessibilityLabel(title)
        .accessibilityValue(viewModel.selectedIntensity?.title ?? notSet)
    }

    // MARK: Save

    private var saveButton: some View {
        let isEnabled = viewModel.canSaveTreatment && !isSaved
        return Button(action: save) {
            Text(saveTitle)
                .font(.headline)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .foregroundStyle(isEnabled ? TreatmentEntryColors.text(on: viewModel.selectedType) : ConstantsAppColors.secondaryText)
                .padding(.horizontal, 16)
                .frame(maxWidth: .infinity)
                .frame(height: 50)
                .background(isEnabled ? tint : ConstantsAppColors.secondCard, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
    }
}

/// The scale under the amount. It moves with the finger and stops where the finger leaves it.
private struct TreatmentAmountRulerView: View {
    let name: String
    /// The amount with its unit, for VoiceOver.
    let value: String?
    let amount: Double
    let step: Double
    let maximum: Double
    let tint: Color
    let amountChanged: (Double) -> Void

    private struct Drag: Equatable {
        let start: Double
        var translation: Double
    }

    /// Goes back to nil by itself when the system cancels the gesture.
    @GestureState private var drag: Drag? = nil

    private func position(of drag: Drag) -> Double {
        TreatmentAmountRuler.position(from: drag.start, translation: drag.translation, step: step, maximum: maximum)
    }

    var body: some View {
        let center = drag.map(position(of:)) ?? min(amount, maximum)

        Canvas { context, size in
            let spacing = CGFloat(TreatmentAmountRuler.markSpacing)
            let marks = TreatmentAmountRuler.marks(around: center, step: step, maximum: maximum, reach: Double(size.width / 2 / spacing))
            for mark in marks {
                let x = size.width / 2 + CGFloat(mark.offset) * spacing
                let isLabelled = mark.label != nil
                let line = Path(CGRect(x: x - 0.75, y: 4, width: 1.5, height: isLabelled ? 22 : 14))
                context.fill(line, with: .color(ConstantsAppColors.primaryText.opacity(isLabelled ? 0.7 : 0.35)))
                if let label = mark.label {
                    context.draw(Text(label).font(.system(size: 12)).foregroundColor(ConstantsAppColors.secondaryText), at: CGPoint(x: x, y: 37))
                }
            }
        }
        .frame(height: 46)
        .mask {
            LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.2),
                                   .init(color: .black, location: 0.8), .init(color: .clear, location: 1)],
                           startPoint: .leading, endPoint: .trailing)
        }
        .overlay(alignment: .top) {
            Capsule()
                .fill(tint)
                .frame(width: 4, height: 30)
                .allowsHitTesting(false)
        }
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 2)
                .updating($drag) { gesture, drag, _ in
                    drag = Drag(start: drag?.start ?? min(amount, maximum), translation: Double(gesture.translation.width))
                }
        )
        .onChange(of: drag) { _, drag in
            guard let drag else { return }
            let newAmount = TreatmentAmountRuler.amount(at: position(of: drag), step: step, maximum: maximum)
            guard newAmount != amount else { return }
            UISelectionFeedbackGenerator().selectionChanged()
            amountChanged(newAmount)
        }
        .accessibilityElement()
        .accessibilityLabel(name)
        .accessibilityValue(value ?? "0")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: amountChanged(TreatmentAmountRuler.stepped(amount, direction: 1, step: step, maximum: maximum))
            case .decrement: amountChanged(TreatmentAmountRuler.stepped(amount, direction: -1, step: step, maximum: maximum))
            @unknown default: break
            }
        }
    }
}
