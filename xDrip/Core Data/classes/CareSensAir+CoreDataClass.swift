import Foundation
import CoreData

/// CareSens Air (i-SENS) CGM sensor. Everything the driver learns about the sensor is kept per address in
/// `CareSensAirDeviceState` (UserDefaults) and the calibration journal (files, keyed by the transmitter serial),
/// so the entity only links to its BLEPeripheral.
public class CareSensAir: NSManagedObject {

    init(address: String, name: String, alias: String?, nsManagedObjectContext: NSManagedObjectContext) {
        let entity = NSEntityDescription.entity(forEntityName: "CareSensAir", in: nsManagedObjectContext)!
        super.init(entity: entity, insertInto: nsManagedObjectContext)

        blePeripheral = BLEPeripheral(
            address: address,
            name: name,
            alias: alias,
            bluetoothPeripheralType: .careSensAirType,
            nsManagedObjectContext: nsManagedObjectContext
        )
    }

    private override init(entity: NSEntityDescription, insertInto context: NSManagedObjectContext?) {
        super.init(entity: entity, insertInto: context)
    }
}
