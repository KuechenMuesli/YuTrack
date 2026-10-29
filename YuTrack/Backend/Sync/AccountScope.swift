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
        ShoppingMemberDirectory.shared.reset()

        print("[YuTrack] Kontowechsel: lokale Daten von \(previous.uuidString) geleert")
        return true
    }

    // **Wer lokal leert, muss den geeinigten Stand mitleeren.** Sonst heisst "hier weg, aber im
    // geeinigten Stand vorhanden" beim naechsten Abgleich: der Nutzer hat geloescht -- und der
    // Server bekommt Grabsteine fuer den gesamten Bestand. Genau so ist es einmal passiert.
    static func clearSyncedData(in modelContext: ModelContext) {
        forgetAgreedState()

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
        delete(FinanceSavingsPotTransfer.self, in: modelContext)
        delete(FinanceSavingsPot.self, in: modelContext)
        delete(FinanceInvestmentEntry.self, in: modelContext)
        delete(FinanceInvestment.self, in: modelContext)
        delete(FinanceRecurringPlan.self, in: modelContext)
        delete(FinanceAccountState.self, in: modelContext)
        delete(FinanceGroupCategoryRule.self, in: modelContext)
        delete(FinanceGroupAttachment.self, in: modelContext)
        delete(FinanceGroupCategory.self, in: modelContext)
        delete(FinanceGroupShare.self, in: modelContext)
        delete(FinanceGroupTransaction.self, in: modelContext)
        delete(FinanceGroup.self, in: modelContext)

        delete(FoodLog.self, in: modelContext)
        delete(FoodLogDayStatus.self, in: modelContext)
        delete(DailyCalorieTargetLog.self, in: modelContext)
        delete(WeightLog.self, in: modelContext)
        delete(CustomFoodRecipe.self, in: modelContext)
        delete(FoodIconRule.self, in: modelContext)
        delete(FoodServingRule.self, in: modelContext)

        try? modelContext.save()
    }

    // Nach dem Loeschen des Kontos bleibt nichts: der Server hat den Bestand nicht mehr, und was
    // hier liegt, gehoert einem Konto, das es nicht mehr gibt.
    static func clearAfterAccountDeletion(in modelContext: ModelContext) {
        clearSyncedData(in: modelContext)
        clearProfile(in: modelContext)
        ShoppingMemberDirectory.shared.reset()
        UserDefaults.standard.removeObject(forKey: lastUserKey)
        try? modelContext.save()
    }

    // Name, Bild und Farbe gehoeren zur Person. Der Rest der Einstellungen bleibt stehen.
    private static func clearProfile(in modelContext: ModelContext) {
        var descriptor = FetchDescriptor<UserSettings>(predicate: #Predicate { $0.id == "singleton" })
        descriptor.fetchLimit = 1
        guard let settings = (try? modelContext.fetch(descriptor))?.first else { return }

        settings.shareDisplayName = nil
        settings.shareAvatarPhotoData = nil
        settings.shareAvatarSourcePhotoData = nil
        settings.shareAvatarPhotoFingerprint = nil
        settings.shareAvatarColorSlot = nil
    }

    // Alle Konten, nicht nur das aktuelle: der Bestand ist weg, also ist mit niemandem mehr
    // etwas vereinbart.
    static func forgetAgreedState() {
        let defaults = UserDefaults.standard
        for key in defaults.dictionaryRepresentation().keys
        where key.hasPrefix("shoppingSyncState-")
            || key.hasPrefix("financeSyncState-")
            || key.hasPrefix("financeGroupSyncState-")
            || key.hasPrefix("nutritionSyncState-") {
            defaults.removeObject(forKey: key)
        }
    }

    private static func delete<T: PersistentModel>(_ type: T.Type, in modelContext: ModelContext) {
        for object in (try? modelContext.fetch(FetchDescriptor<T>())) ?? [] {
            modelContext.delete(object)
        }
    }
}
