import Foundation

nonisolated struct FinanceTitleSuggestion {
    let title: String
    let amount: Double
    let category: String
}

nonisolated enum FinanceSuggestionBuilder {
    static func build(transactions: [Transaction]) -> [FinanceTitleSuggestion] {
        var grouped: [String: (title: String, amount: Double, category: String, date: Date, count: Int)] = [:]

        for transaction in transactions {
            let title = transaction.title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty else { continue }

            let key = SuggestionMatcher.normalized(title)
            guard !key.isEmpty else { continue }

            guard var existing = grouped[key] else {
                grouped[key] = (title, transaction.amount, transaction.category, transaction.date, 1)
                continue
            }

            existing.count += 1
            if transaction.date > existing.date {
                existing.title = title
                existing.amount = transaction.amount
                existing.category = transaction.category
                existing.date = transaction.date
            }
            grouped[key] = existing
        }

        return grouped.values
            .sorted { lhs, rhs in
                lhs.count == rhs.count ? lhs.date > rhs.date : lhs.count > rhs.count
            }
            .map { FinanceTitleSuggestion(title: $0.title, amount: $0.amount, category: $0.category) }
    }
}
