import CloudKit
import Foundation
import SwiftData

nonisolated enum ShoppingShareError: LocalizedError {
    case cloudUnavailable
    case shareMissing
    case participantNotFound
    case participantsLocked

    var errorDescription: String? {
        switch self {
        case .cloudUnavailable:
            String(localized: "Ohne angemeldeten iCloud-Account lässt sich keine Liste freigeben.")
        case .shareMissing:
            String(localized: "Die Freigabe konnte nicht geladen werden.")
        case .participantNotFound:
            String(localized: "Zu dieser Adresse gibt es keinen iCloud-Account.")
        case .participantsLocked:
            String(localized: "Solange die Liste für jeden mit dem Link offen steht, lassen sich keine einzelnen Personen einladen.")
        }
    }
}

@MainActor
enum ShoppingShareCoordinator {
    static var container: CKContainer {
        ShoppingShareSyncService.shared.container
    }

    static func ensureShare(for list: ShoppingList, in context: ModelContext) async throws -> CKShare {
        guard (try? await container.accountStatus()) == .available else {
            throw ShoppingShareError.cloudUnavailable
        }

        if let existing = try await fetchShare(for: list) {
            return existing
        }

        let zone = CKRecordZone(zoneName: ShoppingShareRecords.zoneName(for: list.id))
        let database = container.privateCloudDatabase
        _ = try await database.modifyRecordZones(saving: [zone], deleting: [])

        let share = CKShare(recordZoneID: zone.zoneID)
        share[CKShare.SystemFieldKey.title] = list.name as CKRecordValue
        // `.none` ist Pflicht, solange Teilnehmer einzeln verwaltet werden sollen: sobald die
        // oeffentliche Berechtigung hoeher steht, lehnt CloudKit addParticipant/removeParticipant
        // ab -- und jeder mit dem Link darf schreiben. Wer das will, stellt es im System-Sheet
        // ausdruecklich auf "Jeder mit dem Link" um.
        share.publicPermission = .none

        let result = try await database.modifyRecords(saving: [share], deleting: [], atomically: true)
        guard let saved = try result.saveResults[share.recordID]?.get() as? CKShare else {
            throw ShoppingShareError.shareMissing
        }

        list.shareZoneName = zone.zoneID.zoneName
        list.shareZoneOwnerName = zone.zoneID.ownerName
        list.isShareOwner = true
        list.sharePermissionRaw = nil
        list.shareOwnerDisplayName = nil
        try? context.save()

        ShoppingShareSyncService.shared.registerOwnedZone(listID: list.id, zoneID: zone.zoneID)
        return saved
    }

    static func fetchShare(for list: ShoppingList) async throws -> CKShare? {
        guard let zoneID = list.shareZoneID else { return nil }
        let database = list.isSharedByMe ? container.privateCloudDatabase : container.sharedCloudDatabase
        let shareID = CKRecord.ID(recordName: CKRecordNameZoneWideShare, zoneID: zoneID)

        let results = try await database.records(for: [shareID])
        guard let result = results[shareID] else { return nil }
        return try result.get() as? CKShare
    }

    @discardableResult
    static func save(_ share: CKShare, isOwner: Bool) async throws -> CKShare {
        let database = isOwner ? container.privateCloudDatabase : container.sharedCloudDatabase
        let result = try await database.modifyRecords(saving: [share], deleting: [], atomically: true)
        guard let saved = try result.saveResults[share.recordID]?.get() as? CKShare else {
            throw ShoppingShareError.shareMissing
        }
        return saved
    }

    // Der Weg ueber das System-Sheet laedt nur ueber Nachrichten/Mail ein; wer den Link
    // kopiert, laedt niemanden ein und bekommt beim Oeffnen eine Absage. Deshalb hier der
    // ausdrueckliche Weg: Apple-ID nachschlagen und als Teilnehmer eintragen.
    @discardableResult
    static func invite(
        _ handle: String,
        permission: ShoppingSharePermission,
        to share: CKShare
    ) async throws -> CKShare {
        guard share.publicPermission == .none else { throw ShoppingShareError.participantsLocked }

        let trimmed = handle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw ShoppingShareError.participantNotFound }

        let participant: CKShare.Participant
        if trimmed.contains("@") {
            let results = try await container.shareParticipants(forEmailAddresses: [trimmed])
            guard let result = results[trimmed] else { throw ShoppingShareError.participantNotFound }
            participant = try result.get()
        } else {
            let results = try await container.shareParticipants(forPhoneNumbers: [trimmed])
            guard let result = results[trimmed] else { throw ShoppingShareError.participantNotFound }
            participant = try result.get()
        }

        participant.role = .privateUser
        participant.permission = permission.cloudKitPermission
        share.addParticipant(participant)
        return try await save(share, isOwner: true)
    }

    @discardableResult
    static func setPermission(
        _ permission: ShoppingSharePermission,
        for participant: CKShare.Participant,
        in share: CKShare
    ) async throws -> CKShare {
        participant.permission = permission.cloudKitPermission
        return try await save(share, isOwner: true)
    }

    @discardableResult
    static func remove(_ participant: CKShare.Participant, from share: CKShare) async throws -> CKShare {
        share.removeParticipant(participant)
        return try await save(share, isOwner: true)
    }

    // Der Eigentuemer loest die Freigabe auf, indem die Zone verschwindet -- die Liste selbst
    // bleibt lokal bestehen und ist danach wieder privat.
    static func stopSharing(_ list: ShoppingList, in context: ModelContext) async throws {
        guard let zoneID = list.shareZoneID else { return }
        list.clearShareState()
        try? context.save()
        try await removeZone(zoneID, isOwner: true)
    }

    // Ein Teilnehmer verlaesst die Freigabe, indem er die Zone aus seiner geteilten Datenbank
    // entfernt. Seine lokale Kopie bleibt als private Liste stehen.
    static func leaveShare(_ list: ShoppingList, in context: ModelContext) async throws {
        guard let zoneID = list.shareZoneID else { return }
        list.clearShareState()
        try? context.save()
        try await removeZone(zoneID, isOwner: false)
    }

    // Nimmt nur die Zonen-Kennung entgegen, damit der Aufrufer die Liste danach loeschen darf,
    // ohne dass hier auf ein bereits entferntes Modellobjekt zugegriffen wird.
    static func removeZone(_ zoneID: CKRecordZone.ID, isOwner: Bool) async throws {
        ShoppingShareSyncService.shared.forgetZone(zoneID)
        let database = isOwner ? container.privateCloudDatabase : container.sharedCloudDatabase
        _ = try await database.modifyRecordZones(saving: [], deleting: [zoneID])
    }

    static func accept(_ metadata: CKShare.Metadata) async {
        // Der Container kommt aus der Einladung, nicht aus unserer Konstanten: eine Freigabe
        // aus einer aelteren Version zeigt sonst auf den falschen Container und wird
        // wortlos angenommen, ohne dass je Daten ankommen.
        let container = CKContainer(identifier: metadata.containerIdentifier)
        do {
            let results = try await container.accept([metadata])
            if let result = results[metadata] {
                _ = try result.get()
            }
        } catch let ckError as CKError where ckError.code == .alreadyShared {
        } catch {
            print("[YuTrack] Freigabe konnte nicht angenommen werden: \(error)")
            return
        }

        let zoneID = metadata.share.recordID.zoneID
        if let listID = ShoppingShareRecords.listID(fromZoneName: zoneID.zoneName) {
            ShoppingShareSyncService.shared.registerSharedZone(
                listID: listID,
                zoneID: zoneID,
                ownerDisplayName: ShoppingShareParticipantFormatter.name(of: metadata.ownerIdentity)
            )
        }
        ShoppingShareSyncService.shared.syncNow()
    }
}
