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

// Ob eine Buchung in ein Budget faellt, entscheidet **nur** diese Regel -- Rechner, Verlauf und
// Buchungsliste fragen dieselbe, sonst zeigt die Liste andere Buchungen, als die Summe zaehlt.
//
// Kategorie **oder** Titeltreffer **oder** Tag: die Entscheidung faellt je Buchung einmal, deshalb
// kann eine Buchung, auf die mehreres zutrifft, nicht doppelt zaehlen.
nonisolated struct FinanceBudgetMatcher: Sendable {
    private let categoryKeys: Set<String>
    private let titleNeedles: [String]
    private let tagKeys: Set<String>

    init(categoryNames: [String], titleFilters: [String], tagFilters: [String] = []) {
        categoryKeys = Set(categoryNames.map(FinanceBudgetMatcher.normalized))
        titleNeedles = titleFilters
            .map(FinanceBudgetMatcher.normalized)
            .filter { !$0.isEmpty }
        tagKeys = Set(tagFilters.map(FinanceBudgetMatcher.normalized).filter { !$0.isEmpty })
    }

    var isEmpty: Bool { categoryKeys.isEmpty && titleNeedles.isEmpty && tagKeys.isEmpty }

    // Tags werden **ganz** verglichen und nicht als Teiltreffer wie der Titel: ein Tag ist ein
    // gewaehltes Wort, kein Suchbegriff -- "Auto" soll nicht "Autobahn" mitnehmen.
    func matches(categoryName: String, title: String, tags: [String] = []) -> Bool {
        if categoryKeys.contains(FinanceBudgetMatcher.normalized(categoryName)) { return true }

        if !tagKeys.isEmpty,
           tags.contains(where: { tagKeys.contains(FinanceBudgetMatcher.normalized($0)) }) {
            return true
        }

        guard !titleNeedles.isEmpty else { return false }

        let haystack = FinanceBudgetMatcher.normalized(title)
        guard !haystack.isEmpty else { return false }
        return titleNeedles.contains { haystack.contains($0) }
    }

    // Faltet Gross-/Kleinschreibung und Diakritika und ersetzt alles Nicht-Alphanumerische durch
    // ein Leerzeichen. "Konzert-Tickets" wird damit zu "konzert tickets" und enthaelt "ticket".
    static func normalized(_ value: String) -> String {
        value
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }
}

nonisolated enum FinanceBudgetCalculator {
    struct Budget: Equatable, Sendable {
        let id: UUID
        let name: String
        let categoryNames: [String]
        let titleFilters: [String]
        let tagFilters: [String]
        let limits: [FinanceBudgetLimit]
        let sortOrder: Int

        init(
            id: UUID,
            name: String,
            categoryNames: [String],
            titleFilters: [String] = [],
            tagFilters: [String] = [],
            limits: [FinanceBudgetLimit],
            sortOrder: Int = 0
        ) {
            self.id = id
            self.name = name
            self.categoryNames = categoryNames
            self.titleFilters = titleFilters
            self.tagFilters = tagFilters
            self.limits = limits
            self.sortOrder = sortOrder
        }

        var matcher: FinanceBudgetMatcher {
            FinanceBudgetMatcher(
                categoryNames: categoryNames,
                titleFilters: titleFilters,
                tagFilters: tagFilters
            )
        }
    }

    struct Expense: Equatable, Sendable {
        let categoryName: String
        let title: String
        var tags: [String] = []
        // Vorzeichen wie in `Transaction`: negativ ist eine Ausgabe.
        let amount: Double
        let date: Date

        init(
            categoryName: String,
            title: String = "",
            tags: [String] = [],
            amount: Double,
            date: Date
        ) {
            self.categoryName = categoryName
            self.title = title
            self.tags = tags
            self.amount = amount
            self.date = date
        }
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
                let matcher = budget.matcher
                let relevant = expenses.filter {
                    $0.amount < 0 && matcher.matches(categoryName: $0.categoryName, title: $0.title, tags: $0.tags)
                }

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
    // `notBefore` ist der Zeitpunkt der **ersten Buchung ueberhaupt** -- nicht der ersten in diesem
    // Budget. Abschnitte davor gab es die App noch gar nicht; sie als leer zu zeigen wuerde den
    // Durchschnitt beliebig nach unten ziehen. Eine Luecke *danach* bleibt dagegen ein echter
    // Abschnitt mit 0 und zaehlt mit: da war die App da, es wurde nur nichts ausgegeben.
    static func history(
        budget: Budget,
        period: FinanceBudgetPeriod,
        expenses: [Expense],
        sectionCount: Int,
        notBefore: Date? = nil,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> [BudgetHistorySection] {
        guard sectionCount > 0,
              let limit = budget.limits.first(where: { $0.period == period })
        else { return [] }

        let earliestStart = notBefore.flatMap {
            calendar.dateInterval(of: period.calendarComponent, for: $0)?.start
        }

        let matcher = budget.matcher
        let relevant = expenses.filter {
            $0.amount < 0 && matcher.matches(categoryName: $0.categoryName, title: $0.title, tags: $0.tags)
        }

        return (0..<sectionCount).reversed().compactMap { offset in
            guard let anchorDate = calendar.date(
                byAdding: period.calendarComponent,
                value: -offset,
                to: now
            ), let interval = calendar.dateInterval(of: period.calendarComponent, for: anchorDate) else {
                return nil
            }

            if let earliestStart, interval.start < earliestStart { return nil }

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

    // Der Schnitt der **abgeschlossenen** Abschnitte. Der laufende bleibt draussen: ein halb
    // verbrauchter Tag zoege ihn nach unten und liesse den Verlauf besser aussehen, als er ist --
    // dieselbe Regel wie bei der Zaehlung der eingehaltenen Zeitraeume.
    static func averageSpent(in sections: [BudgetHistorySection]) -> Double? {
        let completed = sections.filter { !$0.isCurrent }
        guard !completed.isEmpty else { return nil }
        return completed.reduce(0) { $0 + $1.spent } / Double(completed.count)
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
