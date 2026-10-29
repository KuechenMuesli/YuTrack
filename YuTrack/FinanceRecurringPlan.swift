import CryptoKit
import Foundation
import SwiftData

nonisolated enum FinanceRecurringPlanTargetKind: String, CaseIterable, Codable, Sendable {
    case savingsPot
    case investment
}

@Model
final class FinanceRecurringPlan {
    var id: UUID = UUID()
    var targetKindRaw: String = "savingsPot"
    var targetID: UUID = UUID()
    var title: String = ""
    var amount: Double = 0
    var startDate: Date = Date()
    var intervalValue: Int = 1
    var intervalUnitRawValue: String = "month"
    var isActive: Bool = true
    var excludedFromFixedCosts: Bool = false
    var createdAt: Date = Date()

    init(
        targetKind: FinanceRecurringPlanTargetKind,
        targetID: UUID,
        title: String,
        amount: Double,
        startDate: Date,
        intervalValue: Int = 1,
        intervalUnit: RecurringTransactionIntervalUnit = .month,
        isActive: Bool = true,
        excludedFromFixedCosts: Bool = false,
        createdAt: Date = Date()
    ) {
        self.targetKindRaw = targetKind.rawValue
        self.targetID = targetID
        self.title = title
        self.amount = abs(amount)
        self.startDate = startDate
        self.intervalValue = max(1, intervalValue)
        self.intervalUnitRawValue = intervalUnit.rawValue
        self.isActive = isActive
        self.excludedFromFixedCosts = excludedFromFixedCosts
        self.createdAt = createdAt
    }

    var targetKind: FinanceRecurringPlanTargetKind {
        get { FinanceRecurringPlanTargetKind(rawValue: targetKindRaw) ?? .savingsPot }
        set { targetKindRaw = newValue.rawValue }
    }

    var intervalUnit: RecurringTransactionIntervalUnit {
        get { RecurringTransactionIntervalUnit(rawValue: intervalUnitRawValue) ?? .month }
        set { intervalUnitRawValue = newValue.rawValue }
    }

    var recurrenceDescription: String {
        if intervalValue == 1 {
            intervalUnit.singularTitle
        } else {
            String(localized: "Alle \(intervalValue) \(intervalUnit.title)")
        }
    }

    func displayTitle(fallbackTargetName: String) -> String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return fallbackTargetName }
        return trimmed
    }

    func fixedCostsTemplate(
        savingsPots: [FinanceSavingsPot],
        investments: [FinanceInvestment]
    ) -> FinanceFixedCostsCalculator.Template? {
        guard amount > 0 else { return nil }
        let calcUnit = FinanceFixedCostsCalculator.IntervalUnit(rawValue: intervalUnitRawValue) ?? .month

        switch targetKind {
        case .savingsPot:
            guard let pot = savingsPots.first(where: { $0.id == targetID }) else { return nil }
            let emoji = pot.emoji.isEmpty ? "🐷" : pot.emoji
            return FinanceFixedCostsCalculator.Template(
                id: id,
                title: displayTitle(fallbackTargetName: pot.name),
                amount: -abs(amount),
                category: "",
                startDate: startDate,
                intervalValue: intervalValue,
                intervalUnit: calcUnit,
                isActive: isActive,
                savingsPotID: nil,
                isExcluded: excludedFromFixedCosts,
                sourceKind: .savingsPotPlan(potName: pot.name, potEmoji: emoji)
            )

        case .investment:
            guard let investment = investments.first(where: { $0.id == targetID }) else { return nil }
            let emoji = investment.emoji.isEmpty ? "📈" : investment.emoji
            return FinanceFixedCostsCalculator.Template(
                id: id,
                title: displayTitle(fallbackTargetName: investment.name),
                amount: -abs(amount),
                category: "",
                startDate: startDate,
                intervalValue: intervalValue,
                intervalUnit: calcUnit,
                isActive: isActive,
                savingsPotID: nil,
                isExcluded: excludedFromFixedCosts,
                sourceKind: .investmentPlan(investmentName: investment.name, investmentEmoji: emoji)
            )
        }
    }
}

struct FinanceRecurringPlanService {
    private let calendar = Calendar.current

    @discardableResult
    func materializeDuePlans(
        in modelContext: ModelContext,
        through endDate: Date = Date()
    ) -> Bool {
        let plans = (try? modelContext.fetch(FetchDescriptor<FinanceRecurringPlan>())) ?? []
        let activePlans = plans.filter { $0.isActive && $0.amount > 0 && $0.intervalValue > 0 }
        guard !activePlans.isEmpty else { return false }

        let pots = (try? modelContext.fetch(FetchDescriptor<FinanceSavingsPot>())) ?? []
        let investments = (try? modelContext.fetch(FetchDescriptor<FinanceInvestment>())) ?? []
        let potNamesByID = Dictionary(pots.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        let investmentNamesByID = Dictionary(investments.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })

        let existingPotTransfers = (try? modelContext.fetch(
            FetchDescriptor<FinanceSavingsPotTransfer>(predicate: #Predicate { $0.planID != nil })
        )) ?? []
        let existingInvestmentEntries = (try? modelContext.fetch(
            FetchDescriptor<FinanceInvestmentEntry>(predicate: #Predicate { $0.planID != nil })
        )) ?? []

        var insertedKeys = Set<String>()
        for transfer in existingPotTransfers {
            if let planID = transfer.planID {
                insertedKeys.insert(
                    FinanceFixedCostsCalculator.occurrenceKey(
                        recurrenceID: planID,
                        date: transfer.date,
                        calendar: calendar
                    )
                )
            }
        }
        for entry in existingInvestmentEntries {
            if let planID = entry.planID {
                insertedKeys.insert(
                    FinanceFixedCostsCalculator.occurrenceKey(
                        recurrenceID: planID,
                        date: entry.date,
                        calendar: calendar
                    )
                )
            }
        }

        let today = calendar.startOfDay(for: endDate)
        var didInsert = false

        for plan in activePlans {
            let occurrenceDates = dueDates(for: plan, through: today)
            guard !occurrenceDates.isEmpty else { continue }

            switch plan.targetKind {
            case .savingsPot:
                guard let potName = potNamesByID[plan.targetID] else { continue }
                let entryTitle = plan.displayTitle(fallbackTargetName: potName)
                for occurrenceDate in occurrenceDates {
                    let key = FinanceFixedCostsCalculator.occurrenceKey(
                        recurrenceID: plan.id,
                        date: occurrenceDate,
                        calendar: calendar
                    )
                    guard !insertedKeys.contains(key) else { continue }
                    let transfer = FinanceSavingsPotTransfer(
                        potID: plan.targetID,
                        title: entryTitle,
                        amount: abs(plan.amount),
                        date: occurrenceDate,
                        planID: plan.id
                    )
                    transfer.id = Self.occurrenceUUID(forKey: key)
                    modelContext.insert(transfer)
                    insertedKeys.insert(key)
                    didInsert = true
                }

            case .investment:
                guard let investmentName = investmentNamesByID[plan.targetID] else { continue }
                let entryTitle = plan.displayTitle(fallbackTargetName: investmentName)
                for occurrenceDate in occurrenceDates {
                    let key = FinanceFixedCostsCalculator.occurrenceKey(
                        recurrenceID: plan.id,
                        date: occurrenceDate,
                        calendar: calendar
                    )
                    guard !insertedKeys.contains(key) else { continue }
                    let entry = FinanceInvestmentEntry(
                        investmentID: plan.targetID,
                        title: entryTitle,
                        amount: abs(plan.amount),
                        date: occurrenceDate,
                        planID: plan.id
                    )
                    entry.id = Self.occurrenceUUID(forKey: key)
                    modelContext.insert(entry)
                    insertedKeys.insert(key)
                    didInsert = true
                }
            }
        }

        return didInsert
    }

    nonisolated static func occurrenceUUID(forKey key: String) -> UUID {
        let digest = Array(SHA256.hash(data: Data("FinanceRecurringPlan|\(key)".utf8)))
        var bytes: uuid_t = (
            digest[0], digest[1], digest[2], digest[3],
            digest[4], digest[5], digest[6], digest[7],
            digest[8], digest[9], digest[10], digest[11],
            digest[12], digest[13], digest[14], digest[15]
        )
        bytes.6 = (bytes.6 & 0x0F) | 0x50
        bytes.8 = (bytes.8 & 0x3F) | 0x80
        return UUID(uuid: bytes)
    }

    func nextOccurrence(for plan: FinanceRecurringPlan, after referenceDate: Date = Date()) -> Date? {
        guard plan.intervalValue > 0 else { return nil }
        let referenceDay = calendar.startOfDay(for: referenceDate)
        var nextDate = calendar.startOfDay(for: plan.startDate)

        var safetyCounter = 0
        while nextDate < referenceDay {
            safetyCounter += 1
            if safetyCounter > 20_000 { return nil }
            guard let followingDate = calendar.date(
                byAdding: plan.intervalUnit.calendarComponent,
                value: plan.intervalValue,
                to: nextDate
            ) else {
                return nil
            }
            let normalized = calendar.startOfDay(for: followingDate)
            if normalized <= nextDate { return nil }
            nextDate = normalized
        }

        return nextDate
    }

    func upcomingDates(
        for plan: FinanceRecurringPlan,
        after referenceDate: Date = Date(),
        through endDate: Date
    ) -> [Date] {
        let start = calendar.startOfDay(for: referenceDate)
        return dueDates(for: plan, through: endDate).filter { $0 > start }
    }

    private func dueDates(for plan: FinanceRecurringPlan, through endDate: Date) -> [Date] {
        let startDate = calendar.startOfDay(for: plan.startDate)
        guard startDate <= endDate, plan.intervalValue > 0 else { return [] }

        var dates: [Date] = []
        var nextDate = startDate
        var safetyCounter = 0

        while nextDate <= endDate {
            safetyCounter += 1
            if safetyCounter > 20_000 { break }
            dates.append(nextDate)
            guard let followingDate = calendar.date(
                byAdding: plan.intervalUnit.calendarComponent,
                value: plan.intervalValue,
                to: nextDate
            ) else {
                break
            }
            let normalized = calendar.startOfDay(for: followingDate)
            if normalized <= nextDate { break }
            nextDate = normalized
        }

        return dates
    }
}
