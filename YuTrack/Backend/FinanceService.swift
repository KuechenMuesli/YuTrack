import Foundation

// Auch hier spricht die App nur mit dem Protokoll. Die Finanzen haben keine Mitglieder: sie
// gehoeren einer Person, und die Richtlinien in der Datenbank fragen genau das ab.
nonisolated enum FinanceRecordKind: Sendable {
    case categories
    case transactions
    case recurring
    case budgets
    case attachments
}

nonisolated protocol FinanceSyncService: Sendable {
    func categories(changedSince: Date?) async throws -> [RemoteTransactionCategory]
    func transactions(changedSince: Date?) async throws -> [RemoteTransaction]
    func recurring(changedSince: Date?) async throws -> [RemoteRecurringTransaction]
    func budgets(changedSince: Date?) async throws -> [RemoteFinanceBudget]
    func attachments(changedSince: Date?) async throws -> [RemoteTransactionAttachment]

    func upsert(categories: [RemoteTransactionCategory]) async throws
    func upsert(transactions: [RemoteTransaction]) async throws
    func upsert(recurring: [RemoteRecurringTransaction]) async throws
    func upsert(budgets: [RemoteFinanceBudget]) async throws
    func upsert(attachments: [RemoteTransactionAttachment]) async throws

    func uploadAttachment(_ data: Data, ownerID: UUID, attachmentID: UUID) async throws -> String
    func downloadAttachment(path: String) async throws -> Data
    func deleteAttachment(path: String) async throws

    func markDeleted(_ ids: [UUID], of kind: FinanceRecordKind) async throws

    // Nur Kennung und Zeitstempel der Zeilen ab einem Zeitpunkt: die Sonde, mit der der Takt
    // entscheidet, ob er die Tabelle ueberhaupt noch einmal holen muss.
    func stamps(of kind: FinanceRecordKind, since: Date) async throws -> [RemoteRowStamp]
}

nonisolated struct UnconfiguredFinanceSyncService: FinanceSyncService {
    func categories(changedSince: Date?) async throws -> [RemoteTransactionCategory] { throw BackendError.notConfigured }
    func transactions(changedSince: Date?) async throws -> [RemoteTransaction] { throw BackendError.notConfigured }
    func recurring(changedSince: Date?) async throws -> [RemoteRecurringTransaction] { throw BackendError.notConfigured }
    func budgets(changedSince: Date?) async throws -> [RemoteFinanceBudget] { throw BackendError.notConfigured }
    func attachments(changedSince: Date?) async throws -> [RemoteTransactionAttachment] { throw BackendError.notConfigured }

    func upsert(categories: [RemoteTransactionCategory]) async throws { throw BackendError.notConfigured }
    func upsert(transactions: [RemoteTransaction]) async throws { throw BackendError.notConfigured }
    func upsert(recurring: [RemoteRecurringTransaction]) async throws { throw BackendError.notConfigured }
    func upsert(budgets: [RemoteFinanceBudget]) async throws { throw BackendError.notConfigured }
    func upsert(attachments: [RemoteTransactionAttachment]) async throws { throw BackendError.notConfigured }

    func uploadAttachment(_ data: Data, ownerID: UUID, attachmentID: UUID) async throws -> String { throw BackendError.notConfigured }
    func downloadAttachment(path: String) async throws -> Data { throw BackendError.notConfigured }
    func deleteAttachment(path: String) async throws { throw BackendError.notConfigured }

    func markDeleted(_ ids: [UUID], of kind: FinanceRecordKind) async throws { throw BackendError.notConfigured }
    func stamps(of kind: FinanceRecordKind, since: Date) async throws -> [RemoteRowStamp] { throw BackendError.notConfigured }
}
