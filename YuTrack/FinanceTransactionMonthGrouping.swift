import Foundation

nonisolated struct FinanceMonthGroup<Element>: Identifiable {
    let start: Date
    let elements: [Element]

    var id: Date { start }
}

// Die Liste kommt bereits sortiert an, deshalb wird hier nur an den Monatsgrenzen geschnitten und
// nichts umsortiert oder zusammengezogen: bei einer Sortierung nach Datum liegen die Buchungen
// eines Monats ohnehin beieinander, und bei jeder anderen Sortierung waere ein Monatskopf falsch.
nonisolated enum FinanceTransactionMonthGrouping {
    static func groups<Element>(
        _ elements: [Element],
        calendar: Calendar = .current,
        date: (Element) -> Date
    ) -> [FinanceMonthGroup<Element>] {
        var groups: [FinanceMonthGroup<Element>] = []
        var currentStart: Date?
        var current: [Element] = []

        for element in elements {
            let start = monthStart(of: date(element), calendar: calendar)
            if start != currentStart {
                if let currentStart {
                    groups.append(FinanceMonthGroup(start: currentStart, elements: current))
                }
                currentStart = start
                current = []
            }
            current.append(element)
        }

        if let currentStart {
            groups.append(FinanceMonthGroup(start: currentStart, elements: current))
        }
        return groups
    }

    static func monthStart(of date: Date, calendar: Calendar = .current) -> Date {
        calendar.date(from: calendar.dateComponents([.year, .month], from: date)) ?? date
    }
}
