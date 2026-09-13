import CoreData
import Foundation
import SwiftData

// Was sich hier seit wann geaendert hat -- je Art von Datensatz, gelesen aus `ModelContext.didSave`.
// Der Abgleich und die Ansichten haengen an dieser Meldung, und sie sagt von sich aus nur "es wurde
// gespeichert". Wer daraufhin den ganzen Bestand durchgeht, tut das bei jedem Tastendruck in der
// Einkaufsliste auch fuer Gewichte und Buchungen, an denen sich nichts getan hat.
@MainActor
final class LocalChangeLog {
    static let shared = LocalChangeLog()

    private(set) var generation = 0
    private var generations: [String: Int] = [:]
    // Eine Speicherung, die nicht sagt, was sie geaendert hat, gilt fuer alle Arten.
    private var unknownGeneration = 0
    private var listeners: [(ModelSaveChanges) -> Void] = []
    private var observer: NSObjectProtocol?

    func start() {
        guard observer == nil else { return }
        observer = NotificationCenter.default.addObserver(
            forName: ModelContext.didSave,
            object: nil,
            queue: .main
        ) { notification in
            let changes = ModelSaveChanges(notification)
            MainActor.assumeIsolated {
                LocalChangeLog.shared.record(changes)
            }
        }
        #if DEBUG
        // Was von aussen in den Speicher kommt -- die iCloud-Spiegelung des alten Speichers --
        // sieht keine Speicherung, entwertet aber ebenso jede `@Query`.
        remoteObserver = NotificationCenter.default.addObserver(
            forName: .NSPersistentStoreRemoteChange,
            object: nil,
            queue: .main
        ) { _ in
            Self.remoteChanges += 1
            print("[YuTrack] Speicher von aussen geaendert #\(Self.remoteChanges)")
        }
        #endif
    }

    private var remoteObserver: NSObjectProtocol?
    nonisolated(unsafe) private static var remoteChanges = 0

    private func record(_ changes: ModelSaveChanges) {
        generation += 1
        #if DEBUG
        let names = changes.entityNames.map { $0.sorted().joined(separator: ", ") } ?? "unbekannt"
        print("[YuTrack] Speicherung #\(generation): \(names) (\(changes.identifiers?.count ?? -1) Datensaetze)")
        #endif
        if let names = changes.entityNames {
            for name in names {
                generations[name] = generation
            }
        } else {
            unknownGeneration = generation
        }
        for listener in listeners {
            listener(changes)
        }
    }

    func generation<Model: PersistentModel>(of type: Model.Type) -> Int {
        max(generations[Schema.entityName(for: type)] ?? 0, unknownGeneration)
    }

    func onSave(_ listener: @escaping (ModelSaveChanges) -> Void) {
        listeners.append(listener)
    }
}

// Die Kennungen aus einer `didSave`-Meldung. `nil` heisst: unbekannt -- dann gilt alles als
// geaendert, das ist die sichere Richtung.
nonisolated struct ModelSaveChanges: Sendable {
    let identifiers: Set<PersistentIdentifier>?

    var entityNames: Set<String>? {
        identifiers.map { Set($0.map(\.entityName)) }
    }

    init(_ notification: Notification) {
        guard let info = notification.userInfo, !info.isEmpty else {
            identifiers = nil
            return
        }

        var collected = Set<PersistentIdentifier>()
        var found = false
        for (key, value) in info {
            let name = String(describing: key.base).lowercased()
            if name.contains("invalidatedall") {
                identifiers = nil
                return
            }
            guard name.contains("insert") || name.contains("updat") || name.contains("delet") else { continue }
            guard let ids = Self.identifiers(in: value) else {
                identifiers = nil
                return
            }
            found = true
            collected.formUnion(ids)
        }

        if !found {
            Self.reportUnknownKeys(info)
        }
        identifiers = found ? collected : nil
    }

    func affects<Model: PersistentModel>(_ type: Model.Type) -> Bool {
        guard let entityNames else { return true }
        return entityNames.contains(Schema.entityName(for: type))
    }

    func affects(anyOf types: [any PersistentModel.Type]) -> Bool {
        guard let entityNames else { return true }
        return types.contains { entityNames.contains(Schema.entityName(for: $0)) }
    }

    private static func identifiers(in value: Any) -> [PersistentIdentifier]? {
        if let ids = value as? [PersistentIdentifier] { return ids }
        if let ids = value as? Set<PersistentIdentifier> { return Array(ids) }
        if let any = value as? [Any] {
            let ids = any.compactMap { $0 as? PersistentIdentifier }
            return ids.count == any.count ? ids : nil
        }
        return nil
    }

    // Einmal je Lauf: sagt die Meldung etwas, das hier nicht gelesen wird, soll das im Log
    // stehen -- sonst liefe alles still auf dem teuren Weg.
    nonisolated(unsafe) private static var reportedUnknownKeys = false

    private static func reportUnknownKeys(_ info: [AnyHashable: Any]) {
        guard !reportedUnknownKeys else { return }
        reportedUnknownKeys = true
        print("[YuTrack] didSave ohne lesbare Kennungen, Schluessel: \(info.keys.map { String(describing: $0.base) })")
    }
}
