//
//  CGMSibionicsGs3Transmitter.swift
//  xdrip
//
//  Direct Bluetooth driver for the Sibionics GS3 sold in China, ported from Glucy (formerly JugglucoNG)
//  `drivers/sibionics/SibionicsGs3BleManager.kt`, GPL-3.0, see THIRD_PARTY_NOTICES.md. The frames are in
//  `SibionicsGs3Protocol.swift`, the handshake, the times and the values of the records in `SibionicsGs3Session.swift`; this
//  file owns the connection.
//
//  One link runs: read the serial number (the protocol identity), switch the notifications on, authenticate (V3, falling back
//  to V2), read the sensor's clock, activate a factory new sensor, ask for the records after the last one stored, then take the
//  records the sensor pushes every minute. A page that the phone clock would date in the future is not stored.
//
//  Differences from the reference that the platform forces:
//  - iOS does not give the Bluetooth address, so the identity comes only from 2A25 or the advertisement (both stored).
//  - There is no scan for the advertisement while reconnecting: iOS keeps a pending connection by the stored identifier.
//  - Timers only run while the app is awake, so a timer that fires late never drops a link.
//  - xDrip does not rewrite stored values, so a late correction of a value already given to it is not applied there.
//
//  Never compiled here and never tried on a real sensor or a phone, and the protocol is only partly confirmed on sensors.
//

import CoreBluetooth
import Foundation
import os

class CGMSibionicsGs3Transmitter: BluetoothTransmitter, CGMTransmitter {

    // MARK: - types

    private enum Stage {
        case idle, discovery, readingIdentity, subscribing, handshake, streaming, closed
    }

    // MARK: - properties

    private weak var cgmTransmitterDelegate: CGMTransmitterDelegate?

    private let log = OSLog(subsystem: ConstantsLog.subSystem, category: ConstantsLog.categoryCGMSibionicsGs3)

    private var released = false

    /// Bumped on every connect and disconnect, so delayed work of an older link does nothing.
    private var generation = 0
    private var stage: Stage = .idle
    private var stepToken = 0
    private var stepKey = ""
    private var staleToken = 0
    private var watchdogToken = 0
    private var deliveryToken = 0

    private var characteristics = [CBUUID: CBCharacteristic]()
    private var servicesHandled = false
    private var session: SibionicsGs3Session?
    private var processor: SibionicsGs3PageProcessor?
    private var lastPageAt = Date()
    private var lastFrameAt = Date()

    /// Readings waiting to be handed to xDrip, and the progress to write down when it has them.
    private var outbox = [SibionicsGs3Reading]()
    private var pendingProgress: SibionicsGs3Progress?

    private var failures = 0

    private var state = SibionicsGs3DeviceState()
    private var stateLoadedForAddress: String?
    private var discoveredAdvertisedName: String?
    /// The identity MACs seen in advertisements, by peripheral identifier.
    private var advertisedIdentities = [String: [UInt8]]()

    // MARK: - initialization

    init(address: String?, name: String?, bluetoothTransmitterDelegate: BluetoothTransmitterDelegate, cGMTransmitterDelegate: CGMTransmitterDelegate) {
        var newAddressAndName: BluetoothTransmitter.DeviceAddressAndName = .notYetConnected(expectedName: nil)
        if let address = address {
            newAddressAndName = .alreadyConnectedBefore(address: address, name: name)
        }

        self.cgmTransmitterDelegate = cGMTransmitterDelegate

        // The notifications are switched on by this driver after the serial number is read, so the base class gets
        // characteristic ids that do not exist and turns nothing on by itself. The scan is filtered by the FF30 service, which
        // also lets it run in the background.
        super.init(
            addressAndName: newAddressAndName,
            CBUUID_Advertisement: SibionicsGs3Protocol.serviceUUID,
            servicesCBUUIDs: [
                CBUUID(string: SibionicsGs3Protocol.serviceUUID),
                CBUUID(string: SibionicsGs3Protocol.deviceInformationServiceUUID)
            ],
            CBUUID_ReceiveCharacteristic: "00000000-0000-0000-0000-00000000A511",
            CBUUID_WriteCharacteristic: "00000000-0000-0000-0000-00000000A512",
            bluetoothTransmitterDelegate: bluetoothTransmitterDelegate
        )

        runOnCentralQueue { [weak self] in
            self?.loadStateIfNeeded()
        }
    }

    // MARK: - state helpers

    private func nowMilliseconds() -> Int64 {
        Int64(Date().timeIntervalSince1970 * 1000)
    }

    private func loadStateIfNeeded() {
        guard let address = deviceAddress, stateLoadedForAddress != address else { return }
        state = SibionicsGs3DeviceStore.load(address: address)
        stateLoadedForAddress = address
    }

    private func reloadState() {
        stateLoadedForAddress = nil
        loadStateIfNeeded()
    }

    private func updateState(_ change: (inout SibionicsGs3DeviceState) -> Void) {
        guard !released, let address = deviceAddress else { return }
        loadStateIfNeeded()
        state = SibionicsGs3DeviceStore.update(address: address, change)
    }

    private func logLine(_ message: String, type: OSLogType = .info) {
        trace("%{public}@", log: log, category: ConstantsLog.categoryCGMSibionicsGs3, type: type, message)
    }

    private func noteProblem(_ problem: SibionicsGs3LinkProblem) {
        logLine("GS3 China link problem: \(problem.rawValue)", type: .error)
        updateState {
            $0.problem = problem
            $0.problemDate = Date()
        }
    }

    // MARK: - connection lifecycle

    override func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral, advertisementData: [String: Any], rssi RSSI: NSNumber) {
        rememberIdentity(in: advertisementData, of: peripheral.identifier.uuidString)

        // a stored address matches exactly
        if deviceAddress != nil {
            super.centralManager(central, didDiscover: peripheral, advertisementData: advertisementData, rssi: RSSI)
            return
        }

        // first connection: every candidate goes into the list of the add screen and the person picks the sensor
        let name = (advertisementData[CBAdvertisementDataLocalNameKey] as? String) ?? peripheral.name
        guard SibionicsGs3Policy.isCandidate(name: name), let name else { return }
        if offerDiscoveredPeripheral(peripheral, name: name, rssi: RSSI.intValue) {
            logLine("in didDiscover, GS3 China candidate found, rssi \(RSSI.intValue)")
        }
    }

    private func rememberIdentity(in advertisementData: [String: Any], of identifier: String) {
        let manufacturer = advertisementData[CBAdvertisementDataManufacturerDataKey] as? Data
        let serviceData = (advertisementData[CBAdvertisementDataServiceDataKey] as? [CBUUID: Data])?[CBUUID(string: SibionicsGs3Protocol.serviceDataUUID)]
        guard let mac = SibionicsGs3Identity.macFromAdvertisement(
            manufacturerData: manufacturer.map { [UInt8]($0) },
            serviceData: serviceData.map { [UInt8]($0) }
        ) else { return }
        advertisedIdentities[identifier] = mac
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
        reloadState()
        let advertised = advertisedIdentities[peripheral.identifier.uuidString]
        let name = discoveredAdvertisedName ?? deviceName
        updateState {
            $0.lastConnectDate = Date()
            if $0.advertisedName == nil { $0.advertisedName = name }
            if $0.identity == nil { $0.identity = advertised }
        }
        lastFrameAt = Date()
        armLinkWatchdog()
        stage = .discovery
        armStage(.discovery, after: SibionicsGs3Constants.discoveryDeadline)
    }

    override func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        loadStateIfNeeded()
        // readings already received are not lost
        deliver()
        if stage == .handshake || stage == .streaming {
            noteProblem(.linkLost)
        }
        invalidateLink()
        super.centralManager(central, didDisconnectPeripheral: peripheral, error: error)
    }

    override func reconnectAfterDisconnect(_ central: CBCentralManager) {
        guard !released else { return }
        // after a failed link the sensor gets some quiet time
        if failures > 0 {
            let delay = SibionicsGs3Policy.reconnectDelay(failures: failures, hasDelivered: state.lastReadingDate != nil)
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
        stepToken += 1
        staleToken += 1
        watchdogToken += 1
        deliveryToken += 1
        stepKey = ""
        stage = .closed
        session = nil
        processor = nil
    }

    private func resetLinkState() {
        invalidateLink()
        stage = .idle
        characteristics = [:]
        servicesHandled = false
    }

    // MARK: - deadlines

    /// Runs `work` after `delay` unless the link changed or another deadline replaced this one.
    private func armStep(_ delay: TimeInterval, _ work: @escaping () -> Void) {
        stepToken += 1
        let token = stepToken
        let link = generation
        runOnCentralQueue(after: delay) { [weak self] in
            guard let self = self, !self.released, self.generation == link, self.stepToken == token else { return }
            work()
        }
    }

    /// Drops the link when the discovery stage does not move on.
    private func armStage(_ expected: Stage, after delay: TimeInterval) {
        armStep(delay) { [weak self] in
            guard let self = self, self.stage == expected else { return }
            self.logLine("in armStage, timed out in stage \(expected)", type: .error)
            self.fail(.timedOut)
        }
    }

    /// Ends the link, remembers why and lets the base class reconnect after a pause.
    private func fail(_ problem: SibionicsGs3LinkProblem) {
        guard stage != .closed else { return }
        noteProblem(problem)
        failures = min(failures + 1, 6)
        deliver()
        invalidateLink()
        disconnect()
    }

    // MARK: - discovery

    override func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        super.peripheral(peripheral, didDiscoverCharacteristicsFor: service, error: error)
        for characteristic in service.characteristics ?? [] {
            characteristics[characteristic.uuid] = characteristic
        }
        // the setup starts when every discovered service has reported its characteristics
        guard let services = peripheral.services, !services.isEmpty, services.allSatisfy({ $0.characteristics != nil }) else { return }
        servicesDiscovered()
    }

    private func characteristic(_ uuid: String) -> CBCharacteristic? {
        characteristics[CBUUID(string: uuid)]
    }

    private func servicesDiscovered() {
        guard !servicesHandled, stage == .discovery else { return }
        servicesHandled = true

        guard characteristic(SibionicsGs3Protocol.notifyUUID) != nil, characteristic(SibionicsGs3Protocol.writeUUID) != nil else {
            logLine("in servicesDiscovered, the FF30 characteristics are missing", type: .error)
            giveUpOnWrongDevice()
            return
        }
        guard let serialNumber = characteristic(SibionicsGs3Protocol.serialNumberUUID) else {
            logLine("in servicesDiscovered, there is no serial number characteristic")
            subscribe()
            return
        }
        stage = .readingIdentity
        armStep(SibionicsGs3Constants.identityReadDeadline) { [weak self] in
            guard let self = self, self.stage == .readingIdentity else { return }
            self.logLine("in servicesDiscovered, the serial number read timed out", type: .error)
            self.subscribe()
        }
        readValueForCharacteristic(for: serialNumber)
    }

    /// A device without the characteristics: when it never answered it is forgotten (it was probably a different device),
    /// otherwise the link is only dropped and tried again.
    private func giveUpOnWrongDevice() {
        loadStateIfNeeded()
        if state.sensorStartDate == nil && state.lastReadingDate == nil {
            if let address = deviceAddress {
                SibionicsGs3DeviceStore.clear(address: address)
            }
            stateLoadedForAddress = nil
            invalidateLink()
            disconnectAndForget()
        } else {
            fail(.notAGs3)
        }
    }

    private func subscribe() {
        guard let notify = characteristic(SibionicsGs3Protocol.notifyUUID) else { return }
        stage = .subscribing
        armStep(SibionicsGs3Constants.subscribeDeadline) { [weak self] in
            guard let self = self, self.stage == .subscribing else { return }
            self.logLine("in subscribe, the notifications were never confirmed; starting the handshake", type: .error)
            self.startHandshake()
        }
        setNotifyValue(true, for: notify)
    }

    override func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        super.peripheral(peripheral, didUpdateNotificationStateFor: characteristic, error: error)
        guard !released, stage == .subscribing, characteristic.uuid == CBUUID(string: SibionicsGs3Protocol.notifyUUID) else { return }
        startHandshake()
    }

    // MARK: - handshake

    private func startHandshake() {
        guard stage == .subscribing else { return }
        loadStateIfNeeded()
        guard let identity = state.identity, identity.count == 6 else {
            // the Bluetooth address is never the protocol identity: without 2A25 or an advertisement there is nothing correct
            // to authenticate with
            fail(.identityUnavailable)
            return
        }
        stage = .handshake
        stepKey = ""
        processor = SibionicsGs3PageProcessor(progress: state.progress)
        let newSession = SibionicsGs3Session(mac: identity, initialCursor: state.progress.cursor)
        session = newSession
        logLine("handshake identity=\(SibionicsGs3Identity.format(identity)) cursor=\(state.progress.cursor)")
        apply(newSession.start())
    }

    private func apply(_ actions: [SibionicsGs3Session.Action]) {
        guard let current = session else { return }
        for action in actions {
            switch action {
            case let .send(request):
                transmit(request)
            case let .page(page):
                handle(page, of: current)
            case let .note(text):
                logLine(text)
            case let .failed(failure, reason):
                logLine("session failed: \(reason)", type: .error)
                switch failure {
                case .authRejected: fail(.authRejected)
                case .boundToAnotherAccount: fail(.boundToAnotherAccount)
                case .bindRejected: fail(.bindRejected)
                case .noReply: fail(.timedOut)
                }
                return
            }
        }
        guard current === session else { return }
        switch current.state {
        case .streaming:
            stepToken += 1
            stepKey = ""
            if stage != .streaming {
                enterStreaming(current)
            }
        case .waitingAuth:
            armSessionDeadline(key: "auth-\(current.authAttempt?.rawValue ?? "")-\(current.sendCount)", after: SibionicsGs3Constants.authStepDeadline)
        case .idle, .failed:
            break
        default:
            armSessionDeadline(key: "\(current.state.rawValue)-\(current.sendCount)", after: SibionicsGs3Constants.handshakeStepDeadline)
        }
    }

    /// One deadline per request: an ignored notification sends nothing and so cannot extend it.
    private func armSessionDeadline(key: String, after delay: TimeInterval) {
        guard key != stepKey else { return }
        stepKey = key
        armStep(delay) { [weak self] in
            guard let self = self, let session = self.session else { return }
            self.stepKey = ""
            self.logLine("step timeout in \(session.state.rawValue)")
            self.apply(session.onStepTimeout())
        }
    }

    private func transmit(_ request: SibionicsGs3Session.Request) {
        guard let write = characteristic(SibionicsGs3Protocol.writeUUID) else { return }
        // the authentication frames carry the session key (in plain they are the key): only their length is logged
        logLine("sending \(request.label) " + (request.sensitive ? "(\(request.wire.count) bytes, redacted)" : SibionicsGs3Protocol.hex(request.plain)))
        let type: CBCharacteristicWriteType = write.properties.contains(.write) ? .withResponse : .withoutResponse
        _ = writeDataToPeripheral(data: Data(request.wire), characteristicToWriteTo: write, type: type, logPayload: !request.sensitive)
    }

    private func enterStreaming(_ current: SibionicsGs3Session) {
        stage = .streaming
        failures = 0
        lastPageAt = Date()
        armStaleCheck()
        updateState {
            $0.usesV2 = !current.isV3
            if let clock = current.clock { $0.activationTimeSeconds = clock.activationTimeSeconds }
            if $0.problem == .linkLost || $0.problem == .timedOut || $0.problem == .noData || $0.problem == .identityUnavailable {
                $0.problem = nil
                $0.problemDate = nil
            }
        }
        logLine("streaming, v3 \(current.isV3), cipher \(current.cipher.rawValue)")
    }

    // MARK: - notifications

    override func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        super.peripheral(peripheral, didUpdateValueFor: characteristic, error: error)
        guard !released else { return }

        if characteristic.uuid == CBUUID(string: SibionicsGs3Protocol.serialNumberUUID) {
            guard stage == .readingIdentity else { return }
            if error == nil, let value = characteristic.value {
                let mac = SibionicsGs3Identity.macFromSerialNumber([UInt8](value))
                logLine("serial number read, identity \(mac.map(SibionicsGs3Identity.format) ?? "none")")
                if let mac {
                    updateState { $0.identity = mac }
                }
            }
            subscribe()
            return
        }

        guard error == nil, characteristic.uuid == CBUUID(string: SibionicsGs3Protocol.notifyUUID),
              let value = characteristic.value, let current = session else { return }
        lastFrameAt = Date()
        apply(current.onNotification([UInt8](value)))
    }

    private func handle(_ page: SibionicsGs3Protocol.GlucosePage, of current: SibionicsGs3Session) {
        lastPageAt = Date()
        guard let processor else { return }
        let now = nowMilliseconds()
        var result: SibionicsGs3PageProcessor.Outcome?
        current.storePage(page) { nextCursor in
            let outcome = processor.process(page, isV3: current.isV3, nextCursor: nextCursor, now: now)
            result = outcome
            return !outcome.held
        }
        logLine("page \(SibionicsGs3Protocol.Message.glucosePage(page)) cursor=\(current.cursor)")
        guard let outcome = result else { return }
        if outcome.held {
            noteProblem(.clockRollback)
            return
        }
        if outcome.droppedCount > 0 {
            logLine("dropped \(outcome.droppedCount) record(s) without a value")
        }
        if let drift = outcome.backwardDriftMilliseconds {
            logLine("backward clock drift \(drift) ms, holding the anchor", type: .error)
        }

        // the time mapping is written down at once, the cursor only after xDrip has the readings
        let progress = processor.progress
        updateState {
            $0.progress.anchorMilliseconds = progress.anchorMilliseconds
            $0.progress.anchorMinIndex = progress.anchorMinIndex
            $0.progress.previousAnchorMilliseconds = progress.previousAnchorMilliseconds
            $0.progress.boundaries = progress.boundaries
            if let live = outcome.live {
                $0.lastTrend = live.trend
            }
            if $0.problem == .clockRollback {
                $0.problem = nil
                $0.problemDate = nil
            }
        }
        outbox.append(contentsOf: outcome.readings)
        pendingProgress = progress
        scheduleDelivery()
    }

    // MARK: - timers

    /// Every 90 s without a page: drop a link silent for over 180 s, otherwise ask for the next page. A timer that fires late
    /// (the app was suspended) only asks again.
    private func armStaleCheck() {
        staleToken += 1
        let token = staleToken
        let link = generation
        let armed = Date()
        runOnCentralQueue(after: SibionicsGs3Constants.staleDataCheck) { [weak self] in
            guard let self = self, !self.released, self.generation == link, self.staleToken == token,
                  self.stage == .streaming, let current = self.session else { return }
            let late = Date().timeIntervalSince(armed) > SibionicsGs3Constants.staleDataCheck + 30
            let elapsed = Date().timeIntervalSince(self.lastPageAt)
            if elapsed > SibionicsGs3Constants.staleDataDisconnect && !late {
                self.fail(.noData)
                return
            }
            if elapsed >= SibionicsGs3Constants.staleDataCheck, let request = current.requestNextPage() {
                self.apply([request])
            }
            self.armStaleCheck()
        }
    }

    private func armLinkWatchdog() {
        watchdogToken += 1
        let token = watchdogToken
        let link = generation
        let armed = Date()
        runOnCentralQueue(after: SibionicsGs3Constants.linkWatchdog) { [weak self] in
            guard let self = self, !self.released, self.generation == link, self.watchdogToken == token,
                  self.stage != .closed, self.stage != .idle else { return }
            let late = Date().timeIntervalSince(armed) > SibionicsGs3Constants.linkWatchdog + 30
            if Date().timeIntervalSince(self.lastFrameAt) >= SibionicsGs3Constants.linkWatchdog && !late {
                self.fail(.noData)
                return
            }
            self.armLinkWatchdog()
        }
    }

    // MARK: - delivery to xDrip

    /// Hands the readings over a moment after the last page (the history arrives as many pages), or at once when the batch is
    /// large.
    private func scheduleDelivery() {
        if outbox.count >= SibionicsGs3Constants.deliveryBatchLimit {
            deliver()
            return
        }
        deliveryToken += 1
        let token = deliveryToken
        let link = generation
        runOnCentralQueue(after: SibionicsGs3Constants.deliveryDebounce) { [weak self] in
            guard let self = self, !self.released, self.generation == link, self.deliveryToken == token else { return }
            self.deliver()
        }
    }

    /// Hands everything received since the last call to xDrip, newest first (the older ones as backfill). Runs on the central
    /// queue; xDrip is called on main.
    private func deliver() {
        deliveryToken += 1
        guard let progress = pendingProgress else { return }
        pendingProgress = nil
        let readings = outbox.sorted { $0.sampleMilliseconds > $1.sampleMilliseconds }
        outbox = []

        guard let newest = readings.first else {
            commit(progress)
            return
        }

        loadStateIfNeeded()
        var startDate = state.sensorStartDate
        var detectedNewSensor = false
        if startDate == nil && progress.anchorMilliseconds > 0 {
            startDate = Date(timeIntervalSince1970: Double(progress.anchorMilliseconds) / 1000)
            detectedNewSensor = true
            updateState { $0.sensorStartDate = startDate }
        }
        let sensorAge: TimeInterval? = startDate.map { max(0, newest.date.timeIntervalSince($0)) }

        let now = Date()
        let glucoseData: [GlucoseData] = readings.compactMap { reading in
            guard let mgdl = reading.autoMgdl else { return nil }
            return GlucoseData(
                timeStamp: reading.date,
                glucoseLevelRaw: (mgdl * 100).rounded() / 100,
                backfilledAt: reading.index == newest.index ? nil : now
            )
        }
        let newSensorStartDate = startDate

        DispatchQueue.main.async { [weak self] in
            guard let self = self, let delegate = self.cgmTransmitterDelegate else { return }
            if detectedNewSensor {
                delegate.newSensorDetected(sensorStartDate: newSensorStartDate)
            }
            var data = glucoseData
            delegate.cgmTransmitterInfoReceived(glucoseData: &data, transmitterBatteryInfo: nil, sensorAge: sensorAge)
            // the cursor moves only after xDrip has the readings: if the app ends before this, the next link asks again
            self.runOnCentralQueue { [weak self] in
                self?.commit(progress)
            }
        }
    }

    private func commit(_ progress: SibionicsGs3Progress) {
        updateState {
            var merged = progress
            // a newer page may have moved the time mapping since
            merged.anchorMilliseconds = $0.progress.anchorMilliseconds
            merged.anchorMinIndex = $0.progress.anchorMinIndex
            merged.previousAnchorMilliseconds = $0.progress.previousAnchorMilliseconds
            merged.boundaries = $0.progress.boundaries
            $0.progress = merged
        }
    }

    // MARK: - CGMTransmitter

    func cgmTransmitterType() -> CGMTransmitterType {
        return .sibionicsGs3China
    }

    /// 14 days and 36 hours, the reference's expected end.
    func maxSensorAgeInDays() -> Double? {
        SibionicsGs3Constants.expectedLifetimeDays
    }

    /// The sensor gives no value while it warms up; an xDrip warm-up on top would only hide the first readings.
    func sensorWarmupDurationInMinutes() -> Double? { 0 }

    func needsSensorStartTime() -> Bool { false }

    /// The values are the sensor's own; a fingerstick corrects them in the app (`FactoryValueXDripCalibrator`).
    func isWebOOPEnabled() -> Bool { true }

    func overruleIsWebOOPEnabled() -> Bool { true }

    func nonWebOOPAllowed() -> Bool { false }

    func getCBUUID_Service() -> String { return SibionicsGs3Protocol.serviceUUID }

    func getCBUUID_Receive() -> String { return SibionicsGs3Protocol.notifyUUID }
}
