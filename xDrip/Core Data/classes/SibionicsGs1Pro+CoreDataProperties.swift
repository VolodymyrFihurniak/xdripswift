import Foundation
import CoreData

extension SibionicsGs1Pro {

    @nonobjc public class func fetchRequest() -> NSFetchRequest<SibionicsGs1Pro> {
        NSFetchRequest<SibionicsGs1Pro>(entityName: "SibionicsGs1Pro")
    }

    @NSManaged public var blePeripheral: BLEPeripheral
}
