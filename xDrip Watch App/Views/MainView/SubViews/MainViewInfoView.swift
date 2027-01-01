//
//  MainViewInfoView.swift
//  xDrip Watch App
//
//  Created by Paul Plant on 24/2/24.
//  Copyright © 2024 Johan Degraeve. All rights reserved.
//

import Foundation
import SwiftUI

/// The age of the newest reading, with the dot that lights up while the iPhone is asked for data.
struct MainViewInfoView: View {
    @EnvironmentObject var watchState: WatchStateModel

    let isSmallScreen = ConstantsAppleWatch.isSmallScreen()

    let animatedMinsAgoTextColor = Color.white
    @State private var minsAgoTextColor = Color.colorSecondary

    var body: some View {
        HStack(alignment: .center, spacing: 3) {
            MainViewRequestDot()

            Text(ageText)
                .font(.system(size: isSmallScreen ? 11 : 13))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .foregroundStyle(minsAgoTextColor)
                .animation(.easeOut(duration: 0.3), value: minsAgoTextColor)
                .onChange(of: watchState.lastUpdatedMinsAgoString(), initial: true) { _, _ in
                    animateTextColor()
                }
        }
    }

    private var ageText: String {
        guard let date = watchState.bgReadingDate() else { return watchState.lastUpdatedMinsAgoString() }
        return Date().timeIntervalSince(date) < 60 ? Texts_HomeView.justNow : date.daysAndHoursAgo(appendAgo: true)
    }

    func animateTextColor() {
        minsAgoTextColor = animatedMinsAgoTextColor
        DispatchQueue.main.asyncAfter(deadline: DispatchTime.now() + 0.3) {
            minsAgoTextColor = watchState.lastUpdatedTimeColor()
        }
    }
}

struct MainViewRequestDot: View {
    @EnvironmentObject var watchState: WatchStateModel

    var body: some View {
        Image(systemName: ConstantsAppleWatch.requestingDataIconSFSymbolName)
            .font(.system(size: ConstantsAppleWatch.requestingDataIconFontSize, weight: .heavy))
            .foregroundStyle(watchState.requestingDataIconColor)
            .accessibilityHidden(true)
    }
}

/// Under the chart: where it starts, how many hours it holds and, once readings have stopped, the last value with its time.
struct MainViewChartCaption: View {
    let startDate: Date
    let hours: Double
    @EnvironmentObject var watchState: WatchStateModel

    var body: some View {
        HStack(spacing: 4) {
            Text(startDate, style: .time)
            Spacer(minLength: 2)
            if watchState.minutesWithoutReading() != nil, let lastValue = watchState.lastValueText() {
                Text(lastValue)
                    .foregroundStyle(.colorPrimary)
                    .layoutPriority(1)
                Spacer(minLength: 2)
            }
            Text("\(Int(hours)) \(Texts_WatchApp.watchHours)")
        }
        .font(.system(size: ConstantsAppleWatch.isSmallScreen() ? 10 : 12))
        .foregroundStyle(.colorSecondary)
        .lineLimit(1)
        .minimumScaleFactor(0.7)
    }
}

struct MainViewInfoView_Previews: PreviewProvider {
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
        var bgValueArray: [Double] = Array(repeating: 0, count: 144)
        var currentValue: Double = 120
        var increaseValues = true
        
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
        watchState.highLimitInMgDl = 140
        watchState.urgentHighLimitInMgDl = 180
        watchState.updatedDate = Date().addingTimeInterval(-120)
        watchState.activeSensorDescription = "Data Source"
        watchState.sensorAgeInMinutes = Double(Int.random(in: 1..<14400))
        watchState.sensorMaxAgeInMinutes = 14400
        
        return Group {
            MainViewInfoView()
        }.environmentObject(watchState)
    }
}
