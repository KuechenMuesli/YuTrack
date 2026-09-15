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

    // Was in einer Gruppe auf einen wartet: Markierungen, die man noch nicht angetippt hat, und
    // daneben neue Buchungen anderer. Eine Buchung zaehlt nur einmal -- als Markierung, wenn sie
    // eine ist; sonst als neu.
    struct GroupActivity: Equatable {
        var mentions = 0
        var otherNew = 0

        var total: Int { mentions + otherNew }
        var isEmpty: Bool { total == 0 }
    }

    private(set) var shoppingItems = 0
    private(set) var financeGroupTransactions = 0
    private(set) var financeGroupActivity: [UUID: GroupActivity] = [:]

    func refresh(in modelContext: ModelContext) {
        refreshShopping(in: modelContext)
        refreshFinanceGroups(in: modelContext)
    }

    func refreshShopping(in modelContext: ModelContext) {
        let currentUserID = ShoppingMemberDirectory.shared.currentUserID?.uuidString
        let lists = (try? modelContext.fetch(FetchDescriptor<ShoppingList>())) ?? []
        let items = ((try? modelContext.fetch(FetchDescriptor<ShoppingListItem>())) ?? []).filter { $0.deletedAt == nil }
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
        let me = FinanceGroupDirectory.shared.currentUserID ?? AccountScope.lastUserID
        let groups = (try? modelContext.fetch(FetchDescriptor<FinanceGroup>())) ?? []
        let transactions = (try? modelContext.fetch(FetchDescriptor<FinanceGroupTransaction>())) ?? []
        let byGroup = Dictionary(grouping: transactions, by: \.groupID)
        let acknowledged = FinanceMentionAcknowledgements.acknowledged()

        var activity: [UUID: GroupActivity] = [:]
        for group in groups {
            FinanceGroupUnreadStore.seedIfNeeded(groupID: group.id)
            let since = FinanceGroupUnreadStore.lastSeen(groupID: group.id)
            var entry = GroupActivity()
            for transaction in byGroup[group.id] ?? [] {
                if transaction.mentions(me), !acknowledged.contains(transaction.id) {
                    entry.mentions += 1
                } else if FinanceGroupUnread.isUnread(createdAt: transaction.createdAt, createdBy: transaction.createdBy, since: since, currentUserID: me) {
                    entry.otherNew += 1
                }
            }
            if !entry.isEmpty { activity[group.id] = entry }
        }
        if financeGroupActivity != activity {
            financeGroupActivity = activity
        }
        let total = activity.values.reduce(0) { $0 + $1.total }
        if financeGroupTransactions != total {
            financeGroupTransactions = total
        }
    }

    func activity(forGroup groupID: UUID) -> GroupActivity {
        financeGroupActivity[groupID] ?? GroupActivity()
    }

    var financeGroupActivityTotal: GroupActivity {
        financeGroupActivity.values.reduce(GroupActivity()) {
            GroupActivity(mentions: $0.mentions + $1.mentions, otherNew: $0.otherNew + $1.otherNew)
        }
    }

    // Ein Punkt am Reiter, keine Zahl: die Zahl steht drinnen an der Liste oder Gruppe. Ein
    // leerer Text laesst das System einen kleinen Kreis zeichnen; `nil` nimmt ihn weg.
    static func dot(_ count: Int) -> Text? {
        count > 0 ? Text(verbatim: "") : nil
    }
}
