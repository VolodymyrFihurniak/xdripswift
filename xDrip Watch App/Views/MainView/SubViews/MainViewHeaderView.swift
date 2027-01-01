//
//  MainViewHeaderView.swift
//  xDrip Watch App
//
//  Created by Paul Plant on 21/2/24.
//  Copyright © 2024 Johan Degraeve. All rights reserved.
//

import Foundation
import SwiftUI

struct MainViewHeaderView: View {
    @EnvironmentObject var watchState: WatchStateModel
    /// Opens the entry of carbs or insulin.
    var addEntry: () -> Void = {}

    let isSmallScreen = ConstantsAppleWatch.isSmallScreen()
    
    let originalTextScaleValue = 1.0
    let animatedTextScaleValue = 1.1
    @State private var textScaleValue = 1.0
    
    var body: some View {
        let minutesWithoutReading = watchState.minutesWithoutReading()
        VStack(alignment: .leading, spacing: -2) {
            // Beside the time, which the system writes at the other end of the line.
            Button(action: addEntry) {
                Image(systemName: "plus")
                    .font(.system(size: isSmallScreen ? 14 : 16, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: isSmallScreen ? 26 : 30, height: isSmallScreen ? 26 : 30)
                    .background(Color.blue, in: Circle())
                    // The circle is small, so its surroundings answer a tap too.
                    .padding(.trailing, 14)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Texts_WatchApp.watchLogTitle)

            values(minutesWithoutReading: minutesWithoutReading)
        }
        .padding(.trailing, 10)
        .animation(.easeOut(duration: 0.3), value: textScaleValue)
        .onChange(of: watchState.bgValueStringInUserChosenUnit()) { oldState, newState in
            animateTextScale()
        }
        .onChange(of: watchState.updateMainViewDate) { oldState, newState in
            animateTextScale()
        }
    }

    private func values(minutesWithoutReading: Int?) -> some View {
        HStack(alignment: minutesWithoutReading == nil ? .lastTextBaseline : .center) {
            Text("\(watchState.bgValueStringInUserChosenUnit())\(watchState.trendArrow())")
                .font(.system(size: isSmallScreen ? 40 : 50)).fontWeight(.semibold)
                .foregroundStyle(watchState.bgTextColor())
                // Dashes stand in for a value after 20 minutes, and there is nothing to cross out.
                .strikethrough(minutesWithoutReading.map { $0 < 20 } ?? false)
                // let large BG values and double trend arrows shrink before they truncate
                .minimumScaleFactor(0.5)
                .allowsTightening(true)
                .lineLimit(1)
                .layoutPriority(1)
                .scaleEffect(textScaleValue)
            
            Spacer(minLength: 2)
            
            if let minutesWithoutReading {
                staleNote(minutes: minutesWithoutReading)
            } else {
                change
            }
        }
    }

    /// How long no reading has come, in place of a change that no longer means anything.
    private func staleNote(minutes: Int) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 3) {
                MainViewRequestDot()
                Text(Double(minutes).minutesToDaysAndHours())
                    .font(.system(size: isSmallScreen ? 16 : 18, weight: .semibold))
                    .foregroundStyle(.red)
            }
            Text(Texts_WatchApp.watchNoReading)
                .font(.system(size: isSmallScreen ? 10 : 12))
                .foregroundStyle(.white)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .padding(.horizontal, 7)
        .padding(.vertical, 4)
        .background(Color.red.opacity(0.24), in: RoundedRectangle(cornerRadius: 9))
        .accessibilityElement(children: .combine)
    }

    private var change: some View {
        VStack(alignment: .trailing, spacing: 0) {
            Text(watchState.deltaChangeStringInUserChosenUnit())
                .font(.system(size: isSmallScreen ? 24 : 28)).fontWeight(.semibold)
                .lineLimit(1)
                // the delta is less important than the BG value but should still stay readable
                .minimumScaleFactor(0.65)
                .allowsTightening(true)
                .padding(.bottom, isSmallScreen ? -5 : -6)
            
            Text(watchState.bgUnitString())
                .font(.system(size: isSmallScreen ? 12 : 14))
                .foregroundStyle(.gray)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .allowsTightening(true)

            MainViewInfoView()
        }
    }
    
    func animateTextScale(){
        textScaleValue = animatedTextScaleValue
        DispatchQueue.main.asyncAfter(deadline: DispatchTime.now() + 0.3){
            textScaleValue = originalTextScaleValue
        }
    }
}

struct MainViewHeaderView_Previews: PreviewProvider {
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
        watchState.highLimitInMgDl = 140
        watchState.urgentHighLimitInMgDl = 180
        watchState.updatedDate = Date().addingTimeInterval(-120)
        watchState.activeSensorDescription = "Data Source"
        watchState.sensorAgeInMinutes = Double(Int.random(in: 1..<14400))
        watchState.sensorMaxAgeInMinutes = 14400
        
        return Group {
            MainViewHeaderView()
        }.environmentObject(watchState)
    }
}
