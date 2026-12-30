import Foundation
import CoreData

/// Sibionics GS1 Pro sensor. Everything the driver learns about the sensor is kept per address in
/// `SibionicsGs1ProDeviceState` (UserDefaults), so the entity only links to its BLEPeripheral.
public class SibionicsGs1Pro: NSManagedObject {

    init(address: String, name: String, alias: String?, nsManagedObjectContext: NSManagedObjectContext) {
        let entity = NSEntityDescription.entity(forEntityName: "SibionicsGs1Pro", in: nsManagedObjectContext)!
        super.init(entity: entity, insertInto: nsManagedObjectContext)

        blePeripheral = BLEPeripheral(
            address: address,
            name: name,
            alias: alias,
            bluetoothPeripheralType: .sibionicsGs1ProType,
            nsManagedObjectContext: nsManagedObjectContext
        )
    }

    private override init(entity: NSEntityDescription, insertInto context: NSManagedObjectContext?) {
        super.init(entity: entity, insertInto: context)
    }
}
