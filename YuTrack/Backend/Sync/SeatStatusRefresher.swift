import Foundation

// Holt die Plaetze aller Listen und Gruppen in einem Ruf und verteilt sie auf beide
// Verzeichnisse. Zwei Motoren ticken im selben Takt -- der zweite Ruf innerhalb weniger
// Sekunden brächte dieselbe Antwort und faellt deshalb aus.
@MainActor
final class SeatStatusRefresher {
    static let shared = SeatStatusRefresher()

    private var lastRefresh: Date = .distantPast
    private var isRunning = false

    func refresh(using backend: BackendEnvironment, minimumInterval: TimeInterval = 4) async {
        guard backend.isConfigured, !isRunning else { return }
        guard Date().timeIntervalSince(lastRefresh) >= minimumInterval else { return }
        isRunning = true
        defer { isRunning = false }

        guard let seats = try? await backend.entitlements.seats() else { return }
        lastRefresh = Date()
        ShoppingMemberDirectory.shared.setSeats(seats.filter { $0.kind == .list })
        FinanceGroupDirectory.shared.setSeats(seats.filter { $0.kind == .group })
    }
}

nonisolated enum SeatStatusSummary {
    // Eine Zeile fuer die Mitgliederliste: wie viele Plaetze ohne Pro es gibt und wie viele
    // belegt sind. Zu viele Personen fuer die Plaetze ist die Nachricht, die zaehlt.
    static func text(taken: Int, capacity: Int, proMembers: Int) -> String {
        if taken > capacity {
            return String(
                format: String(localized: "%lld Personen ohne YuTrack Pro, aber nur %lld Plätze: Wer kein Pro hat, kann gerade nur lesen. Je Mitglied mit Pro gibt es drei Plätze."),
                taken, capacity
            )
        }
        if capacity == 0 {
            return String(localized: "Niemand hier hat YuTrack Pro – ohne Pro-Mitglied gibt es keine Plätze für Personen ohne Pro.")
        }
        return String(
            format: String(localized: "%lld von %lld Plätzen für Personen ohne YuTrack Pro belegt (drei je Mitglied mit Pro, %lld mit Pro)."),
            taken, capacity, proMembers
        )
    }

    static func inviteText(freeSeats: Int, capacity: Int) -> String {
        if capacity == 0 {
            return String(localized: "Ohne ein Mitglied mit YuTrack Pro kann nur beitreten, wer selbst Pro hat.")
        }
        if freeSeats == 0 {
            return String(localized: "Alle Plätze für Personen ohne YuTrack Pro sind belegt – der Code funktioniert gerade nur für Personen mit Pro.")
        }
        if freeSeats == 1 {
            return String(localized: "Noch 1 Platz für eine Person ohne YuTrack Pro; wer Pro hat, kann immer beitreten.")
        }
        return String(format: String(localized: "Noch %lld Plätze für Personen ohne YuTrack Pro; wer Pro hat, kann immer beitreten."), freeSeats)
    }

    static func readOnlyText(taken: Int, capacity: Int) -> String {
        String(
            format: String(localized: "Hier sind %lld Personen ohne YuTrack Pro, aber nur %lld Plätze (drei je Mitglied mit Pro). Ändern geht wieder, sobald jemand Pro hat oder jemand geht – lesen kannst du weiter."),
            taken, capacity
        )
    }
}
