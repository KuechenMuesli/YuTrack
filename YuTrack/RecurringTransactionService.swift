import Foundation
import SwiftData
import UserNotifications

struct RecurringTransactionService {
    private let calendar = Calendar.current
    private let notificationPrefix = "recurring-transaction-reminder"
    private let scheduledOccurrenceCount = 12
    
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

    func nextOccurrence(for recurringTransaction: RecurringTransaction, after referenceDate: Date = Date()) -> Date? {
        let startDate = calendar.startOfDay(for: recurringTransaction.startDate)
        guard recurringTransaction.intervalValue > 0 else { return nil }

        let referenceDay = calendar.startOfDay(for: referenceDate)
        var nextDate = startDate

        while nextDate < referenceDay {
            guard let followingDate = calendar.date(
                byAdding: recurringTransaction.intervalUnit.calendarComponent,
                value: recurringTransaction.intervalValue,
                to: nextDate
            ) else {
                return nil
            }
            nextDate = calendar.startOfDay(for: followingDate)
        }

        return nextDate
    }

    func scheduleReminderNotifications(for recurringTransaction: RecurringTransaction) async {
        await removeReminderNotifications(for: recurringTransaction)

        guard recurringTransaction.isActive,
              let leadTimeMinutes = recurringTransaction.reminderLeadTimeMinutes,
              leadTimeMinutes > 0 else { return }

        let center = UNUserNotificationCenter.current()
        do {
            let granted = try await center.requestAuthorization(options: [.alert, .sound])
            guard granted else { return }

            var occurrenceDate = nextOccurrence(for: recurringTransaction) ?? calendar.startOfDay(for: recurringTransaction.startDate)
            let now = Date()
            var scheduledCount = 0

            while scheduledCount < scheduledOccurrenceCount {
                let notificationDate = occurrenceDate.addingTimeInterval(TimeInterval(-leadTimeMinutes * 60))
                if notificationDate > now {
                    let content = UNMutableNotificationContent()
                    content.title = String(localized: "Wiederkehrende Buchung")
                    content.body = String(localized: "\(recurringTransaction.title) wird am \(occurrenceDate.formatted(DateDisplay.styled(.dateTime.day().month().year()))) gebucht.")
                    content.sound = .default

                    let components = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: notificationDate)
                    let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
                    let request = UNNotificationRequest(
                        identifier: notificationIdentifier(for: recurringTransaction, occurrenceDate: occurrenceDate),
                        content: content,
                        trigger: trigger
                    )
                    try await center.add(request)
                    scheduledCount += 1
                }

                guard let nextDate = calendar.date(
                    byAdding: recurringTransaction.intervalUnit.calendarComponent,
                    value: recurringTransaction.intervalValue,
                    to: occurrenceDate
                ) else {
                    return
                }
                occurrenceDate = calendar.startOfDay(for: nextDate)
            }
        } catch {
            return
        }
    }

    func removeReminderNotifications(for recurringTransaction: RecurringTransaction) async {
        let center = UNUserNotificationCenter.current()
        let prefix = notificationIdentifierPrefix(for: recurringTransaction)
        let requests = await center.pendingNotificationRequests()
        let identifiers = requests
            .map(\.identifier)
            .filter { $0.hasPrefix(prefix) }
        center.removePendingNotificationRequests(withIdentifiers: identifiers)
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

    private func notificationIdentifierPrefix(for recurringTransaction: RecurringTransaction) -> String {
        "\(notificationPrefix)-\(recurringTransaction.id.uuidString)-"
    }

    private func notificationIdentifier(for recurringTransaction: RecurringTransaction, occurrenceDate: Date) -> String {
        "\(notificationIdentifierPrefix(for: recurringTransaction))\(Int(occurrenceDate.timeIntervalSince1970))"
    }
}
