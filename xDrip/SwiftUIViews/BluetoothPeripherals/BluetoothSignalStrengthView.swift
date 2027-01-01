//
//  BluetoothSignalStrengthView.swift
//  xdrip
//
//  Created by Paul Plant on 11/9/26.
//  Copyright © 2026 Johan Degraeve. All rights reserved.
//

import Charts
import SwiftUI

/// What else the connection screen tells, for the sensor in use: the readings of the day and the battery.
struct BluetoothConnectionSources {
    let bgReadingsAccessor: BgReadingsAccessor
    let sensorProvider: ActiveSensorProviding?
    let batteryHistory: BatteryHistoryManager
    let openReadSuccess: (TransmitterReadSuccessDisplay) -> Void
    let openBattery: () -> Void
}

/// The link of one Bluetooth device: its signal now with a fresh, short-lived chart, the readings that came in the last
/// day, and the battery.
@MainActor
struct BluetoothSignalStrengthView: View {
    // Dim only the unobserved parts of an always-on device's gauge.
    // Keep colour and opacity independent so shading can be tuned without changing the signal palette.
    private static let gaugeHeight: CGFloat = 16
    private static let rangeOverlayColor = Color.black
    private static let rangeOverlayOpacity = 0.25

    let peripheral: BluetoothPeripheral
    let manager: BluetoothPeripheralManaging
    let sources: BluetoothConnectionSources

    /// The readings of the last day, for the sensor in use.
    @State private var readSuccess: TransmitterReadSuccessDisplay?
    @State private var longestSilence: DateInterval?
    @State private var batteryPoints = [BatteryHistoryPoint]()
    @Environment(\.scenePhase) private var scenePhase
    @State private var gaugeScale = BluetoothSignalStrengthGauge()
    @State private var history = BluetoothSignalStrengthHistory()
    @State private var sample: BluetoothSignalStrength?
    @State private var now = Date()
    @State private var visible = false
    @State private var connected = false

    private var showsHistory: Bool { !peripheral.bluetoothPeripheralType().usesIntermittentConnection }

    private var transmitter: BluetoothTransmitter? {
        manager.getBluetoothTransmitter(for: peripheral, createANewOneIfNecesssary: false)
    }

    private var showsDisconnected: Bool { showsHistory && !connected }

    private var connectionStatus: BluetoothPeripheralDisplayStatus {
        BluetoothPeripheralDisplayStatus(
            isConnected: connected,
            isEnabled: peripheral.blePeripheral.shouldconnect,
            hasConnectedSinceActivation: peripheral.blePeripheral.hasConnectedSinceActivation,
            usesIntermittentConnection: !showsHistory
        )
    }


    private var signalColor: Color {
        if showsDisconnected { return ConstantsAppColors.secondaryText }
        guard let sample, sample.isCurrent(now: now) else { return ConstantsAppColors.secondaryText }
        return sample.band.color
    }

    private var timeDomain: ClosedRange<Date> { now.addingTimeInterval(-120)...now }

    private var signalDomain: ClosedRange<Int> {
        let values = history.points.map(\.sample.rssi)
        let range = BluetoothSignalStrength.displayRange
        return min(range.lowerBound, values.min() ?? range.lowerBound)...max(range.upperBound, values.max() ?? range.upperBound)
    }

    var body: some View {
        List {
            Section {
                stateCard
                if !showsHistory {
                    gauge
                        .padding(.vertical, 8)
                }
            }
            if showsHistory {
                Section {
                    chart
                        .frame(height: 130)
                        .padding(.vertical, 6)
                } header: {
                    title(Texts_BluetoothPeripheralView.linkLastTwoMinutes)
                }
            }
            if let readSuccess {
                Section {
                    Button {
                        sources.openReadSuccess(readSuccess)
                    } label: {
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 8) {
                                ReadSuccessTimelineView(buckets: readSuccess.hourlyBuckets, colorForSuccess: readSuccess.color)
                                if let longestSilence {
                                    Text(silenceText(longestSilence))
                                        .font(.footnote)
                                        .foregroundStyle(ThemeColor.urgent)
                                }
                            }
                            chevron
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .padding(.vertical, 4)
                } header: {
                    HStack(alignment: .firstTextBaseline) {
                        title(Texts_BluetoothPeripheralView.linkReceived)
                        Spacer()
                        Text(String(format: Texts_BluetoothPeripheralView.linkReceivedFormat, readSuccess.actual24h, readSuccess.expected24h))
                            .font(.subheadline)
                            .monospacedDigit()
                            .textCase(nil)
                    }
                }
            }
            if let battery = batteryPoints.last {
                Section {
                    Button(action: sources.openBattery) {
                        HStack(spacing: 10) {
                            BatterySummaryView(points: batteryPoints, latest: battery)
                            chevron
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .padding(.vertical, 4)
                } header: {
                    title(Texts_BluetoothPeripheralView.battery)
                }
            }
            Section {} footer: {
                Text(Texts_BluetoothPeripheralView.linkHint)
            }
        }
        .listSectionSpacing(14)
        .navigationTitle(Texts_BluetoothPeripheralView.linkTitle)
        .navigationBarTitleDisplayMode(.large)
        .onlineHelp(.signalStrength)
        .scrollContentBackground(.hidden)
        .background(ConstantsUI.listBackGroundColor)
        .onAppear {
            now = Date()
            history = BluetoothSignalStrengthHistory(startedAt: now)
            gaugeScale = BluetoothSignalStrengthGauge()
            visible = true
            update()
            updateDay()
        }
        .onDisappear { visible = false }
        .onReceive(Timer.publish(every: 60, on: .main, in: .common).autoconnect()) { _ in
            if visible, scenePhase == .active { updateDay() }
        }
        // SwiftUI cancels polling when hidden or inactive. Protocol work stays on the Bluetooth queue.
        .task(id: visible && scenePhase == .active) {
            guard visible, scenePhase == .active else { return }
            while !Task.isCancelled {
                update()
                transmitter?.readSignalStrength()
                do { try await Task.sleep(nanoseconds: 1_000_000_000) }
                catch { return }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .bluetoothSignalStrengthDidChange)) { notification in
            guard visible, scenePhase == .active,
                  let source = notification.object as? BluetoothTransmitter,
                  source === transmitter else { return }
            update()
        }
    }

    private func update() {
        now = Date()
        let source = transmitter
        connected = source?.isSignalStrengthConnected ?? false
        sample = source?.signalStrength
        gaugeScale.observe(sample)
        if showsHistory { history.update(sample: sample, now: now) }
    }

    /// The readings and the battery change slowly and come from the database, so they are read once a minute.
    private func updateDay() {
        let blePeripheral = peripheral.blePeripheral
        batteryPoints = blePeripheral.objectID.isTemporaryID ? [] : sources.batteryHistory.history(peripheralObjectID: blePeripheral.objectID)
        readSuccess = nil
        longestSilence = nil
        guard peripheral.bluetoothPeripheralType().canShowTransmitterReadSuccess(), blePeripheral.shouldconnect,
              let sensor = sources.sensorProvider?.activeSensor else { return }
        let now = Date()
        let display = TransmitterReadSuccessManager(bgReadingsAccessor: sources.bgReadingsAccessor).getReadSuccess(forSensor: sensor, now: now)
        guard display.expected24h > 0 else { return }
        readSuccess = display
        let start = max(sensor.startDate, now.addingTimeInterval(-24 * 60 * 60))
        longestSilence = Self.longestSilence(of: sources.bgReadingsAccessor.getReadingTimestamps(fromDate: start, toDate: now, forSensor: nil),
                                             until: now, period: TimeInterval(display.nominalGapInSeconds))
    }

    /// The longest time without a reading, counted from the reading before it. One late reading is no silence.
    /// - parameter timestamps: oldest first
    nonisolated static func longestSilence(of timestamps: [Date], until now: Date, period: TimeInterval) -> DateInterval? {
        let ends = timestamps.dropFirst() + [now]
        let longest = zip(timestamps, ends).max { $0.1.timeIntervalSince($0.0) < $1.1.timeIntervalSince($1.0) }
        guard let longest, longest.1.timeIntervalSince(longest.0) >= max(1.9 * period, 5 * 60) else { return nil }
        return DateInterval(start: longest.0, end: longest.1)
    }

    /// "04:20, 15 min without readings".
    private func silenceText(_ silence: DateInterval) -> String {
        String(format: Texts_BluetoothPeripheralView.linkSilenceFormat, silence.start.toStringInUserLocale(timeStyle: .short, dateStyle: .none),
               SnoozeViewModel.durationText(minutes: Int((silence.duration / 60).rounded())))
    }

    private func title(_ text: String) -> some View {
        Text(text)
            .font(.headline)
            .foregroundStyle(Color(.colorPrimary))
            .textCase(nil)
    }

    private var chevron: some View {
        Image(systemName: "chevron.right")
            .font(.footnote.weight(.semibold))
            .foregroundStyle(Color(.colorTertiary))
            .accessibilityHidden(true)
    }

    /// The signal in a word, then the number and how old it is.
    private var stateCard: some View {
        HStack(spacing: 14) {
            Image(systemName: connectionStatus.antennaSystemImage)
                .font(.title3.weight(.semibold))
                .foregroundStyle(signalColor)
                .frame(width: 50, height: 50)
                .background(signalColor.opacity(0.18), in: Circle())
                .accessibilityLabel(connectionStatus.fullStatusText)
            VStack(alignment: .leading, spacing: 3) {
                Text(stateTitle)
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(signalColor)
                if let sample {
                    Text("\(sample.rssi) dBm, \(age(of: sample))")
                        .font(.subheadline)
                        .monospacedDigit()
                        .foregroundStyle(Color(.colorPrimary))
                }
                Text(peripheral.blePeripheral.name)
                    .font(.footnote)
                    .foregroundStyle(Color(.colorSecondary))
            }
        }
        .padding(.vertical, 6)
        .accessibilityElement(children: .combine)
    }

    private var stateTitle: String {
        if showsDisconnected { return Texts_BluetoothPeripheralView.signalStrengthDisconnected }
        guard let sample else { return Texts_BluetoothPeripheralView.waiting }
        return sample.isCurrent(now: now) ? sample.band.title : Texts_BluetoothPeripheralView.linkOldSignal
    }

    /// "3 sec. ago".
    private func age(of sample: BluetoothSignalStrength) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .short
        return formatter.localizedString(for: sample.measuredAt, relativeTo: max(now, sample.measuredAt.addingTimeInterval(1)))
    }

    private var gauge: some View {
        VStack(spacing: 10) {
            HStack {
                Text(Texts_BluetoothPeripheralView.signalStrengthWeak)
                Spacer()
                Text(Texts_BluetoothPeripheralView.signalStrengthStrong)
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    // Define transitions in dBm so stops remain ordered as the gauge expands.
                    Capsule()
                        .fill(LinearGradient(stops: [
                            .init(color: Color(.systemRed), location: 0),
                            .init(color: Color(.systemRed), location: gaugeScale.position(for: BluetoothSignalStrength.moderateFrom - 2)),
                            .init(color: ConstantsAppColors.warning, location: gaugeScale.position(for: BluetoothSignalStrength.moderateFrom + 2)),
                            .init(color: ConstantsAppColors.warning, location: gaugeScale.position(for: BluetoothSignalStrength.strongFrom - 2)),
                            .init(color: Color(.systemGreen), location: gaugeScale.position(for: BluetoothSignalStrength.strongFrom + 2)),
                            .init(color: Color(.systemGreen), location: 1)
                        ], startPoint: .leading, endPoint: .trailing))
                        .frame(height: Self.gaugeHeight)
                        .overlay {
                            if showsHistory, let minimum = gaugeScale.minimumRSSI, let maximum = gaugeScale.maximumRSSI {
                                // The two clipped rectangles shade outside the actual minimum and maximum.
                                // The spacer keeps the observed range clear, including after the bounds expand.
                                // Match the 3-point marker centres and clamp widths for narrow layouts.
                                let width = geometry.size.width
                                let lowerX = min(width, max(0, (width - 3) * CGFloat(gaugeScale.position(for: minimum)) + 1.5))
                                let upperX = min(width, max(lowerX, (width - 3) * CGFloat(gaugeScale.position(for: maximum)) + 1.5))
                                HStack(spacing: 0) {
                                    Rectangle().frame(width: lowerX)
                                    Spacer(minLength: 0)
                                    Rectangle().frame(width: width - upperX)
                                }
                                .foregroundStyle(Self.rangeOverlayColor.opacity(Self.rangeOverlayOpacity))
                                .clipShape(Capsule())
                                .allowsHitTesting(false)
                            }
                        }
                    // Intermittent devices show only the current marker. Deduplicate equal extremes
                    // so the first observation does not draw two translucent markers on top of each other.
                    if showsHistory {
                        ForEach(Array(Set([gaugeScale.minimumRSSI, gaugeScale.maximumRSSI].compactMap { $0 })).sorted(), id: \.self) { rssi in
                            RoundedRectangle(cornerRadius: 2)
                                .fill(Color(.systemGray2).opacity(0.6))
                                // Limit markers fit inside the bar. Only the current marker extends above and below it.
                                .frame(width: 3, height: Self.gaugeHeight)
                                .offset(x: (geometry.size.width - 3) * CGFloat(gaugeScale.position(for: rssi)))
                        }
                    }
                    // Draw the current marker above the shading and limits. Its wider body shares
                    // their centre and stays at the last measured position when disconnected.
                    if let sample {
                        RoundedRectangle(cornerRadius: 2)
                            .fill(!showsDisconnected && sample.isCurrent(now: now) ? Color.white : Color.gray)
                            .frame(width: 5, height: 28)
                            .overlay(RoundedRectangle(cornerRadius: 2).stroke(Color.black, lineWidth: 1.5))
                            .shadow(color: .black.opacity(0.5), radius: 2, x: 0, y: 1)
                            .offset(x: (geometry.size.width - 3) * CGFloat(gaugeScale.position(for: sample.rssi)) - 1)
                    }
                }
                .frame(height: 28)
            }
            .frame(height: 28)
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Text("\(gaugeScale.lowerBound)")
                    Text("\(BluetoothSignalStrength.moderateFrom)").position(x: geometry.size.width * CGFloat(gaugeScale.position(for: BluetoothSignalStrength.moderateFrom)), y: 8)
                    Text("\(BluetoothSignalStrength.strongFrom)").position(x: geometry.size.width * CGFloat(gaugeScale.position(for: BluetoothSignalStrength.strongFrom)), y: 8)
                    Text("\(gaugeScale.upperBound) dBm").frame(maxWidth: .infinity, alignment: .trailing)
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .frame(height: 16)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Texts_BluetoothPeripheralView.signalStrength)
        .accessibilityValue(sample.map { "\($0.rssi) dBm" } ?? Texts_BluetoothPeripheralView.waiting)
    }

    private var chart: some View {
        Chart {
            RectangleMark(xStart: .value("Start", timeDomain.lowerBound), xEnd: .value("End", now),
                          yStart: .value("Minimum", signalDomain.lowerBound), yEnd: .value("Weak", BluetoothSignalStrength.moderateFrom))
                .foregroundStyle(ConstantsAppColors.urgent.opacity(0.18))
                .accessibilityHidden(true)
            RectangleMark(xStart: .value("Start", timeDomain.lowerBound), xEnd: .value("End", now),
                          yStart: .value("Weak", BluetoothSignalStrength.moderateFrom), yEnd: .value("Strong", BluetoothSignalStrength.strongFrom))
                .foregroundStyle(ConstantsAppColors.warning.opacity(0.18))
                .accessibilityHidden(true)
            RectangleMark(xStart: .value("Start", timeDomain.lowerBound), xEnd: .value("End", now),
                          yStart: .value("Strong", BluetoothSignalStrength.strongFrom), yEnd: .value("Maximum", signalDomain.upperBound))
                .foregroundStyle(ConstantsAppColors.normal.opacity(0.18))
                .accessibilityHidden(true)
            ForEach(history.points) { point in
                LineMark(x: .value(Texts_BluetoothPeripheralView.signalStrengthLastMeasurement, point.sample.measuredAt), y: .value("dBm", point.sample.rssi))
                    .foregroundStyle(ThemeColor.ink)
                    .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            }
            if let last = history.points.last {
                PointMark(x: .value(Texts_BluetoothPeripheralView.signalStrengthLastMeasurement, last.sample.measuredAt), y: .value("dBm", last.sample.rssi))
                    .foregroundStyle(signalColor)
                    .symbolSize(60)
            }
        }
        .chartXScale(domain: timeDomain)
        .chartYScale(domain: signalDomain)
        .chartXAxis {
            AxisMarks(values: [timeDomain.lowerBound, timeDomain.upperBound]) { value in
                AxisValueLabel(anchor: value.index == 0 ? .topLeading : .topTrailing) {
                    if let date = value.as(Date.self) {
                        Text(date.toStringInUserLocale(timeStyle: .short, dateStyle: .none))
                    }
                }
            }
        }
        .chartYAxis {
            AxisMarks(position: .trailing, values: [BluetoothSignalStrength.moderateFrom, BluetoothSignalStrength.strongFrom])
        }
        .chartLegend(.hidden)
        .accessibilityLabel(Texts_BluetoothPeripheralView.signalStrength)
    }
}

// Keep the parent indicator and child value on the same palette.
extension BluetoothSignalStrength.Band {
    var color: Color {
        switch self {
        case .strong: return Color(.systemGreen)
        case .moderate: return ConstantsAppColors.warning
        case .weak: return Color(.systemRed)
        }
    }
}

/// The battery's last value, what it means, and how it went.
private struct BatterySummaryView: View {
    /// Oldest first.
    let points: [BatteryHistoryPoint]
    let latest: BatteryHistoryPoint

    private enum Level { case good, low, empty }

    private func value(_ point: BatteryHistoryPoint) -> Double? {
        (latest.kind == .percentage ? point.percentage : point.voltageB).map(Double.init)
    }

    /// The limits that the battery page shows as zones, upper first.
    private var limits: [Double] {
        if latest.kind == .percentage {
            return [BluetoothBatteryLevelPresentation.warningUpperBound, BluetoothBatteryLevelPresentation.urgentUpperBound].map(Double.init)
        }
        return latest.family.map { [Double($0.greenFrom), Double($0.redBelow)] } ?? []
    }

    private var level: Level? {
        if let percentage = latest.percentage, latest.kind == .percentage {
            return percentage <= BluetoothBatteryLevelPresentation.urgentUpperBound ? .empty
                : percentage <= BluetoothBatteryLevelPresentation.warningUpperBound ? .low : .good
        }
        guard let voltage = latest.voltageB, let family = latest.family else { return nil }
        switch DexcomBatteryStatus(voltageB: voltage, family: family) {
        case .green: return .good
        case .yellow: return .low
        case .red: return .empty
        case .unknown: return nil
        }
    }

    private var color: Color {
        switch level {
        case .good?: return ConstantsAppColors.normal
        case .low?: return ConstantsAppColors.warning
        case .empty?: return ConstantsAppColors.urgent
        case nil: return ConstantsAppColors.primaryText
        }
    }

    private var levelText: String? {
        switch level {
        case .good?: return Texts_BluetoothPeripheralView.linkBatteryGood
        case .low?: return Texts_BluetoothPeripheralView.linkBatteryLow
        case .empty?: return Texts_BluetoothPeripheralView.linkBatteryEmpty
        case nil: return nil
        }
    }

    private var valueText: String {
        guard let value = value(latest) else { return "–" }
        return latest.kind == .percentage ? "\(Int(value)) %"
            : String(format: Texts_BluetoothPeripheralView.linkVoltsFormat, (value / 100).formatted(.number.precision(.fractionLength(2))))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(valueText)
                .font(.title2.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(color)
            if let levelText {
                Text(levelText)
                    .font(.footnote)
                    .foregroundStyle(Color(.colorSecondary))
            }
            if points.count > 1 {
                Canvas { context, size in draw(context, size) }
                    .frame(height: 46)
                    .padding(.top, 4)
                    .accessibilityHidden(true)
                HStack {
                    Text(points[0].observedAt.formatted(.dateTime.day().month(.abbreviated)))
                    Spacer()
                    Text(latest.observedAt.formatted(.dateTime.day().month(.abbreviated)))
                }
                .font(.caption)
                .foregroundStyle(Color(.colorSecondary))
                .accessibilityHidden(true)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func draw(_ context: GraphicsContext, _ size: CGSize) {
        let values = points.compactMap { point in value(point).map { (date: point.observedAt, value: $0) } }
        guard let first = values.first, let last = values.last, last.date > first.date else { return }
        let all = values.map(\.value) + limits
        let low = all.min() ?? 0, high = all.max() ?? 1
        let span = last.date.timeIntervalSince(first.date)
        func y(_ value: Double) -> Double { 3 + (size.height - 6) * (high > low ? (high - value) / (high - low) : 0.5) }

        for (limit, limitColor) in zip(limits, [ConstantsAppColors.warning, ConstantsAppColors.urgent]) {
            var line = Path()
            line.move(to: CGPoint(x: 0, y: y(limit)))
            line.addLine(to: CGPoint(x: size.width, y: y(limit)))
            context.stroke(line, with: .color(limitColor), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
        }
        var line = Path()
        line.addLines(values.map { CGPoint(x: size.width * $0.date.timeIntervalSince(first.date) / span, y: y($0.value)) })
        context.stroke(line, with: .color(color), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
    }
}
