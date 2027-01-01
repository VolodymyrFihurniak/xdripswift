//
//  RootHomeStatisticsView.swift
//  xdrip
//
//  Created by Paul Plant on 22/7/26.
//  Copyright © 2026 Johan Degraeve. All rights reserved.
//

import SwiftUI

private struct RootHomeStatisticsTextScaleKey: EnvironmentKey {
    static let defaultValue: CGFloat = 1
}

private struct RootHomeStatisticsMetricSpacingKey: EnvironmentKey {
    static let defaultValue: CGFloat = 10
}

private extension EnvironmentValues {
    var rootHomeStatisticsTextScale: CGFloat {
        get { self[RootHomeStatisticsTextScaleKey.self] }
        set { self[RootHomeStatisticsTextScaleKey.self] = newValue }
    }

    var rootHomeStatisticsMetricSpacing: CGFloat {
        get { self[RootHomeStatisticsMetricSpacingKey.self] }
        set { self[RootHomeStatisticsMetricSpacingKey.self] = newValue }
    }
}

/// Statistics values and time-in-range pie chart for the selected period.
struct RootHomeStatisticsView: View {
    let state: RootHomeStatisticsState
    let statisticsDays: Int
    let statisticsDaysChanged: (Int) -> Void
    let action: () -> Void
    var textScale: CGFloat = 1
    var metricSpacing: CGFloat = 10
    var pieSpacing: CGFloat = 6

    private enum Layout {
        static let rowHeight: CGFloat = 80
        static let verticalPadding: CGFloat = 5
        static let pieSize: CGFloat = 48
    }

    var body: some View {
        HStack(spacing: 0) {
            RootHomeStatisticsColumn(top: state.low, bottom: state.average, limitText: state.lowLimitText)
            RootHomeStatisticsColumn(top: state.inRange, bottom: state.gmi, limitText: "")
            RootHomeStatisticsColumn(top: state.high, bottom: state.cv, limitText: state.highLimitText)

            VStack(spacing: pieSpacing) {
                ZStack {
                    RootHomePieChartView(
                        low: state.lowPercentage,
                        inRange: state.inRangePercentage,
                        high: state.highPercentage,
                        easterEgg: state.easterEgg
                    )

                    if state.showsActivityIndicator {
                        ProgressView()
                            .tint(ConstantsAppColors.primaryText)
                    }
                }
                .frame(height: Layout.pieSize)

                // The menu Picker ignores the requested label font, so provide its label directly.
                Menu {
                    Picker(
                        Texts_SettingsView.labelDaysToUseStatisticsTitle,
                        selection: Binding(
                            get: { statisticsDays },
                            set: statisticsDaysChanged
                        )
                    ) {
                        ForEach(RootHomeStatisticsPeriod.options, id: \.self) { days in
                            Text(RootHomeStatisticsPeriod.title(for: days))
                                .tag(days)
                        }
                    }
                } label: {
                    HStack(spacing: 2) {
                        Text(RootHomeStatisticsPeriod.title(for: statisticsDays))
                        Image(systemName: "chevron.up.chevron.down")
                    }
                    .font(.system(size: 13 * textScale))
                    .foregroundStyle(ConstantsAppColors.primaryText)
                }
                .fixedSize(horizontal: true, vertical: false)
                .accessibilityLabel(Texts_SettingsView.labelDaysToUseStatisticsTitle)
            }
            .frame(maxWidth: .infinity)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, Layout.verticalPadding)
        .frame(height: Self.preferredHeight(for: textScale, metricSpacing: metricSpacing))
        .contentShape(Rectangle())
        .onTapGesture(count: 2, perform: action)
        .transaction { transaction in
            // Calculation updates replace statistic values immediately. Threshold colors animate separately.
            transaction.animation = nil
        }
        .environment(\.rootHomeStatisticsTextScale, textScale)
        .environment(\.rootHomeStatisticsMetricSpacing, metricSpacing)
    }

    static func preferredHeight(for textScale: CGFloat, metricSpacing: CGFloat = 10) -> CGFloat {
        (Layout.rowHeight * textScale) + max(metricSpacing - 10, 0)
    }
}

/// Vertical group of statistics with matching column alignment.
struct RootHomeStatisticsColumn: View {
    @Environment(\.rootHomeStatisticsMetricSpacing) private var metricSpacing

    let top: RootHomeMetricState
    let bottom: RootHomeMetricState
    let limitText: String

    var body: some View {
        VStack(spacing: metricSpacing) {
            RootHomeStatisticsMetricView(metric: top, limitText: limitText)
            RootHomeStatisticsMetricView(metric: bottom)
        }
        .frame(maxWidth: .infinity)
    }
}

/// One statistics title, optional limit and calculated value.
struct RootHomeStatisticsMetricView: View {
    @Environment(\.rootHomeStatisticsTextScale) private var textScale

    let metric: RootHomeMetricState
    var limitText = ""

    var body: some View {
        VStack(spacing: 2) {
            HStack(spacing: 2) {
                Text(metric.title)
                    .font(.system(size: 12 * textScale, weight: .bold))
                    .foregroundStyle(ConstantsAppColors.primaryText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.65)

                if !limitText.isEmpty {
                    Text(limitText)
                        .font(.system(size: 12 * textScale))
                        .foregroundStyle(ConstantsAppColors.secondaryText)
                        .lineLimit(1)
                        .minimumScaleFactor(0.65)
                }
            }
            .frame(maxWidth: .infinity, alignment: .center)

            Text(metric.value)
                .font(.system(size: 12 * textScale))
                .foregroundStyle(metric.valueColor)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.65)
                .frame(maxWidth: .infinity, alignment: .center)
        }
    }
}

/// Time-in-range pie chart drawn from low, in-range and high percentages.
struct RootHomePieChartView: View {
    let low: Double
    let inRange: Double
    let high: Double
    var easterEgg: RootHomeStatisticsEasterEgg?

    var body: some View {
        ZStack {
            if let easterEgg {
                // leave a 16pt inner radius for the emoji, matching the original easter egg
                Circle()
                    .strokeBorder(ConstantsAppColors.statisticsInRange, lineWidth: 10)
                Text(easterEgg.rawValue)
                    .font(.system(size: 26))
                    .accessibilityHidden(true)
                    .allowsHitTesting(false)
            } else if total > 0 {
                RootHomePieSlice(startAngle: .degrees(referenceAngle), endAngle: .degrees(referenceAngle + inRangeAngle))
                    .fill(ConstantsAppColors.statisticsInRange)

                RootHomePieSlice(startAngle: .degrees(referenceAngle + inRangeAngle), endAngle: .degrees(referenceAngle + inRangeAngle + lowAngle))
                    .fill(ConstantsAppColors.statisticsLow)

                RootHomePieSlice(startAngle: .degrees(referenceAngle + inRangeAngle + lowAngle), endAngle: .degrees(referenceAngle + 360))
                    .fill(ConstantsAppColors.statisticsHigh)
            } else {
                Circle()
                    .fill(ConstantsAppColors.homePanelBackground)
            }
        }
        .frame(width: 52, height: 52)
    }

    private var total: Double {
        low + inRange + high
    }

    private var inRangeAngle: Double {
        360 * inRange / total
    }

    private var lowAngle: Double {
        360 * low / total
    }

    private var referenceAngle: Double {
        90 - (inRangeAngle / 2)
    }
}

/// One percentage slice in the Home time-in-range pie chart.
struct RootHomePieSlice: Shape {
    let startAngle: Angle
    let endAngle: Angle

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let radius = min(rect.width, rect.height) / 2

        path.move(to: center)
        path.addArc(center: center, radius: radius, startAngle: startAngle, endAngle: endAngle, clockwise: false)
        path.closeSubpath()

        return path
    }
}

// MARK: - Phone card

/// The phone's statistics card: the period, a bar of the time below, in and above range, and five numbers. GMI shows
/// only when there is enough data for it. The iPad keeps `RootHomeStatisticsView`.
struct RootHomeStatisticsCard: View {
    let state: RootHomeStatisticsState
    let statisticsDays: Int
    let statisticsDaysChanged: (Int) -> Void
    let action: () -> Void

    var body: some View {
        VStack(spacing: 10) {
            header
            RootHomeRangeBar(low: state.lowPercentage, inRange: state.inRangePercentage, high: state.highPercentage)
            metrics
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(ConstantsAppColors.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .contentShape(Rectangle())
        .onTapGesture(count: 2, perform: action)
        .transaction { transaction in
            // New numbers replace the old ones at once, as in the iPad's view.
            transaction.animation = nil
        }
    }

    private var header: some View {
        HStack(spacing: 6) {
            periodMenu
            if state.showsActivityIndicator {
                ProgressView()
                    .controlSize(.mini)
            } else if let easterEgg = state.easterEgg {
                Text(easterEgg.rawValue)
                    .font(.system(size: 14))
                    .accessibilityHidden(true)
            }
            Spacer(minLength: 8)
            note
        }
        .lineLimit(1)
        .minimumScaleFactor(0.75)
        .frame(height: 18)
    }

    private var periodMenu: some View {
        Menu {
            Picker(Texts_SettingsView.labelDaysToUseStatisticsTitle,
                   selection: Binding(get: { statisticsDays }, set: statisticsDaysChanged)) {
                ForEach(RootHomeStatisticsPeriod.options, id: \.self) { days in
                    Text(RootHomeStatisticsPeriod.title(for: days))
                        .tag(days)
                }
            }
        } label: {
            HStack(spacing: 5) {
                Text(RootHomeStatisticsPeriod.title(for: statisticsDays))
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(ConstantsAppColors.primaryText)
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(ConstantsAppColors.secondaryText)
            }
            .contentShape(Rectangle())
        }
        .accessibilityLabel(Texts_SettingsView.labelDaysToUseStatisticsTitle)
        .accessibilityValue(RootHomeStatisticsPeriod.title(for: statisticsDays))
    }

    /// Too little data is said first. Otherwise the limits behind the percentages, and GMI where it means something.
    @ViewBuilder private var note: some View {
        if let littleDataText = state.littleDataText {
            Text(littleDataText)
                .font(.system(size: 12))
                .foregroundStyle(ConstantsAppColors.caution)
        } else if state.hasData {
            Text(state.showsGMI ? state.gmi.title + " " + state.gmi.value + " · " + state.limitsText : state.limitsText)
                .font(.system(size: 12))
                .foregroundStyle(ConstantsAppColors.secondaryText)
                .monospacedDigit()
        }
    }

    private var metrics: some View {
        HStack(alignment: .top, spacing: 4) {
            metric(state.inRange, caption: inRangeCaption)
            metric(state.high, caption: Texts_HomeView.captionHigh)
            metric(state.low, caption: Texts_HomeView.captionLow)
            metric(state.average, caption: Texts_HomeView.captionAverage, dropsUnit: true)
            metric(state.cv, caption: Texts_HomeView.captionVariation)
        }
    }

    /// A double tap cycles the range type; the tight and the own range are named so that they are not mistaken for it.
    private var inRangeCaption: String {
        state.inRange.title == TimeInRangeType.standardRange.title ? Texts_HomeView.captionInRange : state.inRange.title
    }

    private func metric(_ metric: RootHomeMetricState, caption: String, dropsUnit: Bool = false) -> some View {
        let number = dropsUnit ? String(metric.value.prefix { $0 != " " }) : metric.value
        // A share of nothing stays in the plain colour.
        let isZero = number == "0%"
        return VStack(alignment: .leading, spacing: 2) {
            Text(state.hasData ? number : "-")
                .font(.system(size: 16.5, weight: .semibold))
                .foregroundStyle(state.hasData && !isZero ? metric.valueColor : ConstantsAppColors.primaryText)
                .monospacedDigit()
            Text(caption)
                .font(.system(size: 11))
                .foregroundStyle(ConstantsAppColors.secondaryText)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.65)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// The time below, in and above range as one bar of up to three parts.
struct RootHomeRangeBar: View {
    let low: Double
    let inRange: Double
    let high: Double

    static let height: CGFloat = 12
    static let gap: CGFloat = 4
    /// A share too small to see still gets this much of the bar.
    static let minimumPart: CGFloat = 5

    var body: some View {
        GeometryReader { geometry in
            let widths = Self.widths(shares: [low, inRange, high], total: geometry.size.width)
            HStack(spacing: Self.gap) {
                part(widths[0], ConstantsAppColors.statisticsLow)
                part(widths[1], ConstantsAppColors.statisticsInRange)
                part(widths[2], ConstantsAppColors.statisticsHigh)
            }
        }
        .frame(height: Self.height)
        .background {
            if low + inRange + high <= 0 {
                Capsule().fill(ConstantsAppColors.secondCard)
            }
        }
        .accessibilityHidden(true)
    }

    @ViewBuilder private func part(_ width: CGFloat, _ color: Color) -> some View {
        if width > 0 {
            Capsule()
                .fill(color)
                .frame(width: width)
        }
    }

    /// The parts' widths, with the gaps between them taken off first. A part of zero is left out.
    static func widths(shares: [Double], total: CGFloat) -> [CGFloat] {
        let shown = shares.map { $0.isFinite && $0 > 0 ? $0 : 0 }
        let sum = shown.reduce(0, +)
        let count = shown.filter { $0 > 0 }.count
        let room = total - gap * CGFloat(max(count - 1, 0))
        guard sum > 0, room > 0 else { return shares.map { _ in 0 } }
        var widths = shown.map { $0 > 0 ? max(room * CGFloat($0 / sum), minimumPart) : 0 }
        // What the smallest parts were given comes off the largest.
        let excess = widths.reduce(0, +) - room
        if excess > 0, let largest = widths.indices.max(by: { widths[$0] < widths[$1] }) {
            widths[largest] = max(widths[largest] - excess, 0)
        }
        return widths
    }
}
