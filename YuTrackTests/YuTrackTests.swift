import Testing
@testable import YuTrack
import SwiftData
import Foundation

struct YuTrackTests {

    @MainActor
    @Test func dumpDatabase() async throws {
        let container = YuTrackModelContainer.shared
        let context = container.mainContext
        
        let descriptorRules = FetchDescriptor<FoodServingRule>()
        let rules = try context.fetch(descriptorRules)
        print("--- RULES ---")
        for rule in rules {
            print("RULEKEY:\(rule.key) | TITLE:\(rule.title) | UNIT:\(rule.unit) | GRAMEQ:\(rule.gramEquivalent ?? -1)")
        }
        
        let descriptorLogs = FetchDescriptor<FoodLog>()
        let logs = try context.fetch(descriptorLogs)
        print("--- LOGS ---")
        for log in logs {
            print("LOGNAME:\(log.name) | BARCODE:\(log.barcode ?? "") | SERVINGDESC:\(log.servingDescription ?? "") | CALORIES:\(log.calories)")
        }
        print("--- END ---")
    }

}
