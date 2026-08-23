import Foundation
import SwiftData

enum ShoppingDataMigrations {
    private static let currentVersion = 1
    private static let versionKey = "shoppingDataMigrationVersion"

    @MainActor
    static func runIfNeeded(in context: ModelContext) {
        let installedVersion = UserDefaults.standard.integer(forKey: versionKey)
        guard installedVersion < currentVersion else { return }

        if installedVersion < 1 {
            normalizeShoppingUnits(in: context)
        }

        UserDefaults.standard.set(currentVersion, forKey: versionKey)
    }

    @MainActor
    private static func normalizeShoppingUnits(in context: ModelContext) {
        guard let items = try? context.fetch(FetchDescriptor<ShoppingListItem>()) else { return }

        var didChange = false
        for item in items {
            let canonicalUnit = ShoppingUnit.canonical(item.unit)
            guard canonicalUnit != item.unit else { continue }
            item.unit = canonicalUnit
            didChange = true
        }

        if didChange {
            try? context.save()
        }
    }
}
