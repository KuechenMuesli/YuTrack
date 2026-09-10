import Foundation
import SwiftData
import UserNotifications

struct RecurringTransactionService {
    private let calendar = Calendar.current
    private let notificationPrefix = "recurring-transaction-reminder"
    private let scheduledOccurrenceCount = 12

    // Eine Buchung ist auf den Tag datiert, nicht auf die Minute. Die Erinnerung lief deshalb
    // gegen Mitternacht -- zugestellt, bevor jemand sie lesen kann. Sie haengt jetzt an einer
    // eingestellten Uhrzeit dieses Tages; die Vorlaufzeit zaehlt von dort rueckwaerts.
    var reminderTimeMinutes: Int = NotificationPreferences.current.recurringTransactionMinutes
    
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
            var siblings = existingTransactions.filter { $0.recurrenceID == recurringTransaction.id }

            for occurrenceDate in occurrenceDates {
                let key = Self.occurrenceKey(recurrenceID: recurringTransaction.id, date: occurrenceDate)
                guard !insertedKeys.contains(key) else { continue }

                let transaction = Transaction(
                    title: recurringTransaction.title,
                    amount: recurringTransaction.amount,
                    date: occurrenceDate,
                    category: recurringTransaction.category,
                    recurrenceID: recurringTransaction.id
                )
                modelContext.insert(transaction)
                // Schlagworte und geteilte Belege gehoeren zur Wiederholung, nicht zum einzelnen
                // Monat -- eine neue Instanz startet damit, statt sie erst beim naechsten
                // Bearbeiten zu bekommen.
                FinanceRecurrencePropagator.adopt(
                    transaction,
                    from: recurringTransaction,
                    siblings: siblings,
                    in: modelContext
                )
                siblings.append(transaction)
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

    // `requestingAuthorization` steht dort, wo der Nutzer gerade selbst eine Erinnerung anlegt.
    // Das Neuplanen beim Start geht ohne: eine Systemabfrage, die aus dem Start heraus
    // aufspringt, kommt aus dem Nichts.
    func scheduleReminderNotifications(
        for recurringTransaction: RecurringTransaction,
        requestingAuthorization: Bool = true
    ) async {
        await removeReminderNotifications(for: recurringTransaction)

        let leadTimes = recurringTransaction.reminderLeadTimes
        guard recurringTransaction.isActive, !leadTimes.isEmpty else { return }

        let center = UNUserNotificationCenter.current()
        do {
            let granted = requestingAuthorization
                ? await NotificationAuthorization.request()
                : await NotificationAuthorization.isAuthorized()
            guard granted else { return }

            for reminder in pendingReminders(for: recurringTransaction, leadTimes: leadTimes) {
                let content = UNMutableNotificationContent()
                content.title = String(localized: "Wiederkehrende Buchung")
                content.body = String(localized: "\(recurringTransaction.title) wird am \(reminder.occurrenceDate.formatted(DateDisplay.styled(.dateTime.day().month().year()))) gebucht.")
                content.sound = .default

                let components = calendar.dateComponents(
                    [.year, .month, .day, .hour, .minute],
                    from: reminder.notificationDate
                )
                let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
                let request = UNNotificationRequest(
                    identifier: notificationIdentifier(
                        for: recurringTransaction,
                        occurrenceDate: reminder.occurrenceDate,
                        leadTime: reminder.leadTime
                    ),
                    content: content,
                    trigger: trigger
                )
                try await center.add(request)
            }
        } catch {
            return
        }
    }

    // Mehrere Erinnerungen vervielfachen die Benachrichtigungen, iOS nimmt aber nur 64 offene je
    // App. Deshalb bleibt das Budget je Buchung dasselbe wie mit einer Erinnerung: die
    // naechstliegenden Termine gewinnen, weiter entfernte Wiederholungen kommen beim naechsten
    // Planen dran.
    private func pendingReminders(
        for recurringTransaction: RecurringTransaction,
        leadTimes: [RecurringTransactionReminderLeadTime],
        now: Date = Date()
    ) -> [(occurrenceDate: Date, leadTime: RecurringTransactionReminderLeadTime, notificationDate: Date)] {
        var occurrenceDate = nextOccurrence(for: recurringTransaction) ?? calendar.startOfDay(for: recurringTransaction.startDate)
        var reminders: [(occurrenceDate: Date, leadTime: RecurringTransactionReminderLeadTime, notificationDate: Date)] = []

        for _ in 0..<scheduledOccurrenceCount {
            let anchor = NotificationTimeOfDay.anchored(occurrenceDate, atMinutes: reminderTimeMinutes, calendar: calendar)
            for leadTime in leadTimes {
                let notificationDate = anchor.addingTimeInterval(TimeInterval(-leadTime.rawValue * 60))
                guard notificationDate > now else { continue }
                reminders.append((occurrenceDate, leadTime, notificationDate))
            }

            guard let nextDate = calendar.date(
                byAdding: recurringTransaction.intervalUnit.calendarComponent,
                value: recurringTransaction.intervalValue,
                to: occurrenceDate
            ) else {
                break
            }
            occurrenceDate = calendar.startOfDay(for: nextDate)
        }

        return reminders
            .sorted { $0.notificationDate < $1.notificationDate }
            .prefix(scheduledOccurrenceCount)
            .map { $0 }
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
    
    // Die kuenftigen Termine einer Vorlage -- fuer die Prognose. Sie rechnet ihre Intervalle
    // bewusst nicht selbst: zwei Fassungen derselben Arithmetik laufen frueher oder spaeter
    // auseinander, und dann sagt die Prognose etwas anderes als die Buchung, die spaeter
    // tatsaechlich entsteht.
    func upcomingDates(
        for recurringTransaction: RecurringTransaction,
        after referenceDate: Date = Date(),
        through endDate: Date
    ) -> [Date] {
        let start = calendar.startOfDay(for: referenceDate)
        return dueDates(for: recurringTransaction, through: endDate).filter { $0 > start }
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

    private func notificationIdentifier(
        for recurringTransaction: RecurringTransaction,
        occurrenceDate: Date,
        leadTime: RecurringTransactionReminderLeadTime
    ) -> String {
        "\(notificationIdentifierPrefix(for: recurringTransaction))\(Int(occurrenceDate.timeIntervalSince1970))-\(leadTime.rawValue)"
    }
}
