import Foundation
import SwiftData

@Model
class TransactionCategory {
    var id: UUID = UUID()
    var name: String = ""
    var emoji: String = ""
    var sortOrder: Int = 0
    // Vorgaenger von `FinanceBudget`: ein Monatsbetrag direkt an der Kategorie. Bleibt als Quelle
    // der Migration (ShoppingDataMigrations, Schritt 5) stehen und wird sonst nirgends gelesen --
    // ein Budget haengt jetzt an 1..n Kategorien und kann mehrere Zeitraeume haben.
    var monthlyBudget: Double = 0
    
    init(name: String, emoji: String, sortOrder: Int = 0, monthlyBudget: Double = 0) {
        self.name = name
        self.emoji = emoji
        self.sortOrder = sortOrder
        self.monthlyBudget = monthlyBudget
    }
}
