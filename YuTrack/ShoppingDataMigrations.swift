import Foundation
import SwiftData

enum ShoppingDataMigrations {
    private static let currentVersion = 4
    private static let versionKey = "shoppingDataMigrationVersion"

    @MainActor
    static func runIfNeeded(in context: ModelContext) {
        let installedVersion = UserDefaults.standard.integer(forKey: versionKey)

        // Laeuft bei jedem Start und nicht in einem einmaligen Zweig: sobald ein zweites
        // Geraet dazukommt, kann der Abgleich jederzeit neue Doppel anlegen.
        deduplicateShoppingListsAndItems(in: context)

        guard installedVersion < currentVersion else { return }

        if installedVersion < 1 {
            normalizeShoppingUnits(in: context)
        }

        if installedVersion < 2 {
            removeDuplicateSingletons(in: context)
        }

        if installedVersion < 3 {
            clearStaleShareState(in: context)
        }

        if installedVersion < 4 {
            migrateSingleReminderToList(in: context)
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
    private static func migrateSingleReminderToList(in context: ModelContext) {
        guard let recurringTransactions = try? context.fetch(FetchDescriptor<RecurringTransaction>()) else {
            return
        }

        var didChange = false
        for recurringTransaction in recurringTransactions {
            guard let minutes = recurringTransaction.reminderLeadTimeMinutes else { continue }
            if recurringTransaction.reminderLeadTimes.isEmpty,
               let leadTime = RecurringTransactionReminderLeadTime(minutes: minutes) {
                recurringTransaction.reminderLeadTimes = [leadTime]
            }
            recurringTransaction.reminderLeadTimeMinutes = nil
            didChange = true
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

    // Freigaben aus der Zeit vor dem eigenen Sharing-Container zeigen auf Zonen, die es dort
    // nie gab. Die Listen und ihre Artikel bleiben unangetastet, nur der Freigabe-Zustand
    // faellt weg -- geteilt wird danach neu.
    @MainActor
    static func clearStaleShareState(in context: ModelContext) {
        let lists = (try? context.fetch(FetchDescriptor<ShoppingList>())) ?? []
        var didChange = false
        for list in lists where list.shareZoneName != nil {
            list.clearShareState()
            didChange = true
        }
        if didChange {
            try? context.save()
        }
    }

    // Ein zurueckgesetzter CloudKit-Spiegel importiert alles erneut und legt dabei zweite
    // Objekte mit derselben id an -- ohne @Attribute(.unique) faellt das niemandem auf.
    // Aufgeraeumt wird ausschliesslich nach id: zwei Artikel gleichen Namens sind ein
    // voellig normaler Einkaufszettel ("2x Brot") und duerfen nicht verschwinden.
    @MainActor
    static func deduplicateShoppingListsAndItems(in context: ModelContext) {
        var didChange = false

        let lists = (try? context.fetch(FetchDescriptor<ShoppingList>(sortBy: [SortDescriptor(\.createdAt)]))) ?? []
        var primaryListsByID: [UUID: ShoppingList] = [:]

        for list in lists {
            guard let primary = primaryListsByID[list.id] else {
                primaryListsByID[list.id] = list
                continue
            }
            for item in list.items {
                item.list = primary
            }
            if primary.shareZoneName == nil, let zone = list.shareZoneName {
                primary.shareZoneName = zone
                primary.shareZoneOwnerName = list.shareZoneOwnerName
                primary.isShareOwner = list.isShareOwner
                primary.sharePermissionRaw = list.sharePermissionRaw
            }
            context.delete(list)
            didChange = true
        }

        let allItems = (try? context.fetch(FetchDescriptor<ShoppingListItem>(sortBy: [SortDescriptor(\.createdAt)]))) ?? []
        var seenItemIDs = Set<UUID>()

        for item in allItems where !seenItemIDs.insert(item.id).inserted {
            context.delete(item)
            didChange = true
        }

        if didChange {
            try? context.save()
        }
    }
}
