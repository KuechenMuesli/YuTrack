import SwiftData
import SwiftUI
import UIKit

// Einladen ueber das Konto, nicht ueber iCloud. Der Bildschirm steht bewusst neben der bisherigen
// Freigabe: solange beide Wege existieren, soll erkennbar bleiben, welcher gerade benutzt wird.
struct ShoppingInviteView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(\.appTheme) private var theme: AppTheme

    let list: ShoppingList

    @State private var role: RemoteShoppingRole = .editor
    @State private var invite: ShoppingInvite?
    @State private var errorMessage: String?
    @State private var isWorking = false

    private var backend: BackendEnvironment { .shared }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Berechtigung", selection: $role) {
                        Text("Darf ändern").tag(RemoteShoppingRole.editor)
                        Text("Darf nur lesen").tag(RemoteShoppingRole.viewer)
                    }
                    .pickerStyle(.segmented)
                    .disabled(invite != nil)
                } header: {
                    Text("Wer den Link öffnet")
                } footer: {
                    Text("Der Link gilt sieben Tage und kann von mehreren Personen benutzt werden.")
                }

                if let invite, let url = invite.url {
                    Section {
                        ShareLink(item: url) {
                            Label("Link teilen", systemImage: "square.and.arrow.up")
                        }

                        Button {
                            UIPasteboard.general.string = url.absoluteString
                        } label: {
                            Label("Link kopieren", systemImage: "doc.on.doc")
                        }

                        LabeledContent("Code") {
                            Text(verbatim: invite.code)
                                .monospaced()
                                .textSelection(.enabled)
                        }
                    } header: {
                        Text("Einladung")
                    } footer: {
                        Text("Wer den Code abtippt statt den Link zu öffnen, kommt genauso hinein.")
                    }
                } else {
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

                if let errorMessage {
                    Section {
                        Text(errorMessage)
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                }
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

    // Zuerst der Abgleich: eine gerade angelegte Liste steht noch gar nicht auf dem Server, und
    // dort gilt als Eigentuemer nur, wer in einer Zeile steht. Ohne diesen Schritt scheitert das
    // Einladen zu genau der Liste, die man eben erstellt hat -- der haeufigste Fall ueberhaupt.
    private func createInvite() async {
        isWorking = true
        errorMessage = nil
        defer { isWorking = false }

        await ShoppingSyncEngine.shared.syncIfPossible(in: modelContext)

        do {
            invite = try await backend.invites.createInvite(listID: list.id, role: role)
        } catch let error as BackendError {
            if case .forbidden = error {
                errorMessage = String(localized: "Diese Liste ist noch nicht beim Server angekommen. Versuch es gleich noch einmal.")
            } else {
                errorMessage = error.localizedDescription
            }
        } catch {
            errorMessage = error.localizedDescription
        }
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
        return await accept(code: code, in: modelContext)
    }

    func accept(code: String, in modelContext: ModelContext) async -> String? {
        guard backend.isConfigured else { return BackendError.notConfigured.errorDescription }

        do {
            _ = try await backend.invites.acceptInvite(code: code)
            await ShoppingSyncEngine.shared.syncIfPossible(in: modelContext)
            return nil
        } catch {
            return error.localizedDescription
        }
    }
}
