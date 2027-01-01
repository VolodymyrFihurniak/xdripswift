//
//  SensorManagementView.swift
//  xdrip
//
//  Created by Paul Plant on 15/6/26.
//  Copyright © 2026 Johan Degraeve. All rights reserved.
//

import SwiftUI
import Combine

/// Sensor summary and the start, stop and calibration workflows opened from Home.
///
/// Sensor and calibration changes are passed back to the application coordinator. The view only
/// owns temporary form and confirmation state.
struct SensorManagementView: View {
    @Environment(\.presentationMode) var presentationMode: Binding<PresentationMode>

    let activeSensorProvider: () -> Sensor?
    let transmitterProvider: () -> CGMTransmitter?
    let dexcomG7Provider: () -> DexcomG7?
    let calibrationsAccessor: CalibrationsAccessor
    let bgReadingsAccessor: BgReadingsAccessor
    let sensorNoiseManager: SensorNoiseManager
    let onStartSensor: (SensorStartRequest) -> Void
    let onStopSensor: () -> Void
    let onSubmitCalibration: (CalibrationSubmission) -> String?
    let calibrationDeletion: CalibrationDeletionActions
    let initiallyShowsCalibration: Bool
    /// Opens the place where the next sensor is added, while one can wait beside the current sensor.
    var prepareNextSensor: (() -> Void)?

    @State private var refreshView = false
    /// Calibration was opened from Home.
    @State private var calibrationIsOpen = false
    /// Counts the calibrations entered here, so that the open calibration list reads them.
    @State private var newCalibrations = 0
    @State private var showingStartDateSheet = false
    @State private var showingStartCodeSheet = false
    @State private var showingStopConfirmation = false
    @State private var showingCalibrationSheet = false
    @State private var showingSensorDetails = false
    @State private var showingNoSensorCodeConfirmation = false
    @State private var showingCalibrationStatusDetails = false
    @State private var showingExpiredTransmitterAlert = false
    @State private var expiredTransmitterIsAnubis = false
    @State private var sensorNoiseSensitivity = UserDefaults.standard.sensorNoiseSensitivity
    @State private var persistentNoise: Double?
    @State private var persistentNoiseSensorID: String?
    /// The noise of the last hours, oldest first, for the line on the noise card.
    @State private var noisePoints: [SensorNoiseHistoryPoint] = []
    /// "11 sensors, 21 days on average".
    @State private var historySummary: String?
    @State private var pendingStartSensorCode: String?
    @State private var pendingStartSensorLabel: DexcomG6SensorLabel?

    private let isMgDl = UserDefaults.standard.bloodGlucoseUnitIsMgDl
    private let timer = Timer.publish(every: 5, on: .main, in: .common).autoconnect()
    private let nilString = "-"

    var body: some View {
        // Read here, so that the timer renews the values of an open calibration too.
        let _ = refreshView
        let state = currentState()

        // An open calibration stays, whatever the sensor does meanwhile, so that a typed value is not lost.
        if initiallyShowsCalibration, state.canEnterCalibration || calibrationIsOpen {
            CalibrationView(
                canCalibrate: state.canCalibrate,
                shouldWarnOnLargeCalibrationStep: state.shouldWarnOnLargeCalibrationStep,
                currentBgDisplay: state.currentBgDisplay,
                readiness: state.calibrationReadiness,
                isMgDl: isMgDl,
                allowableBgRange: state.allowableCalibrationBgRange,
                onSubmitCalibration: onSubmitCalibration,
                onCalibrationSaved: {}
            )
            .onAppear { calibrationIsOpen = true }
            .onReceive(timer) { _ in refreshView.toggle() }
        } else {
            sensorManagementView(state: state)
        }
    }

    private func sensorManagementView(state: SensorManagementState) -> some View {
        let status = ActiveSensorStatus(sensor: activeSensorProvider(), transmitter: transmitterProvider(), bgReadingsAccessor: bgReadingsAccessor)
        return NavigationView {
            List {
                if state.hasTransmitter {
                    sessionSection(state: state, status: status)

                    // The last day is the time to warm up the next sensor beside this one.
                    if let prepareNextSensor, let remaining = status.remaining(at: Date()), remaining < 24 * 60 * 60 {
                        nextSensorSection(action: prepareNextSensor)
                    }

                    calibrationSection(state: state)

                    if state.showsNoise, let sensorID = state.sensorID, let sensorStartDate = state.sensorStartDate {
                        Section {
                            NavigationLink {
                                SensorNoiseHistoryView(
                                    sensorID: sensorID,
                                    sensorStartDate: sensorStartDate,
                                    sensorNoiseManager: sensorNoiseManager,
                                    isMgDl: isMgDl,
                                    currentMeasurementsDetail: state.noiseMeasurementsDetail,
                                    sensitivityChanged: updateSensorNoiseSensitivity
                                )
                            } label: {
                                SensorNoiseCard(state: state.noiseState, points: noisePoints, sensitivity: sensorNoiseSensitivity)
                            }
                        }
                    }
                } else {
                    Section {
                        VStack(spacing: 10) {
                            Image(systemName: "antenna.radiowaves.left.and.right.slash")
                                .font(.system(size: 30, weight: .semibold))
                                .foregroundStyle(Color(.colorSecondary))

                            Text(Texts_HomeView.sensorManagementNoTransmitterNote)
                                .font(.headline)
                                .multilineTextAlignment(.center)
                                .foregroundStyle(Color(.colorPrimary))
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 24)
                    }
                }

                Section {
                    if let sensorStartDate = state.sensorStartDate {
                        NavigationLink {
                            SensorSiteView(sensorStartDate: sensorStartDate, onChanged: { refreshView.toggle() })
                        } label: {
                            iconRow(symbol: "figure.arms.open", title: SensorSiteTexts.text("title", "Sensor site"),
                                    detail: SensorSiteLogStore.shared.entry(forSensorStart: sensorStartDate)?.summary ?? Texts_HomeView.sensorSiteNotChosen)
                                .id(refreshView)
                        }
                    }

                    // Past sensors are listed with or without a transmitter.
                    NavigationLink {
                        SensorHistoryView()
                    } label: {
                        iconRow(symbol: "clock", title: SensorHistoryTexts.text("title", "Sensor history"), detail: historySummary)
                    }
                }

                // At the end, away from the actions of every day. It still asks first.
                if state.canStopSensor {
                    Section {
                        Button(role: .destructive) {
                            showingStopConfirmation = true
                        } label: {
                            Text(Texts_HomeView.stopSensorActionTitle)
                                .frame(maxWidth: .infinity)
                        }
                    }
                }
            }
            .listSectionSpacing(14)
            .ipadReadableContentWidth(860)
            .background(Color(.systemGroupedBackground).ignoresSafeArea())
            .navigationTitle(Texts_HomeView.sensorManagementTitle)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    SheetCloseButton {
                        self.presentationMode.wrappedValue.dismiss()
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    OnlineHelpButton(topic: .sensorManagement)
                }
            }
        }
        .onAppear {
            refreshSensorNoiseSensitivity()
            refreshPersistentNoise()
        }
        .task { await loadHistorySummary() }
        .onReceive(timer) { _ in
            refreshView.toggle()
            refreshPersistentNoiseIfSensorChanged()
        }
        .onReceive(NotificationCenter.default.publisher(for: .sensorNoiseHistoryDidChange)) { notification in
            guard notification.object as? String == activeSensorProvider()?.id else { return }
            refreshPersistentNoise(rebuildIfNeeded: false)
        }
        .alert(Texts_HomeView.sensorManagementSessionDetails, isPresented: $showingSensorDetails) {
            Button(Texts_Common.Ok, role: .cancel) {}
        } message: {
            Text(state.sensorDetailsMessage)
        }
        .alert(Texts_HomeView.statusActionTitle, isPresented: $showingCalibrationStatusDetails) {
            Button(Texts_Common.Ok, role: .cancel) {}
        } message: {
            if let transmitterCalibrationStatus = state.transmitterCalibrationStatus {
                Text(calibrationStatusText(transmitterCalibrationStatus))
            }
        }
        .alert(Texts_HomeView.sensorManagementTransmitterExpiredTitle, isPresented: $showingExpiredTransmitterAlert) {
            Button(Texts_Common.Ok, role: .cancel) {}
        } message: {
            Text(expiredTransmitterMessage)
        }
        .alert(Texts_Common.warning, isPresented: $showingStopConfirmation) {
            Button(Texts_Common.Cancel, role: .cancel) {}
            Button(Texts_Common.yes, role: .destructive) {
                onStopSensor()
                refreshView.toggle()
            }
        } message: {
            Text(Texts_HomeView.stopSensorConfirmation)
        }
        .alert(Texts_HomeView.noSensorCodeSelectedTitle, isPresented: $showingNoSensorCodeConfirmation) {
            Button(Texts_Common.Cancel, role: .cancel) {
                pendingStartSensorCode = nil
                pendingStartSensorLabel = nil
            }
            Button(Texts_HomeView.sensorCodeContinue) {
                startSensorWithPendingCode()
            }
        } message: {
            Text(Texts_HomeView.noSensorCodeSelectedMessage)
        }
        .sheet(isPresented: $showingStartDateSheet) {
            SensorStartDateView(
                onCancel: {
                    showingStartDateSheet = false
                },
                onStart: { startDate in
                    showingStartDateSheet = false
                    onStartSensor(SensorStartRequest(startDate: startDate))
                    refreshView.toggle()
                }
            )
        }
        .sheet(isPresented: $showingStartCodeSheet) {
            NavigationStack {
                SensorStartCodeView(
                    onCancel: {
                        showingStartCodeSheet = false
                    },
                    onSubmit: submitStartSensorCode
                )
            }
        }
        .sheet(isPresented: $showingCalibrationSheet) {
            CalibrationView(
                canCalibrate: state.canCalibrate,
                shouldWarnOnLargeCalibrationStep: state.shouldWarnOnLargeCalibrationStep,
                currentBgDisplay: state.currentBgDisplay,
                readiness: state.calibrationReadiness,
                isMgDl: isMgDl,
                allowableBgRange: state.allowableCalibrationBgRange,
                onSubmitCalibration: onSubmitCalibration,
                onCalibrationSaved: {
                    refreshView.toggle()
                    newCalibrations += 1
                }
            )
        }
    }

    // MARK: - Cards

    /// What the sensor is, how it is doing and how long it lasts. A tap shows the dates of the session.
    @ViewBuilder private func sessionSection(state: SensorManagementState, status: ActiveSensorStatus) -> some View {
        let now = Date()
        Section {
            Button {
                showingSensorDetails = true
            } label: {
                VStack(spacing: 14) {
                    HStack(spacing: 16) {
                        SensorLifeRing(status: status, now: now)
                        VStack(alignment: .leading, spacing: 5) {
                            HStack(spacing: 6) {
                                Text(state.bannerTitle)
                                    .font(.title3.weight(.semibold))
                                    .foregroundStyle(Color(.colorPrimary))
                                if let mode = state.dexcomConnectionMode {
                                    Image(systemName: mode.systemImage)
                                        .foregroundStyle(mode.color)
                                        .accessibilityLabel(dexcomModeAccessibilityLabel(mode))
                                }
                            }
                            if status.startDate == nil {
                                // A G7 can already report warm-up or a failure of its own before the session starts here.
                                Text(state.statusTitle)
                                    .font(.subheadline)
                                    .foregroundStyle(state.statusColor)
                            } else {
                                SensorStatusLine(status: status, now: now)
                                if let end = status.endText(at: now) {
                                    Text(end)
                                        .font(.subheadline)
                                        .foregroundStyle(Color(.colorSecondary))
                                }
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    SensorLifeBar(status: status, now: now)
                }
                .padding(.vertical, 6)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .id(refreshView)

            if !state.sensorInformationRows.isEmpty {
                NavigationLink(Texts_HomeView.sensorInformationTitle) {
                    SensorInformationView(rows: state.sensorInformationRows)
                }
            }

            if state.canStartSensor {
                Button(action: handleStartTap) {
                    Text(Texts_HomeView.startSensorActionTitle)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(.green)
            }
        } footer: {
            // Why there is no start or stop here. The calibration card already says it for a follower.
            if let note = state.sensorActionNote, note != state.calibrationNote {
                Text(note)
            }
        }
    }

    private func nextSensorSection(action: @escaping () -> Void) -> some View {
        Section {
            Button(action: action) {
                HStack(spacing: 14) {
                    Image(systemName: "plus")
                        .font(.title3.weight(.medium))
                        .foregroundStyle(Color(.systemBlue))
                        .frame(width: 34)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(Texts_HomeView.prepareNextSensor)
                            .foregroundStyle(Color(.colorPrimary))
                        Text(Texts_HomeView.prepareNextSensorHint)
                            .font(.footnote)
                            .foregroundStyle(Color(.colorSecondary))
                    }
                    Spacer(minLength: 4)
                    chevron
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .listRowBackground(
                Color(.secondarySystemGroupedBackground)
                    .overlay(ThemeColor.caution.opacity(0.14))
            )
        }
    }

    /// The last calibration, whether now is a good moment, and the button. The rules are those of the calibration screen.
    private func calibrationSection(state: SensorManagementState) -> some View {
        Section {
            NavigationLink {
                // One screen for the list and the fit where the app applies the calibrations itself, else the plain list.
                if calibrationDeletion.isAvailable() {
                    CalibrationDataView(
                        isMgDl: isMgDl,
                        deletion: calibrationDeletion,
                        newCalibrations: newCalibrations,
                        onNewCalibration: state.canEnterCalibration ? { showingCalibrationSheet = true } : nil,
                        onChanged: { refreshView.toggle() }
                    )
                } else {
                    CalibrationHistoryView(
                        currentCalibration: state.currentCalibration,
                        calibrationHistory: state.calibrationHistory,
                        isMgDl: isMgDl,
                        deletion: calibrationDeletion,
                        onChanged: { refreshView.toggle() }
                    )
                }
            } label: {
                iconRow(symbol: "drop.fill", title: Texts_HomeView.calibrationCardTitle,
                        detail: state.hasCalibrationHistory || state.showCalibrationUnavailableRow
                            ? String(format: Texts_HomeView.lastCalibrationFormat, state.calibrationSummary) : Texts_HomeView.noCalibrationYet)
            }
            .disabled(!state.hasCalibrationHistory && !state.hasCalibrationData)

            HStack(spacing: 10) {
                if state.canEnterCalibration {
                    readinessHint(state.calibrationReadiness)
                }
                Spacer(minLength: 0)
                Button {
                    showingCalibrationSheet = true
                } label: {
                    Text(
                        state.transmitterCalibrationStatus?.isInProgress == true
                            ? Texts_HomeView.sensorManagementCalibrationInProgress
                            : Texts_HomeView.calibrationButton
                    )
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                }
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.capsule)
                .tint(Color(.systemBlue))
                .disabled(!state.canEnterCalibration)
            }

            if let transmitterCalibrationStatus = state.transmitterCalibrationStatus {
                Button {
                    showingCalibrationStatusDetails = true
                } label: {
                    HStack {
                        Text(Texts_HomeView.statusActionTitle)
                            .foregroundStyle(ConstantsAppColors.rowTitleText)
                        Spacer()
                        HStack(spacing: 8) {
                            Circle()
                                .fill(transmitterCalibrationStatus.indicatorColor.color)
                                .frame(width: 10, height: 10)
                            Text(transmitterCalibrationStatus.shortDescription)
                                .multilineTextAlignment(.trailing)
                                .foregroundStyle(ConstantsAppColors.rowDetailText)
                        }
                        chevron
                    }
                }
            }
        } footer: {
            if let calibrationNote = state.calibrationNote {
                Text(calibrationNote)
            }
        }
    }

    /// The worse of the trend and the noise decides the colour; both are named. The glucometer value is judged when it is entered.
    private func readinessHint(_ readiness: CalibrationReadiness) -> some View {
        let level = readiness.conditionsLevel
        let title: String
        switch level {
        case .good: title = Texts_HomeView.calibrationTimeGood
        case .caution: title = Texts_HomeView.calibrationTimeCaution
        case .bad: title = Texts_HomeView.calibrationTimeBad
        }
        return HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: level.systemImage)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.footnote.weight(.semibold))
                Text(String(format: Texts_HomeView.calibrationConditionsFormat, readiness.stableTrend.detail.lowercased(), readiness.sensorNoise.detail.lowercased()))
                    .font(.footnote)
                    .foregroundStyle(Color(.colorSecondary))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .foregroundStyle(level.color)
        .accessibilityElement(children: .combine)
    }

    private func iconRow(symbol: String, title: String, detail: String?) -> some View {
        HStack(spacing: 14) {
            Image(systemName: symbol)
                .font(.subheadline)
                .foregroundStyle(Color(.systemBlue))
                .frame(width: 34, height: 34)
                .background(Color(.systemBlue).opacity(0.16), in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .foregroundStyle(Color(.colorPrimary))
                if let detail {
                    Text(detail)
                        .font(.footnote)
                        .foregroundStyle(Color(.colorSecondary))
                }
            }
        }
    }

    private var chevron: some View {
        Image(systemName: "chevron.right")
            .font(.footnote.weight(.semibold))
            .foregroundStyle(Color(.tertiaryLabel))
    }

    /// Counts the sensors that have ended and how long they worked on average.
    private func loadHistorySummary() async {
        guard let coreDataManager = TherapyMetricsManager.shared.configuredCoreDataManager else { return }
        let ended = await SensorHistoryLoader.load(coreDataManager: coreDataManager).filter { !$0.isActive }
        guard !ended.isEmpty else { return }
        let average = ended.reduce(0) { $0 + $1.workedFor } / Double(ended.count)
        historySummary = String(format: Texts_HomeView.sensorHistorySummaryFormat, ended.count, SensorHistoryFormatting.duration(average))
    }

    /// Keeps the parent Sensor Noise row aligned with the persisted sensitivity.
    private func refreshSensorNoiseSensitivity() {
        sensorNoiseSensitivity = UserDefaults.standard.sensorNoiseSensitivity
    }

    /// Stores the app-wide sensitivity and updates the parent row immediately.
    private func updateSensorNoiseSensitivity(_ sensitivity: SensorNoiseSensitivity) {
        UserDefaults.standard.sensorNoiseSensitivity = sensitivity
        sensorNoiseSensitivity = sensitivity
    }

    /// Keeps the compact 12-hour value aligned with the same persisted history used by Noise History.
    private func refreshPersistentNoise(rebuildIfNeeded: Bool = true) {
        guard let sensor = activeSensorProvider() else {
            persistentNoiseSensorID = nil
            persistentNoise = nil
            noisePoints = []
            return
        }

        persistentNoiseSensorID = sensor.id
        let snapshot = sensorNoiseManager.historySnapshot(
            sensorID: sensor.id,
            sessionStartDate: sensor.startDate
        )
        persistentNoise = snapshot?.persistentNoise
        noisePoints = (snapshot?.points ?? [])
            .filter { $0.timeStamp > Date().addingTimeInterval(-SensorNoiseCard.period) }
            .sorted { $0.timeStamp < $1.timeStamp }

        guard rebuildIfNeeded else { return }

        sensorNoiseManager.rebuildHistoryIfNeeded(sensorID: sensor.id, sessionStartDate: sensor.startDate) {
            guard activeSensorProvider()?.id == sensor.id else { return }
            refreshPersistentNoise(rebuildIfNeeded: false)
        }
    }

    private func refreshPersistentNoiseIfSensorChanged() {
        guard activeSensorProvider()?.id != persistentNoiseSensorID else { return }
        refreshPersistentNoise()
    }

    private func handleStartTap() {
        if let isAnubis = expiredDexcomG6TransmitterIsAnubis() {
            expiredTransmitterIsAnubis = isAnubis
            showingExpiredTransmitterAlert = true
            return
        }

        let state = currentState()

        if state.needsSensorStartTime {
            showingStartDateSheet = true
        } else if state.needsSensorStartCode {
            showingStartCodeSheet = true
        } else {
            onStartSensor(SensorStartRequest(startDate: Date()))
            refreshView.toggle()
        }
    }

    private var expiredTransmitterMessage: String {
        guard expiredTransmitterIsAnubis else {
            return Texts_HomeView.sensorManagementTransmitterExpiredMessage
        }

        return Texts_HomeView.sensorManagementTransmitterExpiredMessage
            + "\n\n"
            + Texts_HomeView.sensorManagementAnubisRestartSuggestion
    }

    /// G5 shares this transmitter class, so its sensor-code requirement identifies the native G6 path.
    /// Returns whether an expired transmitter is Anubis, or nil when the check does not apply.
    private func expiredDexcomG6TransmitterIsAnubis() -> Bool? {
        guard let transmitter = transmitterProvider() as? CGMG5Transmitter,
              transmitter.needsSensorStartCode(),
              let transmitterStartDate = transmitter.transmitterStartDate else { return nil }

        let expiryDays = transmitter.isAnubis
            ? ConstantsMaster.transmitterExpiryDaysDexcomG6Anubis
            : ConstantsMaster.transmitterExpiryDaysDexcomG5G6
        let expiryDate = transmitterStartDate.addingTimeInterval(TimeInterval(days: expiryDays))
        guard Date() >= expiryDate else { return nil }

        return transmitter.isAnubis
    }

    private func submitStartSensorCode(_ codeToSubmit: String, sensorLabel: DexcomG6SensorLabel?) {
        let normalizedCode = codeToSubmit.isEmpty ? "0000" : codeToSubmit

        showingStartCodeSheet = false

        if normalizedCode == "0000" {
            pendingStartSensorCode = normalizedCode
            pendingStartSensorLabel = sensorLabel
            showingNoSensorCodeConfirmation = true
        } else {
            onStartSensor(
                SensorStartRequest(
                    startDate: Date(),
                    requestedSensorCode: normalizedCode,
                    sensorLabel: sensorLabel
                )
            )
            refreshView.toggle()
        }
    }

    private func startSensorWithPendingCode() {
        onStartSensor(
            SensorStartRequest(
                startDate: Date(),
                requestedSensorCode: pendingStartSensorCode ?? "0000",
                sensorLabel: pendingStartSensorLabel
            )
        )
        pendingStartSensorCode = nil
        pendingStartSensorLabel = nil
        refreshView.toggle()
    }

    private func dexcomModeAccessibilityLabel(_ mode: DexcomConnectionMode) -> String {
        mode == .coexistence
            ? Texts_BluetoothPeripheralView.runningInCoexistenceMode
            : Texts_BluetoothPeripheralView.runningInPrimaryMode
    }

    /// Converts the transmitter's existing sensor-status severity into the SwiftUI color used by
    /// Sensor Management. Keeping the original severity means a pre-glucose failure remains
    /// visible while the expected stopped state can still use the separate neutral presentation.
    private func dexcomSensorStatusColor(_ indicatorColor: DexcomSensorStatusIndicatorColor) -> Color {
        switch indicatorColor {
        case .green:
            return .green
        case .yellow:
            return ConstantsAppColors.warning
        case .orange:
            return Color(.systemOrange)
        case .red:
            return .red
        }
    }

    private func displayEditableBgValue(_ valueInMgDl: Double) -> String {
        valueInMgDl.mgDlToMmolAndToString(mgDl: isMgDl)
    }

    private func sensorDetailsMessage(
        sensorDescription: String,
        startDate: Date?,
        expiryDate: Date?,
        elapsedString: String,
        remainingString: String,
        warmupReadyTimeString: String?,
        sensorInformationRows: [SensorManagementInformationRow]
    ) -> String {
        var detailLines = [
            Texts_HomeView.sensor + ": " + sensorDescription,
            Texts_HomeView.sensorManagementStarted + ": " + (startDate?.toStringInUserLocale(timeStyle: .short, dateStyle: .medium) ?? nilString),
            Texts_HomeView.sensorManagementEnds + ": " + (expiryDate?.toStringInUserLocale(timeStyle: .short, dateStyle: .medium) ?? nilString),
            Texts_HomeView.sensorManagementElapsed + ": " + elapsedString,
            Texts_HomeView.sensorManagementRemaining + ": " + remainingString
        ]

        if let warmupReadyTimeString {
            detailLines.append(Texts_BluetoothPeripheralView.warmingUpUntil + ": " + warmupReadyTimeString)
        }

        if !sensorInformationRows.isEmpty {
            detailLines.append("")
            detailLines.append(contentsOf: sensorInformationRows.map { $0.title + ": " + $0.value })
        }

        return detailLines.joined(separator: "\n")
    }

    private func currentState() -> SensorManagementState {
        let transmitter = transmitterProvider()
        let activeSensor = activeSensorProvider()
        let transmitterType = transmitter?.cgmTransmitterType()
        let dexcomG7 = transmitterType == .dexcomG7 ? dexcomG7Provider() : nil
        let sensorDescription: String
        if let libre3 = transmitter as? CGMLibre3Transmitter {
            sensorDescription = libre3.productName
        } else if activeSensor != nil, let sibionics = transmitter as? CGMSibionics2Transmitter {
            sensorDescription = sibionics.productName
        } else if activeSensor != nil {
            sensorDescription = UserDefaults.standard.activeSensorDescription ?? Texts_HomeView.sensor
        } else if let dexcomG7 {
            // A G7-family sensor manages its own session. Before the first usable glucose creates
            // the internal xDrip4iOS sensor, the Bluetooth device still contains enough
            // information to identify whether it is G7, ONE+, or Stelo. Showing that real product
            // name avoids implying that no CGM has been configured during automatic warm-up.
            sensorDescription = DexcomProductNameResolver.title(
                transmitterType: .dexcomG7,
                transmitterID: dexcomG7.blePeripheral.transmitterId,
                bluetoothName: dexcomG7.blePeripheral.name
            ) ?? CGMTransmitterType.dexcomG7.rawValue
        } else {
            sensorDescription = Texts_HomeView.sensorManagementNoSensor
        }
        let startDate = activeSensor?.startDate
        let maxSensorAgeInDays = transmitter?.maxSensorAgeInDays() ?? 0

        let dexcomConnectionMode: DexcomConnectionMode?
        if activeSensor == nil {
            dexcomConnectionMode = nil
        } else if let transmitter = transmitter as? CGMG5Transmitter {
            dexcomConnectionMode = DexcomConnectionMode(useOtherApp: transmitter.useOtherApp)
        } else if let transmitter = transmitter as? CGMG7Transmitter {
            dexcomConnectionMode = DexcomConnectionMode(useOtherApp: transmitter.useOtherApp)
        } else {
            dexcomConnectionMode = nil
        }
        let warmupMinutes = transmitter?.warmupMinutes

        let elapsedMinutes = startDate.map { Double(Calendar.current.dateComponents([.minute], from: $0, to: Date()).minute ?? 0) }
        let remainingMinutes = (elapsedMinutes != nil && maxSensorAgeInDays > 0) ? ((maxSensorAgeInDays * 24 * 60) - (elapsedMinutes ?? 0)) : nil
        let expiryDate = SensorExpirySnapshot.expiryDate(startDate: startDate, lifetimeDays: maxSensorAgeInDays)

        let warmupReadyTimeString: String?
        if let startDate = startDate, let warmupMinutes = warmupMinutes, let elapsedMinutes = elapsedMinutes, elapsedMinutes < warmupMinutes {
            let readyDate = startDate.addingTimeInterval(TimeInterval(minutes: warmupMinutes))
            warmupReadyTimeString = readyDate.toStringInUserLocale(timeStyle: .short, dateStyle: .none)
        } else {
            warmupReadyTimeString = nil
        }

        let statusTitle: String
        let statusColor: Color
        let dexcomG7AlgorithmState = dexcomG7?.sensorStatus.flatMap { status in
            DexcomAlgorithmState.allCases.first { $0.description == status }
        }

        if activeSensor == nil, dexcomG7 != nil {
            // A newly inserted G7 can briefly report `SessionStopped` before it begins its own
            // session. Once the transmitter reports `SensorWarmup`, use that real state even
            // though no glucose has arrived yet. Other algorithm states remain visible so a
            // genuine expiry or sensor failure is never hidden behind the neutral waiting text.
            switch dexcomG7AlgorithmState {
            case .some(.SensorWarmup):
                statusTitle = Texts_HomeView.sensorManagementStatusWarmingUp
                statusColor = ConstantsAppColors.warning
            case .none, .some(.None), .some(.SessionStopped):
                statusTitle = Texts_HomeView.sensorManagementWaitingForSensorStart
                statusColor = Color(.systemGray)
            case let .some(algorithmState):
                statusTitle = algorithmState.description
                statusColor = dexcomSensorStatusColor(algorithmState.indicatorColor)
            }
        } else if activeSensor == nil {
            statusTitle = Texts_HomeView.sensorManagementStatusNotStarted
            statusColor = Color(.systemGray)
        } else if warmupReadyTimeString != nil {
            statusTitle = Texts_HomeView.sensorManagementStatusWarmingUp
            statusColor = Color.orange
        } else if let remainingMinutes = remainingMinutes, remainingMinutes < 0 {
            statusTitle = Texts_HomeView.sensorManagementStatusExpired
            statusColor = Color.red
        } else {
            statusTitle = Texts_HomeView.sensorManagementStatusActive
            statusColor = Color.green
        }
        let usesNormalStatusTextColor = activeSensor != nil && warmupReadyTimeString == nil && !(remainingMinutes.map { $0 < 0 } ?? false)

        let expiryFooter: String?
        if activeSensor != nil, warmupReadyTimeString == nil, maxSensorAgeInDays > 0, let expiryDate {
            expiryFooter = String(
                format: Texts_HomeView.sensorManagementExpiryFooterFormat,
                expiryDate.toStringInUserLocale(timeStyle: .short, dateStyle: .medium)
            )
        } else {
            expiryFooter = nil
        }

        let secondarySessionTitle: String
        let secondarySessionValue: String
        let secondarySessionColor: Color
        let showsRemainingRow: Bool

        if let warmupReadyTimeString {
            secondarySessionTitle = Texts_BluetoothPeripheralView.warmingUpUntil
            secondarySessionValue = warmupReadyTimeString
            secondarySessionColor = Color(.colorSecondary)
            showsRemainingRow = false
        } else {
            secondarySessionTitle = Texts_HomeView.sensorManagementElapsed
            secondarySessionValue = startDate?.daysAndHoursAgo() ?? nilString
            secondarySessionColor = Color(.colorSecondary)
            showsRemainingRow = true
        }

        let remainingColor: Color
        if let remainingMinutes {
            if remainingMinutes < 0 {
                remainingColor = ConstantsHomeView.sensorProgressExpiredSwiftUI
            } else if remainingMinutes <= ConstantsHomeView.sensorProgressViewUrgentInMinutes {
                remainingColor = ConstantsHomeView.sensorProgressViewProgressColorUrgentSwiftUI
            } else if remainingMinutes <= ConstantsHomeView.sensorProgressViewWarningInMinutes {
                remainingColor = ConstantsHomeView.sensorProgressViewProgressColorWarningSwiftUI
            } else {
                remainingColor = Color(.colorSecondary)
            }
        } else {
            remainingColor = Color(.colorSecondary)
        }

        let elapsedString = startDate?.daysAndHoursAgo() ?? nilString
        let displayRemainingString = remainingMinutes.map { $0 < 0 ? "-" + abs($0).minutesToDaysAndHours() : $0.minutesToDaysAndHours() } ?? nilString
        let sessionLifetimeString = elapsedString
        let sessionLifetimeColor = Color(.colorSecondary)

        let sensorInformationRows = sensorInformationRows(
            activeSensor: activeSensor,
            isDexcomG6: transmitter?.needsSensorStartCode() == true,
            dexcomG7SensorLabel: dexcomG7?.storedSensorLabel
        )

        let sensorDetailsMessage = sensorDetailsMessage(
            sensorDescription: sensorDescription,
            startDate: startDate,
            expiryDate: expiryDate,
            elapsedString: elapsedString,
            remainingString: displayRemainingString,
            warmupReadyTimeString: warmupReadyTimeString,
            sensorInformationRows: sensorInformationRows
        )

        let noiseMeasurementsDetail: String?
        if let startDate {
            noiseMeasurementsDetail = sensorDescription + " (" + startDate.daysAndHoursAgo() + ")"
        } else {
            noiseMeasurementsDetail = nil
        }

        let canManageSensor = UserDefaults.standard.isMaster && (transmitter?.cgmTransmitterType().allowManualSensorStart() ?? false)
        let sensorActionNote: String?
        if !UserDefaults.standard.isMaster {
            sensorActionNote = Texts_HomeView.sensorManagementNotAvailableInFollower
        } else if transmitter == nil {
            sensorActionNote = Texts_HomeView.sensorManagementNoTransmitterNote
        } else if !(transmitter?.cgmTransmitterType().allowManualSensorStart() ?? false) {
            sensorActionNote = Texts_HomeView.sensorManagementAutomaticSessionNote
        } else {
            sensorActionNote = nil
        }

        let currentCalibration = calibrationsAccessor
            .lastCalibrationForActiveSensor(withActivesensor: activeSensor)
            .map(SensorManagementCalibrationDisplay.init)
        let calibrationHistory = activeSensor.map { activeSensor in
            calibrationsAccessor
                .getLatestCalibrations(howManyDays: 4, forSensor: activeSensor, includingDisabled: true)
                .map(SensorManagementCalibrationDisplay.init)
                // The latest valid calibration is already shown in its own section.
                .filter { $0.id != currentCalibration?.id }
        } ?? []

        // The calibration data screen exists where the app applies the calibrations itself, for any calibration of the
        // sensor, also a switched-off or an old one.
        let hasCalibrationData: Bool
        if calibrationDeletion.isAvailable(), let activeSensor {
            hasCalibrationData = calibrationsAccessor
                .getLatestCalibrations(howManyDays: 3650, forSensor: activeSensor, includingDisabled: true)
                .contains { !$0.isNoCalibratorPlaceholder }
        } else {
            hasCalibrationData = false
        }

        let firstCalibration = activeSensor.flatMap { calibrationsAccessor.firstCalibrationForActiveSensor(withActivesensor: $0) }
        let transmitterCalibrationStatus = transmitter?.transmitterCalibrationStatus()
        let calibrationNote: String?
        let canCalibrate: Bool
        let showCalibrationUnavailableRow: Bool

        if !UserDefaults.standard.isMaster {
            canCalibrate = false
            showCalibrationUnavailableRow = false
            calibrationNote = Texts_HomeView.sensorManagementNotAvailableInFollower
        } else if transmitter == nil {
            canCalibrate = false
            showCalibrationUnavailableRow = false
            calibrationNote = Texts_HomeView.theresNoCGMTransmitterActive
        } else if activeSensor == nil {
            canCalibrate = false
            showCalibrationUnavailableRow = false
            calibrationNote = Texts_HomeView.startSensorBeforeCalibration
        } else if transmitterCalibrationStatus?.preventsCalibrationSubmission == true {
            canCalibrate = false
            showCalibrationUnavailableRow = false
            calibrationNote = transmitterCalibrationStatus == .notPermitted
                ? Texts_HomeView.sensorManagementCalibrationNotPermittedNote
                : nil
        } else if transmitter?.isWebOOPEnabled() == true && transmitter?.overruleIsWebOOPEnabled() == false {
            canCalibrate = false
            showCalibrationUnavailableRow = true
            calibrationNote = nil
        } else if firstCalibration == nil && transmitter?.overruleIsWebOOPEnabled() == false {
            let readingCount = bgReadingsAccessor.getLatestBgReadings(limit: 36, fromDate: nil, forSensor: activeSensor, ignoreRawData: false, ignoreCalculatedValue: true, includingSuppressed: true).count
            canCalibrate = false
            showCalibrationUnavailableRow = false
            calibrationNote = readingCount > 1 ? Texts_Calibrations.calibrationNotificationRequestBody : Texts_HomeView.thereMustBeAreadingBeforeCalibration
        } else {
            canCalibrate = true
            showCalibrationUnavailableRow = false
            calibrationNote = nil
        }

        let lastCalibration = currentCalibration ?? calibrationHistory.first { !$0.isDisabled }
        let hasCalibrationHistory = lastCalibration != nil || !calibrationHistory.isEmpty
        let calibrationSummary: String
        if let lastCalibration {
            calibrationSummary = lastCalibration.timeStamp.formatted(date: .abbreviated, time: .shortened)
        } else if showCalibrationUnavailableRow {
            calibrationSummary = Texts_Common.notAvailable
        } else {
            calibrationSummary = nilString
        }

        let noiseState = activeSensor?.displayedNoiseState ?? .collecting
        let recentReadings = activeSensor.map {
            bgReadingsAccessor.getLatestBgReadingSnapshots(
                limit: nil,
                fromDate: Date().addingTimeInterval(-CalibrationReadinessConstants.trendLookback),
                forSensor: $0,
                ignoreRawData: true,
                ignoreCalculatedValue: false
            )
        } ?? []
        let calibrationReadiness = CalibrationReadinessEvaluator(now: Date()).evaluate(
            hasActiveSensor: activeSensor != nil,
            recentReadings: recentReadings.map {
                CalibrationReadinessReading(timeStamp: $0.timeStamp, valueInMgDl: $0.finalValue)
            },
            noiseState: noiseState
        )

        return SensorManagementState(
            hasTransmitter: transmitter != nil,
            showsNoise: UserDefaults.standard.isMaster && activeSensor != nil,
            sensorID: activeSensor?.id,
            sensorStartDate: activeSensor?.startDate,
            bannerTitle: sensorDescription,
            dexcomConnectionMode: dexcomConnectionMode,
            statusTitle: statusTitle,
            statusColor: statusColor,
            usesNormalStatusTextColor: usesNormalStatusTextColor,
            sessionLifetimeString: sessionLifetimeString,
            sessionLifetimeColor: sessionLifetimeColor,
            sensorDetailsMessage: sensorDetailsMessage,
            sensorInformationRows: sensorInformationRows,
            startDateString: startDate?.toStringInUserLocale(timeStyle: .short, dateStyle: .short) ?? nilString,
            secondarySessionTitle: secondarySessionTitle,
            secondarySessionValue: secondarySessionValue,
            secondarySessionColor: secondarySessionColor,
            remainingString: displayRemainingString,
            remainingColor: remainingColor,
            noiseMeasurementsDetail: noiseMeasurementsDetail,
            expiryFooter: expiryFooter,
            showsRemainingRow: showsRemainingRow,
            canStartSensor: canManageSensor && activeSensor == nil,
            canStopSensor: canManageSensor && activeSensor != nil,
            needsSensorStartTime: transmitter?.needsSensorStartTime() ?? false,
            needsSensorStartCode: transmitter?.needsSensorStartCode() ?? false,
            shouldWarnOnLargeCalibrationStep: transmitter?.shouldWarnOnLargeCalibrationStep() ?? false,
            sensorActionNote: sensorActionNote,
            canCalibrate: canCalibrate,
            isNativeG6: transmitter is CGMG5Transmitter && transmitter?.needsSensorStartCode() == true,
            showCalibrationUnavailableRow: showCalibrationUnavailableRow,
            calibrationNote: calibrationNote,
            calibrationSummary: calibrationSummary,
            transmitterCalibrationStatus: hasCalibrationHistory ? transmitterCalibrationStatus : nil,
            hasCalibrationHistory: hasCalibrationHistory,
            hasCalibrationData: hasCalibrationData,
            shortTermNoise: activeSensor?.shortTermNoise?.doubleValue,
            longTermNoise: activeSensor?.longTermNoise?.doubleValue,
            persistentNoise: activeSensor?.id == persistentNoiseSensorID ? persistentNoise : nil,
            noiseState: noiseState,
            currentBgDisplay: activeSensor.flatMap { bgReadingsAccessor.last(forSensor: $0) }.map {
                SensorManagementEnteredBgValue(rawValue: displayEditableBgValue($0.finalValue), valueInMgDl: $0.finalValue, timeStamp: $0.timeStamp)
            },
            calibrationReadiness: calibrationReadiness,
            allowableCalibrationBgRange: CalibrationInput.range(for: transmitter),
            currentCalibration: currentCalibration,
            calibrationHistory: calibrationHistory
        )
    }

    private func calibrationStatusText(_ status: CGMTransmitterCalibrationStatus) -> String {
        switch status {
        case .queued:
            return Texts_HomeView.sensorManagementCalibrationQueued
        case .sentAwaitingResponse:
            return Texts_HomeView.sensorManagementCalibrationSent
        case .processing:
            return Texts_HomeView.sensorManagementCalibrationProcessing
        case .completedHigh:
            return Texts_HomeView.sensorManagementCalibrationCompletedHigh
        case .completedLow:
            return Texts_HomeView.sensorManagementCalibrationCompletedLow
        case let .rejected(reason):
            return String(
                format: Texts_HomeView.sensorManagementCalibrationRejectedFormat,
                calibrationRejectionText(reason)
            )
        case .notPermitted:
            return Texts_HomeView.sensorManagementCalibrationNotPermitted
        case .completed:
            return Texts_HomeView.sensorManagementCalibrationCompletedShort
        case let .failed(message):
            return message
        }
    }

    private func calibrationRejectionText(_ reason: DexcomG7CalibrationRejectionReason) -> String {
        switch reason {
        case .outsideRange, .extremeOutlier:
            return Texts_HomeView.sensorManagementCalibrationRejectedRange
        case .timestampInFuture, .earlierThanSessionStart, .notInOrder, .stale:
            return Texts_HomeView.sensorManagementCalibrationRejectedTime
        case .duplicate, .alreadyEntered:
            return Texts_HomeView.sensorManagementCalibrationRejectedDuplicate
        case .disabled, .notPermitted:
            return Texts_HomeView.sensorManagementCalibrationNotPermitted
        case .calibrationBoundsFailed:
            return Texts_HomeView.sensorManagementCalibrationRejectedBounds
        case .unspecified, .unknown:
            return Texts_HomeView.sensorManagementCalibrationRejectedUnknown
        }
    }

    private func sensorInformationRows(
        activeSensor: Sensor?,
        isDexcomG6: Bool,
        dexcomG7SensorLabel: DexcomG6SensorLabel?
    ) -> [SensorManagementInformationRow] {
        if let dexcomG7SensorLabel {
            return sensorInformationRows(label: dexcomG7SensorLabel)
        }

        guard isDexcomG6, let activeSensor else { return [] }

        let origin = activeSensor.sensorSessionOrigin
        let hasStoredInformation = activeSensor.requestedSensorCode != nil
            || activeSensor.sensorLabelCode != nil
            || activeSensor.sensorLotNumber != nil
            || activeSensor.sensorSerialNumber != nil
        guard hasStoredInformation else { return [] }

        var rows: [SensorManagementInformationRow] = []
        let activeCode = activeSensor.activeSensorCode

        if let labelCode = activeSensor.sensorLabelCode {
            rows.append(.init(title: Texts_HomeView.scannedSensorLabelCode, value: labelCode))
        } else {
            let displayedCode = activeCode
                ?? (origin == .startRequested ? activeSensor.requestedSensorCode : nil)
            let value: String
            if displayedCode == "0000" {
                value = Texts_HomeView.noCodeSensorSessionValue
            } else {
                value = displayedCode ?? Texts_HomeView.sensorCodeUnknown
            }
            rows.append(.init(title: Texts_HomeView.sensorCode, value: value))
        }

        if let lotNumber = activeSensor.sensorLotNumber {
            rows.append(.init(title: Texts_HomeView.sensorLotNumber, value: lotNumber))
        }

        if let serialNumber = activeSensor.sensorSerialNumber {
            rows.append(.init(title: Texts_HomeView.sensorSerialNumber, value: serialNumber))
        }

        return rows
    }

    private func sensorInformationRows(label: DexcomG6SensorLabel) -> [SensorManagementInformationRow] {
        var rows = [
            SensorManagementInformationRow(title: Texts_HomeView.sensorCode, value: label.sensorCode)
        ]

        if !label.lotNumber.isEmpty {
            rows.append(.init(title: Texts_HomeView.sensorLotNumber, value: label.lotNumber))
        }
        if !label.serialNumber.isEmpty {
            rows.append(.init(title: Texts_HomeView.sensorSerialNumber, value: label.serialNumber))
        }
        if let manufactureDate = label.manufactureDate {
            // Keep the source calendar day when showing stored applicator metadata. These dates were decoded at
            // midnight UTC and must not move to the previous day when the phone is in a US time zone.
            rows.append(.init(
                title: Texts_HomeView.sensorManufactureDate,
                value: manufactureDate.toStringInUserLocale(timeStyle: .none, dateStyle: .short, timeZone: TimeZone(secondsFromGMT: 0))
            ))
        }
        if let expirationDate = label.expirationDate {
            rows.append(.init(
                title: Texts_HomeView.sensorExpirationDate,
                value: expirationDate.toStringInUserLocale(timeStyle: .none, dateStyle: .short, timeZone: TimeZone(secondsFromGMT: 0))
            ))
        }

        return rows
    }

}

private extension DexcomSensorStatusIndicatorColor {
    var color: Color {
        switch self {
        case .green: return Color(.systemGreen)
        case .yellow: return ConstantsAppColors.warning
        case .orange: return Color(.systemOrange)
        case .red: return Color(.systemRed)
        }
    }
}

// MARK: - sensitivity picker

struct SensorNoiseSensitivitySelectionView: View {
    @State private var selectedSensitivity: SensorNoiseSensitivity

    private let initialSensitivity: SensorNoiseSensitivity
    let onSelect: (SensorNoiseSensitivity) -> Void
    @Environment(\.dismiss) private var dismiss

    /// Starts the picker on the sensitivity currently stored by the parent view.
    init(selectedSensitivity: SensorNoiseSensitivity, onSelect: @escaping (SensorNoiseSensitivity) -> Void) {
        self.initialSensitivity = selectedSensitivity
        self.onSelect = onSelect
        _selectedSensitivity = State(initialValue: selectedSensitivity)
    }

    var body: some View {
        List {
            Section {
                ForEach(SensorNoiseSensitivity.allCases, id: \.self) { sensitivity in
                    Button {
                        selectedSensitivity = sensitivity
                    } label: {
                        HStack {
                            Text(sensitivity.description)
                                .foregroundStyle(Color(.colorPrimary))

                            Spacer()

                            if selectedSensitivity == sensitivity {
                                Image(systemName: "checkmark")
                                    .foregroundStyle(.green)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            } footer: {
                Text(Texts_SettingsView.sensorNoiseSensitivityFooter)
            }
        }
        .navigationTitle(Texts_SettingsView.sensorNoiseSensitivity)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(Texts_Common.Ok) {
                    onSelect(selectedSensitivity)
                    dismiss()
                }
                .tint(ConstantsAppColors.toolbarAction)
                .disabled(selectedSensitivity == initialSensitivity)
            }
        }
    }
}

/// Complete value presentation derived from the current sensor and transmitter.
private struct SensorManagementState {
    let hasTransmitter: Bool
    let showsNoise: Bool
    let sensorID: String?
    let sensorStartDate: Date?
    let bannerTitle: String
    let dexcomConnectionMode: DexcomConnectionMode?
    let statusTitle: String
    let statusColor: Color
    let usesNormalStatusTextColor: Bool
    let sessionLifetimeString: String
    let sessionLifetimeColor: Color
    let sensorDetailsMessage: String
    let sensorInformationRows: [SensorManagementInformationRow]
    let startDateString: String
    let secondarySessionTitle: String
    let secondarySessionValue: String
    let secondarySessionColor: Color
    let remainingString: String
    let remainingColor: Color
    let noiseMeasurementsDetail: String?
    let expiryFooter: String?
    let showsRemainingRow: Bool
    let canStartSensor: Bool
    let canStopSensor: Bool
    let needsSensorStartTime: Bool
    let needsSensorStartCode: Bool
    let shouldWarnOnLargeCalibrationStep: Bool
    let sensorActionNote: String?
    let canCalibrate: Bool
    let isNativeG6: Bool

    var canEnterCalibration: Bool {
        DexcomG6InitialCalibrationPolicy.canEnterCalibration(
            canCalibrate: canCalibrate, hasReading: currentBgDisplay != nil, isNativeG6: isNativeG6
        )
    }
    let showCalibrationUnavailableRow: Bool
    let calibrationNote: String?
    let calibrationSummary: String
    let transmitterCalibrationStatus: CGMTransmitterCalibrationStatus?
    let hasCalibrationHistory: Bool
    let hasCalibrationData: Bool
    let shortTermNoise: Double?
    let longTermNoise: Double?
    let persistentNoise: Double?
    let noiseState: SensorNoiseState
    let currentBgDisplay: SensorManagementEnteredBgValue?
    let calibrationReadiness: CalibrationReadiness
    let allowableCalibrationBgRange: ClosedRange<Double>
    let currentCalibration: SensorManagementCalibrationDisplay?
    let calibrationHistory: [SensorManagementCalibrationDisplay]
}

private struct SensorManagementInformationRow: Identifiable {
    let title: String
    let value: String

    var id: String { title }
}

/// Presents the optional Dexcom G6 label and session metadata outside the main summary.
private struct SensorInformationView: View {
    let rows: [SensorManagementInformationRow]

    var body: some View {
        List {
            Section {
                ForEach(rows) { informationRow in
                    HStack {
                        Text(informationRow.title)
                            .foregroundStyle(Color(.colorPrimary))

                        Spacer()

                        Text(informationRow.value)
                            .foregroundStyle(Color(.colorSecondary))
                            .multilineTextAlignment(.trailing)
                    }
                }
            }
        }
        .ipadReadableContentWidth(860)
        .navigationTitle(Texts_HomeView.sensorInformationTitle)
        .navigationBarTitleDisplayMode(.inline)
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
    }
}

// MARK: - Sensor status shared by Devices, Sensor and the device screen

/// Where the running sensor session and its readings stand.
struct ActiveSensorStatus: Equatable {
    /// Without a reading for longer than this the card turns red. Home strikes the value through at the same age.
    static let staleAfter: TimeInterval = 11 * 60

    enum Phase: Equatable {
        case notStarted
        case warmingUp(until: Date)
        case waitingForFirstReading
        case reading(minutesAgo: Int)
        case silent(minutes: Int)
    }

    var startDate: Date?
    var expiryDate: Date?
    var warmupEnd: Date?
    var lastReadingAt: Date?

    func phase(at now: Date) -> Phase {
        guard let startDate else { return .notStarted }
        if let warmupEnd, now < warmupEnd { return .warmingUp(until: warmupEnd) }
        // A session gets the first-reading grace from its warm-up's end, a silent one counts from its last reading.
        guard let lastReadingAt else {
            let waited = now.timeIntervalSince(max(startDate, warmupEnd ?? startDate))
            return waited > Self.staleAfter ? .silent(minutes: Int(waited / 60)) : .waitingForFirstReading
        }
        let age = max(0, now.timeIntervalSince(lastReadingAt))
        return age > Self.staleAfter ? .silent(minutes: Int(age / 60)) : .reading(minutesAgo: Int(age / 60))
    }

    func isSilent(at now: Date) -> Bool {
        if case .silent = phase(at: now) { return true }
        return false
    }

    func remaining(at now: Date) -> TimeInterval? {
        expiryDate?.timeIntervalSince(now)
    }

    /// The part of the session that is left, 0 to 1.
    func remainingFraction(at now: Date) -> Double? {
        guard let startDate, let expiryDate, expiryDate > startDate else { return nil }
        return min(1, max(0, expiryDate.timeIntervalSince(now) / expiryDate.timeIntervalSince(startDate)))
    }

    /// Green, yellow in the last day, orange in the last half-day and red past the end, at the limits the home screen uses.
    func lifeColor(at now: Date) -> Color {
        guard let remaining = remaining(at: now) else { return ThemeColor.normal }
        if remaining < 0 { return ThemeColor.urgent }
        if remaining <= ConstantsHomeView.sensorProgressViewUrgentInMinutes * 60 { return ThemeColor.caution }
        if remaining <= ConstantsHomeView.sensorProgressViewWarningInMinutes * 60 { return ThemeColor.warning }
        return ThemeColor.normal
    }

    /// "Until 23 January, 20:18", or when the session ended.
    func endText(at now: Date) -> String? {
        guard let expiryDate else { return nil }
        let date = expiryDate.formatted(.dateTime.day().month(.wide).hour().minute())
        return String(format: expiryDate < now ? Texts_HomeView.sensorEndedFormat : Texts_HomeView.sensorUntilFormat, date)
    }
}

extension ActiveSensorStatus {
    /// Reads the current session. `bgReadingsAccessor` gives its newest reading.
    init(sensor: Sensor?, transmitter: CGMTransmitter?, bgReadingsAccessor: BgReadingsAccessor) {
        startDate = sensor?.startDate
        expiryDate = SensorExpirySnapshot.expiryDate(startDate: startDate, lifetimeDays: transmitter?.maxSensorAgeInDays() ?? 0)
        if let startDate, let minutes = transmitter?.warmupMinutes, minutes > 0 {
            warmupEnd = startDate.addingTimeInterval(minutes * 60)
        }
        lastReadingAt = sensor.flatMap { bgReadingsAccessor.last(forSensor: $0)?.timeStamp }
    }
}

extension CGMTransmitter {
    /// How long a new sensor warms up, or nil where the app does not know.
    var warmupMinutes: Double? {
        switch cgmTransmitterType().sensorType() {
        case .Dexcom:
            if cgmTransmitterType() == .dexcomG7 {
                return ConstantsMaster.minimumSensorWarmUpRequiredInMinutesDexcomG7
            }
            return isAnubisG6() ? ConstantsMaster.minimumSensorWarmUpRequiredInMinutesDexcomG6Anubis
                : ConstantsMaster.minimumSensorWarmUpRequiredInMinutesDexcomG5G6
        case .Medtrum:
            return nil
        case .Libre, .Sibionics2, .iCan, .aiDex, .anytime, .mq, .ottai, .careSensAir, .smartGuide, .sibionicsGs3China, .sibionicsGs1Pro:
            return sensorWarmupDurationInMinutes() ?? ConstantsMaster.minimumSensorWarmUpRequiredInMinutes
        }
    }
}

extension Sensor {
    /// The sensor's noise at the chosen sensitivity, as the Sensor screen shows it.
    var displayedNoiseState: SensorNoiseState {
        ConstantsSensorNoise.displayState(
            rawState: SensorNoiseState(rawValue: noiseStateRaw) ?? .collecting,
            shortTermNoise: shortTermNoise?.doubleValue,
            longTermNoise: longTermNoise?.doubleValue,
            sensitivity: UserDefaults.standard.sensorNoiseSensitivity
        )
    }
}

/// The days that are left, in a ring that empties with the sensor.
struct SensorLifeRing: View {
    let status: ActiveSensorStatus
    var now = Date()
    var diameter: CGFloat = 92

    var body: some View {
        let color = status.lifeColor(at: now)
        ZStack {
            Circle()
                .stroke(color.opacity(0.2), lineWidth: 8)
            if let fraction = status.remainingFraction(at: now) {
                Circle()
                    .trim(from: 0, to: fraction)
                    .stroke(color, style: StrokeStyle(lineWidth: 8, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            label
                .padding(12)
        }
        .frame(width: diameter, height: diameter)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var label: some View {
        if let remaining = status.remaining(at: now), status.startDate != nil {
            let isLastDay = abs(remaining) < 24 * 60 * 60
            let amount = Int(abs(remaining) / (isLastDay ? 3600 : 24 * 3600))
            VStack(spacing: -2) {
                Text(verbatim: "\(remaining < 0 ? "−" : "")\(amount)")
                    .font(.title.weight(.semibold))
                    .foregroundStyle(ConstantsAppColors.primaryText)
                Text(isLastDay ? Texts_HomeView.sensorHoursLeft : Texts_HomeView.sensorDaysLeft)
                    .font(.caption2)
                    .foregroundStyle(ConstantsAppColors.secondaryText)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.6)
        } else {
            Image(systemName: "sensor.tag.radiowaves.forward")
                .font(.title2)
                .foregroundStyle(ConstantsAppColors.secondaryText)
        }
    }
}

/// The dot and the words of the sensor's state: green with fresh readings, red without.
struct SensorStatusLine: View {
    let status: ActiveSensorStatus
    /// What the radio is doing, where the card belongs to a device.
    var connection: BluetoothPeripheralDisplayStatus?
    var now = Date()

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: "circle.fill")
                .font(.system(size: 8))
                .accessibilityHidden(true)
            Text(text)
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(color)
        .accessibilityElement(children: .combine)
    }

    private var color: Color {
        switch status.phase(at: now) {
        case .notStarted: return ConstantsAppColors.secondaryText
        case .warmingUp, .waitingForFirstReading: return ThemeColor.caution
        case .silent: return ThemeColor.urgent
        case .reading:
            switch connection {
            case .discovering, .connecting, .reconnecting: return ThemeColor.caution
            case .notScanning, .waitingForNextReading, .connected, nil: return ThemeColor.normal
            }
        }
    }

    private var text: String {
        switch status.phase(at: now) {
        case .notStarted:
            return Texts_HomeView.sensorManagementWaitingForSensorStart
        case let .warmingUp(until):
            let time = until.toStringInUserLocale(timeStyle: .short, dateStyle: .none)
            return "\(Texts_Common.sensorWarmingUp) · \(String(format: Texts_Common.sensorWarmupUntilFormat, time))"
        case .waitingForFirstReading:
            return Texts_Common.sensorWaitingForReading
        case let .silent(minutes):
            return String(format: Texts_HomeView.noReadingsForFormat, Double(minutes).minutesToDaysAndHours())
        case let .reading(minutes):
            let age = minutes < 1 ? Texts_HomeView.justNow : String(format: Texts_HomeView.minutesAgo, minutes)
            return String(format: Texts_HomeView.sensorReadingAgeFormat, connection?.compactStatusText ?? Texts_HomeView.sensorManagementStatusActive, age)
        }
    }
}

/// From the first day to the last, with a dot for today.
struct SensorLifeBar: View {
    let status: ActiveSensorStatus
    var now = Date()

    var body: some View {
        if let start = status.startDate, let end = status.expiryDate, let left = status.remainingFraction(at: now) {
            let color = status.lifeColor(at: now)
            VStack(spacing: 4) {
                GeometryReader { geometry in
                    let x = geometry.size.width * (1 - left)
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(ThemeColor.ink.opacity(0.14))
                            .frame(height: 7)
                        Capsule()
                            .fill(color)
                            .frame(width: max(7, x), height: 7)
                        Circle()
                            .fill(color)
                            .frame(width: 13, height: 13)
                            .overlay(Circle().strokeBorder(Color(.secondarySystemGroupedBackground), lineWidth: 1.5))
                            .offset(x: min(max(0, x - 6.5), geometry.size.width - 13))
                    }
                    .frame(maxHeight: .infinity)
                }
                .frame(height: 13)
                HStack {
                    Text(start.formatted(.dateTime.day().month(.abbreviated)))
                    Spacer()
                    Text(end.formatted(.dateTime.day().month(.abbreviated)))
                }
                .font(.caption)
                .foregroundStyle(ConstantsAppColors.secondaryText)
            }
            .accessibilityHidden(true)
        }
    }
}

/// The noise in a word, its line over six hours and the height from which it is too much.
struct SensorNoiseCard: View {
    static let period: TimeInterval = 6 * 60 * 60

    let state: SensorNoiseState
    let points: [SensorNoiseHistoryPoint]
    let sensitivity: SensorNoiseSensitivity
    var now = Date()

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(Texts_HomeView.sensorNoiseShort)
                    .font(.headline)
                    .foregroundStyle(Color(.colorPrimary))
                Text(state.localizedTitle)
                    .font(.headline)
                    .foregroundStyle(state.displayColor)
                Spacer(minLength: 4)
                Text(Texts_HomeView.lastSixHours)
                    .font(.footnote)
                    .foregroundStyle(Color(.colorSecondary))
            }
            if Self.values(of: points).count > 1 {
                Canvas { context, size in draw(context, size) }
                    .frame(height: 44)
                    .accessibilityHidden(true)
                HStack {
                    Text(now.addingTimeInterval(-Self.period).toStringInUserLocale(timeStyle: .short, dateStyle: .none))
                    Spacer()
                    Text(now.toStringInUserLocale(timeStyle: .short, dateStyle: .none))
                }
                .font(.caption)
                .foregroundStyle(Color(.colorSecondary))
                .accessibilityHidden(true)
            }
        }
        .padding(.vertical, 4)
    }

    private static func values(of points: [SensorNoiseHistoryPoint]) -> [(date: Date, noise: Double)] {
        points.compactMap { point in point.shortTermNoise.map { (point.timeStamp, $0) } }
    }

    private func draw(_ context: GraphicsContext, _ size: CGSize) {
        let values = Self.values(of: points)
        let limit = ConstantsSensorNoise.threshold(ConstantsSensorNoise.elevatedNoiseStandardDeviation, sensitivity: sensitivity)
        let top = max(limit * 1.4, (values.map(\.noise).max() ?? 0) * 1.1)
        func place(_ value: (date: Date, noise: Double)) -> CGPoint {
            let x = 1 - now.timeIntervalSince(value.date) / Self.period
            return CGPoint(x: 3 + (size.width - 6) * min(1, max(0, x)), y: size.height - 3 - (size.height - 6) * min(1, value.noise / top))
        }
        var limitLine = Path()
        let limitY = place((now, limit)).y
        limitLine.move(to: CGPoint(x: 0, y: limitY))
        limitLine.addLine(to: CGPoint(x: size.width, y: limitY))
        context.stroke(limitLine, with: .color(ThemeColor.caution), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))

        var line = Path()
        var previous: Date?
        for value in values {
            // A gap in the measurements stays a gap.
            if let previous, value.date.timeIntervalSince(previous) <= ConstantsSensorNoise.maximumPersistentEstimateGap {
                line.addLine(to: place(value))
            } else {
                line.move(to: place(value))
            }
            previous = value.date
        }
        context.stroke(line, with: .color(state.displayColor), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
        if let last = values.last {
            let point = place(last)
            context.fill(Path(ellipseIn: CGRect(x: point.x - 3, y: point.y - 3, width: 6, height: 6)), with: .color(state.displayColor))
        }
    }
}

/// One small figure of a sensor card: its name over its value.
struct SensorFactTile: View {
    let title: String
    let value: String
    var color = ConstantsAppColors.primaryText

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.caption)
                .foregroundStyle(ConstantsAppColors.secondaryText)
            Text(value)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(color)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.65)
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(ThemeColor.ink.opacity(0.07), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}
