import Foundation

nonisolated struct BudgetPeriodProgress: Identifiable, Equatable, Sendable {
    let period: FinanceBudgetPeriod
    let limit: Double
    let spent: Double

    var id: FinanceBudgetPeriod { period }

    var remaining: Double { limit - spent }
    var overspend: Double { max(spent - limit, 0) }
    var isExceeded: Bool { spent > limit }

    // Der Balken laeuft nur bis zum Anschlag; um wie viel darueber, sagt der Text daneben.
    var fraction: Double {
        guard limit > 0 else { return 0 }
        return min(spent / limit, 1)
    }
}

nonisolated struct BudgetProgress: Identifiable, Equatable, Sendable {
    let id: UUID
    let name: String
    let categoryNames: [String]
    let periods: [BudgetPeriodProgress]

    // Fuer die Sortierung zaehlt der am weitesten aufgebrauchte Zeitraum: ein Budget, dessen
    // Tagessatz schon weg ist, gehoert nach oben, auch wenn der Monat noch Luft hat.
    var highestShare: Double {
        periods.map { $0.limit > 0 ? $0.spent / $0.limit : 0 }.max() ?? 0
    }

    var isExceeded: Bool { periods.contains { $0.isExceeded } }
}

nonisolated struct BudgetHistorySection: Identifiable, Equatable, Sendable {
    let start: Date
    let period: FinanceBudgetPeriod
    let limit: Double
    let spent: Double
    let isCurrent: Bool

    var id: Date { start }

    var isExceeded: Bool { spent > limit }

    var fraction: Double {
        guard limit > 0 else { return 0 }
        return min(spent / limit, 1)
    }

    // Ueber dem Limit gekappt bei 1, damit ein einzelner Ausreisser die anderen Balken nicht
    // unlesbar klein macht; dass es darueber ging, sagt die Farbe.
    var overspend: Double { max(spent - limit, 0) }
}

nonisolated enum FinanceBudgetCalculator {
    struct Budget: Equatable, Sendable {
        let id: UUID
        let name: String
        let categoryNames: [String]
        let limits: [FinanceBudgetLimit]
        let sortOrder: Int

        init(
            id: UUID,
            name: String,
            categoryNames: [String],
            limits: [FinanceBudgetLimit],
            sortOrder: Int = 0
        ) {
            self.id = id
            self.name = name
            self.categoryNames = categoryNames
            self.limits = limits
            self.sortOrder = sortOrder
        }
    }

    struct Expense: Equatable, Sendable {
        let categoryName: String
        // Vorzeichen wie in `Transaction`: negativ ist eine Ausgabe.
        let amount: Double
        let date: Date
    }

    // Jeder Zeitraum wird gegen **seinen eigenen** laufenden Abschnitt gerechnet -- das Tagesbudget
    // gegen heute, das Monatsbudget gegen diesen Monat. Deshalb steht hier kein Zeitraumfilter von
    // aussen: ein Budget hat seinen Bezugsrahmen selbst.
    //
    // Kategorien werden ueber den normalisierten Namen zugeordnet, damit Gross-/Kleinschreibung
    // und Umlaute keinen Unterschied machen; dieselbe Ausgabe zaehlt fuer jedes Budget, das ihre
    // Kategorie fuehrt -- "Lebensmittel" darf gleichzeitig in "Ernaehrung" und "Fixkosten" stecken.
    static func progress(
        budgets: [Budget],
        expenses: [Expense],
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> [BudgetProgress] {
        budgets
            .map { budget in
                let wanted = Set(budget.categoryNames.map(normalized))
                let relevant = expenses.filter { $0.amount < 0 && wanted.contains(normalized($0.categoryName)) }

                let periods = budget.limits
                    .sorted { $0.period.sortOrder < $1.period.sortOrder }
                    .map { limit in
                        BudgetPeriodProgress(
                            period: limit.period,
                            limit: limit.amount,
                            spent: spent(in: relevant, period: limit.period, now: now, calendar: calendar)
                        )
                    }

                return BudgetProgress(
                    id: budget.id,
                    name: budget.name,
                    categoryNames: budget.categoryNames,
                    periods: periods
                )
            }
            .filter { !$0.periods.isEmpty }
            .sorted { lhs, rhs in
                lhs.highestShare == rhs.highestShare
                    ? lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
                    : lhs.highestShare > rhs.highestShare
            }
    }

    // Wie es in den vergangenen Abschnitten lief -- bei einem Tagesbudget die letzten Tage, bei
    // einem Monatsbudget die letzten Monate. Ohne das sagt ein Budget nur, wie es *gerade* steht,
    // und man sieht nicht, ob man es sonst haelt.
    //
    // Der laufende Abschnitt ist immer dabei, aber als `isCurrent` gekennzeichnet: er ist noch
    // nicht vorbei, und ein halb verbrauchter Tag ist kein eingehaltenes Budget.
    static func history(
        budget: Budget,
        period: FinanceBudgetPeriod,
        expenses: [Expense],
        sectionCount: Int,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> [BudgetHistorySection] {
        guard sectionCount > 0,
              let limit = budget.limits.first(where: { $0.period == period })
        else { return [] }

        let wanted = Set(budget.categoryNames.map(normalized))
        let relevant = expenses.filter { $0.amount < 0 && wanted.contains(normalized($0.categoryName)) }

        return (0..<sectionCount).reversed().compactMap { offset in
            guard let anchorDate = calendar.date(
                byAdding: period.calendarComponent,
                value: -offset,
                to: now
            ), let interval = calendar.dateInterval(of: period.calendarComponent, for: anchorDate) else {
                return nil
            }

            let spent = relevant
                .filter { interval.contains($0.date) }
                .reduce(0) { $0 - $1.amount }

            return BudgetHistorySection(
                start: interval.start,
                period: period,
                limit: limit.amount,
                spent: spent,
                isCurrent: offset == 0
            )
        }
    }

    private static func spent(
        in expenses: [Expense],
        period: FinanceBudgetPeriod,
        now: Date,
        calendar: Calendar
    ) -> Double {
        guard let interval = calendar.dateInterval(of: period.calendarComponent, for: now) else { return 0 }
        return expenses
            .filter { interval.contains($0.date) }
            .reduce(0) { $0 - $1.amount }
    }

    private static func normalized(_ value: String) -> String {
        value
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    // Wie weit der laufende Abschnitt fortgeschritten ist -- damit sich sagen laesst, ob man fuer
    // den Zeitpunkt im Monat zu schnell unterwegs ist. 0 am ersten Moment, 1 am letzten.
    static func elapsedShare(
        of period: FinanceBudgetPeriod,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> Double {
        guard let interval = calendar.dateInterval(of: period.calendarComponent, for: now),
              interval.duration > 0
        else { return 0 }
        let elapsed = now.timeIntervalSince(interval.start) / interval.duration
        return min(max(elapsed, 0), 1)
    }
}
