import Foundation
import SwiftData

// Der Einkauf zieht aus dem iCloud-gespiegelten Speicher in einen rein lokalen um. Weil eine
// Konfiguration nur ganz oder gar nicht mit iCloud abgleicht, braucht es dafuer eine zweite --
// und damit eine zweite Datei. Alles, was drueben liegt, wird einmalig herueberkopiert.
//
// Der alte Speicher wird dabei **nicht** angeruehrt. Er bleibt als Rueckfall liegen; geht beim
// Umzug etwas schief, sind die Daten noch da, und in iCloud ohnehin.
@MainActor
enum ShoppingStoreMigration {
    private static let completedKey = "shoppingStoreMigrationCompleted"

    static var isCompleted: Bool {
        UserDefaults.standard.bool(forKey: completedKey)
    }

    static func runIfNeeded(into container: ModelContainer) {
        guard !isCompleted else { return }
        guard FileManager.default.fileExists(atPath: YuTrackModelContainer.legacyStoreURL.path(percentEncoded: false)) else {
            // Frische Installation: es gibt nichts umzuziehen.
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
            print("[YuTrack] Einkauf umgezogen: \(moved.lists) Listen, \(moved.items) Artikel, \(moved.layouts) Layouts, \(moved.rules) Regeln, \(moved.events) Kaufereignisse")
        } catch {
            // Nicht als erledigt merken: beim naechsten Start noch einmal versuchen. Ein leerer
            // Einkauf ist besser zu ertragen als einer, der stillschweigend fuer immer leer bleibt.
            print("[YuTrack] Umzug des Einkaufs fehlgeschlagen: \(error)")
        }
    }

    // Gelesen wird aus einer **Kopie** des alten Speichers, nicht aus ihm selbst: die Datei ist
    // vom laufenden Container bereits geoeffnet, und zwei Zugriffe auf dieselbe SQLite-Datei sind
    // der zuverlaessige Weg in eine Sperre. Ohne iCloud geoeffnet -- hier wird nur gelesen.
    private static func legacyContainer() throws -> ModelContainer {
        let copyURL = try copyOfLegacyStore()
        let schema = Schema(YuTrackModelContainer.shoppingModels)
        let configuration = ModelConfiguration(schema: schema, url: copyURL, cloudKitDatabase: .none)
        return try ModelContainer(for: schema, configurations: [configuration])
    }

    private static func copyOfLegacyStore() throws -> URL {
        let source = YuTrackModelContainer.legacyStoreURL
        let directory = FileManager.default.temporaryDirectory
            .appending(path: "shopping-migration", directoryHint: .isDirectory)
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

        // Die Begleitdateien gehoeren dazu: ohne sie fehlt alles, was noch im Journal steht und
        // nicht in die Hauptdatei geschrieben wurde.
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
        var lists = 0
        var items = 0
        var layouts = 0
        var rules = 0
        var events = 0
    }

    private static func copy(from source: ModelContext, to target: ModelContext) -> Counts {
        var counts = Counts()

        // Schon vorhandene Kennungen ueberspringen: der Umzug darf sich wiederholen lassen, ohne
        // alles zu verdoppeln -- er kann beim ersten Versuch mittendrin abgebrochen sein.
        let existingListIDs = Set(((try? target.fetch(FetchDescriptor<ShoppingList>())) ?? []).map(\.id))
        let existingItemIDs = Set(((try? target.fetch(FetchDescriptor<ShoppingListItem>())) ?? []).map(\.id))
        let existingLayoutIDs = Set(((try? target.fetch(FetchDescriptor<ShoppingLayout>())) ?? []).map(\.id))

        var layoutsByID: [UUID: ShoppingLayout] = [:]
        for layout in (try? source.fetch(FetchDescriptor<ShoppingLayout>())) ?? [] {
            guard !existingLayoutIDs.contains(layout.id) else { continue }
            let copy = ShoppingLayout(name: layout.name)
            copy.id = layout.id
            copy.createdAt = layout.createdAt
            copy.sharedFromListID = layout.sharedFromListID
            target.insert(copy)
            layoutsByID[layout.id] = copy
            counts.layouts += 1

            for category in layout.categories {
                let categoryCopy = ShoppingCategory(name: category.name, sortOrder: category.sortOrder, layout: copy)
                categoryCopy.id = category.id
                target.insert(categoryCopy)
            }
        }

        var listsByID: [UUID: ShoppingList] = [:]
        for list in (try? source.fetch(FetchDescriptor<ShoppingList>())) ?? [] {
            guard !existingListIDs.contains(list.id) else { continue }
            let copy = ShoppingList(name: list.name)
            copy.id = list.id
            copy.createdAt = list.createdAt
            copy.sortOrder = list.sortOrder
            copy.emoji = list.emoji
            copy.defaultFinanceCategoryName = list.defaultFinanceCategoryName
            copy.hasCustomLayoutChoice = list.hasCustomLayoutChoice
            copy.layout = list.layout.flatMap { layoutsByID[$0.id] }
            target.insert(copy)
            listsByID[list.id] = copy
            counts.lists += 1
        }

        for item in (try? source.fetch(FetchDescriptor<ShoppingListItem>())) ?? [] {
            guard !existingItemIDs.contains(item.id) else { continue }
            let copy = ShoppingListItem(
                name: item.name,
                quantity: item.quantity,
                unit: item.unit,
                categoryName: item.categoryName,
                isCompleted: item.isCompleted,
                list: item.list.flatMap { listsByID[$0.id] },
                createdAt: item.createdAt
            )
            copy.id = item.id
            // Die Bilder reisen mit: der Server traegt sie nicht, ueber ihn kaemen sie nie zurueck.
            copy.imageData = item.imageData
            copy.imageThumbnailData = item.imageThumbnailData
            copy.addedByUserRecordName = item.addedByUserRecordName
            target.insert(copy)
            counts.items += 1
        }

        // Das Gelernte: ohne diese beiden faengt die App bei null an -- Kategorien wieder raten,
        // Vorschlaege wieder blind, und der Wortschatz der Spracherkennung leer.
        let existingRuleIDs = Set(((try? target.fetch(FetchDescriptor<ShoppingCategoryRule>())) ?? []).map(\.id))
        for rule in (try? source.fetch(FetchDescriptor<ShoppingCategoryRule>())) ?? [] {
            guard !existingRuleIDs.contains(rule.id) else { continue }
            let copy = ShoppingCategoryRule(
                normalizedItemName: rule.normalizedItemName,
                displayName: rule.displayName,
                categoryName: rule.categoryName,
                preferredUnit: rule.preferredUnit,
                preferredQuantity: rule.preferredQuantity,
                usageCount: rule.usageCount,
                layout: rule.layout.flatMap { layoutsByID[$0.id] },
                updatedAt: rule.updatedAt
            )
            copy.id = rule.id
            target.insert(copy)
            counts.rules += 1
        }

        let existingEventIDs = Set(((try? target.fetch(FetchDescriptor<ShoppingPurchaseEvent>())) ?? []).map(\.id))
        for event in (try? source.fetch(FetchDescriptor<ShoppingPurchaseEvent>())) ?? [] {
            guard !existingEventIDs.contains(event.id) else { continue }
            let copy = ShoppingPurchaseEvent(
                normalizedItemName: event.normalizedItemName,
                displayName: event.displayName,
                listID: event.listID,
                occurredAt: event.occurredAt
            )
            copy.id = event.id
            target.insert(copy)
            counts.events += 1
        }

        return counts
    }
}
