//
//  TreatmentEditorView.swift
//  xdrip
//
//  Created by Paul Plant on 18/6/26.
//  Copyright © 2026 Johan Degraeve. All rights reserved.
//

import Foundation
import SwiftUI

/// Presents treatment type selection for new entries, or opens an existing entry directly.
struct TreatmentEditorContainerView: View {
    let coreDataManager: CoreDataManager
    let editorState: TreatmentEditorState
    let onSave: () -> Void
    let onCancel: () -> Void

    var body: some View {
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
            case .edit(let treatment):
                // A stale or deleted row must not open an empty editor in add mode.
                if let entry = TreatmentEntryAccessor(coreDataManager: coreDataManager)
                    .getTreatment(objectID: treatment.objectID), !entry.isDeleted, !entry.treatmentdeleted {
                    TreatmentEditorScreen(
                        coreDataManager: coreDataManager,
                        treatmentToEdit: entry,
                        onSave: onSave,
                        onCancel: onCancel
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
        .colorScheme(.dark)
    }
}

/// Owns a separate draft for each entry form, so choosing another type starts fresh.
private struct TreatmentEditorScreen: View {
    @StateObject private var viewModel: TreatmentEditorViewModel

    let onSave: () -> Void
    let onCancel: (() -> Void)?

    init(
        coreDataManager: CoreDataManager,
        treatmentToEdit: TreatmentEntry?,
        initialType: TreatmentType = .Carbs,
        onSave: @escaping () -> Void,
        onCancel: (() -> Void)? = nil
    ) {
        _viewModel = StateObject(wrappedValue: TreatmentEditorViewModel(
            coreDataManager: coreDataManager,
            treatmentToEdit: treatmentToEdit,
            initialType: initialType
        ))
        self.onSave = onSave
        self.onCancel = onCancel
    }

    var body: some View {
        TreatmentEditorView(
            viewModel: viewModel,
            onDelete: {
                if viewModel.deleteTreatment() {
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

    @State private var showsFoodLibrary = false
    @State private var showsFoodPhoto = false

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
                    HStack(spacing: 8) {
                        viewModel.selectedType.iconView()
                            .accessibilityHidden(true)
                        Text(viewModel.selectedType.asString())
                            .foregroundStyle(Color(.colorSecondary))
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
        .colorScheme(.dark)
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
