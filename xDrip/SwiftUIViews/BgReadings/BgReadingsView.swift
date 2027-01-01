//
//  BgReadingsView.swift
//  xdrip
//
//  Created by Paul Plant on 10/7/23.
//  Copyright © 2023 Johan Degraeve. All rights reserved.
//

import SwiftUI
import OSLog
import CoreData

/// The day's readings by hour or by episode, under the day's curve.
struct BgReadingsView: View {
    /// Which readings of the day the list shows.
    enum Filter: CaseIterable, Identifiable {
        case all, outOfRange, backfilled
        var id: Self { self }
    }

    // MARK: - environment objects

    /// reference to bgReadingsAccessor
    @EnvironmentObject var bgReadingsAccessor: BgReadingsAccessor

    /// reference to nightscoutSyncManager
    @EnvironmentObject var nightscoutSyncManager: NightscoutSyncManager

    @Environment(\.presentationMode) var presentationMode: Binding<PresentationMode>

    // MARK: - private @State properties

    /// the BgReadings pulled from coredata via BgReadingsAccessor
    @State private var bgReadings: [BgReadingSnapshot] = []

    /// the readings of the selected day, newest first, with everything the screen shows about them
    @State private var day = BgReadingsDay()

    /// date selected at which we should display BgReadings
    @State private var dateSelected = Calendar.current.startOfDay(for: Date())

    @State private var filter = Filter.all

    /// Hours and episodes the user opened or closed. The newest hour is open by itself.
    @State private var toggledGroups: Set<Date> = []

    /// The reading under the finger on the curve.
    @State private var cursor: BgReadingSnapshot?

    /// The reading whose details are open. Its row has to stay in the list, or the details would close by themselves.
    @State private var openedReading: NSManagedObjectID?

    /// selection set for multi-select delete in the List
    @State private var selectedBgReadings: Set<NSManagedObjectID> = []

    /// Keep selection mode stable across redraws of the presenting Home view.
    @State private var editMode: EditMode = .inactive

    @State private var showsDeleteConfirmation = false

    // MARK: - private properties

    /// number of days of coredata BgReadings that we should pull into the view (this will be filtered down later
    private let numberOfDaysOfBgReadingsToShow: Int = 14

    /// for trace
    private let log = OSLog(subsystem: ConstantsLog.subSystem, category: ConstantsLog.categoryBgReadingsView)

    // save typing
    /// is true if the user is using mg/dL units (pulled from UserDefaults)
    private let isMgDl: Bool = UserDefaults.standard.bloodGlucoseUnitIsMgDl

    private var unit: String { isMgDl ? Texts_Common.mgdl : Texts_Common.mmol }
    private var isSelecting: Bool { editMode == .active }

    // MARK: - SwiftUI views

    var body: some View {
        NavigationView {
            ScrollViewReader { proxy in
                VStack(spacing: 10) {
                    DayNavigator(day: $dateSelected)
                    dayCard { scroll(to: $0, proxy: proxy) }
                    filterBar
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .ipadReadableContentWidth(860)

                List(selection: $selectedBgReadings) {
                    if groups.isEmpty {
                        Text(Texts_BgReadings.noReadingsToShow)
                            .foregroundStyle(Color(.colorSecondary))
                            .listRowBackground(Color.clear)
                            .selectionDisabled()
                    }
                    ForEach(groups) { group in
                        groupSection(group)
                    }
                }
                .listStyle(.insetGrouped)
                .listSectionSpacing(10)
                .contentMargins(.top, 10, for: .scrollContent)
                .scrollContentBackground(.hidden)
                .ipadReadableContentWidth(860)
            }
            .background(Color(.systemGroupedBackground).ignoresSafeArea())
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if isSelecting { selectionBar }
            }
            .navigationTitle(Texts_BgReadings.glucoseReadingsTitle)
            // The curve stays in place over the list, so the title gives its room to them.
            .navigationBarTitleDisplayMode(.inline)
            .onChange(of: dateSelected) { _, _ in
                toggledGroups = []
                cursor = nil
                updateDay()
            }
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    SheetCloseButton {
                        self.presentationMode.wrappedValue.dismiss()
                    }
                }
                ToolbarItemGroup(placement: .navigationBarTrailing) {
                    OnlineHelpButton(topic: .glucoseReadings)

                    if !isSelecting && !day.readings.isEmpty {
                        Button(Texts_BgReadings.select) { withAnimation { editMode = .active } }
                            .tint(ConstantsAppColors.toolbarAction)
                    }
                }
            }
        }
        .navigationViewStyle(.stack)
        .environment(\.editMode, $editMode)
        .onAppear() {
            initializeView()
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSManagedObjectContextDidSave).receive(on: RunLoop.main)) { notification in
            let changed = (notification.userInfo?[NSUpdatedObjectsKey] as? Set<NSManagedObject> ?? [])
                .union(notification.userInfo?[NSInsertedObjectsKey] as? Set<NSManagedObject> ?? [])
            if changed.contains(where: { $0 is BgReading }) { initializeView() }
        }
    }

    // MARK: - Day card

    /// The day's curve. A finger on it shows the reading there and, when lifted, brings the list to it.
    private func dayCard(scroll: @escaping (BgReadingSnapshot) -> Void) -> some View {
        let interval = DayGlucoseCurve.interval(of: dateSelected)
        return VStack(spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(unit)
                    .font(.caption)
                    .foregroundStyle(Color(.colorSecondary))
                Spacer()
                if let cursor {
                    Text("\(timeText(cursor.timeStamp)) · \(valueText(cursor.finalValue))")
                        .font(.subheadline.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(Color(.colorPrimary))
                }
            }
            .frame(height: 20)

            DayGlucoseCurve(points: day.points, interval: interval, cursor: cursor.map { DayGlucosePoint(date: $0.timeStamp, mgDl: $0.finalValue) },
                            highlights: filter == .outOfRange ? day.episodes.map(\.interval) : [], showsLimits: true)
                .frame(height: 104)
                .overlay {
                    GeometryReader { geometry in
                        Color.clear
                            .contentShape(Rectangle())
                            .gesture(DragGesture(minimumDistance: 0)
                                .onChanged { value in
                                    let width = geometry.size.width - DayGlucoseCurve.limitsWidth
                                    let fraction = min(1, max(0, value.location.x / max(1, width)))
                                    cursor = day.nearest(to: interval.start.addingTimeInterval(interval.duration * fraction))
                                }
                                .onEnded { _ in
                                    if let cursor { scroll(cursor) }
                                })
                    }
                }
            DayHourLabels()
                .padding(.trailing, DayGlucoseCurve.limitsWidth)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .accessibilityHidden(true)
    }

    private var filterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(Filter.allCases.filter { $0 != .backfilled || !day.backfilled.isEmpty || filter == .backfilled }) { item in
                    FilterCapsule(title: title(item), isSelected: filter == item) {
                        EmptyView()
                    } action: {
                        filter = item
                    }
                }
            }
        }
    }

    private func title(_ filter: Filter) -> String {
        switch filter {
        case .all: return "\(Texts_BgReadings.filterAll) \(day.readings.count)"
        case .outOfRange: return "\(Texts_BgReadings.filterOutOfRange) \(day.outOfRangeCount)"
        case .backfilled: return "\(Texts_BgReadings.filterBackfilled) \(day.backfilled.count)"
        }
    }

    /// Opens the hour of a reading and brings it to the top of the list.
    private func scroll(to reading: BgReadingSnapshot, proxy: ScrollViewProxy) {
        filter = .all
        if let hour = day.hours.first(where: { $0.readings.contains { $0.objectID == reading.objectID } }), !isOpen(hour) {
            toggledGroups.formSymmetricDifference([hour.id])
        }
        // The rows of an hour that was closed exist only after the list has been drawn again.
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(50))
            withAnimation { proxy.scrollTo(reading.objectID, anchor: .top) }
        }
    }

    // MARK: - List

    private var groups: [BgReadingsDay.Group] {
        switch filter {
        case .all: return day.hours
        case .outOfRange: return day.episodes
        case .backfilled: return day.backfilled.isEmpty ? [] : day.backfilledHours
        }
    }

    private func isOpen(_ group: BgReadingsDay.Group) -> Bool {
        if let openedReading, group.readings.contains(where: { $0.objectID == openedReading }) { return true }
        let opensItself = filter == .backfilled || (filter == .all && group.id == day.hours.first?.id)
        return toggledGroups.contains(group.id) != opensItself
    }

    @ViewBuilder private func groupSection(_ group: BgReadingsDay.Group) -> some View {
        let open = isOpen(group)
        Section {
            if group.side != nil {
                // An episode shows its highest or lowest reading; the rest open on a tap.
                ForEach(open ? group.readings : [group.extreme], id: \.objectID) { reading in
                    readingRow(reading, isExtremeOf: group)
                }
                if group.readings.count > 1 {
                    Button {
                        withAnimation { _ = toggledGroups.formSymmetricDifference([group.id]) }
                    } label: {
                        Text(open ? Texts_BgReadings.showLess : String(format: Texts_BgReadings.showMoreFormat, group.readings.count - 1))
                            .font(.subheadline)
                            .frame(maxWidth: .infinity)
                    }
                    .tint(Color(.systemBlue))
                    .selectionDisabled()
                }
            } else {
                hourRow(group, isOpen: open)
                    .selectionDisabled()
                if open {
                    ForEach(group.readings, id: \.objectID) { reading in
                        readingRow(reading, isExtremeOf: nil)
                    }
                }
            }
        } header: {
            if let side = group.side {
                HStack(alignment: .firstTextBaseline) {
                    Text("\(side == .low ? Texts_BgReadings.episodeLow : Texts_BgReadings.episodeHigh), \(timeText(group.interval.start))–\(timeText(group.interval.end))")
                        .font(.headline)
                        .foregroundStyle(Color(.colorPrimary))
                    Spacer()
                    Text(SnoozeViewModel.durationText(minutes: max(1, Int((group.interval.duration / 60).rounded()))))
                        .font(.subheadline)
                        .foregroundStyle(Color(.colorSecondary))
                }
                .textCase(nil)
            }
        }
    }

    /// "20:00", the hour's lowest to highest on a bar, and the same in numbers.
    private func hourRow(_ group: BgReadingsDay.Group, isOpen: Bool) -> some View {
        Button {
            withAnimation { _ = toggledGroups.formSymmetricDifference([group.id]) }
        } label: {
            HStack(spacing: 12) {
                Text(timeText(group.id))
                    .font(.headline)
                    .monospacedDigit()
                    .foregroundStyle(Color(.colorPrimary))
                    .fixedSize()
                if isOpen {
                    Spacer(minLength: 0)
                } else {
                    BgReadingsRangeBar(lowest: group.lowest, highest: group.highest, top: max(day.highest, 270))
                        .frame(height: 8)
                        .accessibilityHidden(true)
                }
                Text(valueText(group.lowest) == valueText(group.highest)
                    ? valueText(group.lowest) : "\(valueText(group.lowest))–\(valueText(group.highest))")
                    .font(.subheadline)
                    .monospacedDigit()
                    .foregroundStyle(Color(.colorSecondary))
                    .fixedSize()
                Image(systemName: "chevron.down")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Color(.colorTertiary))
                    .rotationEffect(.degrees(isOpen ? 180 : 0))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }

    // Values/provenance can update while this list is open. Keep the row's
    // identity tied to the stored reading so confirmation does not pop its detail view.
    private func readingRow(_ bgReading: BgReadingSnapshot, isExtremeOf group: BgReadingsDay.Group?) -> some View {
        NavigationLink {
            BgReadingsDetailView(bgReading: bgReading, readings: bgReadings,
                                 isShown: { openedReading = $0 ? bgReading.objectID : nil }, delete: deleteBgReading)
        } label: {
            HStack(spacing: 10) {
                Text(timeText(bgReading.timeStamp))
                    .font(.subheadline)
                    .monospacedDigit()
                    .foregroundStyle(Color(.colorSecondary))
                    .frame(minWidth: 52, alignment: .leading)

                Text(valueText(bgReading.finalValue))
                    .font(.title3.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(GlucoseRangePalette.current().rangeColor(mgDl: bgReading.finalValue))
                    .frame(minWidth: 48, alignment: .trailing)

                Text(bgReading.slopeArrow())
                    .fontWeight(.semibold)
                    .foregroundStyle(Color(.colorSecondary))

                Spacer(minLength: 0)

                HStack(spacing: 6) {
                    if let group, group.extreme.objectID == bgReading.objectID, group.readings.count > 1 {
                        Text(group.side == .low ? Texts_BgReadings.lowest : Texts_BgReadings.highest)
                    }
                    if bgReading.backfilledAt != nil {
                        BackfilledReadingIndicatorDot()
                        Text(Texts_BgReadings.backfilledReading)
                            .accessibilityHidden(true)
                    }
                    if bgReading.valueIsFromWatch {
                        WatchReadingIndicator(size: 14, color: Color(.colorSecondary))
                    } else if bgReading.wasAlsoCollectedByWatch {
                        WatchReadingIndicator(size: 14, color: Color(.colorTertiary),
                                              accessibilityText: Texts_BgReadings.alsoCollectedByWatch)
                    }
                }
                .font(.footnote)
                .foregroundStyle(Color(.colorSecondary))
                .lineLimit(1)
            }
        }
        .id(bgReading.objectID)
        .tag(bgReading.objectID)
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            Button(role: .destructive) {
                deleteBgReading(bgReading)
            } label: {
                Label(Texts_Common.delete, systemImage: "trash")
            }
        }
    }

    /// How many are selected, and what to do with them.
    private var selectionBar: some View {
        HStack(spacing: 12) {
            Text(String(format: Texts_BgReadings.selectedFormat, selectedBgReadings.count))
                .font(.headline)
                .foregroundStyle(Color(.colorPrimary))
            Spacer(minLength: 0)
            Button(Texts_Common.Cancel) {
                selectedBgReadings = []
                withAnimation { editMode = .inactive }
            }
            .buttonStyle(.bordered)
            .tint(ConstantsAppColors.toolbarNeutralAction)
            Button(Texts_Common.delete, role: .destructive) {
                showsDeleteConfirmation = true
            }
            .buttonStyle(.borderedProminent)
            .tint(ConstantsAppColors.toolbarDestructiveAction)
            .disabled(selectedBgReadings.isEmpty)
            .accessibilityIdentifier("deleteSelectedBgReadingsButton")
        }
        .buttonBorderShape(.capsule)
        .font(.body.weight(.semibold))
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background(Color(.secondarySystemGroupedBackground).ignoresSafeArea())
        .confirmationDialog(String(format: Texts_BgReadings.deleteSelectedFormat, selectedBgReadings.count),
                            isPresented: $showsDeleteConfirmation, titleVisibility: .visible) {
            Button(Texts_Common.delete, role: .destructive, action: deleteSelectedBgReadings)
            Button(Texts_Common.Cancel, role: .cancel) {}
        }
    }

    // MARK: - private functions

    private func timeText(_ date: Date) -> String {
        date.toStringInUserLocale(timeStyle: .short, dateStyle: .none)
    }

    private func valueText(_ mgDl: Double) -> String {
        mgDl.mgDlToMmol(mgDl: isMgDl).bgValueRounded(mgDl: isMgDl).bgValueToString(mgDl: isMgDl)
    }

    /// this is called when the view appears. It will pull BG readings from coredata
    private func initializeView() {
        // set the fromDate to be midnight 'numberOfDaysOfBgReadingsToShow' days before the current date
        guard let fromDate = Calendar.current.date(byAdding: .day, value: -numberOfDaysOfBgReadingsToShow, to: dateSelected)?.toMidnight() else { return }

        // get 'numberOfDaysOfBgReadingsToShow' days worth of BG Readings from coredata
        loadedFrom = fromDate
        bgReadings = bgReadingsAccessor.getLatestBgReadingSnapshots(limit: nil, fromDate: fromDate, forSensor: nil, ignoreRawData: false, ignoreCalculatedValue: false)
        showDay()
    }

    /// The start of the history that `bgReadings` holds.
    @State private var loadedFrom = Date.distantFuture

    /// Shows the selected day, after reading further back when it is older than what is loaded.
    private func updateDay() {
        if dateSelected < loadedFrom {
            initializeView()
        } else {
            showDay()
        }
    }

    private func showDay() {
        day = BgReadingsDay(readings: bgReadings.filter { Calendar.current.isDate($0.timeStamp, inSameDayAs: dateSelected) })
        selectedBgReadings.formIntersection(day.readings.map(\.objectID))
    }

    /// Deletes one reading from Core Data and Nightscout. Returns false when it could not be deleted.
    @discardableResult
    private func delete(_ bgReadingToDelete: BgReadingSnapshot, amongOthers: Bool) -> Bool {
        let timestampOfBgReadingToDelete = bgReadingToDelete.timeStamp

        // Record the user-visible deletion only after Core Data confirms that it was saved. The
        // developer message may use localized display text, while the attached Activity Log fact
        // remains typed, unit-neutral and free from arbitrary trace arguments.
        guard bgReadingsAccessor.delete(bgReadingObjectID: bgReadingToDelete.objectID) else {
            trace("failed to delete BG reading with timestamp %{public}@ from coredata", log: log, category: ConstantsLog.categoryBgReadingsView, type: .error, timestampOfBgReadingToDelete.description)
            return false
        }

        trace(
            "%{public}@ BG reading %{public}@ %{public}@ with timestamp %{public}@ from coredata",
            log: log,
            category: ConstantsLog.categoryBgReadingsView,
            type: .info,
            troubleshooting: .standard(.glucoseManagement(.deleted(
                mgDl: bgReadingToDelete.finalValue,
                measuredAt: timestampOfBgReadingToDelete
            ))),
            amongOthers ? "multi-deleted" : "deleted",
            bgReadingToDelete.finalValue.mgDlToMmolAndToString(mgDl: isMgDl),
            unit,
            timestampOfBgReadingToDelete.description
        )

        bgReadings.removeAll { $0.objectID == bgReadingToDelete.objectID }

        // delete the BgReading from Nightscout (if it exists)
        nightscoutSyncManager.deleteBgReadingFromNightscout(timeStampOfBgReadingToDelete: timestampOfBgReadingToDelete)
        return true
    }

    private func deleteBgReading(_ bgReading: BgReadingSnapshot) {
        guard delete(bgReading, amongOthers: false) else { return }
        showDay()
        NotificationCenter.default.post(
            name: .bgReadingsDeletedByUser,
            object: nil,
            userInfo: [HealthKitManager.deletedBgReadingIDsKey: [bgReading.id]]
        )
    }

    /// deletes all currently selected BG readings from the list, Core Data, and Nightscout
    private func deleteSelectedBgReadings() {
        let notificationFeedback = UINotificationFeedbackGenerator()

        notificationFeedback.prepare()

        // make a stable copy to avoid mutating the data set while iterating
        let bgReadingsToDelete = day.readings.filter { selectedBgReadings.contains($0.objectID) }

        // Do not remove the row from the in-memory lists or claim success in either log until
        // the underlying Core Data save succeeds. This keeps the view and Activity Log honest
        // even if persistence fails part-way through a multi-selection.
        let deleted = bgReadingsToDelete.filter { delete($0, amongOthers: true) }
        let failed = Set(bgReadingsToDelete.map(\.objectID)).subtracting(deleted.map(\.objectID))

        NotificationCenter.default.post(
            name: .bgReadingsDeletedByUser,
            object: nil,
            userInfo: [HealthKitManager.deletedBgReadingIDsKey: deleted.map(\.id)]
        )

        notificationFeedback.notificationOccurred(failed.isEmpty ? .success : .error)

        // Keep only failed rows selected so the user can see which operations did not complete and
        // retry them. Exit selection mode only when the complete request succeeded.
        selectedBgReadings = failed
        showDay()
        if failed.isEmpty {
            editMode = .inactive
        }
    }
}

/// The readings of one day, newest first, and how the list groups them.
struct BgReadingsDay {
    enum Side { case low, high }

    /// An hour of readings, or an episode out of range.
    struct Group: Identifiable {
        /// The start of the hour or of the episode.
        let id: Date
        /// Nil for an hour.
        let side: Side?
        /// Newest first, never empty.
        let readings: [BgReadingSnapshot]
        let lowest: Double
        let highest: Double

        init(id: Date, side: Side? = nil, readings: [BgReadingSnapshot]) {
            self.id = id
            self.side = side
            self.readings = readings
            lowest = readings.map(\.finalValue).min() ?? 0
            highest = readings.map(\.finalValue).max() ?? 0
        }

        var interval: DateInterval {
            DateInterval(start: readings[readings.count - 1].timeStamp, end: max(readings[0].timeStamp, readings[readings.count - 1].timeStamp))
        }

        /// The reading furthest out of range.
        var extreme: BgReadingSnapshot {
            (side == .low ? readings.min { $0.finalValue < $1.finalValue } : readings.max { $0.finalValue < $1.finalValue }) ?? readings[0]
        }
    }

    let readings: [BgReadingSnapshot]
    let hours: [Group]
    let episodes: [Group]
    let backfilled: [BgReadingSnapshot]
    let backfilledHours: [Group]
    /// Oldest first, for the curve.
    let points: [DayGlucosePoint]
    let highest: Double

    var outOfRangeCount: Int { episodes.reduce(0) { $0 + $1.readings.count } }

    init(readings: [BgReadingSnapshot] = [], calendar: Calendar = .current, defaults: UserDefaults = .standard) {
        self.readings = readings
        hours = Self.hours(of: readings, calendar: calendar)
        backfilled = readings.filter { $0.backfilledAt != nil }
        backfilledHours = Self.hours(of: backfilled, calendar: calendar)
        let bands = readings.map { GlucoseRangeBand.of(mgDl: $0.finalValue, defaults: defaults) }
        episodes = Self.episodeRanges(dates: readings.map(\.timeStamp), bands: bands).map { range, side in
            Group(id: readings[range.upperBound - 1].timeStamp, side: side, readings: Array(readings[range]))
        }
        points = readings.reversed().map { DayGlucosePoint(date: $0.timeStamp, mgDl: $0.finalValue) }
        highest = readings.map(\.finalValue).max() ?? 0
    }

    func nearest(to date: Date) -> BgReadingSnapshot? {
        readings.min { abs($0.timeStamp.timeIntervalSince(date)) < abs($1.timeStamp.timeIntervalSince(date)) }
    }

    private static func hours(of readings: [BgReadingSnapshot], calendar: Calendar) -> [Group] {
        Dictionary(grouping: readings) { calendar.dateInterval(of: .hour, for: $0.timeStamp)?.start ?? $0.timeStamp }
            .map { Group(id: $0.key, readings: $0.value) }
            .sorted { $0.id > $1.id }
    }

    /// Runs of neighbouring readings on one side of the range, newest first as the input. A reading in range or a
    /// silence longer than the curve's gap ends a run.
    static func episodeRanges(dates: [Date], bands: [GlucoseRangeBand]) -> [(Range<Int>, Side)] {
        func side(_ band: GlucoseRangeBand) -> Side? {
            switch band {
            case .urgentLow, .low: return .low
            case .inRange: return nil
            case .high, .urgentHigh: return .high
            }
        }
        var runs = [(Range<Int>, Side)]()
        for index in dates.indices {
            guard let current = side(bands[index]) else { continue }
            if let last = runs.last, last.0.upperBound == index, last.1 == current,
               dates[index - 1].timeIntervalSince(dates[index]) <= DayGlucoseCurve.maximumGap {
                runs[runs.count - 1].0 = last.0.lowerBound..<(index + 1)
            } else {
                runs.append((index..<(index + 1), current))
            }
        }
        return runs
    }
}

/// An hour's lowest to highest on the scale of the day, over the target range.
private struct BgReadingsRangeBar: View {
    let lowest: Double
    let highest: Double
    /// The scale's end in mg/dL.
    let top: Double

    private static let bottom = 36.0

    var body: some View {
        let defaults = UserDefaults.standard
        let isMgDl = defaults.bloodGlucoseUnitIsMgDl
        let palette = GlucoseRangePalette.current()
        GeometryReader { geometry in
            let x: (Double) -> CGFloat = { geometry.size.width * min(1, max(0, ($0 - Self.bottom) / (top - Self.bottom))) }
            let low = x(defaults.lowMarkValueInUserChosenUnit.mmolToMgdl(mgDl: isMgDl))
            let high = x(defaults.highMarkValueInUserChosenUnit.mmolToMgdl(mgDl: isMgDl))
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(ThemeColor.ink.opacity(0.12))
                Rectangle()
                    .fill(palette.color(.inRange).opacity(0.35))
                    .frame(width: max(0, high - low))
                    .offset(x: low)
                // A lone value still has to be seen.
                Capsule()
                    .fill(color(palette))
                    .frame(width: max(8, x(highest) - x(lowest)))
                    .offset(x: min(x(lowest), geometry.size.width - 8))
            }
        }
    }

    /// The colour of the hour's furthest reading out of range.
    private func color(_ palette: GlucoseRangePalette) -> Color {
        let bands = [GlucoseRangeBand.of(mgDl: lowest), GlucoseRangeBand.of(mgDl: highest)]
        let worst: [GlucoseRangeBand] = [.urgentLow, .urgentHigh, .low, .high]
        return palette.color(worst.first(where: bands.contains) ?? .inRange)
    }
}

struct BgReadingsView_Previews: PreviewProvider {
    static var previews: some View {
        BgReadingsView()
    }
}

struct BackfilledReadingIndicatorDot: View {
    var isVisible: Bool = true

    var body: some View {
        Circle()
            .foregroundStyle(isVisible ? ConstantsUI.backfilledReadingIndicatorDotColor : .clear)
            .accessibilityLabel(Texts_Common.backfilled)
            .accessibilityHidden(!isVisible)
            .frame(width: ConstantsUI.backfilledReadingIndicatorDotSize, height: ConstantsUI.backfilledReadingIndicatorDotSize)
    }
}

struct WatchReadingIndicator: View {
    var size: CGFloat = 11
    var color: Color = .secondary
    var accessibilityText: String = Texts_BgReadings.receivedViaWatch

    var body: some View {
        Image(systemName: "applewatch")
            .font(.system(size: size))
            .foregroundStyle(color)
            .accessibilityLabel(accessibilityText)
    }
}
