import Foundation
import CoreData

extension SibionicsGs3 {

    @nonobjc public class func fetchRequest() -> NSFetchRequest<SibionicsGs3> {
        NSFetchRequest<SibionicsGs3>(entityName: "SibionicsGs3")
    }

    @NSManaged public var blePeripheral: BLEPeripheral
}
