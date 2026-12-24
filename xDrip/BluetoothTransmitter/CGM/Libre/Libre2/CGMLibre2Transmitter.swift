import CoreBluetooth
import Foundation
import os

#if canImport(CoreNFC)
import CoreNFC

@objcMembers
class CGMLibre2Transmitter: BluetoothTransmitter, CGMTransmitter {
    // MARK: - properties
    
    /// service to be discovered
    private let CBUUID_Service_Libre2: String = "FDE3"
    
    /// receive characteristic
    private let CBUUID_ReceiveCharacteristic_Libre2: String = "F002"
    
    /// write characteristic
    private let CBUUID_WriteCharacteristic_Libre2: String = "F001"
    
    /// will be used to pass back bluetooth and cgm related events
    private(set) weak var cgmTransmitterDelegate: CGMTransmitterDelegate?
    
    /// CGMLibre2TransmitterDelegate
    public weak var cGMLibre2TransmitterDelegate: CGMLibre2TransmitterDelegate?
    
    /// is nonFixed enabled for the transmitter or not
    private var nonFixedSlopeEnabled: Bool
    
    /// for trace
    private let log = OSLog(subsystem: ConstantsLog.subSystem, category: ConstantsLog.categoryCGMLibre2)
    
    /// Reassembles complete Libre frames and clears each completed frame immediately.
    private var frameAssembler = Libre2FrameAssembler()

    /// A monotonic clock is used only to detect an incomplete frame assembly timeout.
    private let frameAssemblyClock = ContinuousClock()

    /// is the transmitter oop web enabled or not
    private var webOOPEnabled: Bool
    
    /// current sensor serial number, if nil then it's not known yet
    private var sensorSerialNumber: String?
    
    /// temp storage of libreSensorSerialNumber, value will be stored after NFC scanning, but possible there's no transmitter created yet (if this is a first scan for a new transmitter), so we can't store the serial number yet in coredata. As soon as transmitter is connected,  and if tempSensorSerialNumber is not nil, it will be sent to the delegate
    private var tempSensorSerialNumber: LibreSensorSerialNumber?
    
    // define libreNFC as NSObject, otherwise check on iOS14 wouuld need to be added.
    // it will be casted to LibreNFC when needed
    private var libreNFC: NSObject?

    /// The NFC scan the user asked for comes before any Bluetooth work.
    private let nfcScanGate = Libre2NFCScanGate()
    
    /// sensor type
    private var libreSensorType: LibreSensorType?

    /// Bluetooth name selected from the NFC result. Newer 7F sensors advertise the returned
    /// MAC-derived name instead of the legacy "ABBOTT" + sensor serial number.
    private var expectedBluetoothNameFromNFC: String?

    /// The Bluetooth name stored for this entry: the name the sensor advertised when the entry connected to it. It is what tells a sensor that was
    /// replaced from the one this entry is bound to (`Libre2SensorIdentity`). Central queue only. nil for a transmitter that scans for a new device.
    private var storedBluetoothName: String?

    /// The current link, for the stream watchdog and the per-link summary (JugglucoNG #773).
    private var linkConnectedAt: Date?
    private var linkFrameCount = 0
    private var linkLastFrameAt: Date?
    private var streamWatchdogGeneration = 0
    private var watchdogEndedLink = false

    /// The sensor status built from the frames (LibreLink / JugglucoNG "Sensor error", "Replace sensor?", "Scan sensor"). Main queue only.
    private var sensorHealth = Libre2SensorHealth()

    /// What the sensor health banner was last told in this run: true a problem, false recovered, nil nothing yet. A valid reading says "recovered" once
    /// per run and after each problem, not every minute.
    private var lastReportedSensorProblem: Bool?

    /// When this transmitter last asked iOS to connect without the user's NFC scan. Central queue only.
    private var lastConnectionAttemptAt: Date?
    
    // MARK: - Initialization

    /// - parameters:
    ///     - address: if already connected before, then give here the address that was received during previous connect, if not give nil
    ///     - name : if already connected before, then give here the name that was received during previous connect, if not give nil
    ///     - bluetoothTransmitterDelegate : a bluetoothTransmitterDelegate
    ///     - cGMLibre2TransmitterDelegate : a CGMLibre2TransmitterDelegate
    ///     - sensorSerialNumber : optional, sensor serial number, should be set if already known from previous session
    ///     - cGMTransmitterDelegate : a CGMTransmitterDelegate
    ///     - webOOPEnabled : enabled or not, if nil then default false
    init(address: String?, name: String?, bluetoothTransmitterDelegate: BluetoothTransmitterDelegate, cGMLibre2TransmitterDelegate: CGMLibre2TransmitterDelegate, sensorSerialNumber: String?, cGMTransmitterDelegate: CGMTransmitterDelegate, nonFixedSlopeEnabled: Bool?, webOOPEnabled: Bool?) {
        // assign addressname and name or expected devicename
        // (actually this now isn't really necessary as for new devices, sensorSerialNumber will be nil and we'll update the superclass expectedName anyway after the NFC scan via the delegate)
        var newAddressAndName = BluetoothTransmitter.DeviceAddressAndName.notYetConnected(expectedName: "ABBOTT" + (sensorSerialNumber ?? ""))
        
        if let address = address {
            newAddressAndName = BluetoothTransmitter.DeviceAddressAndName.alreadyConnectedBefore(address: address, name: "ABBOTT" + (sensorSerialNumber ?? ""))
        }
        
        // initialize sensorSerialNumber
        self.sensorSerialNumber = sensorSerialNumber

        // the name of the sensor this entry connected to, kept apart from the expected name above, which is only a guess built from the serial number
        self.storedBluetoothName = address == nil ? nil : name

        // assign CGMTransmitterDelegate
        cgmTransmitterDelegate = cGMTransmitterDelegate
        
        // assign cGMLibre2TransmitterDelegate
        self.cGMLibre2TransmitterDelegate = cGMLibre2TransmitterDelegate
        
        // initialize nonFixedSlopeEnabled
        self.nonFixedSlopeEnabled = nonFixedSlopeEnabled ?? false
        
        // initialize webOOPEnabled
        self.webOOPEnabled = webOOPEnabled ?? false

        super.init(addressAndName: newAddressAndName, CBUUID_Advertisement: nil, servicesCBUUIDs: [CBUUID(string: CBUUID_Service_Libre2)], CBUUID_ReceiveCharacteristic: CBUUID_ReceiveCharacteristic_Libre2, CBUUID_WriteCharacteristic: CBUUID_WriteCharacteristic_Libre2, bluetoothTransmitterDelegate: bluetoothTransmitterDelegate)
    }
    
    // MARK: - overriden  BluetoothTransmitter functions
    
    override func startScanning() -> BluetoothTransmitter.startScanningResult {
        // For Libre 2, a user-requested scan starts with NFC because the NFC read enables
        // Bluetooth streaming and refreshes the unlock state before BLE reconnects.
        
        // create libreNFC instance and start session
        if NFCTagReaderSession.readingAvailable {
            // startScanning is getting called several times, the gate lets one NFC session through
            if nfcScanGate.requestScan() {
                startNFCSession()
            }

            // a connect that was asked of Core Bluetooth before this request is taken back: NFC goes first
            if nfcScanGate.holdsBluetoothBack {
                cancelConnectionRequest()
            }
            
        } else {
            trace(
                "Libre NFC sensor scanning is unavailable on this device",
                log: log,
                category: ConstantsLog.categoryCGMLibre2,
                type: .error,
                troubleshooting: .standard(.cgm(source: .libre2, activity: .nfcUnavailable))
            )

            // delegate may touch UI/Core Data → ensure main thread
            DispatchQueue.main.async { [weak self] in
                self?.bluetoothTransmitterDelegate?.error(message: TextsLibreNFC.deviceMustSupportNFC)
            }
        }
        
        // start the NFC scan (not BLE scanning)
        return .nfcScanNeeded
    }

    /// Starts the NFC session for the scan the user asked for.
    private func startNFCSession() {
        // One explicit Libre Connect/Add request creates one NFC session. Log that user-level
        // milestone here, where the session is actually created, rather than in the repeated
        // Bluetooth scanning callbacks that can occur while iOS changes radio state.
        trace(
            "starting Libre NFC sensor scan",
            log: log,
            category: ConstantsLog.categoryCGMLibre2,
            type: .info,
            troubleshooting: .standard(.cgm(source: .libre2, activity: .nfcScanStarted))
        )

        // NFC session creation must be on main thread
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            let libreNFC = LibreNFC(libreNFCDelegate: self)
            self.libreNFC = libreNFC
            // without a session NFC never answers, and Bluetooth would be held back for good
            if !libreNFC.startSession() {
                self.nfcScanResult(.failed)
            }
        }
    }

    /// Core Bluetooth reports its first state after the user has answered the permission prompt of a first use. An NFC scan asked for in the meantime
    /// starts only now: a session started under that prompt fails.
    override func centralManagerDidUpdateState(_ central: CBCentralManager) {
        let startsScan = central.state != .unknown && nfcScanGate.bluetoothStateDidBecomeKnown()
        super.centralManagerDidUpdateState(central)
        if startsScan {
            startNFCSession()
        }
    }

    /// A transmitter created by the user's Connect must not connect before the NFC scan, to what may well be the sensor that was just replaced.
    override func connectsToStoredPeripheralOnPowerOn() -> Bool {
        return !nfcScanGate.holdsBluetoothBack
    }

    /// The base class calls this where it starts over by itself: a connect attempt that timed out, a disconnect without a reconnect. It must never be
    /// `startScanning()`, which here is the user's NFC scan: after the first timeout the transmitter did nothing at all, and the device screen stayed
    /// on "Connecting..." until the user scanned again.
    override func restartScanning() -> BluetoothTransmitter.startScanningResult {
        return connectWithoutNFC(trigger: "restart")
    }

    /// Reconnects without NFC. A known sensor gets a pending connect from the stored peripheral: iOS keeps it while the app is in the background or
    /// suspended and connects as soon as the sensor advertises. Only a sensor that never connected, so has no stored peripheral, is looked for with a
    /// scan, and that scan (no service filter) only delivers results while the app is in front. Scan and pending connect are never mixed: a scan hit
    /// on a peripheral that is already connecting would be treated by the base class as connected.
    private func connectWithoutNFC(trigger: String) -> BluetoothTransmitter.startScanningResult {
        // the NFC scan the user asked for goes first; `startBLEScanning` connects when it has worked
        guard !nfcScanGate.holdsBluetoothBack else { return .nfcScanNeeded }

        runOnCentralQueue { [weak self] in self?.lastConnectionAttemptAt = Date() }

        switch requestConnectionToStoredPeripheral() {
        case .alreadyConnected:
            return .alreadyConnected

        case .requested:
            trace("Libre 2 asked iOS to connect to the stored sensor (%{public}@)", log: log, category: ConstantsLog.categoryCGMLibre2, type: .info, trigger)
            return .success

        case .unavailable:
            trace("Libre 2 has no stored sensor to connect to, scanning (%{public}@)", log: log, category: ConstantsLog.categoryCGMLibre2, type: .info, trigger)
            return super.startScanning()
        }
    }

    /// The sensor that was just scanned is not the one this entry was bound to (a replaced sensor has another Bluetooth name and another iOS identifier).
    /// A pending connect to the stored peripheral can only ever reach the old sensor, and with the stored address the base class ignores every other
    /// peripheral it discovers (the 11 hours of "Connecting..." in the owner's trace, 10 Dec 2026). So the stored identity is dropped and the sensor is
    /// looked for by the name the NFC scan returned, as for a new device. The scan has no service filter, so it only delivers results while the app is in
    /// front. `BluetoothPeripheralManager.didConnectTo` stores the new address and name in this entry. Central queue only.
    private func lookForReplacementSensor() {
        trace("Libre 2 stored sensor %{public}@ is not the scanned sensor %{public}@, dropping its Bluetooth identity and scanning", log: log, category: ConstantsLog.categoryCGMLibre2, type: .info, storedBluetoothName ?? "unknown", expectedBluetoothNameFromNFC ?? "unknown")

        lastConnectionAttemptAt = Date()
        storedBluetoothName = nil
        disconnectAndForget()
        _ = super.startScanning()
    }

    /// Asks again for a connection when the sensor is not connected and the last attempt is a minute old. Called when the app comes to the foreground
    /// and when the Libre 2 device screen opens; a connect that iOS has had pending for a long time is replaced by a fresh one.
    func refreshConnectionIfNeeded(reason: String) {
        runOnCentralQueue { [weak self] in
            guard let self, !self.nfcScanGate.holdsBluetoothBack else { return }
            let isConnected = self.getConnectionStatus() == .connected
            guard Libre2ConnectionRefresh.isDue(isConnected: isConnected, lastAttempt: self.lastConnectionAttemptAt, now: Date()) else { return }
            trace("Libre 2 is not connected, asking again (%{public}@)", log: self.log, category: ConstantsLog.categoryCGMLibre2, type: .info, reason)
            _ = self.connectWithoutNFC(trigger: reason)
        }
    }

    override func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        super.centralManager(central, didConnect: peripheral)

        // the base class has just taken the name the sensor advertises: from now on this is the sensor the entry is bound to
        storedBluetoothName = deviceName

        linkConnectedAt = Date()
        linkFrameCount = 0
        linkLastFrameAt = nil
        watchdogEndedLink = false
        // Armed on connect, so it also bounds a login that stalls on a connected link.
        armStreamWatchdog()
        
        if let sensorSerialNumber = tempSensorSerialNumber {
            // we need to send the sensorSerialNumber here. Possibly this is a new transmitter being scanned for, in which case the call to cGMLibre2TransmitterDelegate?.received(sensorSerialNumber: ..) in NFCTagReaderSessionDelegate functions wouldn't have stored the status in coredata, because it' doesn't find the transmitter, so let's store it again, at each connect, if not nil
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                self.cGMLibre2TransmitterDelegate?.received(serialNumber: sensorSerialNumber.serialNumber, from: self)
            }
            
            // set to nil so we don't send it again to the delegate when there's a new connect
            tempSensorSerialNumber = nil
            
            // Validate using the identity advertised by this sensor generation. Older Libre 2
            // sensors include their serial number in the Bluetooth name, while 7F sensors use
            // the MAC-derived name returned by the NFC enable-streaming command.
            if connectedDeviceMatchesScannedSensor(serialNumber: sensorSerialNumber) == false {
                DispatchQueue.main.async { [weak self] in
                    self?.bluetoothTransmitterDelegate?.error(message: TextsLibreNFC.connectedLibre2DoesNotMatchScannedLibre2)
                }
                
            } else {
                // user should be informed not to scan with the Libre app
                DispatchQueue.main.async { [weak self] in
                    self?.bluetoothTransmitterDelegate?.error(message: TextsLibreNFC.donotusethelibrelinkapp)
                }
            }
        }
    }

    override func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        streamWatchdogGeneration += 1
        if let connectedAt = linkConnectedAt {
            let summary = Libre2LinkSummary(
                endedByWatchdog: watchdogEndedLink, error: error?.localizedDescription,
                connectedSeconds: Date().timeIntervalSince(connectedAt), frames: linkFrameCount,
                lastFrameSecondsAgo: linkLastFrameAt.map { Date().timeIntervalSince($0) })
            trace("Libre 2 link ended: %{public}@", log: log, category: ConstantsLog.categoryCGMLibre2, type: .info, summary.description)
            // the device screen says why readings stopped until the next valid reading
            if let problem = summary.problem, let address = deviceAddress {
                Libre2DeviceStatus.setLastLinkProblem(problem, for: address)
            }
        }
        linkConnectedAt = nil
        // The base class reconnects inside this call; `reconnectAfterDisconnect` still sees the flag.
        super.centralManager(central, didDisconnectPeripheral: peripheral, error: error)
        watchdogEndedLink = false
    }

    /// After this app hangs up a link, wait before connecting again: an immediate reconnect lands
    /// on the old radio link and the sensor never answers the login (JugglucoNG 3e7789f9e: 0 of
    /// 69 such reconnects logged in). Links the sensor or the radio dropped reconnect at once.
    override func reconnectAfterDisconnect(_ central: CBCentralManager) {
        // hung up so that NFC can go first
        guard !nfcScanGate.holdsBluetoothBack else { return }

        guard watchdogEndedLink else {
            super.reconnectAfterDisconnect(central)
            return
        }
        runOnCentralQueue(after: Libre2LinkSummary.reconnectDelayAfterOwnHangUp) { [weak self] in
            guard let self, self.getConnectionStatus() != .connected else { return }
            self.reconnectWithBaseBehaviour(central)
        }
    }

    /// `super` cannot be called from inside an escaping closure, so the delayed reconnect goes through here.
    private func reconnectWithBaseBehaviour(_ central: CBCentralManager) {
        super.reconnectAfterDisconnect(central)
    }

    /// A Libre 2 sends one complete frame a minute. A link that stays connected without one is
    /// reconnected after `Libre2LinkSummary.streamTimeout` instead of waiting for the missed
    /// reading alarm (JugglucoNG #773). Fragments do not re-arm it, complete frames do.
    private func armStreamWatchdog() {
        streamWatchdogGeneration += 1
        let generation = streamWatchdogGeneration
        runOnCentralQueue(after: Libre2LinkSummary.streamTimeout) { [weak self] in
            guard let self, self.streamWatchdogGeneration == generation,
                  self.getConnectionStatus() == .connected else { return }
            trace("Libre 2 connected but no complete frame for %{public}@ s; reconnecting", log: self.log,
                  category: ConstantsLog.categoryCGMLibre2, type: .error, Int(Libre2LinkSummary.streamTimeout).description)
            self.watchdogEndedLink = true
            self.disconnect()
        }
    }

    override func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        super.peripheral(peripheral, didUpdateValueFor: characteristic, error: error)
        
        // there should be already stored a value for libreSensorUID in the userdefaults at this moment, otherwise processing is not possible
        guard let libreSensorUID = UserDefaults.standard.libreSensorUID else {
            trace("in peripheral didUpdateValueFor but libreSensorUID is not known, no further processing", log: log, category: ConstantsLog.categoryCGMLibre2, type: .info)
            
            return
        }
        
        if let value = characteristic.value {
            processValue(value: value, sensorUID: libreSensorUID)
            
        } else {
            trace("in peripheral didUpdateValueFor, value is nil, no further processing", log: log, category: ConstantsLog.categoryCGMLibre2, type: .error)
        }
    }
    
    override func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        super.peripheral(peripheral, didDiscoverCharacteristicsFor: service, error: error)

        guard
            error == nil,
            service.characteristics?.contains(where: { $0.uuid == CBUUID(string: CBUUID_WriteCharacteristic_Libre2) }) == true,
            service.characteristics?.contains(where: { $0.uuid == CBUUID(string: CBUUID_ReceiveCharacteristic_Libre2) }) == true
        else { return }
        
        // there should be already stored a value for libreSensorUID in the userdefaults at this moment, otherwise processing is not possible
        guard let libreSensorUID = UserDefaults.standard.libreSensorUID else {
            trace("in peripheral didDiscoverCharacteristicsFor but libreSensorUID is not known, no further processing", log: log, category: ConstantsLog.categoryCGMLibre2, type: .info)
            
            return
        }
        
        // there should be already stored a value for librePatchInfo in the userdefaults at this moment, otherwise processing is not possible
        guard let librePatchInfo = UserDefaults.standard.librePatchInfo else {
            trace("in peripheral didDiscoverCharacteristicsFor but librePatchInfo is not known, no further processing", log: log, category: ConstantsLog.categoryCGMLibre2, type: .info)
            
            return
        }

        // the unlock algorithm reads 6 bytes directly, so invalid restored sensor metadata must be rejected before creating the payload
        guard libreSensorUID.count >= 6, librePatchInfo.count >= 6 else {
            trace("in peripheral didDiscoverCharacteristicsFor but the stored sensor metadata is incomplete, no further processing", log: log, category: ConstantsLog.categoryCGMLibre2, type: .error)

            return
        }

        UserDefaults.standard.libreActiveSensorUnlockCount += 1

        trace("sensorid as data =  %{public}@, patchinfo = %{public}@, unlockcode = %{public}@, unlockcount = %{public}@", log: log, category: ConstantsLog.categoryCGMLibre2, type: .info, libreSensorUID.hexEncodedString(), librePatchInfo.hexEncodedString(), UserDefaults.standard.libreActiveSensorUnlockCode.description, UserDefaults.standard.libreActiveSensorUnlockCount.description)
        
        let unLockPayLoad = Data(Libre2BLEUtilities.streamingUnlockPayload(sensorUID: libreSensorUID, info: librePatchInfo, enableTime: UserDefaults.standard.libreActiveSensorUnlockCode, unlockCount: UserDefaults.standard.libreActiveSensorUnlockCount))

        // Queue the unlock directly after the notification subscription. Waiting for CoreBluetooth's
        // notification-state callback can delay it long enough for Libre 2 to disconnect.
        trace("in peripheral didDiscoverCharacteristicsFor, writing streaming unlock payload: %{public}@", log: log, category: ConstantsLog.categoryCGMLibre2, type: .info, unLockPayLoad.hexEncodedString())
            
        // user may have chosen to run xDrip4iOS in parallel with other apps, in this case suppress sending unlockpayload
        if !UserDefaults.standard.suppressUnLockPayLoad {
            _ = writeDataToPeripheral(data: unLockPayLoad, type: .withResponse)
        }
    }
    
    override func prepareForRelease() {
        // Clear base CB delegates + unsubscribe common receiveCharacteristic synchronously on main
        super.prepareForRelease()
        // Libre2-specific transient state cleanup
        let tearDown = {
            self.nfcScanGate.finishScan()
            self.frameAssembler.reset()
            self.tempSensorSerialNumber = nil
            self.libreNFC = nil
            self.libreSensorType = nil
            self.expectedBluetoothNameFromNFC = nil
        }
        if Thread.isMainThread {
            tearDown()
        } else {
            DispatchQueue.main.sync(execute: tearDown)
        }
    }

    // MARK: - helpers

    /// Returns nil when the connected peripheral cannot be validated. A missing identifier must
    /// not be reported as a wrong sensor because connection and payload authentication still
    /// provide their own checks.
    private func connectedDeviceMatchesScannedSensor(serialNumber: LibreSensorSerialNumber) -> Bool? {
        guard let deviceName = deviceName else { return nil }

        if libreSensorType?.usesMacAddressAsBluetoothName == true {
            guard let expectedBluetoothNameFromNFC = expectedBluetoothNameFromNFC else { return nil }

            return deviceName.caseInsensitiveCompare(expectedBluetoothNameFromNFC) == .orderedSame
        }

        // Preserve the legacy comparison: historically the first decoded serial character was
        // unreliable, so only the final nine characters were used to identify ABBOTT-named sensors.
        return serialNumber.serialNumber.suffix(9).uppercased() == deviceName.suffix(9).uppercased()
    }
    
    /// process value received from transmitter
    public func processValue(value: Data, sensorUID: Data) {
        let arrival = frameAssemblyClock.now
        let frameArrivalDate = Date()
        let appendResult = frameAssembler.append(value, arrival: arrival)

        if let timedOutPartialFrame = appendResult.timedOutPartialFrame {
            trace(
                "Libre 2 partial frame timed out: discardedBytes=%{public}@, assemblyElapsedSeconds=%{public}@, newFragmentBytes=%{public}@",
                log: log,
                category: ConstantsLog.categoryCGMLibre2,
                type: .error,
                timedOutPartialFrame.discardedByteCount.description,
                formatted(timedOutPartialFrame.assemblyDuration),
                value.count.description
            )
        }

        switch appendResult.frameResult {
        case .incomplete:
            return

        case let .oversized(receivedByteCount):
            trace("in peripheral didUpdateValueFor, assembled Libre 2 frame contains %{public}@ bytes instead of 46, discarding it", log: log, category: ConstantsLog.categoryCGMLibre2, type: .error, receivedByteCount.description)

        case let .complete(encryptedFrame, assemblyDuration):
            processCompleteFrame(
                encryptedFrame,
                sensorUID: sensorUID,
                frameArrivalDate: frameArrivalDate,
                assemblyDuration: assemblyDuration
            )
        }
    }

    /// Decrypts a complete frame before parsing it with the time at which CoreBluetooth delivered
    /// the final fragment. The Libre sensor-minute counter is an age counter, not a wall clock, and
    /// its real cadence is not exactly 60 seconds. It must therefore never be compared with elapsed
    /// wall-clock time to decide whether an otherwise valid frame should be accepted.
    private func processCompleteFrame(
        _ encryptedFrame: Data,
        sensorUID: Data,
        frameArrivalDate: Date,
        assemblyDuration: TimeInterval
    ) {
        do {
            let decryptedFrame = Data(try Libre2BLEUtilities.decryptBLE(sensorUID: sensorUID, data: encryptedFrame))

            // Keep parser history and its downstream delegates on the main queue. Capturing the
            // arrival date above prevents a scheduling delay here from giving the frame a later
            // timestamp, without guessing its age from the sensor-minute counter.
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }

                self.processFrameOnMain(
                    decryptedFrame,
                    frameArrivalDate: frameArrivalDate,
                    assemblyDuration: assemblyDuration
                )
            }

            // TODO: add sensor start date -> userdefaults
        } catch {
            trace("in peripheral didUpdateValueFor, error while parsing/decrypting data = %{public}@", log: log, category: ConstantsLog.categoryCGMLibre2, type: .error, error.localizedDescription)

            // the frame arrived but not with the key this app holds: after three of them the sensor status asks for a new scan
            DispatchQueue.main.async { [weak self] in
                self?.recordSensorHealth(.undecryptable, sensorTimeInMinutes: nil)
            }
        }
    }

    private func processFrameOnMain(
        _ decryptedFrame: Data,
        frameArrivalDate: Date,
        assemblyDuration: TimeInterval
    ) {
        dispatchPrecondition(condition: .onQueue(.main))

        let libre1DerivedAlgorithmParameters: Libre1DerivedAlgorithmParameters?
        if isWebOOPEnabled() {
            guard let storedParameters = UserDefaults.standard.libre1DerivedAlgorithmParameters,
                  storedParameters.serialNumber == sensorSerialNumber else {
                trace("web oop enabled but libre1DerivedAlgorithmParameters is nil or libre1DerivedAlgorithmParameters.serialNumber != sensorSerialNumber, no further processing", log: log, category: ConstantsLog.categoryCGMLibre2, type: .info)
                return
            }
            libre1DerivedAlgorithmParameters = storedParameters
        } else {
            libre1DerivedAlgorithmParameters = nil
        }

        let parsedBLEData = Libre2BLEUtilities.parseBLEData(
            decryptedFrame,
            libre1DerivedAlgorithmParameters: libre1DerivedAlgorithmParameters,
            newestReadingDate: frameArrivalDate
        )

        Libre2BLEUtilities.commitRawValueHistory(from: parsedBLEData)

        recordSensorHealth(parsedBLEData.outcome, sensorTimeInMinutes: Int(parsedBLEData.sensorTimeInMinutes))

        trace(
            "accepted Libre 2 frame: sensorTime=%{public}@, generatedReadingCount=%{public}@, newestGeneratedTimestampSecondsSince1970=%{public}@, assemblySeconds=%{public}@, appInForeground=%{public}@",
            log: log,
            category: ConstantsLog.categoryCGMLibre2,
            type: .info,
            parsedBLEData.sensorTimeInMinutes.description,
            parsedBLEData.bleGlucose.count.description,
            formatted(parsedBLEData.bleGlucose.first?.timeStamp.timeIntervalSince1970),
            formatted(assemblyDuration),
            UserDefaults.standard.appInForeGround.description
        )

        linkFrameCount += 1
        linkLastFrameAt = Date()
        armStreamWatchdog()

        var copy = parsedBLEData.bleGlucose
        cgmTransmitterDelegate?.cgmTransmitterInfoReceived(glucoseData: &copy, transmitterBatteryInfo: nil, sensorAge: TimeInterval(minutes: Double(parsedBLEData.sensorTimeInMinutes)))
        cGMLibre2TransmitterDelegate?.received(sensorTimeInMinutes: Int(parsedBLEData.sensorTimeInMinutes), from: self)
    }

    private func formatted(_ value: TimeInterval?) -> String {
        guard let value else { return "n/a" }
        return String(format: "%.3f", value)
    }

    /// The sensor type from the NFC scan of this run, else from the patch info stored by the last scan (the type is not kept across a relaunch).
    private var knownSensorType: LibreSensorType? {
        if let libreSensorType { return libreSensorType }
        guard let patchInfo = UserDefaults.standard.librePatchInfo else { return nil }
        return LibreSensorType.type(patchInfo: patchInfo.hexEncodedString().uppercased())
    }

    /// Feeds one frame into the sensor status, keeps the status for the device screen and tells the app's sensor health banner about a sustained
    /// problem. A guess from frames never becomes a terminal failure (that raises an alarm and stays until a new sensor): a valid reading clears it,
    /// as in JugglucoNG.
    private func recordSensorHealth(_ outcome: Libre2FrameOutcome, sensorTimeInMinutes: Int?) {
        dispatchPrecondition(condition: .onQueue(.main))

        let now = Date()
        sensorHealth.record(outcome, sensorTimeInMinutes: sensorTimeInMinutes, at: now)

        let status = currentSensorStatus(at: now)

        if let address = deviceAddress {
            Libre2DeviceStatus.setLastPacket(now, for: address)
            if Libre2DeviceStatus.sensorStatus(for: address)?.status != status {
                trace("Libre 2 sensor status is now %{public}@, frame outcome %{public}@", log: log, category: ConstantsLog.categoryCGMLibre2, type: .info, status.rawValue, String(describing: outcome))
                Libre2DeviceStatus.setSensorStatus(status, at: now, for: address)
            }
            if outcome == .valid, Libre2DeviceStatus.lastLinkProblem(for: address) != nil {
                Libre2DeviceStatus.setLastLinkProblem(nil, for: address)
            }
        }

        if status.isSensorProblem {
            // reported with every frame: the banner appears only after the problem has lasted three hours
            lastReportedSensorProblem = true
            cgmTransmitterDelegate?.sensorHealthEventOccurred(.temporary(source: .libre, reason: .libreTemporarySensorIssue))
        } else if outcome == .valid, lastReportedSensorProblem != false {
            lastReportedSensorProblem = false
            cgmTransmitterDelegate?.sensorHealthEventOccurred(.recovered(source: .libre))
        }
    }

    /// The sensor's wear time in minutes, nil when its type is not known.
    private var maximumSensorTimeInMinutes: Int? {
        knownSensorType?.maxSensorAgeInDays().map { Int($0 * 24 * 60) }
    }

    /// The current sensor status for the device screen, `.unknown` until a frame has arrived in this run. Main queue only.
    func currentSensorStatus(at now: Date = Date()) -> Libre2SensorStatus {
        return sensorHealth.status(at: now, maximumSensorTimeInMinutes: maximumSensorTimeInMinutes)
    }

    /// A different sensor starts with a clean status.
    private func resetSensorHealth() {
        dispatchPrecondition(condition: .onQueue(.main))
        sensorHealth = Libre2SensorHealth()
        lastReportedSensorProblem = nil
        if let address = deviceAddress {
            Libre2DeviceStatus.setSensorStatus(nil, for: address)
            Libre2DeviceStatus.setLastLinkProblem(nil, for: address)
        }
    }

    // MARK: - CGMTransmitter protocol functions
    
    func setNonFixedSlopeEnabled(enabled: Bool) {
        if nonFixedSlopeEnabled != enabled {
            nonFixedSlopeEnabled = enabled
        }
    }
    
    /// set webOOPEnabled value
    func setWebOOPEnabled(enabled: Bool) {
        if webOOPEnabled != enabled {
            webOOPEnabled = enabled
        }
    }
    
    func cgmTransmitterType() -> CGMTransmitterType {
        return .Libre2
    }
    
    func isWebOOPEnabled() -> Bool {
        return webOOPEnabled
    }
    
    func isNonFixedSlopeEnabled() -> Bool {
        return nonFixedSlopeEnabled
    }
    
    func maxSensorAgeInDays() -> Double? {
        // the type of this run's scan, else the stored one: without it the expiry reminders are dropped after every restart of the app
        return knownSensorType?.maxSensorAgeInDays()
    }
    
    func getCBUUID_Service() -> String {
        return CBUUID_Service_Libre2
    }
    
    func getCBUUID_Receive() -> String {
        return CBUUID_ReceiveCharacteristic_Libre2
    }
}

#else

@objcMembers
class CGMLibre2Transmitter: BluetoothTransmitter, CGMTransmitter {}

#endif

// MARK: - LibreNFCDelegate functions

extension CGMLibre2Transmitter: LibreNFCDelegate {
    func received(fram: Data) {
        trace("received fram :  %{public}@", log: log, category: ConstantsLog.categoryCGMLibre2, type: .info, fram.hexEncodedString())
        
        // if we already know the patchinfo (which we should because normally received(sensorUID: Data, patchInfo: Data) gets called before received(fram: Data), then patchInfo should not be nil
        // same for sensorUID
        if let patchInfo = UserDefaults.standard.librePatchInfo, let sensorUID = UserDefaults.standard.libreSensorUID, let libreSensorType = LibreSensorType.type(patchInfo: patchInfo.hexEncodedString().uppercased()), let serialNumber = sensorSerialNumber {
            self.libreSensorType = libreSensorType
            
            var framCopy = fram
            
            if libreSensorType.decryptIfPossibleAndNeeded(rxBuffer: &framCopy, headerLength: 0, log: log, patchInfo: patchInfo.hexEncodedString().uppercased(), uid: Array(sensorUID)) {
                // we have all date to create libre1DerivedAlgorithmParameters
                UserDefaults.standard.libre1DerivedAlgorithmParameters = Libre1DerivedAlgorithmParameters(bytes: framCopy, serialNumber: serialNumber, libreSensorType: libreSensorType)
            }
        }
    }
    
    func received(sensorUID: Data, patchInfo: Data) {
        // store sensorUID as data in UserDefaults
        UserDefaults.standard.libreSensorUID = sensorUID
        
        // store the sensorUID as tempSensorSerialNumber (as LibreSensorSerialNumber)
        let receivedSensorSerialNumber = LibreSensorSerialNumber(withUID: sensorUID, with: LibreSensorType.type(patchInfo: patchInfo.hexEncodedString()))
        if let receivedSensorSerialNumber = receivedSensorSerialNumber {
            tempSensorSerialNumber = receivedSensorSerialNumber
        }
        
        // sensor serial number as String
        let receivedSensorSerialNumberAsString = receivedSensorSerialNumber?.serialNumber
        
        if let receivedSensorSerialNumberAsString = receivedSensorSerialNumberAsString {
            // is it a new value ?
            if sensorSerialNumber != receivedSensorSerialNumberAsString {
                trace("new sensor detected :  %{public}@", log: log, category: ConstantsLog.categoryCGMLibre2, type: .info, receivedSensorSerialNumberAsString)
                
                sensorSerialNumber = receivedSensorSerialNumberAsString
                
                // assign sensorStartDate, for this type of transmitter the sensorAge is passed in another call to cgmTransmitterDelegate
                DispatchQueue.main.async { [weak self] in
                    guard let self = self else { return }
                    self.resetSensorHealth()
                    self.cgmTransmitterDelegate?.newSensorDetected(sensorStartDate: nil)
                    self.cGMLibre2TransmitterDelegate?.received(serialNumber: receivedSensorSerialNumberAsString, from: self)
                }
            }
            
        } else {
            trace("could not created sensor serial number from received sensorUID, sensorUID = %{public}@", log: log, category: ConstantsLog.categoryCGMLibre2, type: .info, sensorUID.hexEncodedString())
        }
        
        trace("patchInfo received :  %{public}@", log: log, category: ConstantsLog.categoryCGMLibre2, type: .info, patchInfo.hexEncodedString())
        
        UserDefaults.standard.librePatchInfo = patchInfo
    }
    
    func streamingEnabled(successful: Bool) {
        if successful {
            trace("received streaming enabled message from NFC with result successful, setting unlockCount to 0", log: log, category: ConstantsLog.categoryCGMLibre2, type: .info)
            
            UserDefaults.standard.libreActiveSensorUnlockCount = 0

        } else {
            trace("received streaming enabled message from NFC with result unsuccessful", log: log, category: ConstantsLog.categoryCGMLibre2, type: .info)
        }
    }
    
    func nfcScanResult(_ result: LibreNFCScanResult) {
        nfcScanGate.finishScan()

        // Keep the Core NFC error and sensor payload in the developer trace. Only this closed result
        // crosses into the shareable Activity Log, so cancellation and timeout remain distinct from
        // an actual scan failure without exposing a sensor serial number or raw NFC response.
        let activity: TroubleshootingCGMActivity
        let developerResult: String
        switch result {
        case .succeeded:
            activity = .nfcScanSucceeded
            developerResult = "successful"
        case .failed:
            activity = .nfcScanFailed
            developerResult = "failed"
        case .cancelled:
            activity = .nfcScanCancelled
            developerResult = "cancelled"
        case .timedOut:
            activity = .nfcScanTimedOut
            developerResult = "timed out"
        }

        trace(
            "received NFC scan result from NFC with result %{public}@",
            log: log,
            category: ConstantsLog.categoryCGMLibre2,
            type: result == .succeeded ? .info : .error,
            troubleshooting: .standard(.cgm(source: .libre2, activity: activity)),
            developerResult
        )

        if result == .succeeded {
            // Avoid triggering the success observer more than once for the same scan.
            if !UserDefaults.standard.nfcScanSuccessful {
                UserDefaults.standard.nfcScanSuccessful = true
            }
        } else if !UserDefaults.standard.nfcScanFailed {
            // The current UI offers the same retry sheet for failure, cancellation and timeout. The
            // Activity Log has already retained the more accurate reason above.
            UserDefaults.standard.nfcScanFailed = true
        }
    }
    
    func startBLEScanning() {
        // NFC has just enabled streaming. The decision is taken on the central queue, which owns the stored identity.
        runOnCentralQueue { [weak self] in
            guard let self else { return }

            if let libreSensorType = self.libreSensorType,
               Libre2SensorIdentity.storedPeripheralBelongsToAnotherSensor(
                   storedName: self.storedBluetoothName,
                   scannedName: self.expectedBluetoothNameFromNFC,
                   usesMacAddressAsBluetoothName: libreSensorType.usesMacAddressAsBluetoothName
               ) {
                self.lookForReplacementSensor()
            } else {
                // A known sensor is reached with a pending connect (kept in the background), only a new one by scanning.
                _ = self.connectWithoutNFC(trigger: "after NFC scan")
            }
        }
    }

    func nfcScanExpectedDevice(serialNumber: String, macAddress: String) {
        let expectedBluetoothName = libreSensorType?.usesMacAddressAsBluetoothName == true
            ? macAddress
            : "ABBOTT" + serialNumber

        expectedBluetoothNameFromNFC = expectedBluetoothName
        updateExpectedDeviceName(name: expectedBluetoothName)
    }
}

/// Keeps the NFC scan the user asked for ahead of Bluetooth. Connecting or searching while it runs showed a Bluetooth search before anything was scanned,
/// could only reach the sensor that was being replaced, and on a first use put the Bluetooth permission prompt on top of the NFC session, which then
/// failed. So the session starts once Core Bluetooth has reported its state (which on a first use is after the prompt), and nothing connects or scans
/// until the session has ended. A transmitter scans once. Used from the main and the Bluetooth queue.
final class Libre2NFCScanGate {
    private enum Stage {
        case idle, waitingForBluetooth, scanning, done
    }

    private let lock = NSLock()
    private var stage = Stage.idle
    private var bluetoothStateKnown = false

    /// The user asked for a scan. True when the NFC session has to start now, false when it waits for Core Bluetooth or has been started before.
    func requestScan() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard stage == .idle else { return false }
        stage = bluetoothStateKnown ? .scanning : .waitingForBluetooth
        return bluetoothStateKnown
    }

    /// Core Bluetooth has reported a state other than unknown. True when a waiting NFC session has to start now.
    func bluetoothStateDidBecomeKnown() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        bluetoothStateKnown = true
        guard stage == .waitingForBluetooth else { return false }
        stage = .scanning
        return true
    }

    /// The NFC session ended, however it ended.
    func finishScan() {
        lock.lock()
        defer { lock.unlock() }
        stage = .done
    }

    /// True from the request until the scan has ended.
    var holdsBluetoothBack: Bool {
        lock.lock()
        defer { lock.unlock() }
        return stage == .waitingForBluetooth || stage == .scanning
    }
}

/// Whether the Bluetooth identity stored for a Libre 2 entry belongs to another sensor than the one just scanned by NFC. An entry keeps the name the sensor
/// advertised when it first connected; a replacement sensor advertises another one (and iOS gives it another peripheral identifier), so the stored identity
/// can never connect to it. Names are compared the way `CGMLibre2Transmitter.connectedDeviceMatchesScannedSensor` does: a sensor that advertises its MAC
/// address as its name (7F, "E0315D7E3586") must match in full, any other is "ABBOTT" + serial number, whose first serial character was unreliable, so only
/// the last nine characters count. Without a stored or scanned name nothing is known and nothing is dropped.
enum Libre2SensorIdentity {
    static func storedPeripheralBelongsToAnotherSensor(storedName: String?, scannedName: String?, usesMacAddressAsBluetoothName: Bool) -> Bool {
        guard let storedName, !storedName.isEmpty, let scannedName, !scannedName.isEmpty else { return false }

        if usesMacAddressAsBluetoothName {
            return storedName.caseInsensitiveCompare(scannedName) != .orderedSame
        }

        return storedName.suffix(9).uppercased() != scannedName.suffix(9).uppercased()
    }
}

/// One line per Libre 2 link for the trace: why it ended, how long it lasted, how many complete
/// frames it carried and how old the last one was (JugglucoNG #773).
struct Libre2LinkSummary: CustomStringConvertible {
    /// A minute's frame plus a missed one and some slack, as JugglucoNG.
    static let streamTimeout: TimeInterval = 150
    static let reconnectDelayAfterOwnHangUp: TimeInterval = 5

    let endedByWatchdog: Bool
    let error: String?
    let connectedSeconds: TimeInterval
    let frames: Int
    let lastFrameSecondsAgo: TimeInterval?

    var reason: String {
        if endedByWatchdog { return "no frame for \(Int(Self.streamTimeout)) s" }
        if let error { return "lost (\(error))" }
        return "closed by the app"
    }

    var description: String {
        "reason=\(reason), lasted=\(Int(connectedSeconds)) s, frames=\(frames), lastFrame="
            + (lastFrameSecondsAgo.map { "\(Int($0)) s ago" } ?? "none")
    }

    /// What the device screen shows as the last link problem, nil for a link that ended the usual way: the sensor drops a link that has delivered
    /// frames every now and then, so only a link without any frame, or one the watchdog had to end, is a problem.
    var problem: Libre2DeviceStatus.LinkProblem? {
        if endedByWatchdog { return .noFrames }
        if let error, frames == 0 { return .lost(error) }
        return nil
    }
}
