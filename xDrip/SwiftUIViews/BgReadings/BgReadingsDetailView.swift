//
//  BgReadingsDetailView.swift
//
//
//  Created by Paul Plant on 20/7/23.
//

import CoreData
import SwiftUI

/// One reading: the value with its place on the curve, and how it came about step by step. The arrows lead to the
/// readings before and after it.
struct BgReadingsDetailView: View {
    /// The reading that was tapped.
    let bgReading: BgReadingSnapshot
    /// The readings of the list, newest first.
    let readings: [BgReadingSnapshot]
    /// Called with true while this screen is open, so that the list keeps the tapped row.
    var isShown: (Bool) -> Void = { _ in }
    let delete: (BgReadingSnapshot) -> Void

    /// The reading that the arrows have led to; nil for the tapped one.
    @State private var steppedTo: NSManagedObjectID?
    @State private var showsServiceData = false
    @State private var asksToDelete = false
    @Environment(\.dismiss) private var dismiss

    private let isMgDl = UserDefaults.standard.bloodGlucoseUnitIsMgDl
    private var unit: String { isMgDl ? Texts_Common.mgdl : Texts_Common.mmol }

    var body: some View {
        let id = steppedTo ?? bgReading.objectID
        let index = readings.firstIndex { $0.objectID == id }
        // A stored reading can change while it is open. One that is gone stays as it was.
        let reading = index.map { readings[$0] } ?? bgReading
        let color = GlucoseRangePalette.current().rangeColor(mgDl: reading.finalValue)

        List {
            Section {
                valueCard(reading, color: color)
                    .padding(.vertical, 4)
            }

            Section {
                let steps = BgReadingStep.steps(of: reading, isMgDl: isMgDl)
                ForEach(steps) { step in
                    stepRow(step, of: reading, isLast: step.id == steps.last?.id, color: color)
                        .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))
                        .alignmentGuide(.listRowSeparatorLeading) { _ in StepLayout.textIndent }
                }
            } header: {
                Text(String(format: Texts_BgReadings.stepsTitleFormat, valueText(reading.finalValue)))
                    .font(.headline)
                    .foregroundStyle(Color(.colorPrimary))
                    .textCase(nil)
            }

            Section {
                NavigationLink {
                    BgReadingsServiceDataView(bgReading: reading)
                        .onAppear {
                            showsServiceData = true
                            isShown(true)
                        }
                        .onDisappear { showsServiceData = false }
                } label: {
                    LabeledContent(Texts_BgReadings.serviceData, value: Texts_BgReadings.serviceDataHint)
                }
            }

            if index != nil {
                Section {
                    Button(role: .destructive) {
                        asksToDelete = true
                    } label: {
                        Text(Texts_BgReadings.deleteReading)
                            .frame(maxWidth: .infinity)
                    }
                    .confirmationDialog(Texts_BgReadings.deleteReadingQuestion, isPresented: $asksToDelete, titleVisibility: .visible) {
                        Button(Texts_Common.delete, role: .destructive) {
                            delete(reading)
                            dismiss()
                        }
                        Button(Texts_Common.Cancel, role: .cancel) {}
                    }
                }
            }
        }
        .listSectionSpacing(14)
        .navigationTitle(Texts_BgReadings.glucoseReadingTitle)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                stepper(index: index, date: reading.timeStamp)
            }
        }
        .onAppear { isShown(true) }
        // Under the service data this page is still open, and its row has to stay in the list.
        .onDisappear { if !showsServiceData { isShown(false) } }
    }

    // MARK: The reading before and after

    private func stepper(index: Int?, date: Date) -> some View {
        HStack(spacing: 2) {
            stepButton("chevron.left", label: Texts_BgReadings.previousReading, to: index.map { $0 + 1 })
            Text(Calendar.current.isDateInToday(date)
                ? "\(Texts_Common.today), \(timeText(date))" : date.formatted(.dateTime.day().month(.abbreviated).hour().minute()))
                .font(.headline)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            stepButton("chevron.right", label: Texts_BgReadings.nextReading, to: index.map { $0 - 1 })
        }
    }

    private func stepButton(_ symbol: String, label: String, to index: Int?) -> some View {
        let target = index.flatMap { readings.indices.contains($0) ? readings[$0].objectID : nil }
        return Button {
            steppedTo = target
        } label: {
            Image(systemName: symbol)
                .font(.body.weight(.semibold))
                .frame(width: 40, height: 40)
                .contentShape(Rectangle())
        }
        .tint(ConstantsAppColors.toolbarNeutralAction)
        .disabled(target == nil)
        .accessibilityLabel(label)
    }

    // MARK: The value

    private func valueCard(_ reading: BgReadingSnapshot, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(valueText(reading.finalValue))
                            .font(.system(size: 52, weight: .semibold))
                            .monospacedDigit()
                        Text(reading.slopeArrow())
                            .font(.title.weight(.semibold))
                    }
                    .foregroundStyle(color)
                    Text("\(unit), \(GlucoseRangeBand.of(mgDl: reading.finalValue).title.lowercased())")
                        .font(.subheadline)
                        .foregroundStyle(Color(.colorSecondary))
                }
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                Spacer(minLength: 0)
                VStack(alignment: .trailing, spacing: 3) {
                    Text(String(format: Texts_BgReadings.changeFormat, signed(reading.calculatedValueSlope.mgDlToMmol(mgDl: isMgDl) * 60000 * 5)))
                        .font(.subheadline)
                        .foregroundStyle(Color(.colorPrimary))
                    if let device = reading.deviceName {
                        Text(device)
                    }
                    source(reading)
                }
                .font(.footnote)
                .foregroundStyle(Color(.colorSecondary))
                .multilineTextAlignment(.trailing)
            }
            .accessibilityElement(children: .combine)
            curve(reading)
        }
    }

    /// Whether the Watch brought the reading and whether it came later than it was measured.
    @ViewBuilder private func source(_ reading: BgReadingSnapshot) -> some View {
        if let backfilledAt = reading.backfilledAt {
            HStack(spacing: 5) {
                BackfilledReadingIndicatorDot()
                if reading.valueIsFromWatch { WatchReadingIndicator() }
                Text(String(format: reading.valueIsFromWatch ? Texts_BgReadings.backfilledViaWatchAtFooterFormat : Texts_BgReadings.backfilledAtFooterFormat,
                            sourceTime(backfilledAt, of: reading)))
            }
        } else if reading.valueIsFromWatch {
            HStack(spacing: 5) {
                WatchReadingIndicator()
                Text(reading.watchReceivedAt.map { String(format: Texts_BgReadings.receivedViaWatchAtFooterFormat, sourceTime($0, of: reading)) }
                    ?? Texts_BgReadings.receivedViaWatch)
            }
        }
        if reading.wasAlsoCollectedByWatch {
            HStack(spacing: 5) {
                WatchReadingIndicator(color: Color(.colorTertiary), accessibilityText: Texts_BgReadings.alsoCollectedByWatch)
                Text(Texts_BgReadings.alsoCollectedByWatch)
            }
        }
    }

    /// The time alone when the reading arrived on the day it was measured.
    private func sourceTime(_ date: Date, of reading: BgReadingSnapshot) -> String {
        Calendar.current.isDate(date, inSameDayAs: reading.timeStamp) ? timeText(date) : date.formatted(date: .abbreviated, time: .shortened)
    }

    /// Two hours before the reading and up to two after it.
    private func curve(_ reading: BgReadingSnapshot) -> some View {
        let interval = Self.curveInterval(around: reading.timeStamp, now: Date())
        let points = readings.filter { interval.contains($0.timeStamp) }.reversed().map { DayGlucosePoint(date: $0.timeStamp, mgDl: $0.finalValue) }
        let fraction = interval.fraction(of: reading.timeStamp)
        return VStack(spacing: 4) {
            DayGlucoseCurve(points: points, interval: interval, cursor: DayGlucosePoint(date: reading.timeStamp, mgDl: reading.finalValue))
                .frame(height: 110)
            HStack {
                Text(timeText(interval.start))
                Spacer()
                // The reading's own time stands there when it is this close to the end.
                if fraction < 0.8 { Text(timeText(interval.end)) }
            }
            .foregroundStyle(Color(.colorSecondary))
            .overlay {
                GeometryReader { geometry in
                    Text(timeText(reading.timeStamp))
                        .fontWeight(.semibold)
                        .foregroundStyle(Color(.colorPrimary))
                        .fixedSize()
                        .position(x: min(geometry.size.width * fraction, geometry.size.width - 18), y: geometry.size.height / 2)
                }
            }
            .font(.caption)
            .monospacedDigit()
        }
        .accessibilityHidden(true)
    }

    static func curveInterval(around date: Date, now: Date) -> DateInterval {
        let hours: TimeInterval = 2 * 60 * 60
        return DateInterval(start: date.addingTimeInterval(-hours), end: max(date, min(now, date.addingTimeInterval(hours))))
    }

    // MARK: The steps

    private enum StepLayout {
        static let dotWidth: CGFloat = 22
        static let textIndent: CGFloat = dotWidth + 14
    }

    private func stepRow(_ step: BgReadingStep, of reading: BgReadingSnapshot, isLast: Bool, color: Color) -> some View {
        HStack(spacing: 14) {
            VStack(spacing: 0) {
                Rectangle().fill(step.kind == .raw ? .clear : Color(.colorTertiary)).frame(width: 1.5)
                Circle()
                    .strokeBorder(isLast ? color : Color(.colorSecondary), lineWidth: isLast ? 7 : 2)
                    .frame(width: 14, height: 14)
                Rectangle().fill(isLast ? .clear : Color(.colorTertiary)).frame(width: 1.5)
            }
            .frame(width: StepLayout.dotWidth)
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(title(of: step.kind))
                    .foregroundStyle(Color(.colorPrimary))
                Text(detail(of: step, in: reading))
                    .font(.footnote)
                    .foregroundStyle(Color(.colorSecondary))
            }
            .padding(.vertical, 10)
            Spacer(minLength: 4)
            if let change = step.change, change != 0 {
                Text(signed(change))
                    .font(.subheadline)
                    .foregroundStyle(Color(.colorSecondary))
            }
            Text(step.value.map { $0.bgValueToString(mgDl: isMgDl) } ?? "–")
                .font(.headline)
                .foregroundStyle(isLast ? color : step.kind == .raw ? Color(.colorSecondary) : Color(.colorPrimary))
                .frame(minWidth: 44, alignment: .trailing)
        }
        .monospacedDigit()
        .accessibilityElement(children: .combine)
    }

    private func title(of kind: BgReadingStep.Kind) -> String {
        switch kind {
        case .raw: return Texts_BgReadings.stepRaw
        case .calibration: return Texts_BgReadings.stepCalibration
        case .adjustment: return Texts_BgReadings.stepAdjustment
        case .smoothing: return Texts_BgReadings.stepSmoothing
        }
    }

    private func detail(of step: BgReadingStep, in reading: BgReadingSnapshot) -> String {
        if step.kind == .raw { return Texts_BgReadings.stepRawDetail }
        guard step.isApplied else { return Texts_BgReadings.stepNotApplied }
        if step.kind == .calibration, let calibration = reading.calibrationSnapshot {
            return String(format: Texts_BgReadings.stepCalibrationDetailFormat, calibration.timeStamp.formatted(.dateTime.day().month(.wide).hour().minute()))
        }
        return Texts_BgReadings.stepApplied
    }

    // MARK: Texts

    private func timeText(_ date: Date) -> String {
        date.toStringInUserLocale(timeStyle: .short, dateStyle: .none)
    }

    private func valueText(_ mgDl: Double) -> String {
        mgDl.mgDlToMmol(mgDl: isMgDl).bgValueRounded(mgDl: isMgDl).bgValueToString(mgDl: isMgDl)
    }

    /// "+0.2"; a change in the unit of the person.
    private func signed(_ value: Double) -> String {
        let rounded = value.bgValueRounded(mgDl: isMgDl)
        return (rounded > 0 ? "+" : rounded < 0 ? "−" : "") + abs(rounded).bgValueToString(mgDl: isMgDl)
    }
}

/// What the app did with a reading, in its order. Each step holds the value after it, as it is shown, so the changes add up.
struct BgReadingStep: Identifiable, Equatable {
    enum Kind { case raw, calibration, adjustment, smoothing }

    let kind: Kind
    let isApplied: Bool
    /// In the unit of the person, rounded as shown; nil when the sensor's own value is not stored.
    let value: Double?
    /// What the step added or took away.
    let change: Double?

    var id: Kind { kind }

    static func steps(of reading: BgReadingSnapshot, isMgDl: Bool) -> [BgReadingStep] {
        steps(raw: reading.rawData, calibrated: reading.calculatedValue, isCalibrated: reading.calibrationSnapshot != nil,
              adjusted: reading.adjustedValue, smoothed: reading.displayedSmoothedValue, final: reading.finalValue, isMgDl: isMgDl)
    }

    static func steps(raw: Double, calibrated: Double, isCalibrated: Bool, adjusted: Double?, smoothed: Double?, final: Double,
                      isMgDl: Bool) -> [BgReadingStep] {
        func shown(_ mgDl: Double) -> Double { mgDl.mgDlToMmol(mgDl: isMgDl).bgValueRounded(mgDl: isMgDl) }
        var steps = [BgReadingStep(kind: .raw, isApplied: true, value: raw > 0 ? shown(raw) : nil, change: nil)]
        func add(_ kind: Kind, _ isApplied: Bool, _ mgDl: Double) {
            let value = shown(mgDl)
            steps.append(BgReadingStep(kind: kind, isApplied: isApplied, value: value,
                                       change: steps[steps.count - 1].value.map { (value - $0).bgValueRounded(mgDl: isMgDl) }))
        }
        add(.calibration, isCalibrated, calibrated)
        add(.adjustment, adjusted != nil, adjusted ?? calibrated)
        add(.smoothing, smoothed != nil, final)
        return steps
    }
}

private extension GlucoseRangeBand {
    var title: String {
        switch self {
        case .urgentLow: return Texts_HomeView.rangeVeryLow
        case .low: return Texts_HomeView.rangeLow
        case .inRange: return Texts_HomeView.rangeInRange
        case .high: return Texts_HomeView.rangeHigh
        case .urgentHigh: return Texts_HomeView.rangeVeryHigh
        }
    }
}

/// Every stored field of a reading, with its IDs and the numbers of its calibration.
struct BgReadingsServiceDataView: View {
    let bgReading: BgReadingSnapshot
    
    // MARK: - private properties
    
    /// a common string to show in case a BgReading property is nil
    private let nilString = "-"

    /// is true if the user is using mg/dL units (pulled from UserDefaults)
    private let isMgDl: Bool = UserDefaults.standard.bloodGlucoseUnitIsMgDl
    
    // MARK: - SwiftUI views
    
    var body: some View {
        let bgRangeDescription = bgReading.bgRangeDescription()

        List {
            Section {
                row(title: Texts_BgReadings.deviceName, data: bgReading.deviceName ?? nilString,
                    showsWatchIcon: bgReading.valueIsFromWatch || bgReading.wasAlsoCollectedByWatch,
                    secondaryWatchIcon: bgReading.wasAlsoCollectedByWatch)
                row(title: Texts_BgReadings.finalGlucose, data: displayBgValue(bgReading.finalValue))
                row(title: Texts_BgReadings.glucoseRange, data: bgRangeDescriptionText(bgRangeDescription), indicatorColor: GlucoseRangePalette.current().color(mgDl: bgReading.finalValue, standard: bgRangeIndicatorColor(bgRangeDescription: bgRangeDescription)))
                row(title: Texts_BgReadings.timestamp, data: bgReading.timeStamp.formatted(date: .abbreviated, time: .shortened))
            } header: {
                Text(Texts_BgReadings.generalSectionHeader)
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    if let backfilledAt = bgReading.backfilledAt {
                        HStack(alignment: .center, spacing: 6) {
                            BackfilledReadingIndicatorDot()
                            if bgReading.valueIsFromWatch {
                                WatchReadingIndicator(size: 15, color: Color(.colorPrimary))
                                Text(String(format: Texts_BgReadings.backfilledViaWatchAtFooterFormat,
                                            backfilledAt.formatted(date: .abbreviated, time: .shortened)))
                                    .foregroundStyle(ConstantsUI.listSectionFooterTextColor)
                            } else {
                                Text(backfilledAtFooterText(backfilledAt: backfilledAt))
                                    .foregroundStyle(ConstantsUI.listSectionFooterTextColor)
                            }
                        }
                        .padding(.bottom, ConstantsUI.listSectionFooterBottomPadding)
                    } else if bgReading.valueIsFromWatch, let receivedAt = bgReading.watchReceivedAt {
                        HStack(alignment: .center, spacing: 6) {
                            WatchReadingIndicator(size: 15, color: Color(.colorPrimary))
                            Text(String(format: Texts_BgReadings.receivedViaWatchAtFooterFormat,
                                        receivedAt.formatted(date: .abbreviated, time: .shortened)))
                                .foregroundStyle(ConstantsUI.listSectionFooterTextColor)
                        }
                        .padding(.bottom, ConstantsUI.listSectionFooterBottomPadding)
                    }
                    if bgReading.wasAlsoCollectedByWatch {
                        HStack(alignment: .center, spacing: 6) {
                            WatchReadingIndicator(size: 15, color: Color(.colorPrimary),
                                                  accessibilityText: Texts_BgReadings.alsoCollectedByWatch)
                            Text(Texts_BgReadings.alsoCollectedByWatch)
                                .foregroundStyle(ConstantsUI.listSectionFooterTextColor)
                        }
                        .padding(.bottom, ConstantsUI.listSectionFooterBottomPadding)
                    }
                }
            }
            
            Section(header: Text(Texts_BgReadings.slopeSectionHeader)) {
                row(title: Texts_BgReadings.slopeArrow, data: bgReading.slopeArrow())
                row(title: Texts_BgReadings.slopePerMinute, data: (bgReading.calculatedValueSlope.mgDlToMmol(mgDl: isMgDl) * 60000).formatted(.number.rounded(increment: isMgDl ? 0.01 : 0.001)) + " " + String(isMgDl ? Texts_Common.mgdl : Texts_Common.mmol))
                row(title: Texts_BgReadings.slopePer5Minutes, data: (bgReading.calculatedValueSlope.mgDlToMmol(mgDl: isMgDl) * 60000 * 5).formatted(.number.rounded(increment: isMgDl ? 0.01 : 0.001)) + " " + String(isMgDl ? Texts_Common.mgdl : Texts_Common.mmol))
            }
            
            if let calibration = bgReading.calibrationSnapshot {
                Section(header: Text(Texts_BgReadings.calibrationTitle)) {
                    row(title: Texts_BgReadings.id, data: calibration.id)
                    row(title: Texts_BgReadings.date, data: calibration.timeStamp.formatted(date: .abbreviated, time: .shortened))
                    row(title: Texts_BgReadings.slope, data: calibration.slope.formatted(.number.rounded(increment: 0.0001)))
                    row(title: Texts_BgReadings.intercept, data: calibration.intercept.formatted(.number.rounded(increment: 0.0001)))
                    row(title: Texts_BgReadings.calibrationValue, data: calibration.bg.bgValueToString(mgDl: true))
                    row(title: Texts_BgReadings.sensorRawValue, data: calibration.rawValue.bgValueToString(mgDl: true))
                }
            }
            
            Section(header: Text(Texts_BgReadings.glucoseValueSectionHeader)) {
                row(title: Texts_BgReadings.rawValue, data: displayBgValue(bgReading.rawData))
                row(title: Texts_BgReadings.calibratedValue, data: displayBgValue(bgReading.calculatedValue))
                row(title: Texts_BgReadings.adjustedValue, data: displayOptionalBgValue(bgReading.adjustedValue))
                row(title: Texts_BgReadings.smoothedValue, data: displayOptionalBgValue(bgReading.displayedSmoothedValue))
            }

            Section(header: Text(Texts_BgReadings.internalDataSectionHeader)) {
                row(title: Texts_BgReadings.rawData, data: bgReading.rawData.bgValueToString(mgDl: true))
                row(title: Texts_BgReadings.id, data: bgReading.id)
            }
        }
        .navigationTitle(Texts_BgReadings.serviceData)
        .navigationBarTitleDisplayMode(.inline)
    }
    
    // MARK: - private functions
    
    /// Returns a row view so that all rows are laid out the same way.
    /// Some rows can pass an indicator colour to show a small dot before the value
    /// without adding any marker text to the value string.
    /// - parameters:
    ///   - title: the title text
    ///   - data: the value text
    ///   - indicatorColor: optional colour for the dot before the value
    /// - returns:
    ///   - a view with the formatted row inside it
    private func row(title: String, data: String, indicatorColor: Color? = nil, showsWatchIcon: Bool = false, secondaryWatchIcon: Bool = false) -> AnyView {
        // wrap the HStack in an AnyView so that it can be returned back to the caller
        let rowView = AnyView(HStack {
            Text(title)
                .foregroundStyle(ConstantsAppColors.rowTitleText)
            
            Spacer()

            if let indicatorColor {
                Image(systemName: "circle.fill")
                    .font(.caption2)
                    .foregroundStyle(indicatorColor)
            }

            if showsWatchIcon {
                WatchReadingIndicator(size: 18, color: secondaryWatchIcon ? Color(.colorTertiary) : Color(.colorSecondary),
                                      accessibilityText: secondaryWatchIcon ? Texts_BgReadings.alsoCollectedByWatch : Texts_BgReadings.receivedViaWatch)
            }
            
            Text(data)
                .foregroundStyle(ConstantsAppColors.rowDetailText)
        })
        
        return rowView
    }

    private func displayBgValue(_ valueInMgDl: Double) -> String {
        return valueInMgDl.mgDlToMmol(mgDl: isMgDl).bgValueRounded(mgDl: isMgDl).bgValueToString(mgDl: isMgDl) + " " + String(isMgDl ? Texts_Common.mgdl : Texts_Common.mmol)
    }

    private func displayOptionalBgValue(_ valueInMgDl: Double?) -> String {
        guard let valueInMgDl = valueInMgDl else { return nilString }
        
        return displayBgValue(valueInMgDl)
    }

    private func backfilledAtFooterText(backfilledAt: Date) -> String {
        let backfilledAtString = backfilledAt.formatted(date: .abbreviated, time: .shortened)

        return String(format: Texts_BgReadings.backfilledAtFooterFormat, backfilledAtString)
    }

    private func bgRangeDescriptionText(_ bgRangeDescription: BgRangeDescription) -> String {
        switch bgRangeDescription {
        case .inRange:
            return Texts_BgReadings.bgRangeInRange
        case .notUrgent:
            return Texts_BgReadings.bgRangeNotUrgent
        case .urgent:
            return Texts_BgReadings.bgRangeUrgent
        }
    }

    /// Returns the colour for the small dot shown before the glucose range text.
    /// This uses the same range decision as the readings list so the detail view
    /// stays visually consistent.
    private func bgRangeIndicatorColor(bgRangeDescription: BgRangeDescription) -> Color {
        switch bgRangeDescription {
        case .inRange:
            return ConstantsGlucoseChart.glucoseInRangeColor
        case .notUrgent:
            return ConstantsGlucoseChart.glucoseNotUrgentRangeColor
        case .urgent:
            return ConstantsGlucoseChart.glucoseUrgentRangeColor
        }
    }
}
