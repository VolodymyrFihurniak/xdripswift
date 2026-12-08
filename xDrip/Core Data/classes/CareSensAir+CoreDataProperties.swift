import Foundation
import CoreData

extension CareSensAir {

    @nonobjc public class func fetchRequest() -> NSFetchRequest<CareSensAir> {
        NSFetchRequest<CareSensAir>(entityName: "CareSensAir")
    }

    @NSManaged public var blePeripheral: BLEPeripheral
}
