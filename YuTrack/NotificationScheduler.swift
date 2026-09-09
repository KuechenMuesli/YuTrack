import Foundation
import SwiftData
import UIKit
import UserNotifications

// Die geplanten Termine stehen im System, nicht in der App: eine geaenderte Uhrzeit erreicht sie
// nur, wenn sie neu geplant werden. Deshalb laeuft das hier beim Start und nach jeder Aenderung
// an den Einstellungen -- sonst behielte eine laengst umgestellte Erinnerung ihren alten Termin,
// bis sie einmal abgelaufen ist.
@MainActor
enum NotificationScheduler {
    static let expenseReminderIdentifier = "daily-expense-reminder"

    private static var pendingRefresh: Task<Void, Never>?

    // Der Zeitwaehler meldet jede Minute, an der man vorbeidreht. Ohne diese kurze Ruhe liefe fuer
    // jede davon ein volles Neuplanen -- alle Termine entfernen und wieder anlegen, je
    // Rasterschritt.
    static func scheduleRefresh(in modelContext: ModelContext) {
        pendingRefresh?.cancel()
        pendingRefresh = Task {
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            await refresh(in: modelContext)
        }
    }

    static func refresh(in modelContext: ModelContext) async {
        guard await NotificationAuthorization.isAuthorized() else { return }
        await refreshExpenseReminder(NotificationPreferences.current)
        await refreshRecurringTransactionReminders(in: modelContext)
    }

    static func refreshExpenseReminder(_ preferences: NotificationPreferences) async {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [expenseReminderIdentifier])
        guard preferences.expenseReminderEnabled else { return }

        let content = UNMutableNotificationContent()
        content.title = String(localized: "Ausgaben eintragen")
        content.body = String(localized: "Hast du heute etwas ausgegeben? Trag es kurz nach.")
        content.sound = .default
        content.userInfo = [NotificationPayload.deepLinkKey: "yutrack://finance/add"]

        // Ein einziger wiederholender Termin statt eines je Tag: iOS stellt nur 64 offene
        // Mitteilungen je App zu, und die wiederkehrenden Buchungen belegen davon schon bis zu
        // zwoelf je Vorlage.
        let trigger = UNCalendarNotificationTrigger(
            dateMatching: NotificationTimeOfDay.components(preferences.expenseReminderMinutes),
            repeats: true
        )
        try? await center.add(
            UNNotificationRequest(identifier: expenseReminderIdentifier, content: content, trigger: trigger)
        )
    }

    static func refreshRecurringTransactionReminders(in modelContext: ModelContext) async {
        let recurringTransactions = (try? modelContext.fetch(FetchDescriptor<RecurringTransaction>())) ?? []
        let service = RecurringTransactionService()
        for recurringTransaction in recurringTransactions {
            await service.scheduleReminderNotifications(
                for: recurringTransaction,
                requestingAuthorization: false
            )
        }
    }
}

// Ohne Delegate zeigt iOS eine eigene Mitteilung nicht an, solange die App vorn ist -- und vorn
// ist sie hier fast immer, denn der Abgleich, der die neuen Artikel ueberhaupt hereinholt, laeuft
// nur dann. Ohne diesen Schritt bliebe die Mitteilung ueber neue Artikel praktisch immer
// unsichtbar.
final class YuTrackNotificationPresenter: NSObject, UNUserNotificationCenterDelegate {
    static let shared = YuTrackNotificationPresenter()

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        let listID = (notification.request.content.userInfo[NotificationPayload.listIDKey] as? String)
            .flatMap(UUID.init(uuidString:))

        Task { @MainActor in
            // Wer gerade auf die Liste schaut, sieht den Artikel dort ankommen.
            if let listID, ShoppingSessionStore.shared.visibleListID == listID {
                completionHandler([])
            } else {
                completionHandler([.banner, .sound, .list])
            }
        }
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let link = (response.notification.request.content.userInfo[NotificationPayload.deepLinkKey] as? String)
            .flatMap(URL.init(string:))

        Task { @MainActor in
            if let link {
                UIApplication.shared.open(link)
            }
            completionHandler()
        }
    }
}

// Was von den Mitteilungen zu einer Liste noch dasteht, wenn man sie oeffnet. Zugestellt hat sie
// der Server -- eine Push-Mitteilung traegt keine Kennung, die sich hier vorher festlegen liesse,
// deshalb wird ueber die zugestellten gegangen und an ihrem Nutzdatum erkannt, wozu sie gehoert.
@MainActor
enum ShoppingPushNotifications {
    static func clearDelivered(listID: UUID) {
        let center = UNUserNotificationCenter.current()
        center.getDeliveredNotifications { delivered in
            let identifiers = delivered
                .filter { $0.request.content.userInfo[NotificationPayload.listIDKey] as? String == listID.uuidString }
                .map(\.request.identifier)
            guard !identifiers.isEmpty else { return }
            center.removeDeliveredNotifications(withIdentifiers: identifiers)
        }
    }
}

nonisolated enum NotificationPayload {
    static let listIDKey = "shoppingListID"
    static let deepLinkKey = "deepLink"
}
