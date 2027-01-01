//
//  BluetoothPeripheralDetailState.swift
//  xdrip
//
//  Created by Paul Plant on 19/6/26.
//  Copyright © 2026 Johan Degraeve. All rights reserved.
//

import AVFoundation
import CoreBluetooth
import CoreData
import SwiftUI
import UIKit
import UserNotifications
import os

enum SibionicsReadingAge {
    static func matchesActivePeripheral(viewedAddress: String, activeAddress: String?) -> Bool {
        guard let activeAddress, !activeAddress.isEmpty else { return false }
        return viewedAddress.caseInsensitiveCompare(activeAddress) == .orderedSame
    }

    static func detail(since timestamp: Date, now: Date) -> String {
        let seconds = max(0, now.timeIntervalSince(timestamp))
        if seconds < 60 {
            return String(format: Texts_BluetoothPeripheralView.sibionicsReadingAgeSecondsFormat, Int(seconds))
        }
        return String(format: Texts_BluetoothPeripheralView.sibionicsReadingAgeMinutesFormat, Int(seconds / 60))
    }

    static func nextRefreshInterval(since timestamp: Date, now: Date) -> TimeInterval {
        let seconds = max(0, now.timeIntervalSince(timestamp))
        let unit: TimeInterval = seconds < 60 ? 1 : 60
        let remainder = seconds.truncatingRemainder(dividingBy: unit)
        return unit - remainder
    }
}

/// Presentation and action state for one Bluetooth peripheral detail screen.
///
/// This class retains the established transmitter-specific logic while publishing value-based
/// sections and rows for SwiftUI. It also remains the delegate boundary for scan and connection
/// callbacks, which is why it inherits from `NSObject`.
final class BluetoothPeripheralDetailState: NSObject, ObservableObject {
    // MARK: - Published State

    @Published private(set) var sections: [BluetoothPeripheralDetailSection] = []
    /// The link and the session of the sensor that gives the readings; nil on the screen of any other device.
    @Published private(set) var sensorLink: BluetoothSensorLink?
    /// The group of rows that is open over the device screen. Alerts belong to the screen on top.
    @Published var openGroup: BluetoothPeripheralDetailGroup.Kind?
    @Published private(set) var connectButtonTitle = Texts_BluetoothPeripheralView.connect
    @Published private(set) var connectButtonIsEnabled = true
    @Published private(set) var connectButtonIsStopAction = false
    @Published private(set) var connectButtonTintColor = BluetoothPeripheralConnectButtonTintColor.green
    @Published private(set) var statusFooterText: String?
    @Published private(set) var statusFooterSystemImage: String?
    // Allows the status footer to show a warning without changing the banner status text.
    @Published private(set) var statusFooterIsWarning = false
    @Published private(set) var connectionStatus = BluetoothPeripheralDisplayStatus.notScanning
    /// True while the NFC scan of a Libre 2 is under way. Nothing is connecting or searching over Bluetooth then, and the screen says so.
    @Published private(set) var nfcScanIsRunning = false
    @Published private(set) var bluetoothAuthorization = CBManager.authorization
    @Published private(set) var connectionWaitStartedAt: Date?
    @Published private(set) var category = BluetoothPeripheralCategory.CGM
    @Published private(set) var canDeletePeripheral = false
    @Published var pendingAlert: BluetoothPeripheralDetailAlert?
    /// Set to present the camera for a Sibionics sensor label.
    @Published var sensorLabelScan: SensorLabelScanRequest?
    @Published var discoverySearchText = "" {
        didSet {
            if discoverySearchText != oldValue {
                refresh()
            }
        }
    }

    // MARK: - Dependencies

    private var bluetoothPeripheral: BluetoothPeripheral?
    private let expectedBluetoothPeripheralType: BluetoothPeripheralType
    /// True on the add screen of the international GS3 (a Sibionics 1 with the GS3 switch set before it connects).
    private let addsSibionicsGs3: Bool
    private let dexcomAddConfiguration: DexcomAddConfiguration?
    private let coreDataManager: CoreDataManager
    private weak var bluetoothPeripheralManager: BluetoothPeripheralManaging?
    private weak var sensorProvider: ActiveSensorProviding?
    private let bgReadingsAccessor: BgReadingsAccessor
    private let closeDetailView: () -> Void
    private let presentLibre3Setup: () -> Void
    private let presentTextEntryView: (BluetoothPeripheralTextEntry) -> Void
    private let presentSelectionListView: (BluetoothPeripheralSelectionList) -> Void
    private let presentReadSuccessView: (TransmitterReadSuccessDisplay, String) -> Void
    private let presentSignalStrengthView: (BluetoothPeripheral) -> Void
    private let presentBatteryHistoryView: (NSManagedObjectID) -> Void

    /// The add screen lists the nearby sensors while scanning for a type that offers a discovery list.
    var shouldShowDiscoveryList: Bool {
        expectedBluetoothPeripheralType.offersDiscoveryList && bluetoothPeripheral == nil && isScanning
    }

    private var filteredDiscoveredDevices: [BluetoothPeripheralScanResult] {
        discoveredDevices.values
            .filter {
                Sibionics2DeviceIdentity.matchesSearch(name: $0.name, query: discoverySearchText)
            }
            .sorted {
                if $0.rssi == $1.rssi {
                    return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
                }
                return $0.rssi > $1.rssi
            }
    }

    func directWatchSetup(using watchManager: WatchManager?) -> DirectWatchDetailSetup? {
        DirectWatchDetailSetup.resolve(for: bluetoothPeripheral, manager: bluetoothPeripheralManager,
                                       deviceName: screenTitle, watchManager: watchManager)
    }

    var onlineHelpTopic: OnlineHelpTopic {
        expectedBluetoothPeripheralType.onlineHelpTopic
    }

    // MARK: - Working State

    private var transmitterIdTempValue: String?
    /// The transmitter that scans for the new device and holds the offered peripherals.
    private weak var discoveryTransmitter: BluetoothTransmitter?
    private var discoveredDevices = [String: BluetoothPeripheralScanResult]()
    private var selectedDiscoveredDeviceIdentifier: String?
    /// The Anytime box code typed or scanned on the add screen, handed to the sensor picked afterwards.
    private var anytimeAddScreenCode: (calibration: AnytimeQrCalibration, atMs: Int64)?
    // Keep the selected UUID if the user retries this scan from the detail screen.
    private var selectedHeartbeatPeripheralID: UUID?
    private var dexcomG6BluetoothSlot: DexcomG6BluetoothSlot
    private var dexcomG7BluetoothSlot: DexcomG7BluetoothSlot
    private var isScanning = false
    private var nfcScanNeeded = false
    private var nfcScanSuccessful = false
    // Takes priority over saved connection history when this screen starts a fresh wait.
    private var explicitlyStartedScanAt: Date?
    private var previousScanningResult: BluetoothTransmitter.startScanningResult?
    private var cachedTransmitterReadSuccessDisplay: TransmitterReadSuccessDisplay?
    private var cachedTransmitterReadSuccessSummaryText: String?
    private var cachedTransmitterReadSuccessSummaryIndicatorColor: Color?
    private var transmitterReadSuccessTimer: Timer?
    private var sibionicsReadingAgeTimer: Timer?
    private var sibionicsReadingAgeTimerTimestamp: Date?
    private var sibionicsLastReadingTimestamp: Date?
    private var nextSensorRefreshTimer: Timer?
    private var signalStrengthTimer: Timer?
    private var signalStrengthVisible = false
    private var didAddObservers = false
    private var libre3Observer: NSObjectProtocol?
    private var receiverIDCopiedAt: Date?
    /// The NFC session that activates a new Libre sensor, kept alive while the sheet is up.
    private var libreSensorActivator: AnyObject?
    private var libreActivationInProgress = false
    private var didStart = false
    private let librePairing: LibreSetupPairing?

    private var libre2Pairing: Libre2NFCSetupPairing? {
        guard case .libre2(let pairing) = librePairing else { return nil }
        return pairing
    }

    private var webOOPSettingsSectionIsShown = false
    private var nonFixedSettingsSectionIsShown = false
    private var webOOPAndNonFixedSlopeVisibilityIsKnown = false

    private let log = OSLog(subsystem: ConstantsLog.subSystem, category: ConstantsLog.categoryBluetoothPeripheralViewController)
    private let m5StackRotationStrings = ["0", "90", "180", "270"]
    private let m5StackBrightnessStrings = ["0", "10", "20", "30", "40", "50", "60", "70", "80", "90", "100"]

    var bluetoothAccessIsBlocked: Bool {
        bluetoothAuthorization == .denied || bluetoothAuthorization == .restricted
    }

    var bluetoothAccessInstructions: String {
        if bluetoothAuthorization == .restricted {
            return Texts_BluetoothPeripheralView.bluetoothAccessRestrictedInstructions
        }
        return String(format: Texts_BluetoothPeripheralView.bluetoothAccessInstructions, ConstantsHomeView.applicationName)
    }

    init(
        bluetoothPeripheral: BluetoothPeripheral?,
        expectedBluetoothPeripheralType: BluetoothPeripheralType,
        dexcomConfiguration: DexcomAddConfiguration? = nil,
        librePairing: LibreSetupPairing? = nil,
        coreDataManager: CoreDataManager,
        bluetoothPeripheralManager: BluetoothPeripheralManaging,
        sensorProvider: ActiveSensorProviding?,
        closeDetailView: @escaping () -> Void,
        presentTextEntryView: @escaping (BluetoothPeripheralTextEntry) -> Void,
        presentSelectionListView: @escaping (BluetoothPeripheralSelectionList) -> Void,
        presentReadSuccessView: @escaping (TransmitterReadSuccessDisplay, String) -> Void,
        presentBatteryHistoryView: @escaping (NSManagedObjectID) -> Void,
        presentSignalStrengthView: @escaping (BluetoothPeripheral) -> Void,
        presentLibre3Setup: @escaping () -> Void = {},
        addsSibionicsGs3: Bool = false
    ) {
        self.bluetoothPeripheral = bluetoothPeripheral
        self.expectedBluetoothPeripheralType = expectedBluetoothPeripheralType
        self.addsSibionicsGs3 = addsSibionicsGs3
        self.dexcomAddConfiguration = dexcomConfiguration
        self.librePairing = librePairing
        self.coreDataManager = coreDataManager
        self.bluetoothPeripheralManager = bluetoothPeripheralManager
        self.sensorProvider = sensorProvider
        self.bgReadingsAccessor = BgReadingsAccessor(coreDataManager: coreDataManager)
        self.closeDetailView = closeDetailView
        self.presentTextEntryView = presentTextEntryView
        self.presentSelectionListView = presentSelectionListView
        self.presentReadSuccessView = presentReadSuccessView
        self.presentBatteryHistoryView = presentBatteryHistoryView
        self.presentSignalStrengthView = presentSignalStrengthView
        self.presentLibre3Setup = presentLibre3Setup
        // New Dexcom devices already have their identifier from the setup screen.
        self.transmitterIdTempValue = bluetoothPeripheral?.blePeripheral.transmitterId ?? dexcomConfiguration?.transmitterID
        self.dexcomG6BluetoothSlot = (bluetoothPeripheral as? DexcomG5)?
            .resolvedDexcomG6BluetoothSlot() ?? dexcomConfiguration?.g6BluetoothSlot ?? .defaultSlot
        self.dexcomG7BluetoothSlot = (bluetoothPeripheral as? DexcomG7)?
            .resolvedDexcomG7BluetoothSlot() ?? dexcomConfiguration?.g7BluetoothSlot ?? .defaultSlot

        super.init()

        configureTransmitterDelegates()
        refresh()
    }

    deinit {
        stop()
        reassignTransmitterDelegatesToBluetoothPeripheralManager()
    }

    var screenTitle: String {
        switch expectedBluetoothPeripheralType {
        case .M5StackType:
            return Texts_M5StackView.m5StackViewscreenTitle
        case .M5StickCType:
            return Texts_M5StackView.m5StickCViewscreenTitle
        case .DexcomType, .DexcomG7Type:
            return dexcomTitle
        case .Libre3Type:
            return (bluetoothPeripheral as? Libre3)?.productName ?? expectedBluetoothPeripheralType.bluetoothPeripheralDisplayTitle
        case .Libre2Type, .Libre2Gen2Type:
            return (bluetoothPeripheral as? Libre2)?.productName ?? expectedBluetoothPeripheralType.bluetoothPeripheralDisplayTitle
        case .Sibionics1Type where isInternationalSibionicsGs3:
            return CGMSibionics2Transmitter.gs3ProductName
        default:
            return expectedBluetoothPeripheralType.bluetoothPeripheralDisplayTitle
        }
    }

    /// Uses the saved identifier or discovered Bluetooth name to replace the family-wide setup
    /// title with the real Dexcom product name once enough information is available.
    var dexcomTitle: String {
        switch expectedBluetoothPeripheralType {
        case .DexcomType:
            return DexcomProductNameResolver.title(
                transmitterType: .dexcom,
                transmitterID: bluetoothPeripheral?.blePeripheral.transmitterId,
                bluetoothName: bluetoothPeripheral?.blePeripheral.name,
                isAnubis: (bluetoothPeripheral as? DexcomG5)?.isAnubis == true
            ) ?? expectedBluetoothPeripheralType.bluetoothPeripheralDisplayTitle

        case .DexcomG7Type:
            return DexcomProductNameResolver.title(
                transmitterType: .dexcomG7,
                transmitterID: bluetoothPeripheral?.blePeripheral.transmitterId,
                bluetoothName: bluetoothPeripheral?.blePeripheral.name
            ) ?? expectedBluetoothPeripheralType.bluetoothPeripheralDisplayTitle

        default:
            return expectedBluetoothPeripheralType.bluetoothPeripheralDisplayTitle
        }
    }

    var displayTitle: String {
        if let alias = bluetoothPeripheral?.blePeripheral.alias, !alias.isEmpty {
            return alias
        }

        return bluetoothPeripheral?.blePeripheral.name ?? screenTitle
    }

    var statusFooterSymbolColor: Color {
        guard let useOtherApp = dexcomUseOtherAppForStatusFooter() else {
            return ConstantsUI.listSectionFooterTextColor
        }
        return DexcomConnectionMode(useOtherApp: useOtherApp).color
    }

    func start() {
        // Match the EmaLink/OrangeLink device screens in RileyLinkKit by requesting one fresh
        // battery value whenever this detail screen appears. There is deliberately no polling
        // timer because the battery changes slowly and unsupported heartbeat devices stay silent.
        updateGenericHeartbeatBatteryLevel()
        refreshLibre2ConnectionIfNeeded()

        guard !didStart else {
            refresh()
            return
        }

        didStart = true
        addObserversIfNeeded()
        updateTransmitterReadSuccess()
        startTransmitterReadSuccessTimer()

        if bluetoothPeripheral == nil, expectedBluetoothPeripheralType.needsTransmitterId(), transmitterIdTempValue == nil {
            DispatchQueue.main.async { [weak self] in
                self?.requestTransmitterId()
            }
        }

        if case .libre3 = librePairing {
            // Start after navigation has dismissed NFC setup and stopped the previous detail view.
            // Like Libre 2's NFC completion, this proceeds directly to BLE without another tap.
            DispatchQueue.main.async { [weak self] in
                guard let self, let manager = self.bluetoothPeripheralManager else { return }
                // Recovery belongs to the saved sensor, even if its old connection is still active.
                if let record = try? Libre3CredentialStore().pending(),
                   let existing = manager.getBluetoothPeripherals().first(where: {
                       $0.bluetoothPeripheralType() == .Libre3Type &&
                           $0.blePeripheral.sensorSerialNumber == record.serial
                   }) {
                    self.bluetoothPeripheral = existing
                }
                guard CBManager.authorization != .denied,
                      CBManager.authorization != .restricted,
                      self.canActivateCurrentPeripheral() else {
                    self.refresh()
                    return
                }
                self.explicitlyStartedScanAt = Date()
                if let existing = self.bluetoothPeripheral {
                    // NFC refreshed the PIN and session key. Recreate the transmitter with those
                    // credentials while retaining the same Core Data peripheral and sensor entry.
                    manager.setBluetoothTransmitterToNil(forBluetoothPeripheral: existing)
                    manager.setConnectionEnabled(true, for: existing)
                    if let transmitter = manager.getBluetoothTransmitter(for: existing, createANewOneIfNecesssary: true) {
                        transmitter.bluetoothTransmitterDelegate = self
                        self.configureSpecificDelegate(for: transmitter)
                        transmitter.connect()
                    }
                    self.refresh()
                } else {
                    self.scanForBluetoothPeripheral(type: .Libre3Type)
                }
            }
        }

        if let pairing = libre2Pairing {
            // Complete the Bluetooth handoff after the NFC setup view has closed.
            DispatchQueue.main.async { [weak self] in
                guard let self, let manager = self.bluetoothPeripheralManager,
                      CBManager.authorization != .denied, CBManager.authorization != .restricted,
                      self.canActivateCurrentPeripheral() else { return }
                self.explicitlyStartedScanAt = Date()
                if let existing = self.bluetoothPeripheral {
                    manager.setBluetoothTransmitterToNil(forBluetoothPeripheral: existing)
                    manager.setConnectionEnabled(true, for: existing)
                    if let transmitter = manager.getBluetoothTransmitter(for: existing, createANewOneIfNecesssary: true) as? CGMLibre2Transmitter {
                        transmitter.bluetoothTransmitterDelegate = self
                        self.configureSpecificDelegate(for: transmitter)
                        transmitter.prepareForBLEConnection(pairing: pairing)
                        transmitter.connect()
                    }
                    self.refresh()
                } else {
                    self.scanForBluetoothPeripheral(type: self.expectedBluetoothPeripheralType)
                }
            }
        }

        refresh()
    }

    /// A Libre 2 that has been waiting for a connection for a minute asks iOS for it again when its screen opens. What the screen used to start (the scan
    /// of the first connect) only runs while the app is in front, so this also keeps the connection from depending on the screen being open.
    private func refreshLibre2ConnectionIfNeeded() {
        guard let libre2 = bluetoothPeripheral as? Libre2, libre2.blePeripheral.shouldconnect,
              let transmitter = bluetoothPeripheralManager?.getBluetoothTransmitter(for: libre2, createANewOneIfNecesssary: false) as? CGMLibre2Transmitter else { return }
        transmitter.refreshConnectionIfNeeded(reason: "device screen opened")
    }

    func stop() {
        didStart = false
        sibionicsReadingAgeTimer?.invalidate()
        sibionicsReadingAgeTimer = nil
        sibionicsReadingAgeTimerTimestamp = nil
        nextSensorRefreshTimer?.invalidate()
        nextSensorRefreshTimer = nil
        setSignalStrengthVisible(false)
        stopTransmitterReadSuccessTimer()
        removeObserversIfNeeded()
        bluetoothPeripheralManager?.stopScanningForNewDevice()
        discoveredDevices.removeAll()
        selectedDiscoveredDeviceIdentifier = nil
        discoveryTransmitter = nil
        UIApplication.shared.isIdleTimerDisabled = false
    }

    /// The device screen and its groups share this state, and one appears before the other disappears.
    private var screensOnShow = 0

    func screenAppeared() {
        screensOnShow += 1
        start()
        setSignalStrengthVisible(true)
    }

    func screenDisappeared() {
        screensOnShow = max(0, screensOnShow - 1)
        if screensOnShow == 0 { stop() }
    }

    func refresh() {
        // NFC success does not mean Bluetooth access is enabled. Check permission before
        // showing the connection state, including when returning from iOS Settings.
        bluetoothAuthorization = CBManager.authorization
        let connectButtonState = makeConnectButtonState()
        let newConnectionStatus = makeConnectionDisplayStatus()

        connectButtonTitle = connectButtonState.title
        connectButtonIsEnabled = connectButtonState.isEnabled
        connectButtonIsStopAction = connectButtonState.isStopAction
        connectButtonTintColor = connectButtonState.tintColor
        let activationBlockedMessage = activationBlockedFooterMessageForCurrentPeripheral()
        // Permission instructions replace the usual footer while Bluetooth access is blocked.
        statusFooterText = bluetoothAccessIsBlocked ? bluetoothAccessInstructions : makeStatusFooterText(activationBlockedMessage: activationBlockedMessage)
        statusFooterSystemImage = bluetoothAccessIsBlocked ? nil : makeStatusFooterSystemImage(activationBlockedMessage: activationBlockedMessage)
        statusFooterIsWarning = !bluetoothAccessIsBlocked && activationBlockedMessage != nil
        updateConnectionWaitStartedAt(for: newConnectionStatus)
        connectionStatus = newConnectionStatus
        category = expectedBluetoothPeripheralType.category()
        canDeletePeripheral = bluetoothPeripheral != nil
        sections = makeSections()
        sensorLink = makeSensorLink()
        scheduleSibionicsReadingAgeRefresh()
        scheduleNextSensorRefresh()
    }

    private func scheduleSibionicsReadingAgeRefresh() {
        guard didStart, let timestamp = sibionicsLastReadingTimestamp,
              expectedBluetoothPeripheralType.isSibionics else {
            sibionicsReadingAgeTimer?.invalidate()
            sibionicsReadingAgeTimer = nil
            sibionicsReadingAgeTimerTimestamp = nil
            return
        }
        if sibionicsReadingAgeTimer?.isValid == true,
           sibionicsReadingAgeTimerTimestamp == timestamp { return }
        sibionicsReadingAgeTimer?.invalidate()
        sibionicsReadingAgeTimer = nil
        let interval = SibionicsReadingAge.nextRefreshInterval(since: timestamp, now: Date())
        let timer = Timer(timeInterval: interval, repeats: false) { [weak self] _ in
            self?.sibionicsReadingAgeTimer = nil
            self?.sibionicsReadingAgeTimerTimestamp = nil
            self?.refresh()
        }
        sibionicsReadingAgeTimer = timer
        sibionicsReadingAgeTimerTimestamp = timestamp
        RunLoop.main.add(timer, forMode: .common)
    }

    func connectButtonTapped() {
        connectButtonHandler()
        refresh()
    }

    // MARK: - Link of the current sensor

    private func makeSensorLink() -> BluetoothSensorLink? {
        guard category == .CGM, let bluetoothPeripheral, bluetoothPeripheral.blePeripheral.shouldconnect, !isNextSensor,
              let sensor = sensorProvider?.activeSensor,
              let transmitter = bluetoothPeripheralManager?.getBluetoothTransmitter(for: bluetoothPeripheral, createANewOneIfNecesssary: false),
              let cgmTransmitter = transmitter as? CGMTransmitter else { return nil }
        let isMgDl = UserDefaults.standard.bloodGlucoseUnitIsMgDl
        let isSibionics = [.Sibionics1Type, .Sibionics2Type].contains(expectedBluetoothPeripheralType)
        return BluetoothSensorLink(
            status: ActiveSensorStatus(sensor: sensor, transmitter: cgmTransmitter, bgReadingsAccessor: bgReadingsAccessor),
            lastReading: bgReadingsAccessor.last(forSensor: sensor).map {
                String(format: Texts_BluetoothPeripheralView.lastReadingFormat,
                       "\($0.finalValue.mgDlToMmolAndToString(mgDl: isMgDl)) \(isMgDl ? Texts_Common.mgdl : Texts_Common.mmol)",
                       $0.timeStamp.toStringInUserLocale(timeStyle: .short, dateStyle: Calendar.current.isDateInToday($0.timeStamp) ? .none : .short))
            },
            signal: transmitter.signalStrength.flatMap { $0.isCurrent() ? $0.band : nil },
            reportsLinkProblems: isSibionics,
            lastLinkProblemAt: isSibionics ? Sibionics2DeviceStatus.lastLinkProblem(for: bluetoothPeripheral.blePeripheral.address)?.date : nil,
            bluetoothIsOn: !transmitter.isBluetoothPoweredOff,
            canReconnect: reconnectStep(for: transmitter) != nil
        )
    }

    private enum ReconnectStep { case askAgain, dropLink, libre2 }

    /// What "Connect again" can do without a new pairing. A sensor whose link is up stays connected, apart from Sibionics, which
    /// takes a new connection without losing anything.
    private func reconnectStep(for transmitter: BluetoothTransmitter) -> ReconnectStep? {
        if transmitter is CGMLibre2Transmitter { return .libre2 }
        if transmitter.getConnectionStatus() == .connected {
            return transmitter is CGMSibionics2Transmitter ? .dropLink : nil
        }
        return expectedBluetoothPeripheralType.needsNFCScanToConnect() ? nil : .askAgain
    }

    /// Asks for the connection again. The sensor, its session and its settings stay as they are.
    func reconnectButtonTapped() {
        guard let bluetoothPeripheral, !bluetoothAccessIsBlocked,
              let transmitter = bluetoothPeripheralManager?.getBluetoothTransmitter(for: bluetoothPeripheral, createANewOneIfNecesssary: false),
              let step = reconnectStep(for: transmitter) else { return }
        trace("user asked to connect again", log: log, category: ConstantsLog.categoryBluetoothPeripheralViewController, type: .info)
        switch step {
        case .libre2: (transmitter as? CGMLibre2Transmitter)?.refreshConnectionIfNeeded(reason: "user asked")
        case .askAgain: transmitter.connect()
        // The transmitter connects again by itself after the link has ended.
        case .dropLink: transmitter.disconnect()
        }
        refresh()
    }

    func deleteButtonTapped() {
        guard let bluetoothPeripheral = bluetoothPeripheral else { return }
        if (bluetoothPeripheral is Libre2 || bluetoothPeripheral is Libre3),
           DirectWatchSettings.requiresLibreReturnBeforePhoneConnection {
            pendingAlert = BluetoothPeripheralDetailAlert(
                title: TextsDirectWatch.title,
                message: TextsDirectWatch.switchBackBeforeConnecting
            )
            return
        }

        let bluetoothPeripheralName = bluetoothPeripheral.blePeripheral.alias.map {
            Texts_BluetoothPeripheralView.bluetoothPeripheralAlias + " " + $0
        } ?? bluetoothPeripheral.blePeripheral.name

        pendingAlert = BluetoothPeripheralDetailAlert(
            title: Texts_Common.delete,
            message: Texts_BluetoothPeripheralView.confirmDeletionBluetoothPeripheral + " " + bluetoothPeripheralName + "?",
            primaryButtonTitle: Texts_Common.delete,
            primaryAction: { [weak self] in
                self?.delete(bluetoothPeripheral: bluetoothPeripheral)
            },
            secondaryButtonTitle: Texts_Common.Cancel
        )
    }

    func presentTextEntry(_ textEntry: BluetoothPeripheralTextEntry) {
        presentTextEntryView(textEntry)
    }

    func select(row: BluetoothPeripheralDetailRow) {
        row.action?()
    }

    func setToggle(row: BluetoothPeripheralDetailRow, isOn: Bool) {
        row.toggle?.setValue(isOn)
    }

    private func makeSections() -> [BluetoothPeripheralDetailSection] {
        var sections = [BluetoothPeripheralDetailSection]()

        sections.append(BluetoothPeripheralDetailSection(
            id: "bluetooth",
            title: Texts_SettingsView.m5StackSectionTitleBluetooth,
            rows: makeBluetoothRows()
        ))

        if let nextSensorSection = makeNextSensorSection() {
            sections.append(nextSensorSection)
        }

        if shouldShowDiscoveryList {
            sections.append(makeDiscoverySection())
        }

        // Shown while adding the device too: a new sensor is started before it is connected.
        if let libreActivationSection = makeLibreActivationSection() {
            sections.append(libreActivationSection)
        }

        // Shown while adding the device too: the sensor's keys have to be imported before it can be found.
        if bluetoothPeripheral == nil, expectedBluetoothPeripheralType == .ottaiType {
            sections.append(makeOttaiMaterialAddSection())
        }

        // Shown while adding an Anytime sensor too: a CT4's box code is used from the first connection.
        if bluetoothPeripheral == nil, expectedBluetoothPeripheralType == .anytimeType {
            sections.append(makeAnytimeCodeAddSection())
        }

        guard bluetoothPeripheral != nil else {
            if let dexcomG6BluetoothSlotSection = makeDexcomG6BluetoothSlotSection() {
                sections.append(dexcomG6BluetoothSlotSection)
            }
            if expectedBluetoothPeripheralType == .DexcomG7Type,
               let dexcomAddConfiguration,
               !dexcomAddConfiguration.useOtherApp {
                sections.append(makeDexcomG7BluetoothSlotSection(dexcomG7: nil))
            }
            return sections
        }

        if let webOOPSection = makeWebOOPSection() {
            sections.append(webOOPSection)
        }

        if let nonFixedCalibrationSection = makeNonFixedCalibrationSection() {
            sections.append(nonFixedCalibrationSection)
        }

        sections.append(contentsOf: makePeripheralSpecificSections())

        return sections
    }

    // MARK: - Next sensor (docs/next-sensor.md)

    /// This screen's sensor waits next to the current one.
    private var isNextSensor: Bool {
        bluetoothPeripheral.map { isNextSensorEntry($0) } ?? false
    }

    private func isNextSensorEntry(_ peripheral: BluetoothPeripheral) -> Bool {
        bluetoothPeripheralManager?.getNextSensor()?.blePeripheral.address == peripheral.blePeripheral.address
    }

    /// Connecting this screen's sensor now would make it the next one, not the current one.
    private var canBecomeNextSensor: Bool {
        bluetoothPeripheral?.blePeripheral.shouldconnect != true
            && bluetoothPeripheralManager?.canUseAsNextSensor(expectedBluetoothPeripheralType) == true
    }

    /// The next sensor's readings do not reach this screen by themselves, so it looks again every few seconds.
    private func scheduleNextSensorRefresh() {
        nextSensorRefreshTimer?.invalidate()
        nextSensorRefreshTimer = nil
        guard didStart, isNextSensor else { return }
        let timer = Timer(timeInterval: 15, repeats: false) { [weak self] _ in
            self?.refresh()
        }
        nextSensorRefreshTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func makeNextSensorSection() -> BluetoothPeripheralDetailSection? {
        guard isNextSensor, let manager = bluetoothPeripheralManager else { return nil }
        let latest = NextSensorStore.shared.state?.latest
        let isMgDl = UserDefaults.standard.bloodGlucoseUnitIsMgDl
        let unit = isMgDl ? Texts_Common.mgdl : Texts_Common.mmol
        let latestText = latest.map { reading -> String in
            "\(reading.mgDl.mgDlToMmolAndToString(mgDl: isMgDl)) \(unit), \(SibionicsReadingAge.detail(since: reading.timeStamp, now: Date()))"
        } ?? Texts_BluetoothPeripheralView.nextSensorWaiting
        var rows = [row(id: "next-sensor-reading", title: Texts_BluetoothPeripheralView.nextSensorLatestReading, detail: latestText)]
        if let difference = nextSensorDifference(latest) {
            let value = isMgDl ? String(format: "%+.0f", difference) : String(format: "%+.1f", difference.mgDlToMmol())
            rows.append(row(id: "next-sensor-difference", title: Texts_BluetoothPeripheralView.nextSensorDifference,
                            detail: "\(value) \(unit)"))
        }
        rows.append(toggleRow(id: "next-sensor-auto", title: Texts_BluetoothPeripheralView.nextSensorSwitchAutomatically,
                              isOn: manager.switchesToNextSensorAutomatically) { [weak self] isOn in
            self?.bluetoothPeripheralManager?.setSwitchesToNextSensorAutomatically(isOn)
            self?.refresh()
        })
        rows.append(row(id: "next-sensor-switch", title: Texts_BluetoothPeripheralView.nextSensorSwitchNow, showsDisclosure: true,
                        action: { [weak self] in
            self?.confirmSwitchToNextSensor()
        }))
        return BluetoothPeripheralDetailSection(id: "next-sensor", title: Texts_BluetoothPeripheralView.nextSensorSectionTitle,
                                                footer: Texts_BluetoothPeripheralView.nextSensorFooter, rows: rows)
    }

    /// The next sensor's value minus the current sensor's, in mg/dL, while both are recent.
    private func nextSensorDifference(_ latest: NextSensorReading?) -> Double? {
        guard let latest, Date().timeIntervalSince(latest.timeStamp) <= NextSensorPolicy.recentReading,
              let current = bgReadingsAccessor.last(forSensor: nil), current.finalValue > 0,
              abs(current.timeStamp.timeIntervalSince(latest.timeStamp)) <= 5 * 60 else { return nil }
        return latest.mgDl - current.finalValue
    }

    private func connectAsNextSensor(_ peripheral: BluetoothPeripheral) {
        explicitlyStartedScanAt = Date()
        bluetoothPeripheralManager?.useAsNextSensor(peripheral)
        if let transmitter = bluetoothPeripheralManager?.getBluetoothTransmitter(for: peripheral, createANewOneIfNecesssary: false) {
            transmitter.bluetoothTransmitterDelegate = self
            configureSpecificDelegate(for: transmitter)
        }
    }

    private func confirmStopNextSensor() {
        pendingAlert = BluetoothPeripheralDetailAlert(
            title: Texts_BluetoothPeripheralView.confirmDisconnectTitle,
            message: Texts_BluetoothPeripheralView.nextSensorConfirmDisconnect,
            primaryButtonTitle: Texts_BluetoothPeripheralView.disconnect,
            primaryAction: { [weak self] in
                guard let self, let peripheral = self.bluetoothPeripheral else { return }
                self.disconnect(bluetoothPeripheral: peripheral, userInitiated: true)
            },
            secondaryButtonTitle: Texts_Common.Cancel
        )
    }

    private func confirmSwitchToNextSensor() {
        pendingAlert = BluetoothPeripheralDetailAlert(
            title: Texts_BluetoothPeripheralView.nextSensorSwitchNow,
            message: Texts_BluetoothPeripheralView.nextSensorSwitchConfirm,
            primaryButtonTitle: Texts_BluetoothPeripheralView.nextSensorSwitchButton,
            primaryAction: { [weak self] in
                self?.bluetoothPeripheralManager?.switchToNextSensorNow()
                self?.refresh()
            },
            secondaryButtonTitle: Texts_Common.Cancel
        )
    }

    // MARK: - Libre sensor activation

    /// Device types that read FreeStyle Libre 1 / Libre 2 sensors. Libre 3 starts sensors in its own setup.
    static func supportsLibreSensorActivation(_ type: BluetoothPeripheralType) -> Bool {
        switch type {
        case .Libre2Type, .MiaoMiaoType, .BubbleType: return true
        default: return false
        }
    }

    private func makeLibreActivationSection() -> BluetoothPeripheralDetailSection? {
        #if canImport(CoreNFC)
        guard Self.supportsLibreSensorActivation(expectedBluetoothPeripheralType), LibreSensorActivator.isAvailable else { return nil }
        return BluetoothPeripheralDetailSection(
            id: "libre-activation",
            title: TextsLibreNFC.activationSectionTitle,
            rows: [row(
                id: "libre-activation-start",
                title: TextsLibreNFC.activationRow,
                detail: libreActivationInProgress ? TextsLibreNFC.activationInProgress : nil,
                showsDisclosure: true,
                isEnabled: !libreActivationInProgress,
                action: { [weak self] in
                    self?.confirmLibreSensorActivation()
                }
            )]
        )
        #else
        return nil
        #endif
    }

    private func confirmLibreSensorActivation() {
        pendingAlert = BluetoothPeripheralDetailAlert(
            title: TextsLibreNFC.activationConfirmTitle,
            message: TextsLibreNFC.activationConfirmMessage,
            primaryButtonTitle: TextsLibreNFC.activationConfirmButton,
            primaryAction: { [weak self] in
                self?.startLibreSensorActivation()
            },
            secondaryButtonTitle: Texts_Common.Cancel
        )
    }

    private func startLibreSensorActivation() {
        #if canImport(CoreNFC)
        guard !libreActivationInProgress else { return }
        let activator = LibreSensorActivator()
        libreSensorActivator = activator
        libreActivationInProgress = true
        trace("user started Libre sensor activation", log: log, category: ConstantsLog.categoryBluetoothPeripheralViewController, type: .info)
        refresh()
        // Let the confirmation alert close before the system NFC sheet appears.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            activator.start { outcome in
                self?.libreSensorActivationFinished(outcome)
            }
        }
        #endif
    }

    #if canImport(CoreNFC)
    private func libreSensorActivationFinished(_ outcome: LibreSensorActivator.Outcome) {
        libreSensorActivator = nil
        libreActivationInProgress = false
        refresh()

        switch outcome {
        case .activated(let serialNumber, let sensorType):
            var message = String(format: TextsLibreNFC.activationSucceededMessage, sensorType, serialNumber ?? "")
            // A Libre 2 being added still needs its streaming scan; a bridge reads the sensor itself.
            let offersConnect = expectedBluetoothPeripheralType == .Libre2Type && bluetoothPeripheral == nil
            message += "\n\n" + (expectedBluetoothPeripheralType == .Libre2Type
                ? TextsLibreNFC.activationSucceededConnectHint
                : TextsLibreNFC.activationSucceededBridgeHint)
            pendingAlert = BluetoothPeripheralDetailAlert(
                title: TextsLibreNFC.activationSucceededTitle,
                message: message,
                primaryButtonTitle: offersConnect ? TextsLibreNFC.activationConnectButton : Texts_Common.Ok,
                primaryAction: offersConnect ? { [weak self] in
                    // The NFC sheet needs a moment to close before the streaming scan opens a new one.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self?.connectButtonTapped() }
                } : nil,
                secondaryButtonTitle: offersConnect ? Texts_Common.Cancel : nil
            )
        case .alreadyStarted(let state):
            pendingAlert = BluetoothPeripheralDetailAlert(
                title: TextsLibreNFC.activationAlreadyStartedTitle,
                message: String(format: TextsLibreNFC.activationAlreadyStartedMessage, state.translatedDescription)
            )
        case .unsupported(let reason):
            pendingAlert = BluetoothPeripheralDetailAlert(title: TextsLibreNFC.activationNotPossibleTitle,
                                                          message: Self.libreActivationMessage(for: reason))
        case .failed:
            pendingAlert = BluetoothPeripheralDetailAlert(title: TextsLibreNFC.activationNotPossibleTitle,
                                                          message: TextsLibreNFC.activationFailedMessage)
        case .unavailable:
            pendingAlert = BluetoothPeripheralDetailAlert(title: Texts_Common.warning, message: TextsLibreNFC.deviceMustSupportNFC)
        case .cancelled:
            break
        }
    }
    #endif

    static func libreActivationMessage(for reason: LibreSensorActivation.Unsupported) -> String {
        switch reason {
        case .libre3: return TextsLibreNFC.activationUnsupportedLibre3Message
        case .libre2Gen2: return TextsLibreNFC.activationUnsupportedGen2Message
        case .libreUS14Day: return TextsLibreNFC.activationUnsupportedUSMessage
        case .librePro: return TextsLibreNFC.activationUnsupportedProMessage
        case .unknownType: return TextsLibreNFC.activationUnsupportedUnknownMessage
        case .unreadable: return TextsLibreNFC.activationUnreadableMessage
        }
    }

    private func makeDiscoverySection() -> BluetoothPeripheralDetailSection {
        let devices = filteredDiscoveredDevices
        let rows: [BluetoothPeripheralDetailRow]
        if devices.isEmpty {
            rows = [row(
                id: "discovery-empty",
                title: discoverySearchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? discoveryEmptyText
                    : Texts_BluetoothPeripheralView.sibionics2DiscoveryNoMatches,
                isEnabled: false
            )]
        } else {
            let titles = BluetoothPeripheralScanResult.rowTitles(for: devices)
            rows = devices.map { device in
                row(
                    id: "discovery-device-\(device.identifier)",
                    title: titles[device.identifier] ?? device.name,
                    detail: "\(device.rssi) dBm",
                    showsDisclosure: true,
                    isEnabled: selectedDiscoveredDeviceIdentifier == nil,
                    action: { [weak self] in
                        self?.selectDiscoveredDevice(device)
                    }
                )
            }
        }

        return BluetoothPeripheralDetailSection(
            id: "discovery",
            title: discoveryTitleText,
            footer: Texts_BluetoothPeripheralView.sibionics2DiscoveryFooter,
            rows: rows
        )
    }

    /// The international GS3: chosen on the add screen, or switched on on the device screen of a saved sensor.
    private var isInternationalSibionicsGs3: Bool {
        guard expectedBluetoothPeripheralType == .Sibionics1Type else { return false }
        if let address = bluetoothPeripheral?.blePeripheral.address {
            return Sibionics2Configuration.isGS3(for: address)
        }
        return addsSibionicsGs3
    }

    private var discoveryTitleText: String {
        switch expectedBluetoothPeripheralType {
        case .Sibionics1Type where addsSibionicsGs3:
            return String(format: Texts_BluetoothPeripheralView.discoveryTitleFormat, CGMSibionics2Transmitter.gs3ProductName)
        case .Sibionics1Type: return Texts_BluetoothPeripheralView.sibionics1DiscoveryTitle
        case .Sibionics2Type: return Texts_BluetoothPeripheralView.sibionics2DiscoveryTitle
        default: return String(format: Texts_BluetoothPeripheralView.discoveryTitleFormat, expectedBluetoothPeripheralType.rawValue)
        }
    }

    private var discoveryEmptyText: String {
        switch expectedBluetoothPeripheralType {
        case .Sibionics1Type where addsSibionicsGs3:
            return String(format: Texts_BluetoothPeripheralView.discoveryEmptyFormat, CGMSibionics2Transmitter.gs3ProductName)
        case .Sibionics1Type: return Texts_BluetoothPeripheralView.sibionics1DiscoveryEmpty
        case .Sibionics2Type: return Texts_BluetoothPeripheralView.sibionics2DiscoveryEmpty
        default: return String(format: Texts_BluetoothPeripheralView.discoveryEmptyFormat, expectedBluetoothPeripheralType.rawValue)
        }
    }

    private func selectDiscoveredDevice(_ device: BluetoothPeripheralScanResult) {
        guard selectedDiscoveredDeviceIdentifier == nil,
              let transmitter = discoveryTransmitter else { return }
        selectedDiscoveredDeviceIdentifier = device.identifier
        // The GS3 switch decides the protocol and the algorithm, so it is set before the first connection. Choosing the
        // plain Sibionics 1 entry for a sensor that was a GS3 before switches it back.
        if expectedBluetoothPeripheralType == .Sibionics1Type,
           addsSibionicsGs3 || Sibionics2Configuration.isGS3(for: device.identifier) {
            Sibionics2Configuration.setGS3(addsSibionicsGs3, for: device.identifier)
        }
        // Handed over before the first connection: the code decides how a CT4 is bound.
        (transmitter as? CGMAnytimeTransmitter)?.setEnteredSensorCode(anytimeAddScreenCode?.calibration, atMs: anytimeAddScreenCode?.atMs ?? 0)
        transmitter.selectDiscoveredPeripheral(identifier: device.identifier)
        refresh()
    }

    private func makeBluetoothRows() -> [BluetoothPeripheralDetailRow] {
        var rows = [BluetoothPeripheralDetailRow]()

        rows.append(row(
            id: "name",
            title: Texts_Common.name,
            detail: bluetoothPeripheral?.blePeripheral.name
        ))

        rows.append(row(
            id: "alias",
            title: Texts_BluetoothPeripheralView.bluetoothPeripheralAlias,
            detail: bluetoothPeripheral?.blePeripheral.alias,
            showsDisclosure: bluetoothPeripheral != nil,
            isEnabled: bluetoothPeripheral != nil,
            action: { [weak self] in
                self?.requestAlias()
            }
        ))

        rows.append(row(
            id: "connection-date",
            title: connectionTimestampTitle(),
            detail: bluetoothPeripheral?.blePeripheral.lastConnectionStatusChangeTimeStamp?.toStringInUserLocale(timeStyle: .short, dateStyle: .short) ?? ""
        ))

        rows.append(signalStrengthRow())

        if expectedBluetoothPeripheralType.needsTransmitterId() {
            rows.append(row(
                id: "transmitter-id",
                title: Texts_SettingsView.labelTransmitterId,
                detail: transmitterIdDisplayText(),
                showsDisclosure: transmitterIdTempValue == nil,
                isEnabled: true,
                action: transmitterIdTempValue == nil ? { [weak self] in
                    self?.requestTransmitterId()
                } : nil
            ))
        }

        // Read success only has meaning for the transmitter currently selected for use.
        if expectedBluetoothPeripheralType.canShowTransmitterReadSuccess(),
           sensorProvider?.activeSensor != nil,
           bluetoothPeripheral?.blePeripheral.shouldconnect == true {
            rows.append(row(
                id: "read-success",
                title: Texts_BluetoothPeripheralView.readSuccess,
                detail: cachedTransmitterReadSuccessSummaryText ?? "",
                detailIndicator: transmitterReadSuccessDetailIndicator(),
                showsDisclosure: cachedTransmitterReadSuccessDisplay != nil,
                isEnabled: cachedTransmitterReadSuccessDisplay != nil,
                action: { [weak self] in
                    self?.showReadSuccessView()
                }
            ))
        }


        return rows
    }

    func setSignalStrengthVisible(_ visible: Bool) {
        signalStrengthVisible = visible
        updateSignalStrengthPolling(active: visible && UIApplication.shared.applicationState == .active)
    }

    func updateSignalStrengthPolling(active: Bool) {
        signalStrengthTimer?.invalidate()
        signalStrengthTimer = nil
        guard signalStrengthVisible, active else { return }
        refreshSignalStrength()
        signalStrengthTimer = Timer(timeInterval: 5, repeats: true) { [weak self] _ in
            self?.refreshSignalStrength()
        }
        if let signalStrengthTimer { RunLoop.main.add(signalStrengthTimer, forMode: .common) }
    }

    private func signalStrengthTransmitter() -> BluetoothTransmitter? {
        guard let bluetoothPeripheral else { return nil }
        return bluetoothPeripheralManager?.getBluetoothTransmitter(for: bluetoothPeripheral, createANewOneIfNecesssary: false)
    }

    private func refreshSignalStrength() {
        guard UIApplication.shared.applicationState == .active else { return }
        signalStrengthTransmitter()?.readSignalStrength()
        refresh()
    }

    private func signalStrengthRow() -> BluetoothPeripheralDetailRow {
        var detail = Texts_BluetoothPeripheralView.waiting
        var color = Color.gray
        if let sample = signalStrengthTransmitter()?.signalStrength {
            detail = "\(sample.rssi) dBm"
            if sample.isCurrent() {
                color = sample.band.color
            }
        }
        return row(id: "signal-strength", title: Texts_BluetoothPeripheralView.signalStrength,
                   detail: detail, detailIndicator: SettingsIndicator(color: color), detailLineLimit: 1,
                   showsDisclosure: bluetoothPeripheral != nil, isEnabled: bluetoothPeripheral != nil,
                   action: { [weak self] in
                       guard let self, let peripheral = self.bluetoothPeripheral else { return }
                       self.presentSignalStrengthView(peripheral)
                   })
    }

    private func genericHeartbeatBatteryLevel() -> Int? {
        return genericHeartbeatTransmitter()?.batteryLevel
    }

    /// Builds the navigation action used by the existing battery-value row. Keeping history behind
    /// the value itself avoids a second row that repeats the meaning of the battery section.
    private func batteryHistoryAction(requireExistingHistory: Bool) -> (() -> Void)? {
        guard let peripheral = bluetoothPeripheral?.blePeripheral,
              !peripheral.objectID.isTemporaryID else { return nil }

        if requireExistingHistory,
           !BatteryHistoryManager(coreDataManager: coreDataManager)
            .hasHistory(peripheralObjectID: peripheral.objectID) {
            return nil
        }

        return { [weak self] in self?.presentBatteryHistoryView(peripheral.objectID) }
    }

    private func makeHeartbeatBatterySections() -> [BluetoothPeripheralDetailSection] {
        guard let batteryLevel = genericHeartbeatBatteryLevel(),
              let detail = BluetoothBatteryLevelPresentation.detail(for: batteryLevel),
              let historyAction = batteryHistoryAction(requireExistingHistory: false) else { return [] }

        return [BluetoothPeripheralDetailSection(
            id: "heartbeat-battery",
            title: Texts_BluetoothPeripheralView.battery,
            rows: [
                row(
                    id: "battery-level",
                    title: Texts_BluetoothPeripheralsView.batteryLevel,
                    detail: detail,
                    detailSymbol: batterySymbol(percent: batteryLevel),
                    showsDisclosure: true,
                    action: historyAction
                )
            ]
        )]
    }

    private func updateGenericHeartbeatBatteryLevel() {
        genericHeartbeatTransmitter()?.updateBatteryLevel()
    }

    private func genericHeartbeatTransmitter() -> StandardBatteryLevelProviding? {
        // Resolve the already-active transmitter only. The detail screen must never create a
        // heartbeat connection merely to discover whether an EmaLink or OrangeLink has a battery.
        guard [.Libre3HeartBeatType, .DexcomG7HeartBeatType].contains(expectedBluetoothPeripheralType),
              let bluetoothPeripheral,
              let transmitter = bluetoothPeripheralManager?.getBluetoothTransmitter(
                  for: bluetoothPeripheral,
                  createANewOneIfNecesssary: false
              ) as? StandardBatteryLevelProviding
        else {
            return nil
        }

        return transmitter
    }

    private func makeWebOOPSection() -> BluetoothPeripheralDetailSection? {
        guard let bluetoothPeripheral, bluetoothPeripheral.bluetoothPeripheralType().canWebOOP() else {
            return nil
        }

        webOOPSettingsSectionIsShown = true

        let detail = bluetoothPeripheral.blePeripheral.webOOPEnabled ? Texts_BluetoothPeripheralView.nativeAlgorithm : Texts_BluetoothPeripheralView.xDripAlgorithm
        let algorithmChangeBlocked = algorithmChangeRequiresLibreReturn(for: bluetoothPeripheral)

        return BluetoothPeripheralDetailSection(
            id: "web-oop",
            title: Texts_SettingsView.labelWebOOP,
            footer: algorithmChangeBlocked ? TextsDirectWatch.switchBackBeforeChangingAlgorithm : nil,
            rows: [
                row(
                    id: "web-oop-enabled",
                    title: Texts_SettingsView.labelAlgorithmType,
                    detail: detail,
                    showsDisclosure: !algorithmChangeBlocked,
                    isEnabled: !algorithmChangeBlocked,
                    action: { [weak self] in
                        self?.requestAlgorithmType()
                    }
                )
            ]
        )
    }

    private func makeNonFixedCalibrationSection() -> BluetoothPeripheralDetailSection? {
        guard let bluetoothPeripheral, bluetoothPeripheral.bluetoothPeripheralType().canUseNonFixedSlope() else {
            return nil
        }

        nonFixedSettingsSectionIsShown = true

        let detail = bluetoothPeripheral.blePeripheral.webOOPEnabled
            ? Texts_Common.notRequired
            : (bluetoothPeripheral.blePeripheral.nonFixedSlopeEnabled ? Texts_Calibrations.multiPointCalibration : Texts_Calibrations.singlePointCalibration)

        return BluetoothPeripheralDetailSection(
            id: "non-fixed-calibration",
            title: Texts_SettingsView.labelCalibrationType,
            rows: [
                row(
                    id: "non-fixed-calibration-enabled",
                    title: Texts_SettingsView.labelCalibrationType,
                    detail: detail,
                    showsDisclosure: !bluetoothPeripheral.blePeripheral.webOOPEnabled,
                    isEnabled: !bluetoothPeripheral.blePeripheral.webOOPEnabled,
                    action: { [weak self] in
                        self?.requestCalibrationType()
                    }
                )
            ]
        )
    }

    private func makePeripheralSpecificSections() -> [BluetoothPeripheralDetailSection] {
        guard let bluetoothPeripheral = bluetoothPeripheral else { return [] }

        switch expectedBluetoothPeripheralType {
        case .DexcomType:
            return makeDexcomG5Sections(bluetoothPeripheral: bluetoothPeripheral)
        case .DexcomG7Type:
            return makeDexcomG7Sections(bluetoothPeripheral: bluetoothPeripheral)
        case .Libre3Type:
            guard let libre3 = bluetoothPeripheral as? Libre3 else { return [] }
            let serial = libre3.blePeripheral.sensorSerialNumber ?? ""
            let saved = try? Libre3CredentialStore().load(serial: serial)
            let transmitter = bluetoothPeripheralManager?.getBluetoothTransmitter(for: bluetoothPeripheral, createANewOneIfNecesssary: false) as? CGMLibre3Transmitter
            let sensorStatus = transmitter != nil ? transmitter?.sensorStatus : libre3.status.flatMap { Libre3SensorStatus(storedValue: $0) }
            var statusDetail = transmitter?.connectionDescription ?? libre3.status.map { TextsLibre3.localized(sensorStatus?.rawValue ?? $0) }
            if sensorStatus == .warmingUp,
               let startedAt = libre3.startedAt, libre3.warmupMinutes > 0 {
                let readyDate = startedAt.addingTimeInterval(Double(libre3.warmupMinutes) * 60)
                if readyDate > Date() {
                    statusDetail = Texts_BluetoothPeripheralView.warmingUpUntil + " " + readyDate.toStringInUserLocale(timeStyle: .short, dateStyle: .none)
                }
            }
            return [BluetoothPeripheralDetailSection(id: "libre-3", title: libre3.productName, rows: [
                row(id: "libre3-start", title: Texts_HomeView.sensorStart, detail: libre3.startedAt?.formatted()),
                row(id: "libre3-expiry", title: TextsLibre3.localized("Sensor Expiry"), detail: libre3.startedAt?.addingTimeInterval(Double(libre3.wearMinutes) * 60).formatted()),
                row(id: "libre3-status", title: Texts_Common.sensorStatus, detail: statusDetail,
                    detailIndicator: libre3.blePeripheral.shouldconnect && statusDetail != nil ? libre3SensorStatusDetailIndicator(for: sensorStatus) : nil),
                row(id: "libre3-serial", title: Texts_BluetoothPeripheralView.sensorSerialNumber, detail: serial),
                row(id: "libre3-firmware", title: TextsLibre3.localized("Firmware"), detail: libre3.firmware),
                row(id: "libre3-receiver", title: TextsLibre3.localized("Receiver ID"),
                    detail: receiverIDCopiedAt != nil ? TextsLibre3.localized("Copied!") : saved.map { Libre3ReceiverID($0.receiverID).littleEndianHex },
                    detailSymbol: BluetoothPeripheralDetailSymbol(systemName: "doc.on.doc", color: ConstantsAppColors.warning, isTrailing: true),
                    isEnabled: saved != nil,
                    action: { [weak self] in
                        guard let self, let saved else { return }
                        UIPasteboard.general.string = Libre3ReceiverID(saved.receiverID).littleEndianHex
                        UINotificationFeedbackGenerator().notificationOccurred(.success)
                        let copiedAt = Date()
                        self.receiverIDCopiedAt = copiedAt
                        self.refresh()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
                            // A second tap gets its own full two-second confirmation.
                            guard let self, self.receiverIDCopiedAt == copiedAt else { return }
                            self.receiverIDCopiedAt = nil
                            self.refresh()
                        }
                    })
            ])]
        case .Libre2Type, .Libre2Gen2Type:
            return makeLibre2Sections(bluetoothPeripheral: bluetoothPeripheral)
        case .MiaoMiaoType:
            return makeMiaoMiaoSections(bluetoothPeripheral: bluetoothPeripheral)
        case .BubbleType:
            return makeBubbleSections(bluetoothPeripheral: bluetoothPeripheral)
        case .MedtrumTouchCareNanoType:
            return makeMedtrumTouchCareNanoSections(bluetoothPeripheral: bluetoothPeripheral)
        case .Sibionics1Type, .Sibionics2Type:
            return makeSibionics2Sections(bluetoothPeripheral: bluetoothPeripheral)
        case .iCanType:
            return makeICanSections(bluetoothPeripheral: bluetoothPeripheral)
        case .aiDexType:
            return makeAiDexSections(bluetoothPeripheral: bluetoothPeripheral)
        case .anytimeType:
            return makeAnytimeSections(bluetoothPeripheral: bluetoothPeripheral)
        case .mqType:
            return makeMQSections(bluetoothPeripheral: bluetoothPeripheral)
        case .ottaiType:
            return makeOttaiSections(bluetoothPeripheral: bluetoothPeripheral)
        case .careSensAirType:
            return makeCareSensAirSections(bluetoothPeripheral: bluetoothPeripheral)
        case .smartGuideType:
            return makeSmartGuideSections(bluetoothPeripheral: bluetoothPeripheral)
        case .sibionicsGs3ChinaType:
            return makeSibionicsGs3Sections(bluetoothPeripheral: bluetoothPeripheral)
        case .sibionicsGs1ProType:
            return makeSibionicsGs1ProSections(bluetoothPeripheral: bluetoothPeripheral)
        case .M5StackType:
            return makeM5StackSections(bluetoothPeripheral: bluetoothPeripheral, includesSpecificM5StackSection: true)
        case .M5StickCType:
            return makeM5StackSections(bluetoothPeripheral: bluetoothPeripheral, includesSpecificM5StackSection: false)
        case .Libre3HeartBeatType:
            return makeHeartbeatBatterySections() + makeGenericHeartbeatSettingsSections()
        case .DexcomG7HeartBeatType:
            return makeHeartbeatBatterySections()
        case .OmniPodHeartBeatType:
            return []
        }
    }


    private func makeSibionics2Sections(bluetoothPeripheral: BluetoothPeripheral) -> [BluetoothPeripheralDetailSection] {
        let activeTransmitter = bluetoothPeripheralManager?.getCGMTransmitter() as? CGMSibionics2Transmitter
        let activeAddress = activeTransmitter.flatMap {
            bluetoothPeripheralManager?.getBluetoothPeripheral(for: $0)?.blePeripheral.address
        }
        if isNextSensor {
            sibionicsLastReadingTimestamp = NextSensorStore.shared.state?.latest?.timeStamp
        } else if SibionicsReadingAge.matchesActivePeripheral(
            viewedAddress: bluetoothPeripheral.blePeripheral.address, activeAddress: activeAddress
        ), let activeSensor = sensorProvider?.activeSensor {
            sibionicsLastReadingTimestamp = bgReadingsAccessor.lastSensorReadingTimestamp(for: activeSensor)
        } else {
            sibionicsLastReadingTimestamp = nil
        }
        let address = bluetoothPeripheral.blePeripheral.address
        let savedAuthenticationAddress = Sibionics2AuthenticationAddress.override(for: address)
            ?? Sibionics2AuthenticationAddress.detected(for: address)
        let isSibionics1 = expectedBluetoothPeripheralType == .Sibionics1Type
        // JugglucoNG decodes the QR probe code only for Sibionics 2; S1 uses its short code.
        let probeCode = isSibionics1 ? nil : Sibionics2Configuration.probeCode(for: address)
        let sibionics1Family = Sibionics2Configuration.sibionics1Family(for: address)
        let sensitivity = Sibionics2FactorySensitivity.effectiveSensitivity(
            advertisedName: bluetoothPeripheral.blePeripheral.name,
            probeCode: probeCode,
            variant: (bluetoothPeripheral as? Sibionics2)?.variant ?? .sibionics2,
            sibionics1Family: sibionics1Family,
            labelShortCode: Sibionics2Configuration.labelShortCode(for: address),
            manualSensitivity: Sibionics2Configuration.manualSensitivity(for: address)
        )
        let manualSensitivity = Sibionics2Configuration.manualSensitivity(for: address)
        let labelShortCode = Sibionics2Configuration.labelShortCode(for: address)
        let usesSibionics1Fallback = isSibionics1 && Sibionics2FactorySensitivity.sibionics1ShortCodeSensitivity(
            advertisedName: bluetoothPeripheral.blePeripheral.name, family: sibionics1Family,
            labelShortCode: labelShortCode) == nil
        let probeDetail: String
        if isSibionics1, let labelShortCode, !usesSibionics1Fallback {
            probeDetail = "\(sensitivity.stringWithoutTrailingZeroes) · \(labelShortCode)"
        } else if usesSibionics1Fallback {
            probeDetail = "\(sensitivity.stringWithoutTrailingZeroes) · \(Texts_BluetoothPeripheralView.sibionics1SensitivityFallback)"
        } else if let probeCode {
            probeDetail = "\(sensitivity.stringWithoutTrailingZeroes) · \(probeCode)"
        } else if let labelShortCode {
            probeDetail = "\(sensitivity.stringWithoutTrailingZeroes) · \(labelShortCode)"
        } else {
            probeDetail = "\(sensitivity.stringWithoutTrailingZeroes) · \(Texts_BluetoothPeripheralView.sibionics2ProbeCodeAutomatic)"
        }
        let connectionSection = BluetoothPeripheralDetailSection(
            id: "sibionics2-authentication-address",
            title: Texts_BluetoothPeripheralView.sibionics2ConnectionTitle,
            rows: [
                row(
                    id: "sibionics2-authentication-address-value",
                    title: Texts_BluetoothPeripheralView.sibionics2BluetoothAddressTitle,
                    detail: savedAuthenticationAddress.map {
                        Sibionics2AuthenticationAddress.override(for: address) == nil
                            ? "\($0) · \(Texts_BluetoothPeripheralView.sibionics2DetectedBluetoothAddress)"
                            : $0
                    } ?? Texts_BluetoothPeripheralView.sibionics2BluetoothAddressAutomatic,
                    showsDisclosure: true,
                    action: { [weak self] in
                        self?.requestSibionics2AuthenticationAddress(for: bluetoothPeripheral)
                    }
                ),
                row(
                    id: "sibionics-last-reading-age",
                    title: Texts_BluetoothPeripheralView.sibionicsReadingAgeTitle,
                    detail: sibionicsLastReadingTimestamp.map {
                        SibionicsReadingAge.detail(since: $0, now: Date())
                    } ?? Texts_BluetoothPeripheralView.sibionicsReadingAgeWaiting
                )
            ] + (isSibionics1 ? [
                // JugglucoNG keeps a GS1 session running past the 14 days on the label.
                row(
                    id: "sibionics1-sensor-life",
                    title: Texts_BluetoothPeripheralView.sibionics1SensorLifeTitle,
                    detail: Sibionics2Configuration.isGS3(for: address)
                        ? Texts_BluetoothPeripheralView.sibionicsGS3SensorLifeDetail
                        : Texts_BluetoothPeripheralView.sibionics1SensorLifeDetail
                )
            ] : [])
        )
        let calibrationModes = Sibionics2CalibrationMode.allCases
        let calibrationWeightings = Sibionics2CalibrationWeighting.allCases
        let settingsSection = BluetoothPeripheralDetailSection(
            id: "sibionics2-settings",
            title: expectedBluetoothPeripheralType == .Sibionics1Type ? Texts_BluetoothPeripheralView.sibionics1SettingsTitle : Texts_BluetoothPeripheralView.sibionics2SettingsTitle,
            // The forced reset happens even with the toggle off, which nothing else on this screen says.
            footer: expectedBluetoothPeripheralType == .Sibionics1Type ? nil : Texts_BluetoothPeripheralView.sibionics2SettingsFooter,
            rows: [
                row(
                    id: "sibionics2-probe-code",
                    title: isSibionics1 ? Texts_BluetoothPeripheralView.sibionics1SensitivityTitle
                        : Texts_BluetoothPeripheralView.sibionics2ProbeCodeTitle,
                    detail: probeDetail,
                    showsDisclosure: true,
                    action: { [weak self] in
                        if isSibionics1 {
                            self?.requestSibionics1LabelScan(for: bluetoothPeripheral)
                        } else {
                            self?.requestSibionics2ProbeCode(for: bluetoothPeripheral)
                        }
                    }
                ),
                row(
                    id: "sibionics2-label-scan",
                    title: Texts_BluetoothPeripheralView.sibionics2LabelScanTitle,
                    showsDisclosure: true,
                    action: { [weak self] in
                        self?.requestSibionics2LabelScan(for: bluetoothPeripheral)
                    }
                ),
                row(
                    id: "sibionics-manual-sensitivity",
                    title: Texts_BluetoothPeripheralView.sibionicsManualSensitivityTitle,
                    detail: manualSensitivity?.stringWithoutTrailingZeroes ?? Texts_BluetoothPeripheralView.sibionicsManualSensitivityOff,
                    showsDisclosure: true,
                    action: { [weak self] in
                        self?.requestSibionicsManualSensitivity(for: bluetoothPeripheral)
                    }
                ),
                row(
                    id: "sibionics1-label-remove",
                    title: Texts_BluetoothPeripheralView.sibionics1LabelRemove,
                    action: { [weak self] in
                        self?.saveSibionicsLabelShortCode(nil, for: bluetoothPeripheral)
                    }
                ),
                toggleRow(
                    id: "sibionics1-gs3",
                    title: Texts_BluetoothPeripheralView.sibionicsGS3Title,
                    isOn: Sibionics2Configuration.isGS3(for: address),
                    setValue: { [weak self] isGS3 in
                        guard isGS3 != Sibionics2Configuration.isGS3(for: address) else { return }
                        Sibionics2Configuration.setGS3(isGS3, for: address)
                        // Another algorithm and lifetime: replay the sensor's history with them.
                        self?.sensitivityInputDidChange(for: bluetoothPeripheral)
                    }
                ),
                row(
                    id: "sibionics-glucose-model",
                    title: Texts_BluetoothPeripheralView.sibionicsGlucoseModelTitle,
                    detail: Sibionics2Configuration.glucoseModel(for: address).title,
                    showsDisclosure: true,
                    action: { [weak self] in
                        let models = Sibionics2GlucoseModel.allCases
                        self?.presentSelectionListView(BluetoothPeripheralSelectionList(
                            title: Texts_BluetoothPeripheralView.sibionicsGlucoseModelTitle,
                            explanation: Texts_BluetoothPeripheralView.sibionicsGlucoseModelFooter,
                            data: models.map(\.title),
                            selectedRow: models.firstIndex(of: Sibionics2Configuration.glucoseModel(for: address))
                        ) { [weak self] index in
                            guard let self, models.indices.contains(index),
                                  models[index] != Sibionics2Configuration.glucoseModel(for: address) else { return }
                            Sibionics2Configuration.setGlucoseModel(models[index], for: address)
                            trace("Sibionics glucose model set to %{public}@", log: self.log,
                                  category: ConstantsLog.categoryBluetoothPeripheralViewController, type: .info, models[index].title)
                            // The saved processor state belongs to the other model: replay history with this one.
                            self.sensitivityInputDidChange(for: bluetoothPeripheral)
                        })
                    }
                ),
                row(
                    id: "sibionics2-calibration-mode",
                    title: Texts_BluetoothPeripheralView.sibionics2CalibrationTitle,
                    detail: Sibionics2Configuration.calibrationMode(for: address).title,
                    showsDisclosure: true,
                    action: { [weak self] in
                        self?.presentSelectionListView(BluetoothPeripheralSelectionList(
                            title: Texts_BluetoothPeripheralView.sibionics2CalibrationTitle,
                            explanation: Texts_BluetoothPeripheralView.sibionics2CalibrationFooter,
                            data: calibrationModes.map(\.title),
                            selectedRow: calibrationModes.firstIndex(of: Sibionics2Configuration.calibrationMode(for: address))
                        ) { [weak self] index in
                            guard calibrationModes.indices.contains(index) else { return }
                            self?.saveSibionics2CalibrationMode(calibrationModes[index], for: bluetoothPeripheral)
                        })
                    }
                ),
                row(
                    id: "sibionics2-calibration-weighting",
                    title: Texts_BluetoothPeripheralView.sibionics2CalibrationWeightingTitle,
                    detail: Sibionics2Configuration.calibrationWeighting(for: address).title,
                    showsDisclosure: true,
                    action: { [weak self] in
                        self?.presentSelectionListView(BluetoothPeripheralSelectionList(
                            title: Texts_BluetoothPeripheralView.sibionics2CalibrationWeightingTitle,
                            explanation: Texts_BluetoothPeripheralView.sibionics2CalibrationWeightingFooter,
                            data: calibrationWeightings.map(\.title),
                            selectedRow: calibrationWeightings.firstIndex(of: Sibionics2Configuration.calibrationWeighting(for: address))
                        ) { [weak self] index in
                            guard calibrationWeightings.indices.contains(index) else { return }
                            self?.saveSibionics2CalibrationWeighting(calibrationWeightings[index], for: bluetoothPeripheral)
                        })
                    }
                ),
                toggleRow(
                    id: "sibionics2-auto-reset",
                    title: Texts_BluetoothPeripheralView.sibionics2AutoResetTitle,
                    isOn: Sibionics2Configuration.autoResetEnabled(for: address),
                    setValue: { [weak self] isEnabled in
                        self?.saveSibionics2AutoReset(isEnabled, for: bluetoothPeripheral)
                    }
                ),
                row(
                    id: "sibionics2-reset",
                    title: Texts_BluetoothPeripheralView.sibionics2ResetTitle,
                    detail: nil,
                    showsDisclosure: true,
                    action: { [weak self] in
                        self?.confirmSibionics2Reset(for: bluetoothPeripheral)
                    }
                )
            ].filter { row in
                // The weight profile is a JugglucoNG setting; xDrip+ calibration has its own weighting.
                (row.id != "sibionics2-calibration-weighting" ||
                    Sibionics2Configuration.calibrationMode(for: address).jugglucoAlgorithm != nil) &&
                // JugglucoNG resets every Sibionics type manually; automatic reset is Sibionics 2 only.
                (expectedBluetoothPeripheralType != .Sibionics1Type || row.id != "sibionics2-auto-reset") &&
                (row.id != "sibionics1-label-remove" || labelShortCode != nil) &&
                (row.id != "sibionics2-label-scan" || !isSibionics1) &&
                (row.id != "sibionics1-gs3" || isSibionics1)
            }
        )
        let deviceInfoSection = sibionicsDeviceInfoSection(address: address, isSibionics1: isSibionics1)
        return [connectionSection] + (deviceInfoSection.rows.isEmpty ? [] : [deviceInfoSection]) + [settingsSection,
                                                                                                      sibionicsConnectionLogSection(address: address)]
    }

    private func makeGenericHeartbeatSettingsSections() -> [BluetoothPeripheralDetailSection] {
        guard let address = bluetoothPeripheral?.blePeripheral.address else { return [] }
        let settings = GenericHeartbeatSettings.load(address)
        let modes = GenericHeartbeatSettings.Mode.allCases
        let rows = [row(id: "heartbeat-mode", title: heartbeatText("mode"), detail: settings.mode.title, showsDisclosure: true, action: { [weak self] in
            self?.presentSelectionListView(BluetoothPeripheralSelectionList(title: heartbeatText("mode"), explanation: heartbeatText("simpleFooter"), data: modes.map(\.title), selectedRow: modes.firstIndex(of: settings.mode)) { [weak self] index in
                var updated = GenericHeartbeatSettings.load(address)
                updated.mode = modes[index]
                self?.saveHeartbeatSettings(updated, address: address)
            })
        })]
        return [BluetoothPeripheralDetailSection(id: "heartbeat-subscriptions", title: heartbeatText("title"), footer: settings.mode.explanation, rows: rows)]
    }

    /// Saving does not disturb the live Bluetooth session. The next connection reads the new mode.
    private func saveHeartbeatSettings(_ settings: GenericHeartbeatSettings, address: String) {
        let previous = GenericHeartbeatSettings.load(address)
        guard settings != previous else { return }
        settings.save(address)
        // Record the saved choice in both support logs. The transmitter logs the applied mode
        // separately when the next connection begins; saving here never triggers a reconnect.
        trace("Generic heartbeat settings changed: %{public}@ -> %{public}@", log: log, category: ConstantsLog.categoryBluetoothPeripheralManager, type: .info, troubleshooting: .standard(.configuration(.heartbeatSubscriptionsChanged(previous: previous.mode.logDescription, updated: settings.mode.logDescription))), previous.mode.logDescription, settings.mode.logDescription)
        refresh()
    }

    /// The newest events of the sensor's connection log, and a row that copies all of it.
    private func sibionicsConnectionLogSection(address: String) -> BluetoothPeripheralDetailSection {
        let entries = Sibionics2ConnectionLog.entries(for: address)
        let formatter = DateFormatter()
        formatter.dateStyle = .short
        formatter.timeStyle = .medium
        var rows = [row(
            id: "sibionics-log-copy",
            title: Texts_BluetoothPeripheralView.sibionicsLogCopy,
            detail: entries.isEmpty ? Texts_BluetoothPeripheralView.sibionicsLogEmpty : "\(entries.count)",
            isEnabled: !entries.isEmpty,
            action: { [weak self] in
                UIPasteboard.general.string = Sibionics2ConnectionLog.text(for: address)
                self?.refresh()
            }
        )]
        for (index, entry) in entries.suffix(12).reversed().enumerated() {
            rows.append(row(id: "sibionics-log-\(index)", title: formatter.string(from: entry.date), detail: entry.text, detailLineLimit: 3))
        }
        return BluetoothPeripheralDetailSection(
            id: "sibionics-connection-log",
            title: Texts_BluetoothPeripheralView.sibionicsLogTitle,
            rows: rows
        )
    }

    /// The last skin temperature the sensor at `address` reported, and how long ago.
    private func skinTemperatureRow(id: String, address: String) -> BluetoothPeripheralDetailRow {
        row(
            id: id,
            title: Texts_BluetoothPeripheralView.sibionicsSkinTemperature,
            detail: SibionicsSkinTemperatureStore.latest(for: address).map {
                "\(SibionicsSkinTemperatureStore.text($0.celsius)) · \(RelativeDateTimeFormatter().localizedString(for: $0.date, relativeTo: Date()))"
            } ?? Texts_BluetoothPeripheralView.sibionicsNotReported
        )
    }

    /// What the sensor reported about itself: battery, Device Information, and the wire protocol
    /// and registration key group that produced readings.
    private func sibionicsDeviceInfoSection(address: String, isSibionics1: Bool) -> BluetoothPeripheralDetailSection {
        var rows = [BluetoothPeripheralDetailRow]()
        // Why readings stopped, until the next reading (JugglucoNG "Last BLE status").
        rows.append(row(
            id: "sibionics-last-link-problem",
            title: Texts_BluetoothPeripheralView.sibionicsLastLinkProblem,
            detail: Sibionics2DeviceStatus.lastLinkProblem(for: address).map {
                $0.text + " · " + RelativeDateTimeFormatter().localizedString(for: $0.date, relativeTo: Date())
            } ?? Texts_BluetoothPeripheralView.sibionicsNoLinkProblem,
            detailIndicator: Sibionics2DeviceStatus.lastLinkProblem(for: address) != nil ? SettingsIndicator(color: Color.orange) : nil
        ))
        let battery = Sibionics2DeviceStatus.battery(for: address)
        // Battery is a Sibionics 2 value, as in JugglucoNG.
        if !isSibionics1 { rows.append(row(
            id: "sibionics-battery",
            title: Texts_BluetoothPeripheralView.sibionicsBattery,
            detail: battery.map { "\($0.percentage) % · \(RelativeDateTimeFormatter().localizedString(for: $0.readAt, relativeTo: Date()))" }
                ?? Texts_BluetoothPeripheralView.sibionicsNotReported,
            detailIndicator: battery.map { SettingsIndicator(color: $0.percentage <= 10 ? Color.red : $0.percentage <= 25 ? Color.orange : Color.green) }
        )) }
        // The sensor's own thermometer, from the minutes it reported (display only).
        rows.append(skinTemperatureRow(id: "sibionics-skin-temperature", address: address))
        let fields: [(Sibionics2DeviceStatus.Field, String)] = [
            (.modelNumber, Texts_BluetoothPeripheralView.sibionicsModel),
            (.firmwareRevision, Texts_BluetoothPeripheralView.sibionicsFirmware),
            (.hardwareRevision, Texts_BluetoothPeripheralView.sibionicsHardware),
            (.softwareRevision, Texts_BluetoothPeripheralView.sibionicsSoftware),
            (.manufacturerName, Texts_BluetoothPeripheralView.sibionicsManufacturer)
        ]
        for (field, title) in fields {
            if let text = Sibionics2DeviceStatus.text(field, for: address) {
                rows.append(row(id: "sibionics-info-\(field.rawValue)", title: title, detail: text))
            }
        }
        let protocolText: String? = isSibionics1
            ? Sibionics2Configuration.protocolMode(for: address).map {
                $0 == .chinese ? Texts_BluetoothPeripheralView.sibionicsProtocolChinese : Texts_BluetoothPeripheralView.sibionicsProtocolV120
            }
            : Texts_BluetoothPeripheralView.sibionicsProtocolV120
        if let protocolText {
            rows.append(row(id: "sibionics-protocol", title: Texts_BluetoothPeripheralView.sibionicsProtocol, detail: protocolText))
        }
        if let keyGroup = Sibionics2Configuration.confirmedKeyGroup(for: address) {
            let name: String
            switch keyGroup {
            case .eco: name = "Eco"
            case .sijoy: name = "Sijoy (EU)"
            case .hematonix: name = "Hematonix"
            }
            rows.append(row(id: "sibionics-key-group", title: Texts_BluetoothPeripheralView.sibionicsKeyGroup, detail: name))
        }
        return BluetoothPeripheralDetailSection(
            id: "sibionics-device-info",
            title: Texts_BluetoothPeripheralView.sibionicsDeviceInfoTitle,
            rows: rows
        )
    }

    private func row(
        id: String,
        title: String,
        detail: String? = nil,
        detailIndicator: SettingsIndicator? = nil,
        detailSymbol: BluetoothPeripheralDetailSymbol? = nil,
        detailLineLimit: Int = 2,
        showsDisclosure: Bool = false,
        isEnabled: Bool = true,
        action: (() -> Void)? = nil
    ) -> BluetoothPeripheralDetailRow {
        BluetoothPeripheralDetailRow(
            id: id,
            title: title,
            detail: detail,
            detailIndicator: detailIndicator,
            detailSymbol: detailSymbol,
            detailLineLimit: detailLineLimit,
            showsDisclosure: showsDisclosure,
            isEnabled: isEnabled,
            toggle: nil,
            action: action
        )
    }

    private func toggleRow(
        id: String,
        title: String,
        isOn: Bool,
        isEnabled: Bool = true,
        detailSymbol: BluetoothPeripheralDetailSymbol? = nil,
        setValue: @escaping (Bool) -> Void
    ) -> BluetoothPeripheralDetailRow {
        BluetoothPeripheralDetailRow(
            id: id,
            title: title,
            detail: nil,
            detailIndicator: nil,
            detailSymbol: detailSymbol,
            detailLineLimit: 2,
            showsDisclosure: false,
            isEnabled: isEnabled,
            toggle: BluetoothPeripheralDetailToggle(isOn: isOn, setValue: setValue),
            action: nil
        )
    }

    override func observeValue(forKeyPath keyPath: String?, of object: Any?, change: [NSKeyValueChangeKey: Any]?, context: UnsafeMutableRawPointer?) {
        guard let keyPath = keyPath, let keyPathEnum = UserDefaults.Key(rawValue: keyPath) else { return }

        DispatchQueue.main.async { [weak self] in
            self?.handleObserved(userDefaultsKey: keyPathEnum)
        }
    }
}

// MARK: - Common Actions

private extension BluetoothPeripheralDetailState {
    func makeConnectButtonState() -> BluetoothPeripheralConnectButtonState {
        guard (bluetoothPeripheralManager as? BluetoothPeripheralManager) != nil else {
            return BluetoothPeripheralConnectButtonState(title: Texts_BluetoothPeripheralView.connect, isEnabled: false, tintColor: .disabledGray)
        }

        if let bluetoothPeripheral = bluetoothPeripheral {
            if isNextSensor {
                return BluetoothPeripheralConnectButtonState(title: Texts_BluetoothPeripheralView.donotconnect, isEnabled: true, isStopAction: true, tintColor: .red)
            }

            if canBecomeNextSensor {
                return BluetoothPeripheralConnectButtonState(title: Texts_BluetoothPeripheralView.nextSensorConnect, isEnabled: true)
            }

            if bluetoothPeripheral.blePeripheral.shouldconnect {
                // Keep this as a stop action while the device is active.
                // Dexcom can rapidly move between scanning and connected during each reading cycle.
                if nfcScanNeeded {
                    return BluetoothPeripheralConnectButtonState(title: Texts_BluetoothPeripheralView.donotconnect, isEnabled: true, isStopAction: true, tintColor: .red)
                }

                return BluetoothPeripheralConnectButtonState(title: Texts_BluetoothPeripheralView.donotconnect, isEnabled: true, isStopAction: true, tintColor: .red)
            }

            if activationIsBlockedForCurrentPeripheral() {
                return BluetoothPeripheralConnectButtonState(title: Texts_BluetoothPeripheralView.connect, isEnabled: false, tintColor: .disabledGray)
            }

            return BluetoothPeripheralConnectButtonState(title: Texts_BluetoothPeripheralView.connect, isEnabled: true)
        }

        if expectedBluetoothPeripheralType.needsTransmitterId(), transmitterIdTempValue == nil {
            return BluetoothPeripheralConnectButtonState(title: Texts_SettingsView.labelTransmitterIdTextForButton, isEnabled: true, tintColor: .blue)
        }

        if nfcScanIsRunning {
            return BluetoothPeripheralConnectButtonState(title: Texts_BluetoothPeripheralView.nfcScanNeeded, isEnabled: true, tintColor: .neutral)
        }

        if nfcScanSuccessful {
            return BluetoothPeripheralConnectButtonState(title: Texts_BluetoothPeripheralView.donotconnect, isEnabled: false, isStopAction: true, tintColor: .disabledGray)
        }

        if activationIsBlockedForCurrentPeripheral() {
            return BluetoothPeripheralConnectButtonState(title: Texts_BluetoothPeripheralView.scan, isEnabled: false, tintColor: .disabledGray)
        }

        if !isScanning {
            return BluetoothPeripheralConnectButtonState(title: Texts_BluetoothPeripheralView.scan, isEnabled: true)
        }

        return BluetoothPeripheralConnectButtonState(title: Texts_BluetoothPeripheralView.scanning, isEnabled: false, tintColor: .disabledGray)
    }

    func makeConnectionDisplayStatus() -> BluetoothPeripheralDisplayStatus {
        // NFC goes first: an enabled entry is not connecting until the scan has ended
        if nfcScanIsRunning {
            return .notScanning
        }

        let bluetoothTransmitter: BluetoothTransmitter?

        if let bluetoothPeripheral = bluetoothPeripheral {
            bluetoothTransmitter = bluetoothPeripheralManager?.getBluetoothTransmitter(for: bluetoothPeripheral, createANewOneIfNecesssary: false)
        } else {
            bluetoothTransmitter = nil
        }

        return BluetoothPeripheralDisplayStatus(
            bluetoothTransmitter: bluetoothTransmitter,
            bluetoothPeripheral: bluetoothPeripheral,
            isDiscoveringNewPeripheral: bluetoothPeripheral == nil && (
                isScanning || bluetoothPeripheralManager?.isScanning() == true || nfcScanSuccessful
            )
        )
    }

    /// Uses an explicit scan start when this screen initiated the wait, including after Libre NFC.
    /// Otherwise, connecting, reconnecting, and healthy Dexcom waiting are anchored to the
    /// device's last Bluetooth state change so the timer survives ordinary UI refreshes.
    func updateConnectionWaitStartedAt(for connectionStatus: BluetoothPeripheralDisplayStatus) {
        guard !bluetoothAccessIsBlocked, connectionStatus.showsElapsedTime else {
            connectionWaitStartedAt = nil
            explicitlyStartedScanAt = nil
            return
        }

        if let explicitlyStartedScanAt {
            connectionWaitStartedAt = explicitlyStartedScanAt
        } else if let lastConnectionStatusChange = bluetoothPeripheral?.blePeripheral.lastConnectionStatusChangeTimeStamp {
            connectionWaitStartedAt = lastConnectionStatusChange
        } else if connectionWaitStartedAt == nil {
            connectionWaitStartedAt = Date()
        }
    }

    // Used by the disabled button state. The alert text is not needed here
    // because the detail footer explains the reason before the user taps.
    func activationIsBlockedForCurrentPeripheral() -> Bool {
        guard expectedBluetoothPeripheralType.category() == .CGM, !isNextSensor, !canBecomeNextSensor else { return false }

        return DirectWatchSettings.requiresLibreReturnBeforePhoneConnection
            || otherCGMTransmitterHasShouldConnectTrue() || !UserDefaults.standard.isMaster
    }

    // Keep the footer short so the Status section remains readable.
    // The full alert text is still used by canActivateCurrentPeripheral().
    func activationBlockedFooterMessageForCurrentPeripheral() -> String? {
        guard expectedBluetoothPeripheralType.category() == .CGM, !isNextSensor, !canBecomeNextSensor else { return nil }

        if DirectWatchSettings.requiresLibreReturnBeforePhoneConnection { return TextsDirectWatch.switchBackBeforeConnecting }

        if otherCGMTransmitterHasShouldConnectTrue() {
            return Texts_BluetoothPeripheralsView.noMultipleActiveCGMsAllowedFooter
        }

        if !UserDefaults.standard.isMaster {
            return Texts_BluetoothPeripheralView.cannotActiveCGMInFollowerMode
        }

        return nil
    }

    // Warning text has priority over the normal Dexcom mode footer because it
    // explains why the action button is disabled.
    func makeStatusFooterText(activationBlockedMessage: String?) -> String? {
        if let activationBlockedMessage = activationBlockedMessage {
            return "⚠️ " + activationBlockedMessage
        }

        if canBecomeNextSensor {
            return Texts_BluetoothPeripheralView.nextSensorConnectFooter
        }

        if let useOtherApp = dexcomUseOtherAppForStatusFooter() {
            return useOtherApp
                ? Texts_BluetoothPeripheralView.runningInCoexistenceMode
                : Texts_BluetoothPeripheralView.runningInPrimaryMode
        }

        return nil
    }

    // Primary and co-existence labels are localized text, but the leading symbol
    // is a fixed visual cue and should not be part of the localized string.
    func makeStatusFooterSystemImage(activationBlockedMessage: String?) -> String? {
        guard activationBlockedMessage == nil,
              let useOtherApp = dexcomUseOtherAppForStatusFooter() else {
            return nil
        }

        return dexcomModeSystemImage(useOtherApp: useOtherApp)
    }

    func dexcomUseOtherAppForStatusFooter() -> Bool? {
        switch expectedBluetoothPeripheralType {
        case .DexcomType:
            return (bluetoothPeripheral as? DexcomG5)?.useOtherApp
                ?? dexcomAddConfiguration?.useOtherApp
        case .DexcomG7Type:
            return (bluetoothPeripheral as? DexcomG7)?.useOtherApp
                ?? dexcomAddConfiguration?.useOtherApp
        default:
            return nil
        }
    }

    // The Dexcom mode symbol is a fixed UI marker.
    // It should change with the switch state but not be localized.
    func dexcomModeSystemImage(useOtherApp: Bool) -> String {
        DexcomConnectionMode(useOtherApp: useOtherApp).systemImage
    }

    func connectionTimestampTitle() -> String {
        guard let bluetoothPeripheral = bluetoothPeripheral,
              let bluetoothPeripheralManager = bluetoothPeripheralManager as? BluetoothPeripheralManager,
              bluetoothPeripheral.blePeripheral.lastConnectionStatusChangeTimeStamp != nil
        else {
            return Texts_BluetoothPeripheralView.connectedAt
        }

        return bluetoothPeripheralIsConnected(bluetoothPeripheral: bluetoothPeripheral, bluetoothPeripheralManager: bluetoothPeripheralManager)
            ? Texts_BluetoothPeripheralView.connectedAt
            : Texts_BluetoothPeripheralView.disConnectedAt
    }

    func transmitterIdDisplayText() -> String? {
        if transmitterIdTempValue == ConstantsBluetoothPairing.dummyDexcomG7TypeTransmitterId || transmitterIdTempValue == "DX" {
            return "Automatic"
        }

        return transmitterIdTempValue
    }

    func batterySymbol(percent: Int) -> BluetoothPeripheralDetailSymbol? {
        // Zero is a valid BLE Battery Level reported by devices such as EmaLink and OrangeLink,
        // so it must use the existing empty red symbol rather than being treated as unavailable.
        // Values outside the percentage range remain hidden instead of implying a battery state.
        guard BluetoothBatteryLevelPresentation.validRange.contains(percent) else { return nil }

        if percent <= BluetoothBatteryLevelPresentation.urgentUpperBound {
            return BluetoothPeripheralDetailSymbol(systemName: batterySystemName(percent: 0), color: Color(.systemRed))
        }
        if percent <= BluetoothBatteryLevelPresentation.warningUpperBound {
            return BluetoothPeripheralDetailSymbol(systemName: batterySystemName(percent: 25), color: ConstantsAppColors.warning)
        }

        switch percent {
        case ...65:
            return BluetoothPeripheralDetailSymbol(systemName: batterySystemName(percent: 50), color: .green)
        case 66...90:
            return BluetoothPeripheralDetailSymbol(systemName: batterySystemName(percent: 75), color: .green)
        default:
            return BluetoothPeripheralDetailSymbol(systemName: batterySystemName(percent: 100), color: .green)
        }
    }

    func batterySymbol(voltageB: Int32, family: DexcomBatteryFamily) -> BluetoothPeripheralDetailSymbol? {
        // The symbol is only a presentation of the family-aware Voltage B assessment. It does not
        // replace the independent status byte or sensor algorithm state reported by Dexcom.
        switch DexcomBatteryStatus(voltageB: Int(voltageB), family: family) {
        case .unknown:
            return nil
        case .red:
            return BluetoothPeripheralDetailSymbol(systemName: batterySystemName(percent: 0), color: Color(.systemRed))
        case .yellow:
            return BluetoothPeripheralDetailSymbol(systemName: batterySystemName(percent: 25), color: ConstantsAppColors.warning)
        case .green:
            return BluetoothPeripheralDetailSymbol(systemName: batterySystemName(percent: 100), color: .green)
        }
    }

    func batterySystemName(percent: Int) -> String {
        if #available(iOS 17.0, *) {
            return "battery.\(percent)percent"
        }

        switch percent {
        case 0:
            return "minus.plus.batteryblock.slash"
        case 25, 50:
            return "minus.plus.batteryblock"
        default:
            return "minus.plus.batteryblock.fill"
        }
    }

    func connectButtonHandler() {
        // Keep first-use scanning available so iOS can ask for Bluetooth permission.
        // Block denied/restricted access here too, in case an NFC retry calls this directly.
        guard CBManager.authorization != .denied && CBManager.authorization != .restricted else {
            refresh()
            return
        }
        guard let bluetoothPeripheralManager = bluetoothPeripheralManager else { return }

        checkIfNFCScanIsNeeded()

        if let bluetoothPeripheral = bluetoothPeripheral {
            if isNextSensor {
                confirmStopNextSensor()
            } else if canBecomeNextSensor {
                connectAsNextSensor(bluetoothPeripheral)
            } else if bluetoothPeripheral.blePeripheral.shouldconnect {
                setShouldConnectToFalse(for: bluetoothPeripheral, askUser: true)
            } else {
                guard canActivateCurrentPeripheral() else { return }

                if !nfcScanNeeded {
                    explicitlyStartedScanAt = Date()
                }

                bluetoothPeripheralManager.setConnectionEnabled(true, for: bluetoothPeripheral)

                // This row records the user's deliberate Connect action, not the transmitter's
                // automatic scan/retry loop. The store will pair it with the next successful generic
                // Bluetooth connection and expose exactly one useful completion row.
                if let source = TroubleshootingLogSource(
                    bluetoothPeripheralType: bluetoothPeripheral.bluetoothPeripheralType(),
                    transmitterID: bluetoothPeripheral.blePeripheral.transmitterId
                ) {
                    trace(
                        "user requested a connection to %{public}@",
                        log: log,
                        category: ConstantsLog.categoryBluetoothPeripheralViewController,
                        type: .info,
                        troubleshooting: .standard(.cgm(source: source, activity: .connectionRequested)),
                        source.name
                    )
                } else if let namedDevice = TroubleshootingBluetoothDeviceName(bluetoothPeripheral.blePeripheral.name) {
                    trace(
                        "user requested a connection to Bluetooth device %{public}@",
                        log: log,
                        category: ConstantsLog.categoryBluetoothPeripheralViewController,
                        type: .info,
                        troubleshooting: .standard(.bluetoothDevice(
                            name: namedDevice,
                            activity: .connectionRequested
                        )),
                        namedDevice.value
                    )
                }

                if let bluetoothTransmitter = bluetoothPeripheralManager.getBluetoothTransmitter(for: bluetoothPeripheral, createANewOneIfNecesssary: true) {
                    bluetoothTransmitter.bluetoothTransmitterDelegate = self
                    configureSpecificDelegate(for: bluetoothTransmitter)

                    if bluetoothPeripheral.bluetoothPeripheralType().needsNFCScanToConnect() {
                        let startScanningResult = bluetoothTransmitter.startScanning()
                        // a saved Gen 2 pairing goes straight to Bluetooth, without an NFC scan
                        nfcScanIsRunning = startScanningResult == .nfcScanNeeded
                        handleScanningResult(startScanningResult: startScanningResult)
                    } else {
                        bluetoothTransmitter.connect()
                    }
                }
            }
        } else if expectedBluetoothPeripheralType.needsTransmitterId(), transmitterIdTempValue == nil {
            requestTransmitterId()
        } else {
            requestScanForBluetoothPeripheral(type: expectedBluetoothPeripheralType)
        }

        refresh()
    }

    func canActivateCurrentPeripheral() -> Bool {
        guard expectedBluetoothPeripheralType.category() == .CGM, !isNextSensor, !canBecomeNextSensor else { return true }

        if DirectWatchSettings.requiresLibreReturnBeforePhoneConnection {
            pendingAlert = BluetoothPeripheralDetailAlert(
                title: TextsDirectWatch.title,
                message: TextsDirectWatch.switchBackBeforeConnecting
            )
            return false
        }

        if otherCGMTransmitterHasShouldConnectTrue() {
            pendingAlert = BluetoothPeripheralDetailAlert(
                title: Texts_Common.warning,
                message: Texts_BluetoothPeripheralsView.noMultipleActiveCGMsAllowed
            )
            return false
        }

        if !UserDefaults.standard.isMaster {
            pendingAlert = BluetoothPeripheralDetailAlert(
                title: Texts_Common.warning,
                message: Texts_BluetoothPeripheralView.cannotActiveCGMInFollowerMode
            )
            return false
        }

        return true
    }

    func otherCGMTransmitterHasShouldConnectTrue() -> Bool {
        guard let bluetoothPeripheralManager = bluetoothPeripheralManager else { return false }

        return bluetoothPeripheralManager.getBluetoothPeripherals().contains { bluetoothPeripheral in
            bluetoothPeripheral.bluetoothPeripheralType().category() == .CGM &&
                bluetoothPeripheral.blePeripheral.shouldconnect &&
                bluetoothPeripheral.blePeripheral.address != self.bluetoothPeripheral?.blePeripheral.address
        }
    }

    func setShouldConnectToFalse(for bluetoothPeripheral: BluetoothPeripheral, askUser: Bool) {
        if askUser {
            pendingAlert = BluetoothPeripheralDetailAlert(
                title: Texts_BluetoothPeripheralView.confirmDisconnectTitle,
                message: Texts_BluetoothPeripheralView.confirmDisconnectMessage,
                primaryButtonTitle: Texts_BluetoothPeripheralView.disconnect,
                primaryAction: { [weak self] in
                    self?.disconnect(bluetoothPeripheral: bluetoothPeripheral, userInitiated: true)
                },
                secondaryButtonTitle: Texts_Common.Cancel
            )
        } else {
            disconnect(bluetoothPeripheral: bluetoothPeripheral, userInitiated: false)
        }
    }

    func disconnect(bluetoothPeripheral: BluetoothPeripheral, userInitiated: Bool) {
        guard let bluetoothPeripheralManager = bluetoothPeripheralManager else { return }
        let troubleshootingSource = TroubleshootingLogSource(
            bluetoothPeripheralType: bluetoothPeripheral.bluetoothPeripheralType(),
            transmitterID: bluetoothPeripheral.blePeripheral.transmitterId
        )
        let namedDevice = TroubleshootingBluetoothDeviceName(bluetoothPeripheral.blePeripheral.name)

        bluetoothPeripheralManager.setConnectionEnabled(false, for: bluetoothPeripheral)
        nfcScanIsRunning = false

        // Log only after the user's persisted `shouldconnect` choice has been saved, and only when
        // the user confirmed Disconnect. NFC/authentication failure cleanup also reaches this helper
        // but must not be presented as something the user did.
        if userInitiated, let troubleshootingSource {
            trace(
                "user disconnected %{public}@",
                log: log,
                category: ConstantsLog.categoryBluetoothPeripheralViewController,
                type: .info,
                troubleshooting: .standard(.cgm(source: troubleshootingSource, activity: .disconnected)),
                troubleshootingSource.name
            )
        } else if userInitiated, let namedDevice {
            trace(
                "user disconnected Bluetooth device %{public}@",
                log: log,
                category: ConstantsLog.categoryBluetoothPeripheralViewController,
                type: .info,
                troubleshooting: .standard(.bluetoothDevice(name: namedDevice, activity: .disconnected)),
                namedDevice.value
            )
        }

        if isNextSensorEntry(bluetoothPeripheral) {
            // the current sensor stays as it is
            bluetoothPeripheralManager.stopUsingNextSensor()
        } else if let bluetoothTransmitter = bluetoothPeripheralManager.getBluetoothTransmitter(for: bluetoothPeripheral, createANewOneIfNecesssary: false), bluetoothTransmitter is CGMTransmitter {
            UserDefaults.standard.libre1DerivedAlgorithmParameters = nil
            UserDefaults.standard.stopActiveSensor = true
        }

        bluetoothPeripheralManager.setBluetoothTransmitterToNil(forBluetoothPeripheral: bluetoothPeripheral)
        refresh()
    }

    func delete(bluetoothPeripheral: BluetoothPeripheral) {
        guard let bluetoothPeripheralManager = bluetoothPeripheralManager else { return }
        let troubleshootingSource = TroubleshootingLogSource(
            bluetoothPeripheralType: bluetoothPeripheral.bluetoothPeripheralType(),
            transmitterID: bluetoothPeripheral.blePeripheral.transmitterId
        )
        let namedDevice = TroubleshootingBluetoothDeviceName(bluetoothPeripheral.blePeripheral.name)

        if !isNextSensorEntry(bluetoothPeripheral),
           let bluetoothTransmitter = bluetoothPeripheralManager.getBluetoothTransmitter(for: bluetoothPeripheral, createANewOneIfNecesssary: false), bluetoothTransmitter is CGMTransmitter {
            UserDefaults.standard.libre1DerivedAlgorithmParameters = nil
            UserDefaults.standard.stopActiveSensor = true
        }

        bluetoothPeripheralManager.deleteBluetoothPeripheral(bluetoothPeripheral: bluetoothPeripheral)

        // Deleting a configured CGM is a distinct user action from merely disconnecting it. CGMs use
        // the controlled family name. Other supported devices use the bounded display name requested
        // for the user-facing log. Addresses, aliases, and transmitter IDs remain developer-only.
        if let troubleshootingSource {
            trace(
                "user removed %{public}@",
                log: log,
                category: ConstantsLog.categoryBluetoothPeripheralViewController,
                type: .info,
                troubleshooting: .standard(.cgm(source: troubleshootingSource, activity: .removed)),
                troubleshootingSource.name
            )
        } else if let namedDevice {
            trace(
                "user removed Bluetooth device %{public}@",
                log: log,
                category: ConstantsLog.categoryBluetoothPeripheralViewController,
                type: .info,
                troubleshooting: .standard(.bluetoothDevice(name: namedDevice, activity: .removed)),
                namedDevice.value
            )
        }
        self.bluetoothPeripheral = nil
        closeDetailView()
    }

    func bluetoothPeripheralIsConnected(bluetoothPeripheral: BluetoothPeripheral, bluetoothPeripheralManager: BluetoothPeripheralManager) -> Bool {
        bluetoothPeripheralManager.getBluetoothTransmitter(for: bluetoothPeripheral, createANewOneIfNecesssary: false)?.getConnectionStatus() == .connected
    }

    func requestAlias() {
        guard let bluetoothPeripheral = bluetoothPeripheral else { return }

        presentTextEntryView(BluetoothPeripheralTextEntry(
            title: Texts_BluetoothPeripheralView.bluetoothPeripheralAlias,
            message: Texts_BluetoothPeripheralView.selectAliasText,
            keyboardType: .default,
            text: bluetoothPeripheral.blePeripheral.alias,
            placeholder: nil,
            actionTitle: Texts_Common.Ok,
            cancelTitle: Texts_Common.Cancel,
            actionHandler: { [weak self] text in
                self?.setAlias(text, for: bluetoothPeripheral)
            },
            actionIsEnabled: nil,
            inputValidator: nil
        ))
    }

    func setAlias(_ aliasText: String, for bluetoothPeripheral: BluetoothPeripheral) {
        let newAlias = aliasText.toNilIfLength0()

        if let newAlias = newAlias, let bluetoothPeripheralManager = bluetoothPeripheralManager {
            let aliasAlreadyExists = bluetoothPeripheralManager.getBluetoothPeripherals().contains { otherBluetoothPeripheral in
                otherBluetoothPeripheral.blePeripheral.address != bluetoothPeripheral.blePeripheral.address &&
                    otherBluetoothPeripheral.blePeripheral.alias == newAlias
            }

            if aliasAlreadyExists {
                pendingAlert = BluetoothPeripheralDetailAlert(
                    title: Texts_Common.warning,
                    message: Texts_BluetoothPeripheralView.aliasAlreadyExists
                )
                return
            }
        }

        bluetoothPeripheral.blePeripheral.alias = newAlias
        coreDataManager.saveChanges()
        refresh()
    }

    func showReadSuccessView() {
        guard let cachedTransmitterReadSuccessDisplay else { return }

        // Keep the footer tied to this transmitter, including saved inactive devices.
        let transmitterTitle = bluetoothPeripheral.map(Self.transmitterTitle) ?? expectedBluetoothPeripheralType.bluetoothPeripheralDisplayTitle
        presentReadSuccessView(cachedTransmitterReadSuccessDisplay, transmitterTitle)
    }

    func transmitterReadSuccessDetailIndicator() -> SettingsIndicator? {
        cachedTransmitterReadSuccessSummaryIndicatorColor.map { SettingsIndicator(color: $0) }
    }

    func libre3SensorStatusDetailIndicator(for status: Libre3SensorStatus?) -> SettingsIndicator {
        let indicatorColor: Color
        switch status?.severity {
        case .okay: indicatorColor = .green
        case .warmup: indicatorColor = ConstantsAppColors.warning
        case .warning, nil: indicatorColor = Color(.systemOrange)
        case .error: indicatorColor = Color(.systemRed)
        case .waiting: indicatorColor = Color(.systemGray)
        }
        return SettingsIndicator(color: indicatorColor)
    }

    /// Same colours as the Libre 3 sensor status.
    func libre2SensorStatusDetailIndicator(for status: Libre2SensorStatus) -> SettingsIndicator {
        switch status.severity {
        case .okay: return SettingsIndicator(color: .green)
        case .warmup: return SettingsIndicator(color: ConstantsAppColors.warning)
        case .warning: return SettingsIndicator(color: Color(.systemOrange))
        case .error: return SettingsIndicator(color: Color(.systemRed))
        case .waiting: return SettingsIndicator(color: Color(.systemGray))
        }
    }

    func sensorStatusDetailIndicator(for sensorStatus: String?) -> SettingsIndicator? {
        guard let sensorStatus = sensorStatus, !sensorStatus.isEmpty else {
            return nil
        }

        // Sensor status is stored as display text, so match the known Dexcom descriptions exactly.
        if let indicatorColor = DexcomAlgorithmState.indicatorColor(forDescription: sensorStatus) {
            return SettingsIndicator(color: color(for: indicatorColor))
        }

        if let indicatorColor = DexcomSessionStartResponse.indicatorColor(forDescription: sensorStatus) {
            return SettingsIndicator(color: color(for: indicatorColor))
        }

        return SettingsIndicator(color: color(for: .red))
    }

    func color(for sensorStatusIndicatorColor: DexcomSensorStatusIndicatorColor) -> Color {
        switch sensorStatusIndicatorColor {
        case .green:
            return .green
        case .yellow:
            return ConstantsAppColors.warning
        case .orange:
            return Color(.systemOrange)
        case .red:
            return Color(.systemRed)
        }
    }
}

private extension DexcomG6BluetoothSlot {
    var title: String {
        switch self {
        case .mobileApp:
            return Texts_BluetoothPeripheralView.dexcomG6MobileAppSlot
        case .medicalDevice:
            return Texts_BluetoothPeripheralView.dexcomG6MedicalDeviceSlot
        case .anubisExperimental:
            return Texts_BluetoothPeripheralView.dexcomG6AnubisSlot
        }
    }

    var shortTitle: String {
        switch self {
        case .mobileApp:
            return Texts_BluetoothPeripheralView.dexcomG6MobileAppSlotShort
        case .medicalDevice:
            return Texts_BluetoothPeripheralView.dexcomG6MedicalDeviceSlotShort
        case .anubisExperimental:
            return Texts_BluetoothPeripheralView.dexcomG6AnubisSlotShort
        }
    }

    var footer: String {
        switch self {
        case .mobileApp:
            return Texts_BluetoothPeripheralView.dexcomG6MobileAppSlotFooter
        case .medicalDevice:
            return Texts_BluetoothPeripheralView.dexcomG6MedicalDeviceSlotFooter
        case .anubisExperimental:
            return Texts_BluetoothPeripheralView.dexcomG6AnubisSlotFooter
        }
    }
}

private extension DexcomG7BluetoothSlot {
    var title: String {
        switch self {
        case .mobileApp: return Texts_BluetoothPeripheralView.dexcomG7MobileAppSlot
        case .medicalDevice: return Texts_BluetoothPeripheralView.dexcomG7MedicalDeviceSlot
        case .smartWatch: return Texts_BluetoothPeripheralView.dexcomG7SmartWatchSlot
        }
    }

    var shortTitle: String {
        switch self {
        case .mobileApp: return Texts_BluetoothPeripheralView.dexcomG7MobileAppSlotShort
        case .medicalDevice: return Texts_BluetoothPeripheralView.dexcomG7MedicalDeviceSlotShort
        case .smartWatch: return Texts_BluetoothPeripheralView.dexcomG7SmartWatchSlotShort
        }
    }

    var footer: String {
        switch self {
        case .mobileApp: return Texts_BluetoothPeripheralView.dexcomG7MobileAppSlotFooter
        case .medicalDevice: return Texts_BluetoothPeripheralView.dexcomG7MedicalDeviceSlotFooter
        case .smartWatch: return Texts_BluetoothPeripheralView.dexcomG7SmartWatchSlotFooter
        }
    }
}

// MARK: - Scanning and NFC

private extension BluetoothPeripheralDetailState {
    func requestScanForBluetoothPeripheral(type: BluetoothPeripheralType) {
        // An Ottai sensor is recognised by the signature of the imported material: no material, no scan.
        if type == .ottaiType, OttaiMaterialsStore.loadPending() == nil {
            pendingAlert = BluetoothPeripheralDetailAlert(
                title: Texts_BluetoothPeripheralView.ottaiMaterialSectionTitle,
                message: Texts_BluetoothPeripheralView.ottaiScanNeedsMaterial
            )
            return
        }

        guard libre2Pairing == nil, let notice = type.scanPreparationNotice else {
            scanForBluetoothPeripheral(type: type)
            return
        }

        pendingAlert = BluetoothPeripheralDetailAlert(
            title: notice.title,
            message: notice.message,
            primaryButtonTitle: Texts_BluetoothPeripheralView.scan,
            primaryAction: { [weak self] in
                // Let the confirmation alert dismiss before scanning can publish its result alert.
                DispatchQueue.main.async {
                    self?.scanForBluetoothPeripheral(type: type)
                }
            },
            secondaryButtonTitle: Texts_Common.Cancel
        )
    }

    func scanForBluetoothPeripheral(type: BluetoothPeripheralType) {
        guard bluetoothPeripheral == nil, let bluetoothPeripheralManager = bluetoothPeripheralManager else { return }
        guard !type.needsTransmitterId() || transmitterIdTempValue != nil else { return }

        if librePairing != nil || type.offersDiscoveryList {
            guard !isScanning else { return }
            // CoreBluetooth can initially return unknown before retrieving a saved sensor.
            // Show the pending handoff immediately and prevent duplicate transmitter creation.
            // Sibionics needs the same guard: a second tap during that window created a second
            // scanning transmitter for the same sensor.
            isScanning = true
            explicitlyStartedScanAt = Date()
            UIApplication.shared.isIdleTimerDisabled = true
            refresh()
        }
        previousScanningResult = nil
        if type.offersDiscoveryList {
            discoveredDevices.removeAll()
            selectedDiscoveredDeviceIdentifier = nil
            discoveryTransmitter = nil
            discoverySearchText = ""
        }

        // The button tap is the meaningful start of Add CGM. Lower-level scanning callbacks can fire
        // repeatedly as Bluetooth state changes, so they stay in developer tracing and are filtered
        // from the Activity Log. No entered transmitter identifier crosses this typed boundary.
        if let source = TroubleshootingLogSource(
            bluetoothPeripheralType: type,
            transmitterID: transmitterIdTempValue
        ) {
            trace(
                "user started adding %{public}@",
                log: log,
                category: ConstantsLog.categoryBluetoothPeripheralViewController,
                type: .info,
                troubleshooting: .standard(.cgm(source: source, activity: .addingStarted)),
                source.name
            )
        }

        var currentDexcomConfiguration = dexcomAddConfiguration
        currentDexcomConfiguration?.g6BluetoothSlot = dexcomG6BluetoothSlot
        currentDexcomConfiguration?.g7BluetoothSlot = dexcomG7BluetoothSlot

        // after the Libre setup screen the sensor has already been scanned
        if type.needsNFCScanToConnect() && libre2Pairing == nil {
            nfcScanIsRunning = true
        }

        bluetoothPeripheralManager.startScanningForNewDevice(
            type: type,
            transmitterId: transmitterIdTempValue,
            selectedPeripheralID: selectedHeartbeatPeripheralID,
            dexcomG6BluetoothSlot: dexcomG6BluetoothSlot,
            dexcomConfiguration: currentDexcomConfiguration,
            libre2Pairing: libre2Pairing,
            bluetoothTransmitterDelegate: self,
            callBackForScanningResult: { [weak self] startScanningResult in
                self?.handleScanningResult(startScanningResult: startScanningResult)
            },
            callback: { [weak self] bluetoothPeripheral in
                self?.handleFound(bluetoothPeripheral: bluetoothPeripheral)
            }
        )
    }

    func handleFound(bluetoothPeripheral: BluetoothPeripheral) {
        trace("in BluetoothPeripheralDetailState, callback. bluetoothPeripheral address = %{public}@, name = %{public}@", log: log, category: ConstantsLog.categoryBluetoothPeripheralViewController, type: .info, bluetoothPeripheral.blePeripheral.address, bluetoothPeripheral.blePeripheral.name)

        isScanning = false
        discoveredDevices.removeAll()
        selectedDiscoveredDeviceIdentifier = nil
        discoveryTransmitter = nil
        UIApplication.shared.isIdleTimerDisabled = false

        self.bluetoothPeripheral = bluetoothPeripheral
        bluetoothPeripheral.blePeripheral.transmitterId = transmitterIdTempValue

        if let dexcomG5 = bluetoothPeripheral as? DexcomG5 {
            dexcomG5.setBluetoothSlot(dexcomG6BluetoothSlot)
            if let dexcomAddConfiguration {
                dexcomG5.useOtherApp = dexcomAddConfiguration.useOtherApp
            }
            coreDataManager.saveChanges()
        }

        if let dexcomG7 = bluetoothPeripheral as? DexcomG7, var dexcomAddConfiguration {
            dexcomAddConfiguration.g7BluetoothSlot = dexcomG7BluetoothSlot
            dexcomG7.useOtherApp = dexcomAddConfiguration.useOtherApp
            dexcomG7.setBluetoothSlot(dexcomAddConfiguration.g7BluetoothSlot)
            dexcomG7.apply(sensorLabel: dexcomAddConfiguration.sensorLabel)
            coreDataManager.saveChanges()
        }

        if let bluetoothTransmitter = bluetoothPeripheralManager?.getBluetoothTransmitter(for: bluetoothPeripheral, createANewOneIfNecesssary: false) {
            bluetoothTransmitter.bluetoothTransmitterDelegate = self
            configureSpecificDelegate(for: bluetoothTransmitter)
        }

        refresh()
    }

    func handleScanningResult(startScanningResult: BluetoothTransmitter.startScanningResult) {
        guard startScanningResult != previousScanningResult else { return }

        previousScanningResult = startScanningResult

        if librePairing != nil || expectedBluetoothPeripheralType.offersDiscoveryList {
            switch startScanningResult {
            case .poweredOff, .unauthorized, .other:
                isScanning = false
                UIApplication.shared.isIdleTimerDisabled = false
            default: break
            }
        }

        switch startScanningResult {
        case .success:
            isScanning = true
            explicitlyStartedScanAt = explicitlyStartedScanAt ?? Date()
            UIApplication.shared.isIdleTimerDisabled = true

            if !expectedBluetoothPeripheralType.needsNFCScanToConnect() && librePairing == nil {
                pendingAlert = BluetoothPeripheralDetailAlert(title: Texts_HomeView.info, message: Texts_HomeView.startScanningInfo)
            }

        case .alreadyScanning, .alreadyConnected, .connecting:
            trace("in handleScanningResult, scanning not started. Scanning result = %{public}@", log: log, category: ConstantsLog.categoryBluetoothPeripheralViewController, type: .error, startScanningResult.description())
            // A recovered Libre 3 can retrieve its known peripheral and begin connecting before
            // startScanning returns. Keep the handoff visible until handleFound adopts that device.
            isScanning = librePairing != nil && bluetoothPeripheral == nil
            if isScanning {
                explicitlyStartedScanAt = explicitlyStartedScanAt ?? Date()
                UIApplication.shared.isIdleTimerDisabled = true
            } else if expectedBluetoothPeripheralType.offersDiscoveryList {
                UIApplication.shared.isIdleTimerDisabled = false
            }

        case .poweredOff:
            isScanning = false
            trace("in handleScanningResult, scanning not started. Bluetooth is not on", log: log, category: ConstantsLog.categoryBluetoothPeripheralViewController, type: .error)
            pendingAlert = BluetoothPeripheralDetailAlert(title: Texts_Common.warning, message: Texts_HomeView.bluetoothIsNotOn)

        case .other(let reason):
            isScanning = false
            trace("in handleScanningResult, scanning not started. Scanning result = %{public}@", log: log, category: ConstantsLog.categoryBluetoothPeripheralViewController, type: .error, reason)

        case .unauthorized:
            isScanning = false
            trace("in handleScanningResult, scanning not started. Scanning result = unauthorized", log: log, category: ConstantsLog.categoryBluetoothPeripheralViewController, type: .error)
            pendingAlert = BluetoothPeripheralDetailAlert(title: Texts_Common.warning, message: Texts_HomeView.bluetoothIsNotAuthorized)

        case .unknown:
            trace("in handleScanningResult, scanning not started. This always happens when a BluetoothTransmitter starts scanning. We should now see a new call to handleScanningResult", log: log, category: ConstantsLog.categoryBluetoothPeripheralViewController, type: .info)

        case .nfcScanNeeded:
            trace("in handleScanningResult, an NFC scan is required before BLE scanning will be started. Scanning result = nfcScanNeeded", log: log, category: ConstantsLog.categoryBluetoothPeripheralViewController, type: .error)
        }

        refresh()
    }

    func checkIfNFCScanIsNeeded() {
        nfcScanNeeded = false
        nfcScanSuccessful = false

        if bluetoothPeripheral?.bluetoothPeripheralType().needsNFCScanToConnect() == true {
            nfcScanNeeded = true
        }

        if expectedBluetoothPeripheralType.needsNFCScanToConnect() {
            nfcScanNeeded = true
        }

        UserDefaults.standard.nfcScanSuccessful = false
        UserDefaults.standard.nfcScanFailed = false
    }

    func nfcScanFailed(for bluetoothPeripheral: BluetoothPeripheral?) {
        if let bluetoothPeripheral = bluetoothPeripheral {
            setShouldConnectToFalse(for: bluetoothPeripheral, askUser: false)
        } else {
            refresh()
        }

        pendingAlert = BluetoothPeripheralDetailAlert(
            title: TextsLibreNFC.nfcScanFailedTitle,
            message: TextsLibreNFC.nfcScanFailedMessage,
            primaryButtonTitle: TextsLibreNFC.nfcScanFailedScanAgainButton,
            primaryAction: { [weak self] in
                AudioServicesPlaySystemSound(1102)
                self?.checkIfNFCScanIsNeeded()
                self?.connectButtonHandler()
            },
            secondaryButtonTitle: Texts_Common.Cancel,
            secondaryAction: { [weak self] in
                if bluetoothPeripheral == nil {
                    self?.closeDetailView()
                } else {
                    self?.checkIfNFCScanIsNeeded()
                    self?.refresh()
                }
            }
        )
    }

    func addObserversIfNeeded() {
        guard !didAddObservers else { return }

        UserDefaults.standard.addObserver(self, forKeyPath: UserDefaults.Key.nfcScanFailed.rawValue, options: .new, context: nil)
        UserDefaults.standard.addObserver(self, forKeyPath: UserDefaults.Key.nfcScanSuccessful.rawValue, options: .new, context: nil)
        libre3Observer = NotificationCenter.default.addObserver(forName: .libre3StateChanged, object: nil, queue: .main) { [weak self] _ in
            self?.refresh()
        }
        didAddObservers = true
    }

    func removeObserversIfNeeded() {
        guard didAddObservers else { return }

        UserDefaults.standard.removeObserver(self, forKeyPath: UserDefaults.Key.nfcScanFailed.rawValue)
        UserDefaults.standard.removeObserver(self, forKeyPath: UserDefaults.Key.nfcScanSuccessful.rawValue)
        if let libre3Observer { NotificationCenter.default.removeObserver(libre3Observer) }
        libre3Observer = nil
        didAddObservers = false
    }

    func handleObserved(userDefaultsKey: UserDefaults.Key) {
        switch userDefaultsKey {
        case .nfcScanFailed:
            guard UserDefaults.standard.nfcScanFailed else { return }

            nfcScanSuccessful = false
            nfcScanNeeded = false
            nfcScanIsRunning = false

            trace("in observeValue, nfcScanFailed has been set to true so will disconnect and offer to scan again", log: log, category: ConstantsLog.categoryBluetoothPeripheralViewController, type: .error)
            nfcScanFailed(for: bluetoothPeripheral)

        case .nfcScanSuccessful:
            guard UserDefaults.standard.nfcScanSuccessful else { return }

            nfcScanSuccessful = true
            nfcScanNeeded = false
            nfcScanIsRunning = false
            explicitlyStartedScanAt = Date()

            trace("in observeValue, nfcScanSuccessful has been set to true so will inform the user and try and update the connection status to Scanning", log: log, category: ConstantsLog.categoryBluetoothPeripheralViewController, type: .error)
            pendingAlert = BluetoothPeripheralDetailAlert(title: TextsLibreNFC.nfcScanSuccessfulTitle, message: TextsLibreNFC.nfcScanSuccessfulMessage)
            refresh()

        default:
            break
        }
    }
}

// MARK: - Transmitter ID

private extension BluetoothPeripheralDetailState {
    func requestTransmitterId() {
        let isGenericHeartbeat = expectedBluetoothPeripheralType == .Libre3HeartBeatType
        var transmitterIdTitleText = Texts_SettingsView.labelTransmitterId
        var transmitterIdMessageText = Texts_SettingsView.labelGiveTransmitterId
        var placeholder = "00000"
        var actionIsEnabled: ((String) -> Bool)?
        var textInputAutocapitalization = TextInputAutocapitalization.words

        switch expectedBluetoothPeripheralType {
        case .Libre3HeartBeatType:
            transmitterIdTitleText = Texts_BluetoothPeripheralView.addHeartbeat
            transmitterIdMessageText = Texts_BluetoothPeripheralView.heartbeatPreparation
            placeholder = Texts_BluetoothPeripheralView.heartbeatManualPlaceholder
            textInputAutocapitalization = .never
            actionIsEnabled = { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        case .DexcomType:
            textInputAutocapitalization = .characters
            actionIsEnabled = { $0.count == 6 }
        case .DexcomG7Type, .DexcomG7HeartBeatType:
            transmitterIdMessageText = Texts_SettingsView.dexcomG7Message
            placeholder = "DX0000"
        default:
            break
        }

        var textEntry = BluetoothPeripheralTextEntry(
            title: transmitterIdTitleText,
            message: transmitterIdMessageText,
            keyboardType: .alphabet,
            textInputAutocapitalization: textInputAutocapitalization,
            text: transmitterIdTempValue,
            placeholder: placeholder,
            actionTitle: isGenericHeartbeat ? Texts_BluetoothPeripheralView.connect : Texts_Common.Ok,
            cancelTitle: Texts_Common.Cancel,
            actionHandler: { [weak self] transmitterId in
                guard let self else { return }
                if isGenericHeartbeat {
                    self.connectHeartbeat(name: transmitterId.trimmingCharacters(in: .whitespacesAndNewlines), identifier: nil)
                } else {
                    self.setTransmitterId(transmitterId)
                }
            },
            actionIsEnabled: actionIsEnabled,
            inputValidator: { [weak self] transmitterId in
                self?.expectedBluetoothPeripheralType.validateTransmitterId(transmitterId: transmitterId)
            }
        )
        if isGenericHeartbeat {
            // Saved devices can be reconnected from their existing detail screens.
            let savedPeripherals = bluetoothPeripheralManager?.getBluetoothPeripherals() ?? []
            let excludedIDs = Set(savedPeripherals.compactMap { UUID(uuidString: $0.blePeripheral.address) })
            textEntry.nearbyDevicePicker = (excludedIDs, { [weak self] device in
                self?.connectHeartbeat(name: device.name, identifier: device.id)
            })
        }
        presentTextEntryView(textEntry)
    }

    func connectHeartbeat(name: String, identifier: UUID?) {
        selectedHeartbeatPeripheralID = identifier
        setTransmitterId(name)
        // Let the name screen dismiss before a scan result presents an alert.
        DispatchQueue.main.async { [weak self] in
            self?.requestScanForBluetoothPeripheral(type: .Libre3HeartBeatType)
        }
    }

    func setTransmitterId(_ transmitterId: String) {
        // Only G5/G6 transmitter IDs must be uppercase. Other Bluetooth names can use mixed case.
        let transmitterIdValue = expectedBluetoothPeripheralType == .DexcomType ? transmitterId.uppercased() : transmitterId

        transmitterIdTempValue = transmitterIdValue.toNilIfLength0() ?? ConstantsBluetoothPairing.dummyDexcomG7TypeTransmitterId

        refresh()
    }

    func requestDexcomG6BluetoothSlot() {
        let isAnubis = (bluetoothPeripheral as? DexcomG5)?.isAnubis == true
        let slots = DexcomG6BluetoothSlot.allCases
            .filter { slot in
                slot != .anubisExperimental || isAnubis
            }
            .sorted { $0.rawValue < $1.rawValue }

        presentSelectionListView(BluetoothPeripheralSelectionList(
            title: Texts_BluetoothPeripheralView.dexcomG6BluetoothSlot,
            explanation: Texts_BluetoothPeripheralView.dexcomBluetoothChannelSelectionExplanation,
            data: slots.map(\.title),
            selectedRow: slots.firstIndex(of: dexcomG6BluetoothSlot),
            emphasizesParenthesizedSuffix: true,
            actionHandler: { [weak self] index in
                guard slots.indices.contains(index) else { return }
                self?.selectDexcomG6BluetoothSlot(slots[index])
            }
        ))
    }

    func selectDexcomG6BluetoothSlot(_ slot: DexcomG6BluetoothSlot) {
        guard slot != dexcomG6BluetoothSlot else { return }

        if slot == .medicalDevice || slot == .anubisExperimental {
            pendingAlert = BluetoothPeripheralDetailAlert(
                title: Texts_Common.warning,
                message: slot == .medicalDevice
                    ? Texts_BluetoothPeripheralView.dexcomG6MedicalDeviceSlotWarning
                    : Texts_BluetoothPeripheralView.dexcomG6AnubisSlotWarning,
                primaryButtonTitle: Texts_Common.yes,
                primaryAction: { [weak self] in
                    self?.setDexcomG6BluetoothSlot(slot)
                },
                secondaryButtonTitle: Texts_Common.Cancel
            )
        } else {
            setDexcomG6BluetoothSlot(slot)
        }
    }

    func phoneBluetoothSlotIsAvailable(_ slot: UInt8, family: DirectWatchTransmitterFamily) -> Bool {
        let transmitterID = family == .g7
            ? bluetoothPeripheral.flatMap { DirectWatchDexcomPhone.transmitterID(for: $0.blePeripheral) }
            : transmitterIdTempValue
        guard DirectWatchDexcomPhone.hasPhoneSlotConflict(
            slot, transmitterID: transmitterID ?? transmitterIdTempValue, family: family
        ) else { return true }
        pendingAlert = BluetoothPeripheralDetailAlert(
            title: Texts_Common.warning,
            message: TextsDirectWatch.slotConflict
        )
        return false
    }

    func setDexcomG6BluetoothSlot(_ slot: DexcomG6BluetoothSlot) {
        guard phoneBluetoothSlotIsAvailable(slot.rawValue, family: .g6) else { return }
        guard slot != .anubisExperimental || (bluetoothPeripheral as? DexcomG5)?.isAnubis == true else { return }

        let previousSlot = dexcomG6BluetoothSlot
        guard slot != previousSlot else { return }

        dexcomG6BluetoothSlot = slot

        if let dexcomG5 = bluetoothPeripheral as? DexcomG5 {
            dexcomG5.setBluetoothSlot(slot)
            coreDataManager.saveChanges()
        }

        if let bluetoothPeripheral,
           let transmitter = bluetoothPeripheralManager?.getBluetoothTransmitter(
               for: bluetoothPeripheral,
               createANewOneIfNecesssary: false
           ) as? CGMG5Transmitter {
            transmitter.bluetoothSlot = slot
        }

        trace(
            "Dexcom Bluetooth channel was changed from '%{public}@' (0x%{public}@) to '%{public}@' (0x%{public}@)",
            log: log,
            category: ConstantsLog.categoryBluetoothPeripheralViewController,
            type: .info,
            troubleshooting: .standard(.configuration(.dexcomBluetoothChannelChanged(TroubleshootingDexcomBluetoothChannel(slot)))),
            TroubleshootingDexcomBluetoothChannel(previousSlot).name,
            String(format: "%02X", previousSlot.rawValue),
            TroubleshootingDexcomBluetoothChannel(slot).name,
            String(format: "%02X", slot.rawValue)
        )

        refresh()
    }

    func requestDexcomG7BluetoothSlot(dexcomG7: DexcomG7?) {
        let slots = DexcomG7BluetoothSlot.allCases.sorted { $0.rawValue < $1.rawValue }
        presentSelectionListView(BluetoothPeripheralSelectionList(
            title: Texts_BluetoothPeripheralView.dexcomG7BluetoothSlot,
            explanation: Texts_BluetoothPeripheralView.dexcomBluetoothChannelSelectionExplanation,
            data: slots.map(\.title),
            selectedRow: slots.firstIndex(of: dexcomG7BluetoothSlot),
            emphasizesParenthesizedSuffix: true,
            actionHandler: { [weak self] index in
                guard slots.indices.contains(index) else { return }
                self?.selectDexcomG7BluetoothSlot(slots[index], dexcomG7: dexcomG7)
            }
        ))
    }

    func selectDexcomG7BluetoothSlot(_ slot: DexcomG7BluetoothSlot, dexcomG7: DexcomG7?) {
        guard slot != dexcomG7BluetoothSlot else { return }
        setDexcomG7BluetoothSlot(slot, dexcomG7: dexcomG7)
    }

    func setDexcomG7BluetoothSlot(_ slot: DexcomG7BluetoothSlot, dexcomG7: DexcomG7?) {
        guard phoneBluetoothSlotIsAvailable(slot.rawValue, family: .g7) else { return }
        let previousSlot = dexcomG7BluetoothSlot
        guard slot != previousSlot else { return }

        dexcomG7BluetoothSlot = slot
        if let dexcomG7 {
            dexcomG7.setBluetoothSlot(slot)
            coreDataManager.saveChanges()
        }

        if let dexcomG7,
           let transmitter = bluetoothPeripheralManager?.getBluetoothTransmitter(
            for: dexcomG7,
            createANewOneIfNecesssary: false
        ) as? CGMG7Transmitter {
            transmitter.transitionToBluetoothSlot(slot)
        }

        trace(
            "Dexcom G7 Bluetooth channel was changed from '%{public}@' (0x%{public}@) to '%{public}@' (0x%{public}@)",
            log: log,
            category: ConstantsLog.categoryBluetoothPeripheralViewController,
            type: .info,
            troubleshooting: .standard(.configuration(.dexcomBluetoothChannelChanged(TroubleshootingDexcomBluetoothChannel(slot)))),
            TroubleshootingDexcomBluetoothChannel(previousSlot).name,
            String(format: "%02X", previousSlot.rawValue),
            TroubleshootingDexcomBluetoothChannel(slot).name,
            String(format: "%02X", slot.rawValue)
        )

        refresh()
    }
}

// MARK: - Algorithm and Calibration

private extension BluetoothPeripheralDetailState {
    func requestSibionics2AuthenticationAddress(for bluetoothPeripheral: BluetoothPeripheral) {
        let address = bluetoothPeripheral.blePeripheral.address
        presentTextEntryView(BluetoothPeripheralTextEntry(
            title: Texts_BluetoothPeripheralView.sibionics2BluetoothAddressTitle,
            message: Texts_BluetoothPeripheralView.sibionics2BluetoothAddressFooter,
            keyboardType: .asciiCapable,
            text: Sibionics2AuthenticationAddress.override(for: address),
            placeholder: "AA:BB:CC:DD:EE:FF",
            actionTitle: Texts_Common.Ok,
            cancelTitle: Texts_Common.Cancel,
            actionHandler: { [weak self] text in
                self?.saveSibionics2AuthenticationAddress(text, for: bluetoothPeripheral)
            },
            actionIsEnabled: { text in
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                return trimmed.isEmpty || Sibionics2AuthenticationAddress.normalize(trimmed) != nil
            },
            inputValidator: { text in
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty, Sibionics2AuthenticationAddress.normalize(trimmed) == nil else {
                    return nil
                }
                return Texts_BluetoothPeripheralView.sibionics2BluetoothAddressInvalid
            }
        ))
    }

    func saveSibionics2AuthenticationAddress(_ text: String, for bluetoothPeripheral: BluetoothPeripheral) {
        let address = bluetoothPeripheral.blePeripheral.address
        let previousValue = Sibionics2AuthenticationAddress.override(for: address)
        guard Sibionics2AuthenticationAddress.setOverride(text, for: address) else { return }
        let updatedValue = Sibionics2AuthenticationAddress.override(for: address)
        if previousValue != updatedValue {
            (bluetoothPeripheralManager?.getBluetoothTransmitter(
                for: bluetoothPeripheral,
                createANewOneIfNecesssary: false
            ) as? CGMSibionics2Transmitter)?.authenticationAddressDidChange(for: address)
        }
        refresh()
    }

    func requestSibionics2ProbeCode(for bluetoothPeripheral: BluetoothPeripheral) {
        let address = bluetoothPeripheral.blePeripheral.address
        presentTextEntryView(BluetoothPeripheralTextEntry(
            title: Texts_BluetoothPeripheralView.sibionics2ProbeCodeTitle,
            message: Texts_BluetoothPeripheralView.sibionics2ProbeCodeFooter,
            keyboardType: .asciiCapable,
            text: Sibionics2Configuration.probeCode(for: address),
            placeholder: "EU2VCZUQPSHD5Q",
            actionTitle: Texts_Common.Ok,
            cancelTitle: Texts_Common.Cancel,
            actionHandler: { [weak self] text in
                self?.saveSibionics2ProbeCode(text, for: bluetoothPeripheral)
            },
            actionIsEnabled: { text in
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                return trimmed.isEmpty || Sibionics2FactorySensitivity.decodeProbe(trimmed) != nil
            },
            inputValidator: { text in
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty, Sibionics2FactorySensitivity.decodeProbe(trimmed) == nil else { return nil }
                return Texts_BluetoothPeripheralView.sibionics2ProbeCodeInvalid
            }
        ))
    }

    /// Factory sensitivity typed by hand (JugglucoNG's override); empty returns to the codes.
    func requestSibionicsManualSensitivity(for bluetoothPeripheral: BluetoothPeripheral) {
        let address = bluetoothPeripheral.blePeripheral.address
        func parse(_ text: String) -> Double? {
            Double(text.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: "."))
        }
        presentTextEntryView(BluetoothPeripheralTextEntry(
            title: Texts_BluetoothPeripheralView.sibionicsManualSensitivityTitle,
            message: Texts_BluetoothPeripheralView.sibionicsManualSensitivityMessage,
            keyboardType: .decimalPad,
            text: Sibionics2Configuration.manualSensitivity(for: address)?.stringWithoutTrailingZeroes,
            placeholder: "1.27",
            actionTitle: Texts_Common.Ok,
            cancelTitle: Texts_Common.Cancel,
            actionHandler: { [weak self] text in
                guard let self else { return }
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                let value = trimmed.isEmpty ? nil : parse(trimmed)
                guard Sibionics2Configuration.manualSensitivity(for: address) != value else { self.refresh(); return }
                Sibionics2Configuration.setManualSensitivity(value, for: address)
                trace("Sibionics manual sensitivity was %{public}@", log: self.log, category: ConstantsLog.categoryBluetoothPeripheralViewController,
                      type: .info, value.map { "set to \($0)" } ?? "removed")
                self.sensitivityInputDidChange(for: bluetoothPeripheral)
            },
            actionIsEnabled: { text in
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                return trimmed.isEmpty || parse(trimmed).map(Sibionics2FactorySensitivity.isSupported) == true
            },
            inputValidator: { text in
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty, parse(trimmed).map(Sibionics2FactorySensitivity.isSupported) != true else { return nil }
                return Texts_BluetoothPeripheralView.sibionicsManualSensitivityMessage
            }
        ))
    }

    /// Opens the camera for the Sibionics 1 sensor label.
    func requestSibionics1LabelScan(for bluetoothPeripheral: BluetoothPeripheral) {
        sensorLabelScan = SensorLabelScanRequest.sibionics(.sibionics1) { [weak self] code in
            guard case .shortCode(let shortCode) = code else { return }
            self?.saveSibionicsLabelShortCode(shortCode, for: bluetoothPeripheral)
        }
    }

    /// Optional alternative to typing the Sibionics 2 probe code: read it from the label.
    func requestSibionics2LabelScan(for bluetoothPeripheral: BluetoothPeripheral) {
        sensorLabelScan = SensorLabelScanRequest.sibionics(.sibionics2) { [weak self] code in
            switch code {
            case .probeCode(let probeCode):
                // The probe code supersedes a short code scanned from an older label.
                Sibionics2Configuration.setLabelShortCode(nil, for: bluetoothPeripheral.blePeripheral.address)
                self?.saveSibionics2ProbeCode(probeCode, for: bluetoothPeripheral)
            case .shortCode(let shortCode):
                // Only a probe code outranks the label's short code, so clear an older one.
                let address = bluetoothPeripheral.blePeripheral.address
                if Sibionics2Configuration.probeCode(for: address) != nil,
                   Sibionics2Configuration.labelShortCode(for: address) == shortCode {
                    // Same label code: clearing the probe alone changes sensitivity.
                    Sibionics2Configuration.setProbeCode(nil, for: address)
                    self?.sensitivityInputDidChange(for: bluetoothPeripheral)
                } else {
                    Sibionics2Configuration.setProbeCode(nil, for: address)
                    self?.saveSibionicsLabelShortCode(shortCode, for: bluetoothPeripheral)
                }
            }
        }
    }

    func saveSibionicsLabelShortCode(_ shortCode: String?, for bluetoothPeripheral: BluetoothPeripheral) {
        let address = bluetoothPeripheral.blePeripheral.address
        guard Sibionics2Configuration.labelShortCode(for: address) != shortCode else { refresh(); return }
        Sibionics2Configuration.setLabelShortCode(shortCode, for: address)
        trace("Sibionics label short code was %{public}@",
              log: log, category: ConstantsLog.categoryBluetoothPeripheralViewController,
              type: .info, shortCode.map { "scanned: \($0)" } ?? "removed")
        sensitivityInputDidChange(for: bluetoothPeripheral)
    }

    /// A different factory sensitivity invalidates the stock state: replay history with it.
    private func sensitivityInputDidChange(for bluetoothPeripheral: BluetoothPeripheral) {
        (bluetoothPeripheralManager?.getBluetoothTransmitter(
            for: bluetoothPeripheral,
            createANewOneIfNecesssary: false
        ) as? CGMSibionics2Transmitter)?.probeCodeDidChange(for: bluetoothPeripheral.blePeripheral.address)
        refresh()
    }

    func saveSibionics2ProbeCode(_ text: String, for bluetoothPeripheral: BluetoothPeripheral) {
        let address = bluetoothPeripheral.blePeripheral.address
        let previousCode = Sibionics2Configuration.probeCode(for: address)
        guard Sibionics2Configuration.setProbeCode(text, for: address) else { return }
        let updatedCode = Sibionics2Configuration.probeCode(for: address)
        guard previousCode != updatedCode else { refresh(); return }

        (bluetoothPeripheralManager?.getBluetoothTransmitter(
            for: bluetoothPeripheral,
            createANewOneIfNecesssary: false
        ) as? CGMSibionics2Transmitter)?.probeCodeDidChange(for: address)

        trace(
            "Sibionics 2 sensor probe code was %{public}@",
            log: log,
            category: ConstantsLog.categoryBluetoothPeripheralViewController,
            type: .info,
            updatedCode == nil ? "cleared; advertisement fallback restored" : "updated"
        )
        refresh()
    }

    func saveSibionics2CalibrationMode(_ mode: Sibionics2CalibrationMode, for bluetoothPeripheral: BluetoothPeripheral) {
        let address = bluetoothPeripheral.blePeripheral.address
        guard mode != Sibionics2Configuration.calibrationMode(for: address),
              Sibionics2Configuration.setCalibrationMode(mode, for: address) else { return }
        bluetoothPeripheralManager?.cgmConfigurationDidChange(for: bluetoothPeripheral)
        trace("Sibionics 2 calibration method changed to %{public}@",
              log: log, category: ConstantsLog.categoryBluetoothPeripheralViewController,
              type: .info, mode.title)
        refresh()
    }

    func saveSibionics2CalibrationWeighting(_ weighting: Sibionics2CalibrationWeighting, for bluetoothPeripheral: BluetoothPeripheral) {
        let address = bluetoothPeripheral.blePeripheral.address
        guard weighting != Sibionics2Configuration.calibrationWeighting(for: address),
              Sibionics2Configuration.setCalibrationWeighting(weighting, for: address) else { return }
        // Same refresh as a method change: the calibrator is rebuilt with the new profile.
        bluetoothPeripheralManager?.cgmConfigurationDidChange(for: bluetoothPeripheral)
        trace("Sibionics calibration weighting changed to %{public}@",
              log: log, category: ConstantsLog.categoryBluetoothPeripheralViewController,
              type: .info, weighting.title)
        refresh()
    }

    func saveSibionics2AutoReset(_ enabled: Bool, for bluetoothPeripheral: BluetoothPeripheral) {
        let address = bluetoothPeripheral.blePeripheral.address
        guard enabled != Sibionics2Configuration.autoResetEnabled(for: address),
              Sibionics2Configuration.setAutoResetEnabled(enabled, for: address) else { return }
        (bluetoothPeripheralManager?.getBluetoothTransmitter(
            for: bluetoothPeripheral,
            createANewOneIfNecesssary: false
        ) as? CGMSibionics2Transmitter)?.autoResetSettingDidChange(for: address)
        refresh()
    }

    func confirmSibionics2Reset(for bluetoothPeripheral: BluetoothPeripheral) {
        pendingAlert = BluetoothPeripheralDetailAlert(
            title: Texts_BluetoothPeripheralView.sibionics2ResetConfirmTitle,
            message: Texts_BluetoothPeripheralView.sibionics2ResetConfirmMessage,
            primaryButtonTitle: Texts_BluetoothPeripheralView.sibionics2ResetTitle,
            primaryAction: { [weak self] in
                (self?.bluetoothPeripheralManager?.getBluetoothTransmitter(
                    for: bluetoothPeripheral,
                    createANewOneIfNecesssary: true
                ) as? CGMSibionics2Transmitter)?.requestSensorReset(
                    for: bluetoothPeripheral.blePeripheral.address
                )
                self?.pendingAlert = nil
                self?.refresh()
            },
            secondaryButtonTitle: Texts_Common.Cancel
        )
    }

    func algorithmChangeRequiresLibreReturn(for peripheral: BluetoothPeripheral) -> Bool {
        // A sensor saved in xDrip Algorithm mode by an earlier build can still be restored to Native to allow Return.
        guard let libre2 = peripheral as? Libre2, libre2.blePeripheral.webOOPEnabled else { return false }
        return DirectWatchSettings.requiresLibreReturnBeforeChangingAlgorithm(for: libre2.objectID)
    }

    func requestAlgorithmType() {
        guard let bluetoothPeripheral, !algorithmChangeRequiresLibreReturn(for: bluetoothPeripheral) else { return }

        let currentAlgorithmType = bluetoothPeripheral.blePeripheral.webOOPEnabled ? AlgorithmType.nativeAlgorithm : AlgorithmType.xDripAlgorithm
        let data = AlgorithmType.allCases.map { $0.description }
        let selectedRow = AlgorithmType.allCases.firstIndex(of: currentAlgorithmType)

        presentSelectionListView(BluetoothPeripheralSelectionList(
            title: Texts_SettingsView.labelAlgorithmType,
            data: data,
            selectedRow: selectedRow,
            actionHandler: { [weak self] index in
                self?.confirmAlgorithmChange(index: index, selectedRow: selectedRow, oldAlgorithmType: currentAlgorithmType, bluetoothPeripheral: bluetoothPeripheral)
            }
        ))
    }

    func confirmAlgorithmChange(index: Int, selectedRow: Int?, oldAlgorithmType: AlgorithmType, bluetoothPeripheral: BluetoothPeripheral) {
        guard index != selectedRow else { return }

        let newAlgorithmType = AlgorithmType(rawValue: index) ?? .nativeAlgorithm

        pendingAlert = BluetoothPeripheralDetailAlert(
            title: Texts_SettingsView.labelAlgorithmType,
            message: newAlgorithmType == .nativeAlgorithm ? Texts_BluetoothPeripheralView.confirmAlgorithmChangeToTransmitterMessage : Texts_BluetoothPeripheralView.confirmAlgorithmChangeToxDripMessage,
            primaryButtonTitle: Texts_BluetoothPeripheralView.confirm,
            primaryAction: { [weak self] in
                self?.setAlgorithmType(newAlgorithmType, oldAlgorithmType: oldAlgorithmType, bluetoothPeripheral: bluetoothPeripheral)
            },
            secondaryButtonTitle: Texts_Common.Cancel
        )
    }

    func setAlgorithmType(_ newAlgorithmType: AlgorithmType, oldAlgorithmType: AlgorithmType, bluetoothPeripheral: BluetoothPeripheral) {
        // A handoff can start from the Watch while the confirmation alert is open.
        guard let bluetoothPeripheralManager, !algorithmChangeRequiresLibreReturn(for: bluetoothPeripheral) else {
            refresh()
            return
        }

        bluetoothPeripheral.blePeripheral.webOOPEnabled = newAlgorithmType == .nativeAlgorithm
        bluetoothPeripheralManager.receivedNewValue(webOOPEnabled: newAlgorithmType == .nativeAlgorithm, for: bluetoothPeripheral)

        if newAlgorithmType == .nativeAlgorithm {
            bluetoothPeripheral.blePeripheral.nonFixedSlopeEnabled = false
            bluetoothPeripheralManager.receivedNewValue(nonFixedSlopeEnabled: false, for: bluetoothPeripheral)
        }

        coreDataManager.saveChanges()
        webOOPAndNonFixedSlopeVisibilityIsKnown = false

        trace("Algorithm type was changed from '%{public}@' to '%{public}@'", log: log, category: ConstantsLog.categoryBluetoothPeripheralViewController, type: .info, oldAlgorithmType.description, newAlgorithmType.description)
        refresh()
    }

    func requestCalibrationType() {
        guard let bluetoothPeripheral = bluetoothPeripheral, !bluetoothPeripheral.blePeripheral.webOOPEnabled else { return }

        let currentCalibrationType = bluetoothPeripheral.blePeripheral.nonFixedSlopeEnabled ? CalibrationType.multiPoint : CalibrationType.singlePoint
        let data = CalibrationType.allCases.map { $0.description }
        let selectedRow = CalibrationType.allCases.firstIndex(of: currentCalibrationType)

        presentSelectionListView(BluetoothPeripheralSelectionList(
            title: Texts_SettingsView.labelCalibrationType,
            data: data,
            selectedRow: selectedRow,
            actionHandler: { [weak self] index in
                self?.confirmCalibrationChange(index: index, selectedRow: selectedRow, oldCalibrationType: currentCalibrationType, bluetoothPeripheral: bluetoothPeripheral)
            }
        ))
    }

    func confirmCalibrationChange(index: Int, selectedRow: Int?, oldCalibrationType: CalibrationType, bluetoothPeripheral: BluetoothPeripheral) {
        guard index != selectedRow else { return }

        let newCalibrationType = CalibrationType(rawValue: index) ?? .singlePoint

        pendingAlert = BluetoothPeripheralDetailAlert(
            title: Texts_SettingsView.labelCalibrationType,
            message: newCalibrationType == .singlePoint ? Texts_BluetoothPeripheralView.confirmCalibrationChangeToSinglePointMessage : Texts_BluetoothPeripheralView.confirmCalibrationChangeToMultiPointMessage,
            primaryButtonTitle: Texts_BluetoothPeripheralView.confirm,
            primaryAction: { [weak self] in
                self?.setCalibrationType(newCalibrationType, oldCalibrationType: oldCalibrationType, bluetoothPeripheral: bluetoothPeripheral)
            },
            secondaryButtonTitle: Texts_Common.Cancel
        )
    }

    func setCalibrationType(_ newCalibrationType: CalibrationType, oldCalibrationType: CalibrationType, bluetoothPeripheral: BluetoothPeripheral) {
        guard let bluetoothPeripheralManager = bluetoothPeripheralManager else { return }

        bluetoothPeripheral.blePeripheral.nonFixedSlopeEnabled = newCalibrationType == .multiPoint
        bluetoothPeripheralManager.receivedNewValue(nonFixedSlopeEnabled: newCalibrationType == .multiPoint, for: bluetoothPeripheral)
        coreDataManager.saveChanges()

        trace("Calibration activity type was changed from '%{public}@' to '%{public}@'", log: log, category: ConstantsLog.categoryBlueToothTransmitter, type: .info, oldCalibrationType.description, newCalibrationType.description)
        refresh()
    }
}

// MARK: - Read Success

private extension BluetoothPeripheralDetailState {
    func startTransmitterReadSuccessTimer() {
        transmitterReadSuccessTimer?.invalidate()
        transmitterReadSuccessTimer = Timer.scheduledTimer(withTimeInterval: 5.0, repeats: true) { [weak self] _ in
            self?.updateTransmitterReadSuccess()
        }

        if let transmitterReadSuccessTimer = transmitterReadSuccessTimer {
            RunLoop.main.add(transmitterReadSuccessTimer, forMode: .common)
        }
    }

    func stopTransmitterReadSuccessTimer() {
        transmitterReadSuccessTimer?.invalidate()
        transmitterReadSuccessTimer = nil
    }

    func updateTransmitterReadSuccess() {
        guard expectedBluetoothPeripheralType.canShowTransmitterReadSuccess(),
              let bluetoothPeripheral = bluetoothPeripheral,
              bluetoothPeripheral.blePeripheral.shouldconnect == true,
              let activeSensor = sensorProvider?.activeSensor
        else {
            cachedTransmitterReadSuccessSummaryText = "Waiting..."
            cachedTransmitterReadSuccessSummaryIndicatorColor = nil
            cachedTransmitterReadSuccessDisplay = nil
            refresh()
            return
        }

        let display = TransmitterReadSuccessManager(bgReadingsAccessor: bgReadingsAccessor).getReadSuccess(forSensor: activeSensor, now: nil, notBefore: nil)

        let okSuccessPercentage = display.nominalGapInSeconds > 180 ? 95.0 : 80.0
        let warningSuccessPercentage = display.nominalGapInSeconds > 180 ? 90.0 : 70.0

        func indicatorColor(for successPercentage: Double) -> Color {
            if successPercentage >= okSuccessPercentage {
                return .green
            } else if successPercentage >= warningSuccessPercentage {
                return ConstantsAppColors.warning
            } else {
                return Color(.systemRed)
            }
        }

        if display.expected24h == 0 {
            cachedTransmitterReadSuccessSummaryText = "Waiting..."
            cachedTransmitterReadSuccessSummaryIndicatorColor = nil
            cachedTransmitterReadSuccessDisplay = nil
            refresh()
            return
        }

        cachedTransmitterReadSuccessSummaryText = "\(String(format: "%0.0f", display.success24h))%"
        cachedTransmitterReadSuccessSummaryIndicatorColor = indicatorColor(for: display.success24h)
        cachedTransmitterReadSuccessDisplay = display

        refresh()
    }
}

extension BluetoothPeripheralDetailState {
    /// The name that the page with the received readings gives to a device.
    static func transmitterTitle(of peripheral: BluetoothPeripheral) -> String {
        (peripheral as? DexcomG5)?.isAnubis == true
            ? DexcomProductNameResolver.anubisTitle
            : peripheral.bluetoothPeripheralType().bluetoothPeripheralDisplayTitle
    }
}

// MARK: - Models

/// One grouped detail section and its current rows.
/// What the card at the top of the current sensor's screen says.
struct BluetoothSensorLink {
    let status: ActiveSensorStatus
    /// "Last reading 8.6 mmol/L at 21:08".
    let lastReading: String?
    let signal: BluetoothSignalStrength.Band?
    /// Whether the app keeps the last link problem of this type of sensor.
    let reportsLinkProblems: Bool
    let lastLinkProblemAt: Date?
    let bluetoothIsOn: Bool
    let canReconnect: Bool
}

/// Rows of a Sibionics sensor that open on a page of their own.
struct BluetoothPeripheralDetailGroup: Identifiable {
    enum Kind: String, CaseIterable {
        case algorithm, code, sensorData, log, reset
    }

    let kind: Kind
    let sections: [BluetoothPeripheralDetailSection]

    var id: Kind { kind }
    var rows: [BluetoothPeripheralDetailRow] { sections.flatMap(\.rows) }

    /// Shares the rows of a Sibionics sensor out among the groups, in their order. Sections that are not its own stay on the
    /// screen, and a row that no group names goes to the sensor's data, so nothing is lost.
    static func make(from sections: [BluetoothPeripheralDetailSection]) -> (screen: [BluetoothPeripheralDetailSection], groups: [BluetoothPeripheralDetailGroup]) {
        guard sections.contains(where: { $0.id == "sibionics2-settings" }) else { return (sections, []) }
        let own: Set = ["bluetooth", "sibionics2-authentication-address", "sibionics-device-info", "sibionics2-settings", "sibionics-connection-log"]
        let groups = Kind.allCases.compactMap { kind -> BluetoothPeripheralDetailGroup? in
            let parts = sections.filter { own.contains($0.id) }.compactMap { section -> BluetoothPeripheralDetailSection? in
                let rows = section.rows.filter { self.kind(of: $0.id, in: section.id) == kind }
                guard !rows.isEmpty else { return nil }
                // The settings' footer is about the reset; the settings' title would repeat on three pages.
                let isSettings = section.id == "sibionics2-settings"
                return BluetoothPeripheralDetailSection(id: section.id, title: isSettings ? nil : section.title, headerDetail: section.headerDetail,
                                                        headerSymbol: section.headerSymbol, footer: isSettings && kind != .reset ? nil : section.footer,
                                                        footerLines: section.footerLines, rows: rows)
            }
            return parts.isEmpty ? nil : BluetoothPeripheralDetailGroup(kind: kind, sections: parts)
        }
        return (sections.filter { !own.contains($0.id) }, groups)
    }

    static func kind(of row: String, in section: String) -> Kind {
        if section == "sibionics-connection-log" { return .log }
        switch row {
        case "sibionics-glucose-model", "sibionics2-calibration-mode", "sibionics2-calibration-weighting", "sibionics1-gs3": return .algorithm
        case "sibionics2-probe-code", "sibionics2-label-scan", "sibionics-manual-sensitivity", "sibionics1-label-remove": return .code
        case "connection-date", "signal-strength", "read-success", "sibionics-last-reading-age", "sibionics-last-link-problem": return .log
        case "sibionics2-auto-reset", "sibionics2-reset": return .reset
        default: return .sensorData
        }
    }
}

struct BluetoothPeripheralDetailSection: Identifiable {
    let id: String
    let title: String?
    let headerDetail: String?
    let headerSymbol: BluetoothPeripheralDetailSymbol?
    let footer: String?
    let footerLines: [BluetoothPeripheralDetailFooterLine]
    let rows: [BluetoothPeripheralDetailRow]

    init(
        id: String,
        title: String?,
        headerDetail: String? = nil,
        headerSymbol: BluetoothPeripheralDetailSymbol? = nil,
        footer: String? = nil,
        footerLines: [BluetoothPeripheralDetailFooterLine] = [],
        rows: [BluetoothPeripheralDetailRow]
    ) {
        self.id = id
        self.title = title
        self.headerDetail = headerDetail
        self.headerSymbol = headerSymbol
        self.footer = footer
        self.footerLines = footerLines
        self.rows = rows
    }

    init(
        index: Int,
        title: String?,
        headerDetail: String? = nil,
        headerSymbol: BluetoothPeripheralDetailSymbol? = nil,
        footer: String? = nil,
        footerLines: [BluetoothPeripheralDetailFooterLine] = [],
        rows: [BluetoothPeripheralDetailRow]
    ) {
        self.id = String(index)
        self.title = title
        self.headerDetail = headerDetail
        self.headerSymbol = headerSymbol
        self.footer = footer
        self.footerLines = footerLines
        self.rows = rows
    }
}

/// One styled line in a section footer.
struct BluetoothPeripheralDetailFooterLine: Identifiable {
    let id = UUID()
    let systemImage: String
    let symbolColor: Color
    let text: String
    // Used to mute the mode description that does not match the current switch state.
    let isActive: Bool
}

/// Value model for one configurable peripheral row.
struct BluetoothPeripheralDetailRow: Identifiable {
    var showsPhoneConnectionDiagnostic: Bool { id == "connection-date" || id == "signal-strength" }

    let id: String
    let title: String
    let detail: String?
    let detailIndicator: SettingsIndicator?
    let detailSymbol: BluetoothPeripheralDetailSymbol?
    let detailLineLimit: Int
    let showsDisclosure: Bool
    let isEnabled: Bool
    let toggle: BluetoothPeripheralDetailToggle?
    let action: (() -> Void)?

    init(
        id: String,
        title: String,
        detail: String?,
        detailIndicator: SettingsIndicator?,
        detailSymbol: BluetoothPeripheralDetailSymbol?,
        detailLineLimit: Int,
        showsDisclosure: Bool,
        isEnabled: Bool,
        toggle: BluetoothPeripheralDetailToggle?,
        action: (() -> Void)?
    ) {
        self.id = id
        self.title = title
        self.detail = detail
        self.detailIndicator = detailIndicator
        self.detailSymbol = detailSymbol
        self.detailLineLimit = detailLineLimit
        self.showsDisclosure = showsDisclosure
        self.isEnabled = isEnabled
        self.toggle = toggle
        self.action = action
    }

}

/// Binding actions used by a Boolean detail row.
struct BluetoothPeripheralDetailToggle {
    let isOn: Bool
    let setValue: (Bool) -> Void
}

/// Optional symbol and color displayed with a detail value.
struct BluetoothPeripheralDetailSymbol {
    let systemName: String
    let color: Color
    var isTrailing = false
}

/// Complete presentation state for the connect or stop button.
struct BluetoothPeripheralConnectButtonState {
    let title: String
    let isEnabled: Bool
    let isStopAction: Bool
    let tintColor: BluetoothPeripheralConnectButtonTintColor

    init(title: String, isEnabled: Bool, isStopAction: Bool = false, tintColor: BluetoothPeripheralConnectButtonTintColor = .green) {
        self.title = title
        self.isEnabled = isEnabled
        self.isStopAction = isStopAction
        self.tintColor = tintColor
    }
}

/// Semantic tint used by the native connect button.
enum BluetoothPeripheralConnectButtonTintColor {
    case disabledGray
    case neutral
    case green
    case blue
    case red
}

/// Alert requested by transmitter validation or connection actions.
struct BluetoothPeripheralDetailAlert: Identifiable {
    let id = UUID()
    let title: String
    let message: String
    let primaryButtonTitle: String?
    let primaryAction: (() -> Void)?
    let secondaryButtonTitle: String?
    let secondaryAction: (() -> Void)?

    init(
        title: String,
        message: String,
        primaryButtonTitle: String? = nil,
        primaryAction: (() -> Void)? = nil,
        secondaryButtonTitle: String? = nil,
        secondaryAction: (() -> Void)? = nil
    ) {
        self.title = title
        self.message = message
        self.primaryButtonTitle = primaryButtonTitle
        self.primaryAction = primaryAction
        self.secondaryButtonTitle = secondaryButtonTitle
        self.secondaryAction = secondaryAction
    }
}

/// Text-entry route supplied by transmitter-specific configuration logic.
struct BluetoothPeripheralTextEntry: Identifiable {
    // Setup opens the next screen instead of closing the entry screen.
    var dismissAfterSubmit = true
    /// Set while this screen is one of the steps of adding a device.
    var progress: AddDeviceProgress?
    // Only the generic heartbeat route can pick a nearby device.
    var nearbyDevicePicker: (excludedIDs: Set<UUID>, onPick: (NearbyBluetoothDevices.Device) -> Void)?
    let id = UUID()
    let title: String?
    let message: String?
    let keyboardType: UIKeyboardType
    let textInputAutocapitalization: TextInputAutocapitalization?
    let text: String?
    let placeholder: String?
    let actionTitle: String
    let cancelTitle: String
    let actionHandler: (String) -> Void
    let actionIsEnabled: ((String) -> Bool)?
    let inputValidator: ((String) -> String?)?

    init(
        title: String?,
        message: String?,
        keyboardType: UIKeyboardType,
        textInputAutocapitalization: TextInputAutocapitalization? = .words,
        text: String?,
        placeholder: String?,
        actionTitle: String,
        cancelTitle: String,
        actionHandler: @escaping (String) -> Void,
        actionIsEnabled: ((String) -> Bool)?,
        inputValidator: ((String) -> String?)?
    ) {
        self.title = title
        self.message = message
        self.keyboardType = keyboardType
        self.textInputAutocapitalization = textInputAutocapitalization
        self.text = text
        self.placeholder = placeholder
        self.actionTitle = actionTitle
        self.cancelTitle = cancelTitle
        self.actionHandler = actionHandler
        self.actionIsEnabled = actionIsEnabled
        self.inputValidator = inputValidator
    }
}

/// Selection-list route supplied by transmitter-specific configuration logic.
struct BluetoothPeripheralSelectionList: Identifiable {
    let id = UUID()
    let title: String
    let explanation: String?
    let data: [String]
    let selectedRow: Int?
    let emphasizesParenthesizedSuffix: Bool
    let actionHandler: (Int) -> Void

    init(
        title: String,
        explanation: String? = nil,
        data: [String],
        selectedRow: Int?,
        emphasizesParenthesizedSuffix: Bool = false,
        actionHandler: @escaping (Int) -> Void
    ) {
        self.title = title
        self.explanation = explanation
        self.data = data
        self.selectedRow = selectedRow
        self.emphasizesParenthesizedSuffix = emphasizesParenthesizedSuffix
        self.actionHandler = actionHandler
    }
}

// MARK: - Dexcom G5/G6/ONE

private extension BluetoothPeripheralDetailState {
    func makeDexcomG5Sections(bluetoothPeripheral: BluetoothPeripheral) -> [BluetoothPeripheralDetailSection] {
        guard let dexcomG5 = bluetoothPeripheral as? DexcomG5 else { return [] }

        var sections = [
            BluetoothPeripheralDetailSection(
                id: "dexcom-g5",
                title: DexcomProductNameResolver.title(
                    transmitterType: .dexcom,
                    transmitterID: dexcomG5.blePeripheral.transmitterId,
                    bluetoothName: dexcomG5.blePeripheral.name
                ) ?? expectedBluetoothPeripheralType.bluetoothPeripheralDisplayTitle,
                headerDetail: dexcomG5.isAnubis ? "Anubis" : nil,
                headerSymbol: dexcomG5.isAnubis ? BluetoothPeripheralDetailSymbol(systemName: "checkmark.circle.fill", color: .green) : nil,
                rows: makeDexcomG5CommonRows(dexcomG5: dexcomG5)
            )
        ]

        if let dexcomG6BluetoothSlotSection = makeDexcomG6BluetoothSlotSection() {
            sections.append(dexcomG6BluetoothSlotSection)
        }

        if let dexcomG6PreemptiveRestartSection = makeDexcomG6PreemptiveRestartSection(dexcomG5: dexcomG5) {
            sections.append(dexcomG6PreemptiveRestartSection)
        }

        sections.append(BluetoothPeripheralDetailSection(
            id: "dexcom-g5-coexistence",
            title: nil,
            footerLines: dexcomG5ConnectionModeFooterLines(dexcomG5: dexcomG5),
            rows: makeDexcomG5ConnectionModeRows(dexcomG5: dexcomG5)
        ))

        sections.append(makeDexcomBatterySection(
            id: "dexcom-g5-battery",
            rowIDPrefix: "dexcom-g5",
            voltageA: dexcomG5.voltageA,
            voltageB: dexcomG5.voltageB,
            family: .g5
        ))

        if dexcomG5.isAnubis {
            sections.append(BluetoothPeripheralDetailSection(
                id: "dexcom-g5-anubis",
                title: Texts_SettingsView.labelResetTransmitter,
                rows: makeDexcomG5AnubisRows(dexcomG5: dexcomG5)
            ))
        }

        return sections
    }

    func makeDexcomG6BluetoothSlotSection() -> BluetoothPeripheralDetailSection? {
        guard expectedBluetoothPeripheralType == .DexcomType,
              transmitterIdTempValue?.isFireFly() == true
        else { return nil }

        let coexistenceModeIsEnabled = (bluetoothPeripheral as? DexcomG5)?.useOtherApp
            ?? dexcomAddConfiguration?.useOtherApp
            ?? false

        return BluetoothPeripheralDetailSection(
            id: "dexcom-g6-bluetooth-slot",
            title: Texts_SettingsView.developerSettings,
            footer: coexistenceModeIsEnabled
                ? Texts_BluetoothPeripheralView.dexcomG6BluetoothSlotUnavailableInCoexistenceMode
                : dexcomG6BluetoothSlot.footer,
            rows: [
                row(
                    id: "dexcom-g6-bluetooth-slot-selection",
                    title: Texts_BluetoothPeripheralView.dexcomG6BluetoothSlot,
                    detail: coexistenceModeIsEnabled ? Texts_Common.disabled : dexcomG6BluetoothSlot.shortTitle,
                    showsDisclosure: true,
                    isEnabled: !coexistenceModeIsEnabled,
                    action: { [weak self] in
                        self?.requestDexcomG6BluetoothSlot()
                    }
                )
            ]
        )
    }

    /// - the preemptive session restart of the G6 (xDrip+ "time travel"), off by default and off-label, see `DexcomG6PreemptiveRestart`
    /// - shown for a G6 only, never for a G5 or a ONE
    func makeDexcomG6PreemptiveRestartSection(dexcomG5: DexcomG5) -> BluetoothPeripheralDetailSection? {
        guard let transmitterID = dexcomG5.blePeripheral.transmitterId, transmitterID.isFireFly() else { return nil }

        let isOn = DexcomG6PreemptiveRestartStore.isEnabled(for: transmitterID)
        let firmware = dexcomG5.firmwareVersion
        let isCapable = DexcomG6PreemptiveRestart.isCapable(firmware: firmware)
        let inCoexistenceMode = dexcomG5.useOtherApp

        var rows = [
            toggleRow(
                id: "dexcom-g6-preemptive-restart",
                title: Texts_BluetoothPeripheralView.dexcomG6RestartTitle,
                isOn: isOn,
                // an enabled setting can always be switched off, switching it on needs firmware that is known to take it and this app's own connection
                isEnabled: isOn || (isCapable && !inCoexistenceMode),
                setValue: { [weak self] newValue in
                    self?.setDexcomG6PreemptiveRestart(newValue, transmitterID: transmitterID)
                }
            )
        ]

        if isOn {
            if DexcomG6PreemptiveRestart.supportsExtendedTimeTravel(firmware: firmware) {
                rows.append(toggleRow(
                    id: "dexcom-g6-preemptive-restart-extended",
                    title: Texts_BluetoothPeripheralView.dexcomG6RestartExtendedTitle,
                    isOn: DexcomG6PreemptiveRestartStore.usesExtendedTimeTravel(for: transmitterID),
                    setValue: { [weak self] newValue in
                        DexcomG6PreemptiveRestartStore.setUsesExtendedTimeTravel(newValue, for: transmitterID)
                        self?.refresh()
                    }
                ))
            }

            rows.append(row(
                id: "dexcom-g6-preemptive-restart-last",
                title: Texts_BluetoothPeripheralView.dexcomG6RestartLastTitle,
                detail: DexcomG6PreemptiveRestartStore.lastRequest(for: transmitterID)?.toStringInUserLocale(timeStyle: .short, dateStyle: .short) ?? "-"
            ))

            // an Anubis transmitter has this row in its own section
            if !dexcomG5.isAnubis {
                rows.append(row(
                    id: "dexcom-g6-preemptive-restart-max-days",
                    title: Texts_BluetoothPeripheralView.maxSensorAgeInDaysOverridenAnubis,
                    detail: dexcomG5OverrideSensorMaxDaysText(),
                    showsDisclosure: true,
                    action: { [weak self] in
                        self?.requestDexcomG5OverrideSensorMaxDays()
                    }
                ))
            }
        }

        let footer: String
        if inCoexistenceMode {
            footer = Texts_BluetoothPeripheralView.dexcomG6RestartFooterCoexistence
        } else if firmware == nil {
            footer = Texts_BluetoothPeripheralView.dexcomG6RestartFooterFirmwareUnknown
        } else if !isCapable {
            footer = String(format: Texts_BluetoothPeripheralView.dexcomG6RestartFooterFirmwareNotKnown, firmware ?? "")
        } else {
            footer = Texts_BluetoothPeripheralView.dexcomG6RestartFooter
        }

        return BluetoothPeripheralDetailSection(
            id: "dexcom-g6-preemptive-restart",
            title: Texts_BluetoothPeripheralView.dexcomG6RestartSectionTitle,
            footer: footer,
            rows: rows
        )
    }

    /// switching on asks for a confirmation that spells out the risk, switching off is immediate
    func setDexcomG6PreemptiveRestart(_ isOn: Bool, transmitterID: String) {
        guard isOn else {
            // a restart that is already half done is not cancelled: its start still goes out, otherwise the sensor would be left stopped
            DexcomG6PreemptiveRestartStore.setEnabled(false, for: transmitterID)
            refresh()
            return
        }

        pendingAlert = BluetoothPeripheralDetailAlert(
            title: Texts_BluetoothPeripheralView.dexcomG6RestartAlertTitle,
            message: Texts_BluetoothPeripheralView.dexcomG6RestartAlertMessage,
            primaryButtonTitle: Texts_BluetoothPeripheralView.dexcomG6RestartAlertTurnOn,
            primaryAction: { [weak self] in
                DexcomG6PreemptiveRestartStore.setEnabled(true, for: transmitterID)
                self?.refresh()
            },
            secondaryButtonTitle: Texts_Common.Cancel,
            secondaryAction: { [weak self] in
                self?.refresh()
            }
        )
    }

    func makeDexcomG5CommonRows(dexcomG5: DexcomG5) -> [BluetoothPeripheralDetailRow] {
        // G6 (including Anubis) keeps its transmitter start date in the expiry popup.
        // Other products sharing this Core Data type retain their existing rows.
        let isG6 = dexcomG5.isAnubis || dexcomG5.blePeripheral.transmitterId?.hasPrefix("8") == true
        let transmitterExpiryDate = dexcomG5TransmitterExpiryDate(dexcomG5: dexcomG5)
        let expiryIndicator: SettingsIndicator? = isG6 ? transmitterExpiryDate.map { expiryDate in
            let remaining = expiryDate.timeIntervalSinceNow
            return SettingsIndicator(color: remaining <= 0 ? ConstantsAppColors.urgent : remaining <= TimeInterval(days: 10) ? ConstantsAppColors.warning : ConstantsAppColors.normal)
        } : nil

        var rows = [
            row(
                id: "dexcom-g5-sensor-start-date",
                title: Texts_BluetoothPeripheralView.sensorStartDate,
                detail: dexcomG5SensorStartDateText(dexcomG5: dexcomG5),
                detailLineLimit: 1,
                showsDisclosure: shouldShowDexcomG5SensorStartDate(dexcomG5: dexcomG5),
                isEnabled: shouldShowDexcomG5SensorStartDate(dexcomG5: dexcomG5),
                action: { [weak self] in
                    self?.showDexcomG5SensorStartDateInfo(dexcomG5: dexcomG5)
                }
            ),
            row(
                id: "dexcom-g5-transmitter-start-date",
                title: Texts_BluetoothPeripheralView.transmittterStartDate,
                detail: dexcomG5.transmitterStartDate?.toStringInUserLocale(timeStyle: .none, dateStyle: .short) ?? "",
                showsDisclosure: dexcomG5.transmitterStartDate != nil,
                isEnabled: dexcomG5.transmitterStartDate != nil,
                action: { [weak self] in
                    self?.showDexcomG5TransmitterStartDateInfo(dexcomG5: dexcomG5)
                }
            ),
            row(
                id: "dexcom-g5-transmitter-expiry-date",
                title: Texts_BluetoothPeripheralView.transmittterExpiryDate,
                detail: transmitterExpiryDate?.toStringInUserLocale(timeStyle: .none, dateStyle: .short) ?? "-",
                detailIndicator: expiryIndicator,
                showsDisclosure: transmitterExpiryDate != nil,
                isEnabled: transmitterExpiryDate != nil,
                action: { [weak self] in
                    self?.showDexcomG5TransmitterExpiryDateInfo(dexcomG5: dexcomG5)
                }
            ),
            row(
                id: "dexcom-g5-firmware",
                title: Texts_Common.firmware,
                detail: dexcomG5.firmwareVersion
            ),
            row(
                id: "dexcom-g5-sensor-status",
                title: Texts_Common.sensorStatus,
                detail: dexcomG5.sensorStatus,
                // Only the active transmitter should show a health indicator.
                // Stored inactive devices may have stale sensor status values.
                detailIndicator: dexcomG5.blePeripheral.shouldconnect ? sensorStatusDetailIndicator(for: dexcomG5.sensorStatus) : nil,
                detailLineLimit: 1,
                showsDisclosure: dexcomG5.sensorStatus != nil,
                isEnabled: dexcomG5.sensorStatus != nil,
                action: { [weak self] in
                    self?.showInfo(title: Texts_Common.sensorStatus, message: dexcomG5.sensorStatus.map { "\n" + $0 })
                }
            )
        ]
        if isG6 {
            // Group transmitter dates first, followed by sensor details and firmware.
            rows.swapAt(3, 4)
            rows.insert(rows.remove(at: 0), at: 2)
            if transmitterExpiryDate != nil {
                rows.removeAll { $0.id == "dexcom-g5-transmitter-start-date" }
            }
        }
        return rows
    }

    func makeDexcomG5ConnectionModeRows(dexcomG5: DexcomG5) -> [BluetoothPeripheralDetailRow] {
        [
            row(
                id: "dexcom-g5-use-other-app",
                title: Texts_BluetoothPeripheralView.connectionMode,
                detail: dexcomG5.useOtherApp
                    ? Texts_BluetoothPeripheralView.coexistenceMode
                    : Texts_BluetoothPeripheralView.primaryMode,
                showsDisclosure: true,
                action: { [weak self] in
                    self?.requestDexcomG5ConnectionMode(dexcomG5: dexcomG5)
                }
            )
        ]
    }

    func dexcomG5ConnectionModeFooterLines(dexcomG5: DexcomG5) -> [BluetoothPeripheralDetailFooterLine] {
        [BluetoothPeripheralDetailFooterLine(
            systemImage: dexcomModeSystemImage(useOtherApp: dexcomG5.useOtherApp),
            symbolColor: DexcomConnectionMode(useOtherApp: dexcomG5.useOtherApp).color,
            text: dexcomG5.useOtherApp
                ? Texts_BluetoothPeripheralView.dexcomG6CoexistenceModeFooter
                : Texts_BluetoothPeripheralView.dexcomG6PrimaryModeFooter,
            isActive: true
        )]
    }

    /// Builds the identical voltage presentation for G5, G6, and G7-family records. Callers supply
    /// stable row identifiers so this common builder does not alter the established G6 view state.
    func makeDexcomBatterySection(
        id: String,
        rowIDPrefix: String,
        voltageA: Int32,
        voltageB: Int32,
        family: DexcomBatteryFamily
    ) -> BluetoothPeripheralDetailSection {
        BluetoothPeripheralDetailSection(
            id: id,
            title: Texts_BluetoothPeripheralView.battery,
            rows: makeDexcomBatteryRows(rowIDPrefix: rowIDPrefix, voltageA: voltageA, voltageB: voltageB, family: family)
        )
    }

    /// Shows both raw Dexcom voltage channels. A zero value means that no valid battery packet has
    /// been saved yet, which is different from a real zero-millivolt battery measurement.
    func makeDexcomBatteryRows(rowIDPrefix: String, voltageA: Int32, voltageB: Int32, family: DexcomBatteryFamily) -> [BluetoothPeripheralDetailRow] {
        // Voltage B is the dominant Dexcom battery reading used by the history chart. It is
        // therefore the single navigation row for G5/G6 and G7-family battery sections.
        // Attach the family-specific battery status to this value rather than the section header.
        let historyAction = batteryHistoryAction(requireExistingHistory: false)

        return [
            row(
                id: "\(rowIDPrefix)-voltage-a",
                title: Texts_BluetoothPeripheralView.voltageA,
                detail: dexcomVoltageText(voltageA)
            ),
            row(
                id: "\(rowIDPrefix)-voltage-b",
                title: Texts_BluetoothPeripheralView.voltageB,
                detail: dexcomVoltageText(voltageB),
                detailSymbol: batterySymbol(voltageB: voltageB, family: family),
                showsDisclosure: historyAction != nil,
                action: historyAction
            )
        ]
    }

    func makeDexcomG5AnubisRows(dexcomG5: DexcomG5) -> [BluetoothPeripheralDetailRow] {
        [
            toggleRow(
                id: "dexcom-g5-reset-required",
                title: Texts_BluetoothPeripheralView.resetRequired,
                isOn: dexcomG5.resetRequired,
                setValue: { [weak self] isOn in
                    self?.setDexcomG5ResetRequired(isOn, dexcomG5: dexcomG5)
                }
            ),
            row(
                id: "dexcom-g5-last-reset-time",
                title: Texts_BluetoothPeripheralView.lastResetTimeStamp,
                detail: dexcomG5.lastResetTimeStamp?.toStringInUserLocale(timeStyle: .short, dateStyle: .short) ?? "-"
            ),
            row(
                id: "dexcom-g5-override-sensor-max-days",
                title: Texts_BluetoothPeripheralView.maxSensorAgeInDaysOverridenAnubis,
                detail: dexcomG5OverrideSensorMaxDaysText(),
                showsDisclosure: true,
                action: { [weak self] in
                    self?.requestDexcomG5OverrideSensorMaxDays()
                }
            )
        ]
    }

    func shouldShowDexcomG5SensorStartDate(dexcomG5: DexcomG5) -> Bool {
        dexcomG5.sensorStatus != DexcomAlgorithmState.SessionStopped.description
    }

    func dexcomG5SensorStartDateText(dexcomG5: DexcomG5) -> String {
        guard let startDate = dexcomG5.sensorStartDate, shouldShowDexcomG5SensorStartDate(dexcomG5: dexcomG5) else {
            return Texts_HomeView.notStarted
        }

        let sensorTimeInMinutes = -Int(startDate.timeIntervalSinceNow / 60)
        let minimumSensorWarmUpRequiredInMinutes = dexcomG5.isAnubis ? ConstantsMaster.minimumSensorWarmUpRequiredInMinutesDexcomG6Anubis : ConstantsMaster.minimumSensorWarmUpRequiredInMinutesDexcomG5G6

        if sensorTimeInMinutes < Int(minimumSensorWarmUpRequiredInMinutes) {
            let sensorReadyDateTime = startDate.addingTimeInterval(minimumSensorWarmUpRequiredInMinutes * 60)
            return Texts_BluetoothPeripheralView.warmingUpUntil + " " + sensorReadyDateTime.toStringInUserLocale(timeStyle: .short, dateStyle: .none)
        }

        return startDate.toStringInUserLocale(timeStyle: .none, dateStyle: .short)
    }

    func dexcomG5TransmitterExpiryDate(dexcomG5: DexcomG5) -> Date? {
        dexcomG5.transmitterStartDate?.addingTimeInterval(60 * 60 * 24 * (dexcomG5.isAnubis ? ConstantsMaster.transmitterExpiryDaysDexcomG6Anubis : ConstantsMaster.transmitterExpiryDaysDexcomG5G6))
    }

    func dexcomVoltageText(_ voltage: Int32) -> String {
        guard voltage != 0 else { return Texts_BluetoothPeripheralView.waitingForData }

        // Dexcom stores these values in 10 mV units. Converting here keeps Core Data and the
        // existing Nightscout battery representation unchanged while the UI states the real unit.
        return DexcomBatteryStatus.millivolts(fromRawVoltage: Int(voltage)).description + " mV"
    }

    func dexcomG5OverrideSensorMaxDaysText() -> String {
        if let maxSensorAgeInDaysOverridenAnubis = UserDefaults.standard.activeSensorMaxSensorAgeInDaysOverridenAnubis, maxSensorAgeInDaysOverridenAnubis > 0 {
            return "\(maxSensorAgeInDaysOverridenAnubis.stringWithoutTrailingZeroes) \(Texts_Common.days)"
        }

        return "(\(Texts_Common.default0) \(ConstantsDexcomG5.maxSensorAgeInDays.stringWithoutTrailingZeroes) \(Texts_Common.days))"
    }

    func showDexcomG5SensorStartDateInfo(dexcomG5: DexcomG5) {
        guard let startDate = dexcomG5.sensorStartDate, shouldShowDexcomG5SensorStartDate(dexcomG5: dexcomG5) else { return }

        let startDateString = startDate.toStringInUserLocale(timeStyle: .short, dateStyle: .short)
        let elapsed = startDate.daysAndHoursAgo() + " " + Texts_HomeView.ago
        if dexcomG5.isAnubis || dexcomG5.blePeripheral.transmitterId?.hasPrefix("8") == true {
            showInfo(
                title: Texts_BluetoothPeripheralView.sensorStartDate,
                message: Texts_HomeView.sensorManagementStarted + ": " + startDateString + "\n" + elapsed
            )
        } else {
            showInfo(title: Texts_BluetoothPeripheralView.sensorStartDate, message: "\n" + startDateString + "\n\n" + elapsed)
        }
    }

    func showDexcomG5TransmitterStartDateInfo(dexcomG5: DexcomG5) {
        guard let startDate = dexcomG5.transmitterStartDate else { return }

        var startDateString = startDate.toStringInUserLocale(timeStyle: .short, dateStyle: .short)
        startDateString += "\n\n" + startDate.daysAndHoursAgo() + " " + Texts_HomeView.ago
        showInfo(title: Texts_BluetoothPeripheralView.transmittterStartDate, message: "\n" + startDateString)
    }

    func showDexcomG5TransmitterExpiryDateInfo(dexcomG5: DexcomG5) {
        guard let transmitterExpiryDate = dexcomG5TransmitterExpiryDate(dexcomG5: dexcomG5) else { return }

        let expiryDays = dexcomG5.isAnubis ? ConstantsMaster.transmitterExpiryDaysDexcomG6Anubis : ConstantsMaster.transmitterExpiryDaysDexcomG5G6
        let expiryDateString = transmitterExpiryDate.toStringInUserLocale(timeStyle: .short, dateStyle: .short)
        let remaining = transmitterExpiryDate.daysAndHoursRemaining(showOnlyDays: true)
        let lifetime = expiryDays.stringWithoutTrailingZeroes + Texts_Common.dayshort

        if dexcomG5.isAnubis || dexcomG5.blePeripheral.transmitterId?.hasPrefix("8") == true,
           let startDate = dexcomG5.transmitterStartDate {
            let message = [
                Texts_HomeView.sensorManagementStarted + ": " + startDate.toStringInUserLocale(timeStyle: .short, dateStyle: .short),
                Texts_BluetoothPeripheralView.transmitterExpiresLabel + ": " + expiryDateString,
                remaining + "/" + lifetime + " " + Texts_HomeView.remaining
            ].joined(separator: "\n")
            showInfo(title: Texts_BluetoothPeripheralView.transmittterExpiryDate, message: message)
        } else {
            showInfo(
                title: Texts_BluetoothPeripheralView.transmittterExpiryDate,
                message: "\n" + expiryDateString + "\n\n" + remaining + " / " + lifetime + " " + Texts_HomeView.remaining
            )
        }
    }

    func setDexcomG5UseOtherApp(_ useOtherApp: Bool, dexcomG5: DexcomG5) {
        let previousValue = dexcomG5.useOtherApp
        guard useOtherApp != previousValue else { return }

        dexcomG5.useOtherApp = useOtherApp
        coreDataManager.saveChanges()

        if let cGMG5Transmitter = bluetoothPeripheralManager?.getBluetoothTransmitter(for: dexcomG5, createANewOneIfNecesssary: false) as? CGMG5Transmitter {
            cGMG5Transmitter.useOtherApp = useOtherApp
        }

        pendingAlert = BluetoothPeripheralDetailAlert(
            title: Texts_BluetoothPeripheralView.connectionMode,
            message: useOtherApp
                ? Texts_BluetoothPeripheralView.dexcomG6CoexistenceModeSelectionMessage
                : Texts_BluetoothPeripheralView.dexcomG6PrimaryModeSelectionMessage
        )

        let previousMode = TroubleshootingDexcomConnectionMode(useOtherApp: previousValue)
        let mode = TroubleshootingDexcomConnectionMode(useOtherApp: useOtherApp)
        trace(
            "Dexcom connection mode was changed from '%{public}@' to '%{public}@'",
            log: log,
            category: ConstantsLog.categoryBluetoothPeripheralViewController,
            type: .info,
            troubleshooting: .standard(.configuration(.dexcomConnectionModeChanged(mode))),
            previousMode.name,
            mode.name
        )

        refresh()
    }

    func requestDexcomG5ConnectionMode(dexcomG5: DexcomG5) {
        let modes = [DexcomConnectionMode.primary, .coexistence]

        presentSelectionListView(BluetoothPeripheralSelectionList(
            title: Texts_BluetoothPeripheralView.connectionMode,
            explanation: Texts_BluetoothPeripheralView.dexcomConnectionModeSelectionExplanation,
            data: modes.map { mode in
                mode == .primary
                    ? Texts_BluetoothPeripheralView.primaryModePickerOption
                    : Texts_BluetoothPeripheralView.coexistenceModePickerOption
            },
            selectedRow: modes.firstIndex(of: DexcomConnectionMode(useOtherApp: dexcomG5.useOtherApp)),
            actionHandler: { [weak self] index in
                guard modes.indices.contains(index) else { return }
                self?.setDexcomG5UseOtherApp(modes[index] == .coexistence, dexcomG5: dexcomG5)
            }
        ))
    }

    func setDexcomG5ResetRequired(_ isOn: Bool, dexcomG5: DexcomG5) {
        dexcomG5.resetRequired = isOn

        if let cGMG5Transmitter = bluetoothPeripheralManager?.getBluetoothTransmitter(for: dexcomG5, createANewOneIfNecesssary: false) as? CGMG5Transmitter {
            cGMG5Transmitter.reset(requested: isOn)

            if isOn {
                pendingAlert = BluetoothPeripheralDetailAlert(
                    title: Texts_BluetoothPeripheralView.resetRequired,
                    message: Texts_SettingsView.resetDexcomTransmitterMessage
                )
            }
        }

        refresh()
    }

    func requestDexcomG5OverrideSensorMaxDays() {
        presentTextEntryView(BluetoothPeripheralTextEntry(
            title: Texts_BluetoothPeripheralView.maxSensorAgeInDaysOverridenAnubis,
            message: Texts_BluetoothPeripheralView.maxSensorAgeInDaysOverridenAnubisMessage,
            keyboardType: .numberPad,
            text: (UserDefaults.standard.activeSensorMaxSensorAgeInDaysOverridenAnubis ?? ConstantsDexcomG5.maxSensorAgeInDays).stringWithoutTrailingZeroes,
            placeholder: nil,
            actionTitle: Texts_Common.Ok,
            cancelTitle: Texts_Common.Cancel,
            actionHandler: { [weak self] value in
                self?.setDexcomG5OverrideSensorMaxDays(value)
            },
            actionIsEnabled: nil,
            inputValidator: nil
        ))
    }

    func setDexcomG5OverrideSensorMaxDays(_ value: String) {
        if let maxSensorAgeInDaysOverridenAnubis = Double(value),
           maxSensorAgeInDaysOverridenAnubis >= 0,
           maxSensorAgeInDaysOverridenAnubis <= ConstantsDexcomG5.maxSensorAgeInDaysOverridenAnubisMaximum {
            UserDefaults.standard.activeSensorMaxSensorAgeInDaysOverridenAnubis = maxSensorAgeInDaysOverridenAnubis
        }

        refresh()
    }
}

// MARK: - Dexcom G7/ONE+/Stelo

private extension BluetoothPeripheralDetailState {
    func makeDexcomG7Sections(bluetoothPeripheral: BluetoothPeripheral) -> [BluetoothPeripheralDetailSection] {
        guard let dexcomG7 = bluetoothPeripheral as? DexcomG7 else { return [] }

        var sections = [
            BluetoothPeripheralDetailSection(
                id: "dexcom-g7",
                title: dexcomTitle,
                rows: makeDexcomG7CommonRows(dexcomG7: dexcomG7)
            )
        ]

        // Battery diagnostics apply to both ownership modes. Place the shared section before the
        // primary-only Bluetooth channel settings so the sensor information remains grouped.
        sections.append(makeDexcomBatterySection(
            id: "dexcom-g7-battery",
            rowIDPrefix: "dexcom-g7",
            voltageA: dexcomG7.voltageA,
            voltageB: dexcomG7.voltageB,
            family: .g7
        ))

        if !dexcomG7.useOtherApp {
            sections.append(makeDexcomG7BluetoothSlotSection(dexcomG7: dexcomG7))
        }

        return sections
    }

    /// G7 keeps the selected connection role for the life of this saved sensor. Primary mode shows
    /// the scanned code used for authentication. Coexistence does not need or expose that code.
    func makeDexcomG7CommonRows(dexcomG7: DexcomG7) -> [BluetoothPeripheralDetailRow] {
        var rows = [row(
            id: "dexcom-g7-sensor-start-date",
            title: Texts_BluetoothPeripheralView.sensorStartDate,
            detail: dexcomG7.sensorStartDate?.toStringInUserLocale(timeStyle: .none, dateStyle: .short) ?? "",
            detailLineLimit: 1
        )]

        if !dexcomG7.useOtherApp {
            rows.append(row(
                id: "dexcom-g7-pairing-code",
                title: Texts_BluetoothPeripheralView.sensorCode,
                detail: dexcomG7.sensorCode ?? "-"
            ))
        }

        // Full firmware is requested over several post-glucose wakes. Nil details intentionally
        // leave these rows empty until a complete `0x4A` response has been saved.
        rows.append(row(
            id: "dexcom-g7-firmware",
            title: Texts_Common.firmware,
            detail: dexcomG7.firmwareVersion
        ))
        rows.append(row(
            id: "dexcom-g7-version-code",
            title: Texts_BluetoothPeripheralView.versionCode,
            detail: dexcomG7.firmwareVersionCode?.stringValue
        ))

        let reportedSensorStatus = dexcomG7.sensorStatus
        let algorithmState = reportedSensorStatus.flatMap { status in
            DexcomAlgorithmState.allCases.first { $0.description == status }
        }
        let isWaitingForAutomaticStart = dexcomG7.blePeripheral.shouldconnect
            && sensorProvider?.activeSensor == nil
            && (algorithmState == nil || algorithmState == .None || algorithmState == .SessionStopped)
        let displayedSensorStatus = isWaitingForAutomaticStart
            ? Texts_HomeView.sensorManagementWaitingForSensorStart
            : algorithmState == .SensorWarmup
                ? Texts_HomeView.sensorManagementStatusWarmingUp
                : reportedSensorStatus

        rows.append(row(
            id: "dexcom-g7-sensor-status",
            title: Texts_Common.sensorStatus,
            detail: displayedSensorStatus,
            // Only the active transmitter should show a health indicator.
            // Stored inactive devices may have stale sensor status values.
            // Before the first usable glucose, a newly inserted G7 can still report
            // `SessionStopped`. This is an expected automatic-start interval rather than a sensor
            // failure, so present it neutrally and do not attach a misleading detail alert.
            detailIndicator: dexcomG7.blePeripheral.shouldconnect
                ? isWaitingForAutomaticStart
                    ? SettingsIndicator(color: Color(.systemGray))
                    : sensorStatusDetailIndicator(for: reportedSensorStatus)
                : nil,
            detailLineLimit: 1,
            showsDisclosure: !isWaitingForAutomaticStart && reportedSensorStatus != nil,
            isEnabled: !isWaitingForAutomaticStart && reportedSensorStatus != nil,
            action: { [weak self] in
                self?.showInfo(title: Texts_Common.sensorStatus, message: reportedSensorStatus.map { "\n" + $0 })
            }
        ))

        return rows
    }

    func makeDexcomG7BluetoothSlotSection(dexcomG7: DexcomG7?) -> BluetoothPeripheralDetailSection {
        BluetoothPeripheralDetailSection(
            id: "dexcom-g7-bluetooth-slot",
            title: Texts_SettingsView.developerSettings,
            footer: dexcomG7BluetoothSlot.footer,
            rows: [
                row(
                    id: "dexcom-g7-bluetooth-slot-selection",
                    title: Texts_BluetoothPeripheralView.dexcomG7BluetoothSlot,
                    detail: dexcomG7BluetoothSlot.shortTitle,
                    showsDisclosure: true,
                    action: { [weak self] in
                        self?.requestDexcomG7BluetoothSlot(dexcomG7: dexcomG7)
                    }
                )
            ]
        )
    }
}

// MARK: - Libre / Bubble / MiaoMiao

private extension BluetoothPeripheralDetailState {
    func makeLibre2Sections(bluetoothPeripheral: BluetoothPeripheral) -> [BluetoothPeripheralDetailSection] {
        guard let libre2 = bluetoothPeripheral as? Libre2 else { return [] }

        // The status comes from the running transmitter. After the app was ended it has seen no frame yet, so the last status it stored is shown with its age.
        let address = libre2.blePeripheral.address
        let transmitter = bluetoothPeripheralManager?.getBluetoothTransmitter(for: libre2, createANewOneIfNecesssary: false) as? CGMLibre2Transmitter
        let liveStatus = transmitter?.currentSensorStatus() ?? .unknown
        let storedStatus = Libre2DeviceStatus.restoredSensorStatus(for: address)
        let sensorStatus = liveStatus != .unknown ? liveStatus : (storedStatus?.status ?? .unknown)
        var sensorStatusText = Texts_BluetoothPeripheralView.libre2StatusTitle(sensorStatus)
        if liveStatus == .unknown, let storedStatus {
            sensorStatusText += " · " + RelativeDateTimeFormatter().localizedString(for: storedStatus.date, relativeTo: Date())
        }
        let linkProblem = Libre2DeviceStatus.lastLinkProblem(for: address)
        let sensorStatusExplanation = Texts_BluetoothPeripheralView.libre2StatusExplanation(sensorStatus)
        var sensorStatusAction: (() -> Void)?
        if let explanation = sensorStatusExplanation {
            sensorStatusAction = { [weak self] in
                self?.showInfo(title: Texts_Common.sensorStatus, message: explanation)
            }
        }

        return [
            BluetoothPeripheralDetailSection(
                id: "libre-2",
                title: libre2.productName,
                rows: [
                    row(
                        id: "libre-2-sensor-status",
                        title: Texts_Common.sensorStatus,
                        detail: sensorStatusText,
                        detailIndicator: sensorStatus == .unknown ? nil : libre2SensorStatusDetailIndicator(for: sensorStatus),
                        showsDisclosure: sensorStatusExplanation != nil,
                        action: sensorStatusAction
                    ),
                    row(
                        id: "libre-2-last-link-problem",
                        title: Texts_BluetoothPeripheralView.libre2LastLinkProblem,
                        detail: linkProblem.map {
                            Texts_BluetoothPeripheralView.libre2LinkProblemText($0.problem) + " · " + RelativeDateTimeFormatter().localizedString(for: $0.date, relativeTo: Date())
                        } ?? Texts_BluetoothPeripheralView.libre2NoLinkProblem,
                        detailIndicator: linkProblem != nil ? SettingsIndicator(color: Color.orange) : nil
                    ),
                    row(
                        id: "libre-2-sensor-serial-number",
                        title: Texts_BluetoothPeripheralView.sensorSerialNumber,
                        detail: libre2.blePeripheral.sensorSerialNumber,
                        showsDisclosure: libre2.blePeripheral.sensorSerialNumber != nil,
                        isEnabled: libre2.blePeripheral.sensorSerialNumber != nil,
                        action: { [weak self] in
                            self?.showInfo(title: Texts_BluetoothPeripheralView.sensorSerialNumber, message: libre2.blePeripheral.sensorSerialNumber.map { "\n" + $0 })
                        }
                    ),
                    row(
                        id: "libre-2-sensor-start-time",
                        title: Texts_HomeView.sensorStart,
                        detail: libre2SensorStartText(libre2: libre2),
                        showsDisclosure: libre2.sensorTimeInMinutes != nil,
                        isEnabled: libre2.sensorTimeInMinutes != nil,
                        action: { [weak self] in
                            self?.showLibre2SensorStartTimeInfo(libre2: libre2)
                        }
                    )
                ] + libre2IdentificationRows(libre2)
            )
        ]
    }

    func libre2IdentificationRows(_ libre2: Libre2) -> [BluetoothPeripheralDetailRow] {
        var rows = [
            row(id: "libre-2-generation", title: String(localized: "Security generation"),
                detail: String(libre2.usesGen2 ? 2 : 1))
        ]
        if let region = libre2.detectedSensor?.regionDescription {
            rows.append(row(id: "libre-2-region", title: String(localized: "Sensor region"), detail: region))
        }
        return rows
    }

    func libre2SensorStartText(libre2: Libre2) -> String {
        let now = Date()
        let startDate = libre2.sensorTimeInMinutes.map { now.addingTimeInterval(-Double($0 * 60)) }
            ?? libre2Pairing?.legacySensorStartDate
        guard let startDate else { return Texts_BluetoothPeripheralView.notConnected }

        let sensorReadyDateTime = startDate.addingTimeInterval(TimeInterval(minutes: Double(ConstantsLibre.libre2WarmupMinutes)))
        if now < sensorReadyDateTime {
            return Texts_BluetoothPeripheralView.warmingUpUntil + " " + sensorReadyDateTime.toStringInUserLocale(timeStyle: .short, dateStyle: .none)
        }

        return startDate.toStringInUserLocale(timeStyle: .none, dateStyle: .short)
    }

    func showLibre2SensorStartTimeInfo(libre2: Libre2) {
        guard let sensorTimeInMinutes = libre2.sensorTimeInMinutes else { return }

        let startDate = Date(timeIntervalSinceNow: -Double(sensorTimeInMinutes * 60))
        var sensorStartTimeText = startDate.toStringInUserLocale(timeStyle: .short, dateStyle: .short)
        sensorStartTimeText += "\n\n" + startDate.daysAndHoursAgo() + " " + Texts_HomeView.ago
        showInfo(title: Texts_BluetoothPeripheralView.sensorStartDate, message: "\n" + sensorStartTimeText)
    }

    func makeMiaoMiaoSections(bluetoothPeripheral: BluetoothPeripheral) -> [BluetoothPeripheralDetailSection] {
        guard let miaoMiao = bluetoothPeripheral as? MiaoMiao else { return [] }

        return [
            BluetoothPeripheralDetailSection(
                id: "miaomiao",
                title: BluetoothPeripheralType.MiaoMiaoType.rawValue,
                rows: makeLibreBridgeRows(
                    idPrefix: "miaomiao",
                    sensorType: miaoMiao.blePeripheral.libreSensorType?.description,
                    sensorSerialNumber: miaoMiao.blePeripheral.sensorSerialNumber,
                    sensorState: miaoMiao.sensorState.translatedDescription,
                    batteryLevel: miaoMiao.batteryLevel,
                    firmware: miaoMiao.firmware,
                    hardware: miaoMiao.hardware
                )
            )
        ]
    }

    func makeBubbleSections(bluetoothPeripheral: BluetoothPeripheral) -> [BluetoothPeripheralDetailSection] {
        guard let bubble = bluetoothPeripheral as? Bubble else { return [] }

        return [
            BluetoothPeripheralDetailSection(
                id: "bubble",
                title: BluetoothPeripheralType.BubbleType.bluetoothPeripheralDisplayTitle,
                rows: makeLibreBridgeRows(
                    idPrefix: "bubble",
                    sensorType: bubble.blePeripheral.libreSensorType?.description,
                    sensorSerialNumber: bubble.blePeripheral.sensorSerialNumber ?? Texts_Common.unknown,
                    sensorState: bubble.sensorState.translatedDescription,
                    batteryLevel: bubble.batteryLevel,
                    firmware: bubble.firmware,
                    hardware: bubble.hardware
                )
            )
        ]
    }

    func makeMedtrumTouchCareNanoSections(bluetoothPeripheral: BluetoothPeripheral) -> [BluetoothPeripheralDetailSection] {
        guard let medtrumNano = bluetoothPeripheral as? MedtrumTouchCareNano else { return [] }

        return [
            BluetoothPeripheralDetailSection(
                id: "medtrum-touchcare-nano",
                title: BluetoothPeripheralType.MedtrumTouchCareNanoType.bluetoothPeripheralDisplayTitle,
                rows: [
                    row(
                        id: "medtrum-touchcare-nano-firmware",
                        title: Texts_Common.firmware,
                        detail: medtrumNano.firmware
                    )
                ]
            )
        ]
    }

    /// Identity and link status of an iCan sensor, read from the per-address state the transmitter keeps.
    func makeICanSections(bluetoothPeripheral: BluetoothPeripheral) -> [BluetoothPeripheralDetailSection] {
        guard bluetoothPeripheral is ICan else { return [] }

        let state = ICanDeviceStore.load(address: bluetoothPeripheral.blePeripheral.address)
        let now = Date()

        let authenticationDetail: String
        switch state.authAccepted {
        case .some(true): authenticationDetail = Texts_BluetoothPeripheralView.iCanAuthAccepted
        case .some(false): authenticationDetail = Texts_BluetoothPeripheralView.iCanAuthRejected
        case .none: authenticationDetail = Texts_BluetoothPeripheralView.iCanAuthNotTried
        }

        var sensorStateDetail: String?
        if let launcherState = state.launcherState {
            switch launcherState {
            case ICanConstants.launcherStateIdle: sensorStateDetail = Texts_BluetoothPeripheralView.iCanStateIdle
            case ICanConstants.launcherStateWarmup: sensorStateDetail = Texts_BluetoothPeripheralView.iCanStateWarmup
            case ICanConstants.launcherStateRunning: sensorStateDetail = Texts_BluetoothPeripheralView.iCanStateRunning
            case ICanConstants.launcherStateEnded: sensorStateDetail = Texts_BluetoothPeripheralView.iCanStateEnded
            default: sensorStateDetail = String(format: Texts_BluetoothPeripheralView.iCanStateUnknownFormat, launcherState)
            }
        }

        // JugglucoNG shows two ends: the model's rated life (official) and the 28-day advisory horizon
        // (expected), the one Home and Sensor Management count against. The sensor itself decides when
        // the session ends.
        let ratedDays = state.ratedLifetimeDays ?? ICanProfile.defaultProfile.ratedLifetimeDays
        let ratedEnd = state.sensorStartDate.map { $0.addingTimeInterval(Double(ratedDays) * 24 * 3600) }
        let expectedEnd = state.sensorStartDate.map { $0.addingTimeInterval(Double(ICanConstants.advisoryLifetimeDays) * 24 * 3600) }

        var problemDetail = Texts_BluetoothPeripheralView.iCanNoLinkProblem
        if let problem = state.problem {
            problemDetail = Texts_BluetoothPeripheralView.iCanProblem(problem)
            if let problemDate = state.problemDate {
                problemDetail += " · " + RelativeDateTimeFormatter().localizedString(for: problemDate, relativeTo: now)
            }
        }

        var rows = [
            row(id: "ican-model", title: Texts_BluetoothPeripheralView.iCanModel, detail: state.model),
            row(id: "ican-family", title: Texts_BluetoothPeripheralView.iCanFamily, detail: state.profileFamily),
            row(id: "ican-serial", title: Texts_BluetoothPeripheralView.sensorSerialNumber, detail: state.rawSerial),
            row(id: "ican-firmware", title: Texts_Common.firmware, detail: state.firmware),
            row(id: "ican-software", title: Texts_BluetoothPeripheralView.iCanSoftware, detail: state.software),
            row(
                id: "ican-authentication",
                title: Texts_BluetoothPeripheralView.iCanAuthentication,
                detail: authenticationDetail,
                detailIndicator: state.authAccepted == false ? SettingsIndicator(color: Color.orange) : nil
            )
        ]

        if let marker = state.calibrationMarker {
            rows.append(row(
                id: "ican-calibration",
                title: Texts_BluetoothPeripheralView.iCanCalibration,
                detail: marker == 0xFFFF
                    ? Texts_BluetoothPeripheralView.iCanCalibrationNotInstalled
                    : String(format: Texts_BluetoothPeripheralView.iCanCalibrationMarkerFormat, marker)
            ))
        }

        rows.append(contentsOf: [
            row(id: "ican-sensor-state", title: Texts_BluetoothPeripheralView.iCanSensorState, detail: sensorStateDetail),
            row(id: "ican-session-start", title: Texts_BluetoothPeripheralView.iCanSensorStart, detail: state.sensorStartDate?.formatted()),
            row(id: "ican-rated-end", title: Texts_BluetoothPeripheralView.iCanRatedEnd, detail: ratedEnd?.formatted()),
            row(id: "ican-expected-end", title: Texts_BluetoothPeripheralView.iCanExpectedEnd, detail: expectedEnd?.formatted()),
            row(
                id: "ican-last-reading",
                title: Texts_BluetoothPeripheralView.iCanLastReading,
                detail: state.lastReadingDate.map { RelativeDateTimeFormatter().localizedString(for: $0, relativeTo: now) }
                    ?? Texts_BluetoothPeripheralView.iCanWaitingForReading
            ),
            row(
                id: "ican-last-link-problem",
                title: Texts_BluetoothPeripheralView.iCanLastLinkProblem,
                detail: problemDetail,
                detailIndicator: state.problem != nil ? SettingsIndicator(color: Color.orange) : nil
            )
        ])

        // only history records carry it, so the row appears once one has
        let address = bluetoothPeripheral.blePeripheral.address
        if SibionicsSkinTemperatureStore.latest(for: address) != nil {
            rows.append(skinTemperatureRow(id: "ican-skin-temperature", address: address))
        }

        return [
            BluetoothPeripheralDetailSection(
                id: "ican",
                title: Texts_BluetoothPeripheralView.iCanSectionTitle,
                footer: Texts_BluetoothPeripheralView.untestedSensorFooter,
                rows: rows
            )
        ]
    }

    /// Identity, pairing and link status of an AiDex sensor, read from the per-address state the transmitter keeps.
    func makeAiDexSections(bluetoothPeripheral: BluetoothPeripheral) -> [BluetoothPeripheralDetailSection] {
        guard bluetoothPeripheral is AiDex else { return [] }

        let address = bluetoothPeripheral.blePeripheral.address
        let state = AiDexDeviceStore.load(address: address)
        let hasPairKey = AiDexPairKeyStore.hasKey(address: address)
        let now = Date()

        var wearDetail: String?
        if let days = state.wearDays {
            wearDetail = String(format: Texts_BluetoothPeripheralView.aiDexWearDaysFormat, days)
        }

        // The wear time is the sensor's own; until it has reported one, the model's rated life, else 15 days.
        let wearDays = AiDexWearProfile.displayWearDays(sensorDays: state.wearDays, modelName: state.model) ?? AiDexWearProfile.fallbackDays
        let expectedEnd = state.sensorStartDate.map { $0.addingTimeInterval(Double(wearDays) * 24 * 3600) }

        var batteryDetail: String?
        if let millivolts = state.batteryMillivolts {
            batteryDetail = String(format: Texts_BluetoothPeripheralView.aiDexBatteryFormat, Double(millivolts) / 1000)
        }

        var problemDetail = Texts_BluetoothPeripheralView.aiDexNoLinkProblem
        if let problem = state.problem {
            problemDetail = Texts_BluetoothPeripheralView.aiDexProblem(problem)
            if let problemDate = state.problemDate {
                problemDetail += " \u{00B7} " + RelativeDateTimeFormatter().localizedString(for: problemDate, relativeTo: now)
            }
        }

        let rows = [
            row(id: "aidex-model", title: Texts_BluetoothPeripheralView.aiDexModel, detail: state.model),
            row(id: "aidex-serial", title: Texts_BluetoothPeripheralView.sensorSerialNumber, detail: state.serial),
            row(id: "aidex-firmware", title: Texts_Common.firmware, detail: state.firmware),
            row(id: "aidex-hardware", title: Texts_Common.hardware, detail: state.hardware),
            row(id: "aidex-wear-time", title: Texts_BluetoothPeripheralView.aiDexWearTime, detail: wearDetail),
            row(
                id: "aidex-pairing-key",
                title: Texts_BluetoothPeripheralView.aiDexPairingKey,
                detail: hasPairKey ? Texts_BluetoothPeripheralView.aiDexPairingKeyStored : Texts_BluetoothPeripheralView.aiDexPairingKeyNotStored
            ),
            row(id: "aidex-session-start", title: Texts_BluetoothPeripheralView.aiDexSessionStart, detail: state.sensorStartDate?.formatted()),
            row(id: "aidex-expected-end", title: Texts_BluetoothPeripheralView.aiDexExpectedEnd, detail: expectedEnd?.formatted()),
            row(id: "aidex-battery", title: Texts_BluetoothPeripheralView.aiDexBattery, detail: batteryDetail),
            skinTemperatureRow(id: "aidex-skin-temperature", address: address),
            row(
                id: "aidex-last-reading",
                title: Texts_BluetoothPeripheralView.aiDexLastReading,
                detail: state.lastReadingDate.map { RelativeDateTimeFormatter().localizedString(for: $0, relativeTo: now) }
                    ?? Texts_BluetoothPeripheralView.aiDexWaitingForReading
            ),
            row(
                id: "aidex-last-link-problem",
                title: Texts_BluetoothPeripheralView.aiDexLastLinkProblem,
                detail: problemDetail,
                detailIndicator: state.problem != nil ? SettingsIndicator(color: Color.orange) : nil
            )
        ]

        var actionRows = [
            toggleRow(
                id: "aidex-calibrate-in-sensor",
                title: Texts_BluetoothPeripheralView.aiDexCalibrateInSensor,
                isOn: state.calibratesInSensor == true,
                // Once the sensor may hold a value, xDrip's own calibrations must not be applied on top of it.
                isEnabled: state.sensorCalibrationLocked != true && state.calibrationOutcome != .sent,
                setValue: { [weak self] isOn in
                    self?.setAiDexCalibratesInSensor(isOn, for: bluetoothPeripheral)
                }
            )
        ]

        if AiDexResetPolicy.supportsLifecycleReset(firmwareVersion: state.firmware) {
            actionRows.append(row(
                id: "aidex-reset",
                title: Texts_BluetoothPeripheralView.aiDexReset,
                showsDisclosure: true,
                action: { [weak self] in
                    self?.confirmAiDexReset(for: bluetoothPeripheral)
                }
            ))
        }

        return [
            BluetoothPeripheralDetailSection(
                id: "aidex",
                title: Texts_BluetoothPeripheralView.aiDexSectionTitle,
                footer: Texts_BluetoothPeripheralView.untestedSensorFooter,
                rows: rows
            ),
            BluetoothPeripheralDetailSection(id: "aidex-actions", title: nil, rows: actionRows)
        ]
    }

    /// Switching on asks first: what is written into the sensor cannot be taken back. Switching off is immediate.
    func setAiDexCalibratesInSensor(_ isOn: Bool, for bluetoothPeripheral: BluetoothPeripheral) {
        let address = bluetoothPeripheral.blePeripheral.address
        let apply = { [weak self] in
            AiDexDeviceStore.setCalibratesInSensor(isOn, address: address)
            // The calibrator depends on this switch.
            self?.bluetoothPeripheralManager?.cgmConfigurationDidChange(for: bluetoothPeripheral)
            self?.refresh()
        }

        guard isOn else {
            apply()
            return
        }

        pendingAlert = BluetoothPeripheralDetailAlert(
            title: Texts_BluetoothPeripheralView.aiDexCalibrateInSensor,
            message: Texts_BluetoothPeripheralView.aiDexCalibrateInSensorMessage,
            primaryButtonTitle: Texts_BluetoothPeripheralView.aiDexCalibrateInSensorTurnOn,
            primaryAction: apply,
            secondaryButtonTitle: Texts_Common.Cancel,
            secondaryAction: { [weak self] in
                self?.refresh()
            }
        )
    }

    /// Asks before the sensor is told to erase itself, then says what it answered.
    func confirmAiDexReset(for bluetoothPeripheral: BluetoothPeripheral) {
        pendingAlert = BluetoothPeripheralDetailAlert(
            title: Texts_BluetoothPeripheralView.aiDexReset,
            message: Texts_BluetoothPeripheralView.aiDexResetMessage,
            primaryButtonTitle: Texts_BluetoothPeripheralView.aiDexReset,
            primaryAction: { [weak self] in
                guard let self = self else { return }
                let show: (AiDexResetResult) -> Void = { [weak self] result in
                    // The alert view clears `pendingAlert` right after the button action, so the result is
                    // shown on a later turn of the main queue.
                    DispatchQueue.main.async { [weak self] in
                        self?.pendingAlert = BluetoothPeripheralDetailAlert(
                            title: Texts_BluetoothPeripheralView.aiDexReset,
                            message: Texts_BluetoothPeripheralView.aiDexResetResult(result)
                        )
                        self?.refresh()
                    }
                }
                let transmitter = self.bluetoothPeripheralManager?.getBluetoothTransmitter(
                    for: bluetoothPeripheral,
                    createANewOneIfNecesssary: false
                ) as? CGMAiDexTransmitter
                guard let aiDexTransmitter = transmitter else {
                    show(.notSent)
                    return
                }
                aiDexTransmitter.resetSensor(completion: show)
            },
            secondaryButtonTitle: Texts_Common.Cancel
        )
    }

    /// Identity, battery, electrode currents and link status of an Anytime sensor, read from the per-address
    /// state the transmitter keeps.
    func makeAnytimeSections(bluetoothPeripheral: BluetoothPeripheral) -> [BluetoothPeripheralDetailSection] {
        guard bluetoothPeripheral is Anytime else { return [] }

        let address = bluetoothPeripheral.blePeripheral.address
        let state = AnytimeDeviceStore.load(address: address)
        let now = Date()

        let family = state.family.flatMap { AnytimeFamily(rawValue: $0) }
        let profile = AnytimeProfileResolver.resolve(state.advertisedName)

        var sessionStart: Date?
        if state.sensorStartMs > 0 {
            sessionStart = Date(timeIntervalSince1970: Double(state.sensorStartMs) / 1000)
        }
        // The rated life is advisory: the transmitter and the sensor decide when the session ends.
        let expectedEnd = sessionStart.map { $0.addingTimeInterval(profile.displayLifetimeDays * 24 * 3600) }

        var batteryDetail: String?
        if let volts = state.batteryVolts, let percent = state.batteryPercent {
            batteryDetail = String(format: Texts_BluetoothPeripheralView.anytimeBatteryVoltsPercentFormat, Double(volts), Int32(percent))
        } else if let volts = state.batteryVolts {
            batteryDetail = String(format: Texts_BluetoothPeripheralView.anytimeBatteryVoltsFormat, Double(volts))
        } else if let percent = state.batteryPercent {
            batteryDetail = String(format: Texts_BluetoothPeripheralView.anytimeBatteryPercentFormat, Int32(percent))
        }

        var lastReadingDetail = Texts_BluetoothPeripheralView.anytimeWaitingForReading
        if let date = state.lastReadingDate {
            lastReadingDetail = RelativeDateTimeFormatter().localizedString(for: date, relativeTo: now)
            if state.lastWasEstimate {
                lastReadingDetail = String(format: Texts_BluetoothPeripheralView.anytimeLastReadingEstimatedFormat, lastReadingDetail)
            }
        }

        var problemDetail = Texts_BluetoothPeripheralView.anytimeNoLinkProblem
        if let problem = state.problem {
            problemDetail = Texts_BluetoothPeripheralView.anytimeProblem(problem)
            if let problemDate = state.problemDate {
                problemDetail += " \u{00B7} " + RelativeDateTimeFormatter().localizedString(for: problemDate, relativeTo: now)
            }
        }

        func currentDetail(_ value: Float?) -> String? {
            value.map { String(format: Texts_BluetoothPeripheralView.anytimeCurrentFormat, Double($0)) }
        }

        var rows = [
            row(id: "anytime-family", title: Texts_BluetoothPeripheralView.anytimeFamily, detail: family?.displayName),
            row(id: "anytime-name", title: Texts_BluetoothPeripheralView.anytimeBluetoothName, detail: state.advertisedName),
            row(id: "anytime-version", title: Texts_BluetoothPeripheralView.anytimeTransmitterVersion, detail: state.transmitterVersion),
            row(id: "anytime-bound", title: Texts_BluetoothPeripheralView.anytimeBound, detail: state.bound ? Texts_Common.yes : Texts_Common.no)
        ]

        if family != .ct4, let code = state.qrRaw, !code.isEmpty {
            rows.append(row(id: "anytime-sensor-code", title: Texts_BluetoothPeripheralView.anytimeSensorCode, detail: code))
        }

        rows.append(contentsOf: [
            row(id: "anytime-session-start", title: Texts_BluetoothPeripheralView.anytimeSessionStart, detail: sessionStart?.formatted()),
            row(id: "anytime-expected-end", title: Texts_BluetoothPeripheralView.anytimeExpectedEnd, detail: expectedEnd?.formatted()),
            row(
                id: "anytime-record-number",
                title: Texts_BluetoothPeripheralView.anytimeRecordNumber,
                detail: state.lastGlucoseId >= 0 ? String(state.lastGlucoseId) : nil
            ),
            row(id: "anytime-battery", title: Texts_BluetoothPeripheralView.anytimeBattery, detail: batteryDetail),
            skinTemperatureRow(id: "anytime-skin-temperature", address: address),
            row(id: "anytime-last-reading", title: Texts_BluetoothPeripheralView.anytimeLastReading, detail: lastReadingDetail),
            row(id: "anytime-working-current", title: Texts_BluetoothPeripheralView.anytimeWorkingCurrent, detail: currentDetail(state.iwNa)),
            row(id: "anytime-baseline-current", title: Texts_BluetoothPeripheralView.anytimeBaselineCurrent, detail: currentDetail(state.ibNa)),
            row(
                id: "anytime-temperature",
                title: Texts_BluetoothPeripheralView.anytimeTemperature,
                detail: state.temperatureC.map { String(format: Texts_BluetoothPeripheralView.anytimeTemperatureFormat, Double($0)) }
            ),
            row(
                id: "anytime-counter-voltage",
                title: Texts_BluetoothPeripheralView.anytimeCounterVoltage,
                detail: state.ceVoltageMv.map { String(format: Texts_BluetoothPeripheralView.anytimeCounterVoltageFormat, Int32($0)) }
            )
        ])

        if family == .ct5 {
            rows.append(toggleRow(
                id: "anytime-current-estimate",
                title: Texts_BluetoothPeripheralView.anytimeCurrentEstimateTitle,
                isOn: AnytimeConfiguration.ct5EstimatesFromCurrent(for: address),
                setValue: { [weak self] isOn in
                    guard isOn != AnytimeConfiguration.ct5EstimatesFromCurrent(for: address) else { return }
                    AnytimeConfiguration.setCt5EstimatesFromCurrent(isOn, for: address)
                    self?.refresh()
                }
            ))
        }

        if let scale = state.rawScale {
            rows.append(row(
                id: "anytime-current-scale",
                title: Texts_BluetoothPeripheralView.anytimeCurrentScale,
                detail: String(format: Texts_BluetoothPeripheralView.anytimeCurrentScaleFormat, Double(scale), Int32(state.rawScaleSamples))
            ))
        }

        rows.append(row(
            id: "anytime-last-link-problem",
            title: Texts_BluetoothPeripheralView.anytimeLastLinkProblem,
            detail: problemDetail,
            detailIndicator: state.problem != nil ? SettingsIndicator(color: Color.orange) : nil
        ))

        var sections = [BluetoothPeripheralDetailSection]()
        if family == .ct4 {
            sections.append(BluetoothPeripheralDetailSection(
                id: "anytime-code",
                title: Texts_BluetoothPeripheralView.anytimeCodeSectionTitle,
                footer: Texts_BluetoothPeripheralView.anytimeCodeFooter,
                rows: makeAnytimeCodeRows(code: state.qrRaw.flatMap { AnytimeQr.parse($0) }, bluetoothPeripheral: bluetoothPeripheral)
            ))
        }
        sections.append(BluetoothPeripheralDetailSection(
            id: "anytime",
            title: Texts_BluetoothPeripheralView.anytimeSectionTitle,
            // Only CT5 has the estimate-from-current toggle that the longer text warns about.
            footer: family == .ct5 ? Texts_BluetoothPeripheralView.anytimeSectionFooter : Texts_BluetoothPeripheralView.untestedSensorFooter,
            rows: rows
        ))
        // Only a CT5 computes glucose in the transmitter, so only there is a fingerstick or a restart worth sending.
        if family == .ct5 {
            sections.append(BluetoothPeripheralDetailSection(
                id: "anytime-actions",
                title: nil,
                rows: [
                    toggleRow(
                        id: "anytime-calibrate-in-sensor",
                        title: Texts_BluetoothPeripheralView.anytimeCalibrateInSensor,
                        isOn: state.calibratesInSensor == true,
                        // Once the transmitter may hold a value, xDrip's own calibrations must not be applied on top of it.
                        isEnabled: state.sensorCalibrationLocked != true && state.calibrationOutcome != .sent,
                        setValue: { [weak self] isOn in
                            self?.setAnytimeCalibratesInSensor(isOn, for: bluetoothPeripheral)
                        }
                    ),
                    row(
                        id: "anytime-restart",
                        title: Texts_BluetoothPeripheralView.anytimeRestart,
                        showsDisclosure: true,
                        action: { [weak self] in
                            self?.confirmAnytimeRestart(for: bluetoothPeripheral)
                        }
                    )
                ]
            ))
        }
        return sections
    }

    /// Switching on asks first: what is written into the transmitter cannot be taken back. Switching off is immediate.
    func setAnytimeCalibratesInSensor(_ isOn: Bool, for bluetoothPeripheral: BluetoothPeripheral) {
        let address = bluetoothPeripheral.blePeripheral.address
        let apply = { [weak self] in
            AnytimeDeviceStore.setCalibratesInSensor(isOn, address: address)
            // The calibrator depends on this switch.
            self?.bluetoothPeripheralManager?.cgmConfigurationDidChange(for: bluetoothPeripheral)
            self?.refresh()
        }

        guard isOn else {
            apply()
            return
        }

        pendingAlert = BluetoothPeripheralDetailAlert(
            title: Texts_BluetoothPeripheralView.anytimeCalibrateInSensor,
            message: Texts_BluetoothPeripheralView.anytimeCalibrateInSensorMessage,
            primaryButtonTitle: Texts_BluetoothPeripheralView.anytimeCalibrateInSensorTurnOn,
            primaryAction: apply,
            secondaryButtonTitle: Texts_Common.Cancel,
            secondaryAction: { [weak self] in
                self?.refresh()
            }
        )
    }

    /// Asks before the transmitter session is ended, then says what the transmitter answered.
    func confirmAnytimeRestart(for bluetoothPeripheral: BluetoothPeripheral) {
        pendingAlert = BluetoothPeripheralDetailAlert(
            title: Texts_BluetoothPeripheralView.anytimeRestart,
            message: Texts_BluetoothPeripheralView.anytimeRestartMessage,
            primaryButtonTitle: Texts_BluetoothPeripheralView.anytimeRestart,
            primaryAction: { [weak self] in
                guard let self = self else { return }
                let show: (AnytimeRestartResult) -> Void = { [weak self] result in
                    // The alert view clears `pendingAlert` right after the button action, so the result is
                    // shown on a later turn of the main queue.
                    DispatchQueue.main.async { [weak self] in
                        self?.pendingAlert = BluetoothPeripheralDetailAlert(
                            title: Texts_BluetoothPeripheralView.anytimeRestart,
                            message: Texts_BluetoothPeripheralView.anytimeRestartResult(result)
                        )
                        self?.refresh()
                    }
                }
                let transmitter = self.bluetoothPeripheralManager?.getBluetoothTransmitter(
                    for: bluetoothPeripheral,
                    createANewOneIfNecesssary: false
                ) as? CGMAnytimeTransmitter
                guard let anytimeTransmitter = transmitter else {
                    show(.notConnected)
                    return
                }
                anytimeTransmitter.restartSensor(completion: show)
            },
            secondaryButtonTitle: Texts_Common.Cancel
        )
    }

    // MARK: - Anytime CT4 box code

    /// While adding an Anytime sensor: the box code, kept until a sensor is picked.
    func makeAnytimeCodeAddSection() -> BluetoothPeripheralDetailSection {
        return BluetoothPeripheralDetailSection(
            id: "anytime-code",
            title: Texts_BluetoothPeripheralView.anytimeCodeSectionTitle,
            footer: Texts_BluetoothPeripheralView.anytimeCodeAddFooter,
            rows: makeAnytimeCodeRows(code: anytimeAddScreenCode?.calibration, bluetoothPeripheral: nil)
        )
    }

    /// The code with its scan, type and remove rows, for a stored sensor or the one being added (nil).
    func makeAnytimeCodeRows(code: AnytimeQrCalibration?, bluetoothPeripheral: BluetoothPeripheral?) -> [BluetoothPeripheralDetailRow] {
        var rows = [
            row(
                id: "anytime-code-value",
                title: Texts_BluetoothPeripheralView.anytimeSensorCode,
                detail: code.map { String(format: Texts_BluetoothPeripheralView.anytimeCodeValueFormat, Double($0.k), Double($0.r)) }
                    ?? Texts_BluetoothPeripheralView.anytimeCodeNotEntered
            ),
            row(
                id: "anytime-code-scan",
                title: Texts_BluetoothPeripheralView.anytimeScanCode,
                showsDisclosure: true,
                action: { [weak self] in
                    self?.sensorLabelScan = SensorLabelScanRequest.anytimeSensorCode { calibration in
                        self?.saveAnytimeSensorCode(calibration, for: bluetoothPeripheral)
                    }
                }
            ),
            row(
                id: "anytime-code-type",
                title: Texts_BluetoothPeripheralView.anytimeEnterCode,
                showsDisclosure: true,
                action: { [weak self] in
                    self?.requestAnytimeSensorCode(current: code?.rawQr, for: bluetoothPeripheral)
                }
            )
        ]
        if code != nil {
            rows.append(row(
                id: "anytime-code-remove",
                title: Texts_BluetoothPeripheralView.anytimeRemoveCode,
                showsDisclosure: true,
                action: { [weak self] in
                    self?.confirmAnytimeSensorCodeRemoval(for: bluetoothPeripheral)
                }
            ))
        }
        return rows
    }

    func requestAnytimeSensorCode(current: String?, for bluetoothPeripheral: BluetoothPeripheral?) {
        presentTextEntry(BluetoothPeripheralTextEntry(
            title: Texts_BluetoothPeripheralView.anytimeSensorCode,
            message: Texts_BluetoothPeripheralView.anytimeCodeEntryMessage,
            keyboardType: .asciiCapable,
            textInputAutocapitalization: .characters,
            text: current,
            placeholder: nil,
            actionTitle: Texts_Common.Ok,
            cancelTitle: Texts_Common.Cancel,
            actionHandler: { [weak self] text in
                guard case .accepted(let calibration) = AnytimeQr.checkSensorCode(text) else { return }
                self?.saveAnytimeSensorCode(calibration, for: bluetoothPeripheral)
            },
            actionIsEnabled: nil,
            inputValidator: { text in
                // nothing typed just closes the screen and keeps what there was
                guard !AnytimeQr.normalizedSensorCode(text).isEmpty else { return nil }
                switch AnytimeQr.checkSensorCode(text) {
                case .accepted: return nil
                case .noCalibration: return Texts_BluetoothPeripheralView.anytimeCodeHasNoCalibration
                case .unknown: return Texts_BluetoothPeripheralView.anytimeCodeNotRecognised
                }
            }
        ))
    }

    func confirmAnytimeSensorCodeRemoval(for bluetoothPeripheral: BluetoothPeripheral?) {
        pendingAlert = BluetoothPeripheralDetailAlert(
            title: Texts_BluetoothPeripheralView.anytimeRemoveCode,
            message: Texts_BluetoothPeripheralView.anytimeRemoveCodeMessage,
            primaryButtonTitle: Texts_Common.delete,
            primaryAction: { [weak self] in
                self?.saveAnytimeSensorCode(nil, for: bluetoothPeripheral)
            },
            secondaryButtonTitle: Texts_Common.Cancel
        )
    }

    /// Keeps the code for a stored sensor and hands it to its transmitter, or holds it for the one being added (nil).
    func saveAnytimeSensorCode(_ calibration: AnytimeQrCalibration?, for bluetoothPeripheral: BluetoothPeripheral?) {
        let nowMs = Int64((Date().timeIntervalSince1970 * 1000).rounded())
        if let bluetoothPeripheral = bluetoothPeripheral {
            AnytimeDeviceStore.update(address: bluetoothPeripheral.blePeripheral.address) {
                $0.setEnteredCode(calibration, atMs: nowMs)
            }
            (bluetoothPeripheralManager?.getBluetoothTransmitter(
                for: bluetoothPeripheral,
                createANewOneIfNecesssary: false
            ) as? CGMAnytimeTransmitter)?.setEnteredSensorCode(calibration, atMs: nowMs)
        } else {
            anytimeAddScreenCode = calibration.map { (calibration: $0, atMs: nowMs) }
        }
        refresh()
    }

    /// Status of a CareSens Air transmitter, read from the per-address state the transmitter keeps (no
    /// connection needed). Nothing here can be changed: the sensor has no settings of its own in this app.
    func makeCareSensAirSections(bluetoothPeripheral: BluetoothPeripheral) -> [BluetoothPeripheralDetailSection] {
        guard bluetoothPeripheral is CareSensAir else { return [] }

        let state = CareSensAirDeviceStore.load(address: bluetoothPeripheral.blePeripheral.address)
        let formatter = RelativeDateTimeFormatter()
        let now = Date()

        var sessionStart: Date?
        if state.sensorStartSeconds > 0 {
            sessionStart = Date(timeIntervalSince1970: Double(state.sensorStartSeconds))
        }

        var registrationDetail = Texts_BluetoothPeripheralView.caresensAirRegistrationNotYet
        if state.registrationRefused {
            registrationDetail = Texts_BluetoothPeripheralView.caresensAirRegistrationRefusedDetail
        } else if state.registered {
            registrationDetail = Texts_BluetoothPeripheralView.caresensAirRegistrationAccepted
        }

        var lastReadingDetail = Texts_BluetoothPeripheralView.caresensAirWaitingForReading
        if let date = state.lastReadingDate {
            lastReadingDetail = formatter.localizedString(for: date, relativeTo: now)
        }

        var missingDetail = Texts_BluetoothPeripheralView.caresensAirNoMissingHistory
        if let from = state.missingFrom, let to = state.missingTo {
            missingDetail = String(format: Texts_BluetoothPeripheralView.caresensAirMissingHistoryFormat, Int32(from), Int32(to))
        }

        var problemDetail = Texts_BluetoothPeripheralView.caresensAirNoLinkProblem
        if let problem = state.problem {
            problemDetail = Texts_BluetoothPeripheralView.caresensAirProblem(problem)
            if let problemDate = state.problemDate {
                problemDetail += " \u{00B7} " + formatter.localizedString(for: problemDate, relativeTo: now)
            }
        }

        let statusRows = [
            row(id: "caresensair-name", title: Texts_BluetoothPeripheralView.caresensAirBluetoothName, detail: state.advertisedName),
            row(id: "caresensair-serial", title: Texts_BluetoothPeripheralView.caresensAirSerial, detail: state.serial),
            row(id: "caresensair-firmware", title: Texts_BluetoothPeripheralView.caresensAirFirmware, detail: state.firmware),
            row(id: "caresensair-sensor-id", title: Texts_BluetoothPeripheralView.caresensAirSensorId, detail: state.sensorId),
            row(id: "caresensair-lot", title: Texts_BluetoothPeripheralView.caresensAirLot, detail: state.lot),
            row(id: "caresensair-expiry", title: Texts_BluetoothPeripheralView.caresensAirExpiry, detail: state.expiry),
            row(id: "caresensair-session-start", title: Texts_BluetoothPeripheralView.caresensAirSessionStart, detail: sessionStart?.formatted()),
            row(id: "caresensair-registration", title: Texts_BluetoothPeripheralView.caresensAirRegistration, detail: registrationDetail, detailLineLimit: 3),
            row(
                id: "caresensair-battery",
                title: Texts_BluetoothPeripheralView.caresensAirBattery,
                detail: state.batteryRaw.map { String($0) }
            ),
            row(id: "caresensair-last-reading", title: Texts_BluetoothPeripheralView.caresensAirLastReading, detail: lastReadingDetail),
            row(id: "caresensair-missing", title: Texts_BluetoothPeripheralView.caresensAirMissingHistory, detail: missingDetail),
            row(
                id: "caresensair-last-link-problem",
                title: Texts_BluetoothPeripheralView.caresensAirLastLinkProblem,
                detail: problemDetail,
                detailIndicator: state.problem != nil ? SettingsIndicator(color: Color.orange) : nil,
                detailLineLimit: 3
            )
        ]

        return [
            BluetoothPeripheralDetailSection(
                id: "caresensair",
                title: Texts_BluetoothPeripheralView.caresensAirSectionTitle,
                footer: Texts_BluetoothPeripheralView.untestedSensorFooter,
                rows: statusRows
            )
        ]
    }

    /// Status of an Accu-Chek SmartGuide, read from the per-address state the transmitter keeps (no connection needed), and the one
    /// switch the driver has: whether the session start time is written to the sensor (xDrip+ does it by itself, here it is off
    /// until switched on).
    func makeSmartGuideSections(bluetoothPeripheral: BluetoothPeripheral) -> [BluetoothPeripheralDetailSection] {
        guard bluetoothPeripheral is SmartGuide else { return [] }

        let address = bluetoothPeripheral.blePeripheral.address
        let state = SmartGuideDeviceStore.load(address: address)
        let formatter = RelativeDateTimeFormatter()
        let now = Date()

        var sessionStart: Date?
        if state.sensorStartSeconds > 0 {
            sessionStart = Date(timeIntervalSince1970: Double(state.sensorStartSeconds))
        }
        var sessionLabel: Date?
        if let label = state.sessionStartLabelSeconds {
            sessionLabel = Date(timeIntervalSince1970: Double(label))
        }

        var lastReadingDetail = Texts_BluetoothPeripheralView.smartGuideWaitingForReading
        if let date = state.lastReadingDate {
            lastReadingDetail = formatter.localizedString(for: date, relativeTo: now)
        }

        var calibrationDetail: String?
        if let outcome = state.calibrationOutcome {
            calibrationDetail = Texts_BluetoothPeripheralView.smartGuideOutcome(outcome)
            if let date = state.calibrationOutcomeDate {
                calibrationDetail = (calibrationDetail ?? "") + " \u{00B7} " + formatter.localizedString(for: date, relativeTo: now)
            }
        }

        var backfillDetail = Texts_BluetoothPeripheralView.smartGuideNoBackfill
        if let range = state.lastBackfill, state.lastBackfillSeconds > 0 {
            let when = formatter.localizedString(for: Date(timeIntervalSince1970: Double(state.lastBackfillSeconds)), relativeTo: now)
            backfillDetail = String(format: Texts_BluetoothPeripheralView.smartGuideBackfillFormat, Int32(range.startMinutes), Int32(range.endMinutes), when)
        }

        var problemDetail = Texts_BluetoothPeripheralView.smartGuideNoLinkProblem
        if let problem = state.problem {
            problemDetail = Texts_BluetoothPeripheralView.smartGuideProblem(problem)
            if let problemDate = state.problemDate {
                problemDetail += " \u{00B7} " + formatter.localizedString(for: problemDate, relativeTo: now)
            }
        }

        var rows = [
            row(id: "smartguide-name", title: Texts_BluetoothPeripheralView.smartGuideBluetoothName, detail: state.advertisedName),
            row(id: "smartguide-serial", title: Texts_BluetoothPeripheralView.smartGuideSerial, detail: state.serial),
            row(id: "smartguide-model", title: Texts_BluetoothPeripheralView.smartGuideModel, detail: state.model),
            row(id: "smartguide-manufacturer", title: Texts_BluetoothPeripheralView.smartGuideManufacturer, detail: state.manufacturer),
            row(id: "smartguide-firmware", title: Texts_BluetoothPeripheralView.smartGuideFirmware, detail: state.firmware),
            row(id: "smartguide-hardware", title: Texts_BluetoothPeripheralView.smartGuideHardware, detail: state.hardware),
            row(id: "smartguide-session-start", title: Texts_BluetoothPeripheralView.smartGuideSessionStart, detail: sessionStart?.formatted()),
            row(id: "smartguide-session-label", title: Texts_BluetoothPeripheralView.smartGuideSessionLabel, detail: sessionLabel?.formatted()),
            row(
                id: "smartguide-session-length",
                title: Texts_BluetoothPeripheralView.smartGuideSessionLength,
                detail: state.sessionHours.map { _ in
                    String(format: Texts_BluetoothPeripheralView.smartGuideSessionHoursFormat, Int32(SmartGuideSessionRunTime.effectiveHours(state.sessionHours)))
                }
            ),
            row(
                id: "smartguide-period",
                title: Texts_BluetoothPeripheralView.smartGuideReportingPeriod,
                detail: state.periodMinutes.map { String(format: Texts_BluetoothPeripheralView.smartGuidePeriodFormat, Int32($0)) }
            ),
            row(id: "smartguide-last-reading", title: Texts_BluetoothPeripheralView.smartGuideLastReading, detail: lastReadingDetail),
            row(
                id: "smartguide-trend",
                title: Texts_BluetoothPeripheralView.smartGuideTrend,
                detail: state.lastTrendMgdlPerMinute.map { String(format: Texts_BluetoothPeripheralView.smartGuideTrendFormat, $0) }
            ),
            row(
                id: "smartguide-quality",
                title: Texts_BluetoothPeripheralView.smartGuideQuality,
                detail: state.lastQualityPercent.map { String(format: Texts_BluetoothPeripheralView.smartGuideQualityFormat, $0) }
            ),
            row(
                id: "smartguide-status",
                title: Texts_BluetoothPeripheralView.smartGuideSensorStatus,
                detail: Texts_BluetoothPeripheralView.smartGuideStatus(state.annunciation),
                detailIndicator: state.annunciation.isClear ? nil : SettingsIndicator(color: Color.orange),
                detailLineLimit: 4
            ),
            row(id: "smartguide-calibration", title: Texts_BluetoothPeripheralView.smartGuideCalibration, detail: calibrationDetail, detailLineLimit: 3),
            row(id: "smartguide-backfill", title: Texts_BluetoothPeripheralView.smartGuideLastBackfill, detail: backfillDetail, detailLineLimit: 3)
        ]

        if state.skippedFaultRecords > 0 {
            rows.append(row(
                id: "smartguide-fault-records",
                title: Texts_BluetoothPeripheralView.smartGuideFaultRecords,
                detail: String(format: Texts_BluetoothPeripheralView.smartGuideFaultRecordsFormat, Int32(state.skippedFaultRecords))
            ))
        }

        rows.append(toggleRow(
            id: "smartguide-write-session-start",
            title: Texts_BluetoothPeripheralView.smartGuideWriteSessionStart,
            isOn: state.writesSessionStart,
            setValue: { [weak self] isOn in
                guard isOn != SmartGuideDeviceStore.load(address: address).writesSessionStart else { return }
                SmartGuideDeviceStore.update(address: address) { $0.writesSessionStart = isOn }
                self?.refresh()
            }
        ))

        rows.append(row(
            id: "smartguide-last-link-problem",
            title: Texts_BluetoothPeripheralView.smartGuideLastLinkProblem,
            detail: problemDetail,
            detailIndicator: state.problem != nil ? SettingsIndicator(color: Color.orange) : nil,
            detailLineLimit: 3
        ))

        return [
            BluetoothPeripheralDetailSection(
                id: "smartguide",
                title: Texts_BluetoothPeripheralView.smartGuideSectionTitle,
                footer: Texts_BluetoothPeripheralView.smartGuideSectionFooter,
                rows: rows
            )
        ]
    }

    /// Status of a Sibionics GS3 China sensor, read from the per-address state the transmitter keeps (no connection needed).
    func makeSibionicsGs3Sections(bluetoothPeripheral: BluetoothPeripheral) -> [BluetoothPeripheralDetailSection] {
        guard bluetoothPeripheral is SibionicsGs3 else { return [] }

        let state = SibionicsGs3DeviceStore.load(address: bluetoothPeripheral.blePeripheral.address)
        let formatter = RelativeDateTimeFormatter()
        let now = Date()

        var lastReadingDetail = Texts_BluetoothPeripheralView.sibionicsGs3WaitingForReading
        if let date = state.lastReadingDate {
            lastReadingDetail = formatter.localizedString(for: date, relativeTo: now)
        }

        var problemDetail = Texts_BluetoothPeripheralView.sibionicsGs3NoLinkProblem
        if let problem = state.problem {
            problemDetail = Texts_BluetoothPeripheralView.sibionicsGs3Problem(problem)
            if let problemDate = state.problemDate {
                problemDetail += " \u{00B7} " + formatter.localizedString(for: problemDate, relativeTo: now)
            }
        }

        let ratedEnd = state.sensorStartDate?.addingTimeInterval(.days(Double(SibionicsGs3Constants.ratedLifetimeDays)))

        let rows = [
            row(id: "sibionicsgs3-name", title: Texts_BluetoothPeripheralView.sibionicsGs3BluetoothName, detail: state.advertisedName),
            row(id: "sibionicsgs3-identity", title: Texts_BluetoothPeripheralView.sibionicsGs3Identity, detail: state.identity.map(SibionicsGs3Identity.format)),
            row(id: "sibionicsgs3-protocol", title: Texts_BluetoothPeripheralView.sibionicsGs3ProtocolVersion, detail: state.usesV2.map { $0 ? "V2" : "V3" }),
            row(id: "sibionicsgs3-start", title: Texts_BluetoothPeripheralView.sibionicsGs3SensorStart, detail: state.sensorStartDate?.formatted()),
            row(id: "sibionicsgs3-rated-end", title: Texts_BluetoothPeripheralView.sibionicsGs3RatedEnd, detail: ratedEnd?.formatted()),
            row(id: "sibionicsgs3-last-reading", title: Texts_BluetoothPeripheralView.sibionicsGs3LastReading, detail: lastReadingDetail),
            row(
                id: "sibionicsgs3-trend",
                title: Texts_BluetoothPeripheralView.sibionicsGs3Trend,
                detail: state.lastTrend.map { Texts_BluetoothPeripheralView.sibionicsGs3TrendName($0) }
            ),
            row(
                id: "sibionicsgs3-last-link-problem",
                title: Texts_BluetoothPeripheralView.sibionicsGs3LastLinkProblem,
                detail: problemDetail,
                detailIndicator: state.problem != nil ? SettingsIndicator(color: Color.orange) : nil,
                detailLineLimit: 3
            )
        ]

        return [
            BluetoothPeripheralDetailSection(
                id: "sibionicsgs3",
                title: Texts_BluetoothPeripheralView.sibionicsGs3SectionTitle,
                footer: Texts_BluetoothPeripheralView.untestedSensorFooter,
                rows: rows
            )
        ]
    }

    /// Status of a Sibionics GS1 Pro sensor, read from the per-address state the transmitter keeps, and the package label
    /// that starting a new sensor needs.
    func makeSibionicsGs1ProSections(bluetoothPeripheral: BluetoothPeripheral) -> [BluetoothPeripheralDetailSection] {
        guard bluetoothPeripheral is SibionicsGs1Pro else { return [] }

        let state = SibionicsGs1ProDeviceStore.load(address: bluetoothPeripheral.blePeripheral.address)
        let formatter = RelativeDateTimeFormatter()
        let now = Date()

        var lastReadingDetail = Texts_BluetoothPeripheralView.sibionicsGs1ProWaitingForReading
        if let date = state.lastReadingDate {
            lastReadingDetail = formatter.localizedString(for: date, relativeTo: now)
        }

        var problemDetail = Texts_BluetoothPeripheralView.sibionicsGs1ProNoLinkProblem
        if let problem = state.problem {
            problemDetail = Texts_BluetoothPeripheralView.sibionicsGs1ProProblem(problem)
            if let problemDate = state.problemDate {
                problemDetail += " \u{00B7} " + formatter.localizedString(for: problemDate, relativeTo: now)
            }
        }

        let start = state.sensorStartDate ?? state.activationDate
        let ratedEnd = start?.addingTimeInterval(.days(Double(SibionicsGs1ProConstants.ratedLifetimeDays)))
        let labelDetail = state.label.map {
            String(format: Texts_BluetoothPeripheralView.sibionicsGs1ProLabelScannedFormat, $0.sensitivityCode)
        } ?? Texts_BluetoothPeripheralView.sibionicsGs1ProLabelNotScanned

        var rows = [
            row(id: "sibionicsgs1pro-name", title: Texts_BluetoothPeripheralView.sibionicsGs1ProBluetoothName, detail: state.advertisedName),
            row(id: "sibionicsgs1pro-identity", title: Texts_BluetoothPeripheralView.sibionicsGs1ProIdentity, detail: state.identity.map(SibionicsGs3Identity.format)),
            row(id: "sibionicsgs1pro-model", title: Texts_BluetoothPeripheralView.sibionicsGs1ProModel, detail: state.model),
            row(
                id: "sibionicsgs1pro-label",
                title: Texts_BluetoothPeripheralView.sibionicsGs1ProLabel,
                detail: labelDetail,
                showsDisclosure: true,
                action: { [weak self] in
                    self?.requestSibionicsGs1ProLabelScan(for: bluetoothPeripheral)
                }
            )
        ]
        if state.label != nil {
            rows.append(row(
                id: "sibionicsgs1pro-label-remove",
                title: Texts_BluetoothPeripheralView.sibionicsGs1ProLabelRemove,
                action: { [weak self] in
                    self?.saveSibionicsGs1ProLabel(nil, for: bluetoothPeripheral)
                }
            ))
        }
        rows.append(contentsOf: [
            row(id: "sibionicsgs1pro-start", title: Texts_BluetoothPeripheralView.sibionicsGs1ProSensorStart, detail: start?.formatted()),
            row(id: "sibionicsgs1pro-rated-end", title: Texts_BluetoothPeripheralView.sibionicsGs1ProRatedEnd, detail: ratedEnd?.formatted()),
            row(id: "sibionicsgs1pro-last-reading", title: Texts_BluetoothPeripheralView.sibionicsGs1ProLastReading, detail: lastReadingDetail),
            row(id: "sibionicsgs1pro-battery", title: Texts_BluetoothPeripheralView.sibionicsGs1ProBattery, detail: state.batteryPercentage.map { "\($0)%" }),
            row(
                id: "sibionicsgs1pro-last-link-problem",
                title: Texts_BluetoothPeripheralView.sibionicsGs1ProLastLinkProblem,
                detail: problemDetail,
                detailIndicator: state.problem != nil ? SettingsIndicator(color: Color.orange) : nil,
                detailLineLimit: 3
            )
        ])

        return [
            BluetoothPeripheralDetailSection(
                id: "sibionicsgs1pro",
                title: Texts_BluetoothPeripheralView.sibionicsGs1ProSectionTitle,
                footer: Texts_BluetoothPeripheralView.untestedSensorFooter,
                rows: rows
            )
        ]
    }

    /// A scanned label lets xDrip start a sensor that was never started, which cannot be undone, so this is asked first.
    func requestSibionicsGs1ProLabelScan(for bluetoothPeripheral: BluetoothPeripheral) {
        pendingAlert = BluetoothPeripheralDetailAlert(
            title: Texts_BluetoothPeripheralView.sibionicsGs1ProLabel,
            message: Texts_BluetoothPeripheralView.sibionicsGs1ProLabelScanMessage,
            primaryButtonTitle: Texts_BluetoothPeripheralView.scan,
            primaryAction: { [weak self] in
                // let the alert close before the camera opens
                DispatchQueue.main.async {
                    self?.sensorLabelScan = SensorLabelScanRequest.sibionicsGs1Pro { label in
                        self?.saveSibionicsGs1ProLabel(label, for: bluetoothPeripheral)
                    }
                }
            },
            secondaryButtonTitle: Texts_Common.Cancel
        )
    }

    /// Stores (or removes) the package label and restarts the link. The label of another sensor is not stored.
    func saveSibionicsGs1ProLabel(_ label: SibionicsGs1ProLabel?, for bluetoothPeripheral: BluetoothPeripheral) {
        let address = bluetoothPeripheral.blePeripheral.address
        if let label {
            let saved = SibionicsGs1ProDeviceStore.load(address: address)
            let name = saved.advertisedName ?? bluetoothPeripheral.blePeripheral.name
            let matches = [saved.advertisedName, bluetoothPeripheral.blePeripheral.name].contains {
                SibionicsGs1ProPolicy.isIdentityVerified(label: label, advertisedName: $0, serialNumber: saved.serialNumber)
            }
            guard matches else {
                pendingAlert = BluetoothPeripheralDetailAlert(
                    title: Texts_Common.warning,
                    message: String(format: Texts_BluetoothPeripheralView.sibionicsGs1ProLabelMismatchFormat, name)
                )
                return
            }
        }
        SibionicsGs1ProDeviceStore.update(address: address) { $0.label = label }
        trace("Sibionics GS1 Pro label %{public}@",
              log: log, category: ConstantsLog.categoryBluetoothPeripheralViewController,
              type: .info, label == nil ? "removed" : "scanned")
        (bluetoothPeripheralManager?.getBluetoothTransmitter(
            for: bluetoothPeripheral,
            createANewOneIfNecesssary: false
        ) as? CGMSibionicsGs1ProTransmitter)?.sensorSetupDidChange()
        refresh()
    }

    /// Status of an Ottai transmitter, read from the per-address state the transmitter keeps, and the sensor
    /// material (keys and coefficients) that the manufacturer's online service would issue (this app does
    /// not use it, the user imports the material).
    func makeOttaiSections(bluetoothPeripheral: BluetoothPeripheral) -> [BluetoothPeripheralDetailSection] {
        guard bluetoothPeripheral is Ottai else { return [] }

        let address = bluetoothPeripheral.blePeripheral.address
        let state = OttaiDeviceStore.load(address: address)
        let materials = OttaiMaterialsStore.load(address: address)
        let formatter = RelativeDateTimeFormatter()
        let now = Date()

        // The same start the transmitter works from: the material's, else the one the stream confirmed.
        var startMs = materials?.activeTimeMs ?? 0
        if startMs <= 0 { startMs = state.pipeline.confirmedActiveTimeMs }
        if startMs <= 0 { startMs = state.pipeline.streamStartMs }
        var sessionStart: Date?
        var expectedEnd: Date?
        if startMs > 0 {
            let lifetimeMs = OttaiConstants.expectedLifetimeMs(
                cloudActiveExpireMs: materials?.activeExpireTimeMs ?? 0,
                acceptedMaxActiveMs: state.activatedMaxActiveMs
            )
            sessionStart = Date(timeIntervalSince1970: Double(startMs) / 1000)
            expectedEnd = Date(timeIntervalSince1970: Double(startMs + lifetimeMs) / 1000)
        }

        var lifetimeDetail: String?
        if state.activatedMaxActiveMs > 0 {
            lifetimeDetail = String(format: Texts_BluetoothPeripheralView.ottaiDaysFormat, Double(state.activatedMaxActiveMs) / 86_400_000)
        }

        var lastReadingDetail = Texts_BluetoothPeripheralView.ottaiWaitingForReading
        if let date = state.lastReadingDate {
            lastReadingDetail = formatter.localizedString(for: date, relativeTo: now)
        }

        var temperatureDetail: String?
        if let temperature = state.lastTemperatureC {
            temperatureDetail = String(format: Texts_BluetoothPeripheralView.ottaiTemperatureFormat, temperature)
        }

        var problemDetail = Texts_BluetoothPeripheralView.ottaiNoLinkProblem
        if let problem = state.problem {
            problemDetail = Texts_BluetoothPeripheralView.ottaiProblem(problem)
            if let problemDate = state.problemDate {
                problemDetail += " \u{00B7} " + formatter.localizedString(for: problemDate, relativeTo: now)
            }
        }

        let statusRows = [
            row(id: "ottai-name", title: Texts_BluetoothPeripheralView.ottaiBluetoothName, detail: state.advertisedName),
            row(
                id: "ottai-sensor-state",
                title: Texts_BluetoothPeripheralView.ottaiSensorState,
                detail: Texts_BluetoothPeripheralView.ottaiSensorStateText(commandStatus: state.commandStatus)
            ),
            row(id: "ottai-session-start", title: Texts_BluetoothPeripheralView.ottaiSessionStart, detail: sessionStart?.formatted()),
            row(id: "ottai-expected-end", title: Texts_BluetoothPeripheralView.ottaiExpectedEnd, detail: expectedEnd?.formatted()),
            row(id: "ottai-lifetime", title: Texts_BluetoothPeripheralView.ottaiLifetimeFromSensor, detail: lifetimeDetail),
            row(id: "ottai-temperature", title: Texts_BluetoothPeripheralView.ottaiTemperature, detail: temperatureDetail),
            row(id: "ottai-last-reading", title: Texts_BluetoothPeripheralView.ottaiLastReading, detail: lastReadingDetail),
            row(
                id: "ottai-last-link-problem",
                title: Texts_BluetoothPeripheralView.ottaiLastLinkProblem,
                detail: problemDetail,
                detailIndicator: state.problem != nil ? SettingsIndicator(color: Color.orange) : nil,
                detailLineLimit: 3
            )
        ]

        var sections = [
            BluetoothPeripheralDetailSection(
                id: "ottai",
                title: Texts_BluetoothPeripheralView.ottaiSectionTitle,
                footer: Texts_BluetoothPeripheralView.untestedSensorFooter,
                rows: statusRows
            )
        ]
        let activationRows = makeOttaiActivationRows(commandStatus: state.commandStatus, bluetoothPeripheral: bluetoothPeripheral)
        if !activationRows.isEmpty {
            sections.append(BluetoothPeripheralDetailSection(id: "ottai-activation", title: nil, rows: activationRows))
        }
        sections.append(BluetoothPeripheralDetailSection(
            id: "ottai-material",
            title: Texts_BluetoothPeripheralView.ottaiMaterialSectionTitle,
            rows: makeOttaiMaterialRows(materials: materials, bluetoothPeripheral: bluetoothPeripheral)
        ))
        return sections
    }

    /// Activation of a sensor that says it needs one, and how the activation asked for goes.
    func makeOttaiActivationRows(commandStatus: Int, bluetoothPeripheral: BluetoothPeripheral) -> [BluetoothPeripheralDetailRow] {
        let status = ottaiTransmitter(for: bluetoothPeripheral)?.activationStatus
        let needsActivation = OttaiConstants.commandNeedsActivation(commandStatus)
        var rows = [BluetoothPeripheralDetailRow]()
        var inProgress = false
        switch status {
        case .waitingForSensor, .writing, .confirming: inProgress = true
        default: break
        }

        if needsActivation && !inProgress {
            rows.append(row(
                id: "ottai-activate",
                title: Texts_BluetoothPeripheralView.ottaiActivate,
                showsDisclosure: true,
                action: { [weak self] in
                    self?.confirmOttaiActivation(for: bluetoothPeripheral)
                }
            ))
        }
        if needsActivation, let wakeRow = makeOttaiNfcWakeRow() {
            rows.append(wakeRow)
        }
        if let status = status {
            rows.append(row(
                id: "ottai-activation-status",
                title: Texts_BluetoothPeripheralView.ottaiActivationRow,
                detail: Texts_BluetoothPeripheralView.ottaiActivationStatusText(status),
                detailLineLimit: 3
            ))
        }
        return rows
    }

    /// Some sensors (sold in China or by Syai) need an NFC tap before they can be activated.
    func makeOttaiNfcWakeRow() -> BluetoothPeripheralDetailRow? {
        guard OttaiNfcWake.isAvailable else { return nil }
        return row(
            id: "ottai-nfc-wake",
            title: Texts_BluetoothPeripheralView.ottaiNfcWake,
            showsDisclosure: true,
            action: {
                OttaiNfcWake.shared.wake()
            }
        )
    }

    /// An activation cannot be undone, so it asks first.
    func confirmOttaiActivation(for bluetoothPeripheral: BluetoothPeripheral) {
        pendingAlert = BluetoothPeripheralDetailAlert(
            title: Texts_BluetoothPeripheralView.ottaiActivateConfirmTitle,
            message: Texts_BluetoothPeripheralView.ottaiActivateConfirmMessage,
            primaryButtonTitle: Texts_BluetoothPeripheralView.ottaiActivateConfirmButton,
            primaryAction: { [weak self] in
                guard let self = self else { return }
                if self.ottaiTransmitter(for: bluetoothPeripheral) == nil {
                    self.bluetoothPeripheralManager?.connect(to: bluetoothPeripheral)
                }
                self.ottaiTransmitter(for: bluetoothPeripheral)?.activateSensor { [weak self] in
                    self?.refresh()
                }
                self.refresh()
            },
            secondaryButtonTitle: Texts_Common.Cancel
        )
    }

    func ottaiTransmitter(for bluetoothPeripheral: BluetoothPeripheral) -> CGMOttaiTransmitter? {
        return bluetoothPeripheralManager?.getBluetoothTransmitter(
            for: bluetoothPeripheral,
            createANewOneIfNecesssary: false
        ) as? CGMOttaiTransmitter
    }

    /// While adding an Ottai sensor: the material the first connection will be checked against.
    func makeOttaiMaterialAddSection() -> BluetoothPeripheralDetailSection {
        var rows = makeOttaiMaterialRows(materials: OttaiMaterialsStore.loadPending(), bluetoothPeripheral: nil)
        if let wakeRow = makeOttaiNfcWakeRow() {
            rows.append(wakeRow)
        }
        return BluetoothPeripheralDetailSection(
            id: "ottai-material",
            title: Texts_BluetoothPeripheralView.ottaiMaterialSectionTitle,
            footer: Texts_BluetoothPeripheralView.ottaiMaterialAddFooter,
            rows: rows
        )
    }

    /// The import and remove rows, for a stored sensor (`bluetoothPeripheral`) or the pending material of
    /// the add screen (nil).
    func makeOttaiMaterialRows(materials: OttaiMaterials?, bluetoothPeripheral: BluetoothPeripheral?) -> [BluetoothPeripheralDetailRow] {
        var materialDetail = Texts_BluetoothPeripheralView.ottaiMaterialMissing
        if let materials = materials {
            materialDetail = String(format: Texts_BluetoothPeripheralView.ottaiMaterialImportedFormat, materials.sensorId)
        }

        var rows = [
            row(id: "ottai-material-state", title: Texts_BluetoothPeripheralView.ottaiMaterialRow, detail: materialDetail),
            row(
                id: "ottai-material-import",
                title: Texts_BluetoothPeripheralView.ottaiMaterialImport,
                showsDisclosure: true,
                action: { [weak self] in
                    self?.importOttaiMaterialsFromClipboard(for: bluetoothPeripheral)
                }
            )
        ]
        if materials != nil {
            rows.append(row(
                id: "ottai-material-remove",
                title: Texts_BluetoothPeripheralView.ottaiMaterialRemove,
                showsDisclosure: true,
                action: { [weak self] in
                    self?.confirmOttaiMaterialRemoval(for: bluetoothPeripheral)
                }
            ))
        }
        return rows
    }

    /// Reads the sensor material JSON (the portable form JugglucoNG exports) from the clipboard and keeps it in
    /// the Keychain, for the sensor of the device screen or, while adding, as the pending material.
    func importOttaiMaterialsFromClipboard(for bluetoothPeripheral: BluetoothPeripheral?) {
        let title = Texts_BluetoothPeripheralView.ottaiImportTitle

        guard let text = UIPasteboard.general.string,
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            pendingAlert = BluetoothPeripheralDetailAlert(title: title, message: Texts_BluetoothPeripheralView.ottaiImportClipboardEmpty)
            return
        }

        let parsed = OttaiMaterials.parse(json: text)
        guard let materials = parsed.materials else {
            let message = parsed.failure.map { Texts_BluetoothPeripheralView.ottaiImportFailure($0) } ?? Texts_BluetoothPeripheralView.ottaiImportNotJson
            pendingAlert = BluetoothPeripheralDetailAlert(title: title, message: message)
            return
        }

        let saved: Bool
        if let bluetoothPeripheral = bluetoothPeripheral {
            saved = OttaiMaterialsStore.save(materials, address: bluetoothPeripheral.blePeripheral.address)
        } else {
            saved = OttaiMaterialsStore.savePending(materials)
        }
        guard saved else {
            pendingAlert = BluetoothPeripheralDetailAlert(title: title, message: Texts_BluetoothPeripheralView.ottaiImportSaveFailed)
            return
        }

        var message = bluetoothPeripheral == nil ? Texts_BluetoothPeripheralView.ottaiImportDoneAdding : Texts_BluetoothPeripheralView.ottaiImportDoneDevice
        if !materials.canAuthenticateAndCompute {
            message += Texts_BluetoothPeripheralView.ottaiImportNoExpression
        }
        if let bluetoothPeripheral = bluetoothPeripheral {
            notifyOttaiTransmitterOfMaterialChange(for: bluetoothPeripheral, removed: false)
        }

        pendingAlert = BluetoothPeripheralDetailAlert(title: title, message: message)
        refresh()
    }

    func confirmOttaiMaterialRemoval(for bluetoothPeripheral: BluetoothPeripheral?) {
        pendingAlert = BluetoothPeripheralDetailAlert(
            title: Texts_BluetoothPeripheralView.ottaiRemoveConfirmTitle,
            message: Texts_BluetoothPeripheralView.ottaiRemoveConfirmMessage,
            primaryButtonTitle: Texts_BluetoothPeripheralView.ottaiMaterialRemove,
            primaryAction: { [weak self] in
                guard let self = self else { return }
                if let bluetoothPeripheral = bluetoothPeripheral {
                    OttaiMaterialsStore.clear(address: bluetoothPeripheral.blePeripheral.address)
                    self.notifyOttaiTransmitterOfMaterialChange(for: bluetoothPeripheral, removed: true)
                } else {
                    OttaiMaterialsStore.clearPending()
                }
                self.refresh()
            },
            secondaryButtonTitle: Texts_Common.Cancel
        )
    }

    /// The transmitter keeps its own copy of the persisted state, so it applies the change itself.
    func notifyOttaiTransmitterOfMaterialChange(for bluetoothPeripheral: BluetoothPeripheral, removed: Bool) {
        if let transmitter = ottaiTransmitter(for: bluetoothPeripheral) {
            transmitter.sensorMaterialsDidChange(removed: removed)
        } else if !removed {
            // no transmitter yet: creating one connects to the stored address
            bluetoothPeripheralManager?.connect(to: bluetoothPeripheral)
        }
    }

    /// Status of an MQ / Glutec transmitter, read from the per-address state the transmitter keeps, and the
    /// algorithm inputs the manufacturer's online service would supply (this app does not use it).
    func makeMQSections(bluetoothPeripheral: BluetoothPeripheral) -> [BluetoothPeripheralDetailSection] {
        guard bluetoothPeripheral is MQ else { return [] }

        let address = bluetoothPeripheral.blePeripheral.address
        let state = MQDeviceStore.load(address: address)
        let configuration = MQConfigurationStore.load(address: address)
        let tracker = state.tracker
        let now = Date()

        var sessionStart: Date?
        if tracker.sensorStartAtMs > 0 {
            sessionStart = Date(timeIntervalSince1970: Double(tracker.sensorStartAtMs) / 1000)
        }
        // The rated life is advisory: the transmitter decides when the session ends.
        let expectedEndMs = tracker.officialEndMs()
        var expectedEnd: Date?
        if expectedEndMs > 0 {
            expectedEnd = Date(timeIntervalSince1970: Double(expectedEndMs) / 1000)
        }

        var lastReadingDetail = Texts_BluetoothPeripheralView.mqWaitingForReading
        if let date = state.lastReadingDate {
            lastReadingDetail = RelativeDateTimeFormatter().localizedString(for: date, relativeTo: now)
        }

        var calculationDetail = Texts_BluetoothPeripheralView.mqCalculationNeedsInput
        if tracker.hasSlope {
            calculationDetail = String(format: Texts_BluetoothPeripheralView.mqSlopeFormat, MQAlgorithm.decimalParameter(tracker.kValue))
        } else if configuration.hasUsableSeed {
            calculationDetail = Texts_BluetoothPeripheralView.mqCalculationFromSensitivity
        }

        var problemDetail = Texts_BluetoothPeripheralView.mqNoLinkProblem
        if let problem = state.problem {
            problemDetail = Texts_BluetoothPeripheralView.mqProblem(problem)
            if let problemDate = state.problemDate {
                problemDetail += " \u{00B7} " + RelativeDateTimeFormatter().localizedString(for: problemDate, relativeTo: now)
            }
        }

        let statusRows = [
            row(id: "mq-name", title: Texts_BluetoothPeripheralView.mqBluetoothName, detail: state.advertisedName),
            row(id: "mq-session-start", title: Texts_BluetoothPeripheralView.mqSessionStart, detail: sessionStart?.formatted()),
            row(id: "mq-expected-end", title: Texts_BluetoothPeripheralView.mqExpectedEnd, detail: expectedEnd?.formatted()),
            row(
                id: "mq-packet",
                title: Texts_BluetoothPeripheralView.mqPacketNumber,
                detail: tracker.lastObservedPacketIndex >= 0 ? String(tracker.lastObservedPacketIndex) : nil
            ),
            row(
                id: "mq-battery",
                title: Texts_BluetoothPeripheralView.mqBattery,
                detail: tracker.lastBatteryRaw >= 0 ? String(tracker.lastBatteryRaw) : nil
            ),
            row(id: "mq-last-reading", title: Texts_BluetoothPeripheralView.mqLastReading, detail: lastReadingDetail),
            row(id: "mq-calculation", title: Texts_BluetoothPeripheralView.mqCalculation, detail: calculationDetail, detailLineLimit: 3),
            row(
                id: "mq-last-link-problem",
                title: Texts_BluetoothPeripheralView.mqLastLinkProblem,
                detail: problemDetail,
                detailIndicator: state.problem != nil ? SettingsIndicator(color: Color.orange) : nil
            )
        ]

        let sensitivityDetail = configuration.sensitivity.map { MQInputText.format($0) } ?? Texts_BluetoothPeripheralView.mqSensitivityNotSet

        let inputRows = [
            row(
                id: "mq-sensitivity",
                title: Texts_BluetoothPeripheralView.mqSensitivity,
                detail: sensitivityDetail,
                showsDisclosure: true,
                action: { [weak self] in
                    self?.requestMQSensitivity(for: bluetoothPeripheral)
                }
            ),
            row(
                id: "mq-sensitivity-scale",
                title: Texts_BluetoothPeripheralView.mqSensitivityScale,
                detail: Texts_BluetoothPeripheralView.mqSensitivityScaleTitle(configuration.scale),
                showsDisclosure: true,
                action: { [weak self] in
                    self?.requestMQSensitivityScale(for: bluetoothPeripheral)
                }
            ),
            row(
                id: "mq-algorithm-version",
                title: Texts_BluetoothPeripheralView.mqAlgorithmVersion,
                detail: String(format: Texts_BluetoothPeripheralView.mqAlgorithmVersionFormat, Int32(configuration.algorithmVersion)),
                showsDisclosure: true,
                action: { [weak self] in
                    self?.requestMQAlgorithmVersion(for: bluetoothPeripheral)
                }
            ),
            row(
                id: "mq-packages",
                title: Texts_BluetoothPeripheralView.mqPackages,
                detail: String(configuration.packages),
                showsDisclosure: true,
                action: { [weak self] in
                    self?.requestMQPackages(for: bluetoothPeripheral)
                }
            ),
            row(
                id: "mq-multiplier",
                title: Texts_BluetoothPeripheralView.mqMultiplier,
                detail: MQInputText.format(configuration.multiplier),
                showsDisclosure: true,
                action: { [weak self] in
                    self?.requestMQMultiplier(for: bluetoothPeripheral)
                }
            ),
            row(
                id: "mq-reset",
                title: Texts_BluetoothPeripheralView.mqReset,
                showsDisclosure: true,
                action: { [weak self] in
                    self?.confirmMQReset(for: bluetoothPeripheral)
                }
            )
        ]

        return [
            BluetoothPeripheralDetailSection(
                id: "mq",
                title: Texts_BluetoothPeripheralView.mqSectionTitle,
                footer: Texts_BluetoothPeripheralView.mqSectionFooter,
                rows: statusRows
            ),
            BluetoothPeripheralDetailSection(
                id: "mq-inputs",
                title: Texts_BluetoothPeripheralView.mqInputsTitle,
                footer: Texts_BluetoothPeripheralView.mqInputsFooter,
                rows: inputRows
            )
        ]
    }

    /// Factory sensitivity typed by hand; empty removes it. The scale decides whether it is used.
    func requestMQSensitivity(for bluetoothPeripheral: BluetoothPeripheral) {
        let address = bluetoothPeripheral.blePeripheral.address
        func isAccepted(_ text: String) -> Bool {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { return true }
            guard let value = MQInputText.decimal(trimmed) else { return false }
            return MQConfiguration.sensitivityRange.contains(value)
        }
        presentTextEntryView(BluetoothPeripheralTextEntry(
            title: Texts_BluetoothPeripheralView.mqSensitivity,
            message: Texts_BluetoothPeripheralView.mqSensitivityMessage,
            keyboardType: .decimalPad,
            text: MQConfigurationStore.load(address: address).sensitivity.map { MQInputText.format($0) },
            placeholder: "2.93",
            actionTitle: Texts_Common.Ok,
            cancelTitle: Texts_Common.Cancel,
            actionHandler: { [weak self] text in
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                let value: Float? = trimmed.isEmpty ? nil : MQInputText.decimal(trimmed)
                MQConfigurationStore.update(address: address) { $0.sensitivity = value }
                self?.refresh()
            },
            actionIsEnabled: { text in
                isAccepted(text)
            },
            inputValidator: { text in
                isAccepted(text) ? nil : Texts_BluetoothPeripheralView.mqSensitivityMessage
            }
        ))
    }

    func requestMQSensitivityScale(for bluetoothPeripheral: BluetoothPeripheral) {
        let address = bluetoothPeripheral.blePeripheral.address
        let scales = MQSensitivityScale.allCases
        presentSelectionListView(BluetoothPeripheralSelectionList(
            title: Texts_BluetoothPeripheralView.mqSensitivityScale,
            explanation: Texts_BluetoothPeripheralView.mqSensitivityScaleMessage,
            data: scales.map { Texts_BluetoothPeripheralView.mqSensitivityScaleTitle($0) },
            selectedRow: scales.firstIndex(of: MQConfigurationStore.load(address: address).scale)
        ) { [weak self] index in
            guard scales.indices.contains(index) else { return }
            MQConfigurationStore.update(address: address) { $0.scale = scales[index] }
            self?.refresh()
        })
    }

    func requestMQAlgorithmVersion(for bluetoothPeripheral: BluetoothPeripheral) {
        let address = bluetoothPeripheral.blePeripheral.address
        let versions = MQConfiguration.algorithmVersions
        presentSelectionListView(BluetoothPeripheralSelectionList(
            title: Texts_BluetoothPeripheralView.mqAlgorithmVersion,
            data: versions.map { String(format: Texts_BluetoothPeripheralView.mqAlgorithmVersionFormat, Int32($0)) },
            selectedRow: versions.firstIndex(of: MQConfigurationStore.load(address: address).algorithmVersion)
        ) { [weak self] index in
            guard versions.indices.contains(index) else { return }
            MQConfigurationStore.update(address: address) { $0.algorithmVersion = versions[index] }
            self?.refresh()
        })
    }

    func requestMQPackages(for bluetoothPeripheral: BluetoothPeripheral) {
        let address = bluetoothPeripheral.blePeripheral.address
        func isAccepted(_ text: String) -> Bool {
            guard let value = MQInputText.integer(text) else { return false }
            return MQConfiguration.packagesRange.contains(value)
        }
        presentTextEntryView(BluetoothPeripheralTextEntry(
            title: Texts_BluetoothPeripheralView.mqPackages,
            message: Texts_BluetoothPeripheralView.mqPackagesMessage,
            keyboardType: .numberPad,
            text: String(MQConfigurationStore.load(address: address).packages),
            placeholder: String(MQConstants.algoDefaultPackages),
            actionTitle: Texts_Common.Ok,
            cancelTitle: Texts_Common.Cancel,
            actionHandler: { [weak self] text in
                guard let value = MQInputText.integer(text), MQConfiguration.packagesRange.contains(value) else { return }
                MQConfigurationStore.update(address: address) { $0.packages = value }
                self?.refresh()
            },
            actionIsEnabled: { text in
                isAccepted(text)
            },
            inputValidator: { text in
                isAccepted(text) ? nil : Texts_BluetoothPeripheralView.mqPackagesMessage
            }
        ))
    }

    func requestMQMultiplier(for bluetoothPeripheral: BluetoothPeripheral) {
        let address = bluetoothPeripheral.blePeripheral.address
        func isAccepted(_ text: String) -> Bool {
            guard let value = MQInputText.decimal(text) else { return false }
            return MQConfiguration.multiplierRange.contains(value)
        }
        presentTextEntryView(BluetoothPeripheralTextEntry(
            title: Texts_BluetoothPeripheralView.mqMultiplier,
            message: Texts_BluetoothPeripheralView.mqMultiplierMessage,
            keyboardType: .decimalPad,
            text: MQInputText.format(MQConfigurationStore.load(address: address).multiplier),
            placeholder: MQInputText.format(Float(MQConstants.algoDefaultMultiplier)),
            actionTitle: Texts_Common.Ok,
            cancelTitle: Texts_Common.Cancel,
            actionHandler: { [weak self] text in
                guard let value = MQInputText.decimal(text), MQConfiguration.multiplierRange.contains(value) else { return }
                MQConfigurationStore.update(address: address) { $0.multiplier = value }
                self?.refresh()
            },
            actionIsEnabled: { text in
                isAccepted(text)
            },
            inputValidator: { text in
                isAccepted(text) ? nil : Texts_BluetoothPeripheralView.mqMultiplierMessage
            }
        ))
    }

    func confirmMQReset(for bluetoothPeripheral: BluetoothPeripheral) {
        pendingAlert = BluetoothPeripheralDetailAlert(
            title: Texts_BluetoothPeripheralView.mqResetConfirmTitle,
            message: Texts_BluetoothPeripheralView.mqResetConfirmMessage,
            primaryButtonTitle: Texts_BluetoothPeripheralView.mqReset,
            primaryAction: { [weak self] in
                guard let self = self else { return }
                let transmitter = self.bluetoothPeripheralManager?.getBluetoothTransmitter(
                    for: bluetoothPeripheral,
                    createANewOneIfNecesssary: false
                ) as? CGMMQTransmitter
                // The alert view clears `pendingAlert` right after this action, so the result is
                // shown on the next turn of the main queue.
                guard let mqTransmitter = transmitter else {
                    DispatchQueue.main.async { [weak self] in
                        self?.pendingAlert = BluetoothPeripheralDetailAlert(
                            title: Texts_BluetoothPeripheralView.mqReset,
                            message: Texts_BluetoothPeripheralView.mqResetNotSent
                        )
                    }
                    return
                }
                mqTransmitter.resetSensor { [weak self] sent in
                    DispatchQueue.main.async { [weak self] in
                        self?.pendingAlert = BluetoothPeripheralDetailAlert(
                            title: Texts_BluetoothPeripheralView.mqReset,
                            message: sent ? Texts_BluetoothPeripheralView.mqResetSent : Texts_BluetoothPeripheralView.mqResetNotSent
                        )
                        self?.refresh()
                    }
                }
            },
            secondaryButtonTitle: Texts_Common.Cancel
        )
    }

    func makeLibreBridgeRows(
        idPrefix: String,
        sensorType: String?,
        sensorSerialNumber: String?,
        sensorState: String?,
        batteryLevel: Int,
        firmware: String?,
        hardware: String?
    ) -> [BluetoothPeripheralDetailRow] {
        let historyAction = batteryHistoryAction(requireExistingHistory: true)

        var rows = [
            row(id: "\(idPrefix)-sensor-type", title: Texts_BluetoothPeripheralView.sensorType, detail: sensorType),
            row(
                id: "\(idPrefix)-sensor-serial-number",
                title: Texts_BluetoothPeripheralView.sensorSerialNumber,
                detail: sensorSerialNumber,
                showsDisclosure: sensorSerialNumber != nil && sensorSerialNumber != Texts_Common.unknown,
                isEnabled: sensorSerialNumber != nil && sensorSerialNumber != Texts_Common.unknown,
                action: { [weak self] in
                    self?.showInfo(title: Texts_HomeView.info, message: sensorSerialNumber.map { Texts_BluetoothPeripheralView.sensorSerialNumber + " " + $0 })
                }
            ),
            row(id: "\(idPrefix)-sensor-state", title: Texts_Common.sensorStatus, detail: sensorState),
            row(
                id: "\(idPrefix)-battery-level",
                title: Texts_BluetoothPeripheralsView.batteryLevel,
                detail: batteryLevel > 0 ? batteryLevel.description + " %" : "",
                detailSymbol: batterySymbol(percent: batteryLevel),
                showsDisclosure: historyAction != nil,
                action: historyAction
            )
        ]

        rows.append(contentsOf: [
            row(
                id: "\(idPrefix)-firmware",
                title: Texts_Common.firmware,
                detail: firmware,
                showsDisclosure: firmware != nil,
                isEnabled: firmware != nil,
                action: { [weak self] in
                    self?.showInfo(title: Texts_HomeView.info, message: firmware.map { Texts_Common.firmware + ": " + $0 })
                }
            ),
            row(
                id: "\(idPrefix)-hardware",
                title: Texts_Common.hardware,
                detail: hardware,
                showsDisclosure: hardware != nil,
                isEnabled: hardware != nil,
                action: { [weak self] in
                    self?.showInfo(title: Texts_HomeView.info, message: hardware.map { Texts_Common.hardware + ": " + $0 })
                }
            )
        ])
        return rows
    }
}

private struct BluetoothPeripheralScanPreparationNotice {
    let title: String
    let message: String
}

private extension BluetoothPeripheralType {
    var scanPreparationNotice: BluetoothPeripheralScanPreparationNotice? {
        switch self {
        case .Libre2Type, .Libre2Gen2Type:
            return BluetoothPeripheralScanPreparationNotice(
                title: Texts_BluetoothPeripheralView.libre2ScanNoticeTitle,
                message: Texts_BluetoothPeripheralView.libre2ScanNoticeMessage
            )

        case .MedtrumTouchCareNanoType:
            return BluetoothPeripheralScanPreparationNotice(
                title: Texts_BluetoothPeripheralView.medtrumNanoPumpScanNoticeTitle,
                message: Texts_BluetoothPeripheralView.medtrumNanoPumpScanNoticeMessage
            )

        case .iCanType:
            return BluetoothPeripheralScanPreparationNotice(
                title: Texts_BluetoothPeripheralView.iCanScanNoticeTitle,
                message: Texts_BluetoothPeripheralView.iCanScanNoticeMessage
            )

        case .aiDexType:
            return BluetoothPeripheralScanPreparationNotice(
                title: Texts_BluetoothPeripheralView.aiDexScanNoticeTitle,
                message: Texts_BluetoothPeripheralView.aiDexScanNoticeMessage
            )

        case .anytimeType:
            return BluetoothPeripheralScanPreparationNotice(
                title: Texts_BluetoothPeripheralView.anytimeScanNoticeTitle,
                message: Texts_BluetoothPeripheralView.anytimeScanNoticeMessage
            )

        case .mqType:
            return BluetoothPeripheralScanPreparationNotice(
                title: Texts_BluetoothPeripheralView.mqScanNoticeTitle,
                message: Texts_BluetoothPeripheralView.mqScanNoticeMessage
            )

        case .ottaiType:
            return BluetoothPeripheralScanPreparationNotice(
                title: Texts_BluetoothPeripheralView.ottaiScanNoticeTitle,
                message: Texts_BluetoothPeripheralView.ottaiScanNoticeMessage
            )

        case .careSensAirType:
            return BluetoothPeripheralScanPreparationNotice(
                title: Texts_BluetoothPeripheralView.caresensAirScanNoticeTitle,
                message: Texts_BluetoothPeripheralView.caresensAirScanNoticeMessage
            )

        case .smartGuideType:
            return BluetoothPeripheralScanPreparationNotice(
                title: Texts_BluetoothPeripheralView.smartGuideScanNoticeTitle,
                message: Texts_BluetoothPeripheralView.smartGuideScanNoticeMessage
            )

        case .sibionicsGs3ChinaType:
            return BluetoothPeripheralScanPreparationNotice(
                title: Texts_BluetoothPeripheralView.sibionicsGs3ScanNoticeTitle,
                message: Texts_BluetoothPeripheralView.sibionicsGs3ScanNoticeMessage
            )

        case .sibionicsGs1ProType:
            return BluetoothPeripheralScanPreparationNotice(
                title: Texts_BluetoothPeripheralView.sibionicsGs1ProScanNoticeTitle,
                message: Texts_BluetoothPeripheralView.sibionicsGs1ProScanNoticeMessage
            )

        default:
            return nil
        }
    }
}

// MARK: - M5Stack / M5StickC

private extension BluetoothPeripheralDetailState {
    func makeM5StackSections(bluetoothPeripheral: BluetoothPeripheral, includesSpecificM5StackSection: Bool) -> [BluetoothPeripheralDetailSection] {
        guard let m5Stack = bluetoothPeripheral as? M5Stack else { return [] }

        var sections = [
            BluetoothPeripheralDetailSection(
                id: "m5-common",
                title: "M5",
                rows: makeM5CommonRows(m5Stack: m5Stack, isM5StickC: !includesSpecificM5StackSection)
            )
        ]

        if includesSpecificM5StackSection {
            sections.append(BluetoothPeripheralDetailSection(
                id: "m5-stack-specific",
                title: "M5Stack",
                rows: makeM5StackSpecificRows(m5Stack: m5Stack)
            ))
        }

        return sections
    }

    func makeM5CommonRows(m5Stack: M5Stack, isM5StickC: Bool) -> [BluetoothPeripheralDetailRow] {
        [
            row(
                id: "m5-help",
                title: isM5StickC ? Texts_M5StackView.m5StickCSoftWhereHelpCellText : Texts_M5StackView.m5StackSoftWhereHelpCellText,
                showsDisclosure: true,
                action: { [weak self] in
                    let url = isM5StickC ? ConstantsM5Stack.githubURLM5StickC : ConstantsM5Stack.githubURLM5Stack
                    self?.showInfo(title: Texts_HomeView.info, message: Texts_M5StackView.m5StackSoftWareHelpText + " " + url)
                }
            ),
            row(id: "m5-password", title: Texts_Common.password, detail: m5Stack.blepassword),
            row(
                id: "m5-text-color",
                title: Texts_SettingsView.m5StackTextColor,
                detail: m5TextColorText(m5Stack: m5Stack),
                showsDisclosure: true,
                action: { [weak self] in
                    self?.requestM5TextColor(m5Stack: m5Stack)
                }
            ),
            row(
                id: "m5-background-color",
                title: Texts_SettingsView.m5StackbackGroundColor,
                detail: m5BackgroundColorText(m5Stack: m5Stack),
                showsDisclosure: true,
                action: { [weak self] in
                    self?.requestM5BackgroundColor(m5Stack: m5Stack)
                }
            ),
            row(
                id: "m5-rotation",
                title: Texts_SettingsView.m5StackRotation,
                detail: m5StackRotationStrings[Int(m5Stack.rotation)],
                showsDisclosure: true,
                action: { [weak self] in
                    self?.requestM5Rotation(m5Stack: m5Stack)
                }
            )
        ]
    }

    func makeM5StackSpecificRows(m5Stack: M5Stack) -> [BluetoothPeripheralDetailRow] {
        let historyAction = batteryHistoryAction(requireExistingHistory: true)

        var rows = [
            row(
                id: "m5-battery-level",
                title: Texts_BluetoothPeripheralsView.batteryLevel,
                detail: m5Stack.batteryLevel > 0 ? m5Stack.batteryLevel.description + " %" : "",
                detailSymbol: batterySymbol(percent: m5Stack.batteryLevel),
                showsDisclosure: historyAction != nil,
                action: historyAction
            )
        ]

        rows.append(contentsOf: [
            row(
                id: "m5-brightness",
                title: Texts_SettingsView.m5StackBrightness,
                detail: m5StackBrightnessStrings[Int(m5Stack.brightness / 10)],
                showsDisclosure: true,
                action: { [weak self] in
                    self?.requestM5Brightness(m5Stack: m5Stack)
                }
            ),
            row(
                id: "m5-power-off",
                title: Texts_M5StackView.powerOff,
                showsDisclosure: true,
                action: { [weak self] in
                    self?.requestM5PowerOff(m5Stack: m5Stack)
                }
            )
        ])
        return rows
    }

    func m5TextColorText(m5Stack: M5Stack) -> String {
        if let textColor = M5StackColor(forUInt16: UInt16(m5Stack.textcolor)) {
            return textColor.description
        }

        return UserDefaults.standard.m5StackTextColor?.description ?? ConstantsM5Stack.defaultTextColor.description
    }

    func m5BackgroundColorText(m5Stack: M5Stack) -> String {
        M5StackColor(forUInt16: UInt16(m5Stack.backGroundColor))?.description ?? ConstantsM5Stack.defaultBackGroundColor.description
    }

    func requestM5TextColor(m5Stack: M5Stack) {
        let colors = M5StackColor.allCases
        let data = colors.map { $0.description }
        let selectedRow = M5StackColor(forUInt16: UInt16(m5Stack.textcolor)).flatMap { data.firstIndex(of: $0.description) } ?? UserDefaults.standard.m5StackTextColor.flatMap { data.firstIndex(of: $0.description) }

        presentSelectionListView(BluetoothPeripheralSelectionList(title: Texts_SettingsView.m5StackTextColor, data: data, selectedRow: selectedRow) { [weak self] index in
            self?.setM5TextColor(colors[index], selectedRow: selectedRow, selectedIndex: index, m5Stack: m5Stack)
        })
    }

    func requestM5BackgroundColor(m5Stack: M5Stack) {
        let colors = M5StackColor.allCases
        let data = colors.map { $0.description }
        let selectedRow = M5StackColor(forUInt16: UInt16(m5Stack.backGroundColor)).flatMap { data.firstIndex(of: $0.description) } ?? data.firstIndex(of: ConstantsM5Stack.defaultBackGroundColor.description)

        presentSelectionListView(BluetoothPeripheralSelectionList(title: Texts_SettingsView.m5StackbackGroundColor, data: data, selectedRow: selectedRow) { [weak self] index in
            self?.setM5BackgroundColor(colors[index], selectedRow: selectedRow, selectedIndex: index, m5Stack: m5Stack)
        })
    }

    func requestM5Rotation(m5Stack: M5Stack) {
        let selectedRow = Int(m5Stack.rotation)

        presentSelectionListView(BluetoothPeripheralSelectionList(title: Texts_SettingsView.m5StackRotation, data: m5StackRotationStrings, selectedRow: selectedRow) { [weak self] index in
            self?.setM5Rotation(index, selectedRow: selectedRow, m5Stack: m5Stack)
        })
    }

    func requestM5Brightness(m5Stack: M5Stack) {
        let selectedRow = Int(m5Stack.brightness / 10)

        presentSelectionListView(BluetoothPeripheralSelectionList(title: Texts_SettingsView.m5StackBrightness, data: m5StackBrightnessStrings, selectedRow: selectedRow) { [weak self] index in
            self?.setM5Brightness(index, selectedRow: selectedRow, m5Stack: m5Stack)
        })
    }

    func requestM5PowerOff(m5Stack: M5Stack) {
        guard let m5StackBluetoothTransmitter = bluetoothPeripheralManager?.getBluetoothTransmitter(for: m5Stack, createANewOneIfNecesssary: false) as? M5StackBluetoothTransmitter,
              m5StackBluetoothTransmitter.getConnectionStatus() == .connected
        else {
            pendingAlert = BluetoothPeripheralDetailAlert(title: Texts_Common.warning, message: Texts_M5StackView.deviceMustBeConnectedToPowerOff)
            return
        }

        pendingAlert = BluetoothPeripheralDetailAlert(
            title: Texts_M5StackView.powerOffConfirm,
            message: "",
            primaryButtonTitle: Texts_Common.Ok,
            primaryAction: {
                _ = m5StackBluetoothTransmitter.powerOff()
            },
            secondaryButtonTitle: Texts_Common.Cancel
        )
    }

    func setM5TextColor(_ color: M5StackColor, selectedRow: Int?, selectedIndex: Int, m5Stack: M5Stack) {
        guard selectedIndex != selectedRow else { return }

        m5Stack.textcolor = Int32(color.rawValue)

        if let m5StackBluetoothTransmitter = bluetoothPeripheralManager?.getBluetoothTransmitter(for: m5Stack, createANewOneIfNecesssary: false) as? M5StackBluetoothTransmitter,
           m5StackBluetoothTransmitter.writeTextColor(textColor: color) {
            refresh()
        } else {
            m5Stack.blePeripheral.parameterUpdateNeededAtNextConnect = true
            refresh()
        }
    }

    func setM5BackgroundColor(_ color: M5StackColor, selectedRow: Int?, selectedIndex: Int, m5Stack: M5Stack) {
        guard selectedIndex != selectedRow else { return }

        m5Stack.backGroundColor = Int32(color.rawValue)

        if let m5StackBluetoothTransmitter = bluetoothPeripheralManager?.getBluetoothTransmitter(for: m5Stack, createANewOneIfNecesssary: false) as? M5StackBluetoothTransmitter,
           m5StackBluetoothTransmitter.writeBackGroundColor(backGroundColor: color) {
            refresh()
        } else {
            m5Stack.blePeripheral.parameterUpdateNeededAtNextConnect = true
            refresh()
        }
    }

    func setM5Rotation(_ rotation: Int, selectedRow: Int?, m5Stack: M5Stack) {
        guard rotation != selectedRow else { return }

        m5Stack.rotation = Int32(UInt16(rotation))

        if let m5StackBluetoothTransmitter = bluetoothPeripheralManager?.getBluetoothTransmitter(for: m5Stack, createANewOneIfNecesssary: false) as? M5StackBluetoothTransmitter,
           m5StackBluetoothTransmitter.writeRotation(rotation: rotation) {
            refresh()
        } else {
            m5Stack.blePeripheral.parameterUpdateNeededAtNextConnect = true
            refresh()
        }
    }

    func setM5Brightness(_ brightnessIndex: Int, selectedRow: Int?, m5Stack: M5Stack) {
        guard brightnessIndex != selectedRow else { return }

        m5Stack.brightness = Int16(brightnessIndex * 10)

        if let m5StackBluetoothTransmitter = bluetoothPeripheralManager?.getBluetoothTransmitter(for: m5Stack, createANewOneIfNecesssary: false) as? M5StackBluetoothTransmitter,
           m5StackBluetoothTransmitter.writeBrightness(brightness: brightnessIndex * 10) {
            refresh()
        } else {
            m5Stack.blePeripheral.parameterUpdateNeededAtNextConnect = true
            refresh()
        }
    }

}

// MARK: - Delegate Wiring

private extension BluetoothPeripheralDetailState {
    func configureTransmitterDelegates() {
        guard let bluetoothPeripheral = bluetoothPeripheral,
              let bluetoothTransmitter = bluetoothPeripheralManager?.getBluetoothTransmitter(for: bluetoothPeripheral, createANewOneIfNecesssary: false)
        else {
            return
        }

        bluetoothTransmitter.bluetoothTransmitterDelegate = self
        configureSpecificDelegate(for: bluetoothTransmitter)
    }

    func configureSpecificDelegate(for bluetoothTransmitter: BluetoothTransmitter) {
        if let m5StackBluetoothTransmitter = bluetoothTransmitter as? M5StackBluetoothTransmitter {
            m5StackBluetoothTransmitter.m5StackBluetoothTransmitterDelegate = self
            _ = m5StackBluetoothTransmitter.readBatteryLevel()
        } else if let cGMG5Transmitter = bluetoothTransmitter as? CGMG5Transmitter {
            cGMG5Transmitter.cGMG5TransmitterDelegate = self
        } else if let cGMG7Transmitter = bluetoothTransmitter as? CGMG7Transmitter {
            cGMG7Transmitter.cGMG7TransmitterDelegate = self
        } else if let cGMLibre2Transmitter = bluetoothTransmitter as? CGMLibre2Transmitter {
            cGMLibre2Transmitter.cGMLibre2TransmitterDelegate = self
        } else if let cGMMiaoMiaoTransmitter = bluetoothTransmitter as? CGMMiaoMiaoTransmitter {
            cGMMiaoMiaoTransmitter.cGMMiaoMiaoTransmitterDelegate = self
        } else if let cGMBubbleTransmitter = bluetoothTransmitter as? CGMBubbleTransmitter {
            cGMBubbleTransmitter.cGMBubbleTransmitterDelegate = self
        }
    }

    func reassignTransmitterDelegatesToBluetoothPeripheralManager() {
        guard let bluetoothPeripheralManager = bluetoothPeripheralManager,
              let bluetoothPeripheral = bluetoothPeripheral,
              let bluetoothTransmitter = bluetoothPeripheralManager.getBluetoothTransmitter(for: bluetoothPeripheral, createANewOneIfNecesssary: false)
        else {
            return
        }

        bluetoothTransmitter.bluetoothTransmitterDelegate = bluetoothPeripheralManager

        if let m5StackBluetoothTransmitter = bluetoothTransmitter as? M5StackBluetoothTransmitter {
            m5StackBluetoothTransmitter.m5StackBluetoothTransmitterDelegate = bluetoothPeripheralManager as? M5StackBluetoothTransmitterDelegate
        } else if let cGMG5Transmitter = bluetoothTransmitter as? CGMG5Transmitter {
            cGMG5Transmitter.cGMG5TransmitterDelegate = bluetoothPeripheralManager as? CGMG5TransmitterDelegate
        } else if let cGMG7Transmitter = bluetoothTransmitter as? CGMG7Transmitter {
            cGMG7Transmitter.cGMG7TransmitterDelegate = bluetoothPeripheralManager as? CGMG7TransmitterDelegate
        } else if let cGMLibre2Transmitter = bluetoothTransmitter as? CGMLibre2Transmitter {
            cGMLibre2Transmitter.cGMLibre2TransmitterDelegate = bluetoothPeripheralManager as? CGMLibre2TransmitterDelegate
        } else if let cGMMiaoMiaoTransmitter = bluetoothTransmitter as? CGMMiaoMiaoTransmitter {
            cGMMiaoMiaoTransmitter.cGMMiaoMiaoTransmitterDelegate = bluetoothPeripheralManager as? CGMMiaoMiaoTransmitterDelegate
        } else if let cGMBubbleTransmitter = bluetoothTransmitter as? CGMBubbleTransmitter {
            cGMBubbleTransmitter.cGMBubbleTransmitterDelegate = bluetoothPeripheralManager as? CGMBubbleTransmitterDelegate
        }
    }

    func refreshOnMain() {
        DispatchQueue.main.async { [weak self] in
            self?.refresh()
        }
    }

    func showInfo(title: String, message: String?) {
        guard let message = message else { return }

        pendingAlert = BluetoothPeripheralDetailAlert(title: title, message: message)
    }
}

// MARK: - Generic Bluetooth Delegate

extension BluetoothPeripheralDetailState: BluetoothTransmitterDelegate {
    // The transmitter delivers RSSI callbacks on main, including discovery samples.
    func didUpdateSignalStrength(bluetoothTransmitter: BluetoothTransmitter) {
        guard signalStrengthVisible else { return }
        refreshOnMain()
    }

    func didUpdateBatteryLevel(_ batteryLevel: Int, bluetoothTransmitter: BluetoothTransmitter) {
        bluetoothPeripheralManager?.didUpdateBatteryLevel(batteryLevel, bluetoothTransmitter: bluetoothTransmitter)
        // The manager persists the genuine reading against this peripheral. Then rebuild the rows so
        // the optional Battery section appears as soon as a supported device returns a value.
        refreshOnMain()
    }

    func didDiscoverBluetoothPeripheral(
        _ result: BluetoothPeripheralScanResult,
        bluetoothTransmitter: BluetoothTransmitter
    ) {
        guard expectedBluetoothPeripheralType.offersDiscoveryList else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.bluetoothPeripheral == nil else { return }
            self.discoveryTransmitter = bluetoothTransmitter
            self.discoveredDevices[result.identifier] = result
            self.refresh()
        }
    }

    /// The sensor the user picked did not connect in time and the transmitter went back to scanning: forget the
    /// stale list and the choice, so the sensors found from now on can be picked again.
    func didRestartDiscovery(bluetoothTransmitter: BluetoothTransmitter) {
        guard expectedBluetoothPeripheralType.offersDiscoveryList else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.bluetoothPeripheral == nil else { return }
            self.discoveredDevices.removeAll()
            self.selectedDiscoveredDeviceIdentifier = nil
            self.refresh()
        }
    }

    func didConnectTo(bluetoothTransmitter: BluetoothTransmitter) {
        bluetoothPeripheralManager?.didConnectTo(bluetoothTransmitter: bluetoothTransmitter)
        refreshOnMain()
    }

    func didDisconnectFrom(bluetoothTransmitter: BluetoothTransmitter) {
        bluetoothPeripheralManager?.didDisconnectFrom(bluetoothTransmitter: bluetoothTransmitter)
        refreshOnMain()
    }

    func deviceDidUpdateBluetoothState(state: CBManagerState, bluetoothTransmitter: BluetoothTransmitter) {
        bluetoothPeripheralManager?.deviceDidUpdateBluetoothState(state: state, bluetoothTransmitter: bluetoothTransmitter)
        refreshOnMain()
    }

    func transmitterNeedsPairing(bluetoothTransmitter: BluetoothTransmitter) {
        bluetoothPeripheralManager?.transmitterNeedsPairing(bluetoothTransmitter: bluetoothTransmitter)
    }

    func successfullyPaired() {
        bluetoothPeripheralManager?.successfullyPaired()
    }

    func pairingFailed() {
        bluetoothPeripheralManager?.pairingFailed()
    }

    func error(message: String) {
        bluetoothPeripheralManager?.error(message: message)

        DispatchQueue.main.async { [weak self] in
            self?.pendingAlert = BluetoothPeripheralDetailAlert(title: Texts_Common.warning, message: message)
        }
    }

    func heartBeat() {
        bluetoothPeripheralManager?.heartBeat()
    }
}

enum BluetoothBatteryLevelPresentation {
    // These boundaries drive both the percentage battery symbol and history-chart bands.
    static let urgentUpperBound = 10
    static let warningUpperBound = 25
    static let validRange = 0 ... 100
    static let chartThresholds = [urgentUpperBound, warningUpperBound]

    static func detail(for batteryLevel: Int?) -> String? {
        // A missing or invalid value means the optional EmaLink/OrangeLink row stays completely
        // invisible. A genuine 0% remains displayable and is not confused with missing data.
        guard let batteryLevel, validRange.contains(batteryLevel) else { return nil }

        return batteryLevel.description + " %"
    }
}

// MARK: - Specific Transmitter Delegates

extension BluetoothPeripheralDetailState: M5StackBluetoothTransmitterDelegate {
    func receivedBattery(level: Int, m5StackBluetoothTransmitter: M5StackBluetoothTransmitter) {
        (bluetoothPeripheralManager as? M5StackBluetoothTransmitterDelegate)?.receivedBattery(level: level, m5StackBluetoothTransmitter: m5StackBluetoothTransmitter)
        refreshOnMain()
    }

    func isAskingForAllParameters(m5StackBluetoothTransmitter: M5StackBluetoothTransmitter) {
        (bluetoothPeripheralManager as? M5StackBluetoothTransmitterDelegate)?.isAskingForAllParameters(m5StackBluetoothTransmitter: m5StackBluetoothTransmitter)
    }

    func isReadyToReceiveData(m5StackBluetoothTransmitter: M5StackBluetoothTransmitter) {
        (bluetoothPeripheralManager as? M5StackBluetoothTransmitterDelegate)?.isReadyToReceiveData(m5StackBluetoothTransmitter: m5StackBluetoothTransmitter)
    }

    func newBlePassWord(newBlePassword: String, m5StackBluetoothTransmitter: M5StackBluetoothTransmitter) {
        (bluetoothPeripheralManager as? M5StackBluetoothTransmitterDelegate)?.newBlePassWord(newBlePassword: newBlePassword, m5StackBluetoothTransmitter: m5StackBluetoothTransmitter)

        if let m5StackPeripheral = bluetoothPeripheralManager?.getBluetoothPeripheral(for: m5StackBluetoothTransmitter) as? M5Stack {
            m5StackPeripheral.blepassword = newBlePassword
        }

        refreshOnMain()
    }

    func authentication(success: Bool, m5StackBluetoothTransmitter: M5StackBluetoothTransmitter) {
        (bluetoothPeripheralManager as? M5StackBluetoothTransmitterDelegate)?.authentication(success: success, m5StackBluetoothTransmitter: m5StackBluetoothTransmitter)

        guard !success, let m5StackPeripheral = bluetoothPeripheralManager?.getBluetoothPeripheral(for: m5StackBluetoothTransmitter) as? M5Stack else { return }

        DispatchQueue.main.async { [weak self] in
            self?.pendingAlert = BluetoothPeripheralDetailAlert(
                title: Texts_Common.warning,
                message: Texts_M5StackView.authenticationFailureWarning + " " + Texts_BluetoothPeripheralView.connect,
                primaryAction: {
                    self?.setShouldConnectToFalse(for: m5StackPeripheral, askUser: false)
                }
            )
        }
    }

    func blePasswordMissing(m5StackBluetoothTransmitter: M5StackBluetoothTransmitter) {
        (bluetoothPeripheralManager as? M5StackBluetoothTransmitterDelegate)?.blePasswordMissing(m5StackBluetoothTransmitter: m5StackBluetoothTransmitter)
        showM5AuthenticationWarning(for: m5StackBluetoothTransmitter, message: Texts_M5StackView.authenticationFailureWarning + " " + Texts_BluetoothPeripheralView.connect)
    }

    func m5StackResetRequired(m5StackBluetoothTransmitter: M5StackBluetoothTransmitter) {
        (bluetoothPeripheralManager as? M5StackBluetoothTransmitterDelegate)?.m5StackResetRequired(m5StackBluetoothTransmitter: m5StackBluetoothTransmitter)
        showM5AuthenticationWarning(for: m5StackBluetoothTransmitter, message: Texts_M5StackView.m5StackResetRequiredWarning + " " + Texts_BluetoothPeripheralView.connect)
    }

    private func showM5AuthenticationWarning(for m5StackBluetoothTransmitter: M5StackBluetoothTransmitter, message: String) {
        guard let m5StackPeripheral = bluetoothPeripheralManager?.getBluetoothPeripheral(for: m5StackBluetoothTransmitter) as? M5Stack else { return }

        DispatchQueue.main.async { [weak self] in
            self?.pendingAlert = BluetoothPeripheralDetailAlert(
                title: Texts_Common.warning,
                message: message,
                primaryAction: {
                    self?.setShouldConnectToFalse(for: m5StackPeripheral, askUser: false)
                }
            )
        }
    }
}

extension BluetoothPeripheralDetailState: CGMG5TransmitterDelegate {
    func reset(for cGMG5Transmitter: CGMG5Transmitter, successful: Bool) {
        (bluetoothPeripheralManager as? CGMG5TransmitterDelegate)?.reset(for: cGMG5Transmitter, successful: successful)

        let notificationContent = UNMutableNotificationContent()
        notificationContent.title = successful ? Texts_HomeView.info : Texts_Common.warning
        notificationContent.body = Texts_BluetoothPeripheralView.transmitterResetResult + " : " + (successful ? Texts_HomeView.success : Texts_HomeView.failed)
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: ConstantsNotifications.NotificationIdentifierForResetResult.transmitterResetResult, content: notificationContent, trigger: nil))

        refreshOnMain()
    }

    func received(transmitterBatteryInfo: TransmitterBatteryInfo, cGMG5Transmitter: CGMG5Transmitter) {
        (bluetoothPeripheralManager as? CGMG5TransmitterDelegate)?.received(transmitterBatteryInfo: transmitterBatteryInfo, cGMG5Transmitter: cGMG5Transmitter)
        refreshOnMain()
    }

    func received(firmware: String, cGMG5Transmitter: CGMG5Transmitter) {
        (bluetoothPeripheralManager as? CGMG5TransmitterDelegate)?.received(firmware: firmware, cGMG5Transmitter: cGMG5Transmitter)
        refreshOnMain()
    }

    func received(transmitterStartDate: Date, cGMG5Transmitter: CGMG5Transmitter) {
        (bluetoothPeripheralManager as? CGMG5TransmitterDelegate)?.received(transmitterStartDate: transmitterStartDate, cGMG5Transmitter: cGMG5Transmitter)
        refreshOnMain()
    }

    func received(sensorStartDate: Date?, cGMG5Transmitter: CGMG5Transmitter) {
        (bluetoothPeripheralManager as? CGMG5TransmitterDelegate)?.received(sensorStartDate: sensorStartDate, cGMG5Transmitter: cGMG5Transmitter)
        refreshOnMain()
    }

    func received(sensorStatus: String?, cGMG5Transmitter: CGMG5Transmitter) {
        (bluetoothPeripheralManager as? CGMG5TransmitterDelegate)?.received(sensorStatus: sensorStatus, cGMG5Transmitter: cGMG5Transmitter)
        refreshOnMain()
    }

    func received(isAnubis: Bool, cGMG5Transmitter: CGMG5Transmitter) {
        (bluetoothPeripheralManager as? CGMG5TransmitterDelegate)?.received(isAnubis: isAnubis, cGMG5Transmitter: cGMG5Transmitter)
        refreshOnMain()
    }
}

extension BluetoothPeripheralDetailState: CGMG7TransmitterDelegate {
    func received(sensorStartDate: Date?, cGMG7Transmitter: CGMG7Transmitter) {
        (bluetoothPeripheralManager as? CGMG7TransmitterDelegate)?.received(sensorStartDate: sensorStartDate, cGMG7Transmitter: cGMG7Transmitter)
        refreshOnMain()
    }

    func received(sensorStatus: String?, cGMG7Transmitter: CGMG7Transmitter) {
        (bluetoothPeripheralManager as? CGMG7TransmitterDelegate)?.received(sensorStatus: sensorStatus, cGMG7Transmitter: cGMG7Transmitter)
        refreshOnMain()
    }

    func received(sensorSessionLength: TimeInterval, cGMG7Transmitter: CGMG7Transmitter) {
        (bluetoothPeripheralManager as? CGMG7TransmitterDelegate)?.received(sensorSessionLength: sensorSessionLength, cGMG7Transmitter: cGMG7Transmitter)
        refreshOnMain()
    }

    func received(version: DexcomG7VersionMessage, cGMG7Transmitter: CGMG7Transmitter) {
        (bluetoothPeripheralManager as? CGMG7TransmitterDelegate)?.received(version: version, cGMG7Transmitter: cGMG7Transmitter)
        refreshOnMain()
    }

    func received(
        battery: DexcomG7BatteryStatusMessage,
        readAt: Date,
        isFirstReading: Bool,
        cGMG7Transmitter: CGMG7Transmitter
    ) {
        (bluetoothPeripheralManager as? CGMG7TransmitterDelegate)?.received(
            battery: battery,
            readAt: readAt,
            isFirstReading: isFirstReading,
            cGMG7Transmitter: cGMG7Transmitter
        )
        refreshOnMain()
    }
}

extension BluetoothPeripheralDetailState: CGMLibre2TransmitterDelegate {
    func received(sensorTimeInMinutes: Int, from cGMLibre2Transmitter: CGMLibre2Transmitter) {
        (bluetoothPeripheralManager as? CGMLibre2TransmitterDelegate)?.received(sensorTimeInMinutes: sensorTimeInMinutes, from: cGMLibre2Transmitter)
        refreshOnMain()
    }

    func received(serialNumber: String, from cGMLibre2Transmitter: CGMLibre2Transmitter) {
        (bluetoothPeripheralManager as? CGMLibre2TransmitterDelegate)?.received(serialNumber: serialNumber, from: cGMLibre2Transmitter)
        refreshOnMain()
    }
}

extension BluetoothPeripheralDetailState: CGMMiaoMiaoTransmitterDelegate {
    func received(libreSensorType: LibreSensorType, from cGMMiaoMiaoTransmitter: CGMMiaoMiaoTransmitter) {
        (bluetoothPeripheralManager as? CGMMiaoMiaoTransmitterDelegate)?.received(libreSensorType: libreSensorType, from: cGMMiaoMiaoTransmitter)
        refreshOnMain()
    }

    func received(serialNumber: String, from cGMMiaoMiaoTransmitter: CGMMiaoMiaoTransmitter) {
        (bluetoothPeripheralManager as? CGMMiaoMiaoTransmitterDelegate)?.received(serialNumber: serialNumber, from: cGMMiaoMiaoTransmitter)
        refreshOnMain()
    }

    func received(batteryLevel: Int, from cGMMiaoMiaoTransmitter: CGMMiaoMiaoTransmitter) {
        (bluetoothPeripheralManager as? CGMMiaoMiaoTransmitterDelegate)?.received(batteryLevel: batteryLevel, from: cGMMiaoMiaoTransmitter)
        refreshOnMain()
    }

    func received(sensorStatus: LibreSensorState, from cGMMiaoMiaoTransmitter: CGMMiaoMiaoTransmitter) {
        (bluetoothPeripheralManager as? CGMMiaoMiaoTransmitterDelegate)?.received(sensorStatus: sensorStatus, from: cGMMiaoMiaoTransmitter)
        refreshOnMain()
    }

    func received(firmware: String, from cGMMiaoMiaoTransmitter: CGMMiaoMiaoTransmitter) {
        (bluetoothPeripheralManager as? CGMMiaoMiaoTransmitterDelegate)?.received(firmware: firmware, from: cGMMiaoMiaoTransmitter)
        refreshOnMain()
    }

    func received(hardware: String, from cGMMiaoMiaoTransmitter: CGMMiaoMiaoTransmitter) {
        (bluetoothPeripheralManager as? CGMMiaoMiaoTransmitterDelegate)?.received(hardware: hardware, from: cGMMiaoMiaoTransmitter)
        refreshOnMain()
    }
}

extension BluetoothPeripheralDetailState: CGMBubbleTransmitterDelegate {
    func received(batteryLevel: Int, from cGMBubbleTransmitter: CGMBubbleTransmitter) {
        (bluetoothPeripheralManager as? CGMBubbleTransmitterDelegate)?.received(batteryLevel: batteryLevel, from: cGMBubbleTransmitter)
        refreshOnMain()
    }

    func received(sensorStatus: LibreSensorState, from cGMBubbleTransmitter: CGMBubbleTransmitter) {
        (bluetoothPeripheralManager as? CGMBubbleTransmitterDelegate)?.received(sensorStatus: sensorStatus, from: cGMBubbleTransmitter)
        refreshOnMain()
    }

    func received(serialNumber: String, from cGMBubbleTransmitter: CGMBubbleTransmitter) {
        (bluetoothPeripheralManager as? CGMBubbleTransmitterDelegate)?.received(serialNumber: serialNumber, from: cGMBubbleTransmitter)
        refreshOnMain()
    }

    func received(firmware: String, from cGMBubbleTransmitter: CGMBubbleTransmitter) {
        (bluetoothPeripheralManager as? CGMBubbleTransmitterDelegate)?.received(firmware: firmware, from: cGMBubbleTransmitter)
        refreshOnMain()
    }

    func received(hardware: String, from cGMBubbleTransmitter: CGMBubbleTransmitter) {
        (bluetoothPeripheralManager as? CGMBubbleTransmitterDelegate)?.received(hardware: hardware, from: cGMBubbleTransmitter)
        refreshOnMain()
    }

    func received(libreSensorType: LibreSensorType, from cGMBubbleTransmitter: CGMBubbleTransmitter) {
        (bluetoothPeripheralManager as? CGMBubbleTransmitterDelegate)?.received(libreSensorType: libreSensorType, from: cGMBubbleTransmitter)
        refreshOnMain()
    }
}
