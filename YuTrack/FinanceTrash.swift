import Foundation
import SwiftData

// Wie lange Geloeschtes zurueckholbar bleibt -- eine Zahl fuer alle Bereiche.
nonisolated enum RecentlyDeletedPolicy {
    static let retention: TimeInterval = 30 * 24 * 60 * 60
    static let retentionDays = 30

    static func isExpired(deletedAt: Date, now: Date = Date()) -> Bool {
        deletedAt.addingTimeInterval(retention) <= now
    }
}

// Eine geloeschte Buchung, eingefroren. Anders als beim Einkauf bleibt die Buchung nicht als
// Zeile mit `deletedAt` stehen: an `Transaction` haengen Dutzende Abfragen, Aggregate, Budgets
// und Praedikate an der Grenze des Typecheckers -- jede muesste `deletedAt == nil` mitfuehren, und
// die erste vergessene zeigte Geloeschtes im Saldo. Stattdessen wandert die Buchung samt Belegen
// und Anteilen als Schnappschuss hierher und wird geloescht wie bisher; Zurueckholen legt sie
// mit **derselben Kennung** wieder an, und der Abgleich hebt den Grabstein auf dem Server auf.
@Model
final class FinanceTrashEntry {
    var id: UUID = UUID()
    var kindRaw: String = FinanceTrashKind.own.rawValue
    var groupID: UUID?
    var title: String = ""
    var amount: Double = 0
    var date: Date = Date()
    var category: String = ""
    var deletedAt: Date = Date()
    @Attribute(.externalStorage) var payload: Data?

    init(id: UUID, kind: FinanceTrashKind, groupID: UUID?, title: String, amount: Double, date: Date, category: String, payload: Data, deletedAt: Date = Date()) {
        self.id = id
        self.kindRaw = kind.rawValue
        self.groupID = groupID
        self.title = title
        self.amount = amount
        self.date = date
        self.category = category
        self.payload = payload
        self.deletedAt = deletedAt
    }

    var kind: FinanceTrashKind {
        FinanceTrashKind(rawValue: kindRaw) ?? .own
    }
}

nonisolated enum FinanceTrashKind: String, Sendable {
    case own
    case group
}

// Der Schnappschuss. Alles, was zum Wiederanlegen noetig ist -- die Kennungen bleiben dieselben,
// damit Server und andere Geraete die Buchung als zurueckgekehrt erkennen, nicht als neue.
nonisolated struct FinanceTrashSnapshot: Codable, Sendable {
    struct Attachment: Codable, Sendable {
        var id: UUID
        var fileName: String
        var typeIdentifier: String
        var createdAt: Date
        var remoteStoragePath: String?
        var sharedID: UUID?
        var createdBy: UUID?
        var data: Data?
    }

    struct Share: Codable, Sendable {
        var id: UUID
        var userID: UUID
        var amount: Double
        var createdBy: UUID?
        var createdAt: Date
    }

    struct Own: Codable, Sendable {
        var id: UUID
        var title: String
        var amount: Double
        var date: Date
        var category: String
        var recurrenceID: UUID?
        var notes: String
        var tagsRaw: String
        var groupShareID: UUID?
        var savingsPotID: UUID?
        var attachments: [Attachment]
    }

    struct Group: Codable, Sendable {
        var id: UUID
        var groupID: UUID
        var createdBy: UUID?
        var kindRaw: String
        var title: String
        var amount: Double
        var potAmount: Double
        var date: Date
        var category: String
        var notes: String
        var createdAt: Date
        var mentionedUserIDsRaw: String
        var shares: [Share]
        var attachments: [Attachment]
    }

    var own: Own?
    var group: Group?
}

@MainActor
enum FinanceTrash {
    static func moveToTrash(_ transaction: Transaction, in context: ModelContext, now: Date = Date()) {
        let snapshot = FinanceTrashSnapshot(own: FinanceTrashSnapshot.Own(
            id: transaction.id,
            title: transaction.title,
            amount: transaction.amount,
            date: transaction.date,
            category: transaction.category,
            recurrenceID: transaction.recurrenceID,
            notes: transaction.notes,
            tagsRaw: transaction.tagsRaw,
            groupShareID: transaction.groupShareID,
            savingsPotID: transaction.savingsPotID,
            attachments: transaction.attachments.map {
                FinanceTrashSnapshot.Attachment(
                    id: $0.id, fileName: $0.fileName, typeIdentifier: $0.typeIdentifier,
                    createdAt: $0.createdAt, remoteStoragePath: $0.remoteStoragePath,
                    sharedID: $0.sharedID, createdBy: nil, data: $0.data
                )
            }
        ), group: nil)
        guard let payload = try? JSONEncoder().encode(snapshot) else { return }

        context.insert(FinanceTrashEntry(
            id: transaction.id, kind: .own, groupID: nil,
            title: transaction.title, amount: transaction.amount, date: transaction.date,
            category: transaction.category, payload: payload, deletedAt: now
        ))
        context.delete(transaction)
    }

    static func moveToTrash(
        _ transaction: FinanceGroupTransaction,
        shares: [FinanceGroupShare],
        attachments: [FinanceGroupAttachment],
        in context: ModelContext,
        now: Date = Date()
    ) {
        let snapshot = FinanceTrashSnapshot(own: nil, group: FinanceTrashSnapshot.Group(
            id: transaction.id,
            groupID: transaction.groupID,
            createdBy: transaction.createdBy,
            kindRaw: transaction.kindRaw,
            title: transaction.title,
            amount: transaction.amount,
            potAmount: transaction.potAmount,
            date: transaction.date,
            category: transaction.category,
            notes: transaction.notes,
            createdAt: transaction.createdAt,
            mentionedUserIDsRaw: transaction.mentionedUserIDsRaw,
            shares: shares.map {
                FinanceTrashSnapshot.Share(id: $0.id, userID: $0.userID, amount: $0.amount, createdBy: $0.createdBy, createdAt: $0.createdAt)
            },
            attachments: attachments.map {
                FinanceTrashSnapshot.Attachment(
                    id: $0.id, fileName: $0.fileName, typeIdentifier: $0.typeIdentifier,
                    createdAt: $0.createdAt, remoteStoragePath: $0.remoteStoragePath,
                    sharedID: nil, createdBy: $0.createdBy, data: $0.data
                )
            }
        ))
        guard let payload = try? JSONEncoder().encode(snapshot) else { return }

        let signedAmount = transaction.kind == .income ? transaction.amount : -transaction.amount
        context.insert(FinanceTrashEntry(
            id: transaction.id, kind: .group, groupID: transaction.groupID,
            title: transaction.title, amount: signedAmount, date: transaction.date,
            category: transaction.category, payload: payload, deletedAt: now
        ))
        for share in shares { context.delete(share) }
        for attachment in attachments { context.delete(attachment) }
        context.delete(transaction)
    }

    // Zurueck mit derselben Kennung. Gibt `false` zurueck, wenn der Schnappschuss nicht lesbar
    // ist oder die Gruppe dazu nicht mehr existiert -- dann bleibt der Eintrag stehen, damit
    // nichts stillschweigend verschwindet.
    @discardableResult
    static func restore(_ entry: FinanceTrashEntry, in context: ModelContext) -> Bool {
        guard let payload = entry.payload,
              let snapshot = try? JSONDecoder().decode(FinanceTrashSnapshot.self, from: payload)
        else { return false }

        if let own = snapshot.own {
            let transaction = Transaction(
                title: own.title, amount: own.amount, date: own.date, category: own.category,
                recurrenceID: own.recurrenceID, notes: own.notes
            )
            transaction.id = own.id
            transaction.tagsRaw = own.tagsRaw
            transaction.groupShareID = own.groupShareID
            transaction.savingsPotID = own.savingsPotID
            context.insert(transaction)
            for saved in own.attachments {
                let attachment = TransactionAttachment(
                    fileName: saved.fileName, typeIdentifier: saved.typeIdentifier,
                    data: saved.data, transaction: transaction, createdAt: saved.createdAt
                )
                attachment.id = saved.id
                attachment.remoteStoragePath = saved.remoteStoragePath
                attachment.sharedID = saved.sharedID
                context.insert(attachment)
            }
        } else if let group = snapshot.group {
            let groupID = group.groupID
            let groupExists = ((try? context.fetchCount(FetchDescriptor<FinanceGroup>(
                predicate: #Predicate { $0.id == groupID }
            ))) ?? 0) > 0
            guard groupExists else { return false }

            let transaction = FinanceGroupTransaction(
                groupID: group.groupID,
                kind: FinanceGroupTransactionKind(rawValue: group.kindRaw) ?? .expense,
                title: group.title, amount: group.amount, potAmount: group.potAmount,
                date: group.date, category: group.category, notes: group.notes,
                createdBy: group.createdBy, createdAt: group.createdAt
            )
            transaction.id = group.id
            transaction.mentionedUserIDsRaw = group.mentionedUserIDsRaw
            context.insert(transaction)
            for saved in group.shares {
                let share = FinanceGroupShare(
                    transactionID: group.id, groupID: group.groupID, userID: saved.userID,
                    amount: saved.amount, createdBy: saved.createdBy, createdAt: saved.createdAt
                )
                share.id = saved.id
                context.insert(share)
            }
            for saved in group.attachments {
                let attachment = FinanceGroupAttachment(
                    transactionID: group.id, groupID: group.groupID,
                    fileName: saved.fileName, typeIdentifier: saved.typeIdentifier,
                    data: saved.data, createdBy: saved.createdBy, createdAt: saved.createdAt
                )
                attachment.id = saved.id
                attachment.remoteStoragePath = saved.remoteStoragePath
                context.insert(attachment)
            }
        } else {
            return false
        }

        context.delete(entry)
        return true
    }

    @discardableResult
    static func purgeExpired(in context: ModelContext, now: Date = Date()) -> Int {
        let entries = (try? context.fetch(FetchDescriptor<FinanceTrashEntry>())) ?? []
        let expired = entries.filter { RecentlyDeletedPolicy.isExpired(deletedAt: $0.deletedAt, now: now) }
        for entry in expired {
            context.delete(entry)
        }
        if !expired.isEmpty {
            try? context.save()
        }
        return expired.count
    }
}
