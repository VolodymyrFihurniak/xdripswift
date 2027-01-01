//
//  MainViewAIDStatusView.swift
//  xdrip
//
//  Created by Paul Plant on 30/11/24.
//  Copyright © 2024 Johan Degraeve. All rights reserved.
//

import Foundation
import SwiftUI

/// Insulin and carbs on board as the iPhone's Home shows them, then the AID system's state and the sensor's time left.
struct MainViewAIDStatusView: View {
    /// Set while the sensor's own row is not on the page.
    var showsSensorLifetime = false
    @EnvironmentObject var watchState: WatchStateModel

    let isSmallScreen = ConstantsAppleWatch.isSmallScreen()

    var body: some View {
        let textSize: CGFloat = isSmallScreen ? 14 : 16

        // Fit the whole row together so a two-digit loop age cannot wrap or shrink on its own.
        ViewThatFits(in: .horizontal) {
            row(textSize: textSize)
            row(textSize: textSize - 2)
            row(textSize: textSize - 4)
            row(textSize: textSize - 6)
        }
        .fontWeight(.semibold)
        .foregroundStyle(.colorPrimary)
    }

    private func row(textSize: CGFloat) -> some View {
        let metrics = watchState.resolvedTherapyMetrics
        return HStack(alignment: .center, spacing: 5) {
            if metrics.iob.isVisible() {
                capsule(watchState.aidStatusIOBString(), symbol: "drop.fill", color: GlucoseChartTreatmentStyle.bolusColor)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(metrics.iob.accessibilityName(isIOB: true))
                    .accessibilityValue(watchState.aidStatusIOBString())
            }
            if metrics.cob.isVisible() {
                capsule(watchState.aidStatusCOBString(), symbol: GlucoseChartTreatmentStyle.carbsSymbol, color: GlucoseChartTreatmentStyle.carbsColor)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(metrics.cob.accessibilityName(isIOB: false))
                    .accessibilityValue(watchState.aidStatusCOBString())
            }
            Spacer(minLength: 0)
            // Local estimates do not imply a pump or an AID operating status.
            if watchState.aidStatus != nil {
                HStack(alignment: .center, spacing: 4) {
                    Text(watchState.aidStatusActivityAgeString())
                    watchState.aidStatusIconImage()
                        .fontWeight(.bold)
                        .foregroundStyle(watchState.aidStatusColor() ?? .colorSecondary)
                }
                .fixedSize(horizontal: true, vertical: false)
            }
            if showsSensorLifetime, watchState.sensorAgeInMinutes > 0 {
                Text(watchState.activeSensorLifetimeText())
                    .foregroundStyle(watchState.activeSensorProgress().textColor)
                    .fixedSize(horizontal: true, vertical: false)
                    .accessibilityLabel(watchState.preferSensorCountdown ? Texts_WatchApp.watchSensorRemaining : Texts_WatchApp.watchSensorAge)
                    .accessibilityValue(watchState.activeSensorLifetimeText())
            }
        }
        .font(.system(size: textSize))
        .lineLimit(1)
    }

    private func capsule(_ text: String, symbol: String, color: Color) -> some View {
        HStack(spacing: 4) {
            Image(systemName: symbol)
                .imageScale(.small)
                .foregroundStyle(color)
            Text(text)
        }
        .fixedSize(horizontal: true, vertical: false)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(color.opacity(0.24), in: Capsule())
    }
}

struct MainViewAIDStatusView_Previews: PreviewProvider {
    static var previews: some View {
        let watchState = WatchStateModel()
        
        watchState.aidStatus = AIDStatus(condition: .active, style: .loop, statusUpdatedAt: Date().addingTimeInterval(-180), lastActivityAt: Date().addingTimeInterval(-16 * 60), iob: 2.25, cob: 24, statusTitle: "Looping", staleStatusTitle: "No data")
        
        return Group {
            MainViewAIDStatusView()
        }.environmentObject(watchState)
    }
}
