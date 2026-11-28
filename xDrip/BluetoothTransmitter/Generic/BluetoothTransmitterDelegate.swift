import Foundation
import CoreBluetooth

/// A nearby BLE peripheral found during an explicit device scan.
struct BluetoothPeripheralScanResult: Identifiable, Equatable {
    let identifier: String
    let name: String
    let rssi: Int

    var id: String { identifier }

    /// The title of each row of a discovery list, by peripheral identifier. Two sensors of one kind often advertise
    /// the same name (every iCan is "Sinocare CGM"): rows that would read alike get the last characters of the
    /// Bluetooth identifier, the one thing that tells them apart.
    static func rowTitles(for devices: [BluetoothPeripheralScanResult]) -> [String: String] {
        var namesCount = [String: Int]()
        for device in devices {
            namesCount[device.name, default: 0] += 1
        }
        var titles = [String: String]()
        for device in devices {
            if namesCount[device.name, default: 0] > 1 {
                titles[device.identifier] = device.name + " …" + String(device.identifier.suffix(4))
            } else {
                titles[device.identifier] = device.name
            }
        }
        return titles
    }
}

/// Decides which advertisements of a nearby sensor reach the add screen's discovery list. A transmitter that
/// lists candidates scans with duplicates allowed, so one sensor can advertise several times a second: the first
/// advertisement is always reported, a later one only when the signal strength differs from the one last
/// reported and at least `minimumInterval` has passed. CoreBluetooth's "unavailable" reading (127) never counts.
struct DiscoveryReportThrottle {
    static let minimumInterval: TimeInterval = 1
    static let unavailableRSSI = 127

    private var lastReports = [String: (rssi: Int, at: Date)]()

    /// True when the advertisement should be reported; remembers it then.
    mutating func shouldReport(identifier: String, rssi: Int, now: Date) -> Bool {
        if let last = lastReports[identifier] {
            guard rssi != Self.unavailableRSSI,
                  rssi != last.rssi,
                  now.timeIntervalSince(last.at) >= Self.minimumInterval else { return false }
        }
        lastReports[identifier] = (rssi: rssi, at: now)
        return true
    }

    mutating func reset() {
        lastReports.removeAll()
    }
}

/// delegate used for any type of BluetoothTransmitter
protocol BluetoothTransmitterDelegate: AnyObject {
 
    // MARK: - Generic functions that can be used for any type of BluetoothTransmitter
    
    /// A transmitter found a compatible peripheral while the user is choosing a device.
    func didDiscoverBluetoothPeripheral(
        _ result: BluetoothPeripheralScanResult,
        bluetoothTransmitter: BluetoothTransmitter
    )

    /// A sensor the user picked from the discovery list could not be connected to in time. The transmitter forgot it
    /// and went back to scanning, so the list has to be offered again.
    func didRestartDiscovery(bluetoothTransmitter: BluetoothTransmitter)

    /// did connect to
    /// - parameters:
    ///     - bluetoothTransmitter : the bluetoothTransmitter to which the connection is made
    func didConnectTo(bluetoothTransmitter: BluetoothTransmitter)
    
    /// did disconnect from bluetoothTransmitter
    func didDisconnectFrom(bluetoothTransmitter: BluetoothTransmitter)
    
    /// the ios device did change bluetooth status
    func deviceDidUpdateBluetoothState(state: CBManagerState, bluetoothTransmitter: BluetoothTransmitter)
    
    /// transmitter needs bluetooth pairing, this to allow to notify the user about the fact that pairing is needed
    func transmitterNeedsPairing(bluetoothTransmitter: BluetoothTransmitter)
    
    /// transmitter successfully paired
    func successfullyPaired()
    
    /// transmitter pairing failed
    func pairingFailed()
    
    /// to pass some text error message, delegate can decide to show to user, log, ...
    func error(message: String)

    /// peripheral used as heartbeat, this is the heartbeat
    func heartBeat()

    func didUpdateSignalStrength(bluetoothTransmitter: BluetoothTransmitter)

    /// A Bluetooth transmitter received a valid battery percentage that can be presented by the UI.
    ///
    /// This is primarily used by generic heartbeat hardware such as EmaLink and OrangeLink. Those
    /// devices may expose the standard BLE Battery Service, but battery reporting must remain
    /// optional because most heartbeat devices do not provide it.
    func didUpdateBatteryLevel(_ batteryLevel: Int, bluetoothTransmitter: BluetoothTransmitter)
    
}

extension BluetoothTransmitterDelegate {
    func didDiscoverBluetoothPeripheral(
        _: BluetoothPeripheralScanResult,
        bluetoothTransmitter _: BluetoothTransmitter
    ) {}

    func didRestartDiscovery(bluetoothTransmitter _: BluetoothTransmitter) {}

    func didUpdateSignalStrength(bluetoothTransmitter _: BluetoothTransmitter) {}

    /// Keep battery reporting optional so transmitters without EmaLink/OrangeLink-style battery
    /// support do not need special handling and retain their existing behaviour.
    func didUpdateBatteryLevel(_: Int, bluetoothTransmitter _: BluetoothTransmitter) {}
}
