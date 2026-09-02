import Foundation

nonisolated enum FinanceExpenseKind {
    case fixed
    case regular
    case variable
}

nonisolated struct FinanceRecurrenceSample: Hashable {
    let normalizedTitle: String
    let dayIndex: Int
}

// Buchungen ohne Vorlage koennen trotzdem verlaesslich wiederkehren -- die Miete, die von Hand
// gebucht wird, oder der woechentliche Grosseinkauf. Erkannt wird das an der Verteilung ueber die
// Zeit, nicht am Betrag: gleiche Bezeichnung, oft genug, ueber einen langen Zeitraum verteilt und
// entweder in gleichmaessigen Abstaenden oder schlicht haeufig.
nonisolated enum FinanceRecurrenceDetector {
    static let lookbackDays = 365
    static let minimumOccurrences = 3
    static let frequentOccurrences = 6
    static let minimumSpanDays = 45
    static let maximumIntervalVariation = 0.45

    static func regularTitles(from samples: [FinanceRecurrenceSample]) -> Set<String> {
        var daysByTitle: [String: Set<Int>] = [:]
        for sample in samples where !sample.normalizedTitle.isEmpty {
            daysByTitle[sample.normalizedTitle, default: []].insert(sample.dayIndex)
        }

        return Set(daysByTitle.compactMap { title, days in
            isRegular(days: days) ? title : nil
        })
    }

    static func isRegular(days: Set<Int>) -> Bool {
        let sorted = days.sorted()
        guard sorted.count >= minimumOccurrences else { return false }

        guard let first = sorted.first, let last = sorted.last, last - first >= minimumSpanDays else {
            return false
        }

        if sorted.count >= frequentOccurrences { return true }

        let intervals = zip(sorted, sorted.dropFirst()).map { Double($1 - $0) }
        let mean = intervals.reduce(0, +) / Double(intervals.count)
        guard mean > 0 else { return false }

        let variance = intervals.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(intervals.count)
        return variance.squareRoot() / mean <= maximumIntervalVariation
    }

    static func kind(isRecurring: Bool, normalizedTitle: String, regularTitles: Set<String>) -> FinanceExpenseKind {
        if isRecurring { return .fixed }
        return regularTitles.contains(normalizedTitle) ? .regular : .variable
    }
}
