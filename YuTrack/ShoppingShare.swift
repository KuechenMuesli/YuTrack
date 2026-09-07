import CloudKit
import CryptoKit
import Foundation
import SwiftData

nonisolated enum ShoppingSharePermission: String, CaseIterable, Sendable {
    case readOnly
    case readWrite

    var displayName: String {
        switch self {
        case .readOnly: String(localized: "Nur lesen")
        case .readWrite: String(localized: "Lesen und schreiben")
        }
    }

    var systemImage: String {
        switch self {
        case .readOnly: "eye"
        case .readWrite: "pencil"
        }
    }

    init?(_ permission: CKShare.ParticipantPermission) {
        switch permission {
        case .readOnly: self = .readOnly
        case .readWrite: self = .readWrite
        default: return nil
        }
    }

    var cloudKitPermission: CKShare.ParticipantPermission {
        switch self {
        case .readOnly: .readOnly
        case .readWrite: .readWrite
        }
    }
}

nonisolated enum ShoppingShareRecords {
    static let listRecordType = "SharedShoppingList"
    static let itemRecordType = "SharedShoppingItem"
    static let profileRecordType = "SharedShoppingProfile"

    static let profileRecordNamePrefix = "Profile-"

    static func profileRecordName(forUserRecordName userRecordName: String) -> String {
        profileRecordNamePrefix + userRecordName
    }

    static func userRecordName(fromProfileRecordName recordName: String) -> String? {
        guard recordName.hasPrefix(profileRecordNamePrefix) else { return nil }
        return String(recordName.dropFirst(profileRecordNamePrefix.count))
    }

    static let zoneNamePrefix = "ShoppingList-"

    static func zoneName(for listID: UUID) -> String {
        zoneNamePrefix + listID.uuidString
    }

    static func listID(fromZoneName zoneName: String) -> UUID? {
        guard zoneName.hasPrefix(zoneNamePrefix) else { return nil }
        return UUID(uuidString: String(zoneName.dropFirst(zoneNamePrefix.count)))
    }

    enum ListField {
        static let name = "name"
        static let emoji = "emoji"
        static let layoutName = "layoutName"
        static let layoutCategories = "layoutCategories"
        static let updatedAt = "updatedAt"
    }

    enum ProfileField {
        static let userRecordName = "userRecordName"
        static let displayName = "displayName"
        static let colorSlot = "colorSlot"
        static let photo = "photo"
    }

    enum ItemField {
        static let name = "name"
        static let quantity = "quantity"
        static let unit = "unit"
        static let categoryName = "categoryName"
        static let isCompleted = "isCompleted"
        static let createdAt = "createdAt"
        static let listID = "listID"
    }

    // Der Rumpf eines Datensatzes, so wie er lokal aussieht. Damit laesst sich ohne CloudKit
    // pruefen, ob ein Push noetig ist -- und dieselben Werte fuellen spaeter den CKRecord.
    struct ListPayload: Equatable, Sendable {
        var id: UUID
        var name: String
        var emoji: String
        var layoutName: String
        var layoutCategories: [String]

        var fingerprint: String {
            // Die Anzahl gehoert mit hinein: ohne sie ergibt ein Layoutname, der das
            // Trennzeichen enthaelt, denselben Abdruck wie eine zusaetzliche Kategorie.
            ShoppingShareRecords.fingerprint(
                ["list", id.uuidString, name, emoji, layoutName, String(layoutCategories.count)] + layoutCategories
            )
        }
    }

    struct ItemPayload: Equatable, Sendable {
        var id: UUID
        var listID: UUID
        var name: String
        var quantity: Double
        var unit: String
        var categoryName: String
        var isCompleted: Bool
        var createdAt: Date

        var fingerprint: String {
            ShoppingShareRecords.fingerprint([
                "item",
                id.uuidString,
                name,
                String(format: "%.4f", quantity),
                unit,
                categoryName,
                isCompleted ? "1" : "0",
                String(format: "%.0f", createdAt.timeIntervalSince1970)
            ])
        }
    }

    struct ProfilePayload: Equatable, Sendable {
        var userRecordName: String
        var displayName: String?
        var colorSlot: Int
        var photoData: Data?

        var fingerprint: String {
            var parts = ["profile", userRecordName, displayName ?? "", String(colorSlot)]
            if let photoData {
                parts.append(ShoppingShareRecords.fingerprint(bytes: photoData))
            }
            return ShoppingShareRecords.fingerprint(parts)
        }
    }

    // Was hochgeladen und was geloescht werden muss, ergibt sich allein aus dem Vergleich
    // "so sieht es lokal aus" gegen "so lag es zuletzt in der Zone". Der Schritt steht
    // absichtlich fuer sich: er ist die einzige Stelle, an der ein Fehler stillschweigend
    // Artikel loeschen wuerde, und laesst sich so ohne CloudKit pruefen.
    static func plan(desired: [String: String], known: [String: String]) -> Plan {
        Plan(
            recordNamesToSave: desired.filter { known[$0.key] != $0.value }.keys.sorted(),
            recordNamesToDelete: known.keys.filter { desired[$0] == nil }.sorted()
        )
    }

    struct Plan: Equatable, Sendable {
        var recordNamesToSave: [String]
        var recordNamesToDelete: [String]

        var isEmpty: Bool {
            recordNamesToSave.isEmpty && recordNamesToDelete.isEmpty
        }
    }

    static func fingerprint(_ parts: [String]) -> String {
        let joined = parts.joined(separator: "\u{1F}")
        let digest = SHA256.hash(data: Data(joined.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    static func fingerprint(bytes: Data) -> String {
        SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
    }

    static func apply(_ payload: ListPayload, to record: CKRecord) {
        record[ListField.name] = payload.name as CKRecordValue
        record[ListField.emoji] = payload.emoji as CKRecordValue
        record[ListField.layoutName] = payload.layoutName as CKRecordValue
        record[ListField.layoutCategories] = payload.layoutCategories as CKRecordValue
        record[ListField.updatedAt] = Date() as CKRecordValue
    }

    static func apply(_ payload: ProfilePayload, to record: CKRecord) {
        record[ProfileField.userRecordName] = payload.userRecordName as CKRecordValue
        record[ProfileField.displayName] = payload.displayName as CKRecordValue?
        record[ProfileField.colorSlot] = payload.colorSlot as CKRecordValue
        if let photoData = payload.photoData {
            record[ProfileField.photo] = photoData as CKRecordValue
        } else {
            record[ProfileField.photo] = nil
        }
    }

    static func apply(_ payload: ItemPayload, to record: CKRecord) {
        record[ItemField.name] = payload.name as CKRecordValue
        record[ItemField.quantity] = payload.quantity as CKRecordValue
        record[ItemField.unit] = payload.unit as CKRecordValue
        record[ItemField.categoryName] = payload.categoryName as CKRecordValue
        record[ItemField.isCompleted] = (payload.isCompleted ? 1 : 0) as CKRecordValue
        record[ItemField.createdAt] = payload.createdAt as CKRecordValue
        record[ItemField.listID] = payload.listID.uuidString as CKRecordValue
    }

    static func listPayload(from record: CKRecord) -> ListPayload? {
        guard record.recordType == listRecordType,
              let id = UUID(uuidString: record.recordID.recordName) else { return nil }
        return ListPayload(
            id: id,
            name: record[ListField.name] as? String ?? "",
            emoji: record[ListField.emoji] as? String ?? "",
            layoutName: record[ListField.layoutName] as? String ?? "",
            layoutCategories: record[ListField.layoutCategories] as? [String] ?? []
        )
    }

    static func profilePayload(from record: CKRecord) -> ProfilePayload? {
        guard record.recordType == profileRecordType,
              let userRecordName = record[ProfileField.userRecordName] as? String else { return nil }
        return ProfilePayload(
            userRecordName: userRecordName,
            displayName: record[ProfileField.displayName] as? String,
            colorSlot: record[ProfileField.colorSlot] as? Int ?? 0,
            photoData: record[ProfileField.photo] as? Data
        )
    }

    static func itemPayload(from record: CKRecord) -> ItemPayload? {
        guard record.recordType == itemRecordType,
              let id = UUID(uuidString: record.recordID.recordName),
              let listIDString = record[ItemField.listID] as? String,
              let listID = UUID(uuidString: listIDString) else { return nil }
        return ItemPayload(
            id: id,
            listID: listID,
            name: record[ItemField.name] as? String ?? "",
            quantity: record[ItemField.quantity] as? Double ?? 1,
            unit: record[ItemField.unit] as? String ?? ShoppingUnit.defaultUnit,
            categoryName: record[ItemField.categoryName] as? String ?? ShoppingCategoryDefaults.fallbackName,
            isCompleted: (record[ItemField.isCompleted] as? Int ?? 0) != 0,
            createdAt: record[ItemField.createdAt] as? Date ?? Date()
        )
    }
}

// Was eine Zone lokal bedeutet: welche Liste sie traegt und welchen Stand wir zuletzt
// hochgeladen haben. Ohne diesen Stand wuesste der Push nicht, was sich geaendert hat und
// was geloescht wurde -- SwiftData fuehrt keine Tombstones. Die Systemfelder gehoeren
// dazu, weil ein Save ohne den letzten Change-Tag als Neuanlage gilt und der Server ihn
// dann als Konflikt zurueckweist.
nonisolated struct ShoppingShareZoneState: Codable, Sendable {
    var listID: UUID
    var zoneName: String
    var ownerName: String
    var isOwnedByCurrentUser: Bool
    // Beim Annehmen der Einladung liefert `CKShare.Metadata.ownerIdentity` den Namen des
    // Eigentuemers. Aus dem spaeter geholten `CKShare` ist er oft nicht mehr zu bekommen,
    // deshalb wird er hier festgehalten.
    var ownerDisplayName: String?
    // Alle Teilnehmer, so wie sie im zuletzt gelesenen CKShare standen (userRecordName ->
    // Anzeigename). Traegt Artikelzeilen und die Freigabe-Verwaltung mit Avataren, ohne dass
    // sie selbst einen CKShare laden muessten.
    var participantDisplayNames: [String: String] = [:]
    // Wie sich eine Person selbst zeigen moechte -- Farbe und optionales Foto, aus ihrem
    // eigenen Profil-Datensatz in genau dieser Zone. Kann fuer einen Teilnehmer fehlen: eine
    // nur lesende Person darf in die Zone nicht schreiben und damit auch kein eigenes Profil
    // dort ablegen.
    var participantProfiles: [String: ShoppingParticipantProfile] = [:]
    // Unter welcher Kennung CloudKit *uns selbst* in dieser Zone fuehrt. Sie muss nicht mit
    // `CKContainer.userRecordID()` uebereinstimmen -- siehe `isCurrentUser(recordName:in:)`.
    var myParticipantRecordName: String?
    var recordFingerprints: [String: String] = [:]
    var recordSystemFields: [String: Data] = [:]
    // Erst hochladen, wenn der Stand der Zone einmal gelesen wurde: sonst schiebt ein zweites
    // Geraet, das die Liste ueber den SwiftData-Abgleich bekommen hat, seinen aelteren Stand
    // ueber die Aenderungen der anderen.
    var hasFetchedRemoteState: Bool = false

    var zoneID: CKRecordZone.ID {
        CKRecordZone.ID(zoneName: zoneName, ownerName: ownerName)
    }

    var databaseScope: CKDatabase.Scope {
        isOwnedByCurrentUser ? .private : .shared
    }

    // Der Zonenname traegt die Listen-ID und ist damit eindeutig -- dieselbe Liste kann auf
    // einem Geraet nicht gleichzeitig eigene Freigabe und fremde sein. Der Owner-Name taugt
    // nicht als Teil der Identitaet: eine selbst angelegte Zone heisst lokal
    // `__defaultOwner__`, kommt vom Server aber mit dem echten Nutzer-Datensatznamen zurueck.
    // Beides als zwei Zonen zu fuehren hiess: zweiter Zustand ohne Fingerabdruecke, und damit
    // jeder Artikel erneut als neu angewendet.
    func matches(_ zoneID: CKRecordZone.ID) -> Bool {
        zoneID.zoneName == zoneName
    }
}

nonisolated struct ShoppingParticipantProfile: Codable, Sendable, Equatable {
    var colorSlot: Int
    var photoData: Data?
    var displayName: String?
}

nonisolated struct ShoppingSharePersistedState: Codable, Sendable {
    // Mit dem Wechsel des CloudKit-Containers zeigen alle gemerkten Zonen und
    // Engine-Zustaende ins Leere. Passt die Version nicht, wird die Datei verworfen statt
    // gegen Zonen zu synchronisieren, die es im neuen Container nie gab.
    static let currentVersion = 2

    var version: Int = 0
    var zones: [ShoppingShareZoneState] = []
    var privateEngineState: CKSyncEngine.State.Serialization?
    var sharedEngineState: CKSyncEngine.State.Serialization?
}

nonisolated final class ShoppingShareStore: @unchecked Sendable {
    private let fileURL: URL
    private var cached: ShoppingSharePersistedState
    private let writeQueue = DispatchQueue(label: "YuTrack.ShoppingShareStore", qos: .utility)
    private let pendingLock = NSLock()
    private var pendingSnapshot: ShoppingSharePersistedState?
    private var isWriteScheduled = false

    init(fileURL: URL = URL.applicationSupportDirectory.appending(path: "ShoppingShareSync.json")) {
        self.fileURL = fileURL
        if let data = try? Data(contentsOf: fileURL),
           let decoded = try? JSONDecoder().decode(ShoppingSharePersistedState.self, from: data),
           decoded.version == ShoppingSharePersistedState.currentVersion {
            cached = decoded
        } else {
            cached = ShoppingSharePersistedState(version: ShoppingSharePersistedState.currentVersion)
        }
    }

    var zones: [ShoppingShareZoneState] { cached.zones }

    func zoneState(for zoneID: CKRecordZone.ID) -> ShoppingShareZoneState? {
        cached.zones.first { $0.matches(zoneID) }
    }

    func zoneState(forListID listID: UUID) -> ShoppingShareZoneState? {
        cached.zones.first { $0.listID == listID }
    }

    func upsert(_ state: ShoppingShareZoneState) {
        var updated = state
        // Eine eigene Zone spricht man immer als `__defaultOwner__` an; der echte
        // Datensatzname des Nutzers, den der Server zurueckmeldet, gehoert nicht in den
        // gespeicherten Zustand.
        if updated.isOwnedByCurrentUser {
            updated.ownerName = CKCurrentUserDefaultName
        }

        guard let index = cached.zones.firstIndex(where: { $0.matches(state.zoneID) }) else {
            cached.zones.append(updated)
            persist()
            return
        }

        if updated.recordFingerprints.isEmpty {
            updated.recordFingerprints = cached.zones[index].recordFingerprints
        }
        if updated.recordSystemFields.isEmpty {
            updated.recordSystemFields = cached.zones[index].recordSystemFields
        }
        updated.hasFetchedRemoteState = updated.hasFetchedRemoteState || cached.zones[index].hasFetchedRemoteState
        cached.zones[index] = updated
        persist()
    }

    func removeZoneState(_ zoneID: CKRecordZone.ID) {
        cached.zones.removeAll { $0.matches(zoneID) }
        persist()
    }

    func removeAllZoneStates() {
        cached.zones.removeAll()
        persist()
    }

    func replaceZoneStates(_ zones: [ShoppingShareZoneState]) {
        cached.zones = zones
        persist()
    }

    func engineState(for scope: CKDatabase.Scope) -> CKSyncEngine.State.Serialization? {
        scope == .private ? cached.privateEngineState : cached.sharedEngineState
    }

    func saveEngineState(_ serialization: CKSyncEngine.State.Serialization?, for scope: CKDatabase.Scope) {
        if scope == .private {
            cached.privateEngineState = serialization
        } else {
            cached.sharedEngineState = serialization
        }
        persist()
    }

    func reset() {
        cached = ShoppingSharePersistedState(version: ShoppingSharePersistedState.currentVersion)
        persist()
    }

    // Dieser Zustand wird bei jedem Ereignis der Sync-Engine gesichert, und er traegt die
    // Systemfelder jedes Datensatzes sowie die Profilfotos aller Teilnehmer -- schnell einige
    // hundert Kilobyte. Ihn synchron zu kodieren und atomar zu schreiben hielt dabei jedes Mal
    // den Main-Thread an; das war der spuerbare Ruckler beim Abhaken und beim Abgleich.
    // Geschrieben wird deshalb im Hintergrund, und ein Schwall von Aenderungen faellt zu einem
    // einzigen Schreibvorgang mit dem neuesten Stand zusammen.
    private func persist() {
        pendingLock.lock()
        pendingSnapshot = cached
        let wasScheduled = isWriteScheduled
        isWriteScheduled = true
        pendingLock.unlock()

        guard !wasScheduled else { return }
        writeQueue.async { [weak self] in
            self?.writePendingSnapshots()
        }
    }

    // Vor dem Wechsel in den Hintergrund einmal ausschreiben. Ohne das koennte der zuletzt
    // gemerkte Stand fehlen, wenn das System die App aus dem Speicher wirft -- und ohne ihn
    // weiss der naechste Push nicht mehr, was bereits hochgeladen war.
    func flush() {
        writeQueue.sync {
            writePendingSnapshots()
        }
    }

    private func writePendingSnapshots() {
        while true {
            pendingLock.lock()
            guard let snapshot = pendingSnapshot else {
                isWriteScheduled = false
                pendingLock.unlock()
                return
            }
            pendingSnapshot = nil
            pendingLock.unlock()
            write(snapshot)
        }
    }

    private func write(_ state: ShoppingSharePersistedState) {
        guard let data = try? JSONEncoder().encode(state) else { return }
        try? FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try? data.write(to: fileURL, options: .atomic)
    }
}

nonisolated enum ShoppingShareSystemFields {
    static func encode(_ record: CKRecord) -> Data {
        let coder = NSKeyedArchiver(requiringSecureCoding: true)
        record.encodeSystemFields(with: coder)
        coder.finishEncoding()
        return coder.encodedData
    }

    static func decode(_ data: Data) -> CKRecord? {
        guard let coder = try? NSKeyedUnarchiver(forReadingFrom: data) else { return nil }
        coder.requiresSecureCoding = true
        let record = CKRecord(coder: coder)
        coder.finishDecoding()
        return record
    }
}

extension UserSettings {
    var shareDisplayNameForAvatar: String? {
        shareDisplayName?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
    }
}

extension ShoppingList {
    var isShared: Bool {
        shareZoneName != nil
    }

    var isSharedByMe: Bool {
        guard isShared else { return false }
        if isShareOwner { return true }
        if let owner = shareZoneOwnerName {
            return owner == CKCurrentUserDefaultName
        }
        return false
    }

    var sharePermission: ShoppingSharePermission {
        guard isShared, !isSharedByMe else { return .readWrite }
        return sharePermissionRaw.flatMap(ShoppingSharePermission.init(rawValue:)) ?? .readWrite
    }

    var isReadOnlyShare: Bool {
        isShared && !isSharedByMe && sharePermission == .readOnly
    }

    var shareZoneID: CKRecordZone.ID? {
        guard let shareZoneName else { return nil }
        return CKRecordZone.ID(zoneName: shareZoneName, ownerName: shareZoneOwnerName ?? CKCurrentUserDefaultName)
    }

    func clearShareState() {
        shareZoneName = nil
        shareZoneOwnerName = nil
        shareOwnerDisplayName = nil
        sharePermissionRaw = nil
        shareParticipantCount = 0
        isShareOwner = false
    }
}

nonisolated extension String {
    var nilIfEmpty: String? {
        isEmpty ? nil : self
    }
}

nonisolated enum ShoppingShareParticipantFormatter {
    static func name(of identity: CKUserIdentity) -> String? {
        if let components = identity.nameComponents {
            let formatted = PersonNameComponentsFormatter.localizedString(from: components, style: .default)
            if !formatted.trimmingCharacters(in: .whitespaces).isEmpty { return formatted }
        }
        if let email = identity.lookupInfo?.emailAddress, !email.isEmpty { return email }
        if let phone = identity.lookupInfo?.phoneNumber, !phone.isEmpty { return phone }
        return nil
    }

    // Fuer den eigenen Zugang liefert CloudKit keine Namensbestandteile -- der Eigentuemer
    // stand deshalb als "Unbekannte Person" in seiner eigenen Teilnehmerliste. Und aus dem
    // spaeter geholten `CKShare` fehlt der Name des Eigentuemers ebenfalls oft; dafuer ist
    // `fallback` da, gefuellt aus der Einladung.
    static func displayName(
        for participant: CKShare.Participant,
        isCurrentUser: Bool = false,
        fallback: String? = nil
    ) -> String {
        if isCurrentUser { return String(localized: "Du") }
        if let name = name(of: participant.userIdentity) { return name }
        if let fallback, !fallback.isEmpty { return fallback }
        if participant.acceptanceStatus == .pending { return String(localized: "Eingeladene Person") }
        return String(localized: "Unbekannte Person")
    }

    static func isCurrentUser(_ participant: CKShare.Participant, in share: CKShare) -> Bool {
        participant.participantID == share.currentUserParticipant?.participantID
    }

    static func statusText(for participant: CKShare.Participant) -> String {
        switch participant.acceptanceStatus {
        case .accepted: String(localized: "Teilnimmt")
        case .pending: String(localized: "Eingeladen")
        case .removed: String(localized: "Entfernt")
        default: String(localized: "Unbekannt")
        }
    }
}
