import Foundation
import SQLite3
import SwiftData

// Die Einstellungen und die gelernten Bon-Zuordnungen ziehen aus dem alten, iCloud-gespiegelten
// Speicher (`default.store`) in eine eigene, rein lokale Datei um. Damit ist der alte Speicher
// aus dem Container heraus -- und das muss er: mit dem naechsten Schema (neue Modelle fuer die
// geteilten Finanzen) scheiterte seine Migration an den CloudKit-Metadaten
// ("UNIQUE constraint failed: ANSCKRECORDMETADATA"), und die App kam gar nicht mehr hoch. Seine
// Spiegelung hielt ausserdem beim Start sekundenlang den Hauptthread.
//
// **Gelesen wird mit SQLite, nicht mit Core Data.** Der alte Speicher laesst sich mit dem
// heutigen Schema nicht mehr oeffnen, und genau das ist der Anlass. Die Tabellen sind einfach
// genug: `Z<NAME>` je Attribut, Aufzaehlungen als ihr Rohwert, Zeitpunkte als Sekunden seit 2001,
// Kennungen als 16 Byte. Was eine Spalte nicht hat, bekommt seinen Standardwert.
//
// Der alte Speicher bleibt unangetastet liegen, wie bei den anderen Umzuegen.
@MainActor
enum SettingsStoreMigration {
    private static let completedKey = "settingsStoreMigrationCompleted"

    static func runIfNeeded(into container: ModelContainer) {
        guard !UserDefaults.standard.bool(forKey: completedKey) else { return }
        let legacy = YuTrackModelContainer.legacyStoreURL
        guard FileManager.default.fileExists(atPath: legacy.path(percentEncoded: false)) else {
            UserDefaults.standard.set(true, forKey: completedKey)
            return
        }

        do {
            let copyURL = try copyOfLegacyStore()
            let reader = try SQLiteReader(url: copyURL)
            let context = ModelContext(container)

            let settingsRows = try reader.rows(from: "ZUSERSETTINGS")
            let ruleRows = try reader.rows(from: "ZRECEIPTMERCHANTRULE")

            let existing = (try? context.fetch(FetchDescriptor<UserSettings>())) ?? []
            if existing.isEmpty, let row = settingsRows.first(where: { $0["ZID"]?.text == "singleton" }) ?? settingsRows.first {
                context.insert(settings(from: row, support: supportDirectory(for: copyURL)))
            }

            let knownRules = Set(((try? context.fetch(FetchDescriptor<ReceiptMerchantRule>())) ?? []).map(\.id))
            var movedRules = 0
            for row in ruleRows {
                guard let id = row["ZID"]?.uuid, !knownRules.contains(id) else { continue }
                let rule = ReceiptMerchantRule(
                    normalizedMerchant: row["ZNORMALIZEDMERCHANT"]?.text ?? "",
                    displayName: row["ZDISPLAYNAME"]?.text ?? "",
                    categoryName: row["ZCATEGORYNAME"]?.text ?? "",
                    usageCount: row["ZUSAGECOUNT"]?.int ?? 0,
                    updatedAt: row["ZUPDATEDAT"]?.date ?? Date(),
                    isConfirmed: row["ZISCONFIRMED"]?.bool ?? false
                )
                rule.id = id
                context.insert(rule)
                movedRules += 1
            }

            try context.save()
            UserDefaults.standard.set(true, forKey: completedKey)
            print("[YuTrack] Einstellungen umgezogen: \(settingsRows.isEmpty ? 0 : 1) Profil, \(movedRules) Bon-Zuordnungen")
        } catch {
            // Nicht als erledigt merken: beim naechsten Start noch einmal. Bis dahin laeuft die
            // App mit frischen Einstellungen weiter -- besser als gar nicht.
            print("[YuTrack] Umzug der Einstellungen fehlgeschlagen: \(error)")
        }
    }

    private static func settings(from row: [String: SQLiteValue], support: URL) -> UserSettings {
        let settings = UserSettings()
        settings.targetWeightKilograms = row["ZTARGETWEIGHTKILOGRAMS"]?.double ?? 0
        settings.heightCentimeters = row["ZHEIGHTCENTIMETERS"]?.double ?? 0
        settings.ageYears = row["ZAGEYEARS"]?.int ?? 0
        settings.profileSex = row["ZPROFILESEX"]?.text ?? "Andere"
        settings.activityFactor = row["ZACTIVITYFACTOR"]?.double ?? 1.35
        settings.weeklyWeightChangePercent = row["ZWEEKLYWEIGHTCHANGEPERCENT"]?.double ?? 0
        settings.financeRequiresBiometrics = row["ZFINANCEREQUIRESBIOMETRICS"]?.bool ?? false
        settings.healthExportEnabled = row["ZHEALTHEXPORTENABLED"]?.bool ?? false
        settings.recurringReminderMinutes = row["ZRECURRINGREMINDERMINUTES"]?.int ?? 9 * 60
        settings.expenseReminderEnabled = row["ZEXPENSEREMINDERENABLED"]?.bool ?? true
        settings.expenseReminderMinutes = row["ZEXPENSEREMINDERMINUTES"]?.int ?? 20 * 60
        settings.shoppingItemNotificationsEnabled = row["ZSHOPPINGITEMNOTIFICATIONSENABLED"]?.bool ?? true
        settings.appearanceValue = row["ZAPPEARANCEVALUE"]?.text.flatMap(AppAppearance.init(rawValue:)) ?? .system
        settings.themeValue = row["ZTHEMEVALUE"]?.text.flatMap(AppTheme.init(rawValue:)) ?? .standard
        settings.startPageValue = row["ZSTARTPAGEVALUE"]?.text.flatMap(AppStartPage.init(rawValue:)) ?? .last
        settings.shoppingStartDestinationValue = row["ZSHOPPINGSTARTDESTINATIONVALUE"]?.text.flatMap(ShoppingStartDestination.init(rawValue:)) ?? .lastList
        settings.measurementSystemValue = row["ZMEASUREMENTSYSTEMVALUE"]?.text.flatMap(MeasurementSystem.init(rawValue:))
        settings.dateDisplayFormatValue = row["ZDATEDISPLAYFORMATVALUE"]?.text.flatMap(DateDisplayFormat.init(rawValue:))
        settings.shareDisplayName = row["ZSHAREDISPLAYNAME"]?.text
        settings.shareAvatarColorSlot = row["ZSHAREAVATARCOLORSLOT"]?.int
        settings.showsShoppingParticipantAvatars = row["ZSHOWSSHOPPINGPARTICIPANTAVATARS"]?.bool ?? true
        settings.shareAvatarPhotoData = row["ZSHAREAVATARPHOTODATA"]?.blob
        settings.shareAvatarPhotoFingerprint = row["ZSHAREAVATARPHOTOFINGERPRINT"]?.text
        settings.shareAvatarSourcePhotoData = externalBlob(row["ZSHAREAVATARSOURCEPHOTODATA"], support: support)
        return settings
    }

    // Ein ausgelagerter Blob steht nicht in der Spalte, sondern als Datei in `_EXTERNAL_DATA`;
    // die Spalte traegt nur einen Verweis, in dem der Dateiname als Kennung steckt. Kleine Werte
    // schreibt Core Data direkt hinein -- dann ist der Blob schon das Bild.
    private static func externalBlob(_ value: SQLiteValue?, support: URL) -> Data? {
        guard let data = value?.blob else { return nil }
        if data.count > 512 { return data }

        let directory = support.appending(path: "_EXTERNAL_DATA")
        var names: [String] = []
        let text = String(decoding: data, as: UTF8.self)
        if let range = text.range(of: #"[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}"#, options: .regularExpression) {
            names.append(String(text[range]))
        }
        if let uuid = value?.uuid {
            names.append(uuid.uuidString)
            names.append(uuid.uuidString.lowercased())
        }
        for name in names {
            if let found = try? Data(contentsOf: directory.appending(path: name)) {
                return found
            }
        }
        return nil
    }

    private static func copyOfLegacyStore() throws -> URL {
        let source = YuTrackModelContainer.legacyStoreURL
        let directory = FileManager.default.temporaryDirectory
            .appending(path: "settings-migration", directoryHint: .isDirectory)
        try? FileManager.default.removeItem(at: directory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let target = directory.appending(path: source.lastPathComponent)
        let support = supportDirectory(for: source)
        if FileManager.default.fileExists(atPath: support.path(percentEncoded: false)) {
            try? FileManager.default.copyItem(at: support, to: supportDirectory(for: target))
        }
        for suffix in ["", "-wal", "-shm"] {
            let from = URL(fileURLWithPath: source.path(percentEncoded: false) + suffix)
            guard FileManager.default.fileExists(atPath: from.path(percentEncoded: false)) else { continue }
            try FileManager.default.copyItem(at: from, to: URL(fileURLWithPath: target.path(percentEncoded: false) + suffix))
        }
        return target
    }

    private static func supportDirectory(for store: URL) -> URL {
        let name = store.deletingPathExtension().lastPathComponent
        return store.deletingLastPathComponent().appending(path: ".\(name)_SUPPORT", directoryHint: .isDirectory)
    }
}

// Ein Wert aus einer SQLite-Spalte, so wie Core Data ihn ablegt.
nonisolated enum SQLiteValue {
    case integer(Int64)
    case real(Double)
    case text(String)
    case blob(Data)

    var int: Int? {
        if case .integer(let value) = self { return Int(value) }
        if case .real(let value) = self { return Int(value) }
        return nil
    }

    var double: Double? {
        if case .real(let value) = self { return value }
        if case .integer(let value) = self { return Double(value) }
        return nil
    }

    var bool: Bool? { int.map { $0 != 0 } }

    var text: String? {
        if case .text(let value) = self { return value }
        return nil
    }

    var blob: Data? {
        if case .blob(let value) = self { return value }
        return nil
    }

    var uuid: UUID? {
        guard let data = blob, data.count == 16 else { return nil }
        return UUID(uuid: data.withUnsafeBytes { $0.load(as: uuid_t.self) })
    }

    // Core Data zaehlt Sekunden seit 2001, nicht seit 1970.
    var date: Date? { double.map(Date.init(timeIntervalSinceReferenceDate:)) }
}

nonisolated final class SQLiteReader {
    private var handle: OpaquePointer?

    init(url: URL) throws {
        var handle: OpaquePointer?
        let result = sqlite3_open_v2(url.path(percentEncoded: false), &handle, SQLITE_OPEN_READONLY, nil)
        guard result == SQLITE_OK, let handle else {
            throw NSError(domain: "SQLiteReader", code: Int(result), userInfo: [NSLocalizedDescriptionKey: "SQLite konnte die Datei nicht öffnen (\(result))."])
        }
        self.handle = handle
    }

    deinit {
        sqlite3_close(handle)
    }

    func rows(from table: String) throws -> [[String: SQLiteValue]] {
        guard table.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" }) else { return [] }
        var statement: OpaquePointer?
        let result = sqlite3_prepare_v2(handle, "select * from \(table)", -1, &statement, nil)
        guard result == SQLITE_OK, let statement else {
            // Eine fehlende Tabelle ist kein Fehler: dann gab es diese Art von Daten nie.
            return []
        }
        defer { sqlite3_finalize(statement) }

        let columns = (0..<sqlite3_column_count(statement)).map { String(cString: sqlite3_column_name(statement, $0)) }
        var rows: [[String: SQLiteValue]] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            var row: [String: SQLiteValue] = [:]
            for (index, name) in columns.enumerated() {
                let column = Int32(index)
                switch sqlite3_column_type(statement, column) {
                case SQLITE_INTEGER:
                    row[name] = .integer(sqlite3_column_int64(statement, column))
                case SQLITE_FLOAT:
                    row[name] = .real(sqlite3_column_double(statement, column))
                case SQLITE_TEXT:
                    row[name] = .text(String(cString: sqlite3_column_text(statement, column)))
                case SQLITE_BLOB:
                    let length = Int(sqlite3_column_bytes(statement, column))
                    if let bytes = sqlite3_column_blob(statement, column), length > 0 {
                        row[name] = .blob(Data(bytes: bytes, count: length))
                    }
                default:
                    break
                }
            }
            rows.append(row)
        }
        return rows
    }
}
