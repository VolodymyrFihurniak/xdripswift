//
//  CGMCareSensAirTransmitter.swift
//  xdrip
//
//  Direct Bluetooth driver for the CareSens Air (i-SENS) CGM, ported from JugglucoNG
//  `CareSensAirGattCallback` (GPL-3.0, see THIRD_PARTY_NOTICES.md). The frame formats are in
//  `CareSensAirProtocol.swift`, the record session and journal in `CareSensAirSession.swift`, the calibration
//  engine (JugglucoNG's open Kotlin engine) in `CareSensAirKotlinEngine.swift`. This file owns the connection.
//
//  The transmitter is not streaming: it advertises for a short time around every five-minute record. Each link
//  runs the same handshake (read serial and firmware, register this phone on firmware 1.5 and later, subscribe,
//  authenticate with the serial-derived AES key, ask for the factory data once, then ask for every record after
//  the last one received), takes the batch, and is dropped again; the base class reconnects with a pending
//  connection that completes at the next advertisement.
//
//  Differences from the Android driver that the platform forces:
//  - Pairing: the transmitter wants a 6 character PIN (printed on the sensor box). Android sets it from the QR
//    code; iOS has no API for that, so the system shows its own pairing dialog the first time a protected
//    characteristic is used and the person types the PIN. Nothing is scanned or stored. A bond the transmitter
//    drops (JugglucoNG removes the bond when the transmitter ends an exchange) cannot be removed by an app; if
//    iOS keeps a stale one the person forgets the device in Settings > Bluetooth.
//  - The serial comes from the transmitter's serial characteristic, not from a QR code; the advertised name
//    ("CSAir " + the last four characters) is only checked against it.
//  - No MTU request, no alarm-clock wake-ups: the pending connection is the wake-up.
//  - The vendor-calibration takeover of a sensor that Juggluco's native code already runs does not exist here.
//
//  Never compiled here and never tried on a real sensor or on a phone: the pairing dialog, the timing of the
//  handshake inside the sensor's short advertising window and the Kotlin/Native engine are the open risks.
//

import CoreBluetooth
import Foundation
import os

enum CareSensAirConstants {
    static let displayName = "CareSens Air"
    /// i-SENS rates the sensor for 15 days; JugglucoNG's legacy storage holds 16 (4608 records).
    static let ratedLifetimeDays = 15
    /// A new session is announced to xDrip when its start moved by more than this.
    static let newSessionTolerance: Int64 = 60 * 60
    static let registrationReplyDelay: TimeInterval = 0.1
    static let controlAuthDelay: TimeInterval = 0.5
    static let defaultDeadline: TimeInterval = 15
    /// Pairing waits for a person to type the PIN.
    static let pairingDeadline: TimeInterval = 60
    static let subscribeRetryDelay: TimeInterval = 3
    static let maxSubscribeAttempts = 3
}

class CGMCareSensAirTransmitter: BluetoothTransmitter, CGMTransmitter {

    // MARK: - types

    private enum Stage {
        case idle, discovery, serial, software, registerSubscribe, registerReply, dataSubscribe, controlSubscribe
        case authReply, start, factory, clock, records, closed
    }

    private struct PendingRecord {
        let frame: [UInt8]
        let received: Int64
        let count: Int
        let index: Int
        let sensorTimestamp: Int64
    }

    // MARK: - properties

    private weak var cgmTransmitterDelegate: CGMTransmitterDelegate?

    private let log = OSLog(subsystem: ConstantsLog.subSystem, category: ConstantsLog.categoryCGMCareSensAir)

    private var released = false

    /// Bumped on every connect and disconnect, so delayed work of an older link does nothing.
    private var generation = 0
    private var stage: Stage = .idle
    private var deadlineToken = 0
    private var batchToken = 0

    private var characteristics = [CBUUID: CBCharacteristic]()
    private var software = CareSensAirVersion.v1_3
    private var verified = false
    private var syncClock = false
    private var startInfo: CareSensAirProtocol.StartInfo?
    private var factoryAssembler = CareSensAirInfoAssembler()
    private var askedCount = false
    private var endReceived = false
    private var newerClockOnOldSequence = false
    private var acceptedRecord = false
    private var batchCount = 0
    private var batchIndex = 0
    private var seenSequences = Set<Int>()
    private var ahead = [Int: PendingRecord]()
    private var subscribeAttempts = 0
    private var servicesHandled = false

    /// What survives a link: the session, the journal, the counters of the retry policy.
    private var session: CareSensAirSession?
    private var journal: CareSensAirJournal?
    private var failures = 0
    private var earlierRecordRequest = 0
    private var gapFrom = -1
    private var gapAttempts = 0
    private var outbox = [(date: Date, mgdl: Double, sequence: Int)]()

    private var state = CareSensAirDeviceState()
    private var stateLoadedForAddress: String?
    private var discoveredAdvertisedName: String?

    // MARK: - initialization

    init(address: String?, name: String?, bluetoothTransmitterDelegate: BluetoothTransmitterDelegate, cGMTransmitterDelegate: CGMTransmitterDelegate) {
        var newAddressAndName: BluetoothTransmitter.DeviceAddressAndName = .notYetConnected(expectedName: nil)
        if let address = address {
            newAddressAndName = .alreadyConnectedBefore(address: address, name: name)
        }

        self.cgmTransmitterDelegate = cGMTransmitterDelegate

        // The notifications are switched on by this driver, one characteristic at a time and in the order the
        // transmitter wants (registration, data, control), so the base class gets characteristic ids that do not
        // exist and turns nothing on by itself. The first scan is unfiltered (foreground only); later connections
        // use the stored address.
        super.init(
            addressAndName: newAddressAndName,
            CBUUID_Advertisement: nil,
            servicesCBUUIDs: nil,
            CBUUID_ReceiveCharacteristic: "00000000-0000-0000-0000-00000000CA01",
            CBUUID_WriteCharacteristic: "00000000-0000-0000-0000-00000000CA02",
            bluetoothTransmitterDelegate: bluetoothTransmitterDelegate
        )
    }

    // MARK: - state helpers

    private func nowSeconds() -> Int64 {
        return Int64(Date().timeIntervalSince1970)
    }

    private func loadStateIfNeeded() {
        guard let address = deviceAddress, stateLoadedForAddress != address else { return }
        state = CareSensAirDeviceStore.load(address: address)
        stateLoadedForAddress = address
    }

    private func updateState(_ change: (inout CareSensAirDeviceState) -> Void) {
        guard !released, let address = deviceAddress else { return }
        loadStateIfNeeded()
        state = CareSensAirDeviceStore.update(address: address, change)
    }

    private func logLine(_ message: String, type: OSLogType = .info) {
        trace("%{public}@", log: log, category: ConstantsLog.categoryCGMCareSensAir, type: type, message)
    }

    private func noteProblem(_ problem: CareSensAirLinkProblem) {
        logLine("CareSens Air link problem: \(problem.rawValue)", type: .error)
        updateState {
            $0.problem = problem
            $0.problemDate = Date()
        }
    }

    // MARK: - connection lifecycle

    override func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral, advertisementData: [String: Any], rssi RSSI: NSNumber) {
        // a stored address matches exactly
        if deviceAddress != nil {
            super.centralManager(central, didDiscover: peripheral, advertisementData: advertisementData, rssi: RSSI)
            return
        }

        // first connection: every advertisement named "CSAir ..." goes into the discovery list of the add screen,
        // the person picks the transmitter whose last four characters are on the box
        let name = (advertisementData[CBAdvertisementDataLocalNameKey] as? String) ?? peripheral.name
        guard let advertised = name, advertised.hasPrefix(CareSensAirGATT.advertisedNamePrefix) else { return }
        if offerDiscoveredPeripheral(peripheral, name: advertised, rssi: RSSI.intValue) {
            logLine("in didDiscover, CareSens Air candidate found, rssi \(RSSI.intValue)")
        }
    }

    override func listsOfferedPeripherals() -> Bool {
        true
    }

    override func willConnectToOfferedPeripheral(name: String?) {
        discoveredAdvertisedName = name
    }

    override func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        resetLinkState()
        super.centralManager(central, didConnect: peripheral)
        loadStateIfNeeded()
        if state.advertisedName == nil {
            updateState { $0.advertisedName = self.discoveredAdvertisedName ?? self.deviceName }
        }
        updateState { $0.lastConnectDate = Date() }
        arm(.discovery)
    }

    override func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        loadStateIfNeeded()
        // readings already computed are not lost
        deliverOutbox()
        if stage != .closed, stage != .idle, verified {
            noteProblem(.linkLost)
        }
        invalidateLink()
        super.centralManager(central, didDisconnectPeripheral: peripheral, error: error)
    }

    override func reconnectAfterDisconnect(_ central: CBCentralManager) {
        guard !released else { return }
        // after a failed link the transmitter gets some quiet time: 5, 10, 20, 40, then 80 seconds
        if failures > 0 {
            let delay = CareSensAirPolicy.reconnectDelay(failures: failures, hasDelivered: state.lastReadingDate != nil)
            runOnCentralQueue(after: delay) { [weak self] in
                guard let self = self, !self.released else { return }
                self.performReconnect(central)
            }
        } else {
            performReconnect(central)
        }
    }

    private func performReconnect(_ central: CBCentralManager) {
        super.reconnectAfterDisconnect(central)
    }

    override func prepareForRelease() {
        runOnCentralQueue { [weak self] in
            self?.released = true
            self?.invalidateLink()
        }
        super.prepareForRelease()
    }

    private func invalidateLink() {
        generation += 1
        deadlineToken += 1
        batchToken += 1
        stage = .closed
        verified = false
    }

    private func resetLinkState() {
        invalidateLink()
        stage = .idle
        characteristics = [:]
        verified = false
        syncClock = false
        startInfo = nil
        factoryAssembler = CareSensAirInfoAssembler()
        askedCount = false
        endReceived = false
        newerClockOnOldSequence = false
        acceptedRecord = false
        batchCount = 0
        batchIndex = 0
        seenSequences = []
        ahead = [:]
        subscribeAttempts = 0
        servicesHandled = false
    }

    // MARK: - stage machinery

    /// Moves to `next` and fails the link when nothing moves it on in time.
    private func arm(_ next: Stage, delay: TimeInterval = CareSensAirConstants.defaultDeadline) {
        stage = next
        deadlineToken += 1
        let token = deadlineToken
        let link = generation
        runOnCentralQueue(after: delay) { [weak self] in
            guard let self = self, !self.released, self.generation == link, self.deadlineToken == token, self.stage == next else { return }
            self.logLine("in arm, timed out in stage \(next)", type: .error)
            self.fail(next == .dataSubscribe || next == .registerSubscribe || next == .registerReply ? .pairingNotCompleted : .timedOut)
        }
    }

    /// Runs `action` after `delay` when the link and the stage are still the ones it was asked for in.
    private func after(_ delay: TimeInterval, _ action: @escaping () -> Void) {
        let link = generation
        let expected = stage
        runOnCentralQueue(after: delay) { [weak self] in
            guard let self = self, !self.released, self.generation == link, self.stage == expected else { return }
            action()
        }
    }

    /// Ends the link, remembers why, and lets the base class reconnect with the retry backoff.
    private func fail(_ problem: CareSensAirLinkProblem) {
        guard stage != .closed else { return }
        noteProblem(problem)
        failures = min(failures + 1, CareSensAirPolicy.maxFailureBackoffSteps)
        deliverOutbox()
        stage = .closed
        deadlineToken += 1
        batchToken += 1
        disconnect()
    }

    /// A batch is done: the link is dropped and the next one waits for the next record.
    private func retire() {
        stage = .closed
        deadlineToken += 1
        batchToken += 1
        disconnect()
    }

    // MARK: - discovery

    override func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        super.peripheral(peripheral, didDiscoverCharacteristicsFor: service, error: error)
        for characteristic in service.characteristics ?? [] {
            characteristics[characteristic.uuid] = characteristic
        }
        // the handshake starts when every discovered service has reported its characteristics
        guard let services = peripheral.services, !services.isEmpty, services.allSatisfy({ $0.characteristics != nil }) else { return }
        servicesDiscovered(peripheral)
    }

    private func servicesDiscovered(_ peripheral: CBPeripheral) {
        guard !servicesHandled, stage == .discovery else { return }
        servicesHandled = true

        let required = [CareSensAirGATT.serial, CareSensAirGATT.software, CareSensAirGATT.data, CareSensAirGATT.control].map { CBUUID(string: $0) }
        guard (peripheral.services ?? []).contains(where: { $0.uuid == CBUUID(string: CareSensAirGATT.service) }),
              required.allSatisfy({ characteristics[$0] != nil }) else {
            logLine("in servicesDiscovered, the CareSens Air service or one of its characteristics is missing", type: .error)
            giveUpOnWrongDevice()
            return
        }
        read(CareSensAirGATT.serial, next: .serial)
    }

    /// A device that does not speak the protocol: when it never answered it is forgotten (it was probably a
    /// different device with a similar name), otherwise the link is only dropped and tried again.
    private func giveUpOnWrongDevice() {
        loadStateIfNeeded()
        if state.serial == nil {
            if let address = deviceAddress {
                CareSensAirDeviceStore.clear(address: address)
            }
            stateLoadedForAddress = nil
            stage = .closed
            disconnectAndForget()
        } else {
            fail(.notACareSensAir)
        }
    }

    // MARK: - GATT helpers

    private func characteristic(_ uuid: String) -> CBCharacteristic? {
        return characteristics[CBUUID(string: uuid)]
    }

    private func read(_ uuid: String, next: Stage) {
        guard let target = characteristic(uuid) else {
            fail(.notACareSensAir)
            return
        }
        arm(next)
        readValueForCharacteristic(for: target)
    }

    private func subscribe(_ uuid: String, next: Stage) {
        guard let target = characteristic(uuid) else {
            fail(.notACareSensAir)
            return
        }
        arm(next, delay: next == .controlSubscribe ? CareSensAirConstants.defaultDeadline : CareSensAirConstants.pairingDeadline)
        setNotifyValue(true, for: target)
    }

    /// The transmitter's commands are written without response, as JugglucoNG does.
    @discardableResult
    private func write(_ uuid: String, _ bytes: [UInt8], next: Stage, logPayload: Bool = true) -> Bool {
        guard let target = characteristic(uuid) else {
            fail(.notACareSensAir)
            return false
        }
        arm(next)
        let type: CBCharacteristicWriteType = target.properties.contains(.writeWithoutResponse) ? .withoutResponse : .withResponse
        guard writeDataToPeripheral(data: Data(bytes), characteristicToWriteTo: target, type: type, logPayload: logPayload) else {
            fail(.writeFailed)
            return false
        }
        return true
    }

    private func ascii(_ bytes: [UInt8]) -> String {
        var text = bytes
        while text.last == 0 { text.removeLast() }
        return String(decoding: text, as: UTF8.self)
    }

    // MARK: - notifications switched on

    override func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        super.peripheral(peripheral, didUpdateNotificationStateFor: characteristic, error: error)
        guard !released, verified else { return }
        let uuid = characteristic.uuid

        if let error = error {
            logLine("in didUpdateNotificationStateFor, \(uuid.uuidString) could not be switched on: \(error.localizedDescription)", type: .error)
            guard stage == .registerSubscribe || stage == .dataSubscribe || stage == .controlSubscribe else { return }
            // a refusal because the link is not encrypted yet comes while the pairing dialog is open or after it
            // was dismissed: try a few more times, the person may still be typing the PIN
            subscribeAttempts += 1
            if subscribeAttempts >= CareSensAirConstants.maxSubscribeAttempts {
                fail(.pairingNotCompleted)
                return
            }
            let retryStage = stage
            let link = generation
            runOnCentralQueue(after: CareSensAirConstants.subscribeRetryDelay) { [weak self] in
                guard let self = self, !self.released, self.generation == link, self.stage == retryStage else { return }
                switch retryStage {
                case .registerSubscribe: self.subscribe(CareSensAirGATT.registration, next: .registerSubscribe)
                case .dataSubscribe: self.subscribe(CareSensAirGATT.data, next: .dataSubscribe)
                default: self.subscribe(CareSensAirGATT.control, next: .controlSubscribe)
                }
            }
            return
        }

        subscribeAttempts = 0
        if stage == .registerSubscribe && uuid == CBUUID(string: CareSensAirGATT.registration) {
            after(CareSensAirConstants.registrationReplyDelay) { [weak self] in
                guard let self = self else { return }
                let unused = !self.state.registrationRefused && !self.state.registered && self.session == nil
                self.write(CareSensAirGATT.registration, CareSensAirProtocol.registerApp(unusedSensor: unused), next: .registerReply)
            }
        } else if stage == .dataSubscribe && uuid == CBUUID(string: CareSensAirGATT.data) {
            subscribe(CareSensAirGATT.control, next: .controlSubscribe)
        } else if stage == .controlSubscribe && uuid == CBUUID(string: CareSensAirGATT.control) {
            after(CareSensAirConstants.controlAuthDelay) { [weak self] in
                guard let self = self else { return }
                guard let auth = CareSensAirProtocol.authentication(software: self.software, transmitterSerial: self.state.serial ?? "") else {
                    self.fail(.serialUnreadable)
                    return
                }
                self.write(CareSensAirGATT.control, auth, next: .authReply, logPayload: false)
            }
        }
    }

    // MARK: - values

    override func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        super.peripheral(peripheral, didUpdateValueFor: characteristic, error: error)
        guard !released, stage != .closed, stage != .idle else { return }
        let uuid = characteristic.uuid

        if stage == .serial && uuid == CBUUID(string: CareSensAirGATT.serial) {
            handleSerial(error: error, value: characteristic.value)
            return
        }
        if stage == .software && uuid == CBUUID(string: CareSensAirGATT.software) {
            handleSoftware(error: error, value: characteristic.value)
            return
        }
        guard error == nil, verified, let value = characteristic.value else { return }
        let frame = [UInt8](value)
        let received = nowSeconds()

        if uuid == CBUUID(string: CareSensAirGATT.registration), stage == .registerReply {
            handleRegistration(frame)
        } else if uuid == CBUUID(string: CareSensAirGATT.control) {
            handleControl(frame)
        } else if uuid == CBUUID(string: CareSensAirGATT.data), stage == .records {
            handleRecords(frame, received: received)
        }
    }

    private func handleSerial(error: Error?, value: Data?) {
        guard error == nil, let value = value else {
            fail(.serialUnreadable)
            return
        }
        let identity = ascii([UInt8](value))
        guard identity.utf8.count == 12, identity.utf8.allSatisfy(CareSensAirBytes.isVisibleAscii) else {
            logLine("in handleSerial, the serial is not 12 visible characters", type: .error)
            giveUpOnWrongDevice()
            return
        }
        loadStateIfNeeded()
        if let stored = state.serial, stored != identity {
            // the same peripheral identifier with another serial: not the sensor this was set up for
            logLine("in handleSerial, the serial differs from the stored one", type: .error)
            fail(.notACareSensAir)
            return
        }
        // the advertised name carries the last four characters of the serial: a mismatch is only worth a note
        if let name = state.advertisedName ?? deviceName, name.hasPrefix(CareSensAirGATT.advertisedNamePrefix),
           !name.hasSuffix(String(identity.suffix(4))) {
            logLine("in handleSerial, the advertised name does not end with the last four serial characters", type: .error)
        }
        updateState { $0.serial = identity }
        if journal == nil {
            journal = CareSensAirJournal(directory: CareSensAirJournal.defaultDirectory(forSerial: identity))
        }
        verified = true
        read(CareSensAirGATT.software, next: .software)
    }

    private func handleSoftware(error: Error?, value: Data?) {
        guard error == nil, let value = value else {
            fail(.serialUnreadable)
            return
        }
        software = CareSensAirVersion.parse(ascii([UInt8](value)))
        updateState { $0.firmware = self.software.text }
        if software >= CareSensAirVersion.v1_5 && characteristic(CareSensAirGATT.registration) == nil {
            logLine("in handleSoftware, the registration characteristic is missing", type: .error)
            fail(.notACareSensAir)
            return
        }
        guard restoreSession() else { return }
        if software >= CareSensAirVersion.v1_5 {
            after(0.1) { [weak self] in self?.subscribe(CareSensAirGATT.registration, next: .registerSubscribe) }
        } else {
            after(0.1) { [weak self] in self?.subscribe(CareSensAirGATT.data, next: .dataSubscribe) }
        }
    }

    private func handleRegistration(_ frame: [UInt8]) {
        guard CareSensAirBytes.hasHeader(frame, opcode: 0xC0, subOpcode: 3), let reply = CareSensAirProtocol.parseRegistration(frame) else { return }
        if reply.accepted {
            updateState { $0.registered = true }
            subscribe(CareSensAirGATT.data, next: .dataSubscribe)
        } else {
            if (1...127).contains(reply.statusCode) {
                updateState { $0.registrationRefused = true }
            }
            logLine("in handleRegistration, registration failed (\(reply.statusCode))", type: .error)
            fail(.registrationRefused)
        }
    }

    private func handleControl(_ frame: [UInt8]) {
        if CareSensAirBytes.hasHeader(frame, opcode: 0xCC, subOpcode: 2) {
            endReceived = true
            if stage == .records {
                settleBatch()
            } else {
                fail(.transmitterEnded)
            }
            return
        }
        if CareSensAirBytes.hasHeader(frame, opcode: 0xCD, subOpcode: 2) {
            fail(.transmitterReset)
            return
        }
        switch stage {
        case .authReply where CareSensAirBytes.hasHeader(frame, opcode: 0xC0, subOpcode: 1):
            handleAuthReply(frame)
        case .start where CareSensAirBytes.hasHeader(frame, opcode: 0xC0, subOpcode: 2):
            handleStartInfo(frame)
        case .factory where frame.count >= 2 && frame[0] == 0xC2:
            handleFactory(frame)
        case .clock where CareSensAirBytes.hasHeader(frame, opcode: 0xC3, subOpcode: 2):
            requestRecords()
        default:
            break
        }
    }

    private func handleAuthReply(_ frame: [UInt8]) {
        guard let info = CareSensAirProtocol.parseApplicationInfo(frame, software: software) else {
            fail(.authenticationFailed)
            return
        }
        if info.keyCheckResult == 0 {
            fail(.authenticationFailed)
            return
        }
        if let qc = info.qcResult, qc != 0, qc != 16 {
            logLine("in handleAuthReply, transmitter QC flag \(qc)", type: .error)
        }
        syncClock = abs(nowSeconds() - info.deviceTimeSeconds) >= Int64(info.adcInterval / 5000)
        if session == nil {
            write(CareSensAirGATT.control, CareSensAirProtocol.requestStartInfo(), next: .start)
        } else {
            requestRecordsOrSync()
        }
    }

    private func handleStartInfo(_ frame: [UInt8]) {
        guard let info = CareSensAirProtocol.parseStartInfo(frame, software: software) else {
            fail(.factoryTransfer)
            return
        }
        startInfo = info
        write(CareSensAirGATT.control, CareSensAirProtocol.requestFactoryInfo(), next: .factory)
    }

    private func handleFactory(_ frame: [UInt8]) {
        switch factoryAssembler.accept(frame) {
        case .pending:
            arm(.factory)
        case .rejected(let failure):
            logLine("in handleFactory, the factory transfer failed: \(failure)", type: .error)
            fail(.factoryTransfer)
        case .verified(let verifiedTransfer):
            guard let info = startInfo, let journal = journal else {
                fail(.factoryTransfer)
                return
            }
            // the sensor's start: kept when this sensor already has one (a journal that was lost), else now minus
            // the seconds the transmitter says it has been running (unsigned 32 bit, like the legacy code)
            let startSeconds = state.sensorStartSeconds > 0 ? state.sensorStartSeconds : ((nowSeconds() - info.elapsedSeconds) & 0xFFFF_FFFF)
            guard let block = CareSensAirKotlinEngine.buildFactoryBlock(startSeconds: startSeconds, eapp: info.eapp, vref: info.vref,
                                                                         wire: verifiedTransfer.payloadWithChecksum,
                                                                         chunkSizes: verifiedTransfer.wireChunkSizes),
                  let engine = CareSensAirKotlinEngine(factoryBlock: block) else {
                logLine("in handleFactory, the factory block is not usable", type: .error)
                fail(.factoryTransfer)
                return
            }
            let config = CareSensAirJournal.Config(packed: block, startSeconds: startSeconds)
            do {
                try journal.saveConfig(config)
            } catch {
                logLine("in handleFactory, the journal could not be written: \(error)", type: .error)
                fail(.storageFailed)
                return
            }
            session = CareSensAirSession(journal: journal, config: config, engine: engine)
            let header = verifiedTransfer.header
            updateState {
                $0.sensorStartSeconds = startSeconds
                $0.sensorId = header.sensorId
                $0.lot = header.lot
                $0.expiry = header.expiry
            }
            announceSensorStartIfNeeded()
            requestRecordsOrSync()
        }
    }

    private func requestRecordsOrSync() {
        if syncClock, let frame = CareSensAirProtocol.syncTime(unixSeconds: nowSeconds()) {
            write(CareSensAirGATT.control, frame, next: .clock)
        } else {
            requestRecords()
        }
    }

    private func requestRecords() {
        guard let session = session else {
            fail(.storageFailed)
            return
        }
        // the earlier cursor is a wire retry only; the session still rejects consumed sequences
        let cursor = CareSensAirPolicy.requestCursor(sessionCursor: session.cursor, earlier: earlierRecordRequest)
        guard let frame = CareSensAirProtocol.requestRecords(lastProcessedSequence: Int64(cursor)) else { return }
        write(CareSensAirGATT.data, frame, next: .records)
    }

    // MARK: - session restore

    /// Opens the saved session (if there is one) from the journal and delivers what it had not delivered yet.
    /// Returns false when the link was ended because the journal or the engine could not be used.
    private func restoreSession() -> Bool {
        if session != nil { return true }
        guard let journal = journal else { return true }
        do {
            guard let config = try journal.loadConfig() else { return true }
            guard let engine = CareSensAirKotlinEngine(factoryBlock: config.packed) else {
                fail(.calculationFailed)
                return false
            }
            let restored = CareSensAirSession(journal: journal, config: config, engine: engine)
            let history = try restored.recover()
            session = restored
            updateState {
                $0.sensorStartSeconds = config.startSeconds
                $0.missingFrom = restored.firstMissingRange?.lowerBound
                $0.missingTo = restored.firstMissingRange?.upperBound
            }
            for computed in history where computed.output.sequence > state.deliveredSequence {
                enqueue(computed)
            }
            announceSensorStartIfNeeded()
            deliverOutbox()
            return true
        } catch is CareSensAirJournal.CorruptJournal {
            // a damaged journal is set aside: the next handshake starts a new one from the transmitter's own records
            logLine("in restoreSession, the journal is damaged and is dropped", type: .error)
            journal.clear()
            updateState { $0.deliveredSequence = 0 }
            fail(.storageFailed)
            return false
        } catch {
            logLine("in restoreSession, the saved session could not be restored: \(error)", type: .error)
            fail(error is CareSensAirSession.CalculationFailure ? .calculationFailed : .storageFailed)
            return false
        }
    }

    // MARK: - records

    private func handleRecords(_ frame: [UInt8], received: Int64) {
        if let count = CareSensAirProtocol.parseRecordCount(frame) {
            batchCount = count
            batchIndex = 0
            if !askedCount {
                askedCount = true
                write(CareSensAirGATT.data, CareSensAirProtocol.requestRecordCount(), next: .records)
            }
            if count == 0 || !seenSequences.isEmpty {
                settleBatch()
            } else {
                arm(.records)
            }
            return
        }
        guard let record = CareSensAirProtocol.parseRecord(frame), let session = session else { return }
        batchIndex += 1
        guard record.sequence >= 1, record.sequence <= Int64(CareSensAirFactoryConfig.maxSequence) else { return }
        let sequence = Int(record.sequence)
        if seenSequences.insert(sequence).inserted {
            let pending = PendingRecord(frame: frame, received: received, count: batchCount, index: batchIndex, sensorTimestamp: record.sensorTimestampSeconds)
            if sequence == session.cursor + 1 {
                acceptRecord(pending)
                drainAhead()
            } else if sequence > session.cursor {
                ahead[sequence] = pending
            } else if session.lastSensorTimestamp > 0 && record.sensorTimestampSeconds > session.lastSensorTimestamp + 60 {
                newerClockOnOldSequence = true
            }
        }
        guard stage == .records else { return }
        // the count is advisory: quiescence also completes a batch without a count and lets late or out-of-order
        // frames arrive before a gap is declared real
        settleBatch(delay: batchCount > seenSequences.count ? 3 : 1)
    }

    private func drainAhead() {
        guard let session = session else { return }
        while let next = ahead.removeValue(forKey: session.cursor + 1) {
            acceptRecord(next)
        }
    }

    private func acceptRecord(_ record: PendingRecord, allowGap: Bool = false) {
        guard let session = session else { return }
        let arrival: CareSensAirSession.Arrival
        do {
            arrival = try session.receive(frame: record.frame, now: record.received, batchCount: record.count, batchIndex: record.index, allowGap: allowGap)
        } catch {
            // the session may be ahead of its journal now: drop it, the next link rebuilds it from the journal
            logLine("in acceptRecord, \(error)", type: .error)
            self.session = nil
            fail(error is CareSensAirSession.CalculationFailure ? .calculationFailed : .storageFailed)
            return
        }
        guard case .accepted(let computed) = arrival else { return }
        acceptedRecord = true
        earlierRecordRequest = 0
        if let computed = computed {
            enqueue(computed)
        } else {
            logLine("in acceptRecord, record \(session.cursor) gave no usable value")
        }
    }

    private func settleBatch(delay: TimeInterval = 1) {
        arm(.records)
        batchToken += 1
        let token = batchToken
        let link = generation
        runOnCentralQueue(after: delay) { [weak self] in
            guard let self = self, !self.released, self.generation == link, self.batchToken == token, self.stage == .records else { return }
            self.finishBatch()
        }
    }

    private func finishBatch() {
        guard let session = session else { return }
        var skippedGap = false
        while let first = ahead.keys.min() {
            // the first retained sequence may advance between requests: the retries are bounded by the unchanged
            // cursor, so a moving retention window cannot stall the session
            if gapFrom == session.cursor {
                gapAttempts += 1
            } else {
                gapFrom = session.cursor
                gapAttempts = 1
            }
            if gapAttempts < CareSensAirPolicy.gapAttempts {
                deliverOutbox()
                logLine("in finishBatch, record gap before \(first); retrying from the last received sequence", type: .error)
                fail(.recordGap)
                return
            }
            logLine("in finishBatch, raw records \(session.cursor + 1) through \(first - 1) are unavailable and given up", type: .error)
            if let pending = ahead.removeValue(forKey: first) {
                acceptRecord(pending, allowGap: true)
            }
            skippedGap = true
            drainAhead()
        }
        guard stage == .records else { return }
        if skippedGap {
            updateState {
                $0.missingFrom = session.firstMissingRange?.lowerBound
                $0.missingTo = session.firstMissingRange?.upperBound
            }
        }
        deliverOutbox()

        earlierRecordRequest = CareSensAirPolicy.nextEarlierRequest(
            current: earlierRecordRequest, cursor: session.cursor, lastMeasurementSeconds: session.lastMeasurementSeconds, now: nowSeconds(),
            askedCount: askedCount, batchCount: batchCount, acceptedRecord: acceptedRecord, newerClockOnOldSequence: newerClockOnOldSequence)

        failures = 0
        if !acceptedRecord && newerClockOnOldSequence {
            noteProblem(.sequenceMayHaveReset)
        } else if acceptedRecord {
            updateState {
                if $0.problem == .linkLost || $0.problem == .timedOut || $0.problem == .recordGap || $0.problem == .sequenceMayHaveReset {
                    $0.problem = nil
                    $0.problemDate = nil
                }
            }
        }
        logLine("in finishBatch, batch complete: cursor \(session.cursor), \(seenSequences.count) records seen\(endReceived ? ", the transmitter ended the exchange" : "")")
        retire()
    }

    // MARK: - delivery to xDrip

    private func enqueue(_ computed: CareSensAirSession.Computed) {
        outbox.append((date: Date(timeIntervalSince1970: Double(computed.output.timestampSeconds)),
                       mgdl: computed.output.glucoseMgdl.rounded(),
                       sequence: computed.output.sequence))
    }

    private func announceSensorStartIfNeeded() {
        let start = state.sensorStartSeconds
        guard start > 0 else { return }
        let announced = state.announcedStartSeconds
        guard announced == 0 || abs(start - announced) > CareSensAirConstants.newSessionTolerance else { return }
        updateState { $0.announcedStartSeconds = start }
        let date = Date(timeIntervalSince1970: Double(start))
        DispatchQueue.main.async { [weak self] in
            self?.cgmTransmitterDelegate?.newSensorDetected(sensorStartDate: date)
        }
    }

    /// Hands everything computed since the last call to xDrip, newest first (the older ones as backfill). Runs on
    /// the central queue; xDrip is called on main.
    private func deliverOutbox() {
        guard !outbox.isEmpty else { return }
        let items = outbox.sorted { $0.date > $1.date }
        outbox.removeAll()
        guard let newest = items.first else { return }

        let now = Date()
        var glucoseData = [GlucoseData]()
        for item in items {
            glucoseData.append(GlucoseData(timeStamp: item.date, glucoseLevelRaw: item.mgdl, backfilledAt: item.date == newest.date ? nil : now))
        }
        let start = state.sensorStartSeconds
        let age: TimeInterval? = start > 0 ? max(0, newest.date.timeIntervalSince1970 - Double(start)) : nil
        let highest = items.map { $0.sequence }.max() ?? 0
        updateState {
            $0.lastReadingDate = newest.date
            $0.lastReadingMgdl = newest.mgdl
        }
        let data = glucoseData
        DispatchQueue.main.async { [weak self] in
            guard let self = self, let delegate = self.cgmTransmitterDelegate else { return }
            var delivered = data
            delegate.cgmTransmitterInfoReceived(glucoseData: &delivered, transmitterBatteryInfo: nil, sensorAge: age)
            // The watermark that keeps `restoreSession` from replaying the journal moves only after xDrip has the
            // readings: if the app ends before this closure runs, the next start replays them from the journal
            // (xDrip drops a duplicate timestamp) instead of losing them.
            self.runOnCentralQueue { [weak self] in
                self?.updateState { $0.deliveredSequence = max($0.deliveredSequence, highest) }
            }
        }
    }

    // MARK: - CGMTransmitter

    func cgmTransmitterType() -> CGMTransmitterType {
        return .careSensAir
    }

    func maxSensorAgeInDays() -> Double? {
        return Double(CareSensAirConstants.ratedLifetimeDays)
    }

    /// The transmitter reports an error code and no value while the sensor settles, and the engine withholds what it
    /// cannot stand behind; an xDrip warm-up on top would only hide a new sensor's first readings.
    func sensorWarmupDurationInMinutes() -> Double? { 0 }

    func needsSensorStartTime() -> Bool { false }

    /// Values are mg/dL from the engine's factory-calibrated curve; a fingerstick is applied by xDrip's weighted
    /// calibration on top (`FactoryValueXDripCalibrator`), nothing is written to the sensor.
    func isWebOOPEnabled() -> Bool { true }

    func overruleIsWebOOPEnabled() -> Bool { true }

    func nonWebOOPAllowed() -> Bool { false }

    func getCBUUID_Service() -> String { return CareSensAirGATT.service }

    func getCBUUID_Receive() -> String { return CareSensAirGATT.data }
}
