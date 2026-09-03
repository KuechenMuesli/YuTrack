import Foundation
import SwiftData

enum ShoppingDataMigrations {
    private static let currentVersion = 2
    private static let versionKey = "shoppingDataMigrationVersion"

    @MainActor
    static func runIfNeeded(in context: ModelContext) {
        let installedVersion = UserDefaults.standard.integer(forKey: versionKey)
        guard installedVersion < currentVersion else { return }

        if installedVersion < 1 {
            normalizeShoppingUnits(in: context)
        }

        if installedVersion < 2 {
            removeDuplicateSingletons(in: context)
        }

        UserDefaults.standard.set(currentVersion, forKey: versionKey)
    }

    // Fuer iCloud mussten die beiden @Attribute(.unique) weichen -- CloudKit kennt sie nicht.
    // Eindeutigkeit erzwingt jetzt der Code, nach demselben Muster wie
    // DailyCalorieTargetLog.upsert: aeltesten Treffer behalten, alle weiteren loeschen.
    // Der Schritt muss idempotent bleiben; er laeuft auch nach jedem Geraet, das dazukommt.
    @MainActor
    static func removeDuplicateSingletons(in context: ModelContext) {
        var didChange = false

        if let settings = try? context.fetch(
            FetchDescriptor<UserSettings>(sortBy: [SortDescriptor(\.id)])
        ), settings.count > 1 {
            for extra in settings.dropFirst() {
                context.delete(extra)
            }
            didChange = true
        }

        if let categories = try? context.fetch(
            FetchDescriptor<TransactionCategory>(sortBy: [SortDescriptor(\.sortOrder)])
        ) {
            var seen = Set<UUID>()
            for category in categories where !seen.insert(category.id).inserted {
                context.delete(category)
                didChange = true
            }
        }

        if didChange {
            try? context.save()
        }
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
