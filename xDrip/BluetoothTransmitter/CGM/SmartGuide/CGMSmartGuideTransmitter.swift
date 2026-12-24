//
//  CGMSmartGuideTransmitter.swift
//  xdrip
//
//  Direct Bluetooth driver for the Accu-Chek SmartGuide CGM, ported from xDrip+ (`libglupro` `GluProBle`,
//  `cgm/glupro` `GluProService`, `GluProBackFill`, `GluPro`; GPL-3.0, see THIRD_PARTY_NOTICES.md). The sensor speaks the standard
//  Bluetooth Continuous Glucose Monitoring profile: it pushes a glucose record every reporting period (five minutes unless it
//  says otherwise) as a notification and stays connected. The frame formats are in `SmartGuideProtocol.swift`, the rules
//  (clock, which readings are stored, backfill, calibration, state) in `SmartGuideSession.swift`; this file owns the connection.
//
//  One link runs: subscribe to the measurement notifications (the first protected characteristic, so the system's pairing
//  dialog appears here and the person types the 6-digit PIN printed on the sensor box), switch on the record access control point
//  and the CGM control point indications, read the status (the session started "time offset" minutes ago), the session start label,
//  the run time and the missing Device Information strings, ask for the communication interval, then stream. Records that arrive
//  before the start is known are held and stamped afterwards. Holes (a link that was down) are asked for with the record access
//  control point, up to eight hours back.
//
//  Differences from the Android driver that the platform forces or that were decided for safety:
//  - Pairing: Android sets the PIN from the app; iOS shows its own dialog the first time a protected characteristic is used.
//    Nothing is stored. A bond the sensor drops cannot be removed by an app: the person forgets the device in Settings > Bluetooth.
//  - xDrip+ alternates between scanning by name and a plain connect; iOS keeps a pending connection by the stored identifier.
//  - The session start time is written to the sensor only when the person switches that on (off by default).
//  - A record flagged as a sensor malfunction or a general device fault is not stored.
//  - Missing history is found from a ledger of received record offsets instead of the stored readings.
//
//  Never compiled here and never tried on a real sensor or on a phone: the pairing dialog, the Nordic status-bit mapping against
//  the specification, the calibration write and the session start write are the open risks.
//

import CoreBluetooth
import Foundation
import os

class CGMSmartGuideTransmitter: BluetoothTransmitter, CGMTransmitter {

    // MARK: - types

    private enum Stage {
        case idle, discovery, setup, ready, closed
    }

    /// The setup is a list of steps run one after the other, each with its own deadline.
    private enum Step: Equatable {
        case subscribe(String)
        case read(String)
        case readInterval
        case writeSessionStart
    }

    private struct BufferedRecord {
        let measurement: SmartGuideMeasurement
        let received: Int64
    }

    // MARK: - properties

    private weak var cgmTransmitterDelegate: CGMTransmitterDelegate?

    private let log = OSLog(subsystem: ConstantsLog.subSystem, category: ConstantsLog.categoryCGMSmartGuide)

    private var released = false

    /// Bumped on every connect and disconnect, so delayed work of an older link does nothing.
    private var generation = 0
    private var stage: Stage = .idle
    private var stepToken = 0
    private var silenceToken = 0
    private var deliveryToken = 0
    private var backfillToken = 0
    private var calibrationToken = 0

    private var characteristics = [CBUUID: CBCharacteristic]()
    private var servicesHandled = false
    private var steps = [Step]()
    private var currentStep: Step?
    private var subscribeAttempts = 0
    private var racpReady = false
    private var opsReady = false

    /// The session start used for this link; zero until the status of this link (or a fallback) gave it.
    private var startSeconds: Int64 = 0
    private var startKnown = false
    private var buffered = [BufferedRecord]()
    private var seenOffsets = Set<Int>()
    private var newestOffset = -1
    private var pendingLedgerOffsets = [Int]()
    private var outbox = [(date: Date, mgdl: Double, offset: Int)]()
    private var backfillInFlight = false
    private var calibrationInFlight = false

    private var failures = 0

    private var state = SmartGuideDeviceState()
    private var stateLoadedForAddress: String?
    private var discoveredAdvertisedName: String?

    /// `maxSensorAgeInDays` is asked on the main thread: a copy of the session hours behind its own lock.
    private let sessionHoursLock = NSLock()
    private var sessionHoursCache = SmartGuideConstants.defaultSessionHours

    // MARK: - initialization

    init(address: String?, name: String?, bluetoothTransmitterDelegate: BluetoothTransmitterDelegate, cGMTransmitterDelegate: CGMTransmitterDelegate) {
        var newAddressAndName: BluetoothTransmitter.DeviceAddressAndName = .notYetConnected(expectedName: nil)
        if let address = address {
            newAddressAndName = .alreadyConnectedBefore(address: address, name: name)
        }

        self.cgmTransmitterDelegate = cGMTransmitterDelegate

        // The notifications are switched on by this driver, one characteristic at a time, so the base class gets characteristic
        // ids that do not exist and turns nothing on by itself. The scan is filtered by the CGM service, which also lets it run
        // in the background.
        super.init(
            addressAndName: newAddressAndName,
            CBUUID_Advertisement: SmartGuideGATT.service,
            servicesCBUUIDs: nil,
            CBUUID_ReceiveCharacteristic: "00000000-0000-0000-0000-00000000A501",
            CBUUID_WriteCharacteristic: "00000000-0000-0000-0000-00000000A502",
            bluetoothTransmitterDelegate: bluetoothTransmitterDelegate
        )

        // the session length (`maxSensorAgeInDays`) comes from the stored state, which is read on the Bluetooth queue
        runOnCentralQueue { [weak self] in
            self?.loadStateIfNeeded()
        }
    }

    // MARK: - state helpers

    private func nowSeconds() -> Int64 {
        return Int64(Date().timeIntervalSince1970)
    }

    private func loadStateIfNeeded() {
        guard let address = deviceAddress, stateLoadedForAddress != address else { return }
        state = SmartGuideDeviceStore.load(address: address)
        stateLoadedForAddress = address
        refreshSessionHoursCache()
    }

    /// The device screen writes the store too (the session start switch), so every link reads it afresh.
    private func reloadState() {
        stateLoadedForAddress = nil
        loadStateIfNeeded()
    }

    private func updateState(_ change: (inout SmartGuideDeviceState) -> Void) {
        guard !released, let address = deviceAddress else { return }
        loadStateIfNeeded()
        state = SmartGuideDeviceStore.update(address: address, change)
        refreshSessionHoursCache()
    }

    private func refreshSessionHoursCache() {
        let hours = SmartGuideSessionRunTime.effectiveHours(state.sessionHours)
        sessionHoursLock.lock()
        sessionHoursCache = hours
        sessionHoursLock.unlock()
    }

    private func logLine(_ message: String, type: OSLogType = .info) {
        trace("%{public}@", log: log, category: ConstantsLog.categoryCGMSmartGuide, type: type, message)
    }

    private func noteProblem(_ problem: SmartGuideLinkProblem) {
        logLine("SmartGuide link problem: \(problem.rawValue)", type: .error)
        updateState {
            $0.problem = problem
            $0.problemDate = Date()
        }
    }

    private func effectivePeriodMinutes() -> Int {
        if let period = state.periodMinutes, period >= 1, period <= 254 { return period }
        return SmartGuideConstants.defaultPeriodMinutes
    }

    // MARK: - connection lifecycle

    override func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral, advertisementData: [String: Any], rssi RSSI: NSNumber) {
        // a stored address matches exactly
        if deviceAddress != nil {
            super.centralManager(central, didDiscover: peripheral, advertisementData: advertisementData, rssi: RSSI)
            return
        }

        // first connection: the scan is filtered by the CGM service (xDrip+ takes every device that advertises it), every
        // advertisement goes into the discovery list of the add screen and the person picks the sensor
        let name = (advertisementData[CBAdvertisementDataLocalNameKey] as? String) ?? peripheral.name ?? SmartGuideConstants.displayName
        if offerDiscoveredPeripheral(peripheral, name: name, rssi: RSSI.intValue) {
            logLine("in didDiscover, SmartGuide candidate found, rssi \(RSSI.intValue)")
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
        reloadState()
        if state.advertisedName == nil {
            updateState { $0.advertisedName = self.discoveredAdvertisedName ?? self.deviceName }
        }
        updateState { $0.lastConnectDate = Date() }
        newestOffset = state.receivedOffsets.last ?? -1
        arm(.discovery)
    }

    override func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        loadStateIfNeeded()
        // readings already received are not lost
        deliverOutbox()
        if stage == .setup || stage == .ready {
            noteProblem(.linkLost)
        }
        invalidateLink()
        super.centralManager(central, didDisconnectPeripheral: peripheral, error: error)
    }

    override func reconnectAfterDisconnect(_ central: CBCentralManager) {
        guard !released else { return }
        // after a failed link the sensor gets some quiet time: 5, 10, 20, 40, then 80 seconds
        if failures > 0 {
            let delay = SmartGuidePolicy.reconnectDelay(failures: failures, hasDelivered: state.lastReadingDate != nil)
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
        silenceToken += 1
        deliveryToken += 1
        backfillToken += 1
        calibrationToken += 1
        stage = .closed
    }

    private func resetLinkState() {
        invalidateLink()
        stage = .idle
        characteristics = [:]
        servicesHandled = false
        steps = []
        currentStep = nil
        subscribeAttempts = 0
        racpReady = false
        opsReady = false
        startSeconds = 0
        startKnown = false
        buffered = []
        seenOffsets = []
        newestOffset = -1
        pendingLedgerOffsets = []
        backfillInFlight = false
        calibrationInFlight = false
    }

    // MARK: - stage machinery

    /// Moves to `next` and fails the link when nothing moves it on in time (the discovery stage only).
    private func arm(_ next: Stage, delay: TimeInterval = SmartGuidePolicy.stepDeadline + 5) {
        stage = next
        stepToken += 1
        let token = stepToken
        let link = generation
        runOnCentralQueue(after: delay) { [weak self] in
            guard let self = self, !self.released, self.generation == link, self.stepToken == token, self.stage == next else { return }
            self.logLine("in arm, timed out in stage \(next)", type: .error)
            self.fail(.timedOut)
        }
    }

    /// Ends the link, remembers why, and lets the base class reconnect with the retry backoff.
    private func fail(_ problem: SmartGuideLinkProblem) {
        guard stage != .closed else { return }
        noteProblem(problem)
        failures = min(failures + 1, SmartGuidePolicy.maxFailureBackoffSteps)
        deliverOutbox()
        stage = .closed
        stepToken += 1
        silenceToken += 1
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
        servicesDiscovered(peripheral)
    }

    private func servicesDiscovered(_ peripheral: CBPeripheral) {
        guard !servicesHandled, stage == .discovery else { return }
        servicesHandled = true

        guard (peripheral.services ?? []).contains(where: { $0.uuid == CBUUID(string: SmartGuideGATT.service) }),
              characteristic(SmartGuideGATT.measurement) != nil else {
            logLine("in servicesDiscovered, the CGM service or its measurement characteristic is missing", type: .error)
            giveUpOnWrongDevice()
            return
        }
        steps = plannedSteps()
        stage = .setup
        stepToken += 1
        runNextStep()
    }

    /// A device that does not speak the profile: when it never answered it is forgotten (it was probably a different
    /// device), otherwise the link is only dropped and tried again.
    private func giveUpOnWrongDevice() {
        loadStateIfNeeded()
        if state.sensorStartSeconds == 0 && state.lastReadingDate == nil {
            if let address = deviceAddress {
                SmartGuideDeviceStore.clear(address: address)
            }
            stateLoadedForAddress = nil
            stage = .closed
            disconnectAndForget()
        } else {
            fail(.notASmartGuide)
        }
    }

    // MARK: - GATT helpers

    private func characteristic(_ uuid: String) -> CBCharacteristic? {
        return characteristics[CBUUID(string: uuid)]
    }

    private func has(_ uuid: String) -> Bool {
        return characteristic(uuid) != nil
    }

    private func ascii(_ bytes: [UInt8]) -> String {
        var text = bytes
        while text.last == 0 { text.removeLast() }
        return String(decoding: text, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    @discardableResult
    private func write(_ uuid: String, _ bytes: [UInt8], type: CBCharacteristicWriteType = .withResponse) -> Bool {
        guard let target = characteristic(uuid) else { return false }
        return writeDataToPeripheral(data: Data(bytes), characteristicToWriteTo: target, type: type, logPayload: true)
    }

    // MARK: - setup steps

    private func plannedSteps() -> [Step] {
        var list: [Step] = [.subscribe(SmartGuideGATT.measurement)]
        if has(SmartGuideGATT.recordAccessControlPoint) { list.append(.subscribe(SmartGuideGATT.recordAccessControlPoint)) }
        if has(SmartGuideGATT.opsControlPoint) { list.append(.subscribe(SmartGuideGATT.opsControlPoint)) }
        if has(SmartGuideGATT.status) { list.append(.read(SmartGuideGATT.status)) }
        if has(SmartGuideGATT.sessionStartTime) { list.append(.read(SmartGuideGATT.sessionStartTime)) }
        if has(SmartGuideGATT.sessionRunTime), state.sessionHours == nil { list.append(.read(SmartGuideGATT.sessionRunTime)) }
        let information: [(uuid: String, present: Bool)] = [
            (SmartGuideGATT.firmwareRevision, state.firmware != nil),
            (SmartGuideGATT.manufacturerName, state.manufacturer != nil),
            (SmartGuideGATT.modelNumber, state.model != nil),
            (SmartGuideGATT.serialNumber, state.serial != nil),
            (SmartGuideGATT.hardwareRevision, state.hardware != nil)
        ]
        for item in information where !item.present && has(item.uuid) {
            list.append(.read(item.uuid))
        }
        list.append(.readInterval)
        return list
    }

    private func runNextStep() {
        guard stage == .setup else { return }
        guard !steps.isEmpty else {
            finishSetup()
            return
        }
        let step = steps.removeFirst()
        currentStep = step
        switch step {
        case .subscribe(let uuid):
            guard let target = characteristic(uuid) else {
                completeStep()
                return
            }
            // the first subscription is the one that makes iOS ask for the PIN
            armStep(delay: uuid == SmartGuideGATT.measurement ? SmartGuidePolicy.pairingDeadline : SmartGuidePolicy.stepDeadline)
            setNotifyValue(true, for: target)
        case .read(let uuid):
            guard let target = characteristic(uuid) else {
                completeStep()
                return
            }
            armStep(delay: SmartGuidePolicy.stepDeadline)
            readValueForCharacteristic(for: target)
        case .readInterval:
            guard opsReady, state.periodMinutes == nil else {
                completeStep()
                return
            }
            armStep(delay: SmartGuidePolicy.controlAnswerTimeout)
            if !write(SmartGuideGATT.opsControlPoint, SmartGuideOps.getInterval()) {
                completeStep()
            }
        case .writeSessionStart:
            armStep(delay: SmartGuidePolicy.stepDeadline)
            if !write(SmartGuideGATT.sessionStartTime, SmartGuideSessionStart.build(unixSeconds: nowSeconds())) {
                completeStep()
            }
        }
    }

    private func armStep(delay: TimeInterval) {
        stepToken += 1
        let token = stepToken
        let link = generation
        let expected = currentStep
        runOnCentralQueue(after: delay) { [weak self] in
            guard let self = self, !self.released, self.generation == link, self.stepToken == token, self.stage == .setup,
                  self.currentStep == expected, let step = expected else { return }
            self.stepTimedOut(step)
        }
    }

    private func stepTimedOut(_ step: Step) {
        logLine("in stepTimedOut, \(step) got no answer", type: .error)
        if step == .subscribe(SmartGuideGATT.measurement) {
            fail(.pairingNotCompleted)
        } else {
            // everything else is optional: the driver goes on without it
            completeStep()
        }
    }

    private func completeStep() {
        stepToken += 1
        currentStep = nil
        runNextStep()
    }

    private func finishSetup() {
        stage = .ready
        stepToken += 1
        currentStep = nil
        failures = 0

        if !startKnown {
            // the status could not be read: keep the start of an earlier link, else learn it from the first record
            if state.sensorStartSeconds > 0 {
                adoptStart(state.sensorStartSeconds)
            } else if let newest = buffered.max(by: { $0.measurement.timeOffsetMinutes < $1.measurement.timeOffsetMinutes }) {
                adoptStart(SmartGuideClock.startFromStatus(timeOffsetMinutes: newest.measurement.timeOffsetMinutes, now: newest.received))
            } else {
                noteProblem(.startUnknown)
            }
        }
        updateState {
            if $0.problem == .linkLost || $0.problem == .timedOut || $0.problem == .pairingNotCompleted || $0.problem == .silent {
                $0.problem = nil
                $0.problemDate = nil
            }
        }
        logLine("in finishSetup, ready: start \(startSeconds), period \(effectivePeriodMinutes()) min, record access \(racpReady), control point \(opsReady)")
        armSilenceWatchdog()
        scheduleDelivery(delay: 0.5)
        sendCalibrationIfPossible()
    }

    // MARK: - notifications switched on

    override func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        super.peripheral(peripheral, didUpdateNotificationStateFor: characteristic, error: error)
        guard !released, stage == .setup, case .subscribe(let expected)? = currentStep, characteristic.uuid == CBUUID(string: expected) else { return }

        if let error = error {
            logLine("in didUpdateNotificationStateFor, \(expected) could not be switched on: \(error.localizedDescription)", type: .error)
            guard expected == SmartGuideGATT.measurement else {
                // the record access or control point refuses: the driver goes on without backfill or calibration
                completeStep()
                return
            }
            // a refusal because the link is not encrypted yet comes while the pairing dialog is open or after it was
            // dismissed: try a few more times, the person may still be typing the PIN
            subscribeAttempts += 1
            if subscribeAttempts >= SmartGuidePolicy.maxSubscribeAttempts {
                fail(.pairingNotCompleted)
                return
            }
            let link = generation
            let token = stepToken
            runOnCentralQueue(after: SmartGuidePolicy.subscribeRetryDelay) { [weak self] in
                guard let self = self, !self.released, self.generation == link, self.stepToken == token, self.stage == .setup,
                      self.currentStep == .subscribe(expected), let target = self.characteristic(expected) else { return }
                self.armStep(delay: SmartGuidePolicy.pairingDeadline)
                self.setNotifyValue(true, for: target)
            }
            return
        }

        subscribeAttempts = 0
        if expected == SmartGuideGATT.recordAccessControlPoint { racpReady = true }
        if expected == SmartGuideGATT.opsControlPoint { opsReady = true }
        completeStep()
    }

    // MARK: - writes

    override func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        super.peripheral(peripheral, didWriteValueFor: characteristic, error: error)
        guard !released, stage == .setup || stage == .ready else { return }
        let uuid = characteristic.uuid

        if uuid == CBUUID(string: SmartGuideGATT.sessionStartTime), stage == .setup, currentStep == .writeSessionStart {
            if let error = error {
                logLine("in didWriteValueFor, the session start time was refused: \(error.localizedDescription)", type: .error)
            } else {
                logLine("in didWriteValueFor, the session start time was written")
            }
            completeStep()
        } else if let error = error, uuid == CBUUID(string: SmartGuideGATT.recordAccessControlPoint), backfillInFlight {
            logLine("in didWriteValueFor, the backfill request was refused: \(error.localizedDescription)", type: .error)
            backfillInFlight = false
            backfillToken += 1
        } else if let error = error, uuid == CBUUID(string: SmartGuideGATT.opsControlPoint), calibrationInFlight {
            logLine("in didWriteValueFor, the calibration was refused: \(error.localizedDescription)", type: .error)
            calibrationInFlight = false
            calibrationToken += 1
            updateState {
                $0.pendingCalibration = nil
                $0.calibrationOutcome = .refused
                $0.calibrationOutcomeDate = Date()
            }
        }
    }

    // MARK: - values

    override func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        super.peripheral(peripheral, didUpdateValueFor: characteristic, error: error)
        guard !released, stage == .setup || stage == .ready else { return }
        let uuid = characteristic.uuid
        let received = nowSeconds()

        if uuid == CBUUID(string: SmartGuideGATT.measurement) {
            guard error == nil, let value = characteristic.value else { return }
            handleMeasurement([UInt8](value), received: received)
            return
        }
        if uuid == CBUUID(string: SmartGuideGATT.recordAccessControlPoint) {
            guard error == nil, let value = characteristic.value else { return }
            handleRecordAccess([UInt8](value))
            return
        }
        if uuid == CBUUID(string: SmartGuideGATT.opsControlPoint) {
            guard error == nil, let value = characteristic.value else { return }
            handleOps([UInt8](value))
            return
        }
        // a value read during the setup
        guard stage == .setup, case .read(let expected)? = currentStep, uuid == CBUUID(string: expected) else { return }
        guard error == nil, let value = characteristic.value else {
            logLine("in didUpdateValueFor, reading \(expected) failed", type: .error)
            completeStep()
            return
        }
        handleRead(expected, bytes: [UInt8](value), received: received)
        // handleRead may have put a session start write in front of the remaining steps
        completeStep()
    }

    private func handleRead(_ uuid: String, bytes: [UInt8], received: Int64) {
        switch uuid {
        case SmartGuideGATT.status:
            guard let read = SmartGuideStatusParser.parse(bytes) else {
                noteProblem(.invalidPacket)
                return
            }
            applyStatus(read, received: received)
        case SmartGuideGATT.sessionStartTime:
            let label = SmartGuideSessionStart.parse(bytes)
            updateState { $0.sessionStartLabelSeconds = label }
            if state.writesSessionStart, startKnown, SmartGuideStartPolicy.labelNeedsRewrite(label: label, start: startSeconds) {
                logLine("in handleRead, the session start label is more than \(SmartGuideStartPolicy.toleranceSeconds) s off, it will be written")
                steps.insert(.writeSessionStart, at: 0)
            }
        case SmartGuideGATT.sessionRunTime:
            if let hours = SmartGuideSessionRunTime.parse(bytes) {
                updateState { $0.sessionHours = hours }
            } else {
                noteProblem(.invalidPacket)
            }
        case SmartGuideGATT.firmwareRevision:
            updateState { $0.firmware = self.ascii(bytes) }
        case SmartGuideGATT.manufacturerName:
            updateState { $0.manufacturer = self.ascii(bytes) }
        case SmartGuideGATT.modelNumber:
            updateState { $0.model = self.ascii(bytes) }
        case SmartGuideGATT.serialNumber:
            updateState { $0.serial = self.ascii(bytes) }
        case SmartGuideGATT.hardwareRevision:
            updateState { $0.hardware = self.ascii(bytes) }
        default:
            break
        }
    }

    // MARK: - session start

    private func applyStatus(_ read: SmartGuideStatusRead, received: Int64) {
        let estimated = SmartGuideClock.startFromStatus(timeOffsetMinutes: read.timeOffsetMinutes, now: received)
        let stored = state.sensorStartSeconds
        let resolved = SmartGuideStartPolicy.resolvedStart(stored: stored, estimated: estimated)
        let moved = stored > 0 && resolved != stored
        if moved {
            logLine("in applyStatus, the session start moved from \(stored) to \(resolved): a new sensor, the record ledger is cleared")
        }
        updateState {
            if moved {
                $0.receivedOffsets = []
                $0.lastBackfill = nil
                $0.lastBackfillSeconds = 0
            }
            $0.warningOctet = read.annunciation.warning
            $0.calibrationTemperatureOctet = read.annunciation.calibrationTemperature
            $0.statusOctet = read.annunciation.status
        }
        if moved { newestOffset = -1 }
        adoptStart(resolved)
    }

    /// The start of this link is known: stores it, announces a new session to xDrip and stamps what was held back.
    private func adoptStart(_ start: Int64) {
        startSeconds = start
        startKnown = true
        updateState { $0.sensorStartSeconds = start }
        seenOffsets = Set(state.receivedOffsets)
        announceSensorStartIfNeeded()
        flushBuffered()
    }

    private func announceSensorStartIfNeeded() {
        let start = state.sensorStartSeconds
        guard SmartGuideStartPolicy.isNewSession(announced: state.announcedStartSeconds, start: start) else { return }
        updateState { $0.announcedStartSeconds = start }
        let date = Date(timeIntervalSince1970: Double(start))
        DispatchQueue.main.async { [weak self] in
            self?.cgmTransmitterDelegate?.newSensorDetected(sensorStartDate: date)
        }
    }

    // MARK: - measurements

    private func handleMeasurement(_ bytes: [UInt8], received: Int64) {
        let batch = SmartGuideMeasurementParser.parse(bytes)
        if let problem = batch.problem {
            noteProblem(problem == .crc ? .crcMismatch : .invalidPacket)
        }
        guard !batch.records.isEmpty else { return }

        if !startKnown, stage == .ready,
           let newest = batch.records.max(by: { $0.timeOffsetMinutes < $1.timeOffsetMinutes }) {
            // no status and no earlier start: a pushed record is live, so it dates the session
            adoptStart(SmartGuideClock.startFromStatus(timeOffsetMinutes: newest.timeOffsetMinutes, now: received))
        }
        for measurement in batch.records {
            if startKnown {
                process(measurement, received: received)
            } else {
                buffered.append(BufferedRecord(measurement: measurement, received: received))
                if buffered.count > 200 { buffered.removeFirst() }
            }
        }
        if stage == .ready {
            armSilenceWatchdog()
            scheduleDelivery(delay: 1)
            sendCalibrationIfPossible()
        }
    }

    private func flushBuffered() {
        guard startKnown, !buffered.isEmpty else { return }
        let held = buffered
        buffered = []
        for record in held {
            process(record.measurement, received: record.received)
        }
    }

    private func process(_ measurement: SmartGuideMeasurement, received: Int64) {
        let offset = measurement.timeOffsetMinutes
        guard !seenOffsets.contains(offset) else { return }
        seenOffsets.insert(offset)
        pendingLedgerOffsets.append(offset)

        if offset >= newestOffset {
            newestOffset = offset
            recordLatest(measurement)
        }

        let decision = SmartGuideReadingPolicy.decide(measurement)
        guard let mgdl = decision.mgdl else {
            if case .skip(let reason) = decision {
                logLine("in process, record at offset \(offset) is not stored: \(reason.rawValue)")
                if reason == .sensorFault {
                    updateState { $0.skippedFaultRecords += 1 }
                    noteProblem(.sensorFault)
                }
            }
            return
        }
        let date = Date(timeIntervalSince1970: Double(SmartGuideClock.timestamp(startSeconds: startSeconds, offsetMinutes: offset, now: received)))
        outbox.append((date: date, mgdl: mgdl, offset: offset))
    }

    /// The newest record gives the annunciation, trend and quality the device screen shows.
    private func recordLatest(_ measurement: SmartGuideMeasurement) {
        let octets = measurement.annunciation ?? SmartGuideAnnunciation()
        let trend: Double? = (measurement.trend?.isFinite ?? false) ? measurement.trend.map { SmartGuideSFloat.decimalValue($0) } : nil
        let quality: Double? = (measurement.quality?.isFinite ?? false) ? measurement.quality.map { SmartGuideSFloat.decimalValue($0) } : nil
        updateState {
            $0.warningOctet = octets.warning
            $0.calibrationTemperatureOctet = octets.calibrationTemperature
            $0.statusOctet = octets.status
            $0.lastTrendMgdlPerMinute = trend
            $0.lastQualityPercent = quality
        }
    }

    // MARK: - watchdog

    /// The sensor pushes a record every period while the link is up: a link that says nothing for much longer is hung up and
    /// reconnected.
    private func armSilenceWatchdog() {
        silenceToken += 1
        let token = silenceToken
        let link = generation
        let timeout = SmartGuidePolicy.silenceTimeout(periodMinutes: effectivePeriodMinutes())
        runOnCentralQueue(after: timeout) { [weak self] in
            guard let self = self, !self.released, self.generation == link, self.silenceToken == token, self.stage == .ready else { return }
            self.logLine("in silenceWatchdog, the link has been silent for \(Int(timeout)) s, reconnecting", type: .error)
            self.noteProblem(.silent)
            self.deliverOutbox()
            self.stage = .closed
            self.disconnect()
        }
    }

    // MARK: - record access control point (backfill)

    private func handleRecordAccess(_ bytes: [UInt8]) {
        guard let response = SmartGuideRACP.parse(bytes) else {
            logLine("in handleRecordAccess, unknown response", type: .error)
            return
        }
        switch response {
        case .count(let count):
            logLine("in handleRecordAccess, the sensor holds \(count) records for the request")
        case .result(let request, let code):
            logLine("in handleRecordAccess, request \(request) ended with code \(code)")
            backfillInFlight = false
            backfillToken += 1
            deliverOutbox()
        }
    }

    private func requestBackfillIfNeeded() {
        guard stage == .ready, racpReady, startKnown, !backfillInFlight else { return }
        let now = nowSeconds()
        let nowOffset = SmartGuideClock.offsetMinutes(startSeconds: startSeconds, now: now)
        guard let range = SmartGuideBackfillPlanner.plan(received: Array(seenOffsets), nowOffset: nowOffset, periodMinutes: effectivePeriodMinutes()),
              SmartGuideBackfillGate.allows(range: range, lastRange: state.lastBackfill, lastRequestSeconds: state.lastBackfillSeconds, now: now) else { return }
        let frame = SmartGuideRACP.reportRange(fromMinutes: range.startMinutes, toMinutes: range.endMinutes)
        updateState {
            $0.lastBackfill = range
            $0.lastBackfillSeconds = now
        }
        guard write(SmartGuideGATT.recordAccessControlPoint, frame) else { return }
        logLine("in requestBackfillIfNeeded, asking for offsets \(range.startMinutes) through \(range.endMinutes)")
        backfillInFlight = true
        backfillToken += 1
        let token = backfillToken
        let link = generation
        runOnCentralQueue(after: SmartGuidePolicy.backfillAnswerTimeout) { [weak self] in
            guard let self = self, !self.released, self.generation == link, self.backfillToken == token, self.backfillInFlight else { return }
            self.logLine("in requestBackfillIfNeeded, the sensor did not finish the request in time", type: .error)
            self.backfillInFlight = false
            self.deliverOutbox()
        }
    }

    // MARK: - control point (interval, calibration)

    private func handleOps(_ bytes: [UInt8]) {
        guard let response = SmartGuideOps.parse(bytes) else {
            logLine("in handleOps, unknown response", type: .error)
            return
        }
        switch response {
        case .interval(let minutes):
            updateState { $0.periodMinutes = minutes }
            if stage == .setup, currentStep == .readInterval {
                completeStep()
            }
        case .result(let request, let code):
            if request == Int(SmartGuideOps.opCodeSetCalibration) {
                calibrationInFlight = false
                calibrationToken += 1
                let accepted = code == 1
                logLine("in handleOps, the calibration ended with code \(code)", type: accepted ? .info : .error)
                updateState {
                    $0.pendingCalibration = nil
                    $0.calibrationOutcome = accepted ? .accepted : .refused
                    $0.calibrationOutcomeDate = Date()
                }
            }
        case .other:
            break
        }
    }

    private func sendCalibrationIfPossible() {
        guard stage == .ready, opsReady, startKnown, !calibrationInFlight, let pending = state.pendingCalibration else { return }
        let decision = SmartGuideCalibrationPolicy.decide(pending: pending, startSeconds: startSeconds, now: nowSeconds(),
                                                          calibrationNotAllowed: state.annunciation.calibrationNotAllowed)
        switch decision {
        case .drop:
            logLine("in sendCalibrationIfPossible, the calibration is too old or before the session start and is dropped", type: .error)
            updateState {
                $0.pendingCalibration = nil
                $0.calibrationOutcome = .expired
                $0.calibrationOutcomeDate = Date()
            }
        case .wait:
            if state.calibrationOutcome != .notAllowed {
                updateState {
                    $0.calibrationOutcome = .notAllowed
                    $0.calibrationOutcomeDate = Date()
                }
            }
        case .write(let frame):
            guard write(SmartGuideGATT.opsControlPoint, frame) else { return }
            logLine("in sendCalibrationIfPossible, calibration of \(pending.mgdl) mg/dL written")
            calibrationInFlight = true
            calibrationToken += 1
            let token = calibrationToken
            let link = generation
            updateState {
                $0.calibrationOutcome = .sent
                $0.calibrationOutcomeDate = Date()
            }
            runOnCentralQueue(after: SmartGuidePolicy.controlAnswerTimeout) { [weak self] in
                guard let self = self, !self.released, self.generation == link, self.calibrationToken == token, self.calibrationInFlight else { return }
                // the sensor may have taken it without answering: it is not written a second time
                self.logLine("in sendCalibrationIfPossible, no answer to the calibration", type: .error)
                self.calibrationInFlight = false
                self.updateState { $0.pendingCalibration = nil }
            }
        }
    }

    // MARK: - delivery to xDrip

    /// Hands what was received to xDrip a moment after the last record of a notification (a backfill arrives as many
    /// notifications and goes out as one batch), then looks for holes.
    private func scheduleDelivery(delay: TimeInterval) {
        deliveryToken += 1
        let token = deliveryToken
        let link = generation
        runOnCentralQueue(after: delay) { [weak self] in
            guard let self = self, !self.released, self.generation == link, self.deliveryToken == token else { return }
            self.deliverOutbox()
            self.requestBackfillIfNeeded()
        }
    }

    /// Hands everything received since the last call to xDrip, newest first (the older ones as backfill). Runs on the
    /// central queue; xDrip is called on main.
    private func deliverOutbox() {
        let offsets = pendingLedgerOffsets
        pendingLedgerOffsets = []
        let items = outbox.sorted { $0.date > $1.date }
        outbox.removeAll()

        guard let newest = items.first else {
            if !offsets.isEmpty {
                recordLedger(offsets)
            }
            return
        }

        let now = Date()
        var glucoseData = [GlucoseData]()
        for item in items {
            glucoseData.append(GlucoseData(timeStamp: item.date, glucoseLevelRaw: item.mgdl, backfilledAt: item.date == newest.date ? nil : now))
        }
        let start = state.sensorStartSeconds
        let age: TimeInterval? = start > 0 ? max(0, newest.date.timeIntervalSince1970 - Double(start)) : nil
        let isNewestSoFar = state.lastReadingDate.map { newest.date > $0 } ?? true
        updateState {
            if isNewestSoFar {
                $0.lastReadingDate = newest.date
                $0.lastReadingMgdl = newest.mgdl
            }
            if $0.problem == .linkLost || $0.problem == .silent {
                $0.problem = nil
                $0.problemDate = nil
            }
        }
        let data = glucoseData
        DispatchQueue.main.async { [weak self] in
            guard let self = self, let delegate = self.cgmTransmitterDelegate else { return }
            var delivered = data
            delegate.cgmTransmitterInfoReceived(glucoseData: &delivered, transmitterBatteryInfo: nil, sensorAge: age)
            // The ledger moves only after xDrip has the readings: if the app ends before this closure runs, the next link
            // asks for them again (xDrip drops a duplicate timestamp) instead of losing them.
            self.runOnCentralQueue { [weak self] in
                self?.recordLedger(offsets)
            }
        }
    }

    private func recordLedger(_ offsets: [Int]) {
        guard !offsets.isEmpty else { return }
        let nowOffset = max(offsets.max() ?? 0, SmartGuideClock.offsetMinutes(startSeconds: state.sensorStartSeconds, now: nowSeconds()))
        updateState {
            $0.receivedOffsets = SmartGuideLedger.merged($0.receivedOffsets, adding: offsets, nowOffset: nowOffset)
        }
    }

    // MARK: - CGMTransmitter

    func cgmTransmitterType() -> CGMTransmitterType {
        return .smartGuide
    }

    /// The sensor's own run time (Session Run Time, hours), 14 days until it is read.
    func maxSensorAgeInDays() -> Double? {
        sessionHoursLock.lock()
        let hours = sessionHoursCache
        sessionHoursLock.unlock()
        return Double(hours) / 24.0
    }

    /// The sensor sends no value while it warms up; an xDrip warm-up on top would only hide the first readings.
    func sensorWarmupDurationInMinutes() -> Double? { 0 }

    func needsSensorStartTime() -> Bool { false }

    /// Values are the sensor's own mg/dL; a fingerstick goes to the sensor itself (`calibrate(calibration:)`), so xDrip's
    /// calibrator stays out (`NoCalibrator`) while the calibration button stays available.
    func isWebOOPEnabled() -> Bool { true }

    func overruleIsWebOOPEnabled() -> Bool { true }

    func nonWebOOPAllowed() -> Bool { false }

    func getCBUUID_Service() -> String { return SmartGuideGATT.service }

    func getCBUUID_Receive() -> String { return SmartGuideGATT.measurement }

    /// xDrip's calibration button ends here (`bg` is mg/dL). xDrip+ `GluPro.calibrate`: taken only between 40 and 400 mg/dL, at
    /// most an hour old and not in the future; written to the sensor's control point as soon as the link is ready and the
    /// sensor allows calibrations, and dropped after eight hours.
    func calibrate(calibration: Calibration) {
        let mgdl = calibration.bg
        let timestamp = Int64(calibration.timeStamp.timeIntervalSince1970)
        runOnCentralQueue { [weak self] in
            self?.queueCalibration(mgdl: mgdl, timestamp: timestamp)
        }
    }

    private func queueCalibration(mgdl: Double, timestamp: Int64) {
        loadStateIfNeeded()
        guard let pending = SmartGuideCalibrationPolicy.accept(mgdl: mgdl, timestamp: timestamp, now: nowSeconds()) else {
            logLine("in queueCalibration, \(mgdl) mg/dL taken at \(timestamp) is outside 40 to 400 mg/dL, older than an hour or in the future and is ignored", type: .error)
            return
        }
        updateState {
            $0.pendingCalibration = pending
            $0.calibrationOutcome = .queued
            $0.calibrationOutcomeDate = Date()
        }
        logLine("in queueCalibration, \(pending.mgdl) mg/dL queued")
        sendCalibrationIfPossible()
    }
}
