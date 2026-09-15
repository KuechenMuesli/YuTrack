import SwiftData
import SwiftUI
import UIKit

// Alles zu einer Gruppe: Symbol und Name (Admins), die Kategorien in den eigenen Finanzen, die
// Einladung als Unterseite, die Mitglieder mit ihren Rollen, und ganz unten der Weg hinaus --
// dieselbe Ordnung wie bei den Listen.
struct FinanceGroupManagementView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext

    let group: FinanceGroup

    @Query(sort: \ShoppingList.createdAt) private var shoppingLists: [ShoppingList]

    @State private var name: String
    @State private var emoji: String
    @State private var members: [RemoteFinanceGroupMember] = []
    @State private var isLeaving = false
    @State private var confirmingLeave = false
    @State private var errorMessage: String?
    @State private var mentionNotificationsEnabled = true
    @AppStorage(FinanceGroupPins.key) private var pinnedRaw = ""

    private var backend: BackendEnvironment { .shared }
    private let directory = FinanceGroupDirectory.shared
    private let people = ShoppingMemberDirectory.shared

    init(group: FinanceGroup) {
        self.group = group
        _name = State(initialValue: group.name)
        _emoji = State(initialValue: group.emoji.isEmpty ? "👥" : group.emoji)
    }

    private var ownRole: RemoteShoppingRole { directory.ownRole(in: group.id) }
    private var isOwner: Bool { ownRole == .owner }
    private var canManage: Bool { ownRole.canManageMembers }
    private var currentUserID: UUID? { directory.currentUserID ?? AccountScope.lastUserID }

    private var isLastMember: Bool { members.count <= 1 }

    private var leaveFooter: String {
        if isLastMember {
            return String(localized: "Du bist die einzige Person in dieser Gruppe – sie wird damit gelöscht. Deine Buchungen im eigenen Konto bleiben.")
        }
        if isOwner {
            return String(localized: "Die Gruppe bleibt bestehen. Ein Admin übernimmt sie, sonst jemand anderes. Deine Buchungen im eigenen Konto bleiben.")
        }
        return String(localized: "Du siehst die Gruppe danach nicht mehr. Deine Buchungen im eigenen Konto bleiben.")
    }

    var body: some View {
        NavigationStack {
            Form {
                // Emoji und Name stehen mittig ueber allem, wie beim Blatt der Listen: sie sind
                // die Gruppe, alles andere sind Angaben zu ihr.
                Section {
                    VStack(spacing: 6) {
                        if canManage {
                            EmojiKeyboardButton(emoji: $emoji, diameter: 96)
                        } else {
                            Text(emoji)
                                .font(.system(size: 56))
                        }

                        if canManage {
                            TextField("Name der Gruppe", text: $name)
                                .font(.title2.weight(.semibold))
                                .multilineTextAlignment(.center)
                        } else {
                            Text(verbatim: name)
                                .font(.title2.weight(.semibold))
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                } footer: {
                    if !canManage {
                        Text("Name und Symbol ändern Eigentümer und Admins.")
                    }
                }

                Section {
                    NavigationLink {
                        FinanceGroupCategoryRulesView(group: group)
                    } label: {
                        Label("Kategorien in deinen Finanzen", systemImage: "tag")
                    }

                    Toggle("In der Finanzübersicht anpinnen", isOn: Binding(
                        get: { FinanceGroupPins.contains(pinnedRaw, group.id) },
                        set: { _ in pinnedRaw = FinanceGroupPins.toggled(pinnedRaw, group.id) }
                    ))

                    Toggle("Mitteilung, wenn ich markiert werde", isOn: Binding(
                        get: { mentionNotificationsEnabled },
                        set: { isEnabled in
                            mentionNotificationsEnabled = isEnabled
                            setMentionNotifications(isEnabled)
                        }
                    ))
                } header: {
                    Text("Nur für dich")
                } footer: {
                    Text("Was die Gruppe als Kategorie führt, kann bei dir anders heißen – hier legst du fest, wie deine Anteile im eigenen Konto eingeordnet werden. Die Mitteilung meldet, wenn dich jemand an einer Buchung markiert; unter Einstellungen → Mitteilungen für alle Gruppen zugleich abschaltbar.")
                }

                shoppingListsSection

                if canManage {
                    Section {
                        NavigationLink {
                            FinanceGroupInviteView(group: group)
                        } label: {
                            Label("Einladen", systemImage: "person.badge.plus")
                        }
                    }
                }

                Section {
                    if members.isEmpty {
                        Text("Noch nicht abgeglichen.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(members, id: \.userID) { member in
                        NavigationLink {
                            ShoppingMemberDetailView(
                                member: RemoteShoppingMember(listID: member.groupID, userID: member.userID, role: member.role, displayName: nil),
                                subject: .group,
                                name: people.displayName(for: member.userID),
                                isMe: member.userID == currentUserID,
                                canManage: canManage,
                                canTransferOwnership: isOwner,
                                onChangeRole: { role in
                                    let message = await FinanceGroupMemberActions.change(member, to: role)
                                    await loadMembers()
                                    return message
                                },
                                onTransferOwnership: {
                                    let message = await FinanceGroupMemberActions.transferOwnership(of: group, to: member.userID, in: modelContext)
                                    await loadMembers()
                                    return message
                                },
                                onRemove: {
                                    let message = await FinanceGroupMemberActions.remove(member)
                                    await loadMembers()
                                    return message
                                }
                            ) {
                                FinanceGroupMemberInsights(group: group, userID: member.userID)
                            }
                        } label: {
                            HStack(spacing: 12) {
                                ShoppingParticipantAvatar(
                                    displayName: name(of: member.userID),
                                    identityKey: member.userID.uuidString,
                                    colorSlot: people.colorSlot(for: member.userID),
                                    photoData: people.photo(for: member.userID),
                                    diameter: 28
                                )
                                Text(name(of: member.userID))
                                Spacer()
                                Text(member.role.displayName)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                } header: {
                    Text("Mitglieder")
                } footer: {
                    SeatStatusFooter(seats: directory.seats(of: group.id))
                }

                Section {
                    DestructiveRowButton(title: "Gruppe verlassen", systemImage: "rectangle.portrait.and.arrow.right") {
                        confirmingLeave = true
                    }
                    .disabled(isLeaving)
                } footer: {
                    Text(leaveFooter)
                }
            }
            .navigationTitle("Gruppe verwalten")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fertig") {
                        saveDetails()
                        dismiss()
                    }
                }
            }
            .task { await loadMembers() }
            .confirmationDialog("Gruppe verlassen?", isPresented: $confirmingLeave, titleVisibility: .visible) {
                Button("Verlassen", role: .destructive) {
                    Task { await leave() }
                }
                Button("Abbrechen", role: .cancel) {}
            }
            .alert("Das hat nicht geklappt", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(errorMessage ?? "")
            }
        }
    }

    private var linkedLists: [ShoppingList] {
        shoppingLists.filter { $0.financeGroupID == group.id }
    }

    private var listChoices: [ShoppingList] {
        guard isOwner else { return linkedLists }
        return shoppingLists.filter { $0.financeGroupID == group.id || people.isOwnedByCurrentUser(listID: $0.id) }
    }

    @ViewBuilder
    private var shoppingListsSection: some View {
        if !listChoices.isEmpty {
            Section {
                ForEach(listChoices) { list in
                    if isOwner {
                        Toggle(isOn: linkBinding(for: list)) {
                            shoppingListLabel(list)
                        }
                    } else {
                        shoppingListLabel(list)
                    }
                }
            } header: {
                Text("Einkaufslisten")
            } footer: {
                Text(shoppingListsFooter)
            }
        }
    }

    private func shoppingListLabel(_ list: ShoppingList) -> some View {
        HStack(spacing: 10) {
            Text(list.displayEmoji)
            Text(verbatim: list.name)
        }
    }

    private var shoppingListsFooter: String {
        if isOwner {
            return String(localized: "Wer zu einer verknüpften Liste gehört, gehört auch zur Gruppe – und umgekehrt. Ein Einkauf aus so einer Liste wird als Gruppenbuchung vorgeschlagen. Eine Liste gehört zu höchstens einer Gruppe.")
        }
        return String(localized: "Wer zu diesen Listen gehört, gehört auch zur Gruppe – und umgekehrt.")
    }

    private func linkBinding(for list: ShoppingList) -> Binding<Bool> {
        Binding(
            get: { list.financeGroupID == group.id },
            set: { isLinked in
                guard isLinked != (list.financeGroupID == group.id) else { return }
                list.financeGroupID = isLinked ? group.id : nil
                try? modelContext.save()
                UIImpactFeedbackGenerator(style: .heavy).impactOccurred(intensity: 0.8)
                Task { await ShoppingSyncEngine.shared.pushLocalChanges(in: modelContext) }
            }
        )
    }

    private func name(of userID: UUID) -> String {
        if userID == currentUserID { return String(localized: "Du") }
        return people.displayName(for: userID) ?? String(localized: "Mitglied")
    }

    private func loadMembers() async {
        members = directory.members(of: group.id)
        guard backend.isConfigured else { return }
        do {
            let loaded = try await backend.financeGroups.members(ofGroups: [group.id])
            let profiles = try await backend.shopping.profiles(ids: loaded.map(\.userID))
            people.merge(profiles: profiles)
            if let userID = currentUserID {
                directory.update(currentUserID: userID, members: directory.allMembers(replacing: group.id, with: loaded))
            }
            members = loaded.sorted { lhs, rhs in
                if lhs.role == .owner { return true }
                if rhs.role == .owner { return false }
                return lhs.joinedAt < rhs.joinedAt
            }
            if let own = loaded.first(where: { $0.userID == currentUserID }) {
                mentionNotificationsEnabled = own.notifiesMentions
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func setMentionNotifications(_ isEnabled: Bool) {
        Task {
            do {
                try await backend.financeGroups.setNotifications(isEnabled, forGroup: group.id)
            } catch {
                mentionNotificationsEnabled = !isEnabled
                errorMessage = error.localizedDescription
            }
        }
    }



    private func saveDetails() {
        guard canManage else { return }
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return }
        var changed = false
        if group.name != trimmed { group.name = trimmed; changed = true }
        if group.emoji != emoji { group.emoji = emoji; changed = true }
        guard changed else { return }
        try? modelContext.save()
        Task { await FinanceGroupSyncEngine.shared.pushLocalChanges(in: modelContext) }
    }

    private func leave() async {
        isLeaving = true
        defer { isLeaving = false }
        do {
            try await FinanceGroupSyncEngine.shared.leave(group: group, in: modelContext)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

// Der Code fuer neue Mitglieder -- wie bei den Listen: mit der Rolle, die neue Mitglieder
// bekommen, und ohne eigenes "Link kopieren", das bietet das Teilen-Blatt selbst an.
struct FinanceGroupInviteView: View {
    @Environment(\.dateDisplayFormat) private var dateDisplayFormat

    let group: FinanceGroup

    @State private var role: RemoteShoppingRole = .editor
    @State private var invite: FinanceGroupInvite?
    @State private var isWorking = false
    @State private var isLoading = true
    @State private var errorMessage: String?

    private var backend: BackendEnvironment { .shared }

    var body: some View {
        Form {
            if isLoading {
                Section {
                    HStack {
                        Spacer()
                        ProgressView()
                        Spacer()
                    }
                }
            } else if let invite, let url = invite.url {
                Section {
                    Text(InviteCode.spaced(invite.code))
                        .font(.system(.largeTitle, design: .rounded, weight: .semibold))
                        .monospacedDigit()
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                }

                Section {
                    ShareLink(item: url) {
                        Label("Link teilen", systemImage: "square.and.arrow.up")
                    }
                } footer: {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Gültig bis \(invite.expiresAt.formatted(DateDisplay.styled(.dateTime.day().month().year(), format: dateDisplayFormat))). Der Code kann von mehreren Personen benutzt werden.")
                        SeatStatusFooter(seats: FinanceGroupDirectory.shared.seats(of: group.id), context: .invite)
                    }
                }

                Section {
                    rolePicker
                } header: {
                    Text("Wer neu beitritt")
                } footer: {
                    Text("Gilt für alle, die ab jetzt beitreten. Wer schon dabei ist, behält seine Rechte – die lassen sich je Person ändern.")
                }

                Section {
                    Button {
                        Task { await createInvite() }
                    } label: {
                        if isWorking {
                            ProgressView()
                        } else {
                            Label("Neuen Code erstellen", systemImage: "arrow.triangle.2.circlepath")
                        }
                    }
                    .disabled(isWorking)

                    DestructiveRowButton(title: "Einladung zurückziehen", systemImage: "link.badge.plus") {
                        Task { await revokeInvite() }
                    }
                    .disabled(isWorking)
                }
            } else {
                Section {
                    rolePicker
                } header: {
                    Text("Wer den Link öffnet")
                } footer: {
                    Text("Der Code gilt sieben Tage und kann von mehreren Personen benutzt werden.")
                }

                Section {
                    Button {
                        Task { await createInvite() }
                    } label: {
                        if isWorking {
                            ProgressView()
                        } else {
                            Label("Einladungscode erstellen", systemImage: "link.badge.plus")
                        }
                    }
                    .disabled(isWorking || !backend.isConfigured)
                }
            }
        }
        .navigationTitle("Einladen")
        .navigationBarTitleDisplayMode(.inline)
        .task { await loadInvite() }
        .onChange(of: role) { _, newRole in
            guard let invite, invite.role != newRole else { return }
            Task { await updateRole(newRole) }
        }
        .alert("Das hat nicht geklappt", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private var rolePicker: some View {
        Picker("Rolle", selection: $role) {
            Text(RemoteShoppingRole.editor.displayName).tag(RemoteShoppingRole.editor)
            Text(RemoteShoppingRole.viewer.displayName).tag(RemoteShoppingRole.viewer)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .disabled(isWorking)
    }

    private func loadInvite() async {
        defer { isLoading = false }
        guard backend.isConfigured else { return }
        do {
            invite = try await backend.financeGroups.activeInvite(forGroup: group.id)
            if let invite { role = invite.role }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func createInvite() async {
        isWorking = true
        defer { isWorking = false }
        do {
            invite = try await backend.financeGroups.createInvite(groupID: group.id, role: role)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func updateRole(_ newRole: RemoteShoppingRole) async {
        guard let invite else { return }
        isWorking = true
        defer { isWorking = false }
        do {
            try await backend.financeGroups.setInviteRole(newRole, code: invite.code)
            self.invite?.role = newRole
        } catch {
            role = invite.role
            errorMessage = error.localizedDescription
        }
    }

    private func revokeInvite() async {
        guard let invite else { return }
        isWorking = true
        defer { isWorking = false }
        do {
            try await backend.financeGroups.revokeInvite(code: invite.code)
            self.invite = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

// Wie die Kategorien der Gruppe in den eigenen Finanzen heissen. Aufgezaehlt werden die
// Kategorien der Gruppe und dazu, was in ihren Buchungen sonst noch vorkommt; die Wahl gilt
// fuer die eigenen Anteile -- auch rueckwirkend, der Spiegel zieht sie nach.
struct FinanceGroupCategoryRulesView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \TransactionCategory.sortOrder) private var categories: [TransactionCategory]
    @Query private var transactions: [FinanceGroupTransaction]
    @Query private var rules: [FinanceGroupCategoryRule]
    @Query private var sharedCategories: [FinanceGroupCategory]

    let group: FinanceGroup

    init(group: FinanceGroup) {
        self.group = group
        let groupID = group.id
        _transactions = Query(filter: #Predicate<FinanceGroupTransaction> { $0.groupID == groupID })
        _rules = Query(filter: #Predicate<FinanceGroupCategoryRule> { $0.groupID == groupID })
        _sharedCategories = Query(filter: #Predicate<FinanceGroupCategory> { $0.groupID == groupID }, sort: \.sortOrder)
    }

    private var groupCategories: [String] {
        var seen = Set<String>()
        var result: [String] = []
        for name in sharedCategories.map(\.name) + transactions.map(\.category).sorted(by: { $0.localizedStandardCompare($1) == .orderedAscending })
        where !name.isEmpty && seen.insert(name).inserted {
            result.append(name)
        }
        return result
    }

    private func emoji(for groupCategory: String) -> String? {
        sharedCategories.first { $0.name == groupCategory }?.emoji
    }

    var body: some View {
        Form {
            if groupCategories.isEmpty {
                Section {
                    Text("Die Gruppe hat noch keine Kategorien.")
                        .foregroundStyle(.secondary)
                }
            } else {
                Section {
                    ForEach(groupCategories, id: \.self) { groupCategory in
                        Picker(selection: binding(for: groupCategory)) {
                            Text("Keine Kategorie").tag("")
                            ForEach(categories) { category in
                                Text(verbatim: "\(category.emoji) \(category.name)").tag(category.name)
                            }
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(verbatim: [emoji(for: groupCategory), groupCategory].compactMap { $0 }.joined(separator: " "))
                                if let rule = rule(for: groupCategory), rule.isAutomatic {
                                    Text("Automatisch zugeordnet – bitte prüfen")
                                        .font(.caption)
                                        .foregroundStyle(.orange)
                                }
                            }
                        }
                    }
                } header: {
                    Text("In der Gruppe → bei dir")
                } footer: {
                    Text("Gibt es die Kategorie bei dir nicht, wird die ähnlichste gewählt – anhand des Namens und, wenn nötig, mit dem Modell auf dem Gerät. Deine Wahl gilt auch für bestehende Buchungen.")
                }
            }
        }
        .navigationTitle("Kategorien")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func rule(for groupCategory: String) -> FinanceGroupCategoryRule? {
        rules.first { $0.groupCategory == groupCategory }
    }

    private func binding(for groupCategory: String) -> Binding<String> {
        Binding(
            get: {
                if let rule = rule(for: groupCategory) { return rule.ownCategory }
                return FinanceGroupCategoryMatcher.exactMatch(groupCategory, in: categories.map(\.name)) ?? ""
            },
            set: { newValue in
                // Eine Wahl von Hand -- auch dieselbe wie die automatische -- macht die Regel zur
                // eigenen; damit verschwindet der Hinweis zum Pruefen.
                let existing = rules.filter { $0.groupCategory == groupCategory }
                if let first = existing.first {
                    first.ownCategory = newValue
                    first.isAutomatic = false
                    for duplicate in existing.dropFirst() { modelContext.delete(duplicate) }
                } else {
                    modelContext.insert(FinanceGroupCategoryRule(groupID: group.id, groupCategory: groupCategory, ownCategory: newValue))
                }
                try? modelContext.save()
                Task { await FinanceGroupSyncEngine.shared.pushLocalChanges(in: modelContext) }
            }
        )
    }
}
