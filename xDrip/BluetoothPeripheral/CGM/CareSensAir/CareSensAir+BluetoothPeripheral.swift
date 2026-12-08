import Foundation

extension CareSensAir: BluetoothPeripheral {

    func bluetoothPeripheralType() -> BluetoothPeripheralType {
        .careSensAirType
    }
}
