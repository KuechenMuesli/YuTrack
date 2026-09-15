import SwiftData
import SwiftUI

// Die Anleitung zur Kurzbefehle-Automation. Anlegen kann die App sie nicht -- eine Automation
// entsteht nur in Kurzbefehle selbst --, aber die Schritte sind drei, und hier stehen sie.
struct WalletAutomationSettingsView: View {
    @Environment(\.appTheme) private var theme: AppTheme
    @Environment(\.openURL) private var openURL
    @Query(filter: #Predicate<Transaction> { $0.needsReview }) private var unreviewed: [Transaction]

    var body: some View {
        List {
            Section {
                Text("Jede Zahlung mit Apple Pay am Terminal wird von selbst zur Buchung – ohne die App zu öffnen. Die Kategorie merkt sich YuTrack je Händler; die erste Buchung eines Händlers landet in „Sonstiges“ und steht oben in den Finanzen unter „Zu prüfen“.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            Section {
                step(1, "Kurzbefehle öffnen, unten „Automation“, dann „Neue Automation“.")
                step(2, "„Transaktion“ wählen, deine Karte(n) ankreuzen, „Sofort ausführen“ einschalten.")
                step(3, "Als Aktion „Zahlung aus Wallet buchen“ aus YuTrack wählen und aus „Kurzbefehl-Eingabe“ den Händler in „Händler“ und den Betrag in „Betrag“ ziehen. Karte und Zeitpunkt sind optional.")
            } header: {
                Text("Einrichten")
            } footer: {
                Text("Die Automation läuft nur bei Zahlungen am Terminal (NFC), nicht bei Käufen im Web oder in Apps. Erstattungen kommen als negativer Betrag an und werden zur Einnahme.")
            }

            Section {
                Button {
                    if let url = URL(string: "shortcuts://") {
                        openURL(url)
                    }
                } label: {
                    Label("Kurzbefehle öffnen", systemImage: "arrow.up.forward.app")
                }
            }

            Section {
                LabeledContent("Zu prüfende Buchungen") {
                    Text("\(unreviewed.count)")
                }
            } footer: {
                Text("Buchungen aus Wallet tragen das Schlagwort „Wallet“ und stehen oben in den Finanzen unter „Zu prüfen“. Die Kapsel darunter übernimmt sie so; wer sie öffnet und speichert, lehrt die Kategorie für diesen Händler.")
            }
        }
        .navigationTitle("Zahlungen aus Wallet")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func step(_ number: Int, _ text: LocalizedStringResource) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text("\(number)")
                .font(.subheadline.weight(.bold))
                .foregroundStyle(theme.primaryAccent)
                .frame(width: 22, height: 22)
                .background(theme.primaryAccent.opacity(0.14), in: Circle())
            Text(text)
        }
    }
}
