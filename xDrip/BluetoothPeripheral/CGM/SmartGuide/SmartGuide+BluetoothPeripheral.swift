import Foundation

extension SmartGuide: BluetoothPeripheral {

    func bluetoothPeripheralType() -> BluetoothPeripheralType {
        .smartGuideType
    }
}
