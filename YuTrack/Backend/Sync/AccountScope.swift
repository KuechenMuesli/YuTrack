import Foundation
import SwiftData

// Die lokalen Speicher gehoeren zum Konto, nicht zum Geraet. Beim Wechsel muessen sie geleert
// werden -- sonst sieht der naechste Angemeldete die Buchungen, Listen und den Namen des
// vorigen. Das ist kein Schoenheitsfehler, sondern fremde Daten in fremden Haenden.
//
// Geleert wird ausschliesslich, was am Konto haengt und abgeglichen wird. Einstellungen wie
// Theme, Einheiten oder Datumsformat bleiben: sie gehoeren zum Geraet.
@MainActor
enum AccountScope {
    private static let lastUserKey = "lastSignedInUserID"

    static var lastUserID: UUID? {
        UserDefaults.standard.string(forKey: lastUserKey).flatMap(UUID.init(uuidString:))
    }

    // Gibt zurueck, ob geleert wurde -- der Aufrufer weiss dann, dass er alles neu holen muss.
    @discardableResult
    static func adopt(userID: UUID, in modelContext: ModelContext) -> Bool {
        let previous = lastUserID
        guard previous != userID else { return false }

        UserDefaults.standard.set(userID.uuidString, forKey: lastUserKey)

        // Beim allerersten Mal gibt es keinen Vorgaenger: die vorhandenen Daten sind die eigenen,
        // gerade erst umgezogen. Sie zu loeschen waere das Gegenteil von richtig.
        guard let previous else { return false }

        clearSyncedData(in: modelContext)
        clearProfile(in: modelContext)
        ShoppingSyncState().save(for: previous)
        FinanceSyncState().save(for: previous)
        ShoppingMemberDirectory.shared.reset()

        print("[YuTrack] Kontowechsel: lokale Daten von \(previous.uuidString) geleert")
        return true
    }

    static func clearSyncedData(in modelContext: ModelContext) {
        delete(ShoppingListItem.self, in: modelContext)
        delete(ShoppingList.self, in: modelContext)
        delete(ShoppingCategory.self, in: modelContext)
        delete(ShoppingCategoryRule.self, in: modelContext)
        delete(ShoppingLayout.self, in: modelContext)
        delete(ShoppingPurchaseEvent.self, in: modelContext)

        delete(TransactionAttachment.self, in: modelContext)
        delete(Transaction.self, in: modelContext)
        delete(TransactionCategory.self, in: modelContext)
        delete(RecurringTransaction.self, in: modelContext)
        delete(FinanceBudget.self, in: modelContext)

        try? modelContext.save()
    }

    // Name, Bild und Farbe gehoeren zur Person. Der Rest der Einstellungen bleibt stehen.
    private static func clearProfile(in modelContext: ModelContext) {
        var descriptor = FetchDescriptor<UserSettings>(predicate: #Predicate { $0.id == "singleton" })
        descriptor.fetchLimit = 1
        guard let settings = (try? modelContext.fetch(descriptor))?.first else { return }

        settings.shareDisplayName = nil
        settings.shareAvatarPhotoData = nil
        settings.shareAvatarPhotoFingerprint = nil
        settings.shareAvatarColorSlot = nil
    }

    private static func delete<T: PersistentModel>(_ type: T.Type, in modelContext: ModelContext) {
        for object in (try? modelContext.fetch(FetchDescriptor<T>())) ?? [] {
            modelContext.delete(object)
        }
    }
}
