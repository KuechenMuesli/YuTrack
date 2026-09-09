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

// Zugestellt wird lokal, sobald der Abgleich fremde Artikel hereinholt. Das reicht, solange die
// App laeuft. Ein echter Push braeuchte einen APNs-Schluessel und einen Weg auf dem Server, der
// ihn verschickt; erst der erreicht ein Geraet, auf dem die App zu ist.
@MainActor
enum ShoppingItemNotifier {
    static let window: TimeInterval = 60

    static func identifier(for listID: UUID) -> String {
        "shopping-items-\(listID.uuidString)"
    }

    static func record(_ arrivals: [ShoppingItemArrival]) async {
        guard !arrivals.isEmpty, NotificationPreferences.current.shoppingItemsEnabled else { return }
        guard await NotificationAuthorization.isAuthorized() else { return }

        let byList = Dictionary(grouping: arrivals, by: \.listID)
        for (listID, listArrivals) in byList {
            guard ShoppingItemNotificationStore.isEnabled(listID: listID) else { continue }
            // Wer gerade auf die Liste schaut, sieht den Artikel ankommen -- eine Mitteilung
            // darueber sagt ihm nichts Neues.
            guard ShoppingSessionStore.shared.visibleListID != listID else { continue }
            await schedule(listArrivals, for: listID)
        }
    }

    private static func schedule(_ arrivals: [ShoppingItemArrival], for listID: UUID) async {
        guard let listName = arrivals.first?.listName else { return }

        var batch = ShoppingItemNotificationStore.batch(for: listID)
        let now = Date()
        for arrival in arrivals {
            batch = ShoppingItemNotificationBatcher.merged(
                batch,
                addingItems: [arrival.itemName],
                by: arrival.createdBy.flatMap { ShoppingMemberDirectory.shared.displayName(for: $0) },
                now: now,
                window: window
            )
        }
        guard let batch,
              let body = ShoppingItemNotificationText.body(
                  names: batch.actorNames,
                  items: batch.itemNames,
                  listName: listName
              )
        else { return }

        ShoppingItemNotificationStore.store(batch, for: listID)

        let content = UNMutableNotificationContent()
        content.title = listName
        content.body = body
        content.sound = .default
        content.userInfo = [
            NotificationPayload.listIDKey: listID.uuidString,
            NotificationPayload.deepLinkKey: "yutrack://shopping?list=\(listID.uuidString)"
        ]

        // Dieselbe Kennung ersetzt die noch nicht zugestellte Mitteilung -- das ist die Ruhezeit:
        // jeder weitere Artikel schiebt sie um volle 60 Sekunden nach hinten.
        let request = UNNotificationRequest(
            identifier: identifier(for: listID),
            content: content,
            trigger: UNTimeIntervalNotificationTrigger(timeInterval: window, repeats: false)
        )
        try? await UNUserNotificationCenter.current().add(request)
    }

    // Wer die Liste geoeffnet hat, hat gesehen, was darin steht.
    static func clear(listID: UUID) {
        ShoppingItemNotificationStore.clearBatch(for: listID)
        UNUserNotificationCenter.current().removePendingNotificationRequests(
            withIdentifiers: [identifier(for: listID)]
        )
        UNUserNotificationCenter.current().removeDeliveredNotifications(
            withIdentifiers: [identifier(for: listID)]
        )
    }
}

// Was beim Tippen passieren soll, steht als Deep Link in der Mitteilung selbst -- derselbe Link,
// den auch die Widgets benutzen. Damit braucht der Zustellweg keine eigene Navigation.
nonisolated enum NotificationPayload {
    static let listIDKey = "shoppingListID"
    static let deepLinkKey = "deepLink"
}
