import Foundation
import SwiftData

struct RecurringTransactionService {
    private let calendar = Calendar.current
    
    func materializeDueTransactions(
        recurringTransactions: [RecurringTransaction],
        existingTransactions: [Transaction],
        in modelContext: ModelContext,
        through endDate: Date = Date()
    ) {
        let existingKeys = Set(existingTransactions.compactMap { transaction -> String? in
            guard let recurrenceID = transaction.recurrenceID else { return nil }
            return Self.occurrenceKey(recurrenceID: recurrenceID, date: calendar.startOfDay(for: transaction.date))
        })
        var insertedKeys = existingKeys
        let today = calendar.startOfDay(for: endDate)
        
        for recurringTransaction in recurringTransactions where recurringTransaction.isActive {
            let occurrenceDates = dueDates(for: recurringTransaction, through: today)
            for occurrenceDate in occurrenceDates {
                let key = Self.occurrenceKey(recurrenceID: recurringTransaction.id, date: occurrenceDate)
                guard !insertedKeys.contains(key) else { continue }
                
                modelContext.insert(
                    Transaction(
                        title: recurringTransaction.title,
                        amount: recurringTransaction.amount,
                        date: occurrenceDate,
                        category: recurringTransaction.category,
                        recurrenceID: recurringTransaction.id
                    )
                )
                insertedKeys.insert(key)
            }
        }
    }
    
    private func dueDates(for recurringTransaction: RecurringTransaction, through endDate: Date) -> [Date] {
        let startDate = calendar.startOfDay(for: recurringTransaction.startDate)
        guard startDate <= endDate, recurringTransaction.intervalValue > 0 else { return [] }
        
        var dates: [Date] = []
        var nextDate = startDate
        
        while nextDate <= endDate {
            dates.append(nextDate)
            guard let followingDate = calendar.date(
                byAdding: recurringTransaction.intervalUnit.calendarComponent,
                value: recurringTransaction.intervalValue,
                to: nextDate
            ) else {
                break
            }
            nextDate = calendar.startOfDay(for: followingDate)
        }
        
        return dates
    }
    
    private static func occurrenceKey(recurrenceID: UUID, date: Date) -> String {
        "\(recurrenceID.uuidString)|\(Int(date.timeIntervalSince1970))"
    }
}
