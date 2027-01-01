//
//  BluetoothPeripheralsViewModel.swift
//  xdrip
//
//  Created by Paul Plant on 19/6/26.
//  Copyright © 2026 Johan Degraeve. All rights reserved.
//

import Combine
import CoreBluetooth
import Foundation
import CoreData

// MARK: - Navigation

/// Owns the typed path for the Bluetooth tab's native navigation stack.
final class BluetoothPeripheralsRouter: ObservableObject {
    @Published var path = [BluetoothPeripheralsRoute]()

    func openPeripheral(
        _ bluetoothPeripheral: BluetoothPeripheral?,
        type: BluetoothPeripheralType,
        dexcomConfiguration: DexcomAddConfiguration? = nil,
        librePairing: LibreSetupPairing? = nil
    ) {
        // Return directly to the peripheral list when leaving this detail screen.
        path = [BluetoothPeripheralsRoute(.peripheral(bluetoothPeripheral, type, dexcomConfiguration, librePairing))]
    }

    /// The international Sibionics GS3 is a Sibionics 1 whose "GS3 sensor" switch is set before it connects.
    func openSibionicsGs3() {
        path = [BluetoothPeripheralsRoute(.addSibionicsGs3)]
    }

    /// Starts adding the sensor. The caller has checked that a sensor can be added.
    func addSensor(_ choice: SensorChoice) {
        guard !choice.isInternationalGs3 else { return openSibionicsGs3() }
        switch choice.type {
        case .Libre2Type, .Libre2Gen2Type, .Libre3Type:
            path.append(BluetoothPeripheralsRoute(.libreSetup(choice.type, nil)))
        case .DexcomType, .DexcomG7Type:
            showDexcomConnectionMode(type: choice.type)
        default:
            openPeripheral(nil, type: choice.type)
        }
    }

    func showDexcomConnectionMode(type: BluetoothPeripheralType) {
        path.append(BluetoothPeripheralsRoute(.dexcomConnectionMode(type)))
    }

    func showSensorCodeCapture(_ capture: DexcomSensorCodeCapture) {
        path.append(BluetoothPeripheralsRoute(.sensorCodeCapture(capture)))
    }

    func showManualSensorCodeEntry(_ entry: DexcomManualSensorCodeEntry) {
        path.append(BluetoothPeripheralsRoute(.manualSensorCodeEntry(entry)))
    }

    // Collect the identifier before creating the detail screen. See README.md for the full flow.
    func showDexcomTransmitterID(type: BluetoothPeripheralType, configuration: DexcomAddConfiguration) {
        let isG6 = type == .DexcomType
        var entry = BluetoothPeripheralTextEntry(
            title: isG6 ? Texts_SettingsView.labelTransmitterId : Texts_BluetoothPeripheralsView.addDeviceFindTitle,
            message: isG6 ? Texts_SettingsView.labelGiveTransmitterId : Texts_SettingsView.dexcomG7Message,
            keyboardType: .alphabet,
            textInputAutocapitalization: isG6 ? .characters : .words,
            text: nil,
            placeholder: isG6 ? "000000" : "DX0000",
            actionTitle: Texts_BluetoothPeripheralsView.addDeviceNext,
            cancelTitle: Texts_Common.Cancel,
            actionHandler: { [weak self] transmitterID in
                var updatedConfiguration = configuration
                let identifier = isG6 ? transmitterID.uppercased() : transmitterID
                updatedConfiguration.transmitterID = identifier.toNilIfLength0()
                    ?? ConstantsBluetoothPairing.dummyDexcomG7TypeTransmitterId
                // Keep the setup screen in the stack to avoid a back-and-forward transition.
                self?.path.append(BluetoothPeripheralsRoute(.peripheral(nil, type, updatedConfiguration)))
            },
            actionIsEnabled: { !isG6 || $0.count == 6 },
            inputValidator: { type.validateTransmitterId(transmitterId: $0) }
        )
        entry.dismissAfterSubmit = false
        entry.progress = .search(type, DexcomConnectionMode(useOtherApp: configuration.useOtherApp))
        showTextEntry(entry)
    }

    func showAddPeripheralCategories() {
        path.append(BluetoothPeripheralsRoute(.categories))
    }

    func showPeripheralTypes(category: BluetoothPeripheralCategory) {
        path.append(BluetoothPeripheralsRoute(.types(category)))
    }

    func showTextEntry(_ textEntry: BluetoothPeripheralTextEntry) {
        path.append(BluetoothPeripheralsRoute(.textEntry(textEntry)))
    }

    func showSelectionList(_ selectionList: BluetoothPeripheralSelectionList) {
        path.append(BluetoothPeripheralsRoute(.selectionList(selectionList)))
    }

    func showSignalStrength(peripheral: BluetoothPeripheral) {
        path.append(BluetoothPeripheralsRoute(.signalStrength(peripheral)))
    }

    func showBatteryHistory(peripheralObjectID: NSManagedObjectID) {
        path.append(BluetoothPeripheralsRoute(.batteryHistory(peripheralObjectID)))
    }

    func showReadSuccess(_ display: TransmitterReadSuccessDisplay, transmitterTitle: String) {
        path.append(BluetoothPeripheralsRoute(.readSuccess(display, transmitterTitle)))
    }

    func closeCurrentView() {
        guard !path.isEmpty else { return }

        path.removeLast()
    }
}

/// Typed route stored by the Bluetooth tab's native NavigationStack.
///
/// Route identity is intentionally independent of its payload because several existing editor
/// models contain action closures and therefore cannot conform to Hashable themselves.
struct BluetoothPeripheralsRoute: Hashable {
    enum Destination {
        case categories
        case pensAndMeters
        case addCareSens
        case careSens
        case novoPenTypes
        case addNovoPen(NovoPenModel)
        case novoPen(String)
        case libreSetup(BluetoothPeripheralType, String?)
        case types(BluetoothPeripheralCategory)
        case sensorBrand(SensorBrand)
        case addSibionicsGs3
        case dexcomConnectionMode(BluetoothPeripheralType)
        case sensorCodeCapture(DexcomSensorCodeCapture)
        case manualSensorCodeEntry(DexcomManualSensorCodeEntry)
        case peripheral(BluetoothPeripheral?, BluetoothPeripheralType, DexcomAddConfiguration?, LibreSetupPairing? = nil)
        case textEntry(BluetoothPeripheralTextEntry)
        case selectionList(BluetoothPeripheralSelectionList)
        case readSuccess(TransmitterReadSuccessDisplay, String)
        case batteryHistory(NSManagedObjectID)
        case signalStrength(BluetoothPeripheral)
        case detailGroup(BluetoothPeripheralDetailState, BluetoothPeripheralDetailGroup.Kind)
    }

    let id = UUID()
    let destination: Destination

    init(_ destination: Destination) {
        self.destination = destination
    }

    static func == (lhs: BluetoothPeripheralsRoute, rhs: BluetoothPeripheralsRoute) -> Bool {
        lhs.id == rhs.id
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }
}

enum LibreSetupPairing {
    case libre2(Libre2NFCSetupPairing)
    case libre3
}

struct DexcomAddConfiguration {
    let useOtherApp: Bool
    // Nil means it has not been entered. G7 stores the scan placeholder when left blank.
    var transmitterID: String?
    var sensorLabel: DexcomG6SensorLabel?
    var g6BluetoothSlot: DexcomG6BluetoothSlot = .defaultSlot
    var g7BluetoothSlot: DexcomG7BluetoothSlot = .defaultSlot
}

struct DexcomSensorCodeCapture {
    let configuration: SensorStartCodeView.Configuration
    let initialCode: String
    let initialLabel: DexcomG6SensorLabel?
    let dismissAfterSubmit: Bool
    let mode: DexcomConnectionMode
    let onSubmit: (String, DexcomG6SensorLabel?) -> Void
}

struct DexcomManualSensorCodeEntry {
    let title: String
    let message: String
    let placeholder: String
    let onSelect: (String) -> Void
}

// MARK: - List State

/// Builds Bluetooth list sections from the existing peripheral manager and refreshes live status.
@MainActor final class BluetoothPeripheralsViewModel: ObservableObject {
    @Published private(set) var sections: [BluetoothPeripheralsSection] = []
    /// The card of the sensor that gives the readings; nil while there is none or the app follows someone.
    @Published private(set) var sensorCard: BluetoothSensorCard?
    /// Whether a sensor added now would wait next to the current one.
    @Published private(set) var offersNextSensor = false
    @Published var pendingAlert: BluetoothPeripheralsAlert?

    private weak var bluetoothPeripheralManager: BluetoothPeripheralManaging?
    private weak var watchManager: WatchManager?
    private var statusRefreshTimer: AnyCancellable?
    private weak var sensorProvider: ActiveSensorProviding?
    private let bgReadingsAccessor: BgReadingsAccessor?
    private let calibrationsAccessor: CalibrationsAccessor?
    /// The rows follow the radio every second; the card's database reads and signal request come less often.
    private static let sensorFactsInterval: TimeInterval = 5
    private var sensorFactsReadAt = Date.distantPast
    private var sensorFacts = BluetoothSensorCard.Facts()

    init(
        bluetoothPeripheralManager: BluetoothPeripheralManaging,
        watchManager: WatchManager? = nil,
        sensorProvider: ActiveSensorProviding? = nil,
        coreDataManager: CoreDataManager? = nil
    ) {
        self.bluetoothPeripheralManager = bluetoothPeripheralManager
        self.watchManager = watchManager
        self.sensorProvider = sensorProvider
        bgReadingsAccessor = coreDataManager.map(BgReadingsAccessor.init(coreDataManager:))
        calibrationsAccessor = coreDataManager.map(CalibrationsAccessor.init(coreDataManager:))

        initializeBluetoothTransmitterDelegates()
        reload()
    }

    func initializeBluetoothTransmitterDelegates() {
        bluetoothPeripheralManager?.getBluetoothTransmitters().forEach { bluetoothTransmitter in
            bluetoothTransmitter.bluetoothTransmitterDelegate = self
        }
    }

    func reload() {
        guard let bluetoothPeripheralManager = bluetoothPeripheralManager else {
            sections = []
            return
        }

        sections = BluetoothPeripheralCategory.allCases.compactMap { category in
            let rows = bluetoothPeripheralManager.getBluetoothPeripherals()
                .filter { $0.bluetoothPeripheralType().category() == category }
                .enumerated()
                .map { index, bluetoothPeripheral in
                    let now = Date()
                    let watchStatus = BluetoothPeripheralListRow.watchStatus(for: bluetoothPeripheral, at: now, watchManager: watchManager)
                    var connectionStatus = BluetoothPeripheralDisplayStatus(
                        bluetoothTransmitter: bluetoothPeripheralManager.getBluetoothTransmitter(
                            for: bluetoothPeripheral,
                            createANewOneIfNecesssary: false
                        ),
                        bluetoothPeripheral: bluetoothPeripheral
                    )
                    if let sensor = bluetoothPeripheral as? DirectWatchSingleLinkSelection.Peripheral,
                       (sensor is Libre2 || sensor is Libre3), let watchStatus {
                        let report = watchManager?.singleLink.singleLinkConnectionReport(for: sensor.objectID)
                        let watchConnection = report.flatMap {
                            now.timeIntervalSince($0.reportedAt) <= ConstantsDirectWatch.connectionReportFreshness ? $0.connection : nil
                        }
                        connectionStatus = connectionStatus.includingWatchConnection(watchConnection, readingStatus: watchStatus)
                    }
                    return (
                        index: index,
                        row: BluetoothPeripheralListRow(
                            bluetoothPeripheral: bluetoothPeripheral,
                            title: bluetoothPeripheral.blePeripheral.alias ?? bluetoothPeripheral.blePeripheral.name,
                            shouldConnect: bluetoothPeripheral.blePeripheral.shouldconnect,
                            connectionStatus: connectionStatus,
                            directWatchStatus: watchStatus,
                            isNextSensor: bluetoothPeripheral.blePeripheral.address == NextSensorStore.shared.state?.address
                        )
                    )
                }
                .sorted {
                    if $0.row.sortPriority != $1.row.sortPriority {
                        return $0.row.sortPriority < $1.row.sortPriority
                    }

                    return $0.index < $1.index
                }
                .map(\.row)

            guard !rows.isEmpty else { return nil }

            return BluetoothPeripheralsSection(category: category, rows: rows)
        }
        reloadSensorCard()
    }

    /// The card shows the newest reading as soon as it is stored, without waiting for the next refresh.
    func refreshSensorFacts() {
        sensorFactsReadAt = .distantPast
        reloadSensorCard()
    }

    private func reloadSensorCard() {
        guard let bluetoothPeripheralManager, let bgReadingsAccessor, UserDefaults.standard.isMaster,
              let row = sections.first(where: { $0.category == .CGM })?.rows.first(where: \.isCurrentSensor) else {
            sensorCard = nil
            offersNextSensor = false
            return
        }

        let now = Date()
        if now.timeIntervalSince(sensorFactsReadAt) >= Self.sensorFactsInterval {
            sensorFactsReadAt = now
            let sensor = sensorProvider?.activeSensor
            let transmitter = bluetoothPeripheralManager.getBluetoothTransmitter(for: row.bluetoothPeripheral, createANewOneIfNecesssary: false)
            transmitter?.readSignalStrength()
            sensorFacts = BluetoothSensorCard.Facts(
                status: ActiveSensorStatus(sensor: sensor, transmitter: transmitter as? CGMTransmitter, bgReadingsAccessor: bgReadingsAccessor),
                signal: transmitter?.signalStrength.flatMap { $0.isCurrent(now: now) ? $0.band : nil },
                noise: sensor?.displayedNoiseState,
                lastCalibrationAt: sensor.flatMap { calibrationsAccessor?.lastCalibrationForActiveSensor(withActivesensor: $0)?.timeStamp },
                supportsWatch: DirectWatchDetailSetup.resolve(for: row.bluetoothPeripheral, manager: bluetoothPeripheralManager,
                                                              deviceName: row.title, watchManager: watchManager) != nil
            )
            offersNextSensor = addsNextSensor
        }
        sensorCard = BluetoothSensorCard(row: row, facts: sensorFacts)
    }

    /// Starts the lightweight status refresh used while the Bluetooth list is visible.
    func startStatusUpdates() {
        initializeBluetoothTransmitterDelegates()
        sensorFactsReadAt = .distantPast
        reload()

        guard statusRefreshTimer == nil else { return }

        statusRefreshTimer = Timer.publish(every: 1, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.reload()
                }
            }
    }

    func stopStatusUpdates() {
        statusRefreshTimer?.cancel()
        statusRefreshTimer = nil
    }

    /// The sensor types among the saved devices, the connected one first.
    var savedSensorTypes: [SensorChoice] {
        sections.first { $0.category == .CGM }?.rows.map { row in
            let type = row.bluetoothPeripheral.bluetoothPeripheralType()
            return SensorChoice(source: row.typeTitle) ?? SensorChoice(type: type == .Libre2Gen2Type ? .Libre2Type : type)
        } ?? []
    }

    /// A sensor added now would wait next to the current one (docs/next-sensor.md).
    var addsNextSensor: Bool {
        guard let bluetoothPeripheralManager else { return false }
        return BluetoothPeripheralType.allCases.contains { bluetoothPeripheralManager.canUseAsNextSensor($0) }
    }

    func bluetoothPeripheralTypes(for category: BluetoothPeripheralCategory) -> [BluetoothPeripheralType] {
        let onlyNextSensors = category == .CGM && addsNextSensor
        let categoryTypes = BluetoothPeripheralType.allCases.filter {
            $0.category() == category && $0 != .Libre2Gen2Type && (!onlyNextSensors || $0.canBeNextSensor)
        }

        guard let preferredOrder = BluetoothPeripheralType.preferredSelectionOrder[category] else {
            return categoryTypes
        }

        let preferredTypes = preferredOrder.filter { categoryTypes.contains($0) }
        let remainingTypes = categoryTypes.filter { !preferredTypes.contains($0) }

        return preferredTypes + remainingTypes
    }

    func validateCanAdd(category: BluetoothPeripheralCategory) -> Bool {
        guard category == .CGM else { return true }

        guard let bluetoothPeripheralManager = bluetoothPeripheralManager else { return true }

        let alreadyHasActiveCGM = bluetoothPeripheralManager.getBluetoothPeripherals().contains {
            $0.bluetoothPeripheralType().category() == .CGM && $0.blePeripheral.shouldconnect
        }

        if alreadyHasActiveCGM && !addsNextSensor {
            pendingAlert = BluetoothPeripheralsAlert(
                title: Texts_Common.warning,
                message: Texts_BluetoothPeripheralsView.noMultipleActiveCGMsAllowed
            )
            return false
        }

        if !UserDefaults.standard.isMaster {
            pendingAlert = BluetoothPeripheralsAlert(
                title: Texts_Common.warning,
                message: Texts_BluetoothPeripheralView.cannotActiveCGMInFollowerMode
            )
            return false
        }

        return true
    }
}

extension BluetoothPeripheralsViewModel: @preconcurrency BluetoothTransmitterDelegate {
    func heartBeat() {
        bluetoothPeripheralManager?.heartBeat()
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
        pendingAlert = BluetoothPeripheralsAlert(title: Texts_Common.warning, message: message)
    }

    func didConnectTo(bluetoothTransmitter: BluetoothTransmitter) {
        bluetoothPeripheralManager?.didConnectTo(bluetoothTransmitter: bluetoothTransmitter)
        reload()
    }

    func didDisconnectFrom(bluetoothTransmitter: BluetoothTransmitter) {
        bluetoothPeripheralManager?.didDisconnectFrom(bluetoothTransmitter: bluetoothTransmitter)
        reload()
    }

    func deviceDidUpdateBluetoothState(state: CBManagerState, bluetoothTransmitter: BluetoothTransmitter) {
        bluetoothPeripheralManager?.deviceDidUpdateBluetoothState(
            state: state,
            bluetoothTransmitter: bluetoothTransmitter
        )
        reload()
    }
}

// MARK: - Row Models

/// One Bluetooth category and its currently configured peripherals.
struct BluetoothPeripheralsSection: Identifiable {
    let category: BluetoothPeripheralCategory
    let rows: [BluetoothPeripheralListRow]

    var id: BluetoothPeripheralCategory { category }

    /// Sensors and heartbeat devices that are out of use fold away; an M5Stack keeps its place.
    private var foldsInactiveRows: Bool { category == .CGM || category == .HeartBeat }

    var inactiveRows: [BluetoothPeripheralListRow] {
        foldsInactiveRows ? rows.filter { !$0.isEnabled } : []
    }

    var activeRows: [BluetoothPeripheralListRow] {
        foldsInactiveRows ? rows.filter(\.isEnabled) : rows
    }

    var systemImage: String {
        category.systemImage()
    }
}

/// The card of the sensor in use.
struct BluetoothSensorCard {
    struct Facts {
        var status = ActiveSensorStatus()
        var signal: BluetoothSignalStrength.Band?
        var noise: SensorNoiseState?
        var lastCalibrationAt: Date?
        /// Whether the Watch can collect this sensor itself.
        var supportsWatch = false
    }

    let row: BluetoothPeripheralListRow
    let facts: Facts

    var hasSession: Bool { facts.status.startDate != nil }
}

/// Value presentation for one configured Bluetooth peripheral.
struct BluetoothPeripheralListRow: Identifiable {
    let bluetoothPeripheral: BluetoothPeripheral
    let title: String
    let shouldConnect: Bool
    let connectionStatus: BluetoothPeripheralDisplayStatus
    let directWatchStatus: DirectWatchReadingStatus?
    var isNextSensor = false

    // Capture Watch state in each refreshed row so SwiftUI also notices colour-only changes.
    @MainActor static func watchStatus(
        for peripheral: BluetoothPeripheral, at date: Date, watchManager: WatchManager? = nil
    ) -> DirectWatchReadingStatus? {
        DirectWatchDetailSetup.listReadingStatus(for: peripheral, at: date, watchManager: watchManager)
    }

    var watchConnectionStatus: BluetoothPeripheralWatchStatus? {
        guard bluetoothPeripheral is Libre2 || bluetoothPeripheral is Libre3, let directWatchStatus else { return nil }
        return BluetoothPeripheralWatchStatus(directWatchStatus)
    }

    var id: String {
        bluetoothPeripheral.blePeripheral.address
    }

    var isEnabled: Bool { isCurrentSensor || isNextSensor }

    /// The device that is connected for its readings, by the phone or by the Watch.
    var isCurrentSensor: Bool { shouldConnect || directWatchStatus != nil }

    // The selected transmitter belongs at the top even when Bluetooth is between
    // scanning and connected phases. The next sensor follows it, the remaining rows keep the manager order.
    var sortPriority: Int {
        if isCurrentSensor { return 0 }
        return isNextSensor ? 1 : connectionStatus.sortPriority + 1
    }

    var typeTitle: String {
        if let sibionics = bluetoothPeripheral as? Sibionics2, sibionics.variant == .sibionics1,
           Sibionics2Configuration.isGS3(for: sibionics.blePeripheral.address) {
            return CGMSibionics2Transmitter.gs3ProductName
        }
        if let libre2 = bluetoothPeripheral as? Libre2 { return libre2.productName }
        if let libre3 = bluetoothPeripheral as? Libre3 { return libre3.productName }
        // Resolve configured Dexcom rows from their own transmitter ID. The global active sensor
        // can belong to another row and must not determine this device's product name.
        if let dexcomG5 = bluetoothPeripheral as? DexcomG5 {
            return DexcomProductNameResolver.title(
                transmitterType: .dexcom,
                transmitterID: dexcomG5.blePeripheral.transmitterId,
                bluetoothName: dexcomG5.blePeripheral.name,
                isAnubis: dexcomG5.isAnubis
            ) ?? bluetoothPeripheral.bluetoothPeripheralType().bluetoothPeripheralDisplayTitle
        }
        if let dexcomG7 = bluetoothPeripheral as? DexcomG7 {
            // Automatic G7 discovery stores `DX0000` in Core Data before the real Bluetooth name
            // is known. Use the same resolver as the detail screen so the list does not fall back
            // to Dexcom G7 when the connected device is actually ONE+ or Stelo.
            return DexcomProductNameResolver.title(
                transmitterType: .dexcomG7,
                transmitterID: dexcomG7.blePeripheral.transmitterId,
                bluetoothName: dexcomG7.blePeripheral.name
            ) ?? bluetoothPeripheral.bluetoothPeripheralType().bluetoothPeripheralDisplayTitle
        }
        return bluetoothPeripheral.bluetoothPeripheralType().bluetoothPeripheralDisplayTitle
    }

    var dexcomConnectionMode: DexcomConnectionMode? {
        if let dexcomG5 = bluetoothPeripheral as? DexcomG5 {
            return DexcomConnectionMode(useOtherApp: dexcomG5.useOtherApp)
        }
        if let dexcomG7 = bluetoothPeripheral as? DexcomG7 {
            return DexcomConnectionMode(useOtherApp: dexcomG7.useOtherApp)
        }
        return nil
    }

}

/// The single-link coordinator supplies status for the matching sensor and current handoff.
struct BluetoothPeripheralWatchStatus {
    let readingStatus: DirectWatchReadingStatus

    init?(_ readingStatus: DirectWatchReadingStatus) {
        switch readingStatus {
        case .connecting, .waiting, .current, .delayed, .overdue:
            self.readingStatus = readingStatus
        case .off, .phoneCollecting, .paused, .suspended:
            return nil
        }
    }

    var fullStatusText: String {
        switch readingStatus {
        case .current: TextsDirectWatch.collectingOnWatch
        case .overdue: TextsDirectWatch.watchReadingOverdue
        case .waiting, .delayed: TextsDirectWatch.waiting
        default: TextsDirectWatch.connecting
        }
    }
}

enum BluetoothPeripheralDisplayStatus: Equatable {
    case notScanning
    case discovering
    case connecting
    case reconnecting
    case waitingForNextReading
    case connected

    init(
        bluetoothTransmitter: BluetoothTransmitter?,
        bluetoothPeripheral: BluetoothPeripheral?,
        isDiscoveringNewPeripheral: Bool = false
    ) {
        // the next sensor is kept connected without being the active one (docs/next-sensor.md)
        let nextSensor = NextSensorStore.shared.state
        let isNextSensor = bluetoothPeripheral != nil && bluetoothPeripheral?.blePeripheral.address == nextSensor?.address
        self.init(
            isConnected: bluetoothTransmitter?.getConnectionStatus() == .connected,
            isEnabled: bluetoothPeripheral?.blePeripheral.shouldconnect == true || isNextSensor,
            hasConnectedSinceActivation: bluetoothPeripheral?.blePeripheral.hasConnectedSinceActivation == true
                || (isNextSensor && nextSensor?.latest != nil),
            usesIntermittentConnection: bluetoothPeripheral?.bluetoothPeripheralType().usesIntermittentConnection == true,
            isDiscoveringNewPeripheral: isDiscoveringNewPeripheral
        )
    }

    /// Pure resolver used by every UI surface and by the state-matrix tests.
    init(
        isConnected: Bool,
        isEnabled: Bool,
        hasConnectedSinceActivation: Bool,
        usesIntermittentConnection: Bool,
        isDiscoveringNewPeripheral: Bool = false
    ) {
        if isConnected {
            self = .connected
            return
        }

        if isDiscoveringNewPeripheral {
            self = .discovering
            return
        }

        guard isEnabled else {
            self = .notScanning
            return
        }

        guard hasConnectedSinceActivation else {
            self = .connecting
            return
        }

        self = usesIntermittentConnection
            ? .waitingForNextReading
            : .reconnecting
    }

    /// Use the same device status for either radio. Reading freshness is shown by the Watch badge.
    func includingWatchConnection(
        _ watchConnection: DirectWatchSingleLinkConnection?, readingStatus: DirectWatchReadingStatus
    ) -> Self {
        guard self != .connected, BluetoothPeripheralWatchStatus(readingStatus) != nil else { return self }

        switch watchConnection?.state {
        case .connected: return .connected
        case .scanning: return .discovering
        case .waiting: return .connecting
        case .reconnecting: return .reconnecting
        case .disconnected: return watchConnection?.lastConnectedAt == nil ? .connecting : .reconnecting
        case .unavailable: return self
        case nil:
            switch readingStatus {
            case .current: return .connected
            case .delayed, .overdue: return .waitingForNextReading
            default: return .connecting
            }
        }
    }

    // Active rows are handled by BluetoothPeripheralListRow. This only orders
    // the remaining live Bluetooth states.
    var sortPriority: Int {
        switch self {
        case .connected:
            return 1
        case .waitingForNextReading:
            return 2
        case .discovering, .connecting, .reconnecting:
            return 3
        case .notScanning:
            return 4
        }
    }

    var fullStatusText: String {
        switch self {
        case .notScanning:
            return Texts_BluetoothPeripheralView.notTryingToConnect
        case .discovering:
            return Texts_BluetoothPeripheralView.scanningForTransmitter
        case .connecting:
            return Texts_BluetoothPeripheralView.connectingToTransmitter
        case .reconnecting:
            return Texts_BluetoothPeripheralView.reconnectingToTransmitter
        case .waitingForNextReading:
            return Texts_BluetoothPeripheralView.waiting
        case .connected:
            return Texts_BluetoothPeripheralView.connected
        }
    }

    var compactStatusText: String {
        switch self {
        case .notScanning:
            return Texts_BluetoothPeripheralView.notTryingToConnect
        case .discovering:
            return Texts_BluetoothPeripheralView.scanning
        case .connecting:
            return Texts_BluetoothPeripheralView.connecting
        case .reconnecting:
            return Texts_BluetoothPeripheralView.reconnecting
        case .waitingForNextReading:
            return Texts_BluetoothPeripheralView.waiting
        case .connected:
            return Texts_BluetoothPeripheralView.connected
        }
    }

    var showsElapsedTime: Bool {
        switch self {
        case .discovering, .connecting, .reconnecting, .waitingForNextReading:
            return true
        case .notScanning, .connected:
            return false
        }
    }
}

/// Alert requested while validating or adding a Bluetooth peripheral.
struct BluetoothPeripheralsAlert: Identifiable {
    let id = UUID()
    let title: String
    let message: String
}

/// One row of the add page that is a sensor.
struct SensorChoice: Identifiable, Hashable {
    let type: BluetoothPeripheralType
    /// The international GS3 has no type of its own: it is a Sibionics 1 with the GS3 switch on.
    var isInternationalGs3 = false

    var id: String { isInternationalGs3 ? "Sibionics GS3 International" : type.rawValue }

    var title: String { isInternationalGs3 ? CGMSibionics2Transmitter.gs3ProductName : type.selectionTitle }

    var subtitle: String? {
        if isInternationalGs3 { return Texts_BluetoothPeripheralView.sibionicsGs3InternationalSubtitle }
        switch type {
        case .MiaoMiaoType, .BubbleType:
            return [Texts_BluetoothPeripheralsView.addDeviceBridge, type.selectionSubtitle].compactMap { $0 }.joined(separator: " · ")
        default:
            return type.selectionSubtitle
        }
    }

    /// The names on the boxes and the makers, so a search by any of them finds the sensor.
    private var otherNames: String {
        switch type {
        case .DexcomType: return "G6 ONE Anubis"
        case .DexcomG7Type: return "G7 ONE+ Stelo"
        case .Libre2Type, .Libre2Gen2Type, .Libre3Type: return "FreeStyle Abbott"
        case .MiaoMiaoType, .BubbleType: return "FreeStyle Libre Abbott Nano"
        case .iCanType: return "Sinocare i3 i6"
        case .aiDexType: return "AiDex X LinX MicroTech"
        case .anytimeType: return "Yuwell CT3 CT4"
        case .mqType: return "Glutec"
        case .ottaiType: return "Syai"
        case .careSensAirType: return "CareSens Air i-SENS"
        case .smartGuideType: return "Accu-Chek Roche"
        default: return ""
        }
    }

    /// Every word of the search begins a word of the names, so "Libre 3" does not find a MiaoMiao "MM3".
    func matches(_ search: String) -> Bool {
        Self.matches(search, in: [title, subtitle ?? "", otherNames].joined(separator: " "))
    }

    static func matches(_ search: String, in names: String) -> Bool {
        func words(_ text: String) -> [Substring] {
            text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
                .split { !$0.isLetter && !$0.isNumber && $0 != "+" }
        }
        let names = words(names)
        return words(search).allSatisfy { word in names.contains { $0.hasPrefix(word) } }
    }

    /// The sensors of these types, the international GS3 before the one sold in China.
    static func choices(for types: [BluetoothPeripheralType]) -> [SensorChoice] {
        types.flatMap { type in
            type == .sibionicsGs3ChinaType
                ? [SensorChoice(type: .Sibionics1Type, isInternationalGs3: true), SensorChoice(type: type)]
                : [SensorChoice(type: type)]
        }
    }

    /// The sensor whose readings carry this source, see `RootApplicationCoordinator.recordSensorAccuracyLabel`.
    init?(source: String) {
        switch source {
        case CGMSibionics2Transmitter.gs3ProductName: self.init(type: .Sibionics1Type, isInternationalGs3: true)
        case SibionicsDeviceVariant.sibionics1.productName: self.init(type: .Sibionics1Type)
        case SibionicsDeviceVariant.sibionics2.productName: self.init(type: .Sibionics2Type)
        case SibionicsGs3Constants.displayName: self.init(type: .sibionicsGs3ChinaType)
        case SibionicsGs1ProConstants.displayName: self.init(type: .sibionicsGs1ProType)
        case MQConstants.defaultDisplayName: self.init(type: .mqType)
        case OttaiConstants.displayName: self.init(type: .ottaiType)
        case CareSensAirConstants.displayName: self.init(type: .careSensAirType)
        case SmartGuideConstants.displayName: self.init(type: .smartGuideType)
        default:
            let beginnings: [(String, BluetoothPeripheralType)] = [
                ("Dexcom G7", .DexcomG7Type), ("Dexcom ONE+", .DexcomG7Type), ("Dexcom Stelo", .DexcomG7Type), ("Dexcom", .DexcomType),
                ("Libre 3", .Libre3Type), ("Libre 2", .Libre2Type), ("MiaoMiao", .MiaoMiaoType), ("Bubble", .BubbleType),
                ("Medtrum", .MedtrumTouchCareNanoType), ("iCan", .iCanType), ("AiDex", .aiDexType), ("Anytime", .anytimeType)
            ]
            guard let type = beginnings.first(where: { source.hasPrefix($0.0) })?.1 else { return nil }
            self.init(type: type)
        }
    }

    init(type: BluetoothPeripheralType, isInternationalGs3: Bool = false) {
        self.type = type
        self.isInternationalGs3 = isInternationalGs3
    }
}

/// The brands of the add page.
enum SensorBrand: String, CaseIterable, Identifiable {
    case dexcom = "Dexcom"
    case libre = "FreeStyle Libre"
    case sibionics = "Sibionics"
    /// Brands with one sensor each.
    case more

    var id: String { rawValue }

    init(_ type: BluetoothPeripheralType) {
        switch type {
        case .DexcomType, .DexcomG7Type: self = .dexcom
        case .Libre2Type, .Libre2Gen2Type, .Libre3Type, .MiaoMiaoType, .BubbleType: self = .libre
        case .Sibionics1Type, .Sibionics2Type, .sibionicsGs3ChinaType, .sibionicsGs1ProType: self = .sibionics
        default: self = .more
        }
    }
}

/// A type of sensor the person has worn, for the top of the add page.
struct UsedSensorType: Identifiable, Equatable {
    let choice: SensorChoice
    /// Zero for a saved device without a counted sensor.
    let count: Int
    let lastStart: Date?
    let isWornNow: Bool

    var id: String { choice.id }

    /// - Parameters:
    ///   - sensors: the source of the readings of each sensor, its start and whether it is still worn.
    ///   - savedTypes: the types of the saved devices.
    /// - Returns: the type of the newest sensor first, then the saved types that no sensor told about.
    static func make(sensors: [(source: String, start: Date, isActive: Bool)], savedTypes: [SensorChoice]) -> [UsedSensorType] {
        let bySensor = Dictionary(grouping: sensors.compactMap { sensor in
            SensorChoice(source: sensor.source).map { (choice: $0, start: sensor.start, isActive: sensor.isActive) }
        }) { $0.choice }
        let used = bySensor.map { choice, sensors in
            UsedSensorType(choice: choice, count: sensors.count, lastStart: sensors.map(\.start).max(),
                           isWornNow: sensors.contains { $0.isActive })
        }
        .sorted { ($0.lastStart ?? .distantPast) > ($1.lastStart ?? .distantPast) }
        var known = Set(used.map(\.choice))
        return used + savedTypes.filter { known.insert($0).inserted }
            .map { UsedSensorType(choice: $0, count: 0, lastStart: nil, isWornNow: false) }
    }

    static func load(coreDataManager: CoreDataManager, savedTypes: [SensorChoice]) async -> [UsedSensorType] {
        let context = coreDataManager.privateManagedObjectContext
        let labels = SensorAccuracyLabelStore.load()
        let sensors = await context.perform { () -> [(source: String, start: Date, isActive: Bool)] in
            let request: NSFetchRequest<Sensor> = Sensor.fetchRequest()
            request.sortDescriptors = [NSSortDescriptor(key: #keyPath(Sensor.startDate), ascending: false)]
            request.fetchLimit = SensorHistoryLoader.maximumSensors
            let sensors = (try? context.fetch(request)) ?? []
            // As `SensorsAccessor.fetchActiveSensor`: the newest sensor that was not stopped.
            let activeID = sensors.first { $0.endDate == nil }?.id
            return sensors.compactMap { sensor in
                labels[sensor.id].map { (source: $0.source, start: sensor.startDate, isActive: sensor.id == activeID) }
            }
        }
        return make(sensors: sensors, savedTypes: savedTypes)
    }
}

/// Which step of adding a Dexcom is on the screen.
struct AddDeviceProgress: Hashable {
    let step: Int
    let count: Int

    /// The G7 asks for its code only where xDrip makes the connection itself.
    static func asksForCode(_ type: BluetoothPeripheralType, _ mode: DexcomConnectionMode) -> Bool {
        type == .DexcomG7Type && mode == .primary
    }

    static func mode(_ type: BluetoothPeripheralType, _ mode: DexcomConnectionMode?) -> AddDeviceProgress {
        AddDeviceProgress(step: 1, count: asksForCode(type, mode ?? .primary) ? 3 : 2)
    }

    static let code = AddDeviceProgress(step: 2, count: 3)

    static func search(_ type: BluetoothPeripheralType, _ mode: DexcomConnectionMode) -> AddDeviceProgress {
        let count = asksForCode(type, mode) ? 3 : 2
        return AddDeviceProgress(step: count, count: count)
    }
}

extension BluetoothPeripheralType {
    var selectionTitle: String {
        switch self {
        case .DexcomType: return "Dexcom G6"
        case .DexcomG7Type: return "Dexcom G7"
        case .BubbleType: return "Bubble"
        default: return bluetoothPeripheralDisplayTitle
        }
    }

    var selectionSubtitle: String? {
        switch self {
        case .DexcomType: return "G6/ONE/Anubis"
        case .DexcomG7Type: return "G7/ONE+/Stelo"
        case .MiaoMiaoType: return "MM1/MM2/MM3"
        case .BubbleType: return "Bubble/Mini/Nano"
        default: return nil
        }
    }

    // DexcomG7Type shares the same user-facing label as DexcomG7HeartBeatType,
    // but its synthesized raw value is the enum case name.
    var bluetoothPeripheralDisplayTitle: String {
        switch self {
        case .Libre2Type, .Libre2Gen2Type:
            return "Libre 2/2 Plus"
        case .DexcomG7Type:
            return BluetoothPeripheralType.DexcomG7HeartBeatType.rawValue
        case .BubbleType:
            return "Bubble/Mini/Nano"
        case .MedtrumTouchCareNanoType:
            return "Medtrum Nano Pump"
        default:
            return rawValue
        }
    }

    static let preferredSelectionOrder: [BluetoothPeripheralCategory: [BluetoothPeripheralType]] = [
        .CGM: [
            .Libre2Type,
            .Libre3Type,
            .DexcomType,
            .DexcomG7Type,
            .MiaoMiaoType,
            .BubbleType,
            .MedtrumTouchCareNanoType,
            .Sibionics1Type,
            .Sibionics2Type,
            .sibionicsGs3ChinaType,
            .sibionicsGs1ProType,
            .iCanType,
            .aiDexType,
            .anytimeType,
            .mqType,
            .ottaiType,
            .careSensAirType,
            .smartGuideType
        ]
    ]
}

extension BluetoothPeripheralCategory {
    /// The name for a person who does not know the technical one.
    var plainTitle: String {
        switch self {
        case .CGM: return Texts_BluetoothPeripheralsView.addDeviceSensors
        case .M5Stack: return Texts_BluetoothPeripheralsView.addDeviceDisplay
        case .HeartBeat: return Texts_BluetoothPeripheralsView.addDeviceWaker
        }
    }

    func systemImage(for connectionStatus: BluetoothPeripheralDisplayStatus = .notScanning) -> String {
        switch self {
        case .CGM:
            // The intended sensor symbols require iOS 26. Use the older sensor tag on earlier versions.
            if #available(iOS 26.0, *) {
                return connectionStatus == .connected
                    ? "sensor.radiowaves.left.and.right.fill"
                    : "sensor.radiowaves.left.and.right"
            }
            return connectionStatus == .connected
                ? "sensor.tag.radiowaves.forward.fill"
                : "sensor.tag.radiowaves.forward"
        case .M5Stack:
            return connectionStatus == .connected ? "tv.fill" : "tv"
        case .HeartBeat:
            return connectionStatus == .connected ? "heart.fill" : "heart"
        }
    }
}
