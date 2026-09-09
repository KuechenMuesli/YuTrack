import Foundation
import SwiftData

enum ShoppingDataMigrations {
    private static let currentVersion = 6
    private static let versionKey = "shoppingDataMigrationVersion"

    @MainActor
    static func runIfNeeded(in context: ModelContext) {
        let installedVersion = UserDefaults.standard.integer(forKey: versionKey)

        // Laeuft bei jedem Start und nicht in einem einmaligen Zweig: sobald ein zweites
        // Geraet dazukommt, kann der Abgleich jederzeit neue Doppel anlegen.
        deduplicateShoppingListsAndItems(in: context)
        deduplicateCategories(in: context)
        deduplicateCategoryRules(in: context)

        guard installedVersion < currentVersion else { return }

        if installedVersion < 1 {
            normalizeShoppingUnits(in: context)
        }

        if installedVersion < 2 {
            removeDuplicateSingletons(in: context)
        }

        if installedVersion < 3 {
            clearStaleShareState(in: context)
        }

        if installedVersion < 4 {
            migrateSingleReminderToList(in: context)
        }

        if installedVersion < 5 {
            migrateCategoryBudgetsToBudgetObjects(in: context)
        }

        UserDefaults.standard.set(currentVersion, forKey: versionKey)
    }

    // Fuer iCloud mussten die @Attribute(.unique) weichen -- CloudKit kennt sie nicht.
    // Eindeutigkeit erzwingt jetzt der Code, nach demselben Muster wie
    // DailyCalorieTargetLog.upsert: aeltesten Treffer behalten, alle weiteren loeschen.
    // Die Kategorien liegen inzwischen in `deduplicateCategories`: sie brauchen den Namen als
    // Kriterium und muessen bei jedem Start laufen, nicht nur einmal.
    @MainActor
    static func removeDuplicateSingletons(in context: ModelContext) {
        guard let settings = try? context.fetch(
            FetchDescriptor<UserSettings>(sortBy: [SortDescriptor(\.id)])
        ), settings.count > 1 else { return }

        for extra in settings.dropFirst() {
            context.delete(extra)
        }
        try? context.save()
    }

    // Der Abgleich legt dieselbe Kategorie mehrfach an: ein neues Geraet findet beim ersten Blick
    // in die Finanzen noch keine Kategorien, seedet die Standardliste und bekommt kurz darauf
    // dieselben Namen aus iCloud -- mit anderen UUIDs. Verglichen wird deshalb der **Name**, nicht
    // die id; nach id ist keines dieser Paare ein Duplikat, und genau darum blieben sie stehen.
    // Bei Artikeln waere der Name das falsche Kriterium ("2x Brot"), bei einer Kategorie ist ein
    // zweiter gleichen Namens immer ein Fehler.
    //
    // Welche Kopie ueberlebt, muss auf jedem Geraet dieselbe sein -- deshalb die id als letztes
    // Ordnungsmerkmal. Ohne sie behaelt Geraet A die eine und Geraet B die andere, und nach dem
    // naechsten Abgleich sind beide geloescht.
    @MainActor
    static func deduplicateCategories(in context: ModelContext) {
        var didChange = false

        let transactionCategories = (try? context.fetch(FetchDescriptor<TransactionCategory>())) ?? []
        let transactionCandidates = transactionCategories.map {
            DuplicateCandidate(
                key: ShoppingCategoryDefaults.normalized($0.name),
                rank: Double($0.sortOrder),
                id: $0.id.uuidString
            )
        }
        for index in indicesToRemove(from: transactionCandidates) {
            context.delete(transactionCategories[index])
            didChange = true
        }

        // Eine Einkaufskategorie gilt nur in ihrem Layout -- derselbe Name in zwei Layouts ist
        // gewollt und darf nicht zusammenfallen.
        let shoppingCategories = (try? context.fetch(FetchDescriptor<ShoppingCategory>())) ?? []
        let shoppingCandidates = shoppingCategories.map { category -> DuplicateCandidate in
            let name = ShoppingCategoryDefaults.normalized(category.name)
            let layout = category.layout?.id.uuidString ?? "ohne Layout"
            return DuplicateCandidate(
                key: name.isEmpty ? "" : "\(layout)|\(name)",
                rank: category.createdAt.timeIntervalSince1970,
                id: category.id.uuidString
            )
        }
        for index in indicesToRemove(from: shoppingCandidates) {
            context.delete(shoppingCategories[index])
            didChange = true
        }

        if didChange {
            try? context.save()
        }
    }

    // Der Refiler legte bei jedem Layoutwechsel eine neue Regel an, statt die vorhandene zu
    // aendern. Zwei Regeln fuer dasselbe Layout und denselben Artikel widersprechen sich, und beim
    // Nachschlagen gewann die zufaellig neuere -- ein von Hand einsortierter Artikel lag nach einem
    // Wechsel hin und zurueck ploetzlich woanders. Behalten wird die zuletzt geschriebene: sie ist
    // die letzte Entscheidung, die jemand getroffen hat.
    //
    // Laeuft bei jedem Start und nicht in einem einmaligen Zweig -- aus demselben Grund wie die
    // beiden Schritte darueber.
    @MainActor
    static func deduplicateCategoryRules(in context: ModelContext) {
        let rules = (try? context.fetch(
            FetchDescriptor<ShoppingCategoryRule>(sortBy: [SortDescriptor(\.updatedAt, order: .reverse)])
        )) ?? []
        guard rules.count > 1 else { return }

        let candidates = rules.map { rule in
            DuplicateCandidate(
                key: rule.layout.map { "\($0.id.uuidString)|\(rule.normalizedItemName)" } ?? "",
                rank: -rule.updatedAt.timeIntervalSinceReferenceDate,
                id: rule.id.uuidString
            )
        }

        let removal = indicesToRemove(from: candidates)
        guard !removal.isEmpty else { return }

        for index in removal {
            context.delete(rules[index])
        }
        try? context.save()
    }

    nonisolated struct DuplicateCandidate {
        let key: String
        let rank: Double
        let id: String
    }

    // Rein und ohne SwiftData, damit sich isoliert pruefen laesst, welche Kopie ueberlebt --
    // an dieser Entscheidung haengt, ob am Ende eine Kategorie steht oder gar keine.
    // Ein leerer Schluessel wird nie entfernt: ohne Namen laesst sich nichts vergleichen.
    nonisolated static func indicesToRemove(from candidates: [DuplicateCandidate]) -> [Int] {
        let ordered = candidates.indices.sorted { lhs, rhs in
            let left = candidates[lhs]
            let right = candidates[rhs]
            return left.rank == right.rank ? left.id < right.id : left.rank < right.rank
        }

        var seen = Set<String>()
        var removal: [Int] = []
        for index in ordered {
            let key = candidates[index].key
            guard !key.isEmpty else { continue }
            guard !seen.insert(key).inserted else { continue }
            removal.append(index)
        }
        return removal
    }

    // Ein Budget hing zuerst als Monatsbetrag direkt an der Kategorie. Es gehoert jetzt zu einem
    // eigenen Objekt mit 1..n Kategorien und beliebig vielen Zeitraeumen -- der alte Betrag wird
    // deshalb zu einem Budget, das genau seine Kategorie fuehrt und monatlich rechnet. Das Feld
    // bleibt danach stehen, aber auf 0: sonst legte ein zweites Geraet dasselbe Budget noch einmal an.
    @MainActor
    private static func migrateCategoryBudgetsToBudgetObjects(in context: ModelContext) {
        guard let categories = try? context.fetch(FetchDescriptor<TransactionCategory>()) else { return }

        let existing = (try? context.fetch(FetchDescriptor<FinanceBudget>())) ?? []
        var takenNames = Set(existing.map(\.name))
        var nextSortOrder = (existing.map(\.sortOrder).max() ?? -1) + 1
        var didChange = false

        for category in categories.sorted(by: { $0.sortOrder < $1.sortOrder }) {
            guard category.monthlyBudget > 0 else { continue }

            if !takenNames.contains(category.name) {
                context.insert(
                    FinanceBudget(
                        name: category.name,
                        categoryNames: [category.name],
                        limits: [FinanceBudgetLimit(period: .monthly, amount: category.monthlyBudget)],
                        sortOrder: nextSortOrder
                    )
                )
                takenNames.insert(category.name)
                nextSortOrder += 1
            }

            category.monthlyBudget = 0
            didChange = true
        }

        if didChange {
            try? context.save()
        }
    }

    @MainActor
    private static func migrateSingleReminderToList(in context: ModelContext) {
        guard let recurringTransactions = try? context.fetch(FetchDescriptor<RecurringTransaction>()) else {
            return
        }

        var didChange = false
        for recurringTransaction in recurringTransactions {
            guard let minutes = recurringTransaction.reminderLeadTimeMinutes else { continue }
            if recurringTransaction.reminderLeadTimes.isEmpty,
               let leadTime = RecurringTransactionReminderLeadTime(minutes: minutes) {
                recurringTransaction.reminderLeadTimes = [leadTime]
            }
            recurringTransaction.reminderLeadTimeMinutes = nil
            didChange = true
        }

        if didChange {
            try? context.save()
        }
    }

    @MainActor
    private static func normalizeShoppingUnits(in context: ModelContext) {
        guard let items = try? context.fetch(FetchDescriptor<ShoppingListItem>()) else { return }

        var didChange = false
        for item in items {
            let canonicalUnit = ShoppingUnit.canonical(item.unit)
            guard canonicalUnit != item.unit else { continue }
            item.unit = canonicalUnit
            didChange = true
        }

        if didChange {
            try? context.save()
        }
    }

    // Die abgeloeste iCloud-Freigabe hat Zonennamen und Berechtigungen an den Listen hinterlassen.
    // Die Felder selbst bleiben im Modell stehen -- sie zu entfernen waere eine Schema-Aenderung
    // an einem Speicher, der gerade erst umgezogen ist --, aber ihr Inhalt wird geleert, damit
    // nichts mehr aussieht wie eine bestehende Freigabe.
    @MainActor
    static func clearStaleShareState(in context: ModelContext) {
        let lists = (try? context.fetch(FetchDescriptor<ShoppingList>())) ?? []
        var didChange = false
        for list in lists where list.shareZoneName != nil || list.sharePermissionRaw != nil {
            list.shareZoneName = nil
            list.shareZoneOwnerName = nil
            list.shareOwnerDisplayName = nil
            list.sharePermissionRaw = nil
            list.shareParticipantCount = 0
            list.isShareOwner = false
            didChange = true
        }
        if didChange {
            try? context.save()
        }
    }

    // Ein zurueckgesetzter CloudKit-Spiegel importiert alles erneut und legt dabei zweite
    // Objekte mit derselben id an -- ohne @Attribute(.unique) faellt das niemandem auf.
    // Aufgeraeumt wird ausschliesslich nach id: zwei Artikel gleichen Namens sind ein
    // voellig normaler Einkaufszettel ("2x Brot") und duerfen nicht verschwinden.
    @MainActor
    static func deduplicateShoppingListsAndItems(in context: ModelContext) {
        var didChange = false

        let lists = (try? context.fetch(FetchDescriptor<ShoppingList>(sortBy: [SortDescriptor(\.createdAt)]))) ?? []
        var primaryListsByID: [UUID: ShoppingList] = [:]

        for list in lists {
            guard let primary = primaryListsByID[list.id] else {
                primaryListsByID[list.id] = list
                continue
            }
            for item in list.items {
                item.list = primary
            }
            if primary.shareZoneName == nil, let zone = list.shareZoneName {
                primary.shareZoneName = zone
                primary.shareZoneOwnerName = list.shareZoneOwnerName
                primary.isShareOwner = list.isShareOwner
                primary.sharePermissionRaw = list.sharePermissionRaw
            }
            context.delete(list)
            didChange = true
        }

        let allItems = (try? context.fetch(FetchDescriptor<ShoppingListItem>(sortBy: [SortDescriptor(\.createdAt)]))) ?? []
        var seenItemIDs = Set<UUID>()

        for item in allItems where !seenItemIDs.insert(item.id).inserted {
            context.delete(item)
            didChange = true
        }

        if didChange {
            try? context.save()
        }
    }
}
