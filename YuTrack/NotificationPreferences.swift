import Foundation
import UserNotifications

nonisolated enum NotificationTimeOfDay {
    static let dayInMinutes = 24 * 60

    static func clamped(_ minutes: Int) -> Int {
        min(max(minutes, 0), dayInMinutes - 1)
    }

    static func components(_ minutes: Int) -> DateComponents {
        let value = clamped(minutes)
        return DateComponents(hour: value / 60, minute: value % 60)
    }

    static func minutes(from date: Date, calendar: Calendar = .current) -> Int {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return clamped((parts.hour ?? 0) * 60 + (parts.minute ?? 0))
    }

    static func date(fromMinutes minutes: Int, on day: Date = Date(), calendar: Calendar = .current) -> Date {
        let value = clamped(minutes)
        return calendar.date(
            bySettingHour: value / 60,
            minute: value % 60,
            second: 0,
            of: day
        ) ?? day
    }

    static func anchored(_ day: Date, atMinutes minutes: Int, calendar: Calendar = .current) -> Date {
        calendar.startOfDay(for: day).addingTimeInterval(TimeInterval(clamped(minutes) * 60))
    }
}

// Welche Mitteilungen dieses Geraet zeigt und wann. Gepflegt werden die Werte in `UserSettings`
// und gehoeren damit zum Konto; hier liegt der Abzug in den `UserDefaults`, den `ContentView`
// mitschreibt -- derselbe Weg wie bei `MeasurementSystem.current`. Ohne ihn kaeme Code ohne View
// (Abgleich, Erinnerungsplanung) gar nicht an die Einstellung heran.
nonisolated struct NotificationPreferences: Equatable, Sendable {
    var recurringTransactionMinutes: Int
    var expenseReminderEnabled: Bool
    var expenseReminderMinutes: Int
    var shoppingItemsEnabled: Bool
    var mentionsEnabled: Bool = true

    // 09:00 statt 00:00: eine Erinnerung mitten in der Nacht ist zugestellt, bevor jemand sie
    // lesen kann, und steht am Morgen nur noch als alte Mitteilung da. 20:00 fuer die taegliche
    // Buchungserinnerung, weil die Ausgaben des Tages dann zusammen sind.
    static let defaults = NotificationPreferences(
        recurringTransactionMinutes: 9 * 60,
        expenseReminderEnabled: true,
        expenseReminderMinutes: 20 * 60,
        shoppingItemsEnabled: true,
        mentionsEnabled: true
    )

    private enum Key {
        static let recurring = "notificationRecurringTransactionMinutes"
        static let expenseEnabled = "notificationExpenseReminderEnabled"
        static let expenseMinutes = "notificationExpenseReminderMinutes"
        static let shopping = "notificationShoppingItemsEnabled"
        static let mentions = "notificationMentionsEnabled"
    }

    static var current: NotificationPreferences {
        get {
            let defaults = UserDefaults.standard
            return NotificationPreferences(
                recurringTransactionMinutes: defaults.object(forKey: Key.recurring) as? Int
                    ?? Self.defaults.recurringTransactionMinutes,
                expenseReminderEnabled: defaults.object(forKey: Key.expenseEnabled) as? Bool
                    ?? Self.defaults.expenseReminderEnabled,
                expenseReminderMinutes: defaults.object(forKey: Key.expenseMinutes) as? Int
                    ?? Self.defaults.expenseReminderMinutes,
                shoppingItemsEnabled: defaults.object(forKey: Key.shopping) as? Bool
                    ?? Self.defaults.shoppingItemsEnabled,
                mentionsEnabled: defaults.object(forKey: Key.mentions) as? Bool
                    ?? Self.defaults.mentionsEnabled
            )
        }
        set {
            let defaults = UserDefaults.standard
            defaults.set(NotificationTimeOfDay.clamped(newValue.recurringTransactionMinutes), forKey: Key.recurring)
            defaults.set(newValue.expenseReminderEnabled, forKey: Key.expenseEnabled)
            defaults.set(NotificationTimeOfDay.clamped(newValue.expenseReminderMinutes), forKey: Key.expenseMinutes)
            defaults.set(newValue.shoppingItemsEnabled, forKey: Key.shopping)
            defaults.set(newValue.mentionsEnabled, forKey: Key.mentions)
        }
    }
}

// Gefragt wird nur, wo der Nutzer gerade selbst ueber Mitteilungen entscheidet: auf der
// Einstellungsseite und beim Anlegen einer Erinnerung. Der Abgleich und der Start planen still --
// eine Systemabfrage, die aus einem Hintergrundvorgang heraus aufspringt, kommt aus dem Nichts.
@MainActor
enum NotificationAuthorization {
    static func status() async -> UNAuthorizationStatus {
        await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }

    static func isAuthorized() async -> Bool {
        switch await status() {
        case .authorized, .provisional, .ephemeral: true
        default: false
        }
    }

    @discardableResult
    static func request() async -> Bool {
        let center = UNUserNotificationCenter.current()
        guard await status() == .notDetermined else { return await isAuthorized() }
        return (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
    }
}
