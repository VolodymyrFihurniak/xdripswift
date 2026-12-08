//
//  RootHomeFooterViews.swift
//  xdrip
//
//  Created by Paul Plant on 22/7/26.
//  Copyright © 2026 Johan Degraeve. All rights reserved.
//

import SwiftUI

/// Home presentation for one active sensor-health episode.
///
/// This is intentionally an in-layout SwiftUI banner rather than an `AlertManager` alarm. Sensor
/// health warnings need a visible, dismissible explanation and a route to detail. They do not need
/// alarm values, schedules, repeats or snooze controls. The banner disappears completely when no
/// episode is visible and does not reserve a permanent warning row.
struct SensorHealthBannerView: View {
    let issue: SensorHealthIssue
    let action: () -> Void
    let dismiss: () -> Void

    private var color: Color {
        issue.severity == .terminal ? ConstantsAppColors.urgent : ConstantsAppColors.caution
    }

    var body: some View {
        HStack(spacing: 12) {
            Button(action: action) {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(issue.title)
                            .font(.headline.weight(.bold))
                            .foregroundStyle(.white)
                        Text(issue.guidance)
                            .font(.subheadline)
                            .foregroundStyle(.white)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)

                    Spacer(minLength: 4)

                    Image(systemName: "chevron.right")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(.white.opacity(0.9))
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(issue.title + ". " + issue.guidance)

            Button(action: dismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 36, height: 36)
                    .background(.black.opacity(0.18), in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Texts_Common.dismiss)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity)
        .background(color.opacity(0.8))
        .clipShape(RoundedRectangle(cornerRadius: ConstantsHomeView.standardCornerRadius, style: .continuous))
        .accessibilityElement(children: .contain)
    }
}

/// Sensor lifetime progress indicator.
///
/// The bar is created at the current progress and keeps it when the app is opened, returns from the
/// background or the Home tab is shown again, so nothing is filled up from zero on each visit. It only
/// animates when the shown value really changes (a new sensor, or switching between elapsed and
/// countdown). Do not reset it in `onAppear`, `onDisappear` or on `scenePhase` changes.
struct RootHomeSensorLifetimeView: View {
    let state: RootHomeSensorState

    @AppStorage(UserDefaults.Key.preferSensorCountdown.rawValue) private var preferSensorCountdown = false
    @State private var displayedProgress: Double

    private enum Layout {
        static let height: CGFloat = 10
    }

    init(state: RootHomeSensorState) {
        self.state = state
        _displayedProgress = State(
            initialValue: Self.presentationProgress(state, preferSensorCountdown: UserDefaults.standard.preferSensorCountdown)
        )
    }

    var body: some View {
        ProgressView(value: displayedProgress)
            .progressViewStyle(.linear)
            .tint(state.progressColor)
            .frame(height: 5)
            .frame(maxHeight: .infinity, alignment: .center)
            .frame(height: Layout.height)
            .onChange(of: targetProgress) { newProgress in
                guard newProgress != displayedProgress else { return }

                withAnimation(.easeOut(duration: ConstantsHomeView.sensorProgressChangeAnimationDuration)) {
                    displayedProgress = newProgress
                }
            }
    }

    /// the progress for the user's current elapsed/countdown preference; one value covers a new
    /// sensor state and a preference change, so both animate and nothing else does
    private var targetProgress: Double {
        Self.presentationProgress(state, preferSensorCountdown: preferSensorCountdown)
    }

    /// converts a progress value created with stale state into the user's current
    /// elapsed/countdown preference while root home refreshes after a settings change
    static func presentationProgress(_ state: RootHomeSensorState, preferSensorCountdown: Bool) -> Double {
        let progress = min(max(state.progress, 0), 1)
        return state.countsDown == preferSensorCountdown ? progress : 1 - progress
    }
}

/// Active data source, connection state and follower keep-alive status.
struct RootHomeDataSourceView: View {
    let state: RootHomeDataSourceState
    let sensorState: RootHomeSensorState
    let sensorNoiseState: RootHomeSensorNoiseState
    let action: () -> Void

    private enum Layout {
        static let height: CGFloat = 30
    }

    var body: some View {
        HStack(spacing: 5) {
            HStack(spacing: 6) {
                if sensorNoiseState.showsIndicator {
                    SensorNoiseIndicatorView(
                        color: sensorNoiseState.indicatorColor,
                        size: 18
                    )
                    .accessibilityLabel(sensorNoiseState.indicatorAccessibilityLabel)
                }

                if state.showsConnectionIcon {
                    Circle()
                        .fill(state.connectionColor)
                        .frame(width: 8, height: 8)
                }

                if state.showsKeepAliveIcon {
                    Image(systemName: state.keepAliveSystemImage)
                        .font(.system(size: 15))
                        .foregroundStyle(state.keepAliveColor)
                }

                if state.showsVehicleModeIcon {
                    Image(systemName: "car.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(ConstantsAppColors.dataSourceText)
                        .fixedSize()
                        .accessibilityLabel(VehicleModeText.text("homeAccessibility", "Vehicle mode is on"))
                }

                if let mode = state.dexcomConnectionMode {
                    Image(systemName: mode.systemImage)
                        .foregroundStyle(mode.color)
                        .font(.system(size: 14))
                        .accessibilityLabel(dexcomModeAccessibilityLabel(mode))
                }

                if state.showsWatchCollectorIcon {
                    Image(systemName: ConstantsDirectWatch.watchSymbol(for: state.watchCollectorHealth))
                        .font(.system(size: 14))
                        .foregroundStyle(ConstantsDirectWatch.statusColor(for: state.watchCollectorHealth))
                        .fixedSize()
                        .accessibilityLabel(state.watchCollectorHealth.title)
                }

                Text(state.title)
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(ConstantsAppColors.dataSourceText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .layoutPriority(1)

            Spacer(minLength: 8)

            HStack(spacing: 4) {
                if let offset = state.adjustmentOffsetText {
                    HStack(spacing: 1) {
                        Text("(")
                        Image(systemName: state.adjustmentSystemImage)
                            .font(.system(size: 12))
                        Text(offset)
                        Text(")")
                    }
                    .font(.system(size: 14))
                    .foregroundStyle(state.adjustmentOffsetColor)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(state.adjustmentOffsetAccessibilityLabel)
                    .padding(.trailing, 3)
                }

                Text(dataSourceDetailText)
                    .font(.system(size: 14))
                    .foregroundStyle(dataSourceDetailColor)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)

                if let systemImage = state.detailSystemImage, sensorState.currentAge.isEmpty {
                    Image(systemName: systemImage)
                        .font(.system(size: 14))
                        .foregroundStyle(state.detailSystemImageColor)
                        .fixedSize()
                        .accessibilityLabel(state.detailSystemImageAccessibilityLabel)
                }

                if let maxAgeText {
                    Text(maxAgeText)
                        .font(.system(size: 14))
                        .foregroundStyle(ConstantsAppColors.dataSourceText)
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: Layout.height)
        .contentShape(Rectangle())
        .onTapGesture(count: 2, perform: action)
    }

    private var dataSourceDetailText: String {
        sensorState.currentAge.isEmpty ? state.detail : sensorState.currentAge
    }

    private var maxAgeText: String? {
        sensorState.currentAge.isEmpty || sensorState.maxAge.isEmpty || sensorState.countsDown ? nil : sensorState.maxAge
    }

    private var dataSourceDetailColor: Color {
        sensorState.currentAge.isEmpty ? state.detailColor : sensorState.currentAgeColor
    }

    private func dexcomModeAccessibilityLabel(_ mode: DexcomConnectionMode) -> String {
        mode == .coexistence
            ? Texts_BluetoothPeripheralView.runningInCoexistenceMode
            : Texts_BluetoothPeripheralView.runningInPrimaryMode
    }
}
