import Foundation
import SwiftData

@Model
class ReceiptMerchantRule {
    var id: UUID = UUID()
    var normalizedMerchant: String = ""
    var displayName: String = ""
    var categoryName: String = ""
    var usageCount: Int = 0
    var updatedAt: Date = Date()

    init(
        normalizedMerchant: String = "",
        displayName: String = "",
        categoryName: String = "",
        usageCount: Int = 0,
        updatedAt: Date = Date()
    ) {
        self.normalizedMerchant = normalizedMerchant
        self.displayName = displayName
        self.categoryName = categoryName
        self.usageCount = usageCount
        self.updatedAt = updatedAt
    }
}

nonisolated struct ReceiptKnownMerchant: Sendable {
    let normalizedName: String
    let displayName: String
    let categoryName: String
}

nonisolated enum ReceiptMerchantBuilder {
    static func build(rules: [ReceiptMerchantRule]) -> [ReceiptKnownMerchant] {
        var seen = Set<String>()
        var known: [ReceiptKnownMerchant] = []

        for rule in rules.sorted(by: { $0.usageCount > $1.usageCount }) {
            let key = ReceiptParser.merchantKey(rule.displayName.isEmpty ? rule.normalizedMerchant : rule.displayName)
            guard !key.isEmpty, seen.insert(key).inserted else { continue }
            known.append(
                ReceiptKnownMerchant(
                    normalizedName: key,
                    displayName: rule.displayName.isEmpty ? rule.normalizedMerchant : rule.displayName,
                    categoryName: rule.categoryName
                )
            )
        }

        return known
    }
}
