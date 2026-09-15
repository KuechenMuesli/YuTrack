import Foundation
import SwiftData

// Geloescht wird auf dem Zettel nicht mehr endgueltig, sondern in "Zuletzt gelöscht" -- dort
// liegen geloeschte und beim Einkaufen abgehakte Artikel nebeneinander, 30 Tage lang, und lassen
// sich zurueckholen oder endgueltig entfernen. Eine Rueckfrage vor dem Wischen braucht es damit
// nicht mehr: nichts, was wegwischt, ist verloren.
//
// Der Abgleich sieht einen Artikel mit `deletedAt` als nicht mehr vorhanden und setzt auf dem
// Server den Grabstein; kommt er zurueck, faellt der Grabstein beim naechsten Senden wieder.
nonisolated enum ShoppingRecentlyDeleted {
    static let retention: TimeInterval = 30 * 24 * 60 * 60

    static func expiryDate(for deletedAt: Date) -> Date {
        deletedAt.addingTimeInterval(retention)
    }

    static func isExpired(deletedAt: Date, now: Date = Date()) -> Bool {
        expiryDate(for: deletedAt) <= now
    }

    @MainActor
    static func moveToTrash(_ item: ShoppingListItem, now: Date = Date()) {
        item.deletedAt = now
    }

    // Zurueck auf den Zettel heisst auch: wieder offen. Ein abgehakter Artikel, der zurueckkommt,
    // soll gekauft werden, nicht als erledigt unten stehen.
    @MainActor
    static func restore(_ item: ShoppingListItem) {
        item.deletedAt = nil
        item.isCompleted = false
    }

    @MainActor
    @discardableResult
    static func purgeExpired(in context: ModelContext, now: Date = Date()) -> Int {
        let items = (try? context.fetch(FetchDescriptor<ShoppingListItem>(
            predicate: #Predicate { $0.deletedAt != nil }
        ))) ?? []
        let expired = items.filter { item in
            guard let deletedAt = item.deletedAt else { return false }
            return isExpired(deletedAt: deletedAt, now: now)
        }
        for item in expired {
            context.delete(item)
        }
        if !expired.isEmpty {
            try? context.save()
        }
        return expired.count
    }
}
