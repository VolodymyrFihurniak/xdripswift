//
//  TreatmentEditorViewModel.swift
//  xdrip
//
//  Created by Paul Plant on 18/6/26.
//  Copyright © 2026 Johan Degraeve. All rights reserved.
//

import Foundation
import CoreData
import OSLog

@MainActor final class TreatmentEditorViewModel: ObservableObject {
    // MARK: - public static properties

    /// Permit a small amount of advance entry without allowing accidental future-day treatments.
    static let maximumFutureTreatmentInterval: TimeInterval = 60 * 60

    static let maximumBasalInjectionUnits: Double = 150

    /// Basal injections follow bolus so both insulins sit together in the type list.
    static let supportedTreatmentTypes: [TreatmentType] = [.Insulin, .BasalInjection, .Carbs, .BgCheck, .Exercise, .Ketones, .Note]

    // MARK: - @Published properties

    @Published var selectedType: TreatmentType {
        didSet {
            logsSuggestedInsulin = false
            insulinAmountEdited = false
            suggestedInsulinAmount = ""
            refreshAmountAssist()
            refreshDoseInputs()
        }
    }
    @Published var selectedDate: Date { didSet { updateDoseAdvice() } }
    @Published var enteredValue: String { didSet { updateDoseAdvice() } }
    @Published var enteredByValue: String
    @Published var enteredNotesValue: String
    @Published var enteredInsulinDescription: String
    /// Experimental: the insulin of a bolus, stored in its notes. Nil uses the default bolus insulin.
    @Published var selectedBolusInsulin: InsulinProfile? { didSet { refreshAmountAssist() } }
    /// Experimental: protein and fat of a carb entry and exercise intensity, stored in the notes.
    @Published var enteredProtein: String { didSet { updateDoseAdvice() } }
    @Published var enteredFat: String { didSet { updateDoseAdvice() } }
    @Published var selectedIntensity: ExperimentalExerciseIntensity?
    /// The foods of a carb entry, from the food library or the photo estimate, kept in its notes.
    @Published var mealComposition: MealComposition?
    @Published var alertMessage: TreatmentEditorAlertMessage?
    /// JugglucoNG amount assist: the stepper's step and the usual amount, from the person's own entries.
    @Published private(set) var amountHabit: TreatmentAmountAssist.Habit?
    /// Carbs of the last 90 minutes no dose has answered yet, shown while entering a bolus.
    @Published private(set) var uncoveredCarbs: Double?
    /// Dose calculator under a new carb entry (`ExperimentalDoseCalculator`); nil when it is off.
    @Published private(set) var doseAdvice: ExperimentalDoseCalculator.Advice?
    /// The numbers `doseAdvice` was worked out from, to show them beside it.
    private(set) var doseRequest: ExperimentalDoseCalculator.Request?
    /// Insulin already on board that food does not cover, when that warning is on too.
    @Published private(set) var doseWarning: ExperimentalIobCobRisk.Warning?
    /// Logs the insulin next to the carbs on Save.
    @Published var logsSuggestedInsulin = false
    /// Follows the suggestion until the person edits it.
    @Published private(set) var suggestedInsulinAmount = ""

    /// Only show the copied-values footer when both fields were prefilled for a new injection.
    let didPrefillBasalInjection: Bool

    /// What `deleteTreatment` removed, for the list to offer undo.
    private(set) var deletion: TreatmentDeletion?

    // MARK: - private properties

    private let coreDataManager: CoreDataManager?
    private var insulinAmountEdited = false
    private var doseInputs: DoseInputs?
    // Keep the main-context object for the lifetime of this editor. Its objectID may change
    // from temporary to permanent while the parent context saves a newly added treatment.
    private let originalTreatment: TreatmentEntry?
    private let initialTreatmentState: TreatmentEditorInitialState?
    private let log = OSLog(subsystem: ConstantsLog.subSystem, category: ConstantsLog.categoryApplicationDataTreatments)

    // MARK: - initialization

    init(coreDataManager: CoreDataManager?, treatmentToEdit: TreatmentEntry?, initialType: TreatmentType = .Carbs) {
        self.didPrefillBasalInjection = treatmentToEdit == nil && initialType == .BasalInjection
            && UserDefaults.standard.lastBasalInjectionUnits > 0
            && !UserDefaults.standard.lastBasalInjectionInsulinDescription.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        self.coreDataManager = coreDataManager
        self.originalTreatment = treatmentToEdit
        self.initialTreatmentState = treatmentToEdit.map {
            TreatmentEditorInitialState(
                selectedType: $0.treatmentType,
                selectedDate: $0.date,
                storedValue: $0.value,
                enteredBy: $0.enteredBy,
                notes: $0.notes
            )
        }
        self.selectedType = treatmentToEdit?.treatmentType ?? initialType
        self.selectedDate = treatmentToEdit?.date ?? Date()
        self.enteredByValue = treatmentToEdit?.enteredBy ?? ConstantsHomeView.applicationName
        self.enteredNotesValue = treatmentToEdit?.notes ?? ""
        // Editing always uses the saved treatment. Defaults only prefill a new injection draft.
        self.enteredInsulinDescription = treatmentToEdit?.notes ?? (initialType == .BasalInjection ? UserDefaults.standard.lastBasalInjectionInsulinDescription : "")
        self.selectedBolusInsulin = treatmentToEdit?.treatmentType == .Insulin ? InsulinProfile.matching(notes: treatmentToEdit?.notes) : nil
        let notes = treatmentToEdit?.notes ?? ""
        let isCarbs = treatmentToEdit?.treatmentType == .Carbs
        self.enteredProtein = isCarbs ? ExperimentalTreatment.number(after: "P:", in: notes).map(ExperimentalPredictionModel.compact) ?? "" : ""
        self.enteredFat = isCarbs ? ExperimentalTreatment.number(after: "F:", in: notes).map(ExperimentalPredictionModel.compact) ?? "" : ""
        self.mealComposition = isCarbs ? MealComposition(notes: notes) : nil
        self.selectedIntensity = treatmentToEdit?.treatmentType == .Exercise
            ? ExperimentalTreatment(date: Date(), amount: 0, kind: .exercise, notes: notes).intensity : nil

        if let treatmentToEdit = treatmentToEdit {
            if treatmentToEdit.treatmentType == .Note {
                self.enteredValue = ""
            } else if let qualifier = treatmentToEdit.meterReadingQualifier {
                self.enteredValue = qualifier
            } else if treatmentToEdit.treatmentType == .Ketones {
                self.enteredValue = treatmentToEdit.value.formatted(.number.precision(.fractionLength(1)).grouping(.never))
            } else if treatmentToEdit.treatmentType == .BgCheck {
                self.enteredValue = treatmentToEdit.value.mgDlToMmolAndToString(
                    mgDl: UserDefaults.standard.bloodGlucoseUnitIsMgDl
                )
            } else {
                self.enteredValue = treatmentToEdit.value.stringWithoutTrailingZeroes
            }
        } else if initialType == .BasalInjection, UserDefaults.standard.lastBasalInjectionUnits > 0 {
            self.enteredValue = UserDefaults.standard.lastBasalInjectionUnits.stringWithoutTrailingZeroes
        } else {
            self.enteredValue = ""
        }
        refreshAmountAssist()
        refreshDoseInputs()
    }

    // MARK: - dose calculator

    /// What the calculator reads once from the database, refreshed when the editor opens or comes back.
    private struct DoseInputs {
        /// Nil when the treatments could not be read.
        let treatments: [ExperimentalTreatment]?
        let stepUnits: Double
    }

    var showsDoseCalculator: Bool {
        isAddMode && selectedType == .Carbs && UserDefaults.standard.experimentalDoseCalculatorEnabled
    }

    func refreshDoseInputs() {
        guard showsDoseCalculator, let coreDataManager else {
            doseInputs = nil
            doseAdvice = nil
            doseWarning = nil
            return
        }
        let now = Date()
        let context = coreDataManager.mainManagedObjectContext
        let treatments = context.performAndWait {
            ExperimentalTreatment.fetch(from: now.addingTimeInterval(-ExperimentalPredictionModel.lookBack), to: now,
                                        in: context, policy: UserDefaults.standard.dataFlowPolicy)
        }
        let step = TreatmentAmountAssist.insulinHabit(typedEntries(.Insulin, matchingInsulin: false), at: now).step
        doseInputs = DoseInputs(treatments: treatments, stepUnits: step)
        updateDoseAdvice()
    }

    /// Read again for every change, so a suggestion never rests on a reading that has been replaced.
    private func latestDoseReading(at now: Date) -> ExperimentalDoseCalculator.Reading? {
        guard let coreDataManager else { return nil }
        return BgReadingsAccessor(coreDataManager: coreDataManager)
            .getLatestBgReadings(limit: 1, fromDate: now.addingTimeInterval(-DoseHintCalculator.maximumReadingAge), forSensor: nil,
                                 ignoreRawData: true, ignoreCalculatedValue: false)
            .first.map { ExperimentalDoseCalculator.Reading(date: $0.timeStamp, mgDl: $0.finalValue) }
    }

    /// The typed number, nil for anything else.
    private func typedNumber(_ text: String) -> Double? {
        guard let value = text.toDouble(), value.isFinite, value >= 0 else { return nil }
        return value
    }

    private func updateDoseAdvice() {
        guard showsDoseCalculator, let inputs = doseInputs else {
            doseAdvice = nil
            doseWarning = nil
            return
        }
        let defaults = UserDefaults.standard
        let now = Date()
        let model = ExperimentalPredictionModel(defaults: defaults)
        let parameters = model.parameters(at: selectedDate)
        let marks = defaults.experimentalDoseMarksMgDl
        let externalInsulin = defaults.dataFlowPolicy.externalIOBSource != nil
        let onBoard = inputs.treatments.map { ExperimentalDoseCalculator.insulinOnBoard(treatments: $0, model: model, at: now) }
        let reading = latestDoseReading(at: now)
        let request = ExperimentalDoseCalculator.Request(
            carbs: typedNumber(enteredValue), protein: ExperimentalSettingsViewModel.parse(enteredProtein),
            fat: ExperimentalSettingsViewModel.parse(enteredFat), macrosEnabled: defaults.experimentalPredictionMacrosEnabled,
            mealDate: selectedDate, reading: reading, insulinOnBoard: onBoard, carbRatio: parameters.carbRatio,
            sensitivityMgDl: parameters.insulinSensitivityMgDl, targetMgDl: defaults.experimentalDoseTargetMgDl, lowMgDl: marks.low,
            stepUnits: inputs.stepUnits, hasOwnValues: defaults.experimentalHasOwnDoseValues, externalInsulin: externalInsulin)
        let advice = ExperimentalDoseCalculator.advice(request, now: now)
        // Before the published advice, which the views read it with.
        doseRequest = request
        doseAdvice = advice

        if defaults.experimentalUncoveredInsulinWarning, !externalInsulin, let treatments = inputs.treatments, let reading {
            doseWarning = ExperimentalIobCobRisk.warning(treatments: treatments, model: model, glucoseMgDl: reading.mgDl, lowMgDl: marks.low,
                                                         veryLowMgDl: marks.urgentLow,
                                                         includesNoCarbs: defaults.experimentalUncoveredInsulinWithoutCarbs, at: now)
        } else {
            doseWarning = nil
        }

        // A dose that is no longer suggested is withdrawn, so Save never logs a stale one.
        if !insulinAmountEdited {
            if case .suggestion(let suggestion) = advice {
                suggestedInsulinAmount = ((suggestion.totalUnits * 100).rounded() / 100).stringWithoutTrailingZeroes
            } else {
                suggestedInsulinAmount = ""
            }
        }
    }

    /// The suggestion as a sum, nil without one.
    var doseCalculation: DoseCalculation? {
        guard case .suggestion(let suggestion)? = doseAdvice, let doseRequest else { return nil }
        return DoseCalculation(suggestion, request: doseRequest)
    }

    func editSuggestedInsulinAmount(_ text: String) {
        guard text != suggestedInsulinAmount else { return }
        insulinAmountEdited = true
        suggestedInsulinAmount = text
    }

    /// The units to log with the carbs, nil for anything that is not a sensible amount.
    private var suggestedInsulinUnits: Double? {
        guard let units = typedNumber(suggestedInsulinAmount), units > 0, units <= ExperimentalDoseCalculator.maximumUnits else { return nil }
        return units
    }

    // MARK: - amount assist

    /// Amounts typed in xDrip itself (not from a pump, AID or Nightscout), as JugglucoNG uses only
    /// manual entries: a pump's 4.35 U says nothing about how someone counts.
    private func typedEntries(_ type: TreatmentType, matchingInsulin: Bool) -> [TreatmentAmountAssist.Entry] {
        guard let coreDataManager else { return [] }
        let applicationName = ConstantsHomeView.applicationName
        return TreatmentEntryAccessor(coreDataManager: coreDataManager)
            .getLatestTreatments(howOld: TreatmentAmountAssist.habitWindow)
            .filter { entry in
                entry.treatmentType == type && !entry.treatmentdeleted && entry !== originalTreatment
                    && (entry.enteredBy == nil || entry.enteredBy == applicationName)
                    && (!matchingInsulin || InsulinProfile.matching(notes: entry.notes) == selectedBolusInsulin)
            }
            .map { TreatmentAmountAssist.Entry(date: $0.date, amount: $0.value) }
    }

    func refreshAmountAssist() {
        let now = Date()
        switch selectedType {
        case .Insulin:
            amountHabit = TreatmentAmountAssist.insulinHabit(typedEntries(.Insulin, matchingInsulin: true), at: now)
            uncoveredCarbs = isAddMode ? TreatmentAmountAssist.uncoveredCarbs(
                carbs: carbEntries(), doses: typedOrNotEntries(.Insulin), at: now) : nil
        case .BasalInjection:
            amountHabit = TreatmentAmountAssist.insulinHabit(typedEntries(.BasalInjection, matchingInsulin: false), at: now)
            uncoveredCarbs = nil
        case .Carbs:
            amountHabit = TreatmentAmountAssist.carbHabit(typedEntries(.Carbs, matchingInsulin: false), at: now)
            uncoveredCarbs = nil
        default:
            amountHabit = nil
            uncoveredCarbs = nil
        }
    }

    /// Any dose counts as covering a meal, whoever logged it.
    private func typedOrNotEntries(_ type: TreatmentType) -> [TreatmentAmountAssist.Entry] {
        guard let coreDataManager else { return [] }
        return TreatmentEntryAccessor(coreDataManager: coreDataManager)
            .getLatestTreatments(howOld: 4 * 60 * 60)
            .filter { $0.treatmentType == type && !$0.treatmentdeleted }
            .map { TreatmentAmountAssist.Entry(date: $0.date, amount: $0.value) }
    }

    private func carbEntries() -> [TreatmentAmountAssist.Entry] { typedOrNotEntries(.Carbs) }

    /// One stepper press from the entered value along the learned step.
    func stepAmount(_ direction: Int) {
        guard let habit = amountHabit else { return }
        let current = enteredValue.toDouble() ?? 0
        enteredValue = TreatmentAmountAssist.stepped(current, direction: direction, step: habit.step).stringWithoutTrailingZeroes
    }

    func useUsualAmount() {
        guard let usual = amountHabit?.usual else { return }
        enteredValue = usual.stringWithoutTrailingZeroes
    }

    /// An amount from the entry panel's ruler, as if it had been typed. Zero empties the field.
    func enterAmount(_ amount: Double) {
        enteredValue = amount > 0 ? TreatmentAmountRuler.text(amount) : ""
    }

    /// The number in the amount field, for the ruler; zero while there is none.
    var enteredAmount: Double { typedNumber(enteredValue) ?? 0 }

    /// The amount Save would store, as the treatments list shows it afterwards; nil while it is not valid.
    var amountToSaveText: String? {
        guard showsNumericValueEditor, let value = normalizedValue() else { return nil }
        let stored = storedValueForCurrentType(value)
        if selectedType == .BgCheck {
            return stored.mgDlToMmolAndToString(mgDl: UserDefaults.standard.bloodGlucoseUnitIsMgDl)
        }
        return TreatmentAmountRuler.text(stored)
    }

    /// The insulin Save would store next to the carbs; nil when it stores none.
    var pairedInsulinText: String? {
        guard logsSuggestedInsulin, showsDoseCalculator else { return nil }
        return suggestedInsulinUnits.map { TreatmentAmountRuler.text($0) }
    }

    // MARK: - meal

    /// Puts a meal from the food library into the entry: its carbs, protein and fat (when those are logged) and foods.
    func applyMeal(_ totals: MealTotals) {
        enteredValue = ExperimentalPredictionModel.compact(totals.carbs.rounded())
        let logsMacros = showsExperimentalMacros
        // Totals of an earlier meal would no longer belong to these foods.
        enteredProtein = logsMacros ? ExperimentalPredictionModel.compact(totals.protein.rounded()) : ""
        enteredFat = logsMacros ? ExperimentalPredictionModel.compact(totals.fat.rounded()) : ""
        mealComposition = MealComposition(ingredients: totals.ingredients)
    }

    // MARK: - public computed properties

    var isAddMode: Bool {
        originalTreatment == nil
    }

    /// Experimental insulin support lets a bolus name its insulin and a basal injection pick one.
    /// A dose read from a pen already shows its insulin in the description field.
    var showsExperimentalInsulinChoice: Bool {
        UserDefaults.standard.experimentalInsulinsEnabled
            && ((selectedType == .Insulin && !showsInsulinDescriptionEditor) || selectedType == .BasalInjection)
    }

    /// Protein and fat for the forecast's late rise (Experimental > Glucose prediction > Protein and fat).
    var showsExperimentalMacros: Bool {
        UserDefaults.standard.experimentalPredictionMacrosEnabled && selectedType == .Carbs
    }

    /// Exercise intensity scales the forecast's drop (JugglucoNG `JournalIntensity`).
    var showsExperimentalIntensity: Bool {
        UserDefaults.standard.experimentalPredictionEnabled && selectedType == .Exercise
    }

    /// The insulins a bolus can name, with the chosen one even when it has been deleted since.
    var bolusInsulinChoices: [InsulinProfile] {
        let choices = InsulinProfile.perDoseBolusChoices
        guard let selected = selectedBolusInsulin, !choices.contains(selected) else { return choices }
        return choices + [selected]
    }

    var isMeterReading: Bool { originalTreatment?.meterReadingIdentifier != nil }

    /// Measurements cannot be entered in advance.
    var latestSelectableDate: Date {
        Date().addingTimeInterval((selectedType == .BgCheck || selectedType == .Ketones) ? 0 : Self.maximumFutureTreatmentInterval)
    }

    var navigationTitle: String {
        isAddMode ? Texts_TreatmentsView.addTreatmentTitle : Texts_TreatmentsView.editTreatmentTitle
    }

    var unitText: String {
        selectedType.unit()
    }

    var showsNumericValueEditor: Bool {
        selectedType != .Note
    }

    var showsInsulinDescriptionEditor: Bool {
        if selectedType == .BasalInjection { return true }
        guard selectedType == .Insulin, let originalTreatment, originalTreatment.treatmentType == .Insulin else { return false }
        return originalTreatment.penDoseIdentifier != nil || originalTreatment.enteredBy == NovoPenDoseImporter.enteredBy
    }

    var showsNotesEditor: Bool {
        selectedType == .Note || selectedType == .Ketones
    }

    var valuePlaceholder: String {
        if selectedType == .Ketones {
            return Double(0).formatted(.number.precision(.fractionLength(1)))
        }
        if selectedType == .BgCheck {
            return Double(0).mgDlToMmolAndToString(mgDl: UserDefaults.standard.bloodGlucoseUnitIsMgDl)
        }

        return "0"
    }

    var helperText: String? {
        if selectedType == .Note {
            return normalizedNotesValue() == nil && !enteredNotesValue.isEmpty ? Texts_TreatmentsView.invalidNoteMessage : nil
        }

        if isMeterReading || normalizedValue() != nil {
            return nil
        }

        if enteredValue.isEmpty {
            return nil
        }

        return invalidNumericValueMessage
    }

    private var invalidNumericValueMessage: String {
        selectedType == .BasalInjection ? Texts_TreatmentsView.invalidBasalInjectionValueMessage : Texts_TreatmentsView.invalidValueMessage
    }

    var canSaveTreatment: Bool {
        guard currentInputIsValid, !(logsSuggestedInsulin && showsDoseCalculator && suggestedInsulinUnits == nil) else {
            return false
        }

        if isAddMode {
            return true
        }

        return treatmentHasChanges
    }

    // MARK: - public functions

    func validateSelectedDateIfNeeded() {
        guard !isMeterReading else { return }
        let latestDate = latestSelectableDate
        guard selectedDate > latestDate else { return }

        // Also enforce the picker bound for restored drafts and direct save calls.
        selectedDate = latestDate
        if selectedType == .BgCheck {
            alertMessage = TreatmentEditorAlertMessage(
                title: Texts_Common.warning,
                message: Texts_TreatmentsView.cannotStoreFutureBGCheck
            )
        }
    }

    func saveTreatment() -> Bool {
        validateSelectedDateIfNeeded()

        guard let coreDataManager = coreDataManager else {
            return false
        }

        // The toolbar and save path share the same requirement. Whitespace is not an insulin type.
        guard selectedType != .BasalInjection || normalizedInsulinDescription() != nil else { return false }

        let normalizedNotesValue = normalizedNotesValue()
        let storedNotesValue = notesForSave()
        let storedNightscoutEventType = selectedType == .Note || selectedType == .BasalInjection ? ConstantsNightscout.noteEventType : nil
        let storedValue: Double

        if let originalTreatment, isMeterReading {
            storedValue = originalTreatment.value
        } else if selectedType == .Note {
            guard normalizedNotesValue != nil else {
                alertMessage = TreatmentEditorAlertMessage(
                    title: Texts_Common.warning,
                    message: Texts_TreatmentsView.invalidNoteMessage
                )
                return false
            }

            storedValue = 0
        } else {
            guard let value = normalizedValue() else {
                alertMessage = TreatmentEditorAlertMessage(
                    title: Texts_Common.warning,
                    message: invalidNumericValueMessage
                )
                return false
            }

            storedValue = storedValueForCurrentType(value)
        }

        let treatmentToEdit = treatmentToEdit(in: coreDataManager)
        // An edit whose target was deleted or detached must never fall through to insertion.
        guard isAddMode || treatmentToEdit != nil else { return false }

        if let treatmentToEdit {
            var treatmentChanged = false

            if treatmentToEdit.value != storedValue {
                treatmentToEdit.value = storedValue
                treatmentChanged = true
            }

            if treatmentToEdit.date != selectedDate {
                treatmentToEdit.date = selectedDate
                treatmentChanged = true
            }

            if treatmentToEdit.treatmentType != selectedType {
                treatmentToEdit.treatmentType = selectedType
                treatmentChanged = true
            }

            if treatmentToEdit.nightscoutEventType != storedNightscoutEventType {
                treatmentToEdit.nightscoutEventType = storedNightscoutEventType
                treatmentChanged = true
            }

            let normalizedEnteredByValue = normalizedEnteredByValue()
            if treatmentToEdit.enteredBy != normalizedEnteredByValue {
                treatmentToEdit.enteredBy = normalizedEnteredByValue
                treatmentChanged = true
            }

            if treatmentToEdit.notes != storedNotesValue {
                treatmentToEdit.notes = storedNotesValue
                treatmentChanged = true
            }

            if treatmentChanged {
                treatmentToEdit.uploaded = false
                guard coreDataManager.saveChanges() else {
                    trace("failed to save an edited treatment", log: log, category: ConstantsLog.categoryApplicationDataTreatments, type: .error)
                    return false
                }

                // A treatment edit is an explicit user-provoked data change. Keep the developer
                // trace useful while attaching only the controlled type and treatment date to the
                // shareable log. Never include the amount, note, entered-by value or server ID.
                trace(
                    "edited %{public}@ treatment at %{public}@",
                    log: log,
                    category: ConstantsLog.categoryApplicationDataTreatments,
                    type: .info,
                    troubleshooting: .standard(.treatment(.edited(
                        kind: TroubleshootingTreatmentKind(selectedType),
                        treatmentAt: selectedDate
                    ))),
                    selectedType.asString(),
                    selectedDate.description
                )
                setNightscoutSyncRequiredToTrue()
            }
        } else {
            _ = TreatmentEntry(
                date: selectedDate,
                value: storedValue,
                treatmentType: selectedType,
                nightscoutEventType: storedNightscoutEventType,
                enteredBy: normalizedEnteredByValue(),
                notes: storedNotesValue,
                nsManagedObjectContext: coreDataManager.mainManagedObjectContext
            )

            // The insulin of the dose calculator, saved in the same step as the carbs it covers.
            let pairedInsulin = logsSuggestedInsulin && showsDoseCalculator ? suggestedInsulinUnits : nil
            if let pairedInsulin {
                _ = TreatmentEntry(
                    date: selectedDate,
                    value: pairedInsulin,
                    treatmentType: .Insulin,
                    nightscoutEventType: nil,
                    enteredBy: normalizedEnteredByValue(),
                    notes: UserDefaults.standard.experimentalInsulinsEnabled ? selectedBolusInsulin?.shortName : nil,
                    nsManagedObjectContext: coreDataManager.mainManagedObjectContext
                )
            }

            guard coreDataManager.saveChanges() else {
                trace("failed to save a new treatment", log: log, category: ConstantsLog.categoryApplicationDataTreatments, type: .error)
                return false
            }

            trace(
                "added %{public}@ treatment at %{public}@",
                log: log,
                category: ConstantsLog.categoryApplicationDataTreatments,
                type: .info,
                troubleshooting: .standard(.treatment(.added(
                    kind: TroubleshootingTreatmentKind(selectedType),
                    treatmentAt: selectedDate
                ))),
                selectedType.asString(),
                selectedDate.description
            )
            if pairedInsulin != nil {
                trace(
                    "added %{public}@ treatment at %{public}@",
                    log: log,
                    category: ConstantsLog.categoryApplicationDataTreatments,
                    type: .info,
                    troubleshooting: .standard(.treatment(.added(
                        kind: TroubleshootingTreatmentKind(.Insulin),
                        treatmentAt: selectedDate
                    ))),
                    TreatmentType.Insulin.asString(),
                    selectedDate.description
                )
            }
            setNightscoutSyncRequiredToTrue()
            if selectedType == .BgCheck {
                JournalCalibration.record(date: selectedDate, mgDl: storedValue)
            }
        }

        // Only a successful explicit save updates the next draft. Cancel and failed saves must
        // leave these preferences alone, and editing a bolus must never replace the basal defaults.
        if selectedType == .BasalInjection {
            UserDefaults.standard.lastBasalInjectionUnits = storedValue
            UserDefaults.standard.lastBasalInjectionInsulinDescription = storedNotesValue ?? ""
        }

        return true
    }

    func deleteTreatment() -> Bool {
        guard let coreDataManager = coreDataManager, let treatmentToEdit = treatmentToEdit(in: coreDataManager) else {
            return false
        }

        let wasUploaded = treatmentToEdit.uploaded
        treatmentToEdit.treatmentdeleted = true
        treatmentToEdit.uploaded = false

        guard coreDataManager.saveChanges() else {
            trace("failed to save a deleted treatment", log: log, category: ConstantsLog.categoryApplicationDataTreatments, type: .error)
            return false
        }

        trace(
            "deleted %{public}@ treatment at %{public}@",
            log: log,
            category: ConstantsLog.categoryApplicationDataTreatments,
            type: .info,
            troubleshooting: .standard(.treatment(.deleted(
                kind: TroubleshootingTreatmentKind(treatmentToEdit.treatmentType),
                treatmentAt: treatmentToEdit.date
            ))),
            treatmentToEdit.treatmentType.asString(),
            treatmentToEdit.date.description
        )
        setNightscoutSyncRequiredToTrue()
        deletion = TreatmentDeletion(objectID: treatmentToEdit.objectID, wasUploaded: wasUploaded)

        return true
    }

    // MARK: - private functions

    private func normalizedValue() -> Double? {
        guard let value = enteredValue.toDouble(), value.isFinite else { return nil }
        if selectedType == .Ketones {
            guard value >= 0, value <= Double.greatestFiniteMagnitude / 10 else { return nil }
            return (value * 10).rounded() / 10
        }
        guard value > 0 else { return nil }
        if selectedType == .BgCheck {
            // Validate against the allowable BG range as per app constants.
            let valueInMgDl = value.mmolToMgdl(mgDl: UserDefaults.standard.bloodGlucoseUnitIsMgDl)
            guard valueInMgDl >= ConstantsGlucoseChart.absoluteMinimumChartValueInMgdl,
                  valueInMgDl <= ConstantsCalibrationAlgorithms.maximumBgReadingCalculatedValue else { return nil }
        }
        // Validate again when saving because entry can also come from defaults or a direct edit.
        if selectedType == .BasalInjection,
           !BasalInjectionPayload.isValidUnits(value) || value > Self.maximumBasalInjectionUnits { return nil }
        return value
    }

    /// What the treatment keeps in its notes. The experimental inputs have no field of their own.
    private func notesForSave() -> String? {
        if showsInsulinDescriptionEditor { return normalizedInsulinDescription() }
        if showsNotesEditor { return normalizedNotesValue() }
        if isMeterReading { return originalTreatment?.notes }
        switch selectedType {
        case .Insulin where UserDefaults.standard.experimentalInsulinsEnabled:
            return selectedBolusInsulin?.shortName
        case .Carbs:
            // Protein and fat are only typed when that setting is on, but what an entry already has stays.
            return MealComposition.carbNotes(macros: ExperimentalTreatment.macrosNotes(protein: ExperimentalSettingsViewModel.parse(enteredProtein),
                                                                                      fat: ExperimentalSettingsViewModel.parse(enteredFat)),
                                             meal: mealComposition)
        case .Exercise where UserDefaults.standard.experimentalPredictionEnabled:
            return selectedIntensity.map { "intensity:" + $0.rawValue }
        case .Insulin where originalTreatment?.treatmentType == .Insulin:
            return originalTreatment?.notes
        default:
            return nil
        }
    }

    private func normalizedInsulinDescription() -> String? {
        enteredInsulinDescription.trimmingCharacters(in: .whitespacesAndNewlines).toNilIfLength0()
    }

    private func normalizedEnteredByValue() -> String? {
        enteredByValue.toNilIfLength0()
    }

    private func normalizedNotesValue() -> String? {
        let trimmedNotes = enteredNotesValue.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmedNotes.isEmpty ? nil : trimmedNotes
    }

    private func storedValueForCurrentType(_ value: Double) -> Double {
        if selectedType == .BgCheck {
            return value
                .mmolToMgdl(mgDl: UserDefaults.standard.bloodGlucoseUnitIsMgDl)
                .bgValueRounded(mgDl: UserDefaults.standard.bloodGlucoseUnitIsMgDl)
        }

        return value
    }

    private var currentInputIsValid: Bool {
        if isMeterReading { return true }
        guard selectedDate <= latestSelectableDate else { return false }

        if selectedType == .BasalInjection, normalizedInsulinDescription() == nil {
            return false
        }

        if selectedType == .Note {
            return normalizedNotesValue() != nil
        }

        return normalizedValue() != nil
    }

    private var treatmentHasChanges: Bool {
        guard let initialTreatmentState else {
            return true
        }

        return currentStoredState() != initialTreatmentState
    }

    /// The notes saved with the treatment: a basal injection's insulin description, a note's text,
    /// and with experimental insulin support a bolus's chosen insulin.
    private func currentStoredState() -> TreatmentEditorInitialState? {
        let storedNotesValue = notesForSave()
        let storedValue: Double

        if let originalTreatment, isMeterReading {
            storedValue = originalTreatment.value
        } else if selectedType == .Note {
            storedValue = 0
        } else {
            guard let value = normalizedValue() else {
                return nil
            }

            storedValue = storedValueForCurrentType(value)
        }

        return TreatmentEditorInitialState(
            selectedType: selectedType,
            selectedDate: selectedDate,
            storedValue: storedValue,
            enteredBy: normalizedEnteredByValue(),
            notes: storedNotesValue
        )
    }

    private func treatmentToEdit(in coreDataManager: CoreDataManager) -> TreatmentEntry? {
        guard let originalTreatment,
              originalTreatment.managedObjectContext === coreDataManager.mainManagedObjectContext,
              !originalTreatment.isDeleted,
              !originalTreatment.treatmentdeleted else {
            return nil
        }

        return originalTreatment
    }

    private func setNightscoutSyncRequiredToTrue() {
        guard selectedType != .Ketones, originalTreatment?.meterReadingQualifier == nil else { return }
        let latestSyncRequestDate = UserDefaults.standard.timeStampLatestNightscoutSyncRequest ?? Date.distantPast

        if latestSyncRequestDate.timeIntervalSinceNow <
            -ConstantsNightscout.minimiumTimeBetweenTwoTreatmentSyncsInSeconds {
            UserDefaults.standard.timeStampLatestNightscoutSyncRequest = .now
            UserDefaults.standard.nightscoutSyncRequired = true
        }
    }
}

private struct TreatmentEditorInitialState: Equatable {
    let selectedType: TreatmentType
    let selectedDate: Date
    let storedValue: Double
    let enteredBy: String?
    let notes: String?
}

struct TreatmentEditorAlertMessage: Identifiable {
    let id = UUID()
    let title: String
    let message: String
}

/// What Home draws on its chart while an entry is being typed.
struct TreatmentDraftMark: Equatable {
    let type: TreatmentType
    let date: Date
    /// The amount with its unit; nil while there is no valid one.
    let amount: String?
}

// MARK: - Amount ruler

/// The ruler of the entry panel: an amount is read under a fixed needle while the scale moves beneath it. Only the
/// arithmetic is here. The amount lands on the step's grid where the finger leaves it, with no momentum, so that a
/// dose never runs on by itself.
enum TreatmentAmountRuler {
    /// The distance between two marks, in points.
    static let markSpacing = 17.0

    struct Mark: Equatable {
        /// How many marks away from the needle, negative on the left.
        let offset: Double
        /// The amount written under every few marks.
        let label: String?
    }

    /// Where the scale stands, between two marks too, once the finger has moved `translation` points from `start`.
    /// A drag to the left brings larger amounts under the needle.
    static func position(from start: Double, translation: Double, step: Double, maximum: Double) -> Double {
        min(max(start - translation / markSpacing * step, 0), maximum)
    }

    /// The mark nearest the needle. Rounded to hundredths, the finest step being 0.1, so that 3 x 0.1 reads 0.3.
    static func amount(at position: Double, step: Double, maximum: Double) -> Double {
        let nearest = (position / step).rounded() * step
        return min((nearest * 100).rounded() / 100, maximum)
    }

    /// One step more or less, for VoiceOver's swipe up and down.
    static func stepped(_ amount: Double, direction: Int, step: Double, maximum: Double) -> Double {
        let next = TreatmentAmountAssist.stepped(min(amount, maximum), direction: direction, step: step)
        return min((next * 100).rounded() / 100, maximum)
    }

    /// Whole units where the step is a fraction, every fifth unit for single units, every other mark for the rest.
    static func marksPerLabel(step: Double) -> Int {
        if step < 1 { return max(Int((1 / step).rounded()), 1) }
        return step == 1 ? 5 : 2
    }

    /// The marks on `reach` spacings either side of the needle.
    static func marks(around position: Double, step: Double, maximum: Double, reach: Double) -> [Mark] {
        let place = position / step
        let first = max(Int((place - reach).rounded(.up)), 0)
        let last = Int(min(place + reach, maximum / step + 1e-6).rounded(.down))
        guard first <= last else { return [] }
        let perLabel = marksPerLabel(step: step)
        return (first ... last).map { index in
            let label: String? = index % perLabel == 0 ? text((Double(index) * step * 100).rounded() / 100) : nil
            return Mark(offset: Double(index) - place, label: label)
        }
    }

    /// The step of the ruler for a type; nil for what is read off a device or written, which the keyboard enters.
    static func step(for type: TreatmentType, habitStep: Double?) -> Double? {
        switch type {
        case .Insulin: return habitStep ?? TreatmentAmountAssist.defaultInsulinStep
        // The editor takes basal injections in steps of half a unit only.
        case .BasalInjection: return max(habitStep ?? TreatmentAmountAssist.defaultInsulinStep, 0.5)
        case .Carbs: return habitStep ?? TreatmentAmountAssist.defaultCarbStep
        case .Exercise: return 5
        default: return nil
        }
    }

    /// Where the scale ends. Larger amounts can still be typed, as far as the editor takes them.
    static func maximum(for type: TreatmentType) -> Double {
        switch type {
        case .BasalInjection: return 150
        case .Carbs: return 300
        case .Exercise: return 600
        default: return 50
        }
    }

    /// An amount with the decimal separator of the person's keyboard. `String.toDouble()` reads both separators.
    static func text(_ amount: Double, locale: Locale = .current) -> String {
        let text = amount.stringWithoutTrailingZeroes
        return locale.decimalSeparator == "," ? text.replacingOccurrences(of: ".", with: ",") : text
    }
}
