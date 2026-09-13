import Foundation
import Observation

// Wer gehoert zu welcher Gruppe. Namen und Farben der Leute stehen im `ShoppingMemberDirectory`
// -- Profile sind Profile, gleich ob man eine Liste oder eine Gruppe teilt.
@MainActor
@Observable
final class FinanceGroupDirectory {
    static let shared = FinanceGroupDirectory()

    private(set) var currentUserID: UUID?
    private var membersByGroup: [UUID: [RemoteFinanceGroupMember]] = [:]

    func update(currentUserID: UUID, members: [RemoteFinanceGroupMember]) {
        if self.currentUserID != currentUserID {
            self.currentUserID = currentUserID
        }
        let grouped = Dictionary(grouping: members, by: \.groupID)
            .mapValues { $0.sorted { $0.joinedAt < $1.joinedAt } }
        if membersByGroup != grouped {
            membersByGroup = grouped
        }
    }

    func reset() {
        currentUserID = nil
        membersByGroup = [:]
    }

    // Alle Mitglieder aller Gruppen, mit einer Gruppe frisch ersetzt -- fuer `update`, das den
    // ganzen Bestand nimmt.
    func allMembers(replacing groupID: UUID, with members: [RemoteFinanceGroupMember]) -> [RemoteFinanceGroupMember] {
        membersByGroup.filter { $0.key != groupID }.values.flatMap { $0 } + members
    }

    func members(of groupID: UUID) -> [RemoteFinanceGroupMember] {
        membersByGroup[groupID] ?? []
    }

    func isMember(_ userID: UUID?, of groupID: UUID) -> Bool {
        guard let userID else { return false }
        return membersByGroup[groupID]?.contains { $0.userID == userID } ?? false
    }

    // Ohne bekannte Mitglieder (noch nie abgeglichen) gilt eine Gruppe als eigene: genau das ist
    // eine, die gerade erst angelegt wurde.
    func role(of userID: UUID?, in groupID: UUID) -> RemoteShoppingRole {
        guard let members = membersByGroup[groupID], !members.isEmpty else { return .owner }
        guard let userID else { return .viewer }
        return members.first { $0.userID == userID }?.role ?? .viewer
    }

    func ownRole(in groupID: UUID) -> RemoteShoppingRole {
        role(of: currentUserID ?? AccountScope.lastUserID, in: groupID)
    }

    func canEdit(_ groupID: UUID) -> Bool { ownRole(in: groupID).canEdit }
    func canManageMembers(_ groupID: UUID) -> Bool { ownRole(in: groupID).canManageMembers }
    func isOwner(of groupID: UUID) -> Bool { ownRole(in: groupID) == .owner }
}
