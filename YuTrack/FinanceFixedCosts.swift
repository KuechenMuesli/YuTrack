import Foundation

nonisolated enum FinanceFixedCostsHorizonMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case nextIncome
    case dayOfMonth
    case rollingDays

    var id: Self { self }

    var title: String {
        switch self {
        case .nextIncome: String(localized: "Bis zur nächsten Einnahme")
        case .dayOfMonth: String(localized: "Bis Tag im Monat")
        case .rollingDays: String(localized: "Nächste Tage")
        }
    }

    var shortTitle: String {
        switch self {
        case .nextIncome: String(localized: "Nächste Einnahme")
        case .dayOfMonth: String(localized: "Stichtag")
        case .rollingDays: String(localized: "Zeitfenster")
        }
    }
}

nonisolated enum FinanceFixedCostsIncomeSelection: Equatable, Hashable, Sendable {
    case primary
    case any
    case specific(UUID)

    init(rawValue: String) {
        let trimmed = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            self = .primary
        } else if trimmed == "any" {
            self = .any
        } else if let id = UUID(uuidString: trimmed) {
            self = .specific(id)
        } else {
            self = .primary
        }
    }

    var rawValue: String {
        switch self {
        case .primary: ""
        case .any: "any"
        case .specific(let id): id.uuidString
        }
    }
}

nonisolated enum FinanceFixedCostsCalculator {
    enum IntervalUnit: String, CaseIterable, Codable, Sendable {
        case day
        case week
        case month
        case year

        var calendarComponent: Calendar.Component {
            switch self {
            case .day: .day
            case .week: .weekOfYear
            case .month: .month
            case .year: .year
            }
        }

        var approximateDays: Double {
            switch self {
            case .day: 1
            case .week: 7
            case .month: 30.4375
            case .year: 365.25
            }
        }
    }

    enum SourceKind: Equatable, Sendable {
        case recurringTransaction
        case savingsPotPlan(potName: String, potEmoji: String)
        case investmentPlan(investmentName: String, investmentEmoji: String)
    }

    struct Template: Equatable, Identifiable, Sendable {
        let id: UUID
        let title: String
        let amount: Double
        let category: String
        let startDate: Date
        let intervalValue: Int
        let intervalUnit: IntervalUnit
        let isActive: Bool
        let savingsPotID: UUID?
        let isExcluded: Bool
        let sourceKind: SourceKind

        init(
            id: UUID,
            title: String,
            amount: Double,
            category: String,
            startDate: Date,
            intervalValue: Int,
            intervalUnit: IntervalUnit,
            isActive: Bool,
            savingsPotID: UUID?,
            isExcluded: Bool,
            sourceKind: SourceKind = .recurringTransaction
        ) {
            self.id = id
            self.title = title
            self.amount = amount
            self.category = category
            self.startDate = startDate
            self.intervalValue = intervalValue
            self.intervalUnit = intervalUnit
            self.isActive = isActive
            self.savingsPotID = savingsPotID
            self.isExcluded = isExcluded
            self.sourceKind = sourceKind
        }
    }

    struct Configuration: Equatable, Sendable {
        var isEnabled: Bool = true
        var horizonMode: FinanceFixedCostsHorizonMode = .nextIncome
        var cutoffDay: Int = 1
        var rollingDays: Int = 30
        var prorateLongIntervals: Bool = false
        var incomeSelection: FinanceFixedCostsIncomeSelection = .primary

        init(
            isEnabled: Bool = true,
            horizonMode: FinanceFixedCostsHorizonMode = .nextIncome,
            cutoffDay: Int = 1,
            rollingDays: Int = 30,
            prorateLongIntervals: Bool = false,
            incomeSelection: FinanceFixedCostsIncomeSelection = .primary
        ) {
            self.isEnabled = isEnabled
            self.horizonMode = horizonMode
            self.cutoffDay = min(max(cutoffDay, 1), 31)
            self.rollingDays = min(max(rollingDays, 1), 365)
            self.prorateLongIntervals = prorateLongIntervals
            self.incomeSelection = incomeSelection
        }
    }

    enum WindowAnchor: Equatable, Sendable {
        case income(title: String, date: Date)
        case cutoffDay(day: Int, nextCutoffDate: Date, usedAsFallback: Bool)
        case rollingDays(days: Int)
    }

    struct ReservedItem: Equatable, Identifiable, Sendable {
        let id: String
        let templateID: UUID
        let title: String
        let category: String
        let dueDate: Date
        let fullAmount: Double
        let reservedAmount: Double
        let isProrated: Bool
        let accruedSteps: Int?
        let totalSteps: Int?
        let sourceKind: SourceKind

        init(
            id: String,
            templateID: UUID,
            title: String,
            category: String,
            dueDate: Date,
            fullAmount: Double,
            reservedAmount: Double,
            isProrated: Bool,
            accruedSteps: Int?,
            totalSteps: Int?,
            sourceKind: SourceKind = .recurringTransaction
        ) {
            self.id = id
            self.templateID = templateID
            self.title = title
            self.category = category
            self.dueDate = dueDate
            self.fullAmount = fullAmount
            self.reservedAmount = reservedAmount
            self.isProrated = isProrated
            self.accruedSteps = accruedSteps
            self.totalSteps = totalSteps
            self.sourceKind = sourceKind
        }
    }

    struct Result: Equatable, Sendable {
        let isEnabled: Bool
        let today: Date
        let windowEnd: Date
        let anchor: WindowAnchor
        let items: [ReservedItem]
        let totalReserved: Double

        static func empty(today: Date = Date()) -> Result {
            Result(
                isEnabled: false,
                today: today,
                windowEnd: today,
                anchor: .cutoffDay(day: 1, nextCutoffDate: today, usedAsFallback: false),
                items: [],
                totalReserved: 0
            )
        }
    }

    static func occurrenceKey(recurrenceID: UUID, date: Date, calendar: Calendar = .current) -> String {
        let day = calendar.startOfDay(for: date)
        let components = calendar.dateComponents([.year, .month, .day], from: day)
        return "\(recurrenceID.uuidString)|\(components.year ?? 0)-\(components.month ?? 0)-\(components.day ?? 0)"
    }

    static func isLongInterval(value: Int, unit: IntervalUnit) -> Bool {
        guard value > 0 else { return false }
        switch unit {
        case .year:
            return true
        case .month:
            return value > 1
        case .week:
            return value >= 8
        case .day:
            return value > 45
        }
    }

    static func calculate(
        templates: [Template],
        configuration: Configuration,
        bookedOccurrenceKeys: Set<String> = [],
        referenceDate: Date = Date(),
        calendar: Calendar = .current
    ) -> Result {
        let today = calendar.startOfDay(for: referenceDate)
        let resolvedWindow = resolveWindow(
            templates: templates,
            configuration: configuration,
            today: today,
            calendar: calendar
        )

        guard configuration.isEnabled else {
            return Result(
                isEnabled: false,
                today: today,
                windowEnd: resolvedWindow.windowEnd,
                anchor: resolvedWindow.anchor,
                items: [],
                totalReserved: 0
            )
        }

        let eligibleExpenses = templates.filter { template in
            template.isActive
                && template.amount < 0
                && template.intervalValue > 0
                && template.savingsPotID == nil
                && !template.isExcluded
        }

        var reservedItems: [ReservedItem] = []

        for expense in eligibleExpenses {
            let fullExpenseAmount = roundCents(abs(expense.amount))
            guard fullExpenseAmount > 0 else { continue }

            let occurrencesInWindow = occurrences(
                for: expense,
                after: today,
                through: resolvedWindow.windowEnd,
                calendar: calendar
            ).filter { date in
                !bookedOccurrenceKeys.contains(occurrenceKey(recurrenceID: expense.id, date: date, calendar: calendar))
            }

            if !occurrencesInWindow.isEmpty {
                for dueDate in occurrencesInWindow {
                    let key = occurrenceKey(recurrenceID: expense.id, date: dueDate, calendar: calendar)
                    reservedItems.append(
                        ReservedItem(
                            id: key,
                            templateID: expense.id,
                            title: expense.title,
                            category: expense.category,
                            dueDate: dueDate,
                            fullAmount: fullExpenseAmount,
                            reservedAmount: fullExpenseAmount,
                            isProrated: false,
                            accruedSteps: nil,
                            totalSteps: nil,
                            sourceKind: expense.sourceKind
                        )
                    )
                }
            } else if configuration.prorateLongIntervals,
                      isLongInterval(value: expense.intervalValue, unit: expense.intervalUnit),
                      let nextDue = nextUnbookedOccurrence(
                          for: expense,
                          after: resolvedWindow.windowEnd,
                          bookedOccurrenceKeys: bookedOccurrenceKeys,
                          calendar: calendar
                      ) {
                if let prorated = proratedReservation(
                    for: expense,
                    fullAmount: fullExpenseAmount,
                    nextDueDate: nextDue,
                    windowEnd: resolvedWindow.windowEnd,
                    calendar: calendar
                ), prorated.reservedAmount > 0 {
                    reservedItems.append(prorated)
                }
            }
        }

        reservedItems.sort { lhs, rhs in
            if lhs.isProrated != rhs.isProrated {
                return !lhs.isProrated
            }
            if lhs.dueDate != rhs.dueDate {
                return lhs.dueDate < rhs.dueDate
            }
            if lhs.reservedAmount != rhs.reservedAmount {
                return lhs.reservedAmount > rhs.reservedAmount
            }
            return lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending
        }

        let totalReserved = roundCents(reservedItems.reduce(0) { $0 + $1.reservedAmount })

        return Result(
            isEnabled: true,
            today: today,
            windowEnd: resolvedWindow.windowEnd,
            anchor: resolvedWindow.anchor,
            items: reservedItems,
            totalReserved: totalReserved
        )
    }

    private static func resolveWindow(
        templates: [Template],
        configuration: Configuration,
        today: Date,
        calendar: Calendar
    ) -> (windowEnd: Date, anchor: WindowAnchor) {
        switch configuration.horizonMode {
        case .nextIncome:
            if let matchedIncome = resolveNextIncome(
                templates: templates,
                selection: configuration.incomeSelection,
                after: today,
                calendar: calendar
            ) {
                let dayBeforeIncome = calendar.date(byAdding: .day, value: -1, to: matchedIncome.date) ?? today
                let windowEnd = max(today, calendar.startOfDay(for: dayBeforeIncome))
                return (windowEnd, .income(title: matchedIncome.title, date: matchedIncome.date))
            }
            let nextCutoff = nextCutoffDate(dayOfMonth: configuration.cutoffDay, after: today, calendar: calendar)
            let dayBeforeCutoff = calendar.date(byAdding: .day, value: -1, to: nextCutoff) ?? today
            return (
                max(today, calendar.startOfDay(for: dayBeforeCutoff)),
                .cutoffDay(day: configuration.cutoffDay, nextCutoffDate: nextCutoff, usedAsFallback: true)
            )

        case .dayOfMonth:
            let nextCutoff = nextCutoffDate(dayOfMonth: configuration.cutoffDay, after: today, calendar: calendar)
            let dayBeforeCutoff = calendar.date(byAdding: .day, value: -1, to: nextCutoff) ?? today
            return (
                max(today, calendar.startOfDay(for: dayBeforeCutoff)),
                .cutoffDay(day: configuration.cutoffDay, nextCutoffDate: nextCutoff, usedAsFallback: false)
            )

        case .rollingDays:
            let end = calendar.date(byAdding: .day, value: configuration.rollingDays, to: today) ?? today
            return (calendar.startOfDay(for: end), .rollingDays(days: configuration.rollingDays))
        }
    }

    private static func resolveNextIncome(
        templates: [Template],
        selection: FinanceFixedCostsIncomeSelection,
        after today: Date,
        calendar: Calendar
    ) -> (title: String, date: Date)? {
        let activeIncomes = templates.filter { $0.isActive && $0.amount > 0 && $0.intervalValue > 0 }
        guard !activeIncomes.isEmpty else { return nil }

        let candidates: [(template: Template, nextDate: Date)] = activeIncomes.compactMap { income in
            guard let next = nextOccurrence(for: income, strictlyAfter: today, calendar: calendar) else {
                return nil
            }
            return (income, next)
        }
        guard !candidates.isEmpty else { return nil }

        switch selection {
        case .specific(let id):
            if let match = candidates.first(where: { $0.template.id == id }) {
                return (match.template.title, match.nextDate)
            }
            return pickPrimaryIncome(from: candidates)

        case .any:
            let earliest = candidates.min { lhs, rhs in
                if lhs.nextDate != rhs.nextDate { return lhs.nextDate < rhs.nextDate }
                return lhs.template.amount > rhs.template.amount
            }
            return earliest.map { ($0.template.title, $0.nextDate) }

        case .primary:
            return pickPrimaryIncome(from: candidates)
        }
    }

    private static func pickPrimaryIncome(
        from candidates: [(template: Template, nextDate: Date)]
    ) -> (title: String, date: Date)? {
        let chosen = candidates.max { lhs, rhs in
            let lhsMonthly = monthlyEquivalent(of: lhs.template)
            let rhsMonthly = monthlyEquivalent(of: rhs.template)
            if abs(lhsMonthly - rhsMonthly) > 0.01 {
                return lhsMonthly < rhsMonthly
            }
            return lhs.nextDate > rhs.nextDate
        }
        return chosen.map { ($0.template.title, $0.nextDate) }
    }

    private static func monthlyEquivalent(of template: Template) -> Double {
        let cycleDays = max(1.0, Double(template.intervalValue) * template.intervalUnit.approximateDays)
        return template.amount * (30.4375 / cycleDays)
    }

    static func nextCutoffDate(dayOfMonth: Int, after today: Date, calendar: Calendar = .current) -> Date {
        let clampedTarget = min(max(dayOfMonth, 1), 31)
        let components = calendar.dateComponents([.year, .month], from: today)

        for monthOffset in 0...2 {
            guard let monthAnchor = calendar.date(from: components),
                  let targetMonth = calendar.date(byAdding: .month, value: monthOffset, to: monthAnchor),
                  let dayRange = calendar.range(of: .day, in: .month, for: targetMonth)
            else { continue }

            var targetComponents = calendar.dateComponents([.year, .month], from: targetMonth)
            targetComponents.day = min(clampedTarget, dayRange.count)

            if let candidate = calendar.date(from: targetComponents) {
                let normalized = calendar.startOfDay(for: candidate)
                if normalized > today {
                    return normalized
                }
            }
        }

        return calendar.date(byAdding: .month, value: 1, to: today) ?? today
    }

    static func nextOccurrence(
        for template: Template,
        strictlyAfter referenceDate: Date,
        calendar: Calendar = .current
    ) -> Date? {
        guard template.intervalValue > 0 else { return nil }
        let afterDay = calendar.startOfDay(for: referenceDate)
        var cursor = calendar.startOfDay(for: template.startDate)

        var safetyCounter = 0
        while cursor <= afterDay {
            safetyCounter += 1
            if safetyCounter > 20_000 { return nil }
            guard let following = calendar.date(
                byAdding: template.intervalUnit.calendarComponent,
                value: template.intervalValue,
                to: cursor
            ) else {
                return nil
            }
            let nextDay = calendar.startOfDay(for: following)
            if nextDay <= cursor { return nil }
            cursor = nextDay
        }

        return cursor
    }

    private static func nextUnbookedOccurrence(
        for template: Template,
        after referenceDate: Date,
        bookedOccurrenceKeys: Set<String>,
        calendar: Calendar
    ) -> Date? {
        var searchAfter = referenceDate
        for _ in 0..<24 {
            guard let candidate = nextOccurrence(for: template, strictlyAfter: searchAfter, calendar: calendar) else {
                return nil
            }
            let key = occurrenceKey(recurrenceID: template.id, date: candidate, calendar: calendar)
            if !bookedOccurrenceKeys.contains(key) {
                return candidate
            }
            searchAfter = candidate
        }
        return nil
    }

    static func occurrences(
        for template: Template,
        after startExclusive: Date,
        through endInclusive: Date,
        calendar: Calendar = .current
    ) -> [Date] {
        let afterDay = calendar.startOfDay(for: startExclusive)
        let endDay = calendar.startOfDay(for: endInclusive)
        guard endDay > afterDay, template.intervalValue > 0 else { return [] }

        guard var cursor = nextOccurrence(for: template, strictlyAfter: afterDay, calendar: calendar) else {
            return []
        }

        var dates: [Date] = []
        var safetyCounter = 0
        while cursor <= endDay {
            safetyCounter += 1
            if safetyCounter > 2_000 { break }
            dates.append(cursor)
            guard let following = calendar.date(
                byAdding: template.intervalUnit.calendarComponent,
                value: template.intervalValue,
                to: cursor
            ) else {
                break
            }
            let nextDay = calendar.startOfDay(for: following)
            if nextDay <= cursor { break }
            cursor = nextDay
        }

        return dates
    }

    private static func proratedReservation(
        for template: Template,
        fullAmount: Double,
        nextDueDate: Date,
        windowEnd: Date,
        calendar: Calendar
    ) -> ReservedItem? {
        switch template.intervalUnit {
        case .month, .year:
            let totalMonths = template.intervalUnit == .year
                ? template.intervalValue * 12
                : template.intervalValue
            guard totalMonths > 1 else { return nil }

            var monthsRemaining = 0
            for step in 0..<totalMonths {
                guard let milestone = calendar.date(byAdding: .month, value: -step, to: nextDueDate) else {
                    break
                }
                if calendar.startOfDay(for: milestone) > windowEnd {
                    monthsRemaining += 1
                } else {
                    break
                }
            }

            let accruedMonths = max(0, min(totalMonths, totalMonths - monthsRemaining))
            guard accruedMonths > 0 else { return nil }

            let reserved = roundCents(fullAmount * Double(accruedMonths) / Double(totalMonths))
            return ReservedItem(
                id: "prorated|\(occurrenceKey(recurrenceID: template.id, date: nextDueDate, calendar: calendar))",
                templateID: template.id,
                title: template.title,
                category: template.category,
                dueDate: nextDueDate,
                fullAmount: fullAmount,
                reservedAmount: reserved,
                isProrated: true,
                accruedSteps: accruedMonths,
                totalSteps: totalMonths,
                sourceKind: template.sourceKind
            )

        case .week, .day:
            let stepComponent = template.intervalUnit.calendarComponent
            guard let cycleStart = calendar.date(
                byAdding: stepComponent,
                value: -template.intervalValue,
                to: nextDueDate
            ) else {
                return nil
            }
            let normalizedStart = calendar.startOfDay(for: cycleStart)
            let totalDays = calendar.dateComponents([.day], from: normalizedStart, to: nextDueDate).day ?? 0
            guard totalDays > 1 else { return nil }

            let elapsedDays = calendar.dateComponents([.day], from: normalizedStart, to: windowEnd).day ?? 0
            let clampedElapsed = max(0, min(totalDays, elapsedDays))
            guard clampedElapsed > 0 else { return nil }

            let reserved = roundCents(fullAmount * Double(clampedElapsed) / Double(totalDays))
            return ReservedItem(
                id: "prorated|\(occurrenceKey(recurrenceID: template.id, date: nextDueDate, calendar: calendar))",
                templateID: template.id,
                title: template.title,
                category: template.category,
                dueDate: nextDueDate,
                fullAmount: fullAmount,
                reservedAmount: reserved,
                isProrated: true,
                accruedSteps: nil,
                totalSteps: nil,
                sourceKind: template.sourceKind
            )
        }
    }

    private static func roundCents(_ value: Double) -> Double {
        (value * 100).rounded() / 100
    }
}
