import Foundation
import SwiftData

// Nachtrag zu den beiden Umzuegen: sie haben die Store-Datei kopiert, aber nicht das Verzeichnis
// mit den ausgelagerten Blobs (`@Attribute(.externalStorage)`). Kleine Daten schreibt Core Data
// direkt in die Datei -- die kamen mit; grosse standen daneben und fehlten danach.
//
// Der alte Speicher ist unberuehrt geblieben, also liegen sie noch dort. Dieser Schritt holt sie
// nach, einmalig, und nur fuer Eintraege, die lokal ohne Daten dastehen.
@MainActor
enum AttachedDataRepair {
    // Die Nummer im Schluessel laesst den Nachtrag erneut laufen. Noetig geworden, weil beim
    // Wiederherstellen der Zeilen die Dateien in Storage schon geloescht waren -- der alte
    // Speicher haelt sie weiterhin.
    private static let completedKey = "attachedDataRepairCompleted4"

    static func runIfNeeded(into container: ModelContainer) {
        guard !UserDefaults.standard.bool(forKey: completedKey) else { return }
        guard FileManager.default.fileExists(atPath: YuTrackModelContainer.legacyStoreURL.path(percentEncoded: false)) else {
            UserDefaults.standard.set(true, forKey: completedKey)
            return
        }

        let target = ModelContext(container)
        let missingAttachments = ((try? target.fetch(FetchDescriptor<TransactionAttachment>())) ?? [])
            .filter { $0.data == nil }
        // Nur wo einmal ein Bild war: ein Artikel ohne Foto ist kein Verlust, sondern der Normalfall.
        let missingItems = ((try? target.fetch(FetchDescriptor<ShoppingListItem>())) ?? [])
            .filter { $0.imageData == nil && $0.imageThumbnailData != nil }

        print("[YuTrack] Nachtrag: \(missingAttachments.count) Belege und \(missingItems.count) Artikelbilder ohne Datei")

        do {
            let legacy = try legacyContainer()
            let source = ModelContext(legacy)
            var recovered = (attachments: 0, items: 0)

            let legacyAll = (try? source.fetch(FetchDescriptor<TransactionAttachment>())) ?? []
            print("[YuTrack] Nachtrag: im alten Speicher liegen \(legacyAll.count) Belege, davon \(legacyAll.count { $0.data != nil }) mit Datei")

            let legacyAttachments = Dictionary(
                ((try? source.fetch(FetchDescriptor<TransactionAttachment>())) ?? []).map { ($0.id, $0) },
                uniquingKeysWith: { first, _ in first }
            )
            for attachment in missingAttachments {
                guard let data = legacyAttachments[attachment.id]?.data else { continue }
                attachment.data = data
                // Der Pfad muss weg: die Datei dahinter gibt es nicht mehr, und mit gesetztem
                // Pfad hielte der Abgleich sie fuer vorhanden und luede sie nie wieder hoch.
                attachment.remoteStoragePath = nil
                recovered.attachments += 1
            }

            // Und was lokal gar nicht mehr steht, wird neu angelegt: nach dem Massenloeschen sind
            // die Zeilen verschwunden, nicht nur ihre Dateien. Der alte Speicher weiss noch, zu
            // welcher Buchung ein Beleg gehoert -- das genuegt, um ihn wieder anzuhaengen.
            let existingIDs = Set(((try? target.fetch(FetchDescriptor<TransactionAttachment>())) ?? []).map(\.id))
            let transactions = Dictionary(
                ((try? target.fetch(FetchDescriptor<Transaction>())) ?? []).map { ($0.id, $0) },
                uniquingKeysWith: { first, _ in first }
            )

            for legacy in legacyAll where !existingIDs.contains(legacy.id) {
                guard let data = legacy.data else { continue }
                guard let transactionID = legacy.transaction?.id,
                      let transaction = transactions[transactionID] else {
                    print("[YuTrack] Nachtrag: Beleg \(legacy.fileName) hat hier keine Buchung mehr")
                    continue
                }

                let copy = TransactionAttachment(
                    fileName: legacy.fileName,
                    typeIdentifier: legacy.typeIdentifier,
                    data: data,
                    transaction: transaction,
                    createdAt: legacy.createdAt
                )
                copy.id = legacy.id
                target.insert(copy)
                recovered.attachments += 1
            }

            let legacyItems = Dictionary(
                ((try? source.fetch(FetchDescriptor<ShoppingListItem>())) ?? []).map { ($0.id, $0) },
                uniquingKeysWith: { first, _ in first }
            )
            for item in missingItems {
                guard let data = legacyItems[item.id]?.imageData else { continue }
                item.imageData = data
                item.imageThumbnailData = legacyItems[item.id]?.imageThumbnailData
                item.remoteImagePath = nil
                recovered.items += 1
            }

            try target.save()
            UserDefaults.standard.set(true, forKey: completedKey)
            print("[YuTrack] Ausgelagerte Daten nachgeholt: \(recovered.attachments) Belege, \(recovered.items) Artikelbilder")
        } catch {
            // Nicht als erledigt vermerken: beim naechsten Start noch einmal versuchen.
            print("[YuTrack] Nachholen der ausgelagerten Daten fehlgeschlagen: \(error)")
        }
    }

    // Das **ganze** Schema, nicht nur die vier Typen, um die es geht: `ShoppingList` zeigt auf
    // `ShoppingLayout`, `Transaction` auf seine Belege. Fehlt ein Ziel, lehnt SwiftData den
    // Container ab -- und der Nachtrag scheitert, bevor er eine Zeile gelesen hat.
    private static func legacyContainer() throws -> ModelContainer {
        let copyURL = try copyOfLegacyStore()
        let schema = Schema(YuTrackModelContainer.allModels)
        let configuration = ModelConfiguration("legacyBlobs", schema: schema, url: copyURL, cloudKitDatabase: .none)
        return try ModelContainer(for: schema, configurations: [configuration])
    }

    private static func copyOfLegacyStore() throws -> URL {
        let source = YuTrackModelContainer.legacyStoreURL
        let directory = FileManager.default.temporaryDirectory
            .appending(path: "blob-repair", directoryHint: .isDirectory)
        try? FileManager.default.removeItem(at: directory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let target = directory.appending(path: source.lastPathComponent)
        let support = supportDirectory(for: source)
        if FileManager.default.fileExists(atPath: support.path(percentEncoded: false)) {
            try FileManager.default.copyItem(at: support, to: supportDirectory(for: target))
        }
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

    private static func supportDirectory(for store: URL) -> URL {
        store.deletingLastPathComponent()
            .appending(path: ".\(store.deletingPathExtension().lastPathComponent)_SUPPORT")
    }
}
