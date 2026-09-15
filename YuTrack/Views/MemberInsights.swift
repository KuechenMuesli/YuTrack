import SwiftData
import SwiftUI

// Was ein Mitglied auf einer Liste tut: wie viel es aufgeschrieben hat, und was zuletzt. Das
// Gegenstueck zu `FinanceGroupMemberInsights` -- die Abschnitte stehen in
// `ShoppingMemberDetailView`, der einen Seite fuer alles zu einer Person.
struct ShoppingListMemberInsights: View {
    @Environment(\.dateDisplayFormat) private var dateDisplayFormat

    let list: ShoppingList
    let userID: UUID

    @Query private var events: [ShoppingPurchaseEvent]

    init(list: ShoppingList, userID: UUID) {
        self.list = list
        self.userID = userID
        let listID = list.id
        _events = Query(filter: #Predicate<ShoppingPurchaseEvent> { $0.listID == listID })
    }

    private var ownItems: [ShoppingListItem] {
        list.activeItems
            .filter { $0.addedByUserRecordName == userID.uuidString }
            .sorted { $0.createdAt > $1.createdAt }
    }

    var body: some View {
        let items = ownItems
        Section("Auf dieser Liste") {
            LabeledContent("Artikel aufgeschrieben", value: "\(items.count)")
            LabeledContent("Davon offen", value: "\(items.count { !$0.isCompleted })")
        }

        if !items.isEmpty {
            Section("Zuletzt aufgeschrieben") {
                ForEach(items.prefix(10)) { item in
                    HStack {
                        Text(verbatim: item.name)
                            .strikethrough(item.isCompleted)
                            .foregroundStyle(item.isCompleted ? .secondary : .primary)
                        Spacer()
                        Text(item.createdAt.formatted(DateDisplay.styled(.dateTime.day().month(), format: dateDisplayFormat)))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }
}

// Die Handgriffe an einem Gruppenmitglied -- an einer Stelle, weil zwei Wege zur selben Seite
// fuehren: die Mitgliederliste in "Gruppe verwalten" und der Tipp auf ein Bild in der Gruppe.
// Geben die Meldung zurueck statt sie zu zeigen; gezeigt wird sie dort, wo gedrueckt wurde.
@MainActor
enum FinanceGroupMemberActions {
    private static var backend: BackendEnvironment { .shared }

    static func change(_ member: RemoteFinanceGroupMember, to role: RemoteShoppingRole) async -> String? {
        var updated = member
        updated.role = role
        do {
            try await backend.financeGroups.setMember(updated)
            await reloadMembers(of: member.groupID)
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    static func transferOwnership(of group: FinanceGroup, to userID: UUID, in modelContext: ModelContext) async -> String? {
        do {
            try await backend.financeGroups.transferOwnership(ofGroup: group.id, to: userID)
            group.ownerID = userID
            try? modelContext.save()
            await reloadMembers(of: group.id)
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    static func remove(_ member: RemoteFinanceGroupMember) async -> String? {
        do {
            try await backend.financeGroups.removeMember(userID: member.userID, fromGroup: member.groupID)
            await reloadMembers(of: member.groupID)
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    // Das Verzeichnis nachziehen, damit die Rolle ueberall sofort stimmt -- nicht erst beim
    // naechsten Takt.
    static func reloadMembers(of groupID: UUID) async {
        guard backend.isConfigured,
              let loaded = try? await backend.financeGroups.members(ofGroups: [groupID]),
              let userID = FinanceGroupDirectory.shared.currentUserID ?? AccountScope.lastUserID
        else { return }
        let directory = FinanceGroupDirectory.shared
        directory.update(currentUserID: userID, members: directory.allMembers(replacing: groupID, with: loaded))
    }
}

// Die Seite zu einem Gruppenmitglied als Blatt -- aus der Gruppe heraus, per Tipp auf ein Bild.
// Dieselbe Seite wie in "Gruppe verwalten", mit denselben Handgriffen.
struct FinanceGroupMemberSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext

    let group: FinanceGroup
    let userID: UUID

    private let directory = FinanceGroupDirectory.shared
    private let people = ShoppingMemberDirectory.shared

    private var member: RemoteFinanceGroupMember {
        directory.members(of: group.id).first { $0.userID == userID }
            ?? RemoteFinanceGroupMember(groupID: group.id, userID: userID, role: directory.role(of: userID, in: group.id), joinedAt: .distantPast)
    }

    var body: some View {
        let member = member
        NavigationStack {
            ShoppingMemberDetailView(
                member: RemoteShoppingMember(listID: group.id, userID: userID, role: member.role, displayName: nil),
                subject: .group,
                name: people.displayName(for: userID),
                isMe: people.isCurrentUser(userID) || userID == directory.currentUserID,
                canManage: directory.canManageMembers(group.id),
                canTransferOwnership: directory.isOwner(of: group.id),
                onChangeRole: { role in await FinanceGroupMemberActions.change(member, to: role) },
                onTransferOwnership: { await FinanceGroupMemberActions.transferOwnership(of: group, to: userID, in: modelContext) },
                onRemove: { await FinanceGroupMemberActions.remove(member) }
            ) {
                FinanceGroupMemberInsights(group: group, userID: userID)
            }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fertig") { dismiss() }
                }
            }
        }
    }
}
