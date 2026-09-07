import Foundation
import SwiftData

// Beträge sind in dieser App vorzeichenbehaftet: eine Ausgabe ist negativ. "Aufsteigend" hiesse
// deshalb "groesste Ausgabe zuerst" und "absteigend" "groesste Einnahme zuerst" -- Richtungsnamen
// sagen hier also das Gegenteil dessen, was man erwartet. Die Faelle heissen darum so, wie sie
// wirken, nicht wie sie sortieren.
nonisolated enum FinanceTransactionSort: String, CaseIterable, Identifiable, Sendable {
    case dateNewest
    case dateOldest
    case largestExpense
    case largestIncome
    case titleAscending
    case titleDescending

    static let `default` = FinanceTransactionSort.dateNewest

    var id: Self { self }

    var groupTitle: String {
        switch self {
        case .dateNewest, .dateOldest: String(localized: "Datum")
        case .largestExpense, .largestIncome: String(localized: "Betrag")
        case .titleAscending, .titleDescending: String(localized: "Beschreibung")
        }
    }

    var title: String {
        switch self {
        case .dateNewest: String(localized: "Neueste zuerst")
        case .dateOldest: String(localized: "Älteste zuerst")
        case .largestExpense: String(localized: "Höchste Ausgabe zuerst")
        case .largestIncome: String(localized: "Höchste Einnahme zuerst")
        case .titleAscending: String(localized: "A bis Z")
        case .titleDescending: String(localized: "Z bis A")
        }
    }

    // Monatskoepfe ergeben nur bei einer Sortierung nach Datum einen Sinn -- nach Betrag oder
    // Beschreibung springen die Monate hin und her, und jede zweite Zeile bekaeme eine Ueberschrift.
    var groupsByMonth: Bool {
        self == .dateNewest || self == .dateOldest
    }

    var systemImage: String {
        switch self {
        case .dateNewest, .dateOldest: "calendar"
        case .largestExpense, .largestIncome: "eurosign"
        case .titleAscending, .titleDescending: "textformat"
        }
    }

    // Das Datum entscheidet ueberall als letztes mit: sonst wechseln gleich benannte oder gleich
    // teure Buchungen bei jedem Neuladen die Reihenfolge.
    var sortDescriptors: [SortDescriptor<Transaction>] {
        switch self {
        case .dateNewest:
            [SortDescriptor(\Transaction.date, order: .reverse)]
        case .dateOldest:
            [SortDescriptor(\Transaction.date, order: .forward)]
        case .largestExpense:
            [SortDescriptor(\Transaction.amount, order: .forward), SortDescriptor(\Transaction.date, order: .reverse)]
        case .largestIncome:
            [SortDescriptor(\Transaction.amount, order: .reverse), SortDescriptor(\Transaction.date, order: .reverse)]
        case .titleAscending:
            [SortDescriptor(\Transaction.title, order: .forward), SortDescriptor(\Transaction.date, order: .reverse)]
        case .titleDescending:
            [SortDescriptor(\Transaction.title, order: .reverse), SortDescriptor(\Transaction.date, order: .reverse)]
        }
    }

    // Fuer Listen, die ihre Buchungen schon im Speicher haben -- etwa die Budget-Detailseite, die
    // ihren Abschnitt ohnehin selbst zusammenstellt.
    func sorted(_ transactions: [Transaction]) -> [Transaction] {
        switch self {
        case .dateNewest:
            transactions.sorted { $0.date > $1.date }
        case .dateOldest:
            transactions.sorted { $0.date < $1.date }
        case .largestExpense:
            transactions.sorted { $0.amount == $1.amount ? $0.date > $1.date : $0.amount < $1.amount }
        case .largestIncome:
            transactions.sorted { $0.amount == $1.amount ? $0.date > $1.date : $0.amount > $1.amount }
        case .titleAscending:
            transactions.sorted { compareTitles($0, $1, ascending: true) }
        case .titleDescending:
            transactions.sorted { compareTitles($0, $1, ascending: false) }
        }
    }

    private func compareTitles(_ lhs: Transaction, _ rhs: Transaction, ascending: Bool) -> Bool {
        let order = lhs.title.localizedStandardCompare(rhs.title)
        guard order != .orderedSame else { return lhs.date > rhs.date }
        return ascending ? order == .orderedAscending : order == .orderedDescending
    }
}

// Die Wahl gilt fuer jede Buchungsliste gemeinsam -- wer nach Betrag sortiert, meint das nicht nur
// fuer einen Bildschirm.
nonisolated enum FinanceTransactionSortStorage {
    static let key = "financeTransactionSort"
}
