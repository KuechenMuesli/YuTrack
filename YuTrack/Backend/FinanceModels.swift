import Foundation

// Die Uebertragungsform der Finanzdaten. Wie beim Einkauf eigene Typen und nicht die
// `@Model`-Klassen: die Modelle folgen dem, was die Oberflaeche braucht, das Schema dem, was
// uebertragen wird.
nonisolated struct RemoteTransaction: Codable, Equatable, Sendable, Identifiable {
    var id: UUID
    var ownerID: UUID
    var title: String
    var amount: Double
    var date: Date
    var category: String
    var notes: String
    // So, wie sie lokal liegen: zerlegt wird nur einmal, in `FinanceTagList`.
    var tagsRaw: String
    var recurrenceID: UUID?
    var groupShareID: UUID? = nil
    var updatedAt: Date
    var deletedAt: Date?

    var isDeleted: Bool { deletedAt != nil }
}

nonisolated struct RemoteTransactionCategory: Codable, Equatable, Sendable, Identifiable {
    var id: UUID
    var ownerID: UUID
    var name: String
    var emoji: String
    var sortOrder: Int
    var monthlyBudget: Double
    var updatedAt: Date
    var deletedAt: Date?

    var isDeleted: Bool { deletedAt != nil }
}

nonisolated struct RemoteRecurringTransaction: Codable, Equatable, Sendable, Identifiable {
    var id: UUID
    var ownerID: UUID
    var title: String
    var amount: Double
    var category: String
    var startDate: Date
    var intervalValue: Int
    var intervalUnit: String
    var isActive: Bool
    // Die Erinnerungen liegen schon lokal als Zeichenkette im Modell -- sie hier zu zerlegen
    // hiesse, dieselbe Kodierung an zwei Stellen zu pflegen.
    var reminderLeadTimes: String
    // Wie bei den Erinnerungen: die Schlagworte reisen so, wie sie lokal liegen.
    var tags: String
    var createdAt: Date
    var updatedAt: Date
    var deletedAt: Date?

    var isDeleted: Bool { deletedAt != nil }
}

nonisolated struct RemoteFinanceBudget: Codable, Equatable, Sendable, Identifiable {
    var id: UUID
    var ownerID: UUID
    var name: String
    var sortOrder: Int
    var categoryNames: String
    var titleFilters: String
    var tagFilters: String
    var limits: String
    var selectedPeriod: String
    var createdAt: Date
    var updatedAt: Date
    var deletedAt: Date?

    var isDeleted: Bool { deletedAt != nil }
}

nonisolated struct RemoteTransactionAttachment: Codable, Equatable, Sendable, Identifiable {
    var id: UUID
    var ownerID: UUID
    var transactionID: UUID
    var fileName: String
    var typeIdentifier: String
    var storagePath: String?
    // Gesetzt, wenn der Beleg an einer wiederkehrenden Buchung haengt und damit an jeder ihrer
    // Instanzen. Alle Kopien tragen denselben Wert.
    var sharedID: UUID?
    var createdAt: Date
    var updatedAt: Date
    var deletedAt: Date?

    var isDeleted: Bool { deletedAt != nil }
}
