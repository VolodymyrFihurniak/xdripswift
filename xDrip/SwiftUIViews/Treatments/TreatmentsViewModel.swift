//
//  TreatmentsViewModel.swift
//  xdrip
//
//  Created by Paul Plant on 18/6/26.
//  Copyright © 2026 Johan Degraeve. All rights reserved.
//

import Foundation
import SwiftUI
import CoreData
import OSLog

/// Loads treatment snapshots and applies the selected day and persisted filters.
///
/// Core Data objects are converted to value snapshots before publication so the SwiftUI list does
/// not retain managed objects while rows are filtered, edited or deleted.
@MainActor final class TreatmentsViewModel: ObservableObject {
    // MARK: - @Published properties

    @Published private(set) var filteredTreatments: [TreatmentSnapshot] = []
    @Published private(set) var showBasalFilter = UserDefaults.standard.dataFlowPolicy.showsPumpData

    @Published private(set) var showSmallBolusTreatments = UserDefaults.standard.showSmallBolusTreatmentsInList
    @Published private(set) var showBolusTreatments = UserDefaults.standard.showBolusTreatmentsInList
    @Published private(set) var showCarbsTreatments = UserDefaults.standard.showCarbsTreatmentsInList
    @Published private(set) var showBasalTreatments = UserDefaults.standard.showBasalTreatmentsInList
    @Published private(set) var showKetoneTreatments = UserDefaults.standard.showKetoneTreatmentsInList
    @Published private(set) var showBgCheckTreatments = UserDefaults.standard.showBgCheckTreatmentsInList
    @Published private(set) var showBasalInjectionTreatments = UserDefaults.standard.showBasalInjectionTreatmentsInList
    @Published private(set) var showNoteTreatments = UserDefaults.standard.showNoteTreatmentsInList
    @Published private(set) var selectedDate = Calendar.current.startOfDay(for: Date())
    /// What one tap on a named filter leaves in the list. It lasts as long as the screen; the filters above are stored.
    @Published private(set) var focus = TreatmentFocus.all
    /// The selected day's glucose for the curve above the list, oldest first.
    @Published private(set) var dayGlucose: [DayGlucosePoint] = []
    /// The selected day's doses and carbs, whatever the filters show.
    @Published private(set) var dayTotals = TreatmentTotals()
    /// Apple Health blood pressure of the selected day, newest first, and its filter
    /// (Settings > Experimental > Apple Health activity).
    @Published private(set) var bloodPressure: [HealthBloodPressureReading] = []
    @Published private(set) var showBloodPressureFilter = UserDefaults.standard.healthActivityShowsBloodPressure
    @Published private(set) var showBloodPressure = UserDefaults.standard.healthActivityShowsBloodPressureInList

    // MARK: - private properties

    let coreDataManager: CoreDataManager
    private let treatmentEntryAccessor: TreatmentEntryAccessor
    private let bgReadingsAccessor: BgReadingsAccessor
    private let log = OSLog(subsystem: ConstantsLog.subSystem, category: ConstantsLog.categoryApplicationDataTreatments)

    private var allTreatments: [TreatmentSnapshot] = []
    private var lastViewedDay = Calendar.current.startOfDay(for: Date())
    private var treatmentsUpdateCounter = UserDefaults.standard.nightscoutTreatmentsUpdateCounter
    private(set) var reloadTask: Task<Void, Never>?
    private var bloodPressureTask: Task<Void, Never>?
    private var listsBloodPressure: Bool { showBloodPressureFilter && showBloodPressure }
    /// The last deletion, while it can still be undone.
    @Published private(set) var undoableDeletion: TreatmentDeletion?

    // MARK: - initialization

    /// - Parameter day: the day to open on, today without one.
    init(coreDataManager: CoreDataManager, day: Date? = nil) {
        self.coreDataManager = coreDataManager
        self.treatmentEntryAccessor = TreatmentEntryAccessor(coreDataManager: coreDataManager)
        self.bgReadingsAccessor = BgReadingsAccessor(coreDataManager: coreDataManager)
        if let day { selectedDate = Calendar.current.startOfDay(for: min(day, Date())) }
    }

    /// The day's rows, newest first.
    var listItems: [TreatmentListItem] {
        TreatmentListItem.merged(treatments: filteredTreatments,
                                 bloodPressure: listsBloodPressure && focus.showsBloodPressure ? bloodPressure : [])
    }

    /// The day's rows by part of the day, as the list shows them.
    var listSections: [TreatmentListSection] {
        TreatmentListSection.sections(of: listItems, hidden: hiddenTreatments)
    }

    /// The day's entries for the marks under the curve: doses and carbs, whatever the filters show.
    var dayMarks: [TreatmentSnapshot] {
        allTreatments.filter { [.Insulin, .BasalInjection, .Carbs].contains($0.treatmentType) }
    }

    /// Entries of the day that the "…" menu keeps out of what the chosen named filter shows.
    private var hiddenTreatments: [TreatmentSnapshot] {
        let shown = Set(filteredTreatments.map(\.objectID))
        return allTreatments.filter { focus.shows($0.treatmentType) && !shown.contains($0.objectID) }
    }

    /// "Hidden by the "…" menu: 3 (bolus 0.6 U)", nil when nothing is hidden.
    var hiddenText: String? {
        let hidden = hiddenTreatments
        guard !hidden.isEmpty else { return nil }
        let count = String(format: Texts_TreatmentsView.hiddenByFilters, hidden.count)
        return TreatmentTotals(of: hidden).text.map { count + " (" + $0 + ")" } ?? count
    }

    // MARK: - public functions

    /// Performs the first load, or refreshes the existing model when the tab becomes visible again.
    func initializeViewIfNeeded() {
        let today = Calendar.current.startOfDay(for: Date())
        if lastViewedDay != today {
            // Return to today after a day change, but preserve deliberate history browsing
            // when reopening the tab or returning from the background on the same day.
            lastViewedDay = today
            selectedDateChanged(today)
            return
        }

        reloadTreatments()
    }

    /// Loads only the selected day's snapshots without making the main thread wait for SQLite.
    func reloadTreatments() {
        syncFilterSettingsFromUserDefaults()
        reloadBloodPressure()
        treatmentsUpdateCounter = UserDefaults.standard.nightscoutTreatmentsUpdateCounter
        reloadTask?.cancel()

        let fromDate = Calendar.current.startOfDay(for: selectedDate)
        guard let toDate = Calendar.current.date(byAdding: .day, value: 1, to: fromDate) else { return }
        let mainContext = coreDataManager.mainManagedObjectContext
        let context = coreDataManager.privateManagedObjectContext
        let bgReadingsAccessor = bgReadingsAccessor

        // The parent cannot see unsaved main-context edits. Retain those objects on main until
        // publication, including edits which are saved while the private fetch is waiting.
        // Only dates and snapshots cross the context boundary, never these managed objects.
        let pendingTreatments = mainContext.insertedObjects.union(mainContext.updatedObjects)
            .union(mainContext.deletedObjects).compactMap { $0 as? TreatmentEntry }

        reloadTask = Task { @MainActor [weak self] in
            do {
                try Task.checkCancellation()
                let (snapshots, glucose) = try await context.perform {
                    let request: NSFetchRequest<TreatmentEntry> = TreatmentEntry.fetchRequest()
                    // Use calendar midnights rather than 24 hours so clock-change days are complete.
                    // The old fetch materialised the whole history before applying this day filter.
                    request.predicate = NSPredicate(format: "date >= %@ AND date < %@ AND (treatmentdeleted == NO OR treatmentdeleted == nil)", fromDate as NSDate, toDate as NSDate)
                    request.sortDescriptors = [NSSortDescriptor(key: #keyPath(TreatmentEntry.date), ascending: false)]
                    request.returnsObjectsAsFaults = false
                    let treatments = try context.fetch(request)
                    let temporaryTreatments = treatments.filter { $0.objectID.isTemporaryID }
                    if !temporaryTreatments.isEmpty {
                        try context.obtainPermanentIDs(for: temporaryTreatments)
                    }
                    let glucose = bgReadingsAccessor.getBgReadings(from: fromDate, to: toDate, on: context, includingEndpoints: true)
                        .filter { $0.calculatedValue != 0 }
                        .map { DayGlucosePoint(date: $0.timeStamp, mgDl: $0.finalValue) }
                    return (treatments.map { TreatmentSnapshot(treatmentEntry: $0) }, glucose)
                }
                // Cancelling a request does not interrupt SQLite. Discard its eventual result so
                // a slower previous day or refresh cannot overwrite the most recent selection.
                try Task.checkCancellation()
                guard let self else { return }

                let pending = Set(pendingTreatments).union(mainContext.insertedObjects.compactMap { $0 as? TreatmentEntry })
                    .union(mainContext.updatedObjects.compactMap { $0 as? TreatmentEntry })
                    .union(mainContext.deletedObjects.compactMap { $0 as? TreatmentEntry })
                let temporaryTreatments = pending.filter { !$0.isDeleted && $0.managedObjectContext != nil && $0.objectID.isTemporaryID }
                if !temporaryTreatments.isEmpty {
                    // Editors retain these IDs after the row is published. Keep the existing
                    // permanent-ID guarantee even for a local entry which has not been saved yet.
                    try mainContext.obtainPermanentIDs(for: Array(temporaryTreatments))
                }
                var treatments = Dictionary(uniqueKeysWithValues: snapshots.map { ($0.objectID, $0) })
                for treatment in pending {
                    // Remove the parent's version first. An edit can move a treatment to another
                    // day, and an unsaved deletion must not reappear from the private snapshot.
                    treatments.removeValue(forKey: treatment.objectID)
                    if treatment.managedObjectContext != nil, !treatment.isDeleted, !treatment.treatmentdeleted,
                       treatment.date >= fromDate, treatment.date < toDate {
                        treatments[treatment.objectID] = TreatmentSnapshot(treatmentEntry: treatment)
                    }
                }
                self.allTreatments = treatments.values.sorted { $0.date > $1.date }
                self.dayGlucose = glucose
                self.dayTotals = TreatmentTotals(of: self.allTreatments)
                self.applyFilters()
            } catch is CancellationError {
                // A newer load owns publication. Keep its data and let the old request finish.
            } catch {
                guard !Task.isCancelled, let self else { return }
                trace("failed to load treatment snapshots: %{public}@", log: self.log, category: ConstantsLog.categoryApplicationDataTreatments, type: .error, error.localizedDescription)
            }
        }
    }

    func handleUserDefaultsDidChange() {
        // Both Nightscout and CareLink already advance this counter after treatment changes.
        // Other defaults notifications only affect presentation. Fetching the whole history on
        // every notification blocked main and caused a scene update watchdog termination.
        if treatmentsUpdateCounter != UserDefaults.standard.nightscoutTreatmentsUpdateCounter {
            reloadTreatments()
        } else {
            let listedBloodPressure = listsBloodPressure
            syncFilterSettingsFromUserDefaults()
            applyFilters()
            if listsBloodPressure != listedBloodPressure { reloadBloodPressure() }
        }
    }

    /// Reads the selected day's measurements from Apple Health; none while the setting or its filter is off.
    func reloadBloodPressure() {
        bloodPressureTask?.cancel()
        let fromDate = Calendar.current.startOfDay(for: selectedDate)
        guard listsBloodPressure, let toDate = Calendar.current.date(byAdding: .day, value: 1, to: fromDate) else {
            bloodPressure = []
            return
        }
        bloodPressureTask = Task { @MainActor [weak self] in
            let readings = await HealthBloodPressure.load(from: fromDate, to: toDate)
            guard !Task.isCancelled, let self else { return }
            // Newest first, as the treatments; one taken at the next midnight belongs to the next day.
            self.bloodPressure = readings.reversed().filter { $0.date < toDate }
        }
    }

    func selectedDateChanged(_ newDate: Date) {
        selectedDate = Calendar.current.startOfDay(for: min(newDate, Date()))
        // Do not leave the previous day's rows visible while the selected day's query is pending.
        allTreatments = []
        bloodPressure = []
        dayGlucose = []
        dayTotals = TreatmentTotals()
        applyFilters()
        reloadTreatments()
    }

    /// Shows one family of entries; the chosen one again shows everything.
    func select(_ newFocus: TreatmentFocus) {
        focus = focus == newFocus ? .all : newFocus
        applyFilters()
    }

    func toggleSmallBolusFilter() {
        guard showBolusTreatments else {
            return
        }

        UserDefaults.standard.showSmallBolusTreatmentsInList.toggle()
        showSmallBolusTreatments = UserDefaults.standard.showSmallBolusTreatmentsInList
        applyFilters()
    }

    func toggleBolusFilter() {
        UserDefaults.standard.showBolusTreatmentsInList.toggle()
        showBolusTreatments = UserDefaults.standard.showBolusTreatmentsInList
        applyFilters()
    }

    func toggleCarbsFilter() {
        UserDefaults.standard.showCarbsTreatmentsInList.toggle()
        showCarbsTreatments = UserDefaults.standard.showCarbsTreatmentsInList
        applyFilters()
    }

    func toggleBasalFilter() {
        UserDefaults.standard.showBasalTreatmentsInList.toggle()
        showBasalTreatments = UserDefaults.standard.showBasalTreatmentsInList
        applyFilters()
    }

    func toggleKetoneFilter() {
        UserDefaults.standard.showKetoneTreatmentsInList.toggle()
        showKetoneTreatments = UserDefaults.standard.showKetoneTreatmentsInList
        applyFilters()
    }

    func toggleBgCheckFilter() {
        UserDefaults.standard.showBgCheckTreatmentsInList.toggle()
        showBgCheckTreatments = UserDefaults.standard.showBgCheckTreatmentsInList
        applyFilters()
    }

    func toggleBasalInjectionFilter() {
        UserDefaults.standard.showBasalInjectionTreatmentsInList.toggle()
        showBasalInjectionTreatments = UserDefaults.standard.showBasalInjectionTreatmentsInList
        applyFilters()
    }

    func toggleNoteFilter() {
        UserDefaults.standard.showNoteTreatmentsInList.toggle()
        showNoteTreatments = UserDefaults.standard.showNoteTreatmentsInList
        applyFilters()
    }

    func toggleBloodPressureFilter() {
        UserDefaults.standard.healthActivityShowsBloodPressureInList.toggle()
        showBloodPressure = UserDefaults.standard.healthActivityShowsBloodPressureInList
        reloadBloodPressure()
    }

    func deleteTreatment(_ treatment: TreatmentSnapshot) {
        guard let treatmentEntry = treatmentEntryAccessor.getTreatment(objectID: treatment.objectID) else {
            return
        }

        let wasUploaded = treatmentEntry.uploaded
        treatmentEntry.treatmentdeleted = true
        treatmentEntry.uploaded = false

        guard coreDataManager.saveChanges() else {
            trace("failed to save a deleted treatment", log: log, category: ConstantsLog.categoryApplicationDataTreatments, type: .error)
            return
        }

        // Swipe deletion and editor deletion use the same typed fact. Emit it only after the local
        // save succeeds, and keep all treatment values, notes and identifiers in private app data.
        trace(
            "deleted treatment %{public}@ at %{public}@",
            log: log,
            category: ConstantsLog.categoryApplicationDataTreatments,
            type: .info,
            troubleshooting: .standard(.treatment(.deleted(
                kind: TroubleshootingTreatmentKind(treatmentEntry.treatmentType),
                treatmentAt: treatmentEntry.date
            ))),
            treatmentEntry.treatmentType.asString(),
            treatmentEntry.date.description
        )
        if treatmentEntry.canSyncWithNightscout { setNightscoutSyncRequiredToTrue() }
        reloadTreatments()
        offerUndo(TreatmentDeletion(objectID: treatmentEntry.objectID, wasUploaded: wasUploaded))
    }

    /// Offers to undo a deletion, also one made in the editor.
    func offerUndo(_ deletion: TreatmentDeletion) {
        undoableDeletion = deletion
    }

    /// Takes the offer back after a few seconds, unless a newer deletion replaced it.
    func expireUndo(_ deletion: TreatmentDeletion) {
        if undoableDeletion == deletion { undoableDeletion = nil }
    }

    /// Puts the last deleted treatment back.
    func undoDeletion() {
        guard let deletion = undoableDeletion else { return }
        undoableDeletion = nil
        guard let treatmentEntry = treatmentEntryAccessor.getTreatment(objectID: deletion.objectID),
              treatmentEntry.treatmentdeleted else { return }

        treatmentEntry.treatmentdeleted = false
        treatmentEntry.uploaded = TreatmentDeletion.uploadedAfterUndo(uploadedNow: treatmentEntry.uploaded,
                                                                      wasUploaded: deletion.wasUploaded)

        guard coreDataManager.saveChanges() else {
            trace("failed to save a restored treatment", log: log, category: ConstantsLog.categoryApplicationDataTreatments, type: .error)
            return
        }

        trace(
            "restored deleted treatment %{public}@ at %{public}@",
            log: log,
            category: ConstantsLog.categoryApplicationDataTreatments,
            type: .info,
            troubleshooting: .standard(.treatment(.added(
                kind: TroubleshootingTreatmentKind(treatmentEntry.treatmentType),
                treatmentAt: treatmentEntry.date
            ))),
            treatmentEntry.treatmentType.asString(),
            treatmentEntry.date.description
        )
        if treatmentEntry.canSyncWithNightscout { setNightscoutSyncRequiredToTrue() }
        reloadTreatments()
    }

    // MARK: - private functions

    private func syncFilterSettingsFromUserDefaults() {
        showKetoneTreatments = UserDefaults.standard.showKetoneTreatmentsInList
        showSmallBolusTreatments = UserDefaults.standard.showSmallBolusTreatmentsInList
        showBolusTreatments = UserDefaults.standard.showBolusTreatmentsInList
        showCarbsTreatments = UserDefaults.standard.showCarbsTreatmentsInList
        showBasalTreatments = UserDefaults.standard.showBasalTreatmentsInList
        showBgCheckTreatments = UserDefaults.standard.showBgCheckTreatmentsInList
        showBasalInjectionTreatments = UserDefaults.standard.showBasalInjectionTreatmentsInList
        showNoteTreatments = UserDefaults.standard.showNoteTreatmentsInList
        showBasalFilter = UserDefaults.standard.dataFlowPolicy.showsPumpData
        showBloodPressureFilter = UserDefaults.standard.healthActivityShowsBloodPressure
        showBloodPressure = UserDefaults.standard.healthActivityShowsBloodPressureInList
    }

    private func applyFilters() {
        let selectedMidnight = Calendar.current.startOfDay(for: selectedDate)

        filteredTreatments = allTreatments.filter { treatment in
            Calendar.current.compare(treatment.date, to: selectedMidnight, toGranularity: .day) == .orderedSame
        }

        // A named filter shows all of its family, also what the stored filters keep out of the whole list.
        if focus != .all {
            filteredTreatments.removeAll { !focus.shows($0.treatmentType) }
            if !showSmallBolusTreatments {
                filteredTreatments.removeAll(where: isHiddenSmallBolus)
            }
            return
        }

        if !showBolusTreatments {
            filteredTreatments.removeAll(where: { $0.treatmentType == .Insulin })
        } else if !showSmallBolusTreatments {
            filteredTreatments.removeAll(where: isHiddenSmallBolus)
        }

        if !showCarbsTreatments {
            filteredTreatments.removeAll(where: { $0.treatmentType == .Carbs })
        }

        if !showBasalTreatments {
            filteredTreatments.removeAll(where: { $0.treatmentType == .Basal || $0.treatmentType == .AutomaticBasal })
        }

        if !showKetoneTreatments {
            filteredTreatments.removeAll { $0.treatmentType == .Ketones }
        }

        if !showBgCheckTreatments {
            filteredTreatments.removeAll(where: { $0.treatmentType == .BgCheck })
        }

        // Injection visibility is independent of both general Notes and pump basal rates.
        if !showBasalInjectionTreatments {
            filteredTreatments.removeAll(where: { $0.treatmentType == .BasalInjection })
        }

        if !showNoteTreatments {
            filteredTreatments.removeAll(where: { $0.treatmentType == .Note })
        }
    }

    private func isHiddenSmallBolus(_ treatment: TreatmentSnapshot) -> Bool {
        treatment.treatmentType == .Insulin && treatment.rawValue < UserDefaults.standard.smallBolusTreatmentThreshold
    }

    private func setNightscoutSyncRequiredToTrue() {
        let latestSyncRequestDate = UserDefaults.standard.timeStampLatestNightscoutSyncRequest ?? Date.distantPast

        if latestSyncRequestDate.timeIntervalSinceNow <
            -ConstantsNightscout.minimiumTimeBetweenTwoTreatmentSyncsInSeconds {
            UserDefaults.standard.timeStampLatestNightscoutSyncRequest = .now
            UserDefaults.standard.nightscoutSyncRequired = true
        }
    }
}

/// A deleted treatment, kept for a few seconds so that the deletion can be undone.
struct TreatmentDeletion: Equatable {
    let objectID: NSManagedObjectID
    /// Whether the entry was in step with Nightscout before it was deleted.
    let wasUploaded: Bool

    /// What `uploaded` becomes when the deletion is undone. A deleted entry only reads as uploaded once Nightscout
    /// removed it, so it has to be sent again.
    static func uploadedAfterUndo(uploadedNow: Bool, wasUploaded: Bool) -> Bool {
        !uploadedNow && wasUploaded
    }
}

enum TreatmentEditorState: Identifiable {
    case add
    /// A new entry of a given type, without the type list (the Control Center's "Log carbs").
    case new(TreatmentType)
    case edit(TreatmentSnapshot)

    var id: String {
        switch self {
        case .add:
            return "add"
        case .new(let type):
            return "new-\(type.rawValue)"
        case .edit(let treatment):
            return treatment.objectID.uriRepresentation().absoluteString
        }
    }
}

/// A row of the treatments list: a treatment, or a blood pressure measurement read from Apple Health.
enum TreatmentListItem: Identifiable {
    case treatment(TreatmentSnapshot)
    case bloodPressure(HealthBloodPressureReading)

    var id: AnyHashable {
        switch self {
        case .treatment(let treatment): return treatment.objectID
        case .bloodPressure(let reading): return reading.id
        }
    }

    var date: Date {
        switch self {
        case .treatment(let treatment): return treatment.date
        case .bloodPressure(let reading): return reading.date
        }
    }

    var snapshot: TreatmentSnapshot? {
        if case .treatment(let treatment) = self { return treatment }
        return nil
    }

    /// Carbs or bolus: the two sides of a meal.
    fileprivate var mealType: TreatmentType? {
        guard let type = snapshot?.treatmentType, type == .Carbs || type == .Insulin else { return nil }
        return type
    }

    /// `treatments` and `bloodPressure`, each newest first, as one list newest first.
    static func merged(treatments: [TreatmentSnapshot], bloodPressure: [HealthBloodPressureReading]) -> [TreatmentListItem] {
        let items = treatments.map { TreatmentListItem.treatment($0) }
        guard !bloodPressure.isEmpty else { return items }
        return (items + bloodPressure.map { TreatmentListItem.bloodPressure($0) }).sorted { $0.date > $1.date }
    }
}

/// The named filters above the list.
enum TreatmentFocus: CaseIterable, Identifiable {
    case all, insulin, carbs, measurements

    var id: Self { self }

    func shows(_ type: TreatmentType) -> Bool {
        switch self {
        case .all: return true
        case .insulin: return [.Insulin, .BasalInjection, .Basal, .AutomaticBasal].contains(type)
        case .carbs: return type == .Carbs
        case .measurements: return type == .BgCheck || type == .Ketones
        }
    }

    var showsBloodPressure: Bool { self == .all || self == .measurements }
}

/// Doses and carbs of a day, or of a part of it. A planned entry counts once its time has come.
struct TreatmentTotals: Equatable {
    var bolus = 0.0
    var basal = 0.0
    var carbs = 0.0

    init() {}

    init(of treatments: [TreatmentSnapshot], now: Date = Date()) {
        for treatment in treatments where treatment.date <= now {
            switch treatment.treatmentType {
            case .Insulin: bolus += treatment.rawValue
            // A temporary basal is a rate and has no dose of its own; a pump's automatic delivery does.
            case .BasalInjection, .AutomaticBasal: basal += treatment.rawValue
            case .Carbs: carbs += treatment.rawValue
            default: break
            }
        }
    }

    /// "bolus 7.5 U · basal 20 U · 62 g", without what was not there. The two insulins are never added up.
    var text: String? {
        var parts = [String]()
        if bolus > 0 { parts.append(String(format: Texts_TreatmentsView.bolusAmountFormat, Self.amount(bolus), Texts_TreatmentsView.insulinUnit)) }
        if basal > 0 { parts.append(String(format: Texts_TreatmentsView.basalAmountFormat, Self.amount(basal), Texts_TreatmentsView.insulinUnit)) }
        if carbs > 0 { parts.append("\(Self.amount(carbs)) \(Texts_TreatmentsView.carbsUnit)") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    static func amount(_ value: Double) -> String {
        (round(value * 100) / 100).stringWithoutTrailingZeroes
    }
}

/// One card of the list: neighbouring entries, or a meal with its bolus.
struct TreatmentListCard: Identifiable {
    /// Carbs and a bolus this close together belong to one meal.
    static let mealInterval: TimeInterval = 20 * 60

    let isMeal: Bool
    let items: [TreatmentListItem]

    var id: AnyHashable { items[0].id }

    /// `items`, newest first, as cards: a run of carbs and boluses within `mealInterval` that has both is a meal.
    static func cards(of items: [TreatmentListItem]) -> [TreatmentListCard] {
        var cards = [TreatmentListCard]()
        var others = [TreatmentListItem]()
        func closeOthers() {
            guard !others.isEmpty else { return }
            cards.append(TreatmentListCard(isMeal: false, items: others))
            others = []
        }

        var index = items.startIndex
        while index < items.endIndex {
            let first = items[index]
            let run = items[index...].prefix { item in
                item.mealType != nil && first.date.timeIntervalSince(item.date) <= mealInterval
            }
            if Set(run.compactMap(\.mealType)).count == 2 {
                closeOthers()
                cards.append(TreatmentListCard(isMeal: true, items: Array(run)))
                index = run.endIndex
            } else {
                others.append(first)
                index += 1
            }
        }
        closeOthers()
        return cards
    }
}

/// The cards of one part of the day and what was taken in it.
struct TreatmentListSection: Identifiable {
    let part: GlucoseReportDayPart
    let totals: TreatmentTotals
    /// Doses and carbs of this part that the "…" menu hides, so they are not in `totals`.
    let hiddenTotals: TreatmentTotals
    let cards: [TreatmentListCard]

    var id: Int { part.rawValue }

    /// `items`, newest first, by part of the day. A meal that spans two parts stays whole, in the part of its newest entry.
    static func sections(of items: [TreatmentListItem], hidden: [TreatmentSnapshot] = [], calendar: Calendar = .current, now: Date = Date()) -> [TreatmentListSection] {
        var byPart = [GlucoseReportDayPart: [TreatmentListCard]]()
        for card in TreatmentListCard.cards(of: items) {
            if card.isMeal {
                byPart[part(of: card.items[0].date, calendar: calendar), default: []].append(card)
            } else {
                for (part, items) in Dictionary(grouping: card.items, by: { part(of: $0.date, calendar: calendar) }) {
                    byPart[part, default: []].append(TreatmentListCard(isMeal: false, items: items))
                }
            }
        }
        return GlucoseReportDayPart.allCases.reversed().compactMap { part in
            byPart[part].map { cards in
                TreatmentListSection(part: part,
                                     totals: TreatmentTotals(of: cards.flatMap(\.items).compactMap(\.snapshot), now: now),
                                     hiddenTotals: TreatmentTotals(of: hidden.filter { self.part(of: $0.date, calendar: calendar) == part }, now: now),
                                     cards: cards)
            }
        }
    }

    private static func part(of date: Date, calendar: Calendar) -> GlucoseReportDayPart {
        GlucoseReportDayPart(rawValue: calendar.component(.hour, from: date) / 6 * 6) ?? .night
    }
}

/// Immutable treatment data used by list rows and the treatment editor route.
struct TreatmentSnapshot: Hashable {
    let objectID: NSManagedObjectID
    let date: Date
    let treatmentType: TreatmentType
    let rawValue: Double
    let valueSecondary: Double
    let notes: String?
    let isNovoPenDose: Bool
    let meterReadingQualifier: String?
    let isMeterReading: Bool

    init(treatmentEntry: TreatmentEntry) {
        objectID = treatmentEntry.objectID
        date = treatmentEntry.date
        treatmentType = treatmentEntry.treatmentType
        rawValue = treatmentEntry.value
        valueSecondary = treatmentEntry.valueSecondary
        notes = treatmentEntry.notes
        meterReadingQualifier = treatmentEntry.meterReadingQualifier
        isMeterReading = treatmentEntry.meterReadingIdentifier != nil
        isNovoPenDose = treatmentEntry.penDoseIdentifier != nil || treatmentEntry.enteredBy == NovoPenDoseImporter.enteredBy
    }

    var isEditable: Bool {
        switch treatmentType {
        case .Insulin, .BasalInjection, .Carbs, .Exercise, .BgCheck, .Ketones, .Note:
            return true
        default:
            return false
        }
    }

    var iconSystemName: String {
        treatmentType.iconSystemName
    }

    /// Doses and carbs in their colour, a fingerstick in the colour of its range, the rest as plain text.
    var valueColor: Color {
        switch treatmentType {
        case .Insulin: return ThemeColor.insulinOnBoard
        case .BasalInjection: return ConstantsGlucoseChart.basalInjectionTreatmentColor
        case .Carbs: return ThemeColor.carbsOnBoard
        case .BgCheck where rawValue > 0: return GlucoseRangePalette.current().rangeColor(mgDl: rawValue)
        default: return Color(.colorPrimary)
        }
    }

    var iconSize: CGFloat {
        if isSmallBolus {
            return GlucoseChartTreatmentStyle.treatmentIconSize * GlucoseChartTreatmentStyle.smallBolusScale
        }

        if treatmentType == .BgCheck {
            return 15
        }

        if treatmentType == .Note {
            return 14
        }

        return 13
    }

    var typeText: String {
        treatmentType.asString()
    }

    var timeString: String {
        date.toStringInUserLocale(timeStyle: .short, dateStyle: .none)
    }

    var valueText: String? {
        switch treatmentType {
        case .Ketones, .BgCheck:
            return treatmentType.measurementValueText(rawValue, qualifier: meterReadingQualifier)
        case .SiteChange, .SensorStart, .PumpBatteryChange, .Note:
            return nil
        default:
            return (round(rawValue * 100) / 100).stringWithoutTrailingZeroes
        }
    }

    var unitText: String? {
        switch treatmentType {
        case .Ketones, .BgCheck:
            return treatmentType.measurementUnitText(rawValue, qualifier: meterReadingQualifier)
        case .SiteChange, .SensorStart, .PumpBatteryChange, .Note:
            return nil
        default:
            return treatmentType.unit()
        }
    }

    var secondaryText: String? {
        if treatmentType == .Basal {
            return "\(Int(valueSecondary))\(Texts_Common.minuteshort)"
        }

        if treatmentType == .Note {
            return notes
        }

        return nil
    }

    /// What a carb entry's meal was made of ("Apple 182 g, Bread 59 g").
    var mealFoodsText: String? {
        guard treatmentType == .Carbs else { return nil }
        return MealComposition(notes: notes)?.summary
    }

    /// A carb entry's protein and fat, when it has any.
    var mealMacrosText: String? {
        guard treatmentType == .Carbs, let macros = MealComposition.macros(notes: notes) else { return nil }
        return String(format: ExperimentalTexts.text("food.rowMacros", "Protein %@ · fat %@"),
                      MealComposition.gramsText(macros.protein), MealComposition.gramsText(macros.fat))
    }

    var primaryTextColor: Color {
        if date > Date() {
            return Color(.colorTertiary)
        }

        return Color(.colorPrimary)
    }

    var isSmallBolus: Bool {
        treatmentType == .Insulin && rawValue < UserDefaults.standard.smallBolusTreatmentThreshold
    }
}

/// Shared symbols and colors for treatment rows and type selection.
extension TreatmentType {
    /// Use native symbols consistently in rows and the add/edit flow.
    func iconView(size: Double = GlucoseChartTreatmentStyle.treatmentIconSize) -> some View {
        Image(systemName: iconSystemName)
            .font(.system(size: size, weight: .regular))
            .foregroundStyle(iconColor)
    }

    var iconSystemName: String {
        switch self {
        case .Insulin:
            return GlucoseChartTreatmentStyle.bolusSymbol
        case .BasalInjection:
            return GlucoseChartTreatmentStyle.basalInjectionSymbol
        case .Carbs:
            return GlucoseChartTreatmentStyle.carbsSymbol
        case .Exercise:
            return "figure.run"
        case .BgCheck:
            return GlucoseChartTreatmentStyle.bgCheckSymbol
        case .Ketones:
            return "drop.halffull"
        case .Basal, .AutomaticBasal:
            return "chart.bar.fill"
        case .SiteChange:
            return "cross.vial.fill"
        case .SensorStart:
            return "sensor.tag.radiowaves.forward.fill"
        case .PumpBatteryChange:
            // Match the existing battery fallback because the percent-suffixed symbol requires iOS 17.
            if #available(iOS 17.0, *) {
                return "battery.100percent"
            }
            return "minus.plus.batteryblock.fill"
        case .Note:
            return GlucoseChartTreatmentStyle.noteSymbol
        }
    }

    var iconColor: Color {
        let baseColor: Color

        switch self {
        case .Insulin:
            baseColor = ConstantsGlucoseChart.bolusTreatmentColor
        case .BasalInjection:
            baseColor = ConstantsGlucoseChart.basalInjectionTreatmentColor
        case .Carbs:
            baseColor = ConstantsGlucoseChart.carbsTreatmentColor
        case .Exercise:
            baseColor = Color(red: 0.7, green: 0.25, blue: 0.85)
        case .BgCheck:
            baseColor = ConstantsGlucoseChart.bgCheckTreatmentColorInner
        case .Ketones:
            baseColor = .purple
        case .Basal, .AutomaticBasal:
            baseColor = ConstantsGlucoseChart.basalTreatmentColor
        case .SiteChange, .SensorStart, .PumpBatteryChange:
            baseColor = ConstantsAppColors.warning
        case .Note:
            baseColor = ConstantsGlucoseChart.noteTreatmentColor
        }

        return baseColor
    }

}
