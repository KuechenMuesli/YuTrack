import SwiftData
import SwiftUI
import UIKit
import UserNotifications

struct NotificationSettingsView: View {
    @Environment(\.modelContext) private var modelContext
    @Bindable var settings: UserSettings

    @State private var authorizationStatus: UNAuthorizationStatus = .notDetermined

    private var isBlocked: Bool {
        authorizationStatus == .denied
    }

    var body: some View {
        Form {
            if isBlocked {
                Section {
                    Button("In den iOS-Einstellungen erlauben") {
                        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
                        UIApplication.shared.open(url)
                    }
                } footer: {
                    Text("Mitteilungen sind für YuTrack ausgeschaltet. Die Einstellungen hier wirken erst, wenn du sie wieder erlaubst.")
                }
            }

            Section {
                Toggle("Neue Artikel", isOn: $settings.shoppingItemNotificationsEnabled)
            } header: {
                Text("Einkauf")
            } footer: {
                Text("Meldet, wenn jemand anderes etwas auf eine geteilte Liste setzt. Mehrere Artikel kurz nacheinander kommen als eine Mitteilung. Für einzelne Listen abschaltbar unter „Liste verwalten“.")
            }

            Section {
                Toggle("Tägliche Buchungserinnerung", isOn: $settings.expenseReminderEnabled)

                if settings.expenseReminderEnabled {
                    DatePicker(
                        "Uhrzeit",
                        selection: time(\.expenseReminderMinutes),
                        displayedComponents: .hourAndMinute
                    )
                }
            } header: {
                Text("Finanzen")
            } footer: {
                Text("Erinnert einmal am Tag daran, die Ausgaben des Tages einzutragen.")
            }

            Section {
                Toggle("Wenn ich markiert werde", isOn: $settings.mentionNotificationsEnabled)
            } header: {
                Text("Gruppen")
            } footer: {
                Text("Meldet, wenn dich jemand an einer Gruppenbuchung markiert – etwa weil du noch etwas begleichen sollst. Für einzelne Gruppen abschaltbar unter „Gruppe verwalten“.")
            }

            Section {
                DatePicker(
                    "Uhrzeit",
                    selection: time(\.recurringReminderMinutes),
                    displayedComponents: .hourAndMinute
                )
            } header: {
                Text("Wiederkehrende Buchungen")
            } footer: {
                Text("Eine wiederkehrende Buchung gilt für einen Tag, nicht für eine Uhrzeit. Die Erinnerungen kommen deshalb zu dieser Uhrzeit; ein eingestellter Vorlauf zählt von hier zurück.")
            }
        }
        .navigationTitle("Mitteilungen")
        // Wer diesen Bildschirm oeffnet, stellt gerade Mitteilungen ein -- das ist der Moment, in
        // dem die Systemabfrage erwartet wird. Aus dem Start heraus kaeme sie aus dem Nichts.
        .task {
            await NotificationAuthorization.request()
            authorizationStatus = await NotificationAuthorization.status()
            await NotificationScheduler.refresh(in: modelContext)
        }
    }

    private func time(_ keyPath: ReferenceWritableKeyPath<UserSettings, Int>) -> Binding<Date> {
        Binding(
            get: { NotificationTimeOfDay.date(fromMinutes: settings[keyPath: keyPath]) },
            set: { settings[keyPath: keyPath] = NotificationTimeOfDay.minutes(from: $0) }
        )
    }
}
