import Foundation
import SwiftData

@Model
final class FinanceSavingsPot {
    var id: UUID = UUID()
    var name: String = ""
    var emoji: String = "🐷"
    var baseAmount: Double = 0
    var sortOrder: Int = 0
    var createdAt: Date = Date()

    init(
        name: String,
        emoji: String = "🐷",
        baseAmount: Double = 0,
        sortOrder: Int = 0,
        createdAt: Date = Date()
    ) {
        self.name = name
        self.emoji = emoji
        self.baseAmount = baseAmount
        self.sortOrder = sortOrder
        self.createdAt = createdAt
    }
}

@Model
final class FinanceAccountState {
    var id: String = "singleton"
    var balanceOffset: Double = 0
    var fixedCostsEnabled: Bool = true
    var fixedCostsHorizonModeRaw: String = "nextIncome"
    var fixedCostsCutoffDay: Int = 1
    var fixedCostsRollingDays: Int = 30
    var fixedCostsProrateLongIntervals: Bool = false
    var fixedCostsIncomeSelectionRaw: String = ""
    var updatedAt: Date = Date()

    init(
        id: String = "singleton",
        balanceOffset: Double = 0,
        fixedCostsEnabled: Bool = true,
        fixedCostsHorizonModeRaw: String = "nextIncome",
        fixedCostsCutoffDay: Int = 1,
        fixedCostsRollingDays: Int = 30,
        fixedCostsProrateLongIntervals: Bool = false,
        fixedCostsIncomeSelectionRaw: String = "",
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.balanceOffset = balanceOffset
        self.fixedCostsEnabled = fixedCostsEnabled
        self.fixedCostsHorizonModeRaw = fixedCostsHorizonModeRaw
        self.fixedCostsCutoffDay = fixedCostsCutoffDay
        self.fixedCostsRollingDays = fixedCostsRollingDays
        self.fixedCostsProrateLongIntervals = fixedCostsProrateLongIntervals
        self.fixedCostsIncomeSelectionRaw = fixedCostsIncomeSelectionRaw
        self.updatedAt = updatedAt
    }

    var fixedCostsConfiguration: FinanceFixedCostsCalculator.Configuration {
        get {
            FinanceFixedCostsCalculator.Configuration(
                isEnabled: fixedCostsEnabled,
                horizonMode: FinanceFixedCostsHorizonMode(rawValue: fixedCostsHorizonModeRaw) ?? .nextIncome,
                cutoffDay: fixedCostsCutoffDay,
                rollingDays: fixedCostsRollingDays,
                prorateLongIntervals: fixedCostsProrateLongIntervals,
                incomeSelection: FinanceFixedCostsIncomeSelection(rawValue: fixedCostsIncomeSelectionRaw)
            )
        }
        set {
            fixedCostsEnabled = newValue.isEnabled
            fixedCostsHorizonModeRaw = newValue.horizonMode.rawValue
            fixedCostsCutoffDay = min(max(newValue.cutoffDay, 1), 31)
            fixedCostsRollingDays = min(max(newValue.rollingDays, 1), 365)
            fixedCostsProrateLongIntervals = newValue.prorateLongIntervals
            fixedCostsIncomeSelectionRaw = newValue.incomeSelection.rawValue
        }
    }
}

extension RecurringTransaction {
    var fixedCostsTemplate: FinanceFixedCostsCalculator.Template {
        FinanceFixedCostsCalculator.Template(
            id: id,
            title: title,
            amount: amount,
            category: category,
            startDate: startDate,
            intervalValue: intervalValue,
            intervalUnit: FinanceFixedCostsCalculator.IntervalUnit(rawValue: intervalUnitRawValue) ?? .month,
            isActive: isActive,
            savingsPotID: savingsPotID,
            isExcluded: excludedFromFixedCosts
        )
    }
}

extension Collection where Element == Transaction {
    func futureBookedRecurringOccurrenceKeys(
        after referenceDate: Date = Date(),
        calendar: Calendar = .current
    ) -> Set<String> {
        let startOfToday = calendar.startOfDay(for: referenceDate)
        var keys = Set<String>()
        for transaction in self {
            if let recurrenceID = transaction.recurrenceID, transaction.date > startOfToday {
                keys.insert(
                    FinanceFixedCostsCalculator.occurrenceKey(
                        recurrenceID: recurrenceID,
                        date: transaction.date,
                        calendar: calendar
                    )
                )
            }
        }
        return keys
    }
}

nonisolated enum FinanceAccountBalanceCalculator {
    struct Pot: Equatable, Identifiable, Sendable {
        let id: UUID
        let name: String
        let emoji: String
        let baseAmount: Double
        let sortOrder: Int
    }

    struct Booking: Equatable, Sendable {
        let amount: Double
        let savingsPotID: UUID?
    }

    struct PotSummary: Equatable, Identifiable, Sendable {
        let id: UUID
        let name: String
        let emoji: String
        let baseAmount: Double
        let bookingsSum: Double
        let sortOrder: Int

        var currentBalance: Double {
            baseAmount + bookingsSum
        }
    }

    struct Summary: Equatable, Sendable {
        let actualBalance: Double
        let realBalance: Double
        let totalPotsBalance: Double
        let manualPotsBalance: Double
        let fixedCostsBalance: Double
        let totalTransactionsSum: Double
        let pots: [PotSummary]

        static let empty = Summary(
            actualBalance: 0,
            realBalance: 0,
            totalPotsBalance: 0,
            manualPotsBalance: 0,
            fixedCostsBalance: 0,
            totalTransactionsSum: 0,
            pots: []
        )

        func balance(forPotID id: UUID) -> Double {
            pots.first { $0.id == id }?.currentBalance ?? 0
        }

        func bookingsSum(forPotID id: UUID) -> Double {
            pots.first { $0.id == id }?.bookingsSum ?? 0
        }
    }

    static func summary(
        balanceOffset: Double,
        pots: [Pot],
        totalTransactionsSum: Double,
        potTransactionSums: [UUID: Double],
        fixedCostsReserved: Double = 0
    ) -> Summary {
        let orderedPots = pots.sorted { lhs, rhs in
            if lhs.sortOrder != rhs.sortOrder { return lhs.sortOrder < rhs.sortOrder }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }

        let potSummaries = orderedPots.map { pot in
            PotSummary(
                id: pot.id,
                name: pot.name,
                emoji: pot.emoji,
                baseAmount: pot.baseAmount,
                bookingsSum: potTransactionSums[pot.id] ?? 0,
                sortOrder: pot.sortOrder
            )
        }

        let manualPotsBalance = potSummaries.reduce(0) { $0 + $1.currentBalance }
        let fixedCostsBalance = max(0, fixedCostsReserved)
        let totalPotsBalance = manualPotsBalance + fixedCostsBalance
        let actualBalance = balanceOffset + totalTransactionsSum
        let realBalance = actualBalance - totalPotsBalance

        return Summary(
            actualBalance: actualBalance,
            realBalance: realBalance,
            totalPotsBalance: totalPotsBalance,
            manualPotsBalance: manualPotsBalance,
            fixedCostsBalance: fixedCostsBalance,
            totalTransactionsSum: totalTransactionsSum,
            pots: potSummaries
        )
    }

    static func summary(
        balanceOffset: Double,
        pots: [Pot],
        bookings: [Booking],
        fixedCostsReserved: Double = 0
    ) -> Summary {
        var totalTransactionsSum = 0.0
        var potTransactionSums: [UUID: Double] = [:]

        for booking in bookings {
            totalTransactionsSum += booking.amount
            if let potID = booking.savingsPotID {
                potTransactionSums[potID, default: 0] += booking.amount
            }
        }

        return summary(
            balanceOffset: balanceOffset,
            pots: pots,
            totalTransactionsSum: totalTransactionsSum,
            potTransactionSums: potTransactionSums,
            fixedCostsReserved: fixedCostsReserved
        )
    }

    static func balanceOffset(
        forTargetActualBalance targetActualBalance: Double,
        totalTransactionsSum: Double
    ) -> Double {
        targetActualBalance - totalTransactionsSum
    }

    static func baseAmount(
        forTargetPotBalance targetPotBalance: Double,
        bookingsSum: Double
    ) -> Double {
        targetPotBalance - bookingsSum
    }
}
