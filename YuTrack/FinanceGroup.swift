import Foundation
import SwiftData

// Finanzen teilen: eine Gruppe, in der mehrere Leute Ausgaben untereinander aufteilen. Die
// Gruppe hat eine **Kasse** -- das gemeinsame Saldo: Einzahlungen fuellen sie, Ausgaben koennen
// ganz oder teilweise daraus bezahlt werden. Was nicht aus der Kasse kommt, tragen Mitglieder als
// Anteile; was niemand traegt, ist offen.
//
// Keine Beziehungen zwischen den drei Modellen, nur Kennungen: der Abgleich reicht sie einzeln
// durch, und wer eine Beziehung braucht, filtert -- dasselbe Muster wie bei den Budgets.
@Model
final class FinanceGroup {
    var id: UUID = UUID()
    var name: String = ""
    var emoji: String = ""
    var ownerID: UUID?
    var createdAt: Date = Date()

    init(name: String, emoji: String = "", ownerID: UUID? = nil, createdAt: Date = Date()) {
        self.name = name
        self.emoji = emoji
        self.ownerID = ownerID
        self.createdAt = createdAt
    }
}

// Ausgabe oder Einnahme -- dieselben zwei Arten wie in den eigenen Finanzen. Eine Einnahme
// kommt in die Kasse; traegt ein Mitglied dafuer einen Anteil, hat es eingezahlt.
nonisolated enum FinanceGroupTransactionKind: String, Codable, Sendable {
    case expense
    case income
}

// `amount` ist immer der positive Betrag; die Art sagt, wohin das Geld floss. Bei einer Ausgabe
// ist `potAmount` der Teil aus der Kasse, bei einer Einnahme geht alles hinein.
@Model
final class FinanceGroupTransaction {
    var id: UUID = UUID()
    var groupID: UUID = UUID()
    var createdBy: UUID?
    var kindRaw: String = FinanceGroupTransactionKind.expense.rawValue
    var title: String = ""
    var amount: Double = 0
    var potAmount: Double = 0
    var date: Date = Date()
    var category: String = ""
    var notes: String = ""
    var createdAt: Date = Date()

    init(
        groupID: UUID,
        kind: FinanceGroupTransactionKind,
        title: String,
        amount: Double,
        potAmount: Double,
        date: Date,
        category: String = "",
        notes: String = "",
        createdBy: UUID? = nil,
        createdAt: Date = Date()
    ) {
        self.groupID = groupID
        self.kindRaw = kind.rawValue
        self.title = title
        self.amount = amount
        self.potAmount = potAmount
        self.date = date
        self.category = category
        self.notes = notes
        self.createdBy = createdBy
        self.createdAt = createdAt
    }

    var kind: FinanceGroupTransactionKind {
        get { FinanceGroupTransactionKind(rawValue: kindRaw) ?? .expense }
        set { kindRaw = newValue.rawValue }
    }
}

// Was ein Mitglied von einer Ausgabe traegt. Eigene Zeilen statt Text an der Buchung, weil
// mehrere Leute gleichzeitig daran schreiben.
@Model
final class FinanceGroupShare {
    var id: UUID = UUID()
    var transactionID: UUID = UUID()
    var groupID: UUID = UUID()
    var userID: UUID = UUID()
    var amount: Double = 0
    var createdBy: UUID?
    var createdAt: Date = Date()

    init(
        transactionID: UUID,
        groupID: UUID,
        userID: UUID,
        amount: Double,
        createdBy: UUID? = nil,
        createdAt: Date = Date()
    ) {
        self.transactionID = transactionID
        self.groupID = groupID
        self.userID = userID
        self.amount = amount
        self.createdBy = createdBy
        self.createdAt = createdAt
    }
}

// Wie eine Kategorie der Gruppe in den **eigenen** Finanzen heisst. Je Person -- der Ersteller
// waehlt aus seinen Kategorien, und die muss es bei den anderen nicht geben.
@Model
final class FinanceGroupCategoryRule {
    var id: UUID = UUID()
    var groupID: UUID = UUID()
    var groupCategory: String = ""
    var ownCategory: String = ""
    // Von selbst entstanden (Namensvergleich oder Modell) -- die Gruppe zeigt solche zum Pruefen.
    var isAutomatic: Bool = false

    init(groupID: UUID, groupCategory: String, ownCategory: String, isAutomatic: Bool = false) {
        self.groupID = groupID
        self.groupCategory = groupCategory
        self.ownCategory = ownCategory
        self.isAutomatic = isAutomatic
    }
}
