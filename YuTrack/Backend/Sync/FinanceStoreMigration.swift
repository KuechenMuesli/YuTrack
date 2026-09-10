import Foundation
import SwiftData

// Wie beim Einkauf: die Finanzen ziehen aus dem iCloud-gespiegelten Speicher in einen eigenen,
// rein lokalen um. Der alte Speicher wird nicht angeruehrt und bleibt als Rueckfall liegen --
// zusammen mit iCloud und dem Server sind das drei Stellen, an denen die Daten noch stehen.
@MainActor
enum FinanceStoreMigration {
    private static let completedKey = "financeStoreMigrationCompleted"

    static func runIfNeeded(into container: ModelContainer) {
        guard !UserDefaults.standard.bool(forKey: completedKey) else { return }
        guard FileManager.default.fileExists(atPath: YuTrackModelContainer.legacyStoreURL.path(percentEncoded: false)) else {
            UserDefaults.standard.set(true, forKey: completedKey)
            return
        }

        do {
            let legacy = try legacyContainer()
            let source = ModelContext(legacy)
            let target = ModelContext(container)

            let moved = copy(from: source, to: target)
            try target.save()

            UserDefaults.standard.set(true, forKey: completedKey)
            print("[YuTrack] Finanzen umgezogen: \(moved.transactions) Buchungen, \(moved.categories) Kategorien, \(moved.recurring) Vorlagen, \(moved.budgets) Budgets, \(moved.attachments) Belege")
        } catch {
            // Nicht als erledigt vermerken: beim naechsten Start noch einmal versuchen.
            print("[YuTrack] Umzug der Finanzen fehlgeschlagen: \(error)")
        }
    }

    // Gelesen wird aus einer Kopie: die Datei ist vom laufenden Container schon geoeffnet, und
    // zwei Zugriffe auf dieselbe SQLite-Datei sind der zuverlaessige Weg in eine Sperre.
    private static func legacyContainer() throws -> ModelContainer {
        let copyURL = try copyOfLegacyStore()
        let schema = Schema(YuTrackModelContainer.financeModels)
        let configuration = ModelConfiguration("legacyFinance", schema: schema, url: copyURL, cloudKitDatabase: .none)
        return try ModelContainer(for: schema, configurations: [configuration])
    }

    private static func copyOfLegacyStore() throws -> URL {
        let source = YuTrackModelContainer.legacyStoreURL
        let directory = FileManager.default.temporaryDirectory
            .appending(path: "finance-migration", directoryHint: .isDirectory)
        try? FileManager.default.removeItem(at: directory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let target = directory.appending(path: source.lastPathComponent)
        // Ausgelagerte Blobs stehen NICHT in der Store-Datei: `@Attribute(.externalStorage)` legt
        // sie in einem Nachbarverzeichnis `.<name>_SUPPORT` ab. Wer es nicht mitkopiert, liest
        // spaeter `nil` -- und zwar nur bei den grossen, denn kleine schreibt Core Data direkt in
        // die Datei. Ein Beleg von 20 kB kam also an, einer von 2 MB nicht.
        let support = supportDirectory(for: source)
        if FileManager.default.fileExists(atPath: support.path(percentEncoded: false)) {
            try? FileManager.default.copyItem(at: support, to: supportDirectory(for: target))
        }

        // Die Begleitdateien gehoeren dazu, sonst fehlt alles, was noch im Journal steht.
        for suffix in ["", "-wal", "-shm"] {
            let from = URL(fileURLWithPath: source.path(percentEncoded: false) + suffix)
            guard FileManager.default.fileExists(atPath: from.path(percentEncoded: false)) else { continue }
            try FileManager.default.copyItem(
                at: from,
                to: URL(fileURLWithPath: target.path(percentEncoded: false) + suffix)
            )
        }
        return target
    }

    // Core Data nennt das Verzeichnis nach der Store-Datei: `default.store` -> `.default_SUPPORT`.
    private static func supportDirectory(for store: URL) -> URL {
        store.deletingLastPathComponent()
            .appending(path: ".\(store.deletingPathExtension().lastPathComponent)_SUPPORT")
    }

    private struct Counts {
        var transactions = 0
        var categories = 0
        var recurring = 0
        var budgets = 0
        var attachments = 0
    }

    private static func copy(from source: ModelContext, to target: ModelContext) -> Counts {
        var counts = Counts()

        // Schon vorhandene Kennungen ueberspringen: der Umzug muss sich wiederholen lassen, ohne
        // zu verdoppeln -- er kann beim ersten Versuch mittendrin abgebrochen sein.
        let existingCategories = Set(((try? target.fetch(FetchDescriptor<TransactionCategory>())) ?? []).map(\.id))
        for category in (try? source.fetch(FetchDescriptor<TransactionCategory>())) ?? []
        where !existingCategories.contains(category.id) {
            let copy = TransactionCategory(
                name: category.name,
                emoji: category.emoji,
                sortOrder: category.sortOrder,
                monthlyBudget: category.monthlyBudget
            )
            copy.id = category.id
            target.insert(copy)
            counts.categories += 1
        }

        var transactionsByID: [UUID: Transaction] = [:]
        let existingTransactions = Set(((try? target.fetch(FetchDescriptor<Transaction>())) ?? []).map(\.id))
        for transaction in (try? source.fetch(FetchDescriptor<Transaction>())) ?? []
        where !existingTransactions.contains(transaction.id) {
            let copy = Transaction(
                title: transaction.title,
                amount: transaction.amount,
                date: transaction.date,
                category: transaction.category,
                recurrenceID: transaction.recurrenceID,
                notes: transaction.notes
            )
            copy.id = transaction.id
            target.insert(copy)
            transactionsByID[transaction.id] = copy
            counts.transactions += 1
        }

        // Die Belege inklusive ihrer Dateien: der Server traegt sie noch nicht, ueber ihn kaemen
        // sie nie zurueck.
        let existingAttachments = Set(((try? target.fetch(FetchDescriptor<TransactionAttachment>())) ?? []).map(\.id))
        for attachment in (try? source.fetch(FetchDescriptor<TransactionAttachment>())) ?? []
        where !existingAttachments.contains(attachment.id) {
            let copy = TransactionAttachment(
                fileName: attachment.fileName,
                typeIdentifier: attachment.typeIdentifier,
                data: attachment.data,
                createdAt: attachment.createdAt
            )
            copy.id = attachment.id
            copy.sharedID = attachment.sharedID
            copy.transaction = attachment.transaction.flatMap { transactionsByID[$0.id] }
            target.insert(copy)
            counts.attachments += 1
        }

        let existingRecurring = Set(((try? target.fetch(FetchDescriptor<RecurringTransaction>())) ?? []).map(\.id))
        for recurring in (try? source.fetch(FetchDescriptor<RecurringTransaction>())) ?? []
        where !existingRecurring.contains(recurring.id) {
            let copy = RecurringTransaction(
                title: recurring.title,
                amount: recurring.amount,
                category: recurring.category,
                startDate: recurring.startDate,
                intervalValue: recurring.intervalValue,
                intervalUnit: RecurringTransactionIntervalUnit(rawValue: recurring.intervalUnitRawValue) ?? .month,
                isActive: recurring.isActive,
                createdAt: recurring.createdAt
            )
            copy.id = recurring.id
            copy.reminderLeadTimesRaw = recurring.reminderLeadTimesRaw
            copy.reminderLeadTimeMinutes = recurring.reminderLeadTimeMinutes
            copy.tagsRaw = recurring.tagsRaw
            target.insert(copy)
            counts.recurring += 1
        }

        let existingBudgets = Set(((try? target.fetch(FetchDescriptor<FinanceBudget>())) ?? []).map(\.id))
        for budget in (try? source.fetch(FetchDescriptor<FinanceBudget>())) ?? []
        where !existingBudgets.contains(budget.id) {
            let copy = FinanceBudget(name: budget.name, sortOrder: budget.sortOrder, createdAt: budget.createdAt)
            copy.id = budget.id
            copy.categoryNamesRaw = budget.categoryNamesRaw
            copy.titleFiltersRaw = budget.titleFiltersRaw
            copy.tagFiltersRaw = budget.tagFiltersRaw
            copy.limitsRaw = budget.limitsRaw
            copy.selectedPeriodRaw = budget.selectedPeriodRaw
            target.insert(copy)
            counts.budgets += 1
        }

        return counts
    }
}
