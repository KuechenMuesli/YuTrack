import Foundation
import SwiftData

@Model
final class FinanceInvestment {
    var id: UUID = UUID()
    var name: String = ""
    var emoji: String = "📈"
    var initialInvestedAmount: Double = 0
    var sortOrder: Int = 0
    var createdAt: Date = Date()

    init(
        name: String,
        emoji: String = "📈",
        initialInvestedAmount: Double = 0,
        sortOrder: Int = 0,
        createdAt: Date = Date()
    ) {
        self.name = name
        self.emoji = emoji
        self.initialInvestedAmount = max(0, initialInvestedAmount)
        self.sortOrder = sortOrder
        self.createdAt = createdAt
    }
}

@Model
final class FinanceInvestmentEntry {
    var id: UUID = UUID()
    var investmentID: UUID = UUID()
    var title: String = ""
    var amount: Double = 0
    var date: Date = Date()
    var notes: String = ""
    var planID: UUID?
    var createdAt: Date = Date()

    init(
        investmentID: UUID,
        title: String,
        amount: Double,
        date: Date = Date(),
        notes: String = "",
        planID: UUID? = nil,
        createdAt: Date = Date()
    ) {
        self.investmentID = investmentID
        self.title = title
        self.amount = amount
        self.date = date
        self.notes = notes
        self.planID = planID
        self.createdAt = createdAt
    }
}

nonisolated enum FinanceInvestmentCalculator {
    struct Investment: Equatable, Identifiable, Sendable {
        let id: UUID
        let name: String
        let emoji: String
        let initialInvestedAmount: Double
        let sortOrder: Int
    }

    struct Entry: Equatable, Sendable {
        let investmentID: UUID
        let amount: Double
    }

    struct InvestmentSummary: Equatable, Identifiable, Sendable {
        let id: UUID
        let name: String
        let emoji: String
        let initialInvestedAmount: Double
        let depositsSum: Double
        let withdrawalsSum: Double
        let sortOrder: Int

        var netEntriesSum: Double {
            depositsSum - withdrawalsSum
        }

        var netInvested: Double {
            max(0, initialInvestedAmount + netEntriesSum)
        }
    }

    struct Summary: Equatable, Sendable {
        let totalNetInvested: Double
        let totalDepositsSum: Double
        let totalWithdrawalsSum: Double
        let bankNetOutflow: Double
        let investments: [InvestmentSummary]

        static let empty = Summary(
            totalNetInvested: 0,
            totalDepositsSum: 0,
            totalWithdrawalsSum: 0,
            bankNetOutflow: 0,
            investments: []
        )

        func netInvested(forInvestmentID id: UUID) -> Double {
            investments.first { $0.id == id }?.netInvested ?? 0
        }

        func summary(forInvestmentID id: UUID) -> InvestmentSummary? {
            investments.first { $0.id == id }
        }
    }

    static func summary(
        investments: [Investment],
        entries: [Entry]
    ) -> Summary {
        let validIDs = Set(investments.map(\.id))
        var depositsByID: [UUID: Double] = [:]
        var withdrawalsByID: [UUID: Double] = [:]
        var totalDeposits = 0.0
        var totalWithdrawals = 0.0
        var bankNetOutflow = 0.0

        for entry in entries where validIDs.contains(entry.investmentID) {
            bankNetOutflow += entry.amount
            if entry.amount > 0 {
                depositsByID[entry.investmentID, default: 0] += entry.amount
                totalDeposits += entry.amount
            } else if entry.amount < 0 {
                let absVal = abs(entry.amount)
                withdrawalsByID[entry.investmentID, default: 0] += absVal
                totalWithdrawals += absVal
            }
        }

        let ordered = investments.sorted { lhs, rhs in
            if lhs.sortOrder != rhs.sortOrder { return lhs.sortOrder < rhs.sortOrder }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }

        let itemSummaries = ordered.map { inv in
            InvestmentSummary(
                id: inv.id,
                name: inv.name,
                emoji: inv.emoji,
                initialInvestedAmount: max(0, inv.initialInvestedAmount),
                depositsSum: depositsByID[inv.id] ?? 0,
                withdrawalsSum: withdrawalsByID[inv.id] ?? 0,
                sortOrder: inv.sortOrder
            )
        }

        let totalNetInvested = itemSummaries.reduce(0) { $0 + $1.netInvested }

        return Summary(
            totalNetInvested: totalNetInvested,
            totalDepositsSum: totalDeposits,
            totalWithdrawalsSum: totalWithdrawals,
            bankNetOutflow: bankNetOutflow,
            investments: itemSummaries
        )
    }
}
