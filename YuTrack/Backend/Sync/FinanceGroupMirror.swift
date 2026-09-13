import Foundation
import SwiftData

// Der private Spiegel: wer einen Anteil an einer Gruppenausgabe traegt, bekommt dafuer eine
// Buchung im eigenen Konto -- so, wie es die Aufgabe verlangt. Die Buchung folgt dem Anteil
// (Betrag, Datum, Titel, Kategorie) und verschwindet mit ihm.
//
// **Angelegt wird sie genau einmal** (`mirrored`). Loescht der Nutzer die Spiegelung selbst,
// kommt sie nicht beim naechsten Abgleich zurueck -- eine Buchung, die immer wieder auftaucht,
// nachdem man sie entfernt hat, waere ein Fehler, den niemand versteht. Ein neuer Anteil legt
// eine neue an. Notizen und Tags, die der Nutzer an der Spiegelung ergaenzt, bleiben stehen.
@MainActor
enum FinanceGroupMirror {
    static func reconcile(
        userID: UUID,
        mirrored: inout Set<UUID>,
        in modelContext: ModelContext
    ) {
        let shares = ((try? modelContext.fetch(FetchDescriptor<FinanceGroupShare>())) ?? [])
            .filter { $0.userID == userID }
        let sharesByID = Dictionary(shares.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let transactionsByID = Dictionary(
            ((try? modelContext.fetch(FetchDescriptor<FinanceGroupTransaction>())) ?? []).map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        let groupsByID = Dictionary(
            ((try? modelContext.fetch(FetchDescriptor<FinanceGroup>())) ?? []).map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first }
        )

        let mirrors = ((try? modelContext.fetch(
            FetchDescriptor<Transaction>(predicate: #Predicate { $0.groupShareID != nil })
        )) ?? [])
        var mirrorsByShare: [UUID: Transaction] = [:]
        for mirror in mirrors {
            guard let shareID = mirror.groupShareID else { continue }
            if mirrorsByShare[shareID] == nil {
                mirrorsByShare[shareID] = mirror
            } else {
                modelContext.delete(mirror)
            }
        }

        // Anteil weg: Spiegel weg.
        for (shareID, mirror) in mirrorsByShare where sharesByID[shareID] == nil {
            modelContext.delete(mirror)
            mirrored.remove(shareID)
        }

        for share in shares {
            guard let transaction = transactionsByID[share.transactionID] else { continue }
            let title = title(for: transaction, group: groupsByID[transaction.groupID])
            let amount = -abs(share.amount)

            if let mirror = mirrorsByShare[share.id] {
                if mirror.title != title { mirror.title = title }
                if mirror.amount != amount { mirror.amount = amount }
                if mirror.date != transaction.date { mirror.date = transaction.date }
                if mirror.category != transaction.category { mirror.category = transaction.category }
                continue
            }

            guard !mirrored.contains(share.id) else { continue }
            let created = Transaction(
                title: title,
                amount: amount,
                date: transaction.date,
                category: transaction.category,
                notes: transaction.notes
            )
            created.groupShareID = share.id
            modelContext.insert(created)
            mirrored.insert(share.id)
        }
    }

    // Loest die Bindung, ohne die Buchung anzufassen -- fuer den Weg aus einer Gruppe hinaus.
    static func detach(shareIDs: Set<UUID>, in modelContext: ModelContext) {
        guard !shareIDs.isEmpty else { return }
        let mirrors = (try? modelContext.fetch(
            FetchDescriptor<Transaction>(predicate: #Predicate { $0.groupShareID != nil })
        )) ?? []
        for mirror in mirrors {
            guard let shareID = mirror.groupShareID, shareIDs.contains(shareID) else { continue }
            mirror.groupShareID = nil
        }
    }

    static func title(for transaction: FinanceGroupTransaction, group: FinanceGroup?) -> String {
        let base = transaction.kind == .deposit
            ? String(localized: "Einzahlung")
            : transaction.title
        guard let group, !group.name.isEmpty else { return base }
        return "\(base) · \(group.name)"
    }
}
