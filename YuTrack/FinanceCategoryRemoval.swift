import Foundation
import SwiftData

// Eine Finanzkategorie ist an vier Stellen nur ueber ihren **Namen** verknuepft: Buchungen,
// wiederkehrende Buchungen, gelernte Haendlerregeln und Budgets. Wird sie geloescht, ohne diese
// Stellen mitzuziehen, zeigen die Buchungen weiter einen Namen, den es nicht mehr gibt -- ohne
// Emoji, ohne Farbe und ohne dass ein Filter sie je wieder findet.
nonisolated enum FinanceCategoryRemoval {
    // Wohin die Buchungen wandern: bevorzugt "Sonstiges", sonst die erste verbleibende Kategorie.
    // `nil` heisst, dass es keine Kategorie mehr gaebe -- dann darf nicht geloescht werden.
    static func replacementName(for deletedName: String, in allNames: [String]) -> String? {
        let remaining = allNames.filter { $0 != deletedName }
        guard !remaining.isEmpty else { return nil }
        return remaining.first { $0 == fallbackName } ?? remaining.first
    }

    static let fallbackName = "Sonstiges"
}

extension FinanceCategoryRemoval {
    struct Impact: Equatable, Sendable {
        let transactionCount: Int
        let recurringCount: Int
        let budgetCount: Int

        var isEmpty: Bool { transactionCount == 0 && recurringCount == 0 && budgetCount == 0 }
    }

    @MainActor
    static func impact(of category: TransactionCategory, in context: ModelContext) -> Impact {
        let name = category.name
        let transactions = (try? context.fetch(FetchDescriptor<Transaction>())) ?? []
        let recurring = (try? context.fetch(FetchDescriptor<RecurringTransaction>())) ?? []
        let budgets = (try? context.fetch(FetchDescriptor<FinanceBudget>())) ?? []

        return Impact(
            transactionCount: transactions.count { $0.category == name },
            recurringCount: recurring.count { $0.category == name },
            budgetCount: budgets.count { $0.categoryNames.contains(name) }
        )
    }

    // Ein Budget verliert nur diese eine Kategorie -- ersetzt wird sie dort **nicht**: Budgets sind
    // eine bewusste Auswahl, und eine stillschweigend hinzugefuegte "Sonstiges" wuerde plotzlich
    // fremde Ausgaben mitzaehlen.
    @MainActor
    static func delete(_ category: TransactionCategory, in context: ModelContext) -> Bool {
        let allNames = ((try? context.fetch(FetchDescriptor<TransactionCategory>())) ?? []).map(\.name)
        guard let replacement = replacementName(for: category.name, in: allNames) else { return false }

        let name = category.name

        for transaction in (try? context.fetch(FetchDescriptor<Transaction>())) ?? []
        where transaction.category == name {
            transaction.category = replacement
        }

        for recurring in (try? context.fetch(FetchDescriptor<RecurringTransaction>())) ?? []
        where recurring.category == name {
            recurring.category = replacement
        }

        for rule in (try? context.fetch(FetchDescriptor<ReceiptMerchantRule>())) ?? []
        where rule.categoryName == name {
            rule.categoryName = replacement
        }

        for budget in (try? context.fetch(FetchDescriptor<FinanceBudget>())) ?? []
        where budget.categoryNames.contains(name) {
            budget.categoryNames = budget.categoryNames.filter { $0 != name }
        }

        context.delete(category)
        try? context.save()
        return true
    }
}
