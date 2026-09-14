import SwiftData
import SwiftUI
import UIKit

// Der Weg hinein: ein Code oder ein Link. Steht auf einer eigenen Seite, weil das Einladen selten
// vorkommt -- gebraucht wird viel oefter, wer schon dabei ist und was er darf.
struct ShoppingInviteDetailView: View {
    @Environment(\.dateDisplayFormat) private var dateDisplayFormat

    let list: ShoppingList

    @State private var role: RemoteShoppingRole = .editor
    @State private var invite: ShoppingInvite?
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
                // Der Code steht in einem **eigenen** Abschnitt und nicht als erste Zeile der
                // Karte: eine Zeile mit durchsichtigem Hintergrund traegt sonst deren abgerundete
                // Oberkante, und die Karte darunter faengt sichtbar eckig an. In einem `header`
                // waere er richtig platziert, aber grau -- die Kopfzeile faerbt ihren Inhalt selbst.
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
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Gültig bis \(invite.expiresAt.formatted(DateDisplay.styled(.dateTime.day().month().year(), format: dateDisplayFormat))).")
                        SeatStatusFooter(seats: ShoppingMemberDirectory.shared.seats(of: list.id), context: .invite)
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
        .navigationTitle("Einladungen")
        .navigationBarTitleDisplayMode(.inline)
        .task { await loadInvite() }
        .onChange(of: role) { _, newRole in
            // Beim Laden einer vorhandenen Einladung wird `role` auf ihren Wert gesetzt -- ohne
            // diesen Vergleich schickte allein das Anschauen eine Aenderung hinterher.
            guard let invite, invite.role != newRole else { return }
            Task { await updateRole(newRole) }
        }
        .alert("Das hat nicht geklappt", isPresented: errorBinding) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private var rolePicker: some View {
        Picker("Berechtigung", selection: $role) {
            Text(RemoteShoppingRole.editor.displayName).tag(RemoteShoppingRole.editor)
            Text(RemoteShoppingRole.viewer.displayName).tag(RemoteShoppingRole.viewer)
        }
        .pickerStyle(.segmented)
        .disabled(isWorking)
    }

    private var errorBinding: Binding<Bool> {
        Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })
    }

    private func loadInvite() async {
        isLoading = true
        defer { isLoading = false }
        guard backend.isConfigured else { return }
        guard let loaded = try? await backend.invites.activeInvite(forList: list.id) else { return }
        invite = loaded
        role = loaded.role
    }

    // Zuerst der Abgleich: eine gerade angelegte Liste steht noch gar nicht auf dem Server, und
    // dort gilt als Eigentuemer nur, wer in einer Zeile steht. Ohne diesen Schritt scheitert das
    // Einladen zu genau der Liste, die man eben erstellt hat -- der haeufigste Fall ueberhaupt.
    private func createInvite() async {
        isWorking = true
        defer { isWorking = false }

        await ShoppingSyncEngine.shared.syncIfPossible(in: ModelContext(YuTrackModelContainer.shared))

        do {
            invite = try await backend.invites.createInvite(listID: list.id, role: role)
        } catch let error as BackendError {
            if case .forbidden = error {
                errorMessage = ShoppingSyncEngine.shared.lastFailure
                    ?? String(localized: "Diese Liste ist noch nicht beim Server angekommen. Versuch es gleich noch einmal.")
            } else {
                errorMessage = error.errorDescription
            }
        } catch {
            errorMessage = error.localizedDescription
        }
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
        defer { isWorking = false }

        do {
            try await backend.invites.revokeInvite(code: current.code)
            invite = nil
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
