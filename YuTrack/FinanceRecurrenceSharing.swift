import Foundation
import SwiftData

// Was an einer wiederkehrenden Buchung haengt, haengt an **jeder** ihrer Instanzen: ein Tag
// beschreibt, was hier wiederkehrt, und der Vertrag als Beleg gehoert zu jedem Monat, nicht nur
// zu dem, in dem man ihn abfotografiert hat.
//
// Die Entscheidung, welche Instanz welchen Beleg noch braucht, steht hier -- rein und ohne
// SwiftData, damit sie sich isoliert pruefen laesst. Das Kopieren selbst macht der Aufrufer.
nonisolated enum FinanceRecurrenceSharing {
    struct Placement: Equatable, Sendable {
        let transactionID: UUID
        let sharedID: UUID
    }

    // `sharedByInstance` sagt je Instanz, welche geteilten Belege sie schon traegt. Fehlende
    // werden in fester Reihenfolge zurueckgegeben: zwei Geraete duerfen nicht zu verschiedenen
    // Ergebnissen kommen, sonst legt jedes eine eigene Kopie an.
    static func missingPlacements(
        instances: [UUID],
        sharedByInstance: [UUID: Set<UUID>]
    ) -> [Placement] {
        let shared = sharedByInstance.values.reduce(into: Set<UUID>()) { $0.formUnion($1) }
        guard !shared.isEmpty else { return [] }

        let orderedShared = shared.sorted { $0.uuidString < $1.uuidString }
        return instances
            .sorted { $0.uuidString < $1.uuidString }
            .flatMap { instance -> [Placement] in
                let present = sharedByInstance[instance] ?? []
                return orderedShared
                    .filter { !present.contains($0) }
                    .map { Placement(transactionID: instance, sharedID: $0) }
            }
    }
}

// Das Kopieren. Getrennt vom Entscheiden darueber, damit oben rein bleibt, was pruefbar ist.
@MainActor
enum FinanceRecurrencePropagator {
    // Nach dem Bearbeiten einer Instanz: Schlagworte und geteilte Belege stehen danach an jeder
    // Instanz derselben Wiederholung -- auch an den laengst vergangenen -- und an der Vorlage,
    // damit kuenftige sie mitbekommen.
    static func propagate(from transaction: Transaction, in modelContext: ModelContext) {
        guard let recurrenceID = transaction.recurrenceID else { return }

        let siblings = instances(of: recurrenceID, in: modelContext)
        guard !siblings.isEmpty else { return }

        let tagsRaw = transaction.tagsRaw
        let savingsPotID = transaction.savingsPotID
        for sibling in siblings {
            if sibling.tagsRaw != tagsRaw {
                sibling.tagsRaw = tagsRaw
            }
            if sibling.savingsPotID != savingsPotID {
                sibling.savingsPotID = savingsPotID
            }
        }
        if let template = template(of: recurrenceID, in: modelContext) {
            template.tagsRaw = tagsRaw
            template.savingsPotID = savingsPotID
        }

        shareReceipts(among: siblings, in: modelContext)
    }

    // Ein geteilter Beleg, der an einer Instanz entfernt wird, verschwindet an allen: sonst
    // bliebe er an den uebrigen stehen und der naechste Abgleich traegt ihn wieder ein.
    static func removeShared(_ attachment: TransactionAttachment, in modelContext: ModelContext) {
        guard let sharedID = attachment.sharedID,
              let recurrenceID = attachment.transaction?.recurrenceID
        else { return }

        for sibling in instances(of: recurrenceID, in: modelContext) {
            for copy in sibling.attachments where copy.sharedID == sharedID && copy.id != attachment.id {
                modelContext.delete(copy)
            }
        }
    }

    // Beim Anlegen einer faelligen Instanz: sie startet mit den Schlagworten der Vorlage und
    // bekommt die geteilten Belege der Geschwister.
    static func adopt(
        _ transaction: Transaction,
        from template: RecurringTransaction,
        siblings: [Transaction],
        in modelContext: ModelContext
    ) {
        transaction.tagsRaw = template.tagsRaw
        transaction.savingsPotID = template.savingsPotID
        shareReceipts(among: siblings + [transaction], in: modelContext)
    }

    private static func shareReceipts(among instances: [Transaction], in modelContext: ModelContext) {
        var sources: [UUID: TransactionAttachment] = [:]
        var sharedByInstance: [UUID: Set<UUID>] = [:]

        for instance in instances {
            var present: Set<UUID> = []
            for attachment in instance.attachments {
                guard let sharedID = attachment.sharedID else { continue }
                present.insert(sharedID)
                // Ohne Inhalt laesst sich nichts kopieren -- der Download steht noch aus. Der
                // naechste Durchgang holt es nach, sobald die Datei da ist.
                if sources[sharedID] == nil, attachment.data != nil {
                    sources[sharedID] = attachment
                }
            }
            sharedByInstance[instance.id] = present
        }

        guard !sources.isEmpty else { return }

        let byID = Dictionary(instances.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let placements = FinanceRecurrenceSharing.missingPlacements(
            instances: instances.map(\.id),
            sharedByInstance: sharedByInstance
        )

        for placement in placements {
            guard let target = byID[placement.transactionID],
                  let source = sources[placement.sharedID]
            else { continue }

            let copy = TransactionAttachment(
                fileName: source.fileName,
                typeIdentifier: source.typeIdentifier,
                data: source.data,
                transaction: target,
                createdAt: source.createdAt
            )
            copy.sharedID = placement.sharedID
            modelContext.insert(copy)
        }
    }

    private static func instances(of recurrenceID: UUID, in modelContext: ModelContext) -> [Transaction] {
        let descriptor = FetchDescriptor<Transaction>(
            predicate: #Predicate<Transaction> { $0.recurrenceID == recurrenceID }
        )
        return (try? modelContext.fetch(descriptor)) ?? []
    }

    private static func template(of recurrenceID: UUID, in modelContext: ModelContext) -> RecurringTransaction? {
        let descriptor = FetchDescriptor<RecurringTransaction>(
            predicate: #Predicate<RecurringTransaction> { $0.id == recurrenceID }
        )
        return (try? modelContext.fetch(descriptor))?.first
    }
}
