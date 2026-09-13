import SwiftData
import SwiftUI

// Alles zu einer Gruppe: Name und Symbol (Eigentuemer), die Mitglieder, die Einladung als
// Unterseite, und ganz unten der Weg hinaus -- dieselbe Ordnung wie bei den Listen.
struct FinanceGroupManagementView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext

    let group: FinanceGroup

    @State private var name: String
    @State private var emoji: String
    @State private var isLeaving = false
    @State private var confirmingLeave = false
    @State private var errorMessage: String?

    private let directory = FinanceGroupDirectory.shared
    private let people = ShoppingMemberDirectory.shared

    init(group: FinanceGroup) {
        self.group = group
        _name = State(initialValue: group.name)
        _emoji = State(initialValue: group.emoji)
    }

    private var isOwner: Bool {
        guard let me = directory.currentUserID ?? AccountScope.lastUserID else { return false }
        return group.ownerID == nil || group.ownerID == me
    }

    private var members: [RemoteFinanceGroupMember] {
        directory.members(of: group.id)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack {
                        TextField("Symbol", text: $emoji)
                            .frame(width: 44)
                            .multilineTextAlignment(.center)
                            .onChange(of: emoji) { _, newValue in
                                if let last = newValue.last { emoji = String(last) }
                            }
                        TextField("Name", text: $name)
                    }
                    .disabled(!isOwner)
                } footer: {
                    if !isOwner {
                        Text("Name und Symbol ändert der Eigentümer.")
                    }
                }

                if isOwner {
                    Section {
                        NavigationLink {
                            FinanceGroupInviteView(group: group)
                        } label: {
                            Label("Einladen", systemImage: "person.badge.plus")
                        }
                    }
                }

                Section("Mitglieder") {
                    if members.isEmpty {
                        Text("Noch nicht abgeglichen.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(members, id: \.userID) { member in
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
                            if member.isOwner {
                                Text("Eigentümer")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }

                Section {
                    DestructiveRowButton(title: "Gruppe verlassen", systemImage: "rectangle.portrait.and.arrow.right") {
                        confirmingLeave = true
                    }
                    .disabled(isLeaving)
                } footer: {
                    Text("Deine Buchungen im eigenen Konto bleiben. Verlässt der Letzte die Gruppe, ist sie weg.")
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

    private func name(of userID: UUID) -> String {
        if people.isCurrentUser(userID) || userID == directory.currentUserID { return String(localized: "Du") }
        return people.displayName(for: userID) ?? String(localized: "Mitglied")
    }

    private func saveDetails() {
        guard isOwner else { return }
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

// Der Code fuer neue Mitglieder -- wie bei den Listen, nur ohne Rollen: in einer Gruppe sind
// alle gleich, bis auf den, dem sie gehoert.
struct FinanceGroupInviteView: View {
    @Environment(\.dateDisplayFormat) private var dateDisplayFormat

    let group: FinanceGroup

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
                    Text("Gültig bis \(invite.expiresAt.formatted(DateDisplay.styled(.dateTime.day().month().year(), format: dateDisplayFormat))). Der Code kann von mehreren Personen benutzt werden.")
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
                } footer: {
                    Text("Der Code gilt sieben Tage und kann von mehreren Personen benutzt werden.")
                }
            }
        }
        .navigationTitle("Einladen")
        .navigationBarTitleDisplayMode(.inline)
        .task { await loadInvite() }
        .alert("Das hat nicht geklappt", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private func loadInvite() async {
        defer { isLoading = false }
        guard backend.isConfigured else { return }
        do {
            invite = try await backend.financeGroups.activeInvite(forGroup: group.id)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func createInvite() async {
        isWorking = true
        defer { isWorking = false }
        do {
            invite = try await backend.financeGroups.createInvite(groupID: group.id)
        } catch {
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
