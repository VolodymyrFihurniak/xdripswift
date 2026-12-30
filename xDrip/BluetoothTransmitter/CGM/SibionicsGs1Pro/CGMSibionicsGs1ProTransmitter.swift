//
//  CGMSibionicsGs1ProTransmitter.swift
//  xdrip
//
//  Direct Bluetooth driver for the Sibionics GS1 Pro, ported from Glucy (formerly JugglucoNG)
//  `drivers/sibionics/SibionicsGs1ProBleManager.kt`, GPL-3.0, see THIRD_PARTY_NOTICES.md. The frames are in
//  `SibionicsGs1ProProtocol.swift`, the handshake, the times and the values of the records in
//  `SibionicsGs1ProSession.swift`; this file owns the connection.
//
//  One link runs: read the model, serial number and battery level, switch the notifications on, authenticate (Chinese key,
//  European key, Chinese key in plain), read the sensor's clock, activate a factory new sensor whose package label was
//  scanned, ask for the records after the last one stored and then take what the sensor sends.
//
//  Differences from the reference that the platform forces:
//  - iOS does not give the Bluetooth address, so the identity comes only from 2A25 or the advertisement (both stored), and a
//    label is checked against the advertised name and the serial number.
//  - There is no scan for the advertisement while reconnecting: iOS keeps a pending connection by the stored identifier.
//  - Timers only run while the app is awake, so a timer that fires late never drops a link.
//  - xDrip takes the newest reading as the current one: see `SibionicsGs1ProPageProcessor` for a sensor clock ahead of the
//    phone's, and xDrip does not rewrite stored values, so a late correction of a value already given to it is not applied there.
//
//  Never tried on a real sensor or a phone, and Glucy calls its driver experimental.
//

import CoreBluetooth
import Foundation
import os

class CGMSibionicsGs1ProTransmitter: BluetoothTransmitter, CGMTransmitter {

    // MARK: - types

    private enum Stage {
        case idle, discovery, readingInformation, subscribing, handshake, streaming, closed
    }

    // MARK: - properties

    private weak var cgmTransmitterDelegate: CGMTransmitterDelegate?

    private let log = OSLog(subsystem: ConstantsLog.subSystem, category: ConstantsLog.categoryCGMSibionicsGs1Pro)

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
    /// Information characteristics that were asked for and have not answered.
    private var pendingReads = Set<CBUUID>()
    private var session: SibionicsGs1ProSession?
    private var processor: SibionicsGs1ProPageProcessor?
    private var lastPageAt = Date()
    private var lastFrameAt = Date()

    /// False while the scanned label is not this sensor's: its pages are not stored.
    private var identityVerified = false
    /// A factory new sensor was left as it is (no label, or not its label): the link is kept, nothing comes to time out.
    private var activationWithheld = false
    /// A page was not used because the phone clock went back.
    private var heldForClock = false

    /// Readings waiting to be handed to xDrip, and the progress to write down when it has them.
    private var outbox = [SibionicsGs3Reading]()
    private var pendingProgress: SibionicsGs1ProProgress?

    private var failures = 0

    private var state = SibionicsGs1ProDeviceState()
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

        // The notifications are switched on by this driver after the information is read, so the base class gets
        // characteristic ids that do not exist and turns nothing on by itself. The scan is filtered by the FF30 service, which
        // also lets it run in the background.
        super.init(
            addressAndName: newAddressAndName,
            CBUUID_Advertisement: SibionicsGs3Protocol.serviceUUID,
            servicesCBUUIDs: [
                CBUUID(string: SibionicsGs3Protocol.serviceUUID),
                CBUUID(string: SibionicsGs3Protocol.deviceInformationServiceUUID),
                CBUUID(string: SibionicsGs1ProProtocol.batteryServiceUUID)
            ],
            CBUUID_ReceiveCharacteristic: "00000000-0000-0000-0000-00000000A513",
            CBUUID_WriteCharacteristic: "00000000-0000-0000-0000-00000000A514",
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
        state = SibionicsGs1ProDeviceStore.load(address: address)
        stateLoadedForAddress = address
    }

    private func reloadState() {
        stateLoadedForAddress = nil
        loadStateIfNeeded()
    }

    private func updateState(_ change: (inout SibionicsGs1ProDeviceState) -> Void) {
        guard !released, let address = deviceAddress else { return }
        loadStateIfNeeded()
        state = SibionicsGs1ProDeviceStore.update(address: address, change)
    }

    private func logLine(_ message: String, type: OSLogType = .info) {
        trace("%{public}@", log: log, category: ConstantsLog.categoryCGMSibionicsGs1Pro, type: type, message)
    }

    private func noteProblem(_ problem: SibionicsGs1ProLinkProblem) {
        logLine("GS1 Pro link problem: \(problem.rawValue)", type: .error)
        updateState {
            $0.problem = problem
            $0.problemDate = Date()
        }
    }

    private func clearProblem(_ problems: Set<SibionicsGs1ProLinkProblem>) {
        guard let problem = state.problem, problems.contains(problem) else { return }
        updateState {
            $0.problem = nil
            $0.problemDate = nil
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
            logLine("in didDiscover, GS1 Pro candidate found, rssi \(RSSI.intValue)")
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
        armStage(.discovery, after: SibionicsGs1ProConstants.discoveryDeadline)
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
        pendingReads = []
        identityVerified = false
        activationWithheld = false
        heldForClock = false
    }

    /// Ends the link and lets the base class connect again at once.
    private func restartLink(_ reason: String) {
        logLine(reason)
        failures = 0
        deliver()
        invalidateLink()
        disconnect()
    }

    /// The package label was added or removed on the device screen: the next link uses it.
    func sensorSetupDidChange() {
        runOnCentralQueue { [weak self] in
            guard let self = self, !self.released else { return }
            self.reloadState()
            self.clearProblem([.needsLabel, .labelMismatch])
            guard self.stage != .idle, self.stage != .closed else { return }
            self.restartLink("the label changed; restarting the link")
        }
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
    private func fail(_ problem: SibionicsGs1ProLinkProblem) {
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
        let information = [
            SibionicsGs1ProProtocol.modelNumberUUID,
            SibionicsGs3Protocol.serialNumberUUID,
            SibionicsGs1ProProtocol.batteryLevelUUID
        ].compactMap(characteristic)
        guard !information.isEmpty else {
            logLine("in servicesDiscovered, there is nothing to read")
            checkDeviceAndSubscribe()
            return
        }
        stage = .readingInformation
        pendingReads = Set(information.map(\.uuid))
        armStep(SibionicsGs1ProConstants.informationReadDeadline) { [weak self] in
            guard let self = self, self.stage == .readingInformation else { return }
            self.logLine("in servicesDiscovered, the information reads timed out", type: .error)
            self.checkDeviceAndSubscribe()
        }
        for characteristic in information {
            readValueForCharacteristic(for: characteristic)
        }
    }

    /// Stops at a device whose model number is not a GS1 Pro one, unless its serial number is the one on the scanned label.
    private func checkDeviceAndSubscribe() {
        loadStateIfNeeded()
        let serialMatches = state.label.map { label in
            SibionicsGs1ProLabel.normalized(state.serialNumber ?? "") == SibionicsGs1ProLabel.normalized(label.serial)
        } ?? false
        if let model = state.model, !SibionicsGs1ProPolicy.isGs1ProModel(model), !serialMatches {
            logLine("the model number \(model) is not a GS1 Pro one", type: .error)
            giveUpOnWrongDevice()
            return
        }
        subscribe()
    }

    /// A device that is not a GS1 Pro: when it never gave a reading the link to it is given up (it was probably a different
    /// device) and the reason stays on its screen, otherwise the link is only dropped and tried again.
    private func giveUpOnWrongDevice() {
        loadStateIfNeeded()
        if state.sensorStartDate == nil && state.lastReadingDate == nil {
            noteProblem(.notAGs1Pro)
            invalidateLink()
            disconnectAndForget()
        } else {
            fail(.notAGs1Pro)
        }
    }

    private func subscribe() {
        guard let notify = characteristic(SibionicsGs3Protocol.notifyUUID) else { return }
        stage = .subscribing
        armStep(SibionicsGs1ProConstants.subscribeDeadline) { [weak self] in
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
        if state.userID == nil {
            updateState { $0.userID = String(UInt64.random(in: UInt64.min ... UInt64.max)) }
        }
        guard let userID = state.userID else { return }
        identityVerified = SibionicsGs1ProPolicy.isIdentityVerified(label: state.label, advertisedName: state.advertisedName, serialNumber: state.serialNumber)
            || SibionicsGs1ProPolicy.isIdentityVerified(label: state.label, advertisedName: deviceName, serialNumber: state.serialNumber)
        let sensitivityCode = state.label.flatMap { SibionicsGs1ProProtocol.sensitivityCodeBytes($0.sensitivityCode) }
        processor = SibionicsGs1ProPageProcessor(progress: state.progress)
        let newSession = SibionicsGs1ProSession(
            mac: identity,
            userIDBytes: SibionicsGs1ProProtocol.userIDBytes(userID),
            sensitivityCode: sensitivityCode,
            initialCursor: state.progress.watermark,
            identityVerified: identityVerified
        )
        session = newSession
        logLine("handshake identity=\(SibionicsGs3Identity.format(identity)) cursor=\(state.progress.watermark) label=\(state.label != nil) verified=\(identityVerified)")
        if !identityVerified {
            noteProblem(.labelMismatch)
        }
        apply(newSession.start())
    }

    private func apply(_ actions: [SibionicsGs1ProSession.Action]) {
        guard let current = session else { return }
        for action in actions {
            switch action {
            case let .send(request):
                transmit(request)
            case let .page(page):
                handle(page, of: current)
            case let .withheld(reason):
                activationWithheld = true
                switch reason {
                case .noSensitivityCode: noteProblem(.needsLabel)
                case .unverifiedIdentity: noteProblem(.labelMismatch)
                }
            case let .note(text):
                logLine(text)
            case let .failed(failure, reason):
                logLine("session failed: \(reason)", type: .error)
                switch failure {
                case .authRejected: fail(.authRejected)
                case .noClockReply: fail(.noClock)
                case .activationRejected: fail(.activationRejected)
                case .noActivationReply: fail(.timedOut)
                }
                return
            }
        }
        // a page can end the link (the records held back by the clock are asked for again)
        guard current === session else { return }
        switch current.state {
        case .streaming:
            stepToken += 1
            stepKey = ""
            if stage != .streaming {
                enterStreaming(current)
            }
        case .auth:
            armSessionDeadline(key: "auth-\(current.authAttemptNumber)-\(current.sendCount)", after: SibionicsGs1ProConstants.authStepDeadline)
        case .clock, .activate:
            armSessionDeadline(key: "\(current.state.rawValue)-\(current.sendCount)", after: SibionicsGs1ProConstants.handshakeStepDeadline)
        case .new, .failed:
            break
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

    private func transmit(_ request: SibionicsGs1ProSession.Request) {
        guard let write = characteristic(SibionicsGs3Protocol.writeUUID) else { return }
        // the authentication frames carry the session key and the activation the user id: only their length is logged
        logLine("sending \(request.label) " + (request.sensitive ? "(\(request.wire.count) bytes, redacted)" : SibionicsGs3Protocol.hex(request.plain)))
        let type: CBCharacteristicWriteType = write.properties.contains(.write) ? .withResponse : .withoutResponse
        _ = writeDataToPeripheral(data: Data(request.wire), characteristicToWriteTo: write, type: type, logPayload: !request.sensitive)
    }

    private func enterStreaming(_ current: SibionicsGs1ProSession) {
        stage = .streaming
        failures = 0
        lastPageAt = Date()
        armStaleCheck()
        storeActivation(of: current)
        clearProblem([.linkLost, .timedOut, .noData, .identityUnavailable, .authRejected, .noClock, .activationRejected, .notAGs1Pro])
        if !activationWithheld {
            clearProblem([.needsLabel])
        }
        logLine("streaming, cipher \(current.cipher.rawValue), activation=\(state.activationSeconds ?? 0)")
    }

    /// The first activation time the sensor gives is kept: the record times must never move.
    private func storeActivation(of current: SibionicsGs1ProSession) {
        loadStateIfNeeded()
        guard state.activationSeconds == nil, current.activationSeconds > 0 else { return }
        updateState { $0.activationSeconds = current.activationSeconds }
    }

    // MARK: - notifications

    override func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        super.peripheral(peripheral, didUpdateValueFor: characteristic, error: error)
        guard !released else { return }

        if receiveInformation(characteristic, error: error) { return }

        guard error == nil, characteristic.uuid == CBUUID(string: SibionicsGs3Protocol.notifyUUID),
              let value = characteristic.value, let current = session else { return }
        lastFrameAt = Date()
        apply(current.onNotification([UInt8](value)))
    }

    /// The model number, serial number and battery level. True when `characteristic` was one of them.
    private func receiveInformation(_ characteristic: CBCharacteristic, error: Error?) -> Bool {
        let value = error == nil ? characteristic.value : nil
        switch characteristic.uuid {
        case CBUUID(string: SibionicsGs1ProProtocol.modelNumberUUID):
            if let text = Self.text(value) {
                logLine("model number \(text)")
                updateState { $0.model = text }
            }
        case CBUUID(string: SibionicsGs3Protocol.serialNumberUUID):
            if let value {
                let text = Self.text(value)
                let mac = SibionicsGs3Identity.macFromSerialNumber([UInt8](value))
                logLine("serial number read, identity \(mac.map(SibionicsGs3Identity.format) ?? "none")")
                updateState {
                    if let text { $0.serialNumber = text }
                    if let mac { $0.identity = mac }
                }
            }
        case CBUUID(string: SibionicsGs1ProProtocol.batteryLevelUUID):
            if let percentage = value.flatMap(Sibionics2Battery.percentage(from:)) {
                receive(batteryPercentage: percentage)
            }
        default:
            return false
        }
        pendingReads.remove(characteristic.uuid)
        if stage == .readingInformation && pendingReads.isEmpty {
            checkDeviceAndSubscribe()
        }
        return true
    }

    private static func text(_ value: Data?) -> String? {
        guard let value, let decoded = String(data: value, encoding: .utf8) else { return nil }
        let text = decoded.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(.controlCharacters))
        return text.isEmpty ? nil : text
    }

    private func receive(batteryPercentage percentage: Int) {
        logLine("battery level \(percentage) percent")
        updateState { $0.batteryPercentage = percentage }
        DispatchQueue.main.async { [weak self] in
            var noGlucose = [GlucoseData]()
            self?.cgmTransmitterDelegate?.cgmTransmitterInfoReceived(
                glucoseData: &noGlucose,
                transmitterBatteryInfo: .percentage(percentage: percentage),
                sensorAge: nil
            )
        }
    }

    // MARK: - pages

    private func handle(_ page: SibionicsGs1ProProtocol.Page, of current: SibionicsGs1ProSession) {
        lastPageAt = Date()
        logLine("page \(SibionicsGs1ProProtocol.Message.page(page)) cursor=\(current.cursor)")
        guard let processor, identityVerified else { return }
        storeActivation(of: current)
        let outcome = processor.process(page, activationSeconds: state.activationSeconds ?? 0, arrival: nowMilliseconds())
        if outcome.held {
            heldForClock = true
            noteProblem(.clockRollback)
            return
        }
        if outcome.shiftMilliseconds > 0 {
            logLine("sensor clock ahead of the phone, times moved back \(outcome.shiftMilliseconds) ms")
        }
        clearProblem([.clockRollback])

        // the time mapping is written down at once, the cursor only after xDrip has the readings
        let progress = processor.progress
        updateState { $0.progress.shiftMilliseconds = progress.shiftMilliseconds }
        outbox.append(contentsOf: outcome.readings)
        pendingProgress = progress
        scheduleDelivery()

        if heldForClock {
            heldForClock = false
            restartLink("the clock is usable again; asking for the records held back")
        }
    }

    // MARK: - timers

    /// Every 90 s: drop a link without a page for over 180 s, otherwise ask for the next page when live pages pause or records
    /// are still owed. A timer that fires late (the app was suspended) only asks again.
    private func armStaleCheck() {
        staleToken += 1
        let token = staleToken
        let link = generation
        let armed = Date()
        runOnCentralQueue(after: SibionicsGs1ProConstants.staleDataCheck) { [weak self] in
            guard let self = self, !self.released, self.generation == link, self.staleToken == token,
                  self.stage == .streaming, let current = self.session else { return }
            let late = Date().timeIntervalSince(armed) > SibionicsGs1ProConstants.staleDataCheck + 30
            let elapsed = Date().timeIntervalSince(self.lastPageAt)
            if elapsed > SibionicsGs1ProConstants.staleDataDisconnect && !late && !self.activationWithheld {
                self.fail(.noData)
                return
            }
            if elapsed > SibionicsGs1ProConstants.livePageGap || current.hasPendingHistory {
                self.apply(current.requestNextPage())
            }
            self.armStaleCheck()
        }
    }

    private func armLinkWatchdog() {
        watchdogToken += 1
        let token = watchdogToken
        let link = generation
        let armed = Date()
        runOnCentralQueue(after: SibionicsGs1ProConstants.linkWatchdog) { [weak self] in
            guard let self = self, !self.released, self.generation == link, self.watchdogToken == token,
                  self.stage != .closed, self.stage != .idle else { return }
            let late = Date().timeIntervalSince(armed) > SibionicsGs1ProConstants.linkWatchdog + 30
            if Date().timeIntervalSince(self.lastFrameAt) >= SibionicsGs1ProConstants.linkWatchdog && !late && !self.activationWithheld {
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
        if outbox.count >= SibionicsGs1ProConstants.deliveryBatchLimit {
            deliver()
            return
        }
        deliveryToken += 1
        let token = deliveryToken
        let link = generation
        runOnCentralQueue(after: SibionicsGs1ProConstants.deliveryDebounce) { [weak self] in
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
        if startDate == nil, let activation = state.activationSeconds, activation > 0 {
            startDate = Date(timeIntervalSince1970: TimeInterval(activation) - TimeInterval(progress.shiftMilliseconds ?? 0) / 1000)
            detectedNewSensor = true
            updateState { $0.sensorStartDate = startDate }
        }
        let sensorAge: TimeInterval? = startDate.map { max(0, newest.date.timeIntervalSince($0)) }

        let now = Date()
        let live = now.timeIntervalSince(newest.date) <= SibionicsGs1ProConstants.liveFreshness
        let glucoseData: [GlucoseData] = readings.compactMap { reading in
            guard let mgdl = reading.autoMgdl else { return nil }
            return GlucoseData(
                timeStamp: reading.date,
                glucoseLevelRaw: (mgdl * 100).rounded() / 100,
                backfilledAt: live && reading.index == newest.index ? nil : now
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

    private func commit(_ progress: SibionicsGs1ProProgress) {
        updateState {
            var merged = progress
            // a newer page may have moved the time mapping since
            merged.shiftMilliseconds = $0.progress.shiftMilliseconds
            $0.progress = merged
        }
    }

    // MARK: - CGMTransmitter

    func cgmTransmitterType() -> CGMTransmitterType {
        return .sibionicsGs1Pro
    }

    /// 14 days, the reference's official and expected end.
    func maxSensorAgeInDays() -> Double? {
        Double(SibionicsGs1ProConstants.ratedLifetimeDays)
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
