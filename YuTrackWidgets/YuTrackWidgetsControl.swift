import AppIntents
import SwiftUI
import WidgetKit

struct AddShoppingItemControl: ControlWidget {
    static let kind = "Paul-Simon.YuTrack.AddShoppingItemControl"

    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: Self.kind) {
            ControlWidgetButton(action: OpenURLIntent(YuTrackWidgetLink.addItem(listID: nil))) {
                Label("Artikel hinzufügen", systemImage: "cart.badge.plus")
            }
        }
        .displayName("Artikel hinzufügen")
        .description("Öffnet die Einkaufsliste mit dem Cursor im Namensfeld.")
    }
}

struct StartShoppingControl: ControlWidget {
    static let kind = "Paul-Simon.YuTrack.StartShoppingControl"

    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: Self.kind) {
            ControlWidgetButton(action: OpenURLIntent(YuTrackWidgetLink.startShopping(listID: nil))) {
                Label("Einkauf starten", systemImage: "cart.fill")
            }
        }
        .displayName("Einkauf starten")
        .description("Öffnet die Einkaufsliste im Einkaufsmodus.")
    }
}

struct AddTransactionControl: ControlWidget {
    static let kind = "Paul-Simon.YuTrack.AddTransactionControl"

    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: Self.kind) {
            ControlWidgetButton(action: OpenURLIntent(YuTrackWidgetLink.addTransaction)) {
                Label("Buchung erfassen", systemImage: "eurosign.circle.fill")
            }
        }
        .displayName("Buchung erfassen")
        .description("Öffnet die Finanzen mit einer neuen Buchung.")
    }
}
