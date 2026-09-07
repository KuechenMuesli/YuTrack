import Foundation
import SwiftData

nonisolated enum FinanceBudgetPeriod: String, CaseIterable, Identifiable, Codable, Sendable {
    case daily
    case weekly
    case monthly
    case yearly

    var id: Self { self }

    var title: String {
        switch self {
        case .daily: String(localized: "Täglich")
        case .weekly: String(localized: "Wöchentlich")
        case .monthly: String(localized: "Monatlich")
        case .yearly: String(localized: "Jährlich")
        }
    }

    var currentPeriodTitle: String {
        switch self {
        case .daily: String(localized: "heute")
        case .weekly: String(localized: "diese Woche")
        case .monthly: String(localized: "diesen Monat")
        case .yearly: String(localized: "dieses Jahr")
        }
    }

    var calendarComponent: Calendar.Component {
        switch self {
        case .daily: .day
        case .weekly: .weekOfYear
        case .monthly: .month
        case .yearly: .year
        }
    }

    // Wie weit der Verlauf zurueckreicht. Bewusst je Zeitraum verschieden: 14 Tage sind ein
    // Gefuehl fuer den Alltag, 12 Monate ein Jahr -- und weiter als drei Jahre holt die Abfrage
    // der Detailseite ohnehin nicht.
    var historySectionCount: Int {
        switch self {
        case .daily: 14
        case .weekly: 8
        case .monthly: 12
        case .yearly: 3
        }
    }

    // Vom kurzen zum langen Zeitraum -- so steht das Tagesbudget ueber dem Monatsbudget, und das
    // ist die Reihenfolge, in der man darauf schaut.
    var sortOrder: Int {
        switch self {
        case .daily: 0
        case .weekly: 1
        case .monthly: 2
        case .yearly: 3
        }
    }
}

nonisolated struct FinanceBudgetLimit: Equatable, Identifiable, Sendable {
    let period: FinanceBudgetPeriod
    let amount: Double

    var id: FinanceBudgetPeriod { period }

    // Dasselbe Muster wie `RecurringTransactionReminderLeadTime`: die Liste liegt als String im
    // Modell, weil CloudKit keine Werttypen-Arrays mag. Ein Zeitraum kommt hoechstens einmal vor
    // -- zwei Monatsbetraege fuer dasselbe Budget waeren nicht aufloesbar.
    static func decode(_ raw: String) -> [FinanceBudgetLimit] {
        var seen = Set<FinanceBudgetPeriod>()
        return raw
            .split(separator: ",")
            .compactMap { entry -> FinanceBudgetLimit? in
                let parts = entry.split(separator: ":", maxSplits: 1)
                guard parts.count == 2,
                      let period = FinanceBudgetPeriod(rawValue: String(parts[0])),
                      let amount = Double(parts[1]),
                      amount > 0
                else { return nil }
                return FinanceBudgetLimit(period: period, amount: amount)
            }
            .filter { seen.insert($0.period).inserted }
            .sorted { $0.period.sortOrder < $1.period.sortOrder }
    }

    static func encode(_ limits: [FinanceBudgetLimit]) -> String {
        var seen = Set<FinanceBudgetPeriod>()
        return limits
            .filter { $0.amount > 0 && seen.insert($0.period).inserted }
            .sorted { $0.period.sortOrder < $1.period.sortOrder }
            .map { "\($0.period.rawValue):\($0.amount)" }
            .joined(separator: ",")
    }
}

// Ein Budget gehoert zu **mehreren** Kategorien: "Ernaehrung" kann Lebensmittel und Restaurant
// zusammenfassen. Die Namen liegen als Zeilen in einem String statt als Beziehung -- ein
// `ShoppingListItem` referenziert seine Kategorie genauso ueber den Namen, und eine Umbenennung
// zieht ohnehin durch alle Buchungen (siehe `saveCategory` in AddTransactionView).
@Model
final class FinanceBudget {
    var id: UUID = UUID()
    var name: String = ""
    var sortOrder: Int = 0
    var categoryNamesRaw: String = ""
    // Freitext-Treffer im Buchungstitel, zusaetzlich zu den Kategorien: "Ticket" nimmt auch
    // "Konzerttickets" mit. Wie die Kategorienamen zeilenweise abgelegt, damit ein Filter ein
    // Komma enthalten darf.
    var titleFiltersRaw: String = ""
    var limitsRaw: String = ""
    var createdAt: Date = Date()

    init(
        name: String,
        categoryNames: [String] = [],
        titleFilters: [String] = [],
        limits: [FinanceBudgetLimit] = [],
        sortOrder: Int = 0,
        createdAt: Date = Date()
    ) {
        self.name = name
        self.categoryNamesRaw = FinanceBudget.encode(categoryNames: categoryNames)
        self.titleFiltersRaw = FinanceBudget.encode(categoryNames: titleFilters)
        self.limitsRaw = FinanceBudgetLimit.encode(limits)
        self.sortOrder = sortOrder
        self.createdAt = createdAt
    }

    var categoryNames: [String] {
        get { FinanceBudget.decode(categoryNames: categoryNamesRaw) }
        set { categoryNamesRaw = FinanceBudget.encode(categoryNames: newValue) }
    }

    var titleFilters: [String] {
        get { FinanceBudget.decode(categoryNames: titleFiltersRaw) }
        set { titleFiltersRaw = FinanceBudget.encode(categoryNames: newValue) }
    }

    var limits: [FinanceBudgetLimit] {
        get { FinanceBudgetLimit.decode(limitsRaw) }
        set { limitsRaw = FinanceBudgetLimit.encode(newValue) }
    }

    // Der Zeilenumbruch trennt, weil ein Kategoriename ein Komma enthalten darf.
    nonisolated static func decode(categoryNames raw: String) -> [String] {
        var seen = Set<String>()
        return raw
            .split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    nonisolated static func encode(categoryNames names: [String]) -> String {
        var seen = Set<String>()
        return names
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
            .joined(separator: "\n")
    }
}
