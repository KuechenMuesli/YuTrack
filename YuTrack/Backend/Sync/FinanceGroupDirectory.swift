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

    func members(of groupID: UUID) -> [RemoteFinanceGroupMember] {
        membersByGroup[groupID] ?? []
    }

    func isMember(_ userID: UUID?, of groupID: UUID) -> Bool {
        guard let userID else { return false }
        return membersByGroup[groupID]?.contains { $0.userID == userID } ?? false
    }
}
