import SwiftData
import SwiftUI
import UIKit

// Einladen ueber das Konto, nicht ueber iCloud. Der Bildschirm steht bewusst neben der bisherigen
// Freigabe: solange beide Wege existieren, soll erkennbar bleiben, welcher gerade benutzt wird.
struct ShoppingInviteView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(\.appTheme) private var theme: AppTheme
    @Environment(\.dateDisplayFormat) private var dateDisplayFormat

    let list: ShoppingList

    @State private var role: RemoteShoppingRole = .editor
    @State private var invite: ShoppingInvite?
    @State private var errorMessage: String?
    @State private var isWorking = false
    @State private var members: [RemoteShoppingMember] = []
    @State private var names: [UUID: String] = [:]

    private var backend: BackendEnvironment { .shared }

    var body: some View {
        NavigationStack {
            Form {
                if !members.isEmpty {
                    Section {
                        ForEach(members, id: \.userID) { member in
                            let isMe = member.userID == ShoppingMemberDirectory.shared.currentUserID
                            let canManage = canManageMembers && member.role != .owner && !isMe

                            NavigationLink {
                                ShoppingMemberDetailView(
                                    member: member,
                                    name: names[member.userID],
                                    isMe: isMe,
                                    canManage: canManageMembers,
                                    canTransferOwnership: isOwner,
                                    onChangeRole: { newRole in
                                        await change(member, to: newRole)
                                    },
                                    onTransferOwnership: {
                                        await transferOwnership(to: member)
                                    },
                                    onRemove: {
                                        await remove(member)
                                    }
                                )
                            } label: {
                                ShoppingMemberRow(
                                    member: member,
                                    name: names[member.userID],
                                    isMe: isMe,
                                    canManage: canManage,
                                    onRemove: { Task { _ = await remove(member) } }
                                )
                            }
                        }
                    } header: {
                        Text("Wer Zugriff hat")
                    } footer: {
                        if canManageMembers {
                            Text("Tippe auf eine Person, um ihre Rechte zu ändern.")
                        }
                    }
                }


                // Einladen koennen Eigentuemer und Admins -- ein Bearbeiter saehe sonst einen
                // Knopf, den der Server abweist.
                if ShoppingListRemoval.canManageList(list) {
                    inviteSection
                }

                if let errorMessage {
                    Section {
                        Text(errorMessage)
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                }
            }
            .task {
                await loadMembers()
                await loadInvite()
            }
            .onChange(of: role) { _, newRole in
                // Beim Laden einer vorhandenen Einladung wird `role` auf ihren Wert gesetzt --
                // ohne diesen Vergleich schickte allein das Anschauen eine Aenderung hinterher.
                guard let invite, invite.role != newRole else { return }
                Task { await updateRole(newRole) }
            }
            .navigationTitle("Einladen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Fertig") { dismiss() }
                }
            }
        }
    }

    @ViewBuilder
    private var inviteSection: some View {
        if let invite, let url = invite.url {
            // Der Code steht in einem **eigenen** Abschnitt und nicht als erste Zeile der Karte:
            // eine Zeile mit durchsichtigem Hintergrund traegt sonst deren abgerundete Oberkante,
            // und die Karte darunter faengt sichtbar eckig an. In einem `header` waere er richtig
            // platziert, aber grau -- die Kopfzeile faerbt ihren Inhalt selbst.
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
                // Kein eigener "Link kopieren": das Teilen-Blatt bietet Kopieren selbst an.
                ShareLink(item: url) {
                    Label("Link teilen", systemImage: "square.and.arrow.up")
                }
                ShoppingCopyButton(title: "Code kopieren", systemImage: "number", value: invite.code)
            } footer: {
                Text("Gültig bis \(invite.expiresAt.formatted(DateDisplay.styled(.dateTime.day().month().year(), format: dateDisplayFormat))).")
            }

            Section {
                rolePicker
            } header: {
                Text("Wer neu beitritt")
            } footer: {
                Text("Gilt für alle, die ab jetzt beitreten. Wer schon dabei ist, behält seine Rechte – die lassen sich unten je Person ändern.")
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

                Button(role: .destructive) {
                    Task { await revokeInvite() }
                } label: {
                    Label("Einladung zurückziehen", systemImage: "link.badge.plus")
                }
                .destructiveTint()
                .disabled(isWorking)
            } footer: {
                Text("Ein zurückgezogener Code funktioniert sofort nicht mehr. Wer damit schon beigetreten ist, bleibt dabei. Ein neuer Code zieht den alten ebenfalls zurück.")
            }
        } else {
            Section {
                rolePicker
            } header: {
                Text("Wer den Link öffnet")
            } footer: {
                Text("Der Link gilt sieben Tage und kann von mehreren Personen benutzt werden.")
            }

            Section {
                Button {
                    Task { await createInvite() }
                } label: {
                    if isWorking {
                        ProgressView()
                    } else {
                        Label("Einladungslink erstellen", systemImage: "link.badge.plus")
                    }
                }
                .disabled(isWorking || !backend.isConfigured)
            }
        }
    }

    private var rolePicker: some View {
        Picker("Berechtigung", selection: $role) {
            Text("Darf ändern").tag(RemoteShoppingRole.editor)
            Text("Darf nur lesen").tag(RemoteShoppingRole.viewer)
        }
        .pickerStyle(.segmented)
        .disabled(isWorking)
    }

    private func loadInvite() async {
        guard backend.isConfigured, isOwner else { return }
        guard let loaded = try? await backend.invites.activeInvite(forList: list.id) else { return }
        invite = loaded
        role = loaded.role
    }

    private func updateRole(_ newRole: RemoteShoppingRole) async {
        guard var current = invite else { return }
        isWorking = true
        defer { isWorking = false }

        do {
            try await backend.invites.setInviteRole(newRole, code: current.code)
            current.role = newRole
            invite = current
        } catch {
            errorMessage = error.localizedDescription
            role = current.role
        }
    }

    private func revokeInvite() async {
        guard let current = invite else { return }
        isWorking = true
        errorMessage = nil
        defer { isWorking = false }

        do {
            try await backend.invites.revokeInvite(code: current.code)
            invite = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // Zuerst der Abgleich: eine gerade angelegte Liste steht noch gar nicht auf dem Server, und
    // dort gilt als Eigentuemer nur, wer in einer Zeile steht. Ohne diesen Schritt scheitert das
    // Einladen zu genau der Liste, die man eben erstellt hat -- der haeufigste Fall ueberhaupt.
    private var isOwner: Bool {
        ShoppingMemberDirectory.shared.isOwner(of: list.id)
    }

    private var canManageMembers: Bool {
        ShoppingMemberDirectory.shared.canManageMembers(of: list.id)
    }

    private func transferOwnership(to member: RemoteShoppingMember) async -> String? {
        do {
            try await backend.shopping.transferOwnership(ofList: list.id, to: member.userID)
            await loadMembers()
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    private func loadMembers() async {
        do {
            let loaded = try await backend.shopping.members(ofList: list.id)
            let profiles = try await backend.shopping.profiles(ids: loaded.map(\.userID))
            members = loaded.sorted { lhs, rhs in
                lhs.role == .owner && rhs.role != .owner
            }
            names = Dictionary(
                profiles.compactMap { profile in profile.displayName.map { (profile.userID, $0) } },
                uniquingKeysWith: { first, _ in first }
            )
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // Geben die Meldung zurueck, statt sie selbst anzuzeigen: gezeigt wird sie dort, wo gedrueckt
    // wurde. Am Fuss dieses Formulars stuende sie ausserhalb des Blickfelds.
    private func change(_ member: RemoteShoppingMember, to newRole: RemoteShoppingRole) async -> String? {
        var updated = member
        updated.role = newRole
        do {
            try await backend.shopping.setMember(updated)
            await loadMembers()
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    private func remove(_ member: RemoteShoppingMember) async -> String? {
        do {
            try await backend.shopping.removeMember(userID: member.userID, fromList: list.id)
            await loadMembers()
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    private func createInvite() async {
        isWorking = true
        errorMessage = nil
        defer { isWorking = false }

        await ShoppingSyncEngine.shared.syncIfPossible(in: modelContext)

        do {
            invite = try await backend.invites.createInvite(listID: list.id, role: role)
        } catch let error as BackendError {
            if case .forbidden = error {
                // Der Abgleich weiss meist genauer, warum die Liste nicht dort ist.
                errorMessage = ShoppingSyncEngine.shared.lastFailure
                    ?? String(localized: "Diese Liste ist noch nicht beim Server angekommen. Versuch es gleich noch einmal.")
            } else {
                errorMessage = error.localizedDescription
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

// Ein Knopf, der kopiert, sah bisher genauso aus wie vorher -- man drueckt und glaubt, es sei
// nichts passiert. Deshalb wechselt er kurz auf "Kopiert" und meldet sich zusaetzlich haptisch.
private struct ShoppingCopyButton: View {
    @Environment(\.appTheme) private var theme: AppTheme

    let title: LocalizedStringResource
    let systemImage: String
    let value: String

    @State private var didCopy = false

    var body: some View {
        Button {
            UIPasteboard.general.string = value
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            withAnimation(.snappy) { didCopy = true }

            Task {
                try? await Task.sleep(for: .seconds(1.6))
                withAnimation(.snappy) { didCopy = false }
            }
        } label: {
            Label(
                didCopy ? "Kopiert" : title,
                systemImage: didCopy ? "checkmark.circle.fill" : systemImage
            )
            .foregroundStyle(didCopy ? Color.green : theme.primaryAccent)
            .contentTransition(.symbolEffect(.replace))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(.isButton)
    }
}

// Der Weg herein: angetippter Link oder abgetippter Code. Die Liste selbst kommt erst mit dem
// naechsten Abgleich -- deshalb wird er hier sofort angestossen, sonst stuende der Nutzer vor
// einer Bestaetigung ohne sichtbares Ergebnis.
@MainActor
final class ShoppingInviteAcceptor {
    static let shared = ShoppingInviteAcceptor()

    private let backend: BackendEnvironment

    init(backend: BackendEnvironment = .shared) {
        self.backend = backend
    }

    func accept(_ url: URL, in modelContext: ModelContext) async -> String? {
        guard let code = InviteCode.extract(from: url.absoluteString) else {
            return String(localized: "Dieser Einladungslink ist unvollständig.")
        }
        guard case let .failed(message) = await join(code: code, in: modelContext) else { return nil }
        return message
    }

    // Gibt die Liste zurueck, der man beigetreten ist: der Weg ueber die Eingabe fuehrt danach
    // direkt hinein, statt den Nutzer in der Uebersicht suchen zu lassen.
    func join(code: String, in modelContext: ModelContext) async -> ShoppingInviteOutcome {
        guard backend.isConfigured else {
            return .failed(BackendError.notConfigured.errorDescription ?? "")
        }

        do {
            let listID = try await backend.invites.acceptInvite(code: code)
            await ShoppingSyncEngine.shared.syncIfPossible(in: modelContext)
            return .joined(listID)
        } catch {
            return .failed(error.localizedDescription)
        }
    }
}

nonisolated enum ShoppingInviteOutcome: Sendable {
    case joined(UUID)
    case failed(String)
}


// Angetippt wird die Person, nicht ein Knopf daneben: alles, was sich an ihr aendern laesst,
// steht auf ihrer eigenen Seite. Der Eigentuemer steht oben und laesst sich dort nicht aendern --
// ihm die Rechte zu nehmen hiesse, eine Liste ohne Eigentuemer zu hinterlassen.
private struct ShoppingMemberRow: View {
    let member: RemoteShoppingMember
    let name: String?
    let isMe: Bool
    let canManage: Bool
    let onRemove: () -> Void

    private var displayName: String {
        if let name, !name.isEmpty { return name }
        return isMe ? String(localized: "Du") : String(localized: "Unbekannt")
    }

    var body: some View {
        HStack(spacing: 12) {
            ShoppingParticipantAvatar(
                displayName: displayName,
                identityKey: member.userID.uuidString,
                colorSlot: ShoppingMemberDirectory.shared.colorSlot(for: member.userID),
                photoData: ShoppingMemberDirectory.shared.photo(for: member.userID),
                diameter: 32
            )

            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: displayName)
                Text(member.role.displayName)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()
        }
        .swipeActions(edge: .trailing) {
            if canManage {
                Button(role: .destructive, action: onRemove) {
                    Label("Entfernen", systemImage: "trash")
                }
                .destructiveTint()
            }
        }
    }
}

// Alles zu einer Person an einer Stelle: Bild und Name oben, darunter was sie darf, darunter der
// Weg hinaus. Die beiden schweren Schritte -- Eigentum uebergeben und entfernen -- fragen nach.
struct ShoppingMemberDetailView: View {
    @Environment(\.dismiss) private var dismiss

    let member: RemoteShoppingMember
    let name: String?
    let isMe: Bool
    let canManage: Bool
    let canTransferOwnership: Bool
    // Melden zurueck, was schiefging -- nil heisst: hat geklappt. Ohne diese Antwort stuende die
    // Anzeige auf einem Wert, den der Server nie angenommen hat.
    let onChangeRole: (RemoteShoppingRole) async -> String?
    let onTransferOwnership: () async -> String?
    let onRemove: () async -> String?

    // Die Rolle liegt hier und nicht in `member`: dieser Wert wurde beim Aufschlagen der Seite
    // kopiert und aendert sich nie wieder. Ohne eigenen Zustand sprang jeder Schalter sofort
    // zurueck, und es sah aus, als passiere nichts.
    @State private var role: RemoteShoppingRole
    @State private var isWorking = false
    @State private var errorMessage: String?
    @State private var showingTransferConfirmation = false
    @State private var showingRemovalConfirmation = false

    init(
        member: RemoteShoppingMember,
        name: String?,
        isMe: Bool,
        canManage: Bool,
        canTransferOwnership: Bool,
        onChangeRole: @escaping (RemoteShoppingRole) async -> String?,
        onTransferOwnership: @escaping () async -> String?,
        onRemove: @escaping () async -> String?
    ) {
        self.member = member
        self.name = name
        self.isMe = isMe
        self.canManage = canManage
        self.canTransferOwnership = canTransferOwnership
        self.onChangeRole = onChangeRole
        self.onTransferOwnership = onTransferOwnership
        self.onRemove = onRemove
        _role = State(initialValue: member.role)
    }

    private var displayName: String {
        if let name, !name.isEmpty { return name }
        return isMe ? String(localized: "Du") : String(localized: "Unbekannt")
    }

    private var isOwner: Bool { role == .owner }

    // Am eigenen Eintrag gibt es nichts einzustellen: sich selbst zu entfernen heisst, die Liste
    // zu verlassen, und das steht dort, wo die Listen stehen.
    private var showsActions: Bool { canManage && !isMe && !isOwner }

    var body: some View {
        List {
            Section {
                VStack(spacing: 12) {
                    ShoppingParticipantAvatar(
                        displayName: displayName,
                        identityKey: member.userID.uuidString,
                        colorSlot: ShoppingMemberDirectory.shared.colorSlot(for: member.userID),
                        photoData: ShoppingMemberDirectory.shared.photo(for: member.userID),
                        diameter: 96
                    )
                    VStack(spacing: 2) {
                        Text(verbatim: displayName)
                            .font(.title2.weight(.semibold))
                        Text(role.displayName)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            }

            if showsActions {
                Section {
                    Picker("Bearbeitungsrechte", selection: editingRole) {
                        Text(RemoteShoppingRole.editor.displayName).tag(RemoteShoppingRole.editor)
                        Text(RemoteShoppingRole.viewer.displayName).tag(RemoteShoppingRole.viewer)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .disabled(isWorking || role == .admin)
                } header: {
                    Text("Bearbeitungsrechte")
                } footer: {
                    if role == .admin {
                        Text("Ein Admin darf ohnehin ändern.")
                    }
                }

                Section {
                    Toggle("Admin", isOn: adminBinding)
                        .disabled(isWorking)

                    if canTransferOwnership {
                        Button("Eigentum übertragen") {
                            showingTransferConfirmation = true
                        }
                        .disabled(isWorking)
                    }
                } header: {
                    Text("Zugriffsrechte")
                } footer: {
                    Text("Ein Admin darf einladen, Mitglieder verwalten und das Layout ändern – das gilt dann auf allen Geräten. Löschen und Übergeben bleiben beim Eigentümer.")
                }

                Section {
                    Button(role: .destructive) {
                        showingRemovalConfirmation = true
                    } label: {
                        Text("Nutzer entfernen")
                    }
                    .destructiveTint()
                    .disabled(isWorking)
                } footer: {
                    Text("Die Liste verschwindet bei dieser Person. Ihre Kopie bleibt stehen, sie wird nur nicht mehr abgeglichen.")
                }
            }
        }
        .navigationTitle(Text(verbatim: displayName))
        .navigationBarTitleDisplayMode(.inline)
        .alert("Das hat nicht geklappt", isPresented: errorBinding) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
        .alert("Liste übergeben?", isPresented: $showingTransferConfirmation) {
            Button("Übertragen", role: .destructive) {
                perform { await onTransferOwnership() } onSuccess: { dismiss() }
            }
            Button("Abbrechen", role: .cancel) {}
        } message: {
            Text("\(displayName) wird Eigentümer der Liste. Du wirst Admin und kannst die Liste danach weder löschen noch weitergeben.")
        }
        .alert("Person entfernen?", isPresented: $showingRemovalConfirmation) {
            Button("Entfernen", role: .destructive) {
                perform { await onRemove() } onSuccess: { dismiss() }
            }
            Button("Abbrechen", role: .cancel) {}
        } message: {
            Text("\(displayName) sieht die Liste danach nicht mehr.")
        }
    }

    private var errorBinding: Binding<Bool> {
        Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })
    }

    private var editingRole: Binding<RemoteShoppingRole> {
        Binding(
            get: { role == .viewer ? .viewer : .editor },
            set: { change(to: $0) }
        )
    }

    // Der Schalter setzt zurueck auf "darf aendern": ein abgesetzter Admin soll nicht stumm zum
    // Nur-Leser werden.
    private var adminBinding: Binding<Bool> {
        Binding(
            get: { role == .admin },
            set: { change(to: $0 ? .admin : .editor) }
        )
    }

    // Die Anzeige springt sofort um und faellt zurueck, wenn der Server ablehnt. Andersherum --
    // erst fragen, dann anzeigen -- haenge jeder Schalter am Netz.
    private func change(to newRole: RemoteShoppingRole) {
        let previous = role
        role = newRole

        perform { await onChangeRole(newRole) } onFailure: {
            role = previous
        }
    }

    private func perform(
        _ action: @escaping () async -> String?,
        onSuccess: @escaping () -> Void = {},
        onFailure: @escaping () -> Void = {}
    ) {
        isWorking = true
        Task {
            defer { isWorking = false }
            guard let message = await action() else {
                onSuccess()
                return
            }
            onFailure()
            errorMessage = message
        }
    }
}
