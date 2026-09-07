import Foundation

nonisolated struct CategoryBudgetProgress: Identifiable, Equatable {
    let categoryName: String
    let emoji: String
    let budget: Double
    let spent: Double

    var id: String { categoryName }

    var remaining: Double { budget - spent }
    var overspend: Double { max(spent - budget, 0) }
    var isExceeded: Bool { spent > budget }

    // Der Balken laeuft nur bis zum Anschlag; um wie viel darueber, sagt der Text daneben.
    var fraction: Double {
        guard budget > 0 else { return 0 }
        return min(spent / budget, 1)
    }
}

nonisolated enum CategoryBudgetCalculator {
    struct Budget: Equatable {
        let categoryName: String
        let emoji: String
        let monthlyBudget: Double
    }

    struct Expense: Equatable {
        let categoryName: String
        // Vorzeichen wie in `Transaction`: negativ ist eine Ausgabe.
        let amount: Double
        let date: Date
    }

    // Gerechnet wird immer gegen den laufenden Kalendermonat, nicht gegen den Zeitraum, den der
    // Nutzer im Diagramm eingestellt hat: ein Monatsbudget gegen "letzte 365 Tage" gehalten
    // ergaebe eine Zahl, die nichts aussagt.
    //
    // Sortiert wird nach Auslastung absteigend -- was aufgebraucht oder ueberschritten ist, ist
    // das, wonach man schaut. Der Name als zweiter Schluessel haelt die Reihenfolge stabil,
    // damit nicht zwei gleich ausgelastete Kategorien bei jeder Neuberechnung springen.
    static func progress(
        budgets: [Budget],
        expenses: [Expense],
        in month: Date,
        calendar: Calendar = .current
    ) -> [CategoryBudgetProgress] {
        guard let interval = calendar.dateInterval(of: .month, for: month) else { return [] }

        var spentByCategory: [String: Double] = [:]
        for expense in expenses where expense.amount < 0 {
            guard interval.contains(expense.date) else { continue }
            spentByCategory[expense.categoryName, default: 0] -= expense.amount
        }

        return budgets
            .filter { $0.monthlyBudget > 0 }
            .map { budget in
                CategoryBudgetProgress(
                    categoryName: budget.categoryName,
                    emoji: budget.emoji,
                    budget: budget.monthlyBudget,
                    spent: spentByCategory[budget.categoryName] ?? 0
                )
            }
            .sorted { lhs, rhs in
                let lhsShare = lhs.spent / lhs.budget
                let rhsShare = rhs.spent / rhs.budget
                return lhsShare == rhsShare
                    ? lhs.categoryName.localizedStandardCompare(rhs.categoryName) == .orderedAscending
                    : lhsShare > rhsShare
            }
    }
}
