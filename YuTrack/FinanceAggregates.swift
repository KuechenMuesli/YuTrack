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

    // Der Rueckweg -- fuer die Prognose, die in Tagesnummern rechnet und in Daten zeichnet.
    // Gegenstueck zu `index(for:timeZone:)` und mit derselben Annahme.
    static func date(forIndex index: Int, timeZone: TimeZone) -> Date {
        let localSeconds = Double(index) * secondsPerDay
        let candidate = Date(timeIntervalSinceReferenceDate: localSeconds)
        return Date(timeIntervalSinceReferenceDate: localSeconds - Double(timeZone.secondsFromGMT(for: candidate)))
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
    let fixedExpenses: Double
    var regularExpenses: Double = 0

    var id: Date { date }
    var balance: Double { income - expenses }
    var variableExpenses: Double { max(expenses - fixedExpenses - regularExpenses, 0) }
}

nonisolated enum FinanceBalanceGranularity {
    case day
    case week
    case month

    /// Die Balken sollen den gewählten Zeitraum abbilden, nicht eine feste Einheit: eine Woche als
    /// Wochenbalken wäre eine einzige Säule, ein Jahr als Tagesbalken unlesbar.
    static func forDayCount(_ dayCount: Int) -> Self {
        if dayCount > 70 { return .month }
        if dayCount > 16 { return .week }
        return .day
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
        var fixedExpenses: Double = 0
        var regularExpenses: Double = 0

        for point in points {
            if point.date >= bucketEnd {
                result.append(
                    FinanceBalanceBucket(
                        start: bucketStart,
                        end: bucketEnd,
                        income: income,
                        expenses: expenses,
                        fixedExpenses: fixedExpenses,
                        regularExpenses: regularExpenses,
                        granularity: self
                    )
                )
                bucketStart = start(for: point.date, calendar: calendar)
                bucketEnd = end(for: bucketStart, calendar: calendar)
                income = 0
                expenses = 0
                fixedExpenses = 0
                regularExpenses = 0
            }

            income += point.income
            expenses += point.expenses
            fixedExpenses += point.fixedExpenses
            regularExpenses += point.regularExpenses
        }

        result.append(
            FinanceBalanceBucket(
                start: bucketStart,
                end: bucketEnd,
                income: income,
                expenses: expenses,
                fixedExpenses: fixedExpenses,
                regularExpenses: regularExpenses,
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
    let fixedExpenses: Double
    var regularExpenses: Double = 0
    let granularity: FinanceBalanceGranularity

    var id: Date { start }
    var variableExpenses: Double { max(expenses - fixedExpenses - regularExpenses, 0) }

    var shortLabel: String {
        switch granularity {
        case .day:
            return start.formatted(DateDisplay.styled(.dateTime.day().month(.twoDigits)))
        case .week:
            return String(localized: "KW \(Calendar.current.component(.weekOfYear, from: start))")
        case .month:
            return start.formatted(DateDisplay.styled(.dateTime.month(.abbreviated).year(.twoDigits)))
        }
    }

    var title: String {
        switch granularity {
        case .day:
            return start.formatted(DateDisplay.styled(.dateTime.day().month(.wide).year()))
        case .week:
            let weekOfYear = Calendar.current.component(.weekOfYear, from: start)
            return String(localized: "KW \(weekOfYear) · ab \(start.formatted(DateDisplay.styled(.dateTime.day().month())))")
        case .month:
            return start.formatted(DateDisplay.styled(.dateTime.month(.wide).year()))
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
                    expenses: bucket.reduce(0) { $0 + $1.expenses },
                    fixedExpenses: bucket.reduce(0) { $0 + $1.fixedExpenses },
                    regularExpenses: bucket.reduce(0) { $0 + $1.regularExpenses }
                )
            )
            index = upperBound
        }

        return result
    }
}

nonisolated struct FinanceChartDateSelection: Hashable, Sendable {
    let interval: DateInterval
    let label: String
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
    var fixedExpenses: Double = 0
    var regularExpenses: Double = 0
    var categoryTotals: [String: FinanceCategoryTotals] = [:]
    var dailyPoints: [FinanceDailyPoint] = []
    var trendPoints: [FinanceDailyPoint] = []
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

    var variableExpenses: Double { max(expenses - fixedExpenses - regularExpenses, 0) }


    var fixedExpenseShare: Double {
        guard expenses > 0 else { return 0 }
        return fixedExpenses / expenses
    }


    static let empty = FinanceAggregates()

    func bucketSelection(at date: Date) -> FinanceChartDateSelection? {
        guard let bucket = balanceBuckets.first(where: { $0.start <= date && date < $0.end }) else { return nil }
        return FinanceChartDateSelection(
            interval: DateInterval(start: bucket.start, end: bucket.end),
            label: bucket.title
        )
    }

    /// Über 180 Tage sind die Trendpunkte zusammengefasst; ein Punkt deckt dann die Tage seit dem
    /// vorherigen Punkt ab, sonst genau einen Tag.
    func trendSelection(at date: Date, periodStart: Date, calendar: Calendar = .current) -> FinanceChartDateSelection? {
        guard let index = trendPoints.indices.min(by: {
            abs(trendPoints[$0].date.timeIntervalSince(date)) < abs(trendPoints[$1].date.timeIntervalSince(date))
        }) else { return nil }

        let lastDay = calendar.startOfDay(for: trendPoints[index].date)
        let end = calendar.date(byAdding: .day, value: 1, to: lastDay) ?? lastDay
        let previousEnd = index > 0
            ? calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: trendPoints[index - 1].date))
            : calendar.startOfDay(for: periodStart)
        let start = min(previousEnd ?? lastDay, lastDay)

        return FinanceChartDateSelection(
            interval: DateInterval(start: start, end: end),
            label: start == lastDay
                ? lastDay.formatted(DateDisplay.styled(.dateTime.day().month().year()))
                : "\(start.formatted(DateDisplay.styled(.dateTime.day().month()))) – \(lastDay.formatted(DateDisplay.styled(.dateTime.day().month().year())))"
        )
    }
}

nonisolated struct FinanceAggregateBuilder {
    private let days: [Date]
    private let timeZone: TimeZone
    private let baseDayIndex: Int

    private var transactionCount = 0
    private var income: Double = 0
    private var expenses: Double = 0
    private var fixedExpenses: Double = 0
    private var regularExpenses: Double = 0
    private var categoryTotals: [String: FinanceCategoryTotals] = [:]
    private var dailyIncome: [Double]
    private var dailyExpenses: [Double]
    private var dailyFixedExpenses: [Double]
    private var dailyRegularExpenses: [Double]

    init(days: [Date], timeZone: TimeZone = .current) {
        self.days = days
        self.timeZone = timeZone
        self.baseDayIndex = days.first.map { FinanceDayIndex.index(for: $0, timeZone: timeZone) } ?? 0
        self.dailyIncome = Array(repeating: 0, count: days.count)
        self.dailyExpenses = Array(repeating: 0, count: days.count)
        self.dailyFixedExpenses = Array(repeating: 0, count: days.count)
        self.dailyRegularExpenses = Array(repeating: 0, count: days.count)
    }

    mutating func add(amount: Double, date: Date, category: String, kind: FinanceExpenseKind) {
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
            switch kind {
            case .fixed:
                fixedExpenses += magnitude
                if dailyFixedExpenses.indices.contains(slot) {
                    dailyFixedExpenses[slot] += magnitude
                }
            case .regular:
                regularExpenses += magnitude
                if dailyRegularExpenses.indices.contains(slot) {
                    dailyRegularExpenses[slot] += magnitude
                }
            case .variable:
                break
            }
        }

        categoryTotals[category] = totals
    }

    func finish() -> FinanceAggregates {
        let points = days.indices.map { index in
            FinanceDailyPoint(
                date: days[index],
                income: dailyIncome[index],
                expenses: dailyExpenses[index],
                fixedExpenses: dailyFixedExpenses[index],
                regularExpenses: dailyRegularExpenses[index]
            )
        }

        let granularity = FinanceBalanceGranularity.forDayCount(points.count)

        return FinanceAggregates(
            transactionCount: transactionCount,
            income: income,
            expenses: expenses,
            fixedExpenses: fixedExpenses,
            regularExpenses: regularExpenses,
            categoryTotals: categoryTotals,
            dailyPoints: points,
            trendPoints: FinanceTrendResolution.downsampled(points),
            balanceBuckets: granularity.buckets(from: points),
            balanceGranularity: granularity
        )
    }
}

// Welche Seite das Kreisdiagramm zeigt -- und, solange sie gewaehlt ist, worauf die Buchungsliste
// eingeschraenkt wird. Kein Wert bedeutet: Ausgaben im Diagramm, aber kein Filter auf der Liste.
nonisolated enum FinanceCategorySide: Hashable, Sendable {
    case expenses
    case income

    func amount(in totals: FinanceCategoryTotals) -> Double {
        switch self {
        case .expenses: totals.expenses
        case .income: totals.income
        }
    }

    var title: String {
        switch self {
        case .expenses: String(localized: "Ausgaben")
        case .income: String(localized: "Einnahmen")
        }
    }

    var chartTitle: LocalizedStringResource {
        switch self {
        case .expenses: "Ausgaben nach Kategorie"
        case .income: "Einnahmen nach Kategorie"
        }
    }

    var emptyTitle: LocalizedStringResource {
        switch self {
        case .expenses: "Keine Ausgaben"
        case .income: "Keine Einnahmen"
        }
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
    // Tags stehen bewusst nicht im Praedikat -- siehe `FinanceTagFilter`.
    var includedTags: [String] = []
    var excludedTags: [String] = []
    var selectedCategory: String?
    var selectedInterval: DateInterval?
    var selectedSide: FinanceCategorySide?
    var requiresReceipt = false

    // Die Diagramme laufen über diesen Filter. Was der Nutzer *im* Diagramm auswählt, darf hier
    // nicht ankommen -- sonst schrumpft die Datenquelle auf die eigene Auswahl zusammen.
    var withoutChartSelection: FinanceTransactionFilter {
        var copy = self
        copy.selectedCategory = nil
        copy.selectedInterval = nil
        copy.selectedSide = nil
        return copy
    }

    var effectiveStartDate: Date {
        guard let selectedInterval else { return startDate }
        return max(startDate, selectedInterval.start)
    }

    var effectiveEndDate: Date {
        guard let selectedInterval else { return endDate }
        return min(endDate, selectedInterval.end)
    }

    private var effectiveIncludedCategories: [String] {
        guard let selectedCategory else { return includedCategories }
        return [selectedCategory]
    }

    private var matchesNothing: Bool {
        if effectiveStartDate >= effectiveEndDate { return true }
        guard let selectedCategory else { return false }
        return excludedCategories.contains(selectedCategory)
    }

    // Nicht zu einem #Predicate zusammenfassen: ab sieben Termen bricht der Typechecker ab.
    // Die Ausschlussliste entfällt, sobald eine Einschlussliste greift – eine Kategorie kann in
    // `categoryStates` nie beides zugleich sein.
    //
    // **Die Suche steht nicht mehr hier drin.** Sie soll Titel, Notizen *und* Tags treffen, und
    // das waeren drei Terme statt einem -- der Typechecker macht das nicht mit. Sie laeuft
    // deshalb wie der Beleg-Filter neben dem Praedikat (`includes`), und der groesste Zweig hier
    // ist dadurch von sechs auf fuenf Terme geschrumpft.
    @MainActor
    var predicate: Predicate<Transaction> {
        let start: Date = effectiveStartDate
        let end: Date = effectiveEndDate
        let included: [String] = effectiveIncludedCategories
        let excluded: [String] = excludedCategories
        let minimumAmount: Double = transactionType == .income || selectedSide == .income ? 0 : -.infinity
        let maximumAmount: Double = transactionType == .expenses || selectedSide == .expenses ? 0 : .infinity

        if matchesNothing {
            return #Predicate<Transaction> { _ in false }
        }

        if included.isEmpty {
            return #Predicate<Transaction> { transaction in
                transaction.date >= start && transaction.date < end
                    && transaction.amount > minimumAmount && transaction.amount < maximumAmount
                    && excluded.contains(transaction.category) == false
            }
        }

        return #Predicate<Transaction> { transaction in
            transaction.date >= start && transaction.date < end
                && transaction.amount > minimumAmount && transaction.amount < maximumAmount
                && included.contains(transaction.category)
        }
    }

    // Der Beleg-Filter steht bewusst **neben** dem Praedikat und nicht darin: dessen groesster
    // Zweig liegt schon bei sechs Termen, und ab sieben bricht der Typechecker ab. Wer die
    // Buchungen dieses Filters durchgeht, fragt deshalb zusaetzlich hier nach -- die Regel steht
    // an einer Stelle, auch wenn sie an zwei Stellen angewandt wird.
    @MainActor
    func includes(_ transaction: Transaction) -> Bool {
        if requiresReceipt, transaction.attachmentsValue?.isEmpty ?? true { return false }
        guard FinanceTagFilter.matches(
            tagsRaw: transaction.tagsRaw,
            included: includedTags,
            excluded: excludedTags
        ) else { return false }
        return FinanceTransactionSearch.matches(
            searchText,
            title: transaction.title,
            category: transaction.category,
            notes: transaction.notes,
            tagsRaw: transaction.tagsRaw
        )
    }

    // Ob die Abfrage allein schon alles beantwortet -- dann braucht keine Liste nachzufiltern und
    // keine Seite nachzuladen.
    var needsPostFilter: Bool {
        requiresReceipt
            || !includedTags.isEmpty
            || !excludedTags.isEmpty
            || !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    @MainActor
    func descriptor(limit: Int? = nil, sort: FinanceTransactionSort = .default) -> FetchDescriptor<Transaction> {
        var descriptor = FetchDescriptor<Transaction>(
            predicate: predicate,
            sortBy: sort.sortDescriptors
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
    private(set) var matchingTransactionCount = 0
    private(set) var totalTransactionsSum: Double = 0
    private(set) var savingsPotTransactionSums: [UUID: Double] = [:]
    private(set) var savingsPotTransferSums: [UUID: Double] = [:]
    private(set) var investmentNetOutflow: Double = 0
    private(set) var investmentEntriesByID: [UUID: [FinanceInvestmentCalculator.Entry]] = [:]
    private(set) var bookedRecurringOccurrenceKeys: Set<String> = []

    private var loadedFilter: FinanceTransactionFilter?
    private var loadedRevision = -1
    private var loadedEarliestRevision = -1
    private var loadedBalanceRevision = -1
    private var countedFilter: FinanceTransactionFilter?
    private var countedRevision = -1
    private(set) var regularTitles: Set<String> = []
    private var detectedWindowStart: Date?
    private var detectedRevision = -1

    // Die Aggregate kennen die Diagramm-Auswahl bewusst nicht, liefern also auch keine Anzahl für
    // die gefilterte Liste. Die kommt deshalb direkt aus dem Store.
    func refreshMatchingCount(filter: FinanceTransactionFilter, revision: Int, context: ModelContext) {
        guard countedFilter != filter || countedRevision != revision else { return }
        countedFilter = filter
        countedRevision = revision
        guard filter.needsPostFilter else {
            matchingTransactionCount = (try? context.fetchCount(filter.descriptor())) ?? 0
            return
        }

        var count = 0
        try? context.enumerate(filter.descriptor(), batchSize: 2000) { transaction in
            if filter.includes(transaction) { count += 1 }
        }
        matchingTransactionCount = count
    }

    func refreshEarliestTransactionDate(revision: Int, context: ModelContext) {
        guard loadedEarliestRevision != revision else { return }
        loadedEarliestRevision = revision

        var descriptor = FetchDescriptor<Transaction>(sortBy: [SortDescriptor(\Transaction.date, order: .forward)])
        descriptor.fetchLimit = 1
        earliestTransactionDate = (try? context.fetch(descriptor))?.first?.date
    }

    func refreshAccountBalances(revision: Int, context: ModelContext) {
        guard loadedBalanceRevision != revision else { return }
        loadedBalanceRevision = revision

        var totalSum = 0.0
        var potSums: [UUID: Double] = [:]
        var potTransfers: [UUID: Double] = [:]
        var invOutflow = 0.0
        var invEntries: [UUID: [FinanceInvestmentCalculator.Entry]] = [:]
        var bookedKeys: Set<String> = []
        let calendar = Calendar.current
        let startOfToday = calendar.startOfDay(for: Date())
        let descriptor = FetchDescriptor<Transaction>(predicate: #Predicate { !$0.needsReview })

        try? context.enumerate(descriptor, batchSize: 2000) { transaction in
            totalSum += transaction.amount
            if let potID = transaction.savingsPotID {
                potSums[potID, default: 0] += transaction.amount
            }
            if let recurrenceID = transaction.recurrenceID, transaction.date > startOfToday {
                bookedKeys.insert(
                    FinanceFixedCostsCalculator.occurrenceKey(
                        recurrenceID: recurrenceID,
                        date: transaction.date,
                        calendar: calendar
                    )
                )
            }
        }

        let transferDescriptor = FetchDescriptor<FinanceSavingsPotTransfer>()
        for transfer in (try? context.fetch(transferDescriptor)) ?? [] {
            potTransfers[transfer.potID, default: 0] += transfer.amount
            if let planID = transfer.planID, transfer.date > startOfToday {
                bookedKeys.insert(
                    FinanceFixedCostsCalculator.occurrenceKey(
                        recurrenceID: planID,
                        date: transfer.date,
                        calendar: calendar
                    )
                )
            }
        }

        let investmentEntryDescriptor = FetchDescriptor<FinanceInvestmentEntry>()
        for entry in (try? context.fetch(investmentEntryDescriptor)) ?? [] {
            invOutflow += entry.amount
            invEntries[entry.investmentID, default: []].append(
                FinanceInvestmentCalculator.Entry(
                    investmentID: entry.investmentID,
                    amount: entry.amount
                )
            )
            if let planID = entry.planID, entry.date > startOfToday {
                bookedKeys.insert(
                    FinanceFixedCostsCalculator.occurrenceKey(
                        recurrenceID: planID,
                        date: entry.date,
                        calendar: calendar
                    )
                )
            }
        }

        totalTransactionsSum = totalSum
        savingsPotTransactionSums = potSums
        savingsPotTransferSums = potTransfers
        investmentNetOutflow = invOutflow
        investmentEntriesByID = invEntries
        bookedRecurringOccurrenceKeys = bookedKeys
    }

    func refresh(filter: FinanceTransactionFilter, interval: DateInterval, revision: Int, context: ModelContext) {
        guard loadedFilter != filter || loadedRevision != revision else { return }
        loadedFilter = filter
        loadedRevision = revision

        var builder = FinanceAggregateBuilder(days: FinanceDayIndex.days(in: interval))
        let regularTitles = refreshRegularTitles(until: interval.end, revision: revision, context: context)

        do {
            try context.enumerate(filter.descriptor(), batchSize: 2000) { transaction in
                guard filter.includes(transaction) else { return }
                builder.add(
                    amount: transaction.amount,
                    date: transaction.date,
                    category: transaction.category,
                    kind: FinanceRecurrenceDetector.kind(
                        isRecurring: transaction.recurrenceID != nil,
                        normalizedTitle: FinanceCategoryResolver.normalized(transaction.title),
                        regularTitles: regularTitles
                    )
                )
            }
        } catch {
            aggregates = .empty
            hasLoaded = true
            return
        }

        aggregates = builder.finish()
        hasLoaded = true
    }

    // Ob eine Buchung regelmaessig ist, haengt an ihrem Verlauf, nicht am gewaehlten Zeitraum --
    // sonst wechselt dieselbe Buchung die Gruppe, nur weil man von "30 Tage" auf "Jahr" umstellt.
    // Erkannt wird deshalb ueber ein festes Fenster und ohne die Filter des Nutzers.
    private func refreshRegularTitles(until end: Date, revision: Int, context: ModelContext) -> Set<String> {
        let windowStart = Calendar.current.date(
            byAdding: .day,
            value: -FinanceRecurrenceDetector.lookbackDays,
            to: end
        ) ?? end

        guard detectedWindowStart != windowStart || detectedRevision != revision else {
            return regularTitles
        }
        detectedWindowStart = windowStart
        detectedRevision = revision

        var samples: [FinanceRecurrenceSample] = []
        let descriptor = FetchDescriptor<Transaction>(
            predicate: #Predicate { $0.date >= windowStart && $0.date < end && $0.amount < 0 }
        )

        do {
            try context.enumerate(descriptor, batchSize: 2000) { transaction in
                guard transaction.recurrenceID == nil else { return }
                samples.append(
                    FinanceRecurrenceSample(
                        normalizedTitle: FinanceCategoryResolver.normalized(transaction.title),
                        dayIndex: FinanceDayIndex.index(for: transaction.date, timeZone: .current)
                    )
                )
            }
        } catch {
            regularTitles = []
            return regularTitles
        }

        regularTitles = FinanceRecurrenceDetector.regularTitles(from: samples)
        return regularTitles
    }
}
