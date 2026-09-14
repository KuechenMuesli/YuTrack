import Foundation
import Observation

// Wer gehoert zu welcher Liste, und wie heisst er? Fuer die Zuordnung eines Artikels reicht die
// Kennung des Erstellers nicht -- angezeigt werden soll ein Name. Der steht im Profil, und
// sichtbar sind Profile nur von Leuten, mit denen man eine Liste teilt.
@MainActor
@Observable
final class ShoppingMemberDirectory {
    static let shared = ShoppingMemberDirectory()

    private(set) var currentUserID: UUID?
    private var membersByList: [UUID: [UUID: RemoteShoppingRole]] = [:]
    private var namesByUser: [UUID: String] = [:]
    private var photosByUser: [UUID: Data] = [:]
    private var colorSlotsByUser: [UUID: Int] = [:]
    // Fehlt der Eintrag, gilt die Liste als schreibbar -- im Zweifel offen, wie beim
    // Berechtigungsstand selbst.
    private var seatsByList: [UUID: RemoteSeatStatus] = [:]

    func update(
        currentUserID: UUID,
        members: [RemoteShoppingMember],
        profiles: [RemoteProfile],
        photos: [UUID: Data] = [:]
    ) {
        // Nur schreiben, was sich geaendert hat: das Verzeichnis wird alle acht Sekunden neu
        // gefuellt, und jede Zuweisung laesst alle Zeilen mit Avataren neu zeichnen -- auch wenn
        // dieselben Leute mit denselben Bildern darin stehen.
        if self.currentUserID != currentUserID {
            self.currentUserID = currentUserID
        }

        var grouped: [UUID: [UUID: RemoteShoppingRole]] = [:]
        for member in members {
            grouped[member.listID, default: [:]][member.userID] = member.role
        }
        if membersByList != grouped {
            membersByList = grouped
        }

        for profile in profiles {
            if let name = profile.displayName, !name.isEmpty, namesByUser[profile.userID] != name {
                namesByUser[profile.userID] = name
            }
            if let slot = profile.avatarColorSlot, colorSlotsByUser[profile.userID] != slot {
                colorSlotsByUser[profile.userID] = slot
            }
        }

        for (userID, data) in photos where photosByUser[userID] != data {
            photosByUser[userID] = data
        }
    }

    // Namen und Farben aus anderen Quellen -- etwa den Mitgliedern einer Finanzgruppe -- ohne die
    // Listenzugehoerigkeiten anzufassen.
    func merge(profiles: [RemoteProfile], photos: [UUID: Data] = [:]) {
        for profile in profiles {
            if let name = profile.displayName, !name.isEmpty, namesByUser[profile.userID] != name {
                namesByUser[profile.userID] = name
            }
            if let slot = profile.avatarColorSlot, colorSlotsByUser[profile.userID] != slot {
                colorSlotsByUser[profile.userID] = slot
            }
        }
        for (userID, data) in photos where photosByUser[userID] != data {
            photosByUser[userID] = data
        }
    }

    func reset() {
        currentUserID = nil
        membersByList = [:]
        namesByUser = [:]
        photosByUser = [:]
        colorSlotsByUser = [:]
        seatsByList = [:]
    }

    func setSeats(_ seats: [RemoteSeatStatus]) {
        let byList = Dictionary(seats.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        if seatsByList != byList {
            seatsByList = byList
        }
    }

    func seats(of listID: UUID) -> RemoteSeatStatus? {
        seatsByList[listID]
    }

    func photo(for userID: UUID) -> Data? {
        photosByUser[userID]
    }

    func colorSlot(for userID: UUID) -> Int? {
        colorSlotsByUser[userID]
    }

    // Geteilt ist eine Liste, sobald jemand ausser einem selbst dazugehoert. Ohne diese Grenze
    // traegt jede Zeile einer Einzelliste einen Avatar, der immer dieselbe Person zeigt.
    func isShared(listID: UUID) -> Bool {
        (membersByList[listID]?.count ?? 0) > 1
    }

    func isCurrentUser(_ userID: UUID?) -> Bool {
        guard let userID, let currentUserID else { return userID == nil }
        return userID == currentUserID
    }

    func displayName(for userID: UUID) -> String? {
        namesByUser[userID]
    }

    var currentUserDisplayName: String? {
        currentUserID.flatMap { namesByUser[$0] }
    }

    func role(of userID: UUID, inList listID: UUID) -> RemoteShoppingRole? {
        membersByList[listID]?[userID]
    }

    func isOwner(of listID: UUID) -> Bool {
        guard let currentUserID else { return false }
        return membersByList[listID]?[currentUserID] == .owner
    }

    // Ohne bekannten Eigentuemer gilt eine Liste als eigene -- dieselbe Lesart wie bei der
    // Schranke des eigenen Abos: das ist eine, die noch nie abgeglichen wurde.
    func isOwnedByCurrentUser(listID: UUID) -> Bool {
        guard let owner = membersByList[listID]?.first(where: { $0.value == .owner })?.key else { return true }
        return owner == currentUserID
    }

    // Ein Admin darf alles ausser uebergeben und loeschen -- fuer die Oberflaeche zaehlt er
    // deshalb ueberall dort wie der Eigentuemer, wo es ums Verwalten geht.
    func canManageMembers(of listID: UUID) -> Bool {
        guard let currentUserID else { return false }
        return membersByList[listID]?[currentUserID]?.canManageMembers ?? false
    }

    // Nur lesen darf, wer Leser ist -- **und** jeder ohne Pro, sobald mehr Personen ohne Pro in
    // der Liste sind, als Plaetze da sind. Die Liste bleibt sichtbar, sie laesst sich nur nicht
    // mehr aendern; der Server weist solche Schreibversuche ohnehin ab, und ein Geraet, das
    // trotzdem schreibt, haette nur einen Abgleich, der still fehlschlaegt.
    func isReadOnly(listID: UUID) -> Bool {
        guard let currentUserID else { return false }
        if isLockedBySeats(listID: listID) { return true }
        if membersByList[listID]?[currentUserID] == .viewer { return true }
        return isLockedByOwnPlan(listID: listID)
    }

    // Wer Pro hat, schreibt immer; ohne Pro nur, solange die Plaetze reichen.
    func isLockedBySeats(listID: UUID) -> Bool {
        guard ProEntitlement.current.blocksPaidFeatures else { return false }
        return seatsByList[listID]?.isOverCapacity ?? false
    }

    // Eine **eigene** Liste ist der bezahlte Teil des Einkaufs -- mitmachen in einer fremden ist
    // der kostenlose. Ohne Berechtigung bleibt sie deshalb lesbar, aber unveraenderlich; der
    // Server sieht das genauso und weist ihr Anlegen ohnehin ab.
    //
    // Ohne bekannten Eigentuemer gilt sie als eigene: das ist die Liste, die beim Anlegen eines
    // Kontos von selbst entsteht und noch nie abgeglichen wurde.
    //
    // Sobald der Server Plaetze fuer die Liste nennt, gilt allein seine Regel: eine eigene Liste
    // mit einem Pro-Mitglied darin ist fuer den Eigentuemer ohne Pro ein normaler Platz.
    func isLockedByOwnPlan(listID: UUID) -> Bool {
        guard ProEntitlement.current.blocksPaidFeatures else { return false }
        guard let currentUserID else { return false }
        guard seatsByList[listID] == nil else { return false }
        let owner = membersByList[listID]?.first { $0.value == .owner }?.key
        return owner == nil || owner == currentUserID
    }

    func ownerDisplayName(of listID: UUID) -> String? {
        guard let owner = membersByList[listID]?.first(where: { $0.value == .owner })?.key else { return nil }
        return namesByUser[owner]
    }

    func participantCount(of listID: UUID) -> Int {
        membersByList[listID]?.count ?? 0
    }

    // Mit wie vielen **anderen** die Liste geteilt ist. Zu zweit ist sie mit einer Person geteilt,
    // nicht mit zweien -- man selbst zaehlt nicht zu denen, mit denen man teilt.
    func otherParticipantCount(of listID: UUID) -> Int {
        guard let members = membersByList[listID] else { return 0 }
        guard let currentUserID else { return members.count }
        return members.keys.count { $0 != currentUserID }
    }
}
