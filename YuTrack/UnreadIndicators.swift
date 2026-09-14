import Foundation
import Observation
import SwiftData
import SwiftUI

// Dieselbe Frage wie bei den Einkaufslisten, fuer die Gruppenbuchungen: was hat jemand anderes
// angelegt, seit ich zuletzt in der Gruppe war? Der Stand gehoert zum Geraet, und die Regel ist
// dieselbe (`ShoppingUnread.isUnread`) -- eine Buchung ist nie "abgehakt".
nonisolated enum FinanceGroupUnreadStore {
    private static func key(for groupID: UUID) -> String {
        "financeGroupLastSeen-\(groupID.uuidString)"
    }

    static func lastSeen(groupID: UUID, defaults: UserDefaults = .standard) -> Date? {
        let stored = defaults.double(forKey: key(for: groupID))
        return stored > 0 ? Date(timeIntervalSince1970: stored) : nil
    }

    static func markSeen(groupID: UUID, at date: Date = Date(), defaults: UserDefaults = .standard) {
        defaults.set(date.timeIntervalSince1970, forKey: key(for: groupID))
    }

    static func seedIfNeeded(groupID: UUID, at date: Date = Date(), defaults: UserDefaults = .standard) {
        guard lastSeen(groupID: groupID, defaults: defaults) == nil else { return }
        markSeen(groupID: groupID, at: date, defaults: defaults)
    }

    static func forget(groupID: UUID, defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: key(for: groupID))
    }
}

nonisolated enum FinanceGroupUnread {
    static func entry(createdAt: Date, createdBy: UUID?) -> ShoppingUnread.Entry {
        ShoppingUnread.Entry(createdAt: createdAt, createdBy: createdBy?.uuidString, isCompleted: false)
    }

    static func isUnread(createdAt: Date, createdBy: UUID?, since: Date?, currentUserID: UUID?) -> Bool {
        ShoppingUnread.isUnread(entry(createdAt: createdAt, createdBy: createdBy), since: since, currentUserID: currentUserID?.uuidString)
    }
}

// Die Zahlen fuer die Punkte an den Reitern: ob irgendwo etwas Ungelesenes liegt. Einmal
// gerechnet und gehalten, nicht in jedem Body -- und nur dann neu, wenn ein Abgleich etwas
// angewendet oder jemand etwas gesehen hat.
@MainActor
@Observable
final class UnreadIndicators {
    static let shared = UnreadIndicators()

    private(set) var shoppingItems = 0
    private(set) var financeGroupTransactions = 0
    private(set) var financeGroupCounts: [UUID: Int] = [:]

    func refresh(in modelContext: ModelContext) {
        refreshShopping(in: modelContext)
        refreshFinanceGroups(in: modelContext)
    }

    func refreshShopping(in modelContext: ModelContext) {
        let currentUserID = ShoppingMemberDirectory.shared.currentUserID?.uuidString
        let lists = (try? modelContext.fetch(FetchDescriptor<ShoppingList>())) ?? []
        let items = (try? modelContext.fetch(FetchDescriptor<ShoppingListItem>())) ?? []
        let itemsByList = Dictionary(grouping: items) { $0.list?.id }

        var total = 0
        for list in lists {
            ShoppingUnreadStore.seedIfNeeded(listID: list.id)
            let entries = (itemsByList[list.id] ?? []).map {
                ShoppingUnread.Entry(createdAt: $0.createdAt, createdBy: $0.addedByUserRecordName, isCompleted: $0.isCompleted)
            }
            total += ShoppingUnread.count(entries, since: ShoppingUnreadStore.lastSeen(listID: list.id), currentUserID: currentUserID)
        }
        if shoppingItems != total {
            shoppingItems = total
        }
    }

    func refreshFinanceGroups(in modelContext: ModelContext) {
        let currentUserID = (FinanceGroupDirectory.shared.currentUserID ?? AccountScope.lastUserID)?.uuidString
        let groups = (try? modelContext.fetch(FetchDescriptor<FinanceGroup>())) ?? []
        let transactions = (try? modelContext.fetch(FetchDescriptor<FinanceGroupTransaction>())) ?? []
        let byGroup = Dictionary(grouping: transactions, by: \.groupID)

        var counts: [UUID: Int] = [:]
        for group in groups {
            FinanceGroupUnreadStore.seedIfNeeded(groupID: group.id)
            let entries = (byGroup[group.id] ?? []).map {
                FinanceGroupUnread.entry(createdAt: $0.createdAt, createdBy: $0.createdBy)
            }
            let count = ShoppingUnread.count(entries, since: FinanceGroupUnreadStore.lastSeen(groupID: group.id), currentUserID: currentUserID)
            if count > 0 { counts[group.id] = count }
        }
        if financeGroupCounts != counts {
            financeGroupCounts = counts
        }
        let total = counts.values.reduce(0, +)
        if financeGroupTransactions != total {
            financeGroupTransactions = total
        }
    }

    func count(forGroup groupID: UUID) -> Int {
        financeGroupCounts[groupID] ?? 0
    }

    // Ein Punkt am Reiter, keine Zahl: die Zahl steht drinnen an der Liste oder Gruppe. Ein
    // leerer Text laesst das System einen kleinen Kreis zeichnen; `nil` nimmt ihn weg.
    static func dot(_ count: Int) -> Text? {
        count > 0 ? Text(verbatim: "") : nil
    }
}
