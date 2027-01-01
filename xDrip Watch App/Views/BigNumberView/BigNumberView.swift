//
//  BigNumberView.swift
//  xDrip Watch App
//
//  Created by Paul Plant on 21/7/24.
//  Copyright © 2024 Johan Degraeve. All rights reserved.
//

import SwiftUI

/// The value as large as the screen allows with the arrow beside it, the change, the age and the last hour.
struct BigNumberView: View {
    @EnvironmentObject var watchState: WatchStateModel

    private let isSmallScreen = ConstantsAppleWatch.isSmallScreen()
    @State private var textScale = 1.0

    var body: some View {
        // The age and the gray of an old value must go on while nothing arrives.
        TimelineView(.periodic(from: .now, by: 15)) { timeline in
            VStack(alignment: .leading, spacing: 0) {
                value(now: timeline.date)
                change
                age
                WatchLastHourChart(parts: WatchBigNumber.lastHour(dates: watchState.bgReadingDates, values: watchState.bgReadingValues, now: timeline.date),
                                   low: watchState.lowLimitInMgDl, high: watchState.highLimitInMgDl, now: timeline.date)
                    .frame(maxWidth: .infinity, minHeight: 24)
                    .padding(.top, 6)
                Text(Texts_WatchApp.watchLastHour)
                    .font(.system(size: isSmallScreen ? 10 : 12))
                    .foregroundStyle(.colorSecondary)
                    .frame(maxWidth: .infinity)
            }
            .padding(.horizontal, 6)
        }
        .onChange(of: watchState.bgValueStringInUserChosenUnit()) { _, _ in animateText() }
        .onChange(of: watchState.updateBigNumberViewDate) { _, _ in animateText() }
    }

    private func value(now: Date) -> some View {
        HStack(alignment: .center, spacing: 8) {
            Text(watchState.bgValueStringInUserChosenUnit())
                .font(.system(size: isSmallScreen ? 78 : 96, weight: .semibold, design: .rounded))
                // Dashes stand in for a value after 20 minutes, and there is nothing to cross out.
                .strikethrough(watchState.minutesWithoutReading(at: now).map { $0 < 20 } ?? false)
                .minimumScaleFactor(0.4)
                .layoutPriority(1)
            Text(watchState.trendArrow())
                .font(.system(size: isSmallScreen ? 34 : 42, weight: .bold))
                .minimumScaleFactor(0.5)
            Spacer(minLength: 0)
        }
        .lineLimit(1)
        .foregroundStyle(watchState.bgTextColor())
        .scaleEffect(textScale, anchor: .leading)
        .animation(.easeOut(duration: 0.3), value: textScale)
        .frame(height: isSmallScreen ? 74 : 92)
        .contentShape(Rectangle())
        .onTapGesture(count: 2) {
            watchState.updateBigNumberViewDate = Date()
            watchState.requestWatchStateUpdate()
        }
    }

    private var change: some View {
        let change = watchState.deltaChangeStringInUserChosenUnit() + " " + watchState.bgUnitString()
        let period = WatchBigNumber.changePeriod(dates: watchState.bgReadingDates, values: watchState.bgReadingValues,
                                                 changeInUserUnit: watchState.deltaValueInUserUnit, isMgDl: watchState.isMgDl)
        // An old reading has no change, only a dash in its place.
        let isCurrent = watchState.bgReadingDate().map { $0 > Date().addingTimeInterval(-60 * 20) } ?? false
        return Text(period.flatMap { isCurrent ? String(format: Texts_WatchApp.watchChangeFormat, change, $0) : nil } ?? change)
            .font(.system(size: isSmallScreen ? 16 : 19, weight: .medium))
            .lineLimit(1)
            .minimumScaleFactor(0.6)
    }

    private var age: some View {
        HStack(spacing: 4) {
            MainViewRequestDot()
            Text(ageText)
                .foregroundStyle(watchState.lastUpdatedTimeColor())
            DirectWatchCollectionIcon(collector: watchState.directWatchCollector, symbolSize: isSmallScreen ? 14 : 16)
        }
        .font(.system(size: isSmallScreen ? 15 : 17))
        .lineLimit(1)
        .minimumScaleFactor(0.7)
    }

    private var ageText: String {
        guard let date = watchState.bgReadingDate(), Date().timeIntervalSince(date) < 60 else { return watchState.lastUpdatedMinsAgoString() }
        return Texts_HomeView.justNow
    }

    private func animateText() {
        textScale = 1.1
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            textScale = 1
        }
    }
}

/// The line of the last hour over the target range.
private struct WatchLastHourChart: View {
    let parts: [[WatchBigNumber.Point]]
    let low: Double
    let high: Double
    let now: Date

    var body: some View {
        GeometryReader { geometry in
            let values = parts.flatMap { $0 }.map(\.value)
            // Half the range above and below, so that the band keeps its place while glucose is inside it.
            let margin = max((high - low) / 4, 10)
            let bottom = min(values.min() ?? low, low) - margin
            let top = max(values.max() ?? high, high) + margin
            let y: (Double) -> CGFloat = { (top - $0) / (top - bottom) * geometry.size.height }
            let x: (Date) -> CGFloat = { min(max(1 + $0.timeIntervalSince(now) / WatchBigNumber.hour, 0), 1) * geometry.size.width }

            RoundedRectangle(cornerRadius: 3)
                .fill(Color.green.opacity(0.22))
                .frame(height: max(y(low) - y(high), 0))
                .offset(y: y(high))

            Path { path in
                for part in parts {
                    guard let first = part.first else { continue }
                    path.move(to: CGPoint(x: x(first.date), y: y(first.value)))
                    for point in part.dropFirst() { path.addLine(to: CGPoint(x: x(point.date), y: y(point.value))) }
                    // A round cap makes a dot of a reading without neighbors.
                    if part.count == 1 { path.addLine(to: CGPoint(x: x(first.date), y: y(first.value))) }
                }
            }
            .stroke(Color.white, style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
        }
        .accessibilityHidden(true)
    }
}

struct BigNumberView_Previews: PreviewProvider {
    static func bgDateArray() -> [Date] {
        let endDate = Date()
        let startDate = endDate.addingTimeInterval(-3600 * 12)
        var currentDate = startDate
        
        var dateArray: [Date] = []
        
        while currentDate < endDate {
            dateArray.append(currentDate)
            currentDate = currentDate.addingTimeInterval(60 * 5)
        }
        
        return dateArray
    }
    
    static func bgValueArray() -> [Double] {
        var bgValueArray:[Double] = Array(repeating: 0, count: 144)
        var currentValue: Double = 120
        var increaseValues: Bool = true
        
        for index in bgValueArray.indices {
            let randomValue = Double(Int.random(in: -10..<30))
            
            if currentValue < 70 {
                increaseValues = true
                bgValueArray[index] = currentValue + abs(randomValue)
            } else if currentValue > 180 {
                increaseValues = false
                bgValueArray[index] = currentValue - abs(randomValue)
            } else {
                bgValueArray[index] = currentValue + (increaseValues ? randomValue : -randomValue)
            }
            currentValue = bgValueArray[index]
        }
        return bgValueArray
    }
    
    static var previews: some View {
        let watchState = WatchStateModel()
        
        watchState.bgReadingValues = bgValueArray()
        watchState.bgReadingDates = bgDateArray()
        watchState.isMgDl = true
        watchState.slopeOrdinal = 5
        watchState.deltaValueInUserUnit = -2
        watchState.urgentLowLimitInMgDl = 60
        watchState.lowLimitInMgDl = 80
        watchState.highLimitInMgDl = 180
        watchState.urgentHighLimitInMgDl = 240
        watchState.updatedDate = Date().addingTimeInterval(-120)
        watchState.activeSensorDescription = "Data Source"
        watchState.sensorAgeInMinutes = Double(Int.random(in: 1..<14400))
        watchState.sensorMaxAgeInMinutes = 14400
        
        return Group {
            BigNumberView()
        }.environmentObject(watchState)
    }
}
