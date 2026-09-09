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
                            ShoppingMemberRow(
                                member: member,
                                name: names[member.userID],
                                isMe: member.userID == ShoppingMemberDirectory.shared.currentUserID,
                                canManage: isOwner && member.role != .owner,
                                onChangeRole: { newRole in
                                    Task { await change(member, to: newRole) }
                                },
                                onRemove: {
                                    Task { await remove(member) }
                                }
                            )
                        }
                    } header: {
                        Text("Wer Zugriff hat")
                    } footer: {
                        if isOwner {
                            Text("Nach links wischen entfernt jemanden von der Liste. Seine Kopie bleibt bei ihm stehen, sie wird nur nicht mehr abgeglichen.")
                        }
                    }
                }


                // Einladen kann nur der Eigentuemer -- ein Gast saehe sonst einen Knopf, den der
                // Server abweist. Die Pruefung fragt nach "fremde Liste" und nicht nach
                // "Eigentuemer": eine gerade angelegte eigene Liste kennt noch keine
                // Mitgliederzeile, waere danach also faelschlich fremd.
                if !ShoppingListRemoval.isGuest(list) {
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
                        .foregroundStyle(.red)
                }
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

    private func change(_ member: RemoteShoppingMember, to newRole: RemoteShoppingRole) async {
        var updated = member
        updated.role = newRole
        do {
            try await backend.shopping.setMember(updated)
            await loadMembers()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func remove(_ member: RemoteShoppingMember) async {
        do {
            try await backend.shopping.removeMember(userID: member.userID, fromList: list.id)
            await loadMembers()
        } catch {
            errorMessage = error.localizedDescription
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


// Der Eigentuemer steht oben und laesst sich nicht aendern -- ihm die Rechte zu nehmen hiesse,
// eine Liste ohne Eigentuemer zu hinterlassen.
private struct ShoppingMemberRow: View {
    let member: RemoteShoppingMember
    let name: String?
    let isMe: Bool
    let canManage: Bool
    let onChangeRole: (RemoteShoppingRole) -> Void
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
                diameter: 32
            )

            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: displayName)
                Text(roleTitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            if canManage {
                Menu {
                    Button("Darf ändern") { onChangeRole(.editor) }
                    Button("Darf nur lesen") { onChangeRole(.viewer) }
                    Divider()
                    Button("Entfernen", role: .destructive, action: onRemove)
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .swipeActions(edge: .trailing) {
            if canManage {
                Button(role: .destructive, action: onRemove) {
                    Label("Entfernen", systemImage: "trash")
                }
                .tint(AppTheme.standard.destructiveColor)
            }
        }
    }

    private var roleTitle: LocalizedStringKey {
        switch member.role {
        case .owner: "Eigentümer"
        case .editor: "Darf ändern"
        case .viewer: "Darf nur lesen"
        }
    }
}
