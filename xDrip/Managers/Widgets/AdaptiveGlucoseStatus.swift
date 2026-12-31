import Foundation

// The pure parts of the Adaptive Status widget (docs/adaptive-status-widget.md), shared by the app and the widget.

/// Visual status only; the projection never enters the CGM pipeline.
enum AdaptiveGlucoseStatus: Equatable {
    case veryLow, low, inRange, high, veryHigh
    /// In range, but the last two readings point past a limit within 15 minutes.
    case goingLow, goingHigh
    case stale, unavailable

    static func resolve(values: [Double], dates: [Date], urgentLow: Double, low: Double, high: Double, urgentHigh: Double, at date: Date, staleAfter: TimeInterval = 7 * 60) -> Self {
        guard urgentLow.isFinite, low.isFinite, high.isFinite, urgentHigh.isFinite,
              urgentLow <= low, low < high, high <= urgentHigh else { return .unavailable }
        guard let value = values.first, value.isFinite, value > 12,
              let readingDate = dates.first, readingDate <= date.addingTimeInterval(60) else { return .unavailable }
        guard date.timeIntervalSince(readingDate) < staleAfter else { return .stale }
        switch GlucoseRangeBand.of(value: value, urgentLow: urgentLow, low: low, high: high, urgentHigh: urgentHigh) {
        case .urgentLow: return .veryLow
        case .low: return .low
        case .high: return .high
        case .urgentHigh: return .veryHigh
        case .inRange: break
        }
        // A short linear look-ahead is only a visual trend hint, never a delivered CGM value.
        let predictionHorizon: TimeInterval = 15 * 60
        if values.count > 1, dates.count > 1, values[1].isFinite, values[1] > 12 {
            let interval = readingDate.timeIntervalSince(dates[1])
            if interval >= 60, interval <= 10 * 60 {
                let projected = value + (value - values[1]) * predictionHorizon / interval
                if projected <= low { return .goingLow }
                if projected >= high { return .goingHigh }
            }
        }
        return .inRange
    }

    /// The glucose band whose colour the status takes; nil for a stale or missing reading.
    var band: GlucoseRangeBand? {
        switch self {
        case .veryLow: return .urgentLow
        case .low, .goingLow: return .low
        case .inRange: return .inRange
        case .high, .goingHigh: return .high
        case .veryHigh: return .urgentHigh
        case .stale, .unavailable: return nil
        }
    }
}

/// The widget's graph in unit coordinates: x from 0 (three hours ago) to 1 (now), y from 0 (top) to 1.
struct AdaptiveChartModel: Equatable {
    struct Point: Equatable {
        var x: Double
        var y: Double
        var band: GlucoseRangeBand
    }

    static let window: TimeInterval = 3 * 60 * 60
    /// With fewer readings in the window the widget says that it is still collecting data.
    static let minimumPoints = 3
    /// Room left in mg/dL above and below what is drawn.
    private static let padding = 10.0

    /// Oldest first.
    var points: [Point]
    /// The target range, from the high limit down to the low limit.
    var rangeTop: Double
    var rangeBottom: Double

    init(values: [Double], dates: [Date], urgentLow: Double, low: Double, high: Double, urgentHigh: Double, at date: Date) {
        let start = date.addingTimeInterval(-Self.window)
        let readings = zip(values, dates)
            .filter { $0.0.isFinite && $0.0 > 12 && $0.1 >= start && $0.1 <= date.addingTimeInterval(60) }
            .sorted { $0.1 < $1.1 }
        // The target range always shows; the readings widen the scale when they go past it.
        let bottom = min(readings.map { $0.0 }.min() ?? low, low) - Self.padding
        let top = max(readings.map { $0.0 }.max() ?? high, high) + Self.padding
        func y(_ value: Double) -> Double { (top - value) / (top - bottom) }
        points = readings.map { reading in
            Point(x: min(1, reading.1.timeIntervalSince(start) / Self.window), y: y(reading.0),
                  band: .of(value: reading.0, urgentLow: urgentLow, low: low, high: high, urgentHigh: urgentHigh))
        }
        rangeTop = y(high)
        rangeBottom = y(low)
    }
}

/// The last 24 hours, for the widget's tiles. The app computes it.
struct AdaptiveDaySummary: Codable, Equatable {
    static let window: TimeInterval = 24 * 60 * 60

    /// Whole percent of readings inside the Statistics range, rounded as Home and Statistics round it.
    var inRangePercent: Int
    /// Whole mg/dL, so that a reading that barely moves the average does not republish the widget.
    var averageMgDl: Double
}

/// Insulin on board for the widget. The app sends no value of this type while it has no insulin data.
/// It carries no calculation dates, so a publication changes only when the rounded amount does.
struct AdaptiveActiveInsulin: Codable, Equatable {
    /// Rounded as it is shown; nil while the amount is not known.
    var units: Double?

    /// To 0.1 U below ten units and to whole units from ten, as the chart's cards show insulin.
    static func shown(_ units: Double) -> Double {
        units < 10 ? (units * 10).rounded() / 10 : units.rounded()
    }
}

extension AdaptiveActiveInsulin {
    /// Nil hides the tile.
    init?(_ metric: TherapyMetricState, at date: Date) {
        guard metric.isVisible(at: date) else { return nil }
        units = metric.value(at: date).map(Self.shown)
    }

    /// While the treatments are still being read, the last amount read stands in until it expires.
    static func latest(_ current: TherapyMetricState, previous: TherapyMetricState?) -> TherapyMetricState {
        current.source == .local && current.reason == .readFailed ? previous ?? current : current
    }
}
