import Foundation
import CoreData

extension SmartGuide {

    @nonobjc public class func fetchRequest() -> NSFetchRequest<SmartGuide> {
        NSFetchRequest<SmartGuide>(entityName: "SmartGuide")
    }

    @NSManaged public var blePeripheral: BLEPeripheral
}
