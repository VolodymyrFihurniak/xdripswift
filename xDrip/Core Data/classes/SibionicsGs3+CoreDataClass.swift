import Foundation
import CoreData

/// Sibionics GS3 China sensor. Everything the driver learns about the sensor is kept per address in
/// `SibionicsGs3DeviceState` (UserDefaults), so the entity only links to its BLEPeripheral.
public class SibionicsGs3: NSManagedObject {

    init(address: String, name: String, alias: String?, nsManagedObjectContext: NSManagedObjectContext) {
        let entity = NSEntityDescription.entity(forEntityName: "SibionicsGs3", in: nsManagedObjectContext)!
        super.init(entity: entity, insertInto: nsManagedObjectContext)

        blePeripheral = BLEPeripheral(
            address: address,
            name: name,
            alias: alias,
            bluetoothPeripheralType: .sibionicsGs3ChinaType,
            nsManagedObjectContext: nsManagedObjectContext
        )
    }

    private override init(entity: NSEntityDescription, insertInto context: NSManagedObjectContext?) {
        super.init(entity: entity, insertInto: context)
    }
}
