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
    var savingsPotID: UUID? = nil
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
    var savingsPotID: UUID? = nil
    var excludedFromFixedCosts: Bool = false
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

nonisolated struct RemoteFinanceSavingsPot: Codable, Equatable, Sendable, Identifiable {
    var id: UUID
    var ownerID: UUID
    var name: String
    var emoji: String
    var baseAmount: Double
    var sortOrder: Int
    var createdAt: Date
    var updatedAt: Date
    var deletedAt: Date?

    var isDeleted: Bool { deletedAt != nil }
}

nonisolated struct RemoteFinanceSavingsPotTransfer: Codable, Equatable, Sendable, Identifiable {
    var id: UUID
    var ownerID: UUID
    var potID: UUID
    var title: String
    var amount: Double
    var date: Date
    var notes: String
    var planID: UUID?
    var createdAt: Date
    var updatedAt: Date
    var deletedAt: Date?

    var isDeleted: Bool { deletedAt != nil }
}

nonisolated struct RemoteFinanceInvestment: Codable, Equatable, Sendable, Identifiable {
    var id: UUID
    var ownerID: UUID
    var name: String
    var emoji: String
    var initialInvestedAmount: Double
    var sortOrder: Int
    var createdAt: Date
    var updatedAt: Date
    var deletedAt: Date?

    var isDeleted: Bool { deletedAt != nil }
}

nonisolated struct RemoteFinanceInvestmentEntry: Codable, Equatable, Sendable, Identifiable {
    var id: UUID
    var ownerID: UUID
    var investmentID: UUID
    var title: String
    var amount: Double
    var date: Date
    var notes: String
    var planID: UUID?
    var createdAt: Date
    var updatedAt: Date
    var deletedAt: Date?

    var isDeleted: Bool { deletedAt != nil }
}

nonisolated struct RemoteFinanceRecurringPlan: Codable, Equatable, Sendable, Identifiable {
    var id: UUID
    var ownerID: UUID
    var targetKind: String
    var targetID: UUID
    var title: String
    var amount: Double
    var startDate: Date
    var intervalValue: Int
    var intervalUnit: String
    var isActive: Bool
    var excludedFromFixedCosts: Bool
    var createdAt: Date
    var updatedAt: Date
    var deletedAt: Date?

    var isDeleted: Bool { deletedAt != nil }
}

nonisolated struct RemoteFinanceAccountState: Codable, Equatable, Sendable {
    var ownerID: UUID
    var balanceOffset: Double
    var fixedCostsEnabled: Bool
    var fixedCostsHorizonMode: String
    var fixedCostsCutoffDay: Int
    var fixedCostsRollingDays: Int
    var fixedCostsProrateLongIntervals: Bool
    var fixedCostsIncomeSelection: String
    var updatedAt: Date

    var fingerprint: String {
        ShoppingSyncFingerprint.digest([
            String(format: "%.2f", balanceOffset),
            fixedCostsEnabled ? "1" : "0",
            fixedCostsHorizonMode,
            String(fixedCostsCutoffDay),
            String(fixedCostsRollingDays),
            fixedCostsProrateLongIntervals ? "1" : "0",
            fixedCostsIncomeSelection
        ])
    }
}
