import Foundation
import SwiftData

nonisolated enum FinanceDayIndex {
    private static let secondsPerDay: Double = 86400

    // Nicht durch Calendar.startOfDay ersetzen: das kostet bei 25.000 Buchungen ~86 ms statt 4 ms.
    // Über Sommerzeit hinweg identisch, weil lokale Mitternacht immer auf einem Vielfachen von
    // 86400 lokalen Sekunden liegt.
    static func index(for date: Date, timeZone: TimeZone) -> Int {
        let localSeconds = date.timeIntervalSinceReferenceDate + Double(timeZone.secondsFromGMT(for: date))
        return Int((localSeconds / secondsPerDay).rounded(.down))
    }

    // Tagesindex 0 ist der 01.01.2001, ein Montag – daher liefert der Rest modulo 7 direkt den
    // Wochentag mit 0 = Montag, ohne Calendar pro Tag zu befragen.
    static func mondayBasedWeekday(forIndex dayIndex: Int) -> Int {
        ((dayIndex % 7) + 7) % 7
    }

    static func days(in interval: DateInterval) -> [Date] {
        let calendar = Calendar.current
        var result: [Date] = []
        var day = calendar.startOfDay(for: interval.start)

        while day < interval.end {
            result.append(day)
            guard let nextDay = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            day = nextDay
        }

        return result
    }
}

nonisolated struct FinanceDailyPoint: Identifiable, Hashable {
    let date: Date
    let income: Double
    let expenses: Double

    var id: Date { date }
    var balance: Double { income - expenses }
}

nonisolated struct FinanceWeekdayStat: Identifiable, Hashable {
    static var symbols: [String] {
        mondayFirst(Calendar.current.shortStandaloneWeekdaySymbols)
    }

    static var fullNames: [String] {
        mondayFirst(Calendar.current.standaloneWeekdaySymbols)
    }

    private static func mondayFirst(_ sundayFirst: [String]) -> [String] {
        guard sundayFirst.count == 7 else { return sundayFirst }
        return (0..<7).map { sundayFirst[($0 + 1) % 7] }
    }

    let index: Int
    let total: Double
    let dayCount: Int

    var id: Int { index }
    var symbol: String { Self.symbols[index] }
    var fullName: String { Self.fullNames[index] }
    var average: Double { dayCount > 0 ? total / Double(dayCount) : 0 }

    var subtitle: String {
        String(localized: "\(fullName) · \(dayCount)× im Zeitraum · gesamt \(total.formatted(.currency(code: "EUR")))")
    }
}

nonisolated enum FinanceBalanceGranularity {
    case day
    case week
    case month

    /// Kurze Zeiträume würden als Monatsbalken nur ein bis zwei Säulen ergeben.
    static func forDayCount(_ dayCount: Int) -> Self {
        dayCount > 70 ? .month : .week
    }

    /// Im PDF darf es feiner werden als im Diagramm, dort ist mehr Platz pro Balken.
    static func forReportDayCount(_ dayCount: Int) -> Self {
        if dayCount > 182 { return .month }
        if dayCount > 35 { return .week }
        return .day
    }

    var unitName: String {
        switch self {
        case .day: String(localized: "Tag")
        case .week: String(localized: "Woche")
        case .month: String(localized: "Monat")
        }
    }

    var pluralName: String {
        switch self {
        case .day: String(localized: "Tage")
        case .week: String(localized: "Wochen")
        case .month: String(localized: "Monate")
        }
    }

    var calendarComponent: Calendar.Component {
        switch self {
        case .day: .day
        case .week: .weekOfYear
        case .month: .month
        }
    }

    // Setzt aufsteigend sortierte, lückenlose Tagespunkte voraus.
    func buckets(from points: [FinanceDailyPoint]) -> [FinanceBalanceBucket] {
        guard let firstDate = points.first?.date else { return [] }

        let calendar = Calendar.current
        var result: [FinanceBalanceBucket] = []
        var bucketStart = start(for: firstDate, calendar: calendar)
        var bucketEnd = end(for: bucketStart, calendar: calendar)
        var income: Double = 0
        var expenses: Double = 0

        for point in points {
            if point.date >= bucketEnd {
                result.append(
                    FinanceBalanceBucket(
                        start: bucketStart,
                        end: bucketEnd,
                        income: income,
                        expenses: expenses,
                        granularity: self
                    )
                )
                bucketStart = start(for: point.date, calendar: calendar)
                bucketEnd = end(for: bucketStart, calendar: calendar)
                income = 0
                expenses = 0
            }

            income += point.income
            expenses += point.expenses
        }

        result.append(
            FinanceBalanceBucket(
                start: bucketStart,
                end: bucketEnd,
                income: income,
                expenses: expenses,
                granularity: self
            )
        )

        return result
    }

    private func start(for date: Date, calendar: Calendar) -> Date {
        switch self {
        case .day:
            return calendar.startOfDay(for: date)
        case .week:
            let components = calendar.dateComponents([.yearForWeekOfYear, .weekOfYear], from: date)
            return calendar.date(from: components).map { calendar.startOfDay(for: $0) } ?? calendar.startOfDay(for: date)
        case .month:
            let components = calendar.dateComponents([.year, .month], from: date)
            return calendar.date(from: components).map { calendar.startOfDay(for: $0) } ?? calendar.startOfDay(for: date)
        }
    }

    private func end(for start: Date, calendar: Calendar) -> Date {
        switch self {
        case .day:
            return calendar.date(byAdding: .day, value: 1, to: start) ?? start
        case .week:
            return calendar.date(byAdding: .day, value: 7, to: start) ?? start
        case .month:
            return calendar.date(byAdding: .month, value: 1, to: start) ?? start
        }
    }
}

nonisolated struct FinanceBalanceBucket: Identifiable, Hashable {
    let start: Date
    let end: Date
    let income: Double
    let expenses: Double
    let granularity: FinanceBalanceGranularity

    var id: Date { start }

    var shortLabel: String {
        switch granularity {
        case .day:
            return start.formatted(.dateTime.day().month(.twoDigits))
        case .week:
            return String(localized: "KW \(Calendar.current.component(.weekOfYear, from: start))")
        case .month:
            return start.formatted(.dateTime.month(.abbreviated).year(.twoDigits))
        }
    }

    var title: String {
        switch granularity {
        case .day:
            return start.formatted(.dateTime.day().month(.wide).year())
        case .week:
            let weekOfYear = Calendar.current.component(.weekOfYear, from: start)
            return String(localized: "KW \(weekOfYear) · ab \(start.formatted(.dateTime.day().month()))")
        case .month:
            return start.formatted(.dateTime.month(.wide).year())
        }
    }
}

nonisolated enum FinanceTrendResolution {
    static let maximumPoints = 180

    static func downsampled(_ points: [FinanceDailyPoint]) -> [FinanceDailyPoint] {
        guard points.count > maximumPoints else { return points }

        let bucketSize = Int((Double(points.count) / Double(maximumPoints)).rounded(.up))
        var result: [FinanceDailyPoint] = []
        result.reserveCapacity(points.count / bucketSize + 1)

        var index = points.startIndex
        while index < points.endIndex {
            let upperBound = min(index + bucketSize, points.endIndex)
            let bucket = points[index..<upperBound]
            guard let last = bucket.last else { break }

            result.append(
                FinanceDailyPoint(
                    date: last.date,
                    income: bucket.reduce(0) { $0 + $1.income },
                    expenses: bucket.reduce(0) { $0 + $1.expenses }
                )
            )
            index = upperBound
        }

        return result
    }
}

nonisolated struct FinanceCategoryTotals: Hashable {
    var income: Double = 0
    var expenses: Double = 0
    var count = 0
}

nonisolated struct FinanceAggregates {
    var transactionCount = 0
    var income: Double = 0
    var expenses: Double = 0
    var categoryTotals: [String: FinanceCategoryTotals] = [:]
    var dailyPoints: [FinanceDailyPoint] = []
    var trendPoints: [FinanceDailyPoint] = []
    var weekdayStats: [FinanceWeekdayStat] = []
    var balanceBuckets: [FinanceBalanceBucket] = []
    var balanceGranularity: FinanceBalanceGranularity = .week

    var dayCount: Int { dailyPoints.count }

    // Das Aggregat läuft bewusst ohne die Kategorieauswahl, damit Ring und Verlauf beim Filtern
    // stehen bleiben. Die Kennzahlen zur ausgewählten Kategorie kommen deshalb von hier.
    func totals(for category: String?) -> FinanceCategoryTotals {
        guard let category else {
            return FinanceCategoryTotals(income: income, expenses: expenses, count: transactionCount)
        }
        return categoryTotals[category] ?? FinanceCategoryTotals()
    }

    var averageDailyExpenses: Double {
        guard dayCount > 0 else { return 0 }
        return expenses / Double(dayCount)
    }

    static let empty = FinanceAggregates()
}

nonisolated struct FinanceAggregateBuilder {
    private let days: [Date]
    private let timeZone: TimeZone
    private let baseDayIndex: Int

    private var transactionCount = 0
    private var income: Double = 0
    private var expenses: Double = 0
    private var categoryTotals: [String: FinanceCategoryTotals] = [:]
    private var dailyIncome: [Double]
    private var dailyExpenses: [Double]

    init(days: [Date], timeZone: TimeZone = .current) {
        self.days = days
        self.timeZone = timeZone
        self.baseDayIndex = days.first.map { FinanceDayIndex.index(for: $0, timeZone: timeZone) } ?? 0
        self.dailyIncome = Array(repeating: 0, count: days.count)
        self.dailyExpenses = Array(repeating: 0, count: days.count)
    }

    mutating func add(amount: Double, date: Date, category: String) {
        transactionCount += 1

        let slot = FinanceDayIndex.index(for: date, timeZone: timeZone) - baseDayIndex
        var totals = categoryTotals[category] ?? FinanceCategoryTotals()
        totals.count += 1

        if amount > 0 {
            income += amount
            totals.income += amount
            if dailyIncome.indices.contains(slot) {
                dailyIncome[slot] += amount
            }
        } else if amount < 0 {
            let magnitude = -amount
            expenses += magnitude
            totals.expenses += magnitude
            if dailyExpenses.indices.contains(slot) {
                dailyExpenses[slot] += magnitude
            }
        }

        categoryTotals[category] = totals
    }

    func finish() -> FinanceAggregates {
        let points = days.indices.map { index in
            FinanceDailyPoint(date: days[index], income: dailyIncome[index], expenses: dailyExpenses[index])
        }

        let granularity = FinanceBalanceGranularity.forDayCount(points.count)

        return FinanceAggregates(
            transactionCount: transactionCount,
            income: income,
            expenses: expenses,
            categoryTotals: categoryTotals,
            dailyPoints: points,
            trendPoints: FinanceTrendResolution.downsampled(points),
            weekdayStats: weekdayStats(),
            balanceBuckets: granularity.buckets(from: points),
            balanceGranularity: granularity
        )
    }

    private func weekdayStats() -> [FinanceWeekdayStat] {
        var totals = [Double](repeating: 0, count: 7)
        var counts = [Int](repeating: 0, count: 7)

        for offset in days.indices {
            let weekday = FinanceDayIndex.mondayBasedWeekday(forIndex: baseDayIndex + offset)
            totals[weekday] += dailyExpenses[offset]
            counts[weekday] += 1
        }

        return (0..<7).map { FinanceWeekdayStat(index: $0, total: totals[$0], dayCount: counts[$0]) }
    }
}

nonisolated enum FinanceTransactionTypeFilter: String, CaseIterable, Identifiable, Sendable {
    case all
    case income
    case expenses

    var id: Self { self }

    var title: String {
        switch self {
        case .all: String(localized: "Alle")
        case .income: String(localized: "Einnahmen")
        case .expenses: String(localized: "Ausgaben")
        }
    }

    var systemImage: String {
        switch self {
        case .all: "arrow.up.arrow.down"
        case .income: "arrow.down.circle"
        case .expenses: "arrow.up.circle"
        }
    }
}

nonisolated struct FinanceTransactionFilter: Hashable, Sendable {
    var startDate: Date
    var endDate: Date
    var searchText = ""
    var transactionType: FinanceTransactionTypeFilter = .all
    var includedCategories: [String] = []
    var excludedCategories: [String] = []
    var selectedCategory: String?

    var withoutSelectedCategory: FinanceTransactionFilter {
        var copy = self
        copy.selectedCategory = nil
        return copy
    }

    private var effectiveIncludedCategories: [String] {
        guard let selectedCategory else { return includedCategories }
        return [selectedCategory]
    }

    private var matchesNothing: Bool {
        guard let selectedCategory else { return false }
        return excludedCategories.contains(selectedCategory)
    }

    // Nicht zu einem #Predicate zusammenfassen: ab sieben Termen bricht der Typechecker ab.
    // Die Ausschlussliste entfällt, sobald eine Einschlussliste greift – eine Kategorie kann in
    // `categoryStates` nie beides zugleich sein.
    @MainActor
    var predicate: Predicate<Transaction> {
        let start: Date = startDate
        let end: Date = endDate
        let search: String = searchText
        let included: [String] = effectiveIncludedCategories
        let excluded: [String] = excludedCategories
        let minimumAmount: Double = transactionType == .income ? 0 : -.infinity
        let maximumAmount: Double = transactionType == .expenses ? 0 : .infinity

        if matchesNothing {
            return #Predicate<Transaction> { _ in false }
        }

        if included.isEmpty {
            if search.isEmpty {
                return #Predicate<Transaction> { transaction in
                    transaction.date >= start && transaction.date < end
                        && transaction.amount > minimumAmount && transaction.amount < maximumAmount
                        && excluded.contains(transaction.category) == false
                }
            }

            return #Predicate<Transaction> { transaction in
                transaction.date >= start && transaction.date < end
                    && transaction.amount > minimumAmount && transaction.amount < maximumAmount
                    && excluded.contains(transaction.category) == false
                    && transaction.title.localizedStandardContains(search)
            }
        }

        if search.isEmpty {
            return #Predicate<Transaction> { transaction in
                transaction.date >= start && transaction.date < end
                    && transaction.amount > minimumAmount && transaction.amount < maximumAmount
                    && included.contains(transaction.category)
            }
        }

        return #Predicate<Transaction> { transaction in
            transaction.date >= start && transaction.date < end
                && transaction.amount > minimumAmount && transaction.amount < maximumAmount
                && included.contains(transaction.category)
                && transaction.title.localizedStandardContains(search)
        }
    }

    @MainActor
    func descriptor(limit: Int? = nil) -> FetchDescriptor<Transaction> {
        var descriptor = FetchDescriptor<Transaction>(
            predicate: predicate,
            sortBy: [SortDescriptor(\Transaction.date, order: .reverse)]
        )
        descriptor.fetchLimit = limit
        return descriptor
    }

}

@Observable
final class FinanceAggregateStore {
    private(set) var aggregates = FinanceAggregates.empty
    private(set) var earliestTransactionDate: Date?
    private(set) var hasLoaded = false

    private var loadedFilter: FinanceTransactionFilter?
    private var loadedRevision = -1
    private var loadedEarliestRevision = -1

    func refreshEarliestTransactionDate(revision: Int, context: ModelContext) {
        guard loadedEarliestRevision != revision else { return }
        loadedEarliestRevision = revision

        var descriptor = FetchDescriptor<Transaction>(sortBy: [SortDescriptor(\Transaction.date, order: .forward)])
        descriptor.fetchLimit = 1
        earliestTransactionDate = (try? context.fetch(descriptor))?.first?.date
    }

    func refresh(filter: FinanceTransactionFilter, interval: DateInterval, revision: Int, context: ModelContext) {
        guard loadedFilter != filter || loadedRevision != revision else { return }
        loadedFilter = filter
        loadedRevision = revision

        var builder = FinanceAggregateBuilder(days: FinanceDayIndex.days(in: interval))

        do {
            try context.enumerate(filter.descriptor(), batchSize: 2000) { transaction in
                builder.add(amount: transaction.amount, date: transaction.date, category: transaction.category)
            }
        } catch {
            aggregates = .empty
            hasLoaded = true
            return
        }

        aggregates = builder.finish()
        hasLoaded = true
    }
}
