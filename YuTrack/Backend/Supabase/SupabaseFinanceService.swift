import Foundation

// Die Spaltennamen der Finanztabellen -- wie beim Einkauf bleiben sie in diesem Ordner. Jede
// Zeile kodiert ihre leeren Felder von Hand als `null`: Swift laesst `nil` sonst weg, und ein
// Upsert aendert keine Spalte, die er nicht bekommt.
nonisolated struct SupabaseTransactionRow: Codable, Sendable {
    // `updated_at` fehlt absichtlich -- das setzt der Server. Alles andere wird ausdruecklich
    // kodiert, auch wenn es leer ist: ein Upsert aendert keine Spalte, die er nicht bekommt.
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(owner_id, forKey: .owner_id)
        try container.encode(title, forKey: .title)
        try container.encode(amount, forKey: .amount)
        try container.encode(date, forKey: .date)
        try container.encode(category, forKey: .category)
        try container.encode(notes, forKey: .notes)
        try container.encode(tags, forKey: .tags)
        try container.encode(recurrence_id, forKey: .recurrence_id)
        try container.encode(group_share_id, forKey: .group_share_id)
        try container.encode(deleted_at, forKey: .deleted_at)
    }

    var id: UUID
    var owner_id: UUID
    var title: String
    var amount: Double
    var date: Date
    var category: String
    var notes: String
    var tags: String
    var recurrence_id: UUID?
    var group_share_id: UUID?
    var deleted_at: Date?

    init(_ value: RemoteTransaction) {
        id = value.id
        owner_id = value.ownerID
        title = value.title
        amount = value.amount
        date = value.date
        category = value.category
        notes = value.notes
        tags = value.tagsRaw
        recurrence_id = value.recurrenceID
        group_share_id = value.groupShareID
        deleted_at = value.deletedAt
    }

    var remote: RemoteTransaction {
        RemoteTransaction(
            id: id, ownerID: owner_id, title: title, amount: amount, date: date,
            category: category, notes: notes, tagsRaw: tags, recurrenceID: recurrence_id,
            groupShareID: group_share_id,
            updatedAt: updated_at ?? Date.distantPast, deletedAt: deleted_at
        )
    }

    var updated_at: Date?
}

nonisolated struct SupabaseTransactionCategoryRow: Codable, Sendable {
    // `updated_at` fehlt absichtlich -- das setzt der Server. Alles andere wird ausdruecklich
    // kodiert, auch wenn es leer ist: ein Upsert aendert keine Spalte, die er nicht bekommt.
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(owner_id, forKey: .owner_id)
        try container.encode(name, forKey: .name)
        try container.encode(emoji, forKey: .emoji)
        try container.encode(sort_order, forKey: .sort_order)
        try container.encode(monthly_budget, forKey: .monthly_budget)
        try container.encode(deleted_at, forKey: .deleted_at)
    }

    var id: UUID
    var owner_id: UUID
    var name: String
    var emoji: String
    var sort_order: Int
    var monthly_budget: Double
    var updated_at: Date?
    var deleted_at: Date?

    init(_ value: RemoteTransactionCategory) {
        id = value.id
        owner_id = value.ownerID
        name = value.name
        emoji = value.emoji
        sort_order = value.sortOrder
        monthly_budget = value.monthlyBudget
        updated_at = nil
        deleted_at = value.deletedAt
    }

    var remote: RemoteTransactionCategory {
        RemoteTransactionCategory(
            id: id, ownerID: owner_id, name: name, emoji: emoji, sortOrder: sort_order,
            monthlyBudget: monthly_budget, updatedAt: updated_at ?? Date.distantPast,
            deletedAt: deleted_at
        )
    }
}

nonisolated struct SupabaseRecurringRow: Codable, Sendable {
    // `updated_at` fehlt absichtlich -- das setzt der Server. Alles andere wird ausdruecklich
    // kodiert, auch wenn es leer ist: ein Upsert aendert keine Spalte, die er nicht bekommt.
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(owner_id, forKey: .owner_id)
        try container.encode(title, forKey: .title)
        try container.encode(amount, forKey: .amount)
        try container.encode(category, forKey: .category)
        try container.encode(start_date, forKey: .start_date)
        try container.encode(interval_value, forKey: .interval_value)
        try container.encode(interval_unit, forKey: .interval_unit)
        try container.encode(is_active, forKey: .is_active)
        try container.encode(reminder_lead_times, forKey: .reminder_lead_times)
        try container.encode(tags, forKey: .tags)
        try container.encode(created_at, forKey: .created_at)
        try container.encode(deleted_at, forKey: .deleted_at)
    }

    var id: UUID
    var owner_id: UUID
    var title: String
    var amount: Double
    var category: String
    var start_date: Date
    var interval_value: Int
    var interval_unit: String
    var is_active: Bool
    var reminder_lead_times: String
    var tags: String
    var created_at: Date
    var updated_at: Date?
    var deleted_at: Date?

    init(_ value: RemoteRecurringTransaction) {
        id = value.id
        owner_id = value.ownerID
        title = value.title
        amount = value.amount
        category = value.category
        start_date = value.startDate
        interval_value = value.intervalValue
        interval_unit = value.intervalUnit
        is_active = value.isActive
        reminder_lead_times = value.reminderLeadTimes
        tags = value.tags
        created_at = value.createdAt
        updated_at = nil
        deleted_at = value.deletedAt
    }

    var remote: RemoteRecurringTransaction {
        RemoteRecurringTransaction(
            id: id, ownerID: owner_id, title: title, amount: amount, category: category,
            startDate: start_date, intervalValue: interval_value, intervalUnit: interval_unit,
            isActive: is_active, reminderLeadTimes: reminder_lead_times, tags: tags,
            createdAt: created_at,
            updatedAt: updated_at ?? Date.distantPast, deletedAt: deleted_at
        )
    }
}

nonisolated struct SupabaseFinanceBudgetRow: Codable, Sendable {
    // `updated_at` fehlt absichtlich -- das setzt der Server. Alles andere wird ausdruecklich
    // kodiert, auch wenn es leer ist: ein Upsert aendert keine Spalte, die er nicht bekommt.
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(owner_id, forKey: .owner_id)
        try container.encode(name, forKey: .name)
        try container.encode(sort_order, forKey: .sort_order)
        try container.encode(category_names, forKey: .category_names)
        try container.encode(title_filters, forKey: .title_filters)
        try container.encode(tag_filters, forKey: .tag_filters)
        try container.encode(limits, forKey: .limits)
        try container.encode(selected_period, forKey: .selected_period)
        try container.encode(created_at, forKey: .created_at)
        try container.encode(deleted_at, forKey: .deleted_at)
    }

    var id: UUID
    var owner_id: UUID
    var name: String
    var sort_order: Int
    var category_names: String
    var title_filters: String
    var tag_filters: String
    var limits: String
    var selected_period: String
    var created_at: Date
    var updated_at: Date?
    var deleted_at: Date?

    init(_ value: RemoteFinanceBudget) {
        id = value.id
        owner_id = value.ownerID
        name = value.name
        sort_order = value.sortOrder
        category_names = value.categoryNames
        title_filters = value.titleFilters
        tag_filters = value.tagFilters
        limits = value.limits
        selected_period = value.selectedPeriod
        created_at = value.createdAt
        updated_at = nil
        deleted_at = value.deletedAt
    }

    var remote: RemoteFinanceBudget {
        RemoteFinanceBudget(
            id: id, ownerID: owner_id, name: name, sortOrder: sort_order,
            categoryNames: category_names, titleFilters: title_filters,
            tagFilters: tag_filters, limits: limits,
            selectedPeriod: selected_period, createdAt: created_at,
            updatedAt: updated_at ?? Date.distantPast, deletedAt: deleted_at
        )
    }
}

nonisolated struct SupabaseAttachmentRow: Codable, Sendable {
    // `updated_at` fehlt absichtlich -- das setzt der Server. Alles andere wird ausdruecklich
    // kodiert, auch wenn es leer ist: ein Upsert aendert keine Spalte, die er nicht bekommt.
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(owner_id, forKey: .owner_id)
        try container.encode(transaction_id, forKey: .transaction_id)
        try container.encode(file_name, forKey: .file_name)
        try container.encode(type_identifier, forKey: .type_identifier)
        try container.encode(storage_path, forKey: .storage_path)
        try container.encode(shared_id, forKey: .shared_id)
        try container.encode(created_at, forKey: .created_at)
        try container.encode(deleted_at, forKey: .deleted_at)
    }

    var id: UUID
    var owner_id: UUID
    var transaction_id: UUID
    var file_name: String
    var type_identifier: String
    var storage_path: String?
    var shared_id: UUID?
    var created_at: Date
    var updated_at: Date?
    var deleted_at: Date?

    init(_ value: RemoteTransactionAttachment) {
        id = value.id
        owner_id = value.ownerID
        transaction_id = value.transactionID
        file_name = value.fileName
        type_identifier = value.typeIdentifier
        storage_path = value.storagePath
        shared_id = value.sharedID
        created_at = value.createdAt
        updated_at = nil
        deleted_at = value.deletedAt
    }

    var remote: RemoteTransactionAttachment {
        RemoteTransactionAttachment(
            id: id, ownerID: owner_id, transactionID: transaction_id, fileName: file_name,
            typeIdentifier: type_identifier, storagePath: storage_path, sharedID: shared_id,
            createdAt: created_at,
            updatedAt: updated_at ?? Date.distantPast, deletedAt: deleted_at
        )
    }
}

nonisolated struct SupabaseFinanceService: FinanceSyncService {
    static let bucket = "finance-attachments"

    let transport: SupabaseTransport
    let sessions: SupabaseSessionProviding

    func categories(changedSince: Date?) async throws -> [RemoteTransactionCategory] {
        try await fetch(SupabaseTransactionCategoryRow.self, from: "transaction_categories", changedSince: changedSince).map(\.remote)
    }

    func transactions(changedSince: Date?) async throws -> [RemoteTransaction] {
        try await fetch(SupabaseTransactionRow.self, from: "transactions", changedSince: changedSince).map(\.remote)
    }

    func recurring(changedSince: Date?) async throws -> [RemoteRecurringTransaction] {
        try await fetch(SupabaseRecurringRow.self, from: "recurring_transactions", changedSince: changedSince).map(\.remote)
    }

    func budgets(changedSince: Date?) async throws -> [RemoteFinanceBudget] {
        try await fetch(SupabaseFinanceBudgetRow.self, from: "finance_budgets", changedSince: changedSince).map(\.remote)
    }

    func attachments(changedSince: Date?) async throws -> [RemoteTransactionAttachment] {
        try await fetch(SupabaseAttachmentRow.self, from: "transaction_attachments", changedSince: changedSince).map(\.remote)
    }

    func upsert(categories: [RemoteTransactionCategory]) async throws {
        try await upsert(categories.map(SupabaseTransactionCategoryRow.init), into: "transaction_categories")
    }

    func upsert(transactions: [RemoteTransaction]) async throws {
        try await upsert(transactions.map(SupabaseTransactionRow.init), into: "transactions")
    }

    func upsert(recurring: [RemoteRecurringTransaction]) async throws {
        try await upsert(recurring.map(SupabaseRecurringRow.init), into: "recurring_transactions")
    }

    func upsert(budgets: [RemoteFinanceBudget]) async throws {
        try await upsert(budgets.map(SupabaseFinanceBudgetRow.init), into: "finance_budgets")
    }

    func upsert(attachments: [RemoteTransactionAttachment]) async throws {
        try await upsert(attachments.map(SupabaseAttachmentRow.init), into: "transaction_attachments")
    }

    // Der Pfad traegt die Nutzerkennung voran -- damit steht die Berechtigung im Namen, wie bei
    // den Artikelbildern auch. **Klein geschrieben**: `uuidString` liefert Grossbuchstaben, und
    // ein Vergleich mit `auth.uid()` als Text waere damit nie wahr. Die Richtlinie vergleicht
    // inzwischen als `uuid`, aber der Pfad soll auch beim Nachsehen im Dashboard passen.
    func uploadAttachment(_ data: Data, ownerID: UUID, attachmentID: UUID) async throws -> String {
        let path = "\(ownerID.uuidString.lowercased())/\(attachmentID.uuidString.lowercased())"
        let request = try transport.storageRequest(
            bucket: Self.bucket,
            objectPath: path,
            method: "POST",
            accessToken: try await sessions.accessToken(),
            contentType: "application/octet-stream",
            body: data
        )
        _ = try await transport.send(request)
        return path
    }

    func downloadAttachment(path: String) async throws -> Data {
        let request = try transport.storageRequest(
            bucket: Self.bucket,
            objectPath: path,
            method: "GET",
            accessToken: try await sessions.accessToken()
        )
        return try await transport.send(request)
    }

    func deleteAttachment(path: String) async throws {
        let request = try transport.storageRequest(
            bucket: Self.bucket,
            objectPath: path,
            method: "DELETE",
            accessToken: try await sessions.accessToken()
        )
        _ = try await transport.send(request)
    }

    func markDeleted(_ ids: [UUID], of kind: FinanceRecordKind) async throws {
        try await transport.markDeleted(ids, in: Self.table(for: kind), accessToken: try await sessions.accessToken())
    }

    func stamps(of kind: FinanceRecordKind, since: Date) async throws -> [RemoteRowStamp] {
        let request = try transport.restRequest(
            table: Self.table(for: kind),
            method: "GET",
            query: [
                URLQueryItem(name: "select", value: "id,updated_at"),
                URLQueryItem(name: "updated_at", value: "gte.\(SupabaseDate.string(from: since))")
            ],
            accessToken: try await sessions.accessToken()
        )
        let data = try await transport.send(request)
        return try transport.decode([SupabaseRowStampRow].self, from: data).map(\.remote)
    }

    private static func table(for kind: FinanceRecordKind) -> String {
        switch kind {
        case .categories: "transaction_categories"
        case .transactions: "transactions"
        case .recurring: "recurring_transactions"
        case .budgets: "finance_budgets"
        case .attachments: "transaction_attachments"
        }
    }

    private func fetch<Row: Decodable>(_ type: Row.Type, from table: String, changedSince: Date?) async throws -> [Row] {
        var query = [URLQueryItem(name: "select", value: "*")]
        if let changedSince {
            query.append(URLQueryItem(name: "updated_at", value: "gt.\(SupabaseDate.string(from: changedSince))"))
        }

        let request = try transport.restRequest(
            table: table,
            method: "GET",
            query: query,
            accessToken: try await sessions.accessToken()
        )
        let data = try await transport.send(request)
        return try transport.decode([Row].self, from: data)
    }

    // In Haeppchen: eine abgewiesene Zeile darf die uebrigen nicht mitreissen -- dieselbe
    // Erfahrung wie beim Einkauf.
    private func upsert<Row: Encodable>(_ rows: [Row], into table: String) async throws {
        guard !rows.isEmpty else { return }

        for chunk in stride(from: 0, to: rows.count, by: 100).map({ Array(rows[$0..<min($0 + 100, rows.count)]) }) {
            let body = try SupabaseDate.encoder().encode(chunk)
            let request = try transport.restRequest(
                table: table,
                method: "POST",
                accessToken: try await sessions.accessToken(),
                prefer: .upsert,
                body: body
            )
            _ = try await transport.send(request)
        }
    }
}
