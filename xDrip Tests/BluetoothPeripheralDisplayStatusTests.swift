//
//  BluetoothPeripheralDisplayStatusTests.swift
//  xdripTests
//

import XCTest
import CoreBluetooth
@testable import xdrip

/// Generic heartbeat policy tests need no sensor and never alter the app's real preferences.
final class GenericHeartbeatSubscriptionTests: XCTestCase {
    private func channel(_ uuid: String, _ properties: CBCharacteristicProperties = .notify, service: String = "1234") -> GenericHeartbeatChannel {
        GenericHeartbeatChannel(service: service, characteristic: uuid, properties: properties)
    }

    func testCapabilityFilteringAndDeterministicRanking() {
        // Standard measurements win over arbitrary notify channels, then indication-only channels.
        let candidates = [channel("3333", .indicate), channel("1111"), channel("2AA7"), channel("2222", .read), channel("2A19", [.read, .notify], service: "180F")]
        let expected = ["1234/2AA7", "1234/1111", "1234/3333"]
        XCTAssertEqual(GenericHeartbeatChannel.ordered(candidates).map(\.id), expected)
        XCTAssertEqual(GenericHeartbeatChannel.ordered(candidates.reversed()).map(\.id), expected)
    }

    func testDuplicateUUIDPairsAreExcluded() {
        // A UUID pair must identify one physical characteristic, even in All mode.
        XCTAssertTrue(GenericHeartbeatChannel.ordered([channel("2222"), channel("2222")]).isEmpty)
    }

    func testAutomaticFallbackRequiresExplicitFailureAndStopsAfterSuccess() {
        // Silence leaves the first request pending; only its explicit failure opens the next candidate.
        var state = GenericHeartbeatSubscriptions()
        XCTAssertEqual(state.next(["a", "b"], mode: .automatic), ["a"])
        XCTAssertTrue(state.next(["a", "b"], mode: .automatic).isEmpty)
        XCTAssertEqual(state.outcome, "pending")
        XCTAssertTrue(state.complete("a", success: false))
        XCTAssertEqual(state.next(["a", "b"], mode: .automatic), ["b"])
        // A duplicate failure must not abandon the channel currently awaiting confirmation.
        XCTAssertFalse(state.complete("a", success: false))
        XCTAssertTrue(state.complete("b", success: true))
        XCTAssertTrue(state.next(["a", "b", "c"], mode: .automatic).isEmpty)
        XCTAssertEqual(state.outcome, "subscribed")
    }

    func testExhaustionAndSessionResetAreBounded() {
        // Exhausted candidates stay exhausted for this connection, without a retry loop.
        var state = GenericHeartbeatSubscriptions()
        XCTAssertEqual(state.next(["a"], mode: .automatic), ["a"])
        state.complete("a", success: false)
        XCTAssertTrue(state.next(["a"], mode: .automatic).isEmpty)
        XCTAssertEqual(state.outcome, "failed")
        // A new connection discards the old pending confirmations before discovery resumes.
        state = GenericHeartbeatSubscriptions()
        XCTAssertFalse(state.complete("a", success: true))
        XCTAssertEqual(state.next(["a"], mode: .automatic), ["a"])
    }

    func testCompatibilityModeRequestsEachSupportedChannelOnlyOnce() {
        // All may request multiple channels, but repeated discovery must not request them again.
        var state = GenericHeartbeatSubscriptions()
        XCTAssertEqual(state.next(["a", "b"], mode: .all), ["a", "b"])
        state.complete("a", success: true)
        XCTAssertTrue(state.next(["a", "b"], mode: .all).isEmpty)
        state.complete("b", success: false)
        XCTAssertEqual(state.subscribed, ["a"])
    }

    func testPerDevicePersistenceDefaultsAndRemoval() throws {
        // Isolate storage and clean up even when an assertion fails.
        let suite = "GenericHeartbeatTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertEqual(GenericHeartbeatSettings.load("one", defaults: defaults), GenericHeartbeatSettings())
        var settings = GenericHeartbeatSettings()
        // Decode the old experimental format without reviving manual or battery controls.
        defaults.set(Data(#"{"mode":"selected","characteristic":"1234/2AA7","readBattery":false}"#.utf8), forKey: "genericHeartbeat.ONE")
        settings.mode = .automatic
        XCTAssertEqual(GenericHeartbeatSettings.load("ONE", defaults: defaults), settings)
        XCTAssertEqual(GenericHeartbeatSettings.load("one", defaults: defaults), settings)
        // Saving the simplified format must round-trip the existing Single choice.
        settings.save("one", defaults: defaults)
        XCTAssertEqual(GenericHeartbeatSettings.load("ONE", defaults: defaults), settings)
        XCTAssertEqual(GenericHeartbeatSettings.load("two", defaults: defaults), GenericHeartbeatSettings())
        GenericHeartbeatSettings.remove("one", defaults: defaults)
        XCTAssertEqual(GenericHeartbeatSettings.load("one", defaults: defaults), GenericHeartbeatSettings())
        defaults.set(Data("invalid".utf8), forKey: "genericHeartbeat.ONE")
        XCTAssertEqual(GenericHeartbeatSettings.load("one", defaults: defaults), GenericHeartbeatSettings())
    }

    func testSimplifiedPickerContainsOnlyCompatibleAndAutomaticModes() {
        // The persisted automatic value represents Single; no hidden third mode remains.
        XCTAssertEqual(GenericHeartbeatSettings.Mode.allCases, [.all, .automatic])
    }

    func testSupportLabelsMatchTheTwoSubscriptionChoices() {
        // Keep support files readable without renaming the persisted automatic preference.
        XCTAssertEqual(GenericHeartbeatSettings.Mode.automatic.rawValue, "automatic")
        XCTAssertEqual(GenericHeartbeatSettings.Mode.automatic.logDescription, "Single")
        XCTAssertEqual(GenericHeartbeatSettings.Mode.all.logDescription, "All")
    }

    func testUnexpectedStateChangesDoNotCompletePendingRequests() {
        var state = GenericHeartbeatSubscriptions()
        XCTAssertEqual(state.next(["a", "b"], mode: .automatic), ["a"])
        // An unsolicited channel may become active, but must not consume the pending request.
        state.observe("b", isNotifying: true)
        XCTAssertEqual(state.pending, ["a"])
        XCTAssertEqual(state.subscribed, ["b"])
        XCTAssertFalse(state.complete("b", success: false))
        state.observe("b", isNotifying: false)
        XCTAssertTrue(state.subscribed.isEmpty)
        XCTAssertEqual(state.pending, ["a"])
        XCTAssertTrue(state.next(["a", "b"], mode: .automatic).isEmpty)
    }
}

final class BluetoothPeripheralDisplayStatusTests: XCTestCase {
    func testLibreWatchStatusOnlyOverridesPhoneStatusDuringCollectionOrHandoff() throws {
        for status in [DirectWatchReadingStatus.off, .phoneCollecting, .paused, .suspended] {
            XCTAssertNil(BluetoothPeripheralWatchStatus(status))
        }

        let handoff = try XCTUnwrap(BluetoothPeripheralWatchStatus(.connecting))
        XCTAssertEqual(handoff.fullStatusText, TextsDirectWatch.connecting)

        let collecting = try XCTUnwrap(BluetoothPeripheralWatchStatus(.current))
        XCTAssertEqual(collecting.fullStatusText, TextsDirectWatch.collectingOnWatch)

        let overdue = try XCTUnwrap(BluetoothPeripheralWatchStatus(.overdue))
        XCTAssertEqual(overdue.fullStatusText, TextsDirectWatch.watchReadingOverdue)
    }

    func testWatchUsesTheStandardConnectionStatusForTheDevicesList() {
        let phone = BluetoothPeripheralDisplayStatus.notScanning
        let connected = DirectWatchSingleLinkConnection(state: .connected)
        XCTAssertEqual(phone.includingWatchConnection(connected, readingStatus: .waiting), .connected)
        XCTAssertEqual(phone.includingWatchConnection(connected, readingStatus: .overdue), .connected)
        XCTAssertEqual(phone.includingWatchConnection(.init(state: .scanning), readingStatus: .current), .discovering)
        XCTAssertEqual(phone.includingWatchConnection(.init(state: .reconnecting), readingStatus: .current), .reconnecting)
        XCTAssertEqual(phone.includingWatchConnection(nil, readingStatus: .current), .connected)
        XCTAssertEqual(phone.includingWatchConnection(nil, readingStatus: .connecting), .connecting)
        XCTAssertEqual(phone.includingWatchConnection(nil, readingStatus: .phoneCollecting), .notScanning)
        XCTAssertEqual(BluetoothPeripheralDisplayStatus.connected.includingWatchConnection(nil, readingStatus: .connecting), .connected)
    }

    func testConnectedTakesPrecedenceOverEveryOtherInput() {
        XCTAssertEqual(status(isConnected: true), .connected)
    }

    func testExplicitNewDeviceDiscoveryTakesPrecedenceOverInactiveState() {
        XCTAssertEqual(status(isDiscovering: true), .discovering)
    }

    func testDisabledPeripheralIsNotScanning() {
        XCTAssertEqual(status(), .notScanning)
    }

    func testEnabledPeripheralConnectsUntilFirstSuccess() {
        XCTAssertEqual(status(isEnabled: true), .connecting)
    }

    func testPreviouslyConnectedIntermittentDexcomWaitsForNextReading() {
        XCTAssertEqual(
            status(isEnabled: true, hasConnected: true, isIntermittent: true),
            .waitingForNextReading
        )
    }

    func testRelaunchedIntermittentDexcomRetainsWaitingState() {
        XCTAssertEqual(
            status(isEnabled: true, hasConnected: true, isIntermittent: true),
            .waitingForNextReading
        )
    }

    func testHealthyDexcomWaitingShowsElapsedTimer() {
        XCTAssertTrue(BluetoothPeripheralDisplayStatus.waitingForNextReading.showsElapsedTime)
        XCTAssertFalse(BluetoothPeripheralDisplayStatus.connected.showsElapsedTime)
        XCTAssertFalse(BluetoothPeripheralDisplayStatus.notScanning.showsElapsedTime)
    }

    func testManualReactivationReturnsToConnectingUntilAnotherSuccess() {
        XCTAssertEqual(
            status(isEnabled: true, hasConnected: false, isIntermittent: true),
            .connecting
        )
    }

    func testPreviouslyConnectedContinuousPeripheralIsReconnecting() {
        XCTAssertEqual(
            status(isEnabled: true, hasConnected: true, isIntermittent: false),
            .reconnecting
        )
    }

    func testOnlyDirectAndHeartbeatDexcomTypesUseIntermittentPresentation() {
        XCTAssertTrue(BluetoothPeripheralType.DexcomType.usesIntermittentConnection)
        XCTAssertTrue(BluetoothPeripheralType.DexcomG7Type.usesIntermittentConnection)
        XCTAssertTrue(BluetoothPeripheralType.DexcomG7HeartBeatType.usesIntermittentConnection)

        XCTAssertFalse(BluetoothPeripheralType.Libre2Type.usesIntermittentConnection)
        XCTAssertFalse(BluetoothPeripheralType.MiaoMiaoType.usesIntermittentConnection)
        XCTAssertFalse(BluetoothPeripheralType.BubbleType.usesIntermittentConnection)
        XCTAssertFalse(BluetoothPeripheralType.Libre3HeartBeatType.usesIntermittentConnection)
        XCTAssertFalse(BluetoothPeripheralType.OmniPodHeartBeatType.usesIntermittentConnection)
        XCTAssertFalse(BluetoothPeripheralType.MedtrumTouchCareNanoType.usesIntermittentConnection)
        XCTAssertFalse(BluetoothPeripheralType.M5StackType.usesIntermittentConnection)
        XCTAssertFalse(BluetoothPeripheralType.M5StickCType.usesIntermittentConnection)
    }

    func testSibionics2IsAvailableInTheDirectCGMAddFlow() {
        XCTAssertEqual(BluetoothPeripheralType.Sibionics2Type.category(), .CGM)
        XCTAssertTrue(
            BluetoothPeripheralType.preferredSelectionOrder[.CGM]?.contains(.Sibionics2Type) == true
        )
    }

    func testNewPeripheralPersistsFalseActivationSuccessByDefault() throws {
        let coreDataManager = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
        let dexcom = DexcomG5(
            address: "test-dexcom",
            name: "Dexcom",
            alias: nil,
            nsManagedObjectContext: coreDataManager.mainManagedObjectContext
        )

        XCTAssertTrue(dexcom.blePeripheral.shouldconnect)
        XCTAssertFalse(dexcom.blePeripheral.hasConnectedSinceActivation)

        coreDataManager.saveChanges()
        let objectID = dexcom.blePeripheral.objectID
        coreDataManager.mainManagedObjectContext.reset()

        let restored = try XCTUnwrap(
            coreDataManager.mainManagedObjectContext.existingObject(with: objectID) as? BLEPeripheral
        )
        XCTAssertFalse(restored.hasConnectedSinceActivation)
    }

    func testManagerRecordsDirectAndHeartbeatSuccessAndResetsOnlyOnActivationChange() {
        let coreDataManager = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
        let delegate = ConnectionStatusCGMDelegateStub()
        var presentationRefreshCount = 0
        let manager = BluetoothPeripheralManager(
            coreDataManager: coreDataManager,
            cgmTransmitterDelegate: delegate,
            messageHandler: { _, _ in },
            heartBeatFunction: nil,
            cgmTransmitterInfoChanged: {},
            connectionPresentationChanged: { presentationRefreshCount += 1 }
        )
        let context = coreDataManager.mainManagedObjectContext
        let g6 = DexcomG5(address: "test-g6", name: "Dexcom", alias: nil, nsManagedObjectContext: context)
        let g7 = DexcomG7(address: "test-g7", name: "Dexcom", alias: nil, nsManagedObjectContext: context)
        let heartbeat = DexcomG7HeartBeat(address: "test-heartbeat", name: "Dexcom", alias: nil, nsManagedObjectContext: context)

        manager.recordSuccessfulConnection(for: g6)
        manager.recordSuccessfulConnection(for: g7)
        manager.recordSuccessfulConnection(for: heartbeat)

        XCTAssertTrue(g6.blePeripheral.hasConnectedSinceActivation)
        XCTAssertTrue(g7.blePeripheral.hasConnectedSinceActivation)
        XCTAssertTrue(heartbeat.blePeripheral.hasConnectedSinceActivation)

        manager.recordDisconnection(for: g6)
        XCTAssertTrue(g6.blePeripheral.hasConnectedSinceActivation)
        manager.setConnectionEnabled(false, for: g6)
        XCTAssertFalse(g6.blePeripheral.hasConnectedSinceActivation)
        manager.setConnectionEnabled(true, for: g6)
        XCTAssertFalse(g6.blePeripheral.hasConnectedSinceActivation)
        XCTAssertEqual(presentationRefreshCount, 6)
    }

    func testSavedLibre2GetsAFreshTransmitterImmediatelyAfterRetirement() throws {
        let coreDataManager = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
        let delegate = ConnectionStatusCGMDelegateStub()
        let manager = BluetoothPeripheralManager(
            coreDataManager: coreDataManager,
            cgmTransmitterDelegate: delegate,
            messageHandler: { _, _ in },
            heartBeatFunction: nil,
            cgmTransmitterInfoChanged: {}
        )
        let sensor = Libre2(address: UUID().uuidString, name: "Libre 2 Plus", alias: nil,
                            nsManagedObjectContext: coreDataManager.mainManagedObjectContext)
        sensor.patchInfo = Data([0x84, 0x0E, 0x31, 0x01, 0x00, 0x00])
        sensor.blePeripheral.shouldconnect = false
        manager.bluetoothPeripherals.append(sensor)
        manager.bluetoothTransmitters.append(nil)

        let original = try XCTUnwrap(manager.getBluetoothTransmitter(for: sensor, createANewOneIfNecesssary: true) as? CGMLibre2Transmitter)
        manager.setBluetoothTransmitterToNil(forBluetoothPeripheral: sensor)
        let replacement = try XCTUnwrap(manager.getBluetoothTransmitter(for: sensor, createANewOneIfNecesssary: true) as? CGMLibre2Transmitter)

        XCTAssertFalse(original === replacement)
        XCTAssertEqual(replacement.maxSensorAgeInDays(), 15.5)
        manager.setBluetoothTransmitterToNil(forBluetoothPeripheral: sensor)
    }

    func testManualDisconnectPreservesG6AndG7TransmitterSensorMetadata() {
        let coreDataManager = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
        let delegate = ConnectionStatusCGMDelegateStub()
        let manager = BluetoothPeripheralManager(
            coreDataManager: coreDataManager,
            cgmTransmitterDelegate: delegate,
            messageHandler: { _, _ in },
            heartBeatFunction: nil,
            cgmTransmitterInfoChanged: {}
        )
        let context = coreDataManager.mainManagedObjectContext
        let g6 = DexcomG5(address: "test-g6", name: "Dexcom", alias: nil, nsManagedObjectContext: context)
        let g7 = DexcomG7(address: "test-g7", name: "Dexcom", alias: nil, nsManagedObjectContext: context)
        let sensorStartDate = Date(timeIntervalSince1970: 1_800_000_000)
        g6.sensorStartDate = sensorStartDate
        g7.sensorStartDate = sensorStartDate

        manager.setConnectionEnabled(false, for: g6)
        manager.setConnectionEnabled(false, for: g7)

        XCTAssertEqual(g6.sensorStartDate, sensorStartDate)
        XCTAssertEqual(g7.sensorStartDate, sensorStartDate)
    }

    private func status(
        isConnected: Bool = false,
        isEnabled: Bool = false,
        hasConnected: Bool = false,
        isIntermittent: Bool = false,
        isDiscovering: Bool = false
    ) -> BluetoothPeripheralDisplayStatus {
        BluetoothPeripheralDisplayStatus(
            isConnected: isConnected,
            isEnabled: isEnabled,
            hasConnectedSinceActivation: hasConnected,
            usesIntermittentConnection: isIntermittent,
            isDiscoveringNewPeripheral: isDiscovering
        )
    }
}

final class StandardBluetoothBatteryLevelTests: XCTestCase {
    func testParsesValidStandardBatteryPercentages() {
        // EmaLink/OrangeLink-compatible Battery Service values include both boundary percentages.
        XCTAssertEqual(StandardBluetoothBatteryLevel.percentage(from: Data([0])), 0)
        XCTAssertEqual(StandardBluetoothBatteryLevel.percentage(from: Data([57])), 57)
        XCTAssertEqual(StandardBluetoothBatteryLevel.percentage(from: Data([100])), 100)
    }

    func testRejectsMissingMalformedAndOutOfRangeBatteryValues() {
        XCTAssertNil(StandardBluetoothBatteryLevel.percentage(from: nil))
        XCTAssertNil(StandardBluetoothBatteryLevel.percentage(from: Data()))
        XCTAssertNil(StandardBluetoothBatteryLevel.percentage(from: Data([50, 51])))
        XCTAssertNil(StandardBluetoothBatteryLevel.percentage(from: Data([101])))
    }

    func testPresentationIsInvisibleUntilAValidLevelExists() {
        // Absence stays invisible for normal heartbeat users, while a genuine empty battery must
        // remain distinguishable from an unsupported EmaLink or OrangeLink battery service.
        XCTAssertNil(BluetoothBatteryLevelPresentation.detail(for: nil))
        XCTAssertNil(BluetoothBatteryLevelPresentation.detail(for: -1))
        XCTAssertNil(BluetoothBatteryLevelPresentation.detail(for: 101))
        XCTAssertEqual(BluetoothBatteryLevelPresentation.detail(for: 0), "0 %")
        XCTAssertEqual(BluetoothBatteryLevelPresentation.detail(for: 57), "57 %")
    }
}

/// The add screen's list of nearby sensors (iCan, AiDex, Anytime, MQ, Ottai, CareSens Air, SmartGuide, GS3 China, GS1 Pro and
/// Sibionics).
final class DiscoveryListTests: XCTestCase {

    func testEverySensorTypeWithItsOwnDriverOffersTheList() {
        let offering: [BluetoothPeripheralType] = [.Sibionics1Type, .Sibionics2Type, .iCanType, .aiDexType, .anytimeType, .mqType, .ottaiType, .careSensAirType, .smartGuideType, .sibionicsGs3ChinaType, .sibionicsGs1ProType]
        for type in offering {
            XCTAssertTrue(type.offersDiscoveryList, type.rawValue)
        }
        // types that find their sensor by a name or an NFC scan keep connecting on their own
        let notOffering: [BluetoothPeripheralType] = [.DexcomType, .DexcomG7Type, .Libre2Type, .Libre3Type, .MiaoMiaoType, .BubbleType, .M5StackType]
        for type in notOffering {
            XCTAssertFalse(type.offersDiscoveryList, type.rawValue)
        }
    }

    func testSensorsWithTheSameNameAreToldApartByTheEndOfTheirIdentifier() {
        let first = BluetoothPeripheralScanResult(identifier: "EBA57A73-5F98-A4EF-0D0D-367B75AA4D9C", name: "Sinocare CGM", rssi: -73)
        let second = BluetoothPeripheralScanResult(identifier: "0F1E2D3C-4B5A-6978-8796-A5B4C3D2E1F0", name: "Sinocare CGM", rssi: -81)
        let other = BluetoothPeripheralScanResult(identifier: "11111111-2222-3333-4444-555555556666", name: "P225044UHA", rssi: -60)

        let titles = BluetoothPeripheralScanResult.rowTitles(for: [first, second, other])

        XCTAssertEqual(titles[first.identifier], "Sinocare CGM …4D9C")
        XCTAssertEqual(titles[second.identifier], "Sinocare CGM …E1F0")
        // a name that is shown once stays as advertised
        XCTAssertEqual(titles[other.identifier], "P225044UHA")
    }

    /// Expected values: a Python port of `DiscoveryReportThrottle` run on the same steps. The scan lets a sensor
    /// advertise several times a second, so only a changed signal strength at least a second after the last
    /// report reaches the list, and the first advertisement of a sensor always does.
    func testRepeatedAdvertisementsRefreshTheListAtMostOncePerSecond() {
        var throttle = DiscoveryReportThrottle()
        let start = Date(timeIntervalSince1970: 1_800_000_000)

        XCTAssertTrue(throttle.shouldReport(identifier: "A", rssi: -70, now: start))
        // same strength
        XCTAssertFalse(throttle.shouldReport(identifier: "A", rssi: -70, now: start.addingTimeInterval(2)))
        // changed, but half a second after the last report
        XCTAssertFalse(throttle.shouldReport(identifier: "A", rssi: -60, now: start.addingTimeInterval(0.5)))
        // changed, exactly one second after the last report
        XCTAssertTrue(throttle.shouldReport(identifier: "A", rssi: -60, now: start.addingTimeInterval(1)))
        // CoreBluetooth's "unavailable" reading never counts
        XCTAssertFalse(throttle.shouldReport(identifier: "A", rssi: DiscoveryReportThrottle.unavailableRSSI, now: start.addingTimeInterval(5)))
        // unchanged since the last report, however long ago
        XCTAssertFalse(throttle.shouldReport(identifier: "A", rssi: -60, now: start.addingTimeInterval(9)))
        // another sensor is told apart, and its first advertisement is always reported
        XCTAssertTrue(throttle.shouldReport(identifier: "B", rssi: DiscoveryReportThrottle.unavailableRSSI, now: start.addingTimeInterval(9)))
        XCTAssertTrue(throttle.shouldReport(identifier: "A", rssi: -55, now: start.addingTimeInterval(9.5)))

        // after a pick (or a timeout) the list starts again
        throttle.reset()
        XCTAssertTrue(throttle.shouldReport(identifier: "A", rssi: -55, now: start.addingTimeInterval(10)))
    }

    func testASingleSensorKeepsItsAdvertisedName() {
        let only = BluetoothPeripheralScanResult(identifier: "EBA57A73-5F98-A4EF-0D0D-367B75AA4D9C", name: "Sinocare CGM", rssi: -73)

        XCTAssertEqual(BluetoothPeripheralScanResult.rowTitles(for: [only])[only.identifier], "Sinocare CGM")
        XCTAssertTrue(BluetoothPeripheralScanResult.rowTitles(for: []).isEmpty)
    }
}

private final class ConnectionStatusCGMDelegateStub: CGMTransmitterDelegate {
    func newSensorDetected(sensorStartDate: Date?) {}
    func sensorStopDetected() {}
    func sensorNotDetected() {}
    func cgmTransmitterInfoReceived(glucoseData: inout [GlucoseData], transmitterBatteryInfo: TransmitterBatteryInfo?, sensorAge: TimeInterval?) {}
    func errorOccurred(xDripError: XdripError) {}
}

/// The sound for a sensor that connects again after a pause.
final class SensorConnectionSoundPolicyTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func plays(connectionChange: TimeInterval?, reading: TimeInterval?) -> Bool {
        SensorConnectionSoundPolicy.shouldPlay(
            lastChange: connectionChange.map { now.addingTimeInterval(-$0) },
            lastReading: reading.map { now.addingTimeInterval(-$0) },
            now: now
        )
    }

    func testTheFirstConnectionOfASensorIsHeard() {
        XCTAssertTrue(plays(connectionChange: nil, reading: nil))
        XCTAssertTrue(plays(connectionChange: nil, reading: 60))
    }

    func testASensorThatWasGoneElevenMinutesIsHeard() {
        XCTAssertTrue(plays(connectionChange: 660, reading: 660))
        XCTAssertFalse(plays(connectionChange: 659, reading: 659))
        XCTAssertTrue(plays(connectionChange: 1_200, reading: nil))
    }

    func testASensorThatConnectsForEveryReadingStaysQuiet() {
        XCTAssertFalse(plays(connectionChange: 270, reading: 300))
    }

    func testRecentReadingsMeanThereWasNoPause() {
        // The app was closed while connected: the last connection change is old, the readings are not.
        XCTAssertFalse(plays(connectionChange: 7_200, reading: 60))
    }
}
