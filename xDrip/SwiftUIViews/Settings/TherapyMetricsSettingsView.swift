//
//  TherapyMetricsSettingsView.swift
//  xdrip
//
//  Created by Paul Plant on 12/8/26.
//  Copyright © 2026 Johan Degraeve. All rights reserved.
//

import Charts
import SwiftUI

/// Treatment settings and local-estimate explanations use the existing SettingsViews table.
enum TherapyTexts {
    static func text(_ key: String) -> String { NSLocalizedString("therapy." + key, tableName: "SettingsViews", comment: "") }
}

struct TreatmentSettingsView: View {
    @StateObject private var presenter = SettingsActionPresenter(router: SettingsRouter())

    var body: some View {
        SettingsScreenDestinationView(settingsScreen: TreatmentSettingsViewModel.screen, presenter: presenter)
    }
}

struct TreatmentSettingsViewModel: SettingsNativeSectionProvider {
    enum Group { case curves, insulin, carbs, display }
    let group: Group
    var policyProvider: () -> DataFlowPolicy = { UserDefaults.standard.dataFlowPolicy }
    var usesInsulinCurves: () -> Bool = { UserDefaults.standard.experimentalInsulinsEnabled }

    static var screen: SettingsScreen {
        SettingsScreen(title: TherapyTexts.text("treatmentSettings"),
                       introduction: { TreatmentSettingsViewModel(group: .insulin).introduction }, onlineHelpTopic: .treatmentSettings,
                       providers: { [.curves, .insulin, .carbs, .display].map { TreatmentSettingsViewModel(group: $0) } })
    }

    private var policy: DataFlowPolicy { policyProvider() }

    private var introduction: String {
        if let source = policy.externalIOBSource, policy.externalCOBSource == source {
            return String(format: TherapyTexts.text("settingsExternal"), providerName(source))
        } else if let source = policy.externalIOBSource {
            return String(format: TherapyTexts.text("settingsMixed"), providerName(source))
        }
        return TherapyTexts.text("settingsLocal")
    }

    func settingsRows(sectionID: Int) -> [SettingsRow] {
        if group == .curves {
            // The app's own models: nothing to draw where the AID system sends both numbers.
            let showsInsulin = policy.externalIOBSource == nil
            let showsCarbs = policy.externalCOBSource == nil
            guard showsInsulin || showsCarbs else { return [] }
            return [SettingsRow(id: "treatments.curves", title: "", control: .custom(content: {
                AnyView(TherapyCurvesView(showsInsulin: showsInsulin, showsCarbs: showsCarbs, values: .current()))
            }))]
        }
        // Display preferences are always available, independently of the treatment or IOB source.
        if group == .display {
            return [SettingsRow(id: "treatments.smallBolusThreshold",
                title: SettingsPageTexts.text("therapy.hideBoluses", "Hide the numbers of small boluses"),
                subtitle: SettingsPageTexts.text("therapy.hideBoluses.detail", "On the chart; the mark stays. They are also marked as small in the list."),
                accessory: .none,
                control: .menu(options: {
                    let selected = UserDefaults.standard.smallBolusTreatmentThreshold
                    // None uses zero so the same strict comparison works in the chart and treatment list.
                    return zip([0.0, 0.5, 1.0], [TherapyTexts.text("none"), Self.below(0.5, unit: Texts_TreatmentsView.insulinUnit), Self.below(1, unit: Texts_TreatmentsView.insulinUnit)]).map {
                        SettingsMenuOption(title: $0.1, isSelected: $0.0 == selected)
                    }
                }, selectOption: { index in
                    let thresholds = [0.0, 0.5, 1.0]
                    guard thresholds.indices.contains(index) else { return }
                    UserDefaults.standard.smallBolusTreatmentThreshold = thresholds[index]
                })),
                // Carb label visibility is independent of the treatment list filters.
                SettingsRow(id: "treatments.smallCarbThreshold",
                title: SettingsPageTexts.text("therapy.hideCarbs", "Hide the numbers of small meals"),
                subtitle: SettingsPageTexts.text("therapy.hideCarbs.detail", "On the chart; the mark stays"),
                accessory: .none,
                control: .menu(options: {
                    let selected = UserDefaults.standard.smallCarbTreatmentThreshold
                    // A zero threshold keeps labels visible for every nonnegative carb amount.
                    return zip([0.0, 5.0, 10.0], [TherapyTexts.text("none"), Self.below(5, unit: Texts_TreatmentsView.carbsUnit), Self.below(10, unit: Texts_TreatmentsView.carbsUnit)]).map {
                        SettingsMenuOption(title: $0.1, isSelected: $0.0 == selected)
                    }
                }, selectOption: { index in
                    let thresholds = [0.0, 5.0, 10.0]
                    guard thresholds.indices.contains(index) else { return }
                    UserDefaults.standard.smallCarbTreatmentThreshold = thresholds[index]
                })),
                SettingsRow(id: "treatments.scale",
                title: SettingsPageTexts.text("therapy.scale", "Larger marks for small doses"),
                subtitle: SettingsPageTexts.text("therapy.scale.detail", "Handy when boluses stay under 2 U"),
                control: .toggle(isOn: { UserDefaults.standard.useSmallDoseTreatmentScale },
                                 setIsOn: { UserDefaults.standard.useSmallDoseTreatmentScale = $0 }))]
        }
        let isInsulin = group == .insulin
        if (isInsulin ? policy.externalIOBSource : policy.externalCOBSource) != nil {
            return [SettingsRow(id: isInsulin ? "treatments.insulinType" : "treatments.carbDuration",
                title: TherapyTexts.text(isInsulin ? "insulinType" : "carbDuration"),
                detail: TherapyTexts.text("automatic"), accessory: .none, isEnabled: false)]
        }
        var rows: [SettingsRow] = []
        if isInsulin {
            rows.append(SettingsRow(id: "treatments.insulinType", title: TherapyTexts.text("insulinType"),
                accessory: .none, control: .menu(options: {
                    let selected = TherapyModelSettings(defaults: .standard).insulinPeak
                    return TherapyInsulinPreset.allCases.map {
                        SettingsMenuOption(title: $0.rawValue, isSelected: $0.peak == selected)
                    }
                }, selectOption: { index in
                    let presets = TherapyInsulinPreset.allCases
                    guard presets.indices.contains(index) else { return }
                    UserDefaults.standard.set(presets[index].peak, forKey: "localInsulinPeak")
                }), reloadScope: .all))
        }
        else {
            rows.append(SettingsRow(id: "treatments.carbDuration", title: TherapyTexts.text("carbDuration"),
                accessory: .none, control: .segments(options: {
                    let selected = TherapyModelSettings(defaults: .standard).carbDuration
                    return TherapyModelSettings.carbDurationChoices.map {
                        SettingsMenuOption(title: Int($0 / 60).formatted(), isSelected: $0 == selected)
                    }
                }, selectOption: { index in
                    let durations = TherapyModelSettings.carbDurationChoices
                    guard durations.indices.contains(index) else { return }
                    UserDefaults.standard.set(durations[index], forKey: "localCarbDuration")
                }), reloadScope: .all))
        }
        return rows
    }

    /// "under 0.5 U" in the menus of the two thresholds.
    private static func below(_ amount: Double, unit: String) -> String {
        String(format: SettingsPageTexts.text("therapy.below", "under %@"), amount.formatted() + " " + unit)
    }

    private func providerName(_ source: TherapyMetricSource) -> String {
        source == .careLink ? "CareLink" : policy.nightscoutFollowType.description
    }

    private static func durationText(_ minutes: Double) -> String {
        DateComponentsFormatter.localizedString(from: DateComponents(hour: Int(minutes / 60)), unitsStyle: .full) ?? ""
    }

    func sectionTitle() -> String? {
        group == .display ? SettingsPageTexts.text("therapy.onChart", "On the chart") : nil
    }
    func settingsSectionTitle() -> String? {
        switch group {
        case .curves, .insulin:
            return sectionTitle()
        case .carbs:
            return policy.externalCOBSource == nil ? SettingsPageTexts.text("therapy.carbHours", "How many hours food is absorbed") : nil
        case .display:
            return sectionTitle()
        }
    }
    func sectionFooter() -> String? {
        let settings = TherapyModelSettings(defaults: .standard)
        switch group {
        case .curves, .display:
            return nil
        case .insulin:
            guard policy.externalIOBSource == nil else { return nil }
            // The curves replace the ten-hour model that the sentence below describes. The type
            // above still picks the curve of a dose that names no insulin.
            if usesInsulinCurves() {
                return ExperimentalTexts.text("iobFromCurves",
                    "IOB follows the insulin curves (Experimental features > Treatments and devices > Insulins).")
            }
            return String(format: TherapyTexts.text("insulinModel"),
                TherapyInsulinPreset.nearest(to: settings.insulinPeak).rawValue,
                Self.durationText(settings.insulinDuration),
                DateComponentsFormatter.localizedString(from: DateComponents(minute: Int(settings.insulinPeak)), unitsStyle: .full) ?? "")
        case .carbs:
            guard policy.externalCOBSource == nil else { return nil }
            let key = settings.carbDuration <= 180 ? "carbFast" : settings.carbDuration <= 360 ? "carbNormal" : "carbLong"
            return TherapyTexts.text(key)
        }
    }
    private func row(at index: Int) -> SettingsRow? {
        let rows = settingsRows(sectionID: 0)
        return rows.indices.contains(index) ? rows[index] : nil
    }
    func settingsRowText(index: Int) -> String { row(at: index)?.title ?? "" }
    func accessoryType(index: Int) -> SettingsAccessory { .none }
    func detailedText(index: Int) -> String? { row(at: index)?.detail }
    func numberOfRows() -> Int { settingsRows(sectionID: 0).count }
    func onRowSelect(index: Int) -> SettingsSelectedRowAction { .nothing }
    func isEnabled(index: Int) -> Bool { row(at: index)?.isEnabled ?? false }
    func completeSettingsViewRefreshNeeded(index: Int) -> Bool { false }
    func storeMessageHandler(messageHandler: @escaping ((String, String) -> Void)) {}
    func storeRowReloadClosure(rowReloadClosure: @escaping ((Int) -> Void)) {}
}

struct TherapyMetricDetailsView: View {
    let metric: TherapyMetricState
    let isIOB: Bool
    var body: some View {
        List {
            if metric.source == .remote {
                // The sender's own numbers: the main phone's Nightscout devicestatus, or the JSON address.
                let fromJSONAddress = UserDefaults.standard.dataFlowPolicy.importsGlucoseFromJSONAddress
                Section {
                    Text(metric.formatted(isIOB: isIOB, at: metric.referenceDate)).font(.title2)
                    Text(fromJSONAddress
                        ? ExperimentalTexts.text("jsonIobSource", "From the JSON address")
                        : ExperimentalTexts.text("remoteIobSource", "From the main phone, through Nightscout"))
                    Text(metric.referenceDate.formatted(date: .abbreviated, time: .shortened))
                    if isIOB, let effective = metric.effectiveAmount {
                        LabeledContent("eIOB", value: ChartCursorCard.units(effective))
                    }
                } footer: {
                    Text(fromJSONAddress
                        ? ExperimentalTexts.text("jsonIobFooter", "This phone has no treatments of its own to work these out from. They are shown only while the values from the address are under 15 minutes old.")
                        : ExperimentalTexts.text("remoteIobFooter", "This phone has no treatments of its own to work these out from. They are shown only while the main phone's last upload is under 15 minutes old."))
                }
            } else {
                Section {
                    Text(metric.formatted(isIOB: isIOB, at: metric.referenceDate)).font(.title2)
                    Text(TherapyTexts.text("local"))
                    Text(metric.referenceDate.formatted(date: .abbreviated, time: .shortened))
                    let settings = TherapyModelSettings(defaults: .standard)
                    if isIOB {
                        LabeledContent(TherapyTexts.text("insulinType"), value: TherapyInsulinPreset.nearest(to: settings.insulinPeak).rawValue)
                    } else {
                        LabeledContent(TherapyTexts.text("carbDuration"), value: DateComponentsFormatter.localizedString(from: DateComponents(hour: Int(settings.carbDuration / 60)), unitsStyle: .full) ?? "")
                    }
                }
                Section {
                    NavigationLink(TherapyTexts.text("treatmentSettings")) { TreatmentSettingsView() }
                    Text(TherapyTexts.text("settingsHelp"))
                }
            }
        }
        .navigationTitle(isIOB ? "IOB" : "COB")
    }
}

// MARK: - Drawn parts of the limits and therapy screens

/// One of the four limits that colour the glucose.
enum GlucoseLimit: CaseIterable, Identifiable {
    case urgentHigh, high, low, urgentLow

    var id: Self { self }

    var title: String {
        switch self {
        case .urgentHigh: return SettingsPageTexts.text("limits.urgentHigh", "very high")
        case .high: return SettingsPageTexts.text("limits.high", "high")
        case .low: return SettingsPageTexts.text("limits.low", "low")
        case .urgentLow: return SettingsPageTexts.text("limits.urgentLow", "very low")
        }
    }

    var fullTitle: String {
        switch self {
        case .urgentHigh: return Texts_SettingsView.labelUrgentHighValue
        case .high: return Texts_SettingsView.labelHighValue
        case .low: return Texts_SettingsView.labelLowValue
        case .urgentLow: return Texts_SettingsView.labelUrgentLowValue
        }
    }

    /// In the unit of the person.
    var value: Double {
        switch self {
        case .urgentHigh: return UserDefaults.standard.urgentHighMarkValueInUserChosenUnit
        case .high: return UserDefaults.standard.highMarkValueInUserChosenUnit
        case .low: return UserDefaults.standard.lowMarkValueInUserChosenUnit
        case .urgentLow: return UserDefaults.standard.urgentLowMarkValueInUserChosenUnit
        }
    }
}

enum GlucoseScaleLayout {
    /// Pushes places apart so that neighbours keep `gap`, inside `0...height`. `places` run from top to bottom.
    static func spread(_ places: [Double], gap: Double, height: Double) -> [Double] {
        guard !places.isEmpty else { return [] }
        var result = places
        for index in result.indices.dropFirst() {
            result[index] = max(result[index], result[index - 1] + gap)
        }
        if let last = result.last, last > height {
            result[result.count - 1] = height
            for index in result.indices.dropLast().reversed() {
                result[index] = min(result[index], result[index + 1] - gap)
            }
        }
        return result
    }
}

/// The limits on a scale in the chart's colours. A tap on a value changes it.
struct GlucoseLimitsScaleView: View {
    let edit: (GlucoseLimit) -> Void

    private let height: CGFloat = 320
    private let inset: CGFloat = 18

    var body: some View {
        let isMgDl = UserDefaults.standard.bloodGlucoseUnitIsMgDl
        let values = GlucoseLimit.allCases.map { $0.value }
        // Limits that stand in the wrong order are still shown, each at its own value.
        let top = (values.max() ?? 1) * 1.28
        let bottom = (values.min() ?? 0) * 0.6
        let usable = height - 2 * inset
        let places = values.map { Double(inset) + Double(usable) * (top - $0) / max(top - bottom, 0.1) }
        let order = places.indices.sorted { places[$0] < places[$1] }
        let spread = GlucoseScaleLayout.spread(order.map { places[$0] }, gap: 40, height: Double(height - inset))
        let palette = GlucoseRangePalette.current()

        HStack(alignment: .top, spacing: 0) {
            Canvas { context, size in
                let bar = CGRect(x: 0, y: 4, width: 62, height: size.height - 8)
                let clip = Path(roundedRect: bar, cornerRadius: 10)
                context.drawLayer { layer in
                    layer.clip(to: clip)
                    let edges = [Double(bar.minY)] + places.sorted() + [Double(bar.maxY)]
                    for index in edges.indices.dropLast() {
                        let middle = (edges[index] + edges[index + 1]) / 2
                        let value = top - (middle - Double(inset)) / Double(usable) * (top - bottom)
                        let band = GlucoseRangeBand.of(value: value, urgentLow: GlucoseLimit.urgentLow.value, low: GlucoseLimit.low.value,
                                                       high: GlucoseLimit.high.value, urgentHigh: GlucoseLimit.urgentHigh.value)
                        let part = CGRect(x: bar.minX, y: edges[index] + 1, width: bar.width, height: max(edges[index + 1] - edges[index] - 2, 1))
                        layer.fill(Path(part), with: .color(palette.color(band)))
                    }
                }
                for (rank, index) in order.enumerated() {
                    var line = Path()
                    line.move(to: CGPoint(x: bar.maxX + 2, y: places[index]))
                    line.addLine(to: CGPoint(x: bar.maxX + 14, y: places[index]))
                    line.addLine(to: CGPoint(x: size.width - 2, y: spread[rank]))
                    context.stroke(line, with: .color(ConstantsAppColors.tertiaryText), lineWidth: 1)
                }
            }
            .frame(width: 104, height: height)
            .accessibilityHidden(true)

            ZStack(alignment: .topLeading) {
                ForEach(Array(order.enumerated()), id: \.element) { rank, index in
                    let limit = GlucoseLimit.allCases[index]
                    Button { edit(limit) } label: {
                        HStack(spacing: 10) {
                            Text(limit.value.bgValueToString(mgDl: isMgDl))
                                .font(.headline)
                                .monospacedDigit()
                                .foregroundStyle(ConstantsAppColors.primaryText)
                                .frame(minWidth: 52)
                                .padding(.vertical, 6)
                                .padding(.horizontal, 8)
                                .background(Color(.systemGray5), in: Capsule())
                            Text(limit.title)
                                .font(.subheadline)
                                .foregroundStyle(ConstantsAppColors.secondaryText)
                        }
                        .frame(height: 38)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(limit.fullTitle)
                    .accessibilityValue(limit.value.bgValueToString(mgDl: isMgDl))
                    .offset(y: spread[rank] - 19)
                }
            }
            .frame(maxWidth: .infinity, minHeight: height, maxHeight: height, alignment: .topLeading)
        }
        .padding(.vertical, 8)
    }
}

/// The last 24 hours in the colours the limits give, and how much of them lies in the target.
struct GlucoseLimitsDayView: View {
    let coreDataManager: CoreDataManager

    @State private var readings: [(date: Date, mgDl: Double)] = []
    @State private var isLoaded = false

    var body: some View {
        let isMgDl = UserDefaults.standard.bloodGlucoseUnitIsMgDl
        let bands = readings.map { GlucoseRangeBand.of(mgDl: $0.mgDl) }
        VStack(alignment: .leading, spacing: 8) {
            if readings.count > 1 {
                Canvas { context, size in draw(context, size, bands: bands, isMgDl: isMgDl) }
                    .frame(height: 96)
                    .accessibilityHidden(true)
                Text(summary(bands))
                    .font(.subheadline)
                    .foregroundStyle(ConstantsAppColors.primaryText)
            } else if isLoaded {
                Text(SettingsPageTexts.text("day.empty", "No readings in the last 24 hours."))
                    .font(.subheadline)
                    .foregroundStyle(ConstantsAppColors.secondaryText)
            }
        }
        .padding(.vertical, 6)
        .onAppear(perform: load)
    }

    private func load() {
        readings = BgReadingsAccessor(coreDataManager: coreDataManager)
            .getLatestBgReadingSnapshots(limit: nil, fromDate: Date().addingTimeInterval(-24 * 3600), forSensor: nil,
                                         ignoreRawData: true, ignoreCalculatedValue: false)
            .reversed().map { (date: $0.timeStamp, mgDl: $0.finalValue) }
        isLoaded = true
    }

    private func summary(_ bands: [GlucoseRangeBand]) -> String {
        func percent(_ wanted: Set<GlucoseRangeBand>) -> Int {
            Int((100 * Double(bands.filter { wanted.contains($0) }.count) / Double(max(bands.count, 1))).rounded())
        }
        var parts = [String(format: SettingsPageTexts.text("day.inRange", "%d%% in range"), percent([.inRange]))]
        let above = percent([.high, .urgentHigh]), below = percent([.low, .urgentLow])
        if above > 0 { parts.append(String(format: SettingsPageTexts.text("day.above", "%d%% above"), above)) }
        if below > 0 { parts.append(String(format: SettingsPageTexts.text("day.below", "%d%% below"), below)) }
        return parts.joined(separator: ", ")
    }

    private func draw(_ context: GraphicsContext, _ size: CGSize, bands: [GlucoseRangeBand], isMgDl: Bool) {
        let low = GlucoseLimit.low.value.mmolToMgdl(mgDl: isMgDl), high = GlucoseLimit.high.value.mmolToMgdl(mgDl: isMgDl)
        let bottom = min(readings.map { $0.mgDl }.min() ?? low, low) - 8
        let top = max(readings.map { $0.mgDl }.max() ?? high, high) + 8
        let start = Date().addingTimeInterval(-24 * 3600)
        func point(_ reading: (date: Date, mgDl: Double)) -> CGPoint {
            CGPoint(x: size.width * reading.date.timeIntervalSince(start) / (24 * 3600), y: size.height * (top - reading.mgDl) / (top - bottom))
        }
        func y(_ mgDl: Double) -> CGFloat { size.height * (top - mgDl) / (top - bottom) }
        let palette = GlucoseRangePalette.current()
        if high > low {
            context.fill(Path(CGRect(x: 0, y: y(high), width: size.width, height: y(low) - y(high))),
                         with: .color(palette.color(GlucoseRangeBand.inRange).opacity(0.14)))
        }
        for index in readings.indices.dropFirst() {
            // A gap stays a gap.
            guard readings[index].date.timeIntervalSince(readings[index - 1].date) < 16 * 60 else { continue }
            var line = Path()
            line.move(to: point(readings[index - 1]))
            line.addLine(to: point(readings[index]))
            context.stroke(line, with: .color(palette.color(bands[index])), style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
        }
    }
}

/// How much of a dose and of a meal is left, hour by hour, in the models the app counts IOB and COB with.
struct TherapyCurvesView: View {
    let showsInsulin: Bool
    let showsCarbs: Bool
    /// Passed in, so that SwiftUI sees that a choice below the curves has changed them.
    let values: Values

    struct Values: Equatable {
        let usesExperimentalInsulin: Bool
        let bolusInsulin: InsulinProfile
        let bodyWeightKg: Double?
        let peakMinutes: Double
        let durationMinutes: Double
        let carbMinutes: Double

        static func current(defaults: UserDefaults = .standard) -> Values {
            let settings = TherapyModelSettings(defaults: defaults)
            return Values(usesExperimentalInsulin: defaults.experimentalInsulinsEnabled, bolusInsulin: defaults.experimentalBolusInsulin,
                          bodyWeightKg: defaults.experimentalBodyWeightKg, peakMinutes: settings.insulinPeak, durationMinutes: settings.insulinDuration,
                          carbMinutes: settings.carbDuration)
        }
    }

    private struct Sample: Identifiable {
        let hour: Double
        let percent: Double
        var id: Double { hour }
    }

    private struct InsulinModel {
        let name: String
        let hours: Double
        let peakMinutes: Double?
        let remaining: (Double) -> Double
    }

    private var insulin: InsulinModel {
        if values.usesExperimentalInsulin {
            let profile = values.bolusInsulin
            let shape = InsulinActivityStack.shape(for: profile, units: 5, bodyWeightKg: values.bodyWeightKg)
            return InsulinModel(name: profile.shortName, hours: Double(shape.last?.minute ?? 0) / 60,
                                peakMinutes: shape.max { $0.activity < $1.activity }.map { Double($0.minute) },
                                remaining: { InsulinActivityStack.remaining(units: 100, shape: shape, minutes: $0) })
        }
        let peak = values.peakMinutes, duration = values.durationMinutes
        return InsulinModel(name: TherapyInsulinPreset.nearest(to: peak).rawValue, hours: duration / 60, peakMinutes: peak,
                            remaining: { TherapyCalculations.insulinRemaining(units: 100, minutes: $0, duration: duration, peak: peak) })
    }

    var body: some View {
        let model = insulin
        let carbMinutes = values.carbMinutes
        let hours = max(showsInsulin ? model.hours : 0, showsCarbs ? (carbMinutes + TherapyModelSettings.carbDelay) / 60 : 0, 1)
        let insulinSamples = showsInsulin ? samples(hours: hours, model.remaining) : []
        let carbSamples = showsCarbs
            ? samples(hours: hours) { TherapyCalculations.carbsRemaining(grams: 100, minutes: $0, duration: carbMinutes) } : []
        VStack(alignment: .leading, spacing: 10) {
            Text(SettingsPageTexts.text("therapy.curves", "How long they act"))
                .font(.headline)
            Chart {
                ForEach(insulinSamples) { sample in
                    AreaMark(x: .value("h", sample.hour), y: .value("%", sample.percent))
                        .foregroundStyle(ConstantsAppColors.insulinOnBoard.opacity(0.14))
                }
                ForEach(insulinSamples) { sample in
                    LineMark(x: .value("h", sample.hour), y: .value("%", sample.percent), series: .value("line", "insulin"))
                        .foregroundStyle(ConstantsAppColors.insulinOnBoard)
                }
                ForEach(carbSamples) { sample in
                    LineMark(x: .value("h", sample.hour), y: .value("%", sample.percent), series: .value("line", "carbs"))
                        .foregroundStyle(ConstantsAppColors.carbsOnBoard)
                }
            }
            .chartYAxis(.hidden)
            .chartXScale(domain: 0 ... hours)
            .chartXAxis {
                AxisMarks(values: .stride(by: hours > 6 ? 2 : 1)) { _ in
                    AxisGridLine()
                    AxisValueLabel()
                }
            }
            .frame(height: 130)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                if showsInsulin {
                    legend(ConstantsAppColors.insulinOnBoard,
                           String(format: SettingsPageTexts.text("therapy.insulinLegend", "%1$@ acts for %2$@ h"), model.name, hourText(model.hours))
                               + (model.peakMinutes.map { ", " + String(format: SettingsPageTexts.text("therapy.peak", "strongest after about %d min"), Int($0)) } ?? ""))
                }
                if showsCarbs {
                    legend(ConstantsAppColors.carbsOnBoard,
                           String(format: SettingsPageTexts.text("therapy.carbLegend", "Food is absorbed in %@ h"), hourText(carbMinutes / 60)))
                }
            }
        }
        .padding(.vertical, 6)
    }

    private func hourText(_ hours: Double) -> String {
        hours.formatted(.number.precision(.fractionLength(0 ... 1)))
    }

    private func samples(hours: Double, _ remaining: (Double) -> Double) -> [Sample] {
        let count = 80
        return (0 ... count).map { step in
            let hour = hours * Double(step) / Double(count)
            return Sample(hour: hour, percent: remaining(hour * 60))
        }
    }

    private func legend(_ color: Color, _ text: String) -> some View {
        HStack(spacing: 8) {
            Capsule()
                .fill(color)
                .frame(width: 16, height: 3)
                .accessibilityHidden(true)
            Text(text)
                .font(.subheadline)
                .foregroundStyle(ConstantsAppColors.secondaryText)
        }
    }
}
