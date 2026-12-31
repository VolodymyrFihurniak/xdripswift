import Foundation
import SwiftUI
import WidgetKit

/// The state in words, the glucose and trend, a three-hour graph and the last 24 hours, coloured by
/// the patient's limits (docs/adaptive-status-widget.md).
@available(iOSApplicationExtension 17.0, *)
struct AdaptiveStatusWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "adaptiveStatusWidget", provider: AdaptiveStatusProvider()) { entry in
            AdaptiveStatusView(entry: entry)
                .containerBackground(for: .widget) { Color(red: 0.11, green: 0.11, blue: 0.118) }
        }
        .configurationDisplayName("Adaptive Status")
        .description(Text(verbatim: AdaptiveStatusText.text(
            "adaptive_description", "Glucose, trend, a three-hour graph and the last day at a glance."
        )))
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular])
        .contentMarginsDisabled()
    }
}

private enum AdaptiveStatusText {
    static func text(_ key: String, _ fallback: String) -> String {
        NSLocalizedString(key, tableName: "Common", bundle: .main, value: fallback, comment: "Adaptive Status widget")
    }
}

private struct AdaptiveStatusProvider: TimelineProvider {
    func placeholder(in context: Context) -> XDripWidget.Entry { sampleEntry }

    func getSnapshot(in context: Context, completion: @escaping (XDripWidget.Entry) -> Void) {
        completion(context.isPreview ? sampleEntry : currentEntry())
    }

    /// Sample data, for the widget gallery only.
    private var sampleEntry: XDripWidget.Entry {
        var entry = XDripWidget.Entry.placeholder
        entry.widgetState.adaptiveDaySummary = AdaptiveDaySummary(inRangePercent: 82, averageMgDl: 128)
        entry.widgetState.adaptiveActiveInsulin = AdaptiveActiveInsulin(units: 1.2)
        return entry
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<XDripWidget.Entry>) -> Void) {
        let entry = currentEntry()
        // Explicit entries age the reading even when the main app stops delivering data.
        var dates = (0...20).map { entry.date.addingTimeInterval(Double($0) * 60) }
        if let readingDate = entry.widgetState.bgReadingDate {
            for interval in [ConstantsWidgetExtension.bgReadingDateStaleInMinutes, TherapyModelSettings.freshnessInterval, ConstantsWidgetExtension.bgReadingDateVeryStaleInMinutes] {
                let deadline = readingDate.addingTimeInterval(interval)
                if deadline > entry.date { dates.append(deadline) }
            }
        }
        let entries = Set(dates).sorted().map { XDripWidget.Entry(date: $0, widgetState: entry.widgetState) }
        completion(Timeline(entries: entries, policy: .after(entry.date.addingTimeInterval(20 * 60))))
    }

    private func currentEntry() -> XDripWidget.Entry {
        let empty = XDripWidget.Entry.WidgetState(followerPatientName: nil)
        guard let defaults = UserDefaults(suiteName: Bundle.main.appGroupSuiteName),
              let encodedData = defaults.data(forKey: WidgetSharedUserDefaultsModel.widgetDataKey(for: Bundle.main.mainAppBundleIdentifier)),
              let data = try? JSONDecoder().decode(WidgetSharedUserDefaultsModel.self, from: encodedData) else {
            // Never display sample data as a real glucose reading.
            return .init(date: .now, widgetState: empty)
        }
        var state = XDripWidget.Entry.WidgetState(
            bgReadingValues: data.bgReadingValues,
            bgReadingDates: data.bgReadingDatesAsDouble.map { Date(timeIntervalSince1970: $0) },
            isMgDl: data.isMgDl, slopeOrdinal: data.slopeOrdinal,
            deltaValueInUserUnit: data.deltaValueInUserUnit,
            urgentLowLimitInMgDl: data.urgentLowLimitInMgDl, lowLimitInMgDl: data.lowLimitInMgDl,
            highLimitInMgDl: data.highLimitInMgDl, urgentHighLimitInMgDl: data.urgentHighLimitInMgDl,
            followerPatientName: data.followerPatientName
        )
        state.adaptiveDaySummary = data.adaptiveDaySummary
        state.adaptiveActiveInsulin = data.adaptiveActiveInsulin
        return .init(date: .now, widgetState: state)
    }
}

private extension AdaptiveGlucoseStatus {

    var title: String {
        switch self {
        case .veryLow: return AdaptiveStatusText.text("adaptive_very_low", "Very low")
        case .low: return AdaptiveStatusText.text("adaptive_low", "Low")
        case .goingLow: return AdaptiveStatusText.text("adaptive_going_low", "Going low")
        case .inRange: return AdaptiveStatusText.text("adaptive_in_range", "In range")
        case .goingHigh: return AdaptiveStatusText.text("adaptive_going_high", "Going high")
        case .high: return AdaptiveStatusText.text("adaptive_high", "High")
        case .veryHigh: return AdaptiveStatusText.text("adaptive_very_high", "Very high")
        case .stale: return AdaptiveStatusText.text("adaptive_stale", "Stale reading")
        case .unavailable: return AdaptiveStatusText.text("adaptive_unavailable", "No data")
        }
    }

    /// The word and the symbol carry the state where the system draws the widget in one colour.
    var symbolName: String {
        switch self {
        case .veryLow, .veryHigh: return "exclamationmark.triangle.fill"
        case .low: return "arrow.down.circle.fill"
        case .goingLow: return "arrow.down.right.circle.fill"
        case .inRange: return "checkmark.circle.fill"
        case .goingHigh: return "arrow.up.right.circle.fill"
        case .high: return "arrow.up.circle.fill"
        case .stale: return "clock.badge.exclamationmark"
        case .unavailable: return "questionmark.circle"
        }
    }
}

@available(iOSApplicationExtension 17.0, *)
private struct AdaptiveStatusView: View {
    var entry: XDripWidget.Entry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        Group {
            switch family {
            case .accessoryRectangular: lockScreen
            case .systemSmall: small.environment(\.colorScheme, .dark)
            default: medium.environment(\.colorScheme, .dark)
            }
        }
        .privacySensitive()
    }

    // MARK: - Layouts

    private var medium: some View {
        VStack(alignment: .leading, spacing: 4) {
            header
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 0) {
                    reading(size: 42)
                    delta
                }
                .layoutPriority(1)
                graph
            }
            .frame(maxHeight: .infinity)
            HStack(spacing: 6) {
                inRangeTile
                averageTile
                insulinTile
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }

    private var small: some View {
        VStack(alignment: .leading, spacing: 3) {
            title(size: 13)
            reading(size: 42)
            Spacer(minLength: 0)
            HStack(spacing: 5) {
                inRangeTile
                averageTile
            }
            age(size: 11)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }

    private var lockScreen: some View {
        VStack(alignment: .leading, spacing: 1) {
            title(size: 12)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(readingText)
                    .font(.system(size: 26, weight: .semibold, design: .rounded)).monospacedDigit()
                Text(entry.widgetState.bgUnitString).font(.system(size: 10))
                Spacer(minLength: 0)
                Text(trendArrow).font(.system(size: 22, weight: .medium)).widgetAccentable()
            }
            .lineLimit(1).minimumScaleFactor(0.6)
            age(size: 10)
        }
        .padding(.horizontal, 2)
    }

    // MARK: - Parts

    /// The state on the left, the age of the reading on the right. A relative date takes all the width
    /// it is offered, so the state is measured first.
    private var header: some View {
        HStack(spacing: 6) {
            title(size: 13)
                .layoutPriority(1)
            age(size: 12)
                .multilineTextAlignment(.trailing)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
    }

    private func title(size: CGFloat) -> some View {
        HStack(spacing: 5) {
            Image(systemName: status.symbolName).widgetAccentable()
            Text(status.title).lineLimit(1).minimumScaleFactor(0.7)
        }
        .font(.system(size: size, weight: .semibold))
        .foregroundStyle(statusColor)
    }

    @ViewBuilder private func age(size: CGFloat) -> some View {
        if let date = entry.widgetState.bgReadingDate, status != .unavailable {
            let ago = AdaptiveStatusText.text("adaptive_ago", "ago")
            Text("\(date, style: .relative) \(ago)")
                .font(.system(size: size)).monospacedDigit()
                .foregroundStyle(.secondary)
                .lineLimit(1).minimumScaleFactor(0.8)
        }
    }

    private func reading(size: CGFloat) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(readingText)
                .font(.system(size: size, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(isStale ? Color.gray : Color.primary)
            Text(trendArrow)
                .font(.system(size: size * 0.65, weight: .semibold))
                .foregroundStyle(statusColor)
                .widgetAccentable()
        }
        .lineLimit(1)
        .minimumScaleFactor(0.6)
    }

    @ViewBuilder private var delta: some View {
        if !isStale && !isCollecting && status != .unavailable {
            Text("\(entry.widgetState.deltaChangeStringInUserChosenUnit(at: entry.date)) \(entry.widgetState.bgUnitString)")
                .font(.system(size: 12)).monospacedDigit()
                .foregroundStyle(.secondary)
                .lineLimit(1).minimumScaleFactor(0.8)
        }
    }

    @ViewBuilder private var graph: some View {
        if isCollecting {
            Text(AdaptiveStatusText.text("adaptive_collecting", "Collecting data. The arrow and graph appear after a few readings."))
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        } else {
            AdaptiveStatusGraph(model: chart, palette: palette, isStale: isStale)
                .frame(maxWidth: .infinity, maxHeight: 62)
                .accessibilityHidden(true)
        }
    }

    private var inRangeTile: some View {
        tile(summary.map { "\($0.inRangePercent)%" } ?? "—",
             AdaptiveStatusText.text("adaptive_tile_in_range", "in range"))
    }

    private var averageTile: some View {
        tile(summary.map { $0.averageMgDl.mgDlToMmolAndToString(mgDl: entry.widgetState.isMgDl) } ?? "—",
             AdaptiveStatusText.text("adaptive_tile_average", "average"))
    }

    /// Hidden while the app has no insulin data.
    @ViewBuilder private var insulinTile: some View {
        if let insulin = entry.widgetState.adaptiveActiveInsulin {
            tile(insulinText(insulin), AdaptiveStatusText.text("adaptive_tile_active", "active"))
        }
    }

    private func tile(_ value: String, _ label: String) -> some View {
        VStack(spacing: 1) {
            Text(value).font(.system(size: 14, weight: .semibold)).monospacedDigit()
            Text(label).font(.system(size: 11)).foregroundStyle(.secondary)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 3)
        .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 10))
        .accessibilityElement(children: .combine)
    }

    // MARK: - Values

    private var status: AdaptiveGlucoseStatus {
        let state = entry.widgetState
        return .resolve(values: state.bgReadingValues ?? [], dates: state.bgReadingDates ?? [], urgentLow: state.urgentLowLimitInMgDl, low: state.lowLimitInMgDl, high: state.highLimitInMgDl, urgentHigh: state.urgentHighLimitInMgDl, at: entry.date)
    }

    private var chart: AdaptiveChartModel {
        let state = entry.widgetState
        return AdaptiveChartModel(values: state.bgReadingValues ?? [], dates: state.bgReadingDates ?? [], urgentLow: state.urgentLowLimitInMgDl, low: state.lowLimitInMgDl, high: state.highLimitInMgDl, urgentHigh: state.urgentHighLimitInMgDl, at: entry.date)
    }

    /// Time since the latest reading at this entry; nil without one.
    private var readingAge: TimeInterval? {
        entry.widgetState.bgReadingDate.map { entry.date.timeIntervalSince($0) }
    }

    private var isStale: Bool {
        readingAge.map { $0 >= ConstantsWidgetExtension.bgReadingDateStaleInMinutes } ?? true
    }

    private var isVeryStale: Bool {
        readingAge.map { $0 >= ConstantsWidgetExtension.bgReadingDateVeryStaleInMinutes } ?? true
    }

    /// Too few readings for a graph: a new start, or nothing at all yet. An old trace stays, in grey.
    private var isCollecting: Bool {
        (entry.widgetState.bgReadingDate == nil || !isStale) && chart.points.count < AdaptiveChartModel.minimumPoints
    }

    private var palette: GlucoseRangePalette { GlucoseRangePalette.current() }

    private var statusColor: Color {
        status.band.map { palette.color($0) } ?? .gray
    }

    private var readingText: String {
        guard status != .unavailable, !isVeryStale, let value = entry.widgetState.bgValueInMgDl else { return "—" }
        if value >= 400 { return Texts_Common.HIGH }
        if value < 40 { return Texts_Common.LOW }
        return value.mgDlToMmolAndToString(mgDl: entry.widgetState.isMgDl)
    }

    /// The arrow waits for a current reading and enough readings to mean something.
    private var trendArrow: String {
        isStale || isCollecting || status == .unavailable ? "" : entry.widgetState.trendArrow(at: entry.date)
    }

    private var summary: AdaptiveDaySummary? {
        isVeryStale ? nil : entry.widgetState.adaptiveDaySummary
    }

    /// Insulin on board is shown only while as fresh as the app itself would show it.
    private func insulinText(_ insulin: AdaptiveActiveInsulin) -> String {
        guard let units = insulin.units, let readingAge, readingAge < TherapyModelSettings.freshnessInterval else { return "—" }
        // Written as the chart's insulin cards write it: one decimal below ten units.
        return units.formatted(.number.precision(.fractionLength(units < 10 ? 1 : 0))) + " " + AdaptiveStatusText.text("adaptive_insulin_unit", "U")
    }
}

/// Dots for the last three hours over a band for the target range. In range the dots are white,
/// outside it they take the colour of their band.
private struct AdaptiveStatusGraph: View {
    static let inset: CGFloat = 7

    var model: AdaptiveChartModel
    var palette: GlucoseRangePalette
    var isStale: Bool

    var body: some View {
        ZStack {
            AdaptiveRangeShape(top: model.rangeTop, bottom: model.rangeBottom)
                .fill((isStale ? Color.gray : palette.color(.inRange)).opacity(0.18))
            ForEach(GlucoseRangeBand.allCases) { band in
                AdaptiveDotsShape(points: model.points.dropLast().filter { $0.band == band }, radius: 2)
                    .fill(color(band))
            }
            if let last = model.points.last {
                AdaptiveDotsShape(points: [last], radius: Self.inset).fill(color(last.band).opacity(0.3))
                AdaptiveDotsShape(points: [last], radius: 3.5).fill(color(last.band))
            }
        }
        .widgetAccentable()
    }

    private func color(_ band: GlucoseRangeBand) -> Color {
        if isStale { return .gray }
        return band == .inRange ? .white : palette.color(band)
    }
}

/// Dots at unit positions, inset so that the last one's halo is not cut off.
private struct AdaptiveDotsShape: Shape {
    var points: [AdaptiveChartModel.Point]
    var radius: CGFloat

    func path(in rect: CGRect) -> Path {
        let area = rect.insetBy(dx: AdaptiveStatusGraph.inset, dy: AdaptiveStatusGraph.inset)
        return Path { path in
            for point in points {
                let center = CGPoint(x: area.minX + area.width * point.x, y: area.minY + area.height * point.y)
                path.addEllipse(in: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
            }
        }
    }
}

private struct AdaptiveRangeShape: Shape {
    var top: Double
    var bottom: Double

    func path(in rect: CGRect) -> Path {
        let area = rect.insetBy(dx: 0, dy: AdaptiveStatusGraph.inset)
        return Path(roundedRect: CGRect(x: rect.minX, y: area.minY + area.height * top, width: rect.width, height: area.height * (bottom - top)), cornerRadius: 3)
    }
}

@available(iOSApplicationExtension 17.0, *)
private struct AdaptiveStatusPreviews: PreviewProvider {
    static var previews: some View {
        ForEach([110.0, 185.0, 55.0], id: \.self) { value in
            AdaptiveStatusView(entry: sample(value))
                .previewContext(WidgetPreviewContext(family: .systemMedium))
        }
    }

    private static func sample(_ value: Double) -> XDripWidget.Entry {
        var state = XDripWidget.Entry.WidgetState(
            bgReadingValues: (0..<36).map { value - Double($0 % 12) * 3 },
            bgReadingDates: (0..<36).map { Date.now.addingTimeInterval(-300 * Double($0)) },
            isMgDl: false, slopeOrdinal: 4, deltaValueInUserUnit: 0.3, followerPatientName: nil
        )
        state.adaptiveDaySummary = AdaptiveDaySummary(inRangePercent: 82, averageMgDl: 128)
        state.adaptiveActiveInsulin = AdaptiveActiveInsulin(units: 1.2)
        return .init(date: .now, widgetState: state)
    }
}
