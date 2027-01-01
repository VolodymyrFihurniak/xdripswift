//
//  NovoPenDeviceViews.swift
//  xdrip
//
//  Created by Paul Plant on 3/12/26.
//  Copyright © 2026 Johan Degraeve. All rights reserved.
//

import CoreData
import SwiftUI
import UIKit

private extension NovoPenBodyColour {
    // Display approximations of the finishes shown in the Novo Nordisk product brochure.
    var swatch: Color {
        switch self {
        case .silver: Color(red: 0.56, green: 0.58, blue: 0.60)
        case .darkBlue: Color(red: 0.17, green: 0.33, blue: 0.53)
        case .red: Color(red: 0.77, green: 0.22, blue: 0.32)
        case .lightBlue: Color(red: 0.29, green: 0.69, blue: 0.80)
        }
    }
}

/// A pen finish with separate white and black rings to distinguish it from a status dot.
struct PenColourSwatch: View {
    let colour: NovoPenBodyColour
    var diameter: CGFloat = 14

    var body: some View {
        Circle()
            .fill(colour.swatch)
            .overlay {
                Circle().inset(by: 1).strokeBorder(.black, lineWidth: 1)
            }
            .overlay {
                Circle().strokeBorder(.white, lineWidth: 1)
            }
            .frame(width: diameter, height: diameter)
            .accessibilityHidden(true)
    }
}

struct NovoPenAddView: View {
    let model: NovoPenModel
    let devices: NovoPenDevicesModel
    let onAdded: (String) -> Void

    @State private var selectedColour: NovoPenBodyColour?
    @State private var selectedKind: NovoPenPenKind?
    @State private var insulinName = ""
    @State private var isScanning = false
    @State private var message: String?

    private var canScan: Bool {
        selectedColour != nil && selectedKind != nil && NovoPenRegistration.normalizedInsulinName(insulinName) != nil && !isScanning
    }

    var body: some View {
        Form {
            NovoPenColourSection(model: model, selection: $selectedColour)
                .disabled(isScanning)
            Section {
                NovoPenKindPickerRow(selection: $selectedKind)
            }
            .disabled(isScanning)
            Section {
                NovoPenInsulinRow(name: $insulinName)
            } footer: {
                if canScan {
                    Text(Texts_NovoPen.addPenScanInstructions)
                }
            }
            .disabled(isScanning)
        }
        .navigationTitle(model.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button(action: scan) {
                    if isScanning {
                        ProgressView()
                    } else {
                        Image(systemName: "wave.3.forward.circle")
                    }
                }
                .accessibilityLabel(Texts_NovoPen.scanPen)
                .tint(ConstantsAppColors.toolbarAction)
                .disabled(!canScan)
            }
        }
        .navigationBarBackButtonHidden(isScanning)
        .alert(Texts_NovoPen.scanResultTitle, isPresented: Binding(
            get: { message != nil },
            set: { if !$0 { message = nil } }
        )) {
            Button(Texts_Common.Ok, role: .cancel) {}
        } message: {
            Text(message ?? "")
        }
    }

    private func scan() {
        guard let selectedKind, let selectedColour, canScan else { return }
        isScanning = true
        Task {
            defer { isScanning = false }
            do {
                if let serial = try await devices.addPen(as: selectedKind, model: model, colour: selectedColour, insulinName: insulinName) {
                    onAdded(serial)
                } else {
                    message = Texts_NovoPen.penAlreadyAdded
                }
            } catch {
                // CoreNFC handles scan errors. Keep the selection for a retry.
            }
        }
    }
}

/// The doses read from a pen in three groups: to add, to check and not to add. A tap moves a dose in or out of the selection, and
/// nothing is saved before the button at the bottom.
struct NovoPenImportScanView: View {
    private let review: NovoPenScanModel.Review
    private let onImport: (Set<String>) -> Bool
    @Environment(\.dismiss) private var dismiss
    @State private var selectedIDs: Set<String>
    @State private var importFailed = false
    @State private var confirmsNothing = false

    init(review: NovoPenScanModel.Review, onImport: @escaping (Set<String>) -> Bool) {
        self.review = review
        self.onImport = onImport
        _selectedIDs = State(initialValue: Set(review.entries.filter(\.suggestedImport).map(\.id)))
    }

    private var total: String {
        NovoPenFormatting.units(review.entries.filter { selectedIDs.contains($0.id) }.reduce(0) { $0 + $1.dose.units })
    }

    var body: some View {
        NavigationStack {
            List {
                if importFailed {
                    Text(Texts_NovoPen.importFailed)
                        .foregroundStyle(ConstantsAppColors.urgent)
                }

                Section {
                    // Two pens of one model differ only in this.
                    HStack(spacing: 8) {
                        if let colour = review.pen.colour { PenColourSwatch(colour: colour) }
                        Text([review.pen.kind.title, review.pen.insulinName].compactMap { $0 }.joined(separator: ", "))
                            .font(.headline)
                    }
                    .accessibilityElement(children: .combine)
                    .listRowSeparator(.hidden, edges: .bottom)
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text(verbatim: "\(total) \(Texts_TreatmentsView.insulinUnit)")
                            .font(.system(size: 34, weight: .semibold, design: .rounded))
                            .foregroundStyle(ThemeColor.insulinOnBoard)
                            .minimumScaleFactor(0.7)
                            .lineLimit(1)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(String(format: Texts_NovoPen.penImportDoses, selectedIDs.count.formatted()))
                                .fontWeight(.semibold)
                            Text(Texts_NovoPen.penImportWillAdd)
                                .font(.footnote)
                                .foregroundStyle(Color(.colorSecondary))
                        }
                    }
                    .accessibilityElement(children: .combine)
                } footer: {
                    if selectedIDs.count < review.entries.count { Text(Texts_NovoPen.penImportUnselectedHint) }
                }

                group(Texts_NovoPen.penImportAdd, review.entries.filter(\.suggestedImport))
                group(Texts_NovoPen.penImportCheck, review.entries.filter(\.possibleDuplicate), footer: Texts_NovoPen.penImportCheckHint)
                group(Texts_NovoPen.penImportSkip, review.entries.filter { !$0.suggestedImport && !$0.possibleDuplicate })
            }
            .navigationTitle(review.pen.model?.title ?? Texts_NovoPen.scanResultTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(Texts_Common.Cancel) { dismiss() }
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                VStack(spacing: 0) {
                    AddDeviceNextButton(title: String(format: Texts_NovoPen.penImportButton, total),
                                        isEnabled: !selectedIDs.isEmpty && !importFailed) {
                        importFailed = !onImport(selectedIDs)
                    }
                    Button(Texts_NovoPen.penImportNothing) { confirmsNothing = true }
                        .disabled(importFailed)
                        .padding(.bottom, 10)
                }
                .frame(maxWidth: .infinity)
                .background(.bar)
            }
            .confirmationDialog(Texts_NovoPen.penImportNothing, isPresented: $confirmsNothing, titleVisibility: .visible) {
                Button(Texts_NovoPen.penImportNothing, role: .destructive) { importFailed = !onImport([]) }
                Button(Texts_Common.Cancel, role: .cancel) {}
            } message: {
                Text(Texts_NovoPen.penImportNothingMessage)
            }
        }
    }

    @ViewBuilder private func group(_ title: String, _ entries: [NovoPenDoseImporter.ReviewEntry], footer: String? = nil) -> some View {
        if !entries.isEmpty {
            Section {
                ForEach(entries) { doseRow($0) }
            } header: {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color(.colorPrimary))
                    .textCase(nil)
            } footer: {
                if let footer { Text(footer) }
            }
        }
    }

    private func reason(_ entry: NovoPenDoseImporter.ReviewEntry) -> String? {
        if entry.possibleDuplicate { return Texts_NovoPen.penImportDuplicate }
        if !entry.suggestedImport { return Texts_NovoPen.penImportPurge }
        guard review.pen.kind == .bolus else { return nil }
        guard let meal = NovoPenDoseImporter.Meal.nearest(to: entry.dose.date, in: review.meals) else { return Texts_NovoPen.penImportNoMeal }
        return String(format: Texts_NovoPen.penImportMeal, meal.carbs.formatted(.number.precision(.fractionLength(0...1))),
                      meal.date.formatted(date: .omitted, time: .shortened))
    }

    private func doseRow(_ entry: NovoPenDoseImporter.ReviewEntry) -> some View {
        let isSelected = selectedIDs.contains(entry.id)
        let time = NovoPenFormatting.time(entry.dose.date, now: review.scannedAt)
        let amount = "\(NovoPenFormatting.units(entry.dose.units)) \(Texts_TreatmentsView.insulinUnit)"
        let reason = reason(entry)
        return Button {
            if isSelected {
                selectedIDs.remove(entry.id)
            } else {
                selectedIDs.insert(entry.id)
            }
        } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(time)
                        .foregroundStyle(Color(.colorPrimary))
                    if let reason {
                        Text(reason)
                            .font(.footnote)
                            .foregroundStyle(entry.possibleDuplicate ? ConstantsAppColors.caution : Color(.colorSecondary))
                    }
                }
                Spacer(minLength: 8)
                Text(amount)
                    .font(.body.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(isSelected ? ThemeColor.insulinOnBoard : Color(.colorSecondary))
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(isSelected ? Color(.systemBlue) : Color(.colorTertiary))
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([review.pen.kind.title, time, amount, reason].compactMap { $0 }.joined(separator: ", "))
        .accessibilityValue(isSelected ? Texts_Common.yes : Texts_Common.no)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}

enum NovoPenFormatting {
    static func units(_ units: Double) -> String {
        units.formatted(.number.precision(.fractionLength(0...2)))
    }

    /// The time alone for a moment of today, else with the day.
    static func time(_ date: Date, now: Date = Date()) -> String {
        if Calendar.current.isDate(date, inSameDayAs: now) { return date.formatted(date: .omitted, time: .shortened) }
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        formatter.doesRelativeDateFormatting = true
        return formatter.string(from: date)
    }
}

// MARK: - Pens and meters

/// The last dose of a pen and when the pen was last read.
struct NovoPenActivity: Equatable {
    struct Dose: Equatable {
        let units: Double
        let date: Date
    }

    var lastDose: Dose?
    var lastRead: Date?

    enum BasalNote: Equatable { case notReadToday, noDoseToday }

    /// What is missing today from a basal pen. A bolus pen has no dose that is due every day.
    func basalNote(kind: NovoPenPenKind, now: Date, calendar: Calendar = .current) -> BasalNote? {
        guard kind == .basal, lastDose != nil || lastRead != nil else { return nil }
        if let lastDose, calendar.isDate(lastDose.date, inSameDayAs: now) { return nil }
        guard let lastRead, calendar.isDate(lastRead, inSameDayAs: now) else { return .notReadToday }
        return .noDoseToday
    }

    static func load(serials: [String], coreDataManager: CoreDataManager) async -> [String: NovoPenActivity] {
        let history = NovoPenScanHistory()
        let context = coreDataManager.privateManagedObjectContext
        var activities = await context.perform { () -> [String: NovoPenActivity] in
            var found = [String: NovoPenActivity]()
            for serial in serials {
                let request: NSFetchRequest<TreatmentEntry> = TreatmentEntry.fetchRequest()
                request.predicate = NSPredicate(format: "treatmentdeleted == NO AND penDoseIdentifier BEGINSWITH %@",
                                                NovoPenDoseRecord.identifierPrefix(serial: serial))
                request.sortDescriptors = [NSSortDescriptor(key: #keyPath(TreatmentEntry.date), ascending: false)]
                request.fetchLimit = 1
                guard let entry = try? context.fetch(request).first else { continue }
                // A dose that cannot be a basal treatment is kept as a note, with the amount only in the identifier.
                let units = entry.treatmentType == .Note
                    ? entry.penDoseIdentifier?.split(separator: ":").last.flatMap { Double($0) }
                    : entry.value
                found[serial] = NovoPenActivity(lastDose: units.map { Dose(units: $0, date: entry.date) })
            }
            return found
        }
        for serial in serials {
            activities[serial, default: NovoPenActivity()].lastRead = history.scans(for: serial).first { $0.status == .completed }?.scannedAt
        }
        return activities
    }
}

/// The last glucose value a meter brought.
struct MeterLastValue: Equatable {
    let mgDl: Double
    let date: Date

    /// - Parameter sources: the `enteredBy` texts of the meters.
    static func load(sources: [String], coreDataManager: CoreDataManager) async -> [String: MeterLastValue] {
        let context = coreDataManager.privateManagedObjectContext
        return await context.perform {
            var found = [String: MeterLastValue]()
            for source in sources {
                let request: NSFetchRequest<TreatmentEntry> = TreatmentEntry.fetchRequest()
                // Ketone results and notes of the same meter are skipped below.
                request.predicate = NSPredicate(format: "treatmentdeleted == NO AND enteredBy == %@", source)
                request.sortDescriptors = [NSSortDescriptor(key: #keyPath(TreatmentEntry.date), ascending: false)]
                request.fetchLimit = 50
                if let entry = (try? context.fetch(request))?.first(where: { $0.treatmentType == .BgCheck && $0.value > 0 }) {
                    found[source] = MeterLastValue(mgDl: entry.value, date: entry.date)
                }
            }
            return found
        }
    }
}

/// Every pen with its last dose and every meter with its last value. The settings of a pen or a meter are one tap further.
struct PensAndMetersView: View {
    @ObservedObject var router: BluetoothPeripheralsRouter
    @ObservedObject var devices: NovoPenDevicesModel
    @ObservedObject var careSens: CareSensDual
    let coreDataManager: CoreDataManager

    @StateObject private var scan: NovoPenScanModel
    @State private var scannedSerial: String?
    @State private var activities = [String: NovoPenActivity]()
    @State private var meterValues = [String: MeterLastValue]()
    @State private var bluetoothMeter = GlucoseMeterStore.meter()
    @State private var glucoMenMeters = GlucoMenStore.meters()
    @State private var calibrationMode = MeterCalibrationStore.mode()
    @State private var asksToCalibrate = false
    @AppStorage(UserDefaults.Key.nightscoutTreatmentsUpdateCounter.rawValue) private var treatmentsCounter = 0

    init(router: BluetoothPeripheralsRouter, devices: NovoPenDevicesModel, careSens: CareSensDual, coreDataManager: CoreDataManager) {
        self.router = router
        self.devices = devices
        self.careSens = careSens
        self.coreDataManager = coreDataManager
        _scan = StateObject(wrappedValue: NovoPenScanModel(importer: NovoPenDoseImporter(coreDataManager: coreDataManager),
                                                          read: { try await NovoPenScanModel.nfcRead(isKnown: $0) }))
    }

    /// Whether the Devices list has something to open here.
    static func hasDevices(pens: [String: NovoPenRegistration], careSensIsRegistered: Bool) -> Bool {
        (NovoPenDevicesModel.canScan && !pens.isEmpty) || careSensIsRegistered || GlucoseMeterStore.meter() != nil || !GlucoMenStore.meters().isEmpty
    }

    private var serials: [String] { NovoPenDevicesModel.canScan ? devices.pens.keys.sorted() : [] }

    var body: some View {
        List {
            ForEach(serials, id: \.self) { serial in
                if let pen = devices.pens[serial] {
                    Section {
                        TimelineView(.periodic(from: .now, by: 60)) { context in
                            penCard(serial: serial, pen: pen, now: context.date)
                        }
                    }
                }
            }

            metersSection

            if UserDefaults.standard.settingsRelevance.showsMeterCalibration(isSetUp: calibrationMode != .off) {
                calibrationSection
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(ConstantsUI.listBackGroundColor)
        .navigationTitle(Texts_NovoPen.pensAndMeters)
        .navigationBarTitleDisplayMode(.large)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button(action: router.showAddPeripheralCategories) {
                    Image(systemName: "plus")
                }
                .tint(ConstantsAppColors.toolbarAction)
                .accessibilityLabel(Texts_BluetoothPeripheralsView.addDeviceTitle)
            }
        }
        .disabled(scan.isScanning)
        .navigationBarBackButtonHidden(scan.isScanning)
        .onAppear {
            bluetoothMeter = GlucoseMeterStore.meter()
            glucoMenMeters = GlucoMenStore.meters()
            calibrationMode = MeterCalibrationStore.mode()
        }
        .task(id: [String(treatmentsCounter), bluetoothMeter?.name ?? ""] + serials) { await loadLastValues() }
        .onChange(of: scan.isScanning) { isScanning in
            // A pen without new doses changes only the time it was read.
            if !isScanning { Task { await loadLastValues() } }
        }
        .sheet(item: $scan.review, onDismiss: { Task { await loadLastValues() } }) { review in
            NovoPenImportScanView(review: review) { scan.confirmReview(importing: $0) }
        }
        .modifier(NovoPenResultAlert(scan: scan))
    }

    private func loadLastValues() async {
        activities = await NovoPenActivity.load(serials: serials, coreDataManager: coreDataManager)
        meterValues = await MeterLastValue.load(sources: [CareSensDual.name, bluetoothMeter?.name].compactMap { $0 }, coreDataManager: coreDataManager)
    }

    // MARK: Pens

    private func penCard(serial: String, pen: NovoPenRegistration, now: Date) -> some View {
        let activity = activities[serial] ?? NovoPenActivity()
        let isReading = scan.isScanning && scannedSerial == serial
        return VStack(alignment: .leading, spacing: 12) {
            Button {
                router.path.append(BluetoothPeripheralsRoute(.novoPen(serial)))
            } label: {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(pen.model?.title ?? Texts_NovoPen.scanResultTitle)
                                .font(.headline)
                                .foregroundStyle(Color(.colorPrimary))
                            Text([pen.insulinName, pen.kind.title].compactMap { $0 }.joined(separator: ", "))
                                .font(.subheadline)
                                .foregroundStyle(Color(.colorSecondary))
                        }
                        Spacer(minLength: 8)
                        if let colour = pen.colour { PenDrawing(colour: colour.swatch) }
                        Image(systemName: "chevron.right")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(Color(.colorTertiary))
                            .accessibilityHidden(true)
                    }
                    lastDose(activity, kind: pen.kind, now: now)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)

            Button {
                scannedSerial = serial
                Task { await scan.scan(serial: serial) }
            } label: {
                HStack(spacing: 8) {
                    if isReading {
                        ProgressView()
                    } else {
                        Image(systemName: "wave.3.right")
                            .accessibilityHidden(true)
                    }
                    Text(Texts_NovoPen.pensMetersReadPen)
                }
                .font(.headline)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 4)
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
        }
        .padding(.vertical, 6)
    }

    @ViewBuilder private func lastDose(_ activity: NovoPenActivity, kind: NovoPenPenKind, now: Date) -> some View {
        let note: String? = switch activity.basalNote(kind: kind, now: now) {
        case .notReadToday: Texts_NovoPen.pensMetersNotReadToday
        case .noDoseToday: Texts_NovoPen.pensMetersNoDoseToday
        case nil: nil
        }
        VStack(alignment: .leading, spacing: 4) {
            if let dose = activity.lastDose {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(verbatim: "\(NovoPenFormatting.units(dose.units)) \(Texts_TreatmentsView.insulinUnit)")
                        .font(.system(.title, design: .rounded, weight: .semibold))
                        .foregroundStyle(ThemeColor.insulinOnBoard)
                    Text(String(format: Texts_NovoPen.pensMetersLastDose, NovoPenFormatting.time(dose.date, now: now)))
                        .font(.subheadline)
                        .foregroundStyle(Color(.colorSecondary))
                }
            }
            let read = activity.lastRead.map { String(format: Texts_NovoPen.pensMetersReadAt, NovoPenFormatting.time($0, now: now)) }
                ?? (activity.lastDose == nil ? Texts_NovoPen.pensMetersNotReadYet : nil)
            if let read {
                Text(read)
                    .font(.footnote)
                    .foregroundStyle(Color(.colorSecondary))
            }
            if let note {
                Text(note)
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(ConstantsAppColors.caution)
            }
        }
    }

    // MARK: Meters

    private var metersSection: some View {
        Section {
            Button {
                router.path.append(BluetoothPeripheralsRoute(careSens.isRegistered ? .careSens : .addCareSens))
            } label: {
                HStack(spacing: 8) {
                    meterRow(title: CareSensDual.name, subtitle: careSensText, value: careSens.isRegistered ? meterValues[CareSensDual.name] : nil,
                             icon: Image(decorative: "glucose-meter"), color: Color(.systemRed))
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Color(.colorTertiary))
                        .accessibilityHidden(true)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            NavigationLink {
                GlucoseMeterSettingsView()
            } label: {
                meterRow(title: bluetoothMeter?.name ?? Texts_NovoPen.pensMetersBluetooth, subtitle: bluetoothText,
                         value: bluetoothMeter.flatMap { meterValues[$0.name] }, icon: Image(systemName: "drop.fill"), color: Color(.systemBlue))
            }

            if NovoPenDevicesModel.canScan || !glucoMenMeters.isEmpty {
                NavigationLink {
                    GlucoMenSettingsView()
                } label: {
                    meterRow(title: "GlucoMen", subtitle: glucoMenText, value: nil, icon: Image(systemName: "wave.3.right"), color: Color(.systemIndigo))
                }
            }
        } header: {
            header(Texts_NovoPen.pensMetersMeters)
        }
    }

    private var careSensText: String {
        guard careSens.isRegistered else { return Texts_NovoPen.pensMetersNotAdded }
        if careSens.review != nil { return Texts_CareSens.reviewRequired }
        if case let .failed(message) = careSens.status { return message }
        guard let lastSync = careSens.lastSync else { return Texts_CareSens.noLastSync }
        return String(format: Texts_CareSens.lastSyncSubtitle, NovoPenFormatting.time(lastSync))
    }

    private var bluetoothText: String {
        guard let bluetoothMeter else { return Texts_NovoPen.pensMetersBluetoothHint }
        return bluetoothMeter.lastSync.map { String(format: Texts_CareSens.lastSyncSubtitle, NovoPenFormatting.time($0)) } ?? Texts_CareSens.noLastSync
    }

    private var glucoMenText: String {
        glucoMenMeters.map(\.lastScan).max().map { String(format: Texts_CareSens.lastSyncSubtitle, NovoPenFormatting.time($0)) }
            ?? Texts_NovoPen.pensMetersGlucoMenHint
    }

    private func meterRow(title: String, subtitle: String, value: MeterLastValue?, icon: Image, color: Color) -> some View {
        HStack(spacing: 12) {
            icon
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(color)
                .frame(width: 34, height: 34)
                .background(color.opacity(0.18), in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .foregroundStyle(ConstantsAppColors.rowTitleText)
                Text(subtitle)
                    .font(.footnote)
                    .foregroundStyle(ConstantsAppColors.rowDetailText)
                    .lineLimit(2)
            }
            Spacer(minLength: 8)
            if let value {
                let isMgDl = UserDefaults.standard.bloodGlucoseUnitIsMgDl
                VStack(alignment: .trailing, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 3) {
                        Text(value.mgDl.mgDlToMmolAndToString(mgDl: isMgDl))
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(GlucoseRangePalette.current().rangeColor(mgDl: value.mgDl))
                        Text(isMgDl ? Texts_Common.mgdl : Texts_Common.mmol)
                            .font(.caption)
                            .foregroundStyle(Color(.colorSecondary))
                    }
                    Text(NovoPenFormatting.time(value.date))
                        .font(.caption)
                        .foregroundStyle(Color(.colorSecondary))
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var calibrationSection: some View {
        let explanation = switch calibrationMode {
        case .off: Texts_NovoPen.pensMetersUseRecordHint
        case .ask: Texts_NovoPen.pensMetersUseAskHint
        case .automatic: Texts_NovoPen.pensMetersUseCalibrateHint
        }
        return Section {
            Picker(Texts_NovoPen.pensMetersUse, selection: Binding(
                get: { calibrationMode },
                set: {
                    calibrationMode = $0
                    // The choice is kept only after the question.
                    if $0 == .automatic, MeterCalibrationStore.mode() != .automatic {
                        asksToCalibrate = true
                    } else {
                        MeterCalibrationStore.setMode($0)
                    }
                }
            )) {
                Text(Texts_NovoPen.pensMetersUseRecord).tag(MeterCalibrationMode.off)
                Text(Texts_NovoPen.pensMetersUseAsk).tag(MeterCalibrationMode.ask)
                Text(Texts_NovoPen.pensMetersUseCalibrate).tag(MeterCalibrationMode.automatic)
            }
            .pickerStyle(.segmented)
            .alert(Texts_NovoPen.pensMetersUseCalibrateQuestion, isPresented: $asksToCalibrate) {
                Button(Texts_NovoPen.pensMetersUseCalibrate) { MeterCalibrationStore.setMode(.automatic) }
                Button(Texts_Common.Cancel, role: .cancel) { calibrationMode = MeterCalibrationStore.mode() }
            } message: {
                Text(Texts_NovoPen.pensMetersUseCalibrateHint)
            }
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
        } header: {
            header(Texts_NovoPen.pensMetersUse)
        } footer: {
            Text(explanation + "\n" + Texts_NovoPen.pensMetersUseScope)
        }
    }

    private func header(_ title: String) -> some View {
        Text(title)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Color(.colorPrimary))
            .textCase(nil)
    }
}

/// A pen of this color, drawn so that two pens are told apart at a glance.
private struct PenDrawing: View {
    let colour: Color

    var body: some View {
        HStack(spacing: 0) {
            RoundedRectangle(cornerRadius: 2).fill(colour.opacity(0.7)).frame(width: 7, height: 9)
            Capsule().fill(colour).frame(width: 66, height: 14)
                .overlay(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 2).fill(.black.opacity(0.35)).frame(width: 15, height: 7).padding(.leading, 18)
                }
            RoundedRectangle(cornerRadius: 2).fill(Color(.systemGray)).frame(width: 15, height: 8)
            Rectangle().fill(Color(.systemGray)).frame(width: 9, height: 1.5)
        }
        .accessibilityHidden(true)
    }
}

struct TreatmentImportRow: View {
    let date: Date
    let timestampSamples: [String]
    let treatmentType: TreatmentType
    let value: String
    let unit: String?
    let isSelected: Bool
    let selectionLabel: String
    let selectionValue: String
    let onToggle: () -> Void

    @ScaledMetric(relativeTo: .caption) private var columnWidth: CGFloat = 56

    static func timestampSamples(for date: Date) -> [String] {
        // Reserve room for two-digit hours and either localized day period.
        let calendar = Calendar.current
        return [11, 23].compactMap { hour in
            calendar.date(bySettingHour: hour, minute: 59, second: 59, of: date)?
                .formatted(.dateTime.hour().minute().second())
        }
    }

    var body: some View {
        let time = date.formatted(.dateTime.hour().minute().second())
        let reading = [value, unit].compactMap { $0 }.joined(separator: " ")

        Button(action: onToggle) {
            HStack(spacing: 0) {
                HStack(spacing: 24) {
                    ZStack(alignment: .leading) {
                        ForEach(timestampSamples, id: \.self) { sample in
                            Text(sample)
                                .hidden()
                                .accessibilityHidden(true)
                        }
                        Text(time)
                            .foregroundStyle(isSelected ? ConstantsAppColors.secondaryText : ConstantsAppColors.tertiaryText)
                    }
                    .monospacedDigit()

                    HStack(spacing: 8) {
                        treatmentType.iconView()
                            .opacity(isSelected ? 1 : 0)
                            .accessibilityHidden(true)
                        HStack(spacing: 4) {
                            Text(value)
                                .foregroundStyle(isSelected ? ConstantsAppColors.primaryText : ConstantsAppColors.tertiaryText)
                            if let unit {
                                Text(unit)
                                    .foregroundStyle(isSelected ? ConstantsAppColors.secondaryText : ConstantsAppColors.tertiaryText)
                            }
                        }
                    }
                }

                Spacer(minLength: 8)

                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(isSelected ? Color.green : Color.secondary)
                    .frame(width: columnWidth, height: 44)
                    .accessibilityHidden(true)
            }
            .padding(.leading, 16)
            .padding(.trailing, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowInsets(EdgeInsets())
        .accessibilityLabel(Text("\(selectionLabel), \(time), \(reading)"))
        .accessibilityValue(selectionValue)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

struct NovoPenResultAlert: ViewModifier {
    @ObservedObject var scan: NovoPenScanModel

    func body(content: Content) -> some View {
        content.modifier(ActionAlert(
            title: scan.isShowingResult ? scan.resultTitle : nil,
            message: scan.resultMessage,
            dismiss: { scan.isShowingResult = false }
        ) {
            if scan.proposal != nil {
                ActionAlertButton(title: Texts_NovoPen.manualReview) { scan.reviewProposal() }
                ActionAlertButton(title: Texts_Common.Ok) { scan.confirmProposal() }
            } else {
                ActionAlertButton(title: Texts_Common.Ok) { scan.isShowingResult = false }
            }
        })
    }
}

struct NovoPenDetailView: View {
    let serial: String
    let close: () -> Void

    @ObservedObject private var devices: NovoPenDevicesModel
    @StateObject private var scan: NovoPenScanModel
    @State private var selectedKind: NovoPenPenKind?
    @State private var editedInsulinName: String?
    @State private var editedImportMode: NovoPenImportMode?
    @State private var editedPurgeLimit: NovoPenPurgeLimit?
    @State private var confirmForget = false

    private let initialPen: NovoPenRegistration
    private var pen: NovoPenRegistration { devices.pens[serial] ?? initialPen }
    private var draft: NovoPenRegistration {
        NovoPenRegistration(kind: selectedKind ?? pen.kind, model: pen.model, colour: pen.colour,
                            insulinName: editedInsulinName ?? pen.insulinName, importMode: editedImportMode ?? pen.importMode,
                            purgeLimit: editedPurgeLimit ?? pen.purgeLimit)
    }
    private var hasUnsavedChanges: Bool { draft != pen }
    private var canSave: Bool { hasUnsavedChanges && draft.insulinName != nil && !scan.isScanning }

    init(serial: String, pen: NovoPenRegistration,
         devices: NovoPenDevicesModel, coreDataManager: CoreDataManager, close: @escaping () -> Void) {
        self.serial = serial
        self.initialPen = pen
        self.devices = devices
        self.close = close
        _scan = StateObject(wrappedValue: NovoPenScanModel(importer: NovoPenDoseImporter(coreDataManager: coreDataManager),
                                                          read: { try await NovoPenScanModel.nfcRead(isKnown: $0) }))
    }

    var body: some View {
        List {
            Section(Texts_NovoPen.penActivity) {
                NavigationLink {
                    NovoPenRecentScansView(serial: serial)
                } label: {
                    Label {
                        Text(Texts_NovoPen.recentScans)
                            .foregroundStyle(ConstantsAppColors.rowTitleText)
                    } icon: {
                        Image(systemName: "clock.arrow.circlepath")
                            .foregroundStyle(ConstantsAppColors.rowDetailText)
                    }
                }
            }

            Section(Texts_NovoPen.penInformation) {
                LabeledContent(Texts_NovoPen.penColour) {
                    if let colour = pen.colour {
                        HStack(spacing: 8) {
                            PenColourSwatch(colour: colour)
                            Text(colour.title)
                        }
                    } else {
                        Text(Texts_Common.unknown)
                    }
                }
                LabeledContent(Texts_NovoPen.serialNumber, value: serial)
            }

            Section {
                NovoPenKindPickerRow(selection: Binding(
                    get: { selectedKind ?? pen.kind },
                    set: { selectedKind = $0 }
                ))
                NovoPenInsulinRow(name: Binding(
                    get: { editedInsulinName ?? pen.insulinName ?? "" },
                    set: { editedInsulinName = $0 }
                ))
                settingsMenu(Texts_NovoPen.importMode, detail: (editedImportMode ?? pen.importMode).title) {
                    Picker(Texts_NovoPen.importMode, selection: Binding(
                        get: { editedImportMode ?? pen.importMode },
                        set: { editedImportMode = $0 }
                    )) {
                        ForEach(NovoPenImportMode.allCases, id: \.self) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                }
                settingsMenu(Texts_NovoPen.purgeLimit, detail: (editedPurgeLimit ?? pen.purgeLimit).title) {
                    Picker(Texts_NovoPen.purgeLimit, selection: Binding(
                        get: { editedPurgeLimit ?? pen.purgeLimit },
                        set: { editedPurgeLimit = $0 }
                    )) {
                        ForEach(NovoPenPurgeLimit.allCases, id: \.self) { limit in
                            Text(limit.title).tag(limit)
                        }
                    }
                }
            } header: {
                Text(Texts_NovoPen.penSettings)
            } footer: {
                Text(Texts_NovoPen.purgeLimitExplanation)
            }

            Section {
                Button(Texts_NovoPen.forgetPen, role: .destructive) {
                    confirmForget = true
                }
            }
        }
        .navigationTitle(pen.model?.title ?? Texts_NovoPen.scanResultTitle)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .navigationBarTrailing) {
                if hasUnsavedChanges {
                    Button(Texts_Common.save) {
                        guard canSave else { return }
                        devices.save(draft, for: serial)
                        selectedKind = nil
                        editedInsulinName = nil
                        editedImportMode = nil
                        editedPurgeLimit = nil
                    }
                    .disabled(!canSave)
                    .tint(ConstantsAppColors.toolbarAction)
                }

                Button {
                    Task { await scan.scan(serial: serial) }
                } label: {
                    if scan.isScanning {
                        ProgressView()
                    } else {
                        Image(systemName: "wave.3.forward.circle")
                    }
                }
                .accessibilityLabel(Texts_NovoPen.scanPen)
                .tint(ConstantsAppColors.toolbarAction)
                .disabled(hasUnsavedChanges || scan.isScanning)
            }
        }
        .disabled(scan.isScanning)
        .navigationBarBackButtonHidden(scan.isScanning)
        .sheet(item: $scan.review) { review in
            NovoPenImportScanView(review: review) { scan.confirmReview(importing: $0) }
        }
        .modifier(NovoPenResultAlert(scan: scan))
        .alert(Texts_NovoPen.forgetPen, isPresented: $confirmForget) {
            Button(Texts_NovoPen.forgetPenAction, role: .destructive) {
                close()
                devices.save(nil, for: serial)
            }
            Button(Texts_Common.Cancel, role: .cancel) {}
        } message: {
            Text(Texts_NovoPen.forgetPenMessage)
        }
    }

    private func settingsMenu<Options: View>(_ title: String, detail: String, @ViewBuilder options: () -> Options) -> some View {
        Menu(content: options) {
            LabeledContent {
                HStack(spacing: 6) {
                    Text(detail)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.footnote.weight(.semibold))
                        .accessibilityHidden(true)
                }
                .foregroundStyle(ConstantsAppColors.rowDetailText)
            } label: {
                Text(title)
                    .foregroundStyle(ConstantsAppColors.rowTitleText)
            }
            .contentShape(Rectangle())
        }
        .accessibilityLabel(title)
        .accessibilityValue(detail)
    }
}

private struct NovoPenColourSection: View {
    let model: NovoPenModel
    @Binding var selection: NovoPenBodyColour?

    var body: some View {
        Section(Texts_NovoPen.penColour) {
            ForEach(model.bodyColours, id: \.self) { colour in
                NovoPenOptionRow(isSelected: selection == colour, action: { selection = colour }) {
                    PenColourSwatch(colour: colour, diameter: 22)
                    Text(colour.title)
                        .foregroundStyle(ConstantsAppColors.rowTitleText)
                }
                .accessibilityLabel(colour.title)
            }
        }
    }
}

private struct NovoPenInsulinRow: View {
    @Binding var name: String

    var body: some View {
        LabeledContent(Texts_NovoPen.insulinName) {
            TextField(Texts_NovoPen.insulinNamePlaceholder, text: $name)
                .multilineTextAlignment(.trailing)
                .textFieldStyle(.plain)
                .foregroundStyle(ConstantsAppColors.rowDetailText)
        }
    }
}

private struct NovoPenKindPickerRow: View {
    @Binding var selection: NovoPenPenKind?

    var body: some View {
        Menu {
            Picker(Texts_NovoPen.treatmentType, selection: $selection) {
                if selection == nil {
                    Text(Texts_NovoPen.selectPenType)
                        .tag(nil as NovoPenPenKind?)
                        .disabled(true)
                }
                ForEach(NovoPenPenKind.allCases, id: \.self) { kind in
                    let treatment = kind.treatmentType
                    Label {
                        Text(kind.title)
                    } icon: {
                        // The treatment glyphs share a shape. Keep their colours in the menu.
                        if let image = UIImage(systemName: treatment.iconSystemName) {
                            Image(uiImage: image.withTintColor(UIColor(treatment.iconColor), renderingMode: .alwaysOriginal))
                                .renderingMode(.original)
                        }
                    }
                    .tag(Optional(kind))
                }
            }
        } label: {
            LabeledContent {
                HStack(spacing: 6) {
                    if let selection {
                        selection.treatmentType.iconView()
                            .accessibilityHidden(true)
                    }
                    Text(selection?.title ?? Texts_NovoPen.selectPenType)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.footnote.weight(.semibold))
                        .accessibilityHidden(true)
                }
                .foregroundStyle(ConstantsAppColors.rowDetailText)
            } label: {
                Text(Texts_NovoPen.treatmentType)
                    .foregroundStyle(ConstantsAppColors.rowTitleText)
            }
            .contentShape(Rectangle())
        }
        .accessibilityLabel(Texts_NovoPen.treatmentType)
        .accessibilityValue(selection?.title ?? Texts_NovoPen.selectPenType)
    }
}

private struct NovoPenOptionRow<Title: View>: View {
    let isSelected: Bool
    let action: () -> Void
    @ViewBuilder let title: () -> Title

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                title()
                Spacer(minLength: 4)
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(isSelected ? Color.green : Color.secondary)
                    .accessibilityHidden(true)
            }
            .frame(minHeight: 36)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
