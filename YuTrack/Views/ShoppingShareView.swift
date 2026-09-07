import CloudKit
import SwiftData
import SwiftUI
import UIKit

struct ShoppingShareView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Bindable var list: ShoppingList

    @State private var share: CKShare?
    @State private var isLoading = true
    @State private var isWorking = false
    @State private var errorMessage: String?
    @State private var cloudSharingRequest: CloudSharingRequest?

    var body: some View {
        NavigationStack {
            Form {
                if isLoading {
                    HStack {
                        ProgressView()
                        Text("Freigabe wird geladen …")
                            .foregroundStyle(.secondary)
                    }
                } else if let share {
                    ShoppingShareParticipantsSection(
                        share: share,
                        list: list,
                        isOwner: list.isSharedByMe,
                        ownerFallbackName: list.shareOwnerDisplayName,
                        onChangePermission: changePermission,
                        onRemove: removeParticipant
                    )
                    inviteSection
                    endSection
                } else if list.isShared {
                    // Die Liste ist freigegeben, die Freigabe war nur nicht zu laden. Hier
                    // erneut "freigeben" anzubieten wuerde eine zweite Zone anlegen und die
                    // bestehende Freigabe vom Geraet abschneiden.
                    unavailableSection
                    endSection
                } else {
                    startSection
                }

                if let errorMessage {
                    Section {
                        Text(errorMessage)
                            .foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle("Liste freigeben")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Fertig") { dismiss() }
                }
            }
            .disabled(isWorking)
            .task { await loadShare() }
            // `onDismiss` statt allein auf `cloudSharingControllerDidSaveShare` zu vertrauen:
            // der Delegate feuert nur, wenn im System-Sheet tatsaechlich etwas gespeichert
            // wurde. Wer es nur ansieht und mit dem Haekchen schliesst, ohne etwas zu aendern,
            // loeste sonst kein `loadShare()` aus -- das Ergebnis war der leere Anfangszustand
            // hinter einem laengst bestehenden Share.
            .sheet(item: $cloudSharingRequest, onDismiss: { Task { await loadShare() } }) { request in
                CloudSharingSheet(
                    share: request.share,
                    container: ShoppingShareCoordinator.container,
                    title: list.name
                ) {
                    Task { await loadShare() }
                } onStopSharing: {
                    stopSharingLocally()
                }
                .ignoresSafeArea()
            }
        }
    }

    @ViewBuilder
    private var startSection: some View {
        Section {
            Button {
                Task { await startSharing() }
            } label: {
                Label("Personen einladen", systemImage: "person.crop.circle.badge.plus")
            }
        } header: {
            Text("Gemeinsam einkaufen")
        } footer: {
            Text("Eingeladene Personen sehen dieselbe Liste. Wer abhakt oder etwas hinzufügt, sieht das beim anderen ebenfalls.")
        }
    }

    @ViewBuilder
    private var unavailableSection: some View {
        Section {
            Button {
                Task { await loadShare() }
            } label: {
                Label("Erneut versuchen", systemImage: "arrow.clockwise")
            }
        } footer: {
            Text("Die Freigabe dieser Liste ist gerade nicht erreichbar.")
        }
    }

    @ViewBuilder
    private var inviteSection: some View {
        if list.isSharedByMe, let share {
            if share.publicPermission == .none {
                ShoppingShareInviteSection(onInvite: invite)
            }
            ShoppingShareLinkSection(
                url: share.url,
                onOpenSystemSheet: { cloudSharingRequest = CloudSharingRequest(share: share) }
            )
        }
    }

    private func invite(_ handle: String, _ permission: ShoppingSharePermission) {
        // CloudKit verschickt beim Eintragen eines Teilnehmers nichts -- kein Mail, keine SMS.
        // Der Link muss danach von Hand zugestellt werden, sonst passiert fuer die
        // eingeladene Person sichtbar gar nichts.
        guard let share else { return }
        Task {
            isWorking = true
            defer { isWorking = false }
            do {
                errorMessage = nil
                let updated = try await ShoppingShareCoordinator.invite(handle, permission: permission, to: share)
                self.share = updated
                list.shareParticipantCount = max(updated.participants.count - 1, 0)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    @ViewBuilder
    private var endSection: some View {
        Section {
            if list.isSharedByMe {
                Button(role: .destructive) {
                    Task { await stopSharing() }
                } label: {
                    Label("Freigabe beenden", systemImage: "person.crop.circle.badge.xmark")
                }
            } else {
                Button(role: .destructive) {
                    Task { await leaveShare() }
                } label: {
                    Label("Liste verlassen", systemImage: "rectangle.portrait.and.arrow.right")
                }
            }
        } footer: {
            Text("Die Liste bleibt auf diesem Gerät erhalten und ist danach wieder privat.")
        }
    }

    private func loadShare() async {
        isLoading = true
        defer { isLoading = false }
        guard list.isShared else {
            share = nil
            return
        }
        do {
            share = try await ShoppingShareCoordinator.fetchShare(for: list)
            if let share {
                list.shareParticipantCount = max(share.participants.count - 1, 0)
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // Kein automatisches Praesentieren des System-Sheets mehr: das erzwang bislang einen
    // zusaetzlichen Wegtipp-Schritt, bevor die eigentliche Verwaltung (Einladen per Adresse,
    // Link, Teilnehmerliste) ueberhaupt sichtbar war. Die Liste ist mit `share` gesetzt sofort
    // fertig verwaltbar; das System-Sheet bleibt ueber "Ueber Nachrichten oder Mail teilen"
    // erreichbar, fuer wer es will.
    private func startSharing() async {
        isWorking = true
        defer { isWorking = false }
        do {
            share = try await ShoppingShareCoordinator.ensureShare(for: list, in: modelContext)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func changePermission(_ permission: ShoppingSharePermission, for participant: CKShare.Participant) {
        guard let share else { return }
        Task {
            isWorking = true
            defer { isWorking = false }
            do {
                self.share = try await ShoppingShareCoordinator.setPermission(permission, for: participant, in: share)
            } catch {
                errorMessage = error.localizedDescription
                await loadShare()
            }
        }
    }

    private func removeParticipant(_ participant: CKShare.Participant) {
        guard let share else { return }
        Task {
            isWorking = true
            defer { isWorking = false }
            do {
                let updated = try await ShoppingShareCoordinator.remove(participant, from: share)
                self.share = updated
                list.shareParticipantCount = max(updated.participants.count - 1, 0)
            } catch {
                errorMessage = error.localizedDescription
                await loadShare()
            }
        }
    }

    private func stopSharing() async {
        isWorking = true
        defer { isWorking = false }
        do {
            try await ShoppingShareCoordinator.stopSharing(list, in: modelContext)
            share = nil
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func leaveShare() async {
        isWorking = true
        defer { isWorking = false }
        do {
            try await ShoppingShareCoordinator.leaveShare(list, in: modelContext)
            share = nil
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func stopSharingLocally() {
        if let zoneID = list.shareZoneID {
            ShoppingShareSyncService.shared.forgetZone(zoneID)
        }
        list.clearShareState()
        try? modelContext.save()
        share = nil
        dismiss()
    }
}

private struct CloudSharingRequest: Identifiable {
    let id = UUID()
    let share: CKShare
}

private struct ShoppingShareParticipantsSection: View {
    let share: CKShare
    let list: ShoppingList
    let isOwner: Bool
    let ownerFallbackName: String?
    let onChangePermission: (ShoppingSharePermission, CKShare.Participant) -> Void
    let onRemove: (CKShare.Participant) -> Void

    // Steht die oeffentliche Berechtigung hoeher als `.none`, lehnt CloudKit jedes Aendern
    // der Teilnehmerliste ab. Die Knoepfe dann anzubieten hiesse, Fehlschlaege zu verkaufen.
    private var canManageParticipants: Bool {
        isOwner && share.publicPermission == .none
    }

    var body: some View {
        Section {
            ForEach(share.participants, id: \.participantID) { participant in
                ShoppingShareParticipantRow(
                    participant: participant,
                    list: list,
                    isCurrentUser: ShoppingShareParticipantFormatter.isCurrentUser(participant, in: share),
                    fallbackName: participant.role == .owner ? ownerFallbackName : nil,
                    canManage: canManageParticipants && participant.role != .owner,
                    onChangePermission: { onChangePermission($0, participant) },
                    onRemove: { onRemove(participant) }
                )
            }
        } header: {
            Text("Personen")
        } footer: {
            if isOwner && !canManageParticipants {
                Text("Die Liste steht für jeden mit dem Link offen. Einzelne Berechtigungen und das Entfernen von Personen gibt es erst wieder, wenn die Freigabe auf \"Nur eingeladene Personen\" steht.")
            }
        }
    }
}

private struct ShoppingShareParticipantRow: View {
    @Query(filter: #Predicate<UserSettings> { $0.id == "singleton" }) private var settings: [UserSettings]

    let participant: CKShare.Participant
    let list: ShoppingList
    let isCurrentUser: Bool
    let fallbackName: String?
    let canManage: Bool
    let onChangePermission: (ShoppingSharePermission) -> Void
    let onRemove: () -> Void

    // Der selbst eingetragene Name gewinnt -- fuer den eigenen Zugang ist er ohnehin die
    // einzige Quelle, weil CloudKit einem den eigenen Namen nie herausgibt.
    private var resolvedName: String {
        if isCurrentUser, let own = settings.first?.shareDisplayNameForAvatar {
            return own
        }
        if let chosen = profile?.displayName {
            return chosen
        }
        return ShoppingShareParticipantFormatter.displayName(
            for: participant,
            isCurrentUser: isCurrentUser,
            fallback: fallbackName
        )
    }

    private var profile: ShoppingParticipantProfile? {
        ShoppingShareSyncService.shared.participantProfile(forUserRecordName: identityKey, in: list)
    }

    private var identityKey: String {
        participant.userIdentity.userRecordID?.recordName ?? participant.participantID
    }

    // Fuer die eigene Zeile direkt aus den Einstellungen -- naeher an "jetzt" als der zuletzt
    // synchronisierte Stand in der Zone, der bei einer frischen Aenderung erst nachziehen muss.
    private var colorSlot: Int? {
        isCurrentUser ? settings.first?.shareAvatarColorSlot : profile?.colorSlot
    }

    private var photoData: Data? {
        isCurrentUser ? settings.first?.shareAvatarPhotoData : profile?.photoData
    }

    private var theme: AppTheme { settings.first?.theme ?? .standard }

    var body: some View {
        HStack(spacing: 12) {
            ShoppingParticipantAvatar(
                displayName: resolvedName,
                identityKey: identityKey,
                colorSlot: colorSlot,
                photoData: photoData,
                diameter: 32
            )

            VStack(alignment: .leading, spacing: 2) {
                Text(resolvedName)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            if canManage {
                Menu {
                    ForEach(ShoppingSharePermission.allCases, id: \.self) { permission in
                        Button {
                            onChangePermission(permission)
                        } label: {
                            Label(permission.displayName, systemImage: permission.systemImage)
                        }
                    }
                    Divider()
                    Button(role: .destructive, action: onRemove) {
                        Label("Entfernen", systemImage: "trash")
                    }
                } label: {
                    Image(systemName: permissionIcon)
                        .foregroundStyle(.secondary)
                }
            } else {
                Image(systemName: permissionIcon)
                    .foregroundStyle(.secondary)
            }
        }
        .swipeActions(edge: .trailing) {
            if canManage {
                Button(role: .destructive, action: onRemove) {
                    Label("Entfernen", systemImage: "trash")
                }
                .tint(theme.destructiveColor)
            }
        }
    }

    private var subtitle: String {
        if participant.role == .owner {
            return String(localized: "Eigentümer")
        }
        let permission = ShoppingSharePermission(participant.permission)?.displayName
            ?? String(localized: "Unbekannt")
        return "\(ShoppingShareParticipantFormatter.statusText(for: participant)) · \(permission)"
    }

    private var permissionIcon: String {
        ShoppingSharePermission(participant.permission)?.systemImage ?? "person"
    }
}

private struct ShoppingShareLinkSection: View {
    let url: URL?
    let onOpenSystemSheet: () -> Void

    @State private var didCopy = false

    var body: some View {
        Section {
            if let url {
                ShareLink(item: url) {
                    Label("Einladungslink senden", systemImage: "square.and.arrow.up")
                }

                Button {
                    UIPasteboard.general.url = url
                    didCopy = true
                } label: {
                    Label(didCopy ? "Link kopiert" : "Link kopieren", systemImage: didCopy ? "checkmark" : "doc.on.doc")
                }
            }

            Button(action: onOpenSystemSheet) {
                Label("Über Nachrichten oder Mail teilen", systemImage: "person.crop.circle.badge.plus")
            }
        } header: {
            Text("Einladungslink")
        } footer: {
            Text("Eine eingeladene Person bekommt von iCloud keine Nachricht. Schick ihr diesen Link, damit sie beitreten kann. Wer nicht eingeladen ist, kann ihn nicht öffnen.")
        }
    }
}

private struct ShoppingShareInviteSection: View {
    let onInvite: (String, ShoppingSharePermission) -> Void

    @State private var handle = ""
    @State private var permission: ShoppingSharePermission = .readWrite

    var body: some View {
        Section {
            TextField("E-Mail oder Telefonnummer", text: $handle)
                .textContentType(.emailAddress)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.emailAddress)

            Picker("Berechtigung", selection: $permission) {
                ForEach(ShoppingSharePermission.allCases, id: \.self) { option in
                    Text(option.displayName).tag(option)
                }
            }

            Button {
                let trimmed = handle.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { return }
                onInvite(trimmed, permission)
                handle = ""
            } label: {
                Label("Einladen", systemImage: "person.crop.circle.badge.plus")
            }
            .disabled(handle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        } header: {
            Text("Person einladen")
        } footer: {
            Text("Die Adresse muss die einer Apple-ID sein. Die Person wird eingetragen, aber nicht benachrichtigt – schick ihr danach den Einladungslink.")
        }
    }
}

struct CloudSharingSheet: UIViewControllerRepresentable {
    let share: CKShare
    let container: CKContainer
    let title: String
    let onSaved: () -> Void
    let onStopSharing: () -> Void

    func makeUIViewController(context: Context) -> UICloudSharingController {
        let controller = UICloudSharingController(share: share, container: container)
        controller.availablePermissions = [.allowPublic, .allowPrivate, .allowReadOnly, .allowReadWrite]
        controller.delegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ uiViewController: UICloudSharingController, context: Context) {}

    func makeCoordinator() -> Coordinator {
        Coordinator(title: title, onSaved: onSaved, onStopSharing: onStopSharing)
    }

    final class Coordinator: NSObject, UICloudSharingControllerDelegate {
        private let title: String
        private let onSaved: () -> Void
        private let onStopSharing: () -> Void

        init(title: String, onSaved: @escaping () -> Void, onStopSharing: @escaping () -> Void) {
            self.title = title
            self.onSaved = onSaved
            self.onStopSharing = onStopSharing
        }

        func itemTitle(for csc: UICloudSharingController) -> String? {
            title
        }

        func cloudSharingControllerDidSaveShare(_ csc: UICloudSharingController) {
            onSaved()
        }

        func cloudSharingControllerDidStopSharing(_ csc: UICloudSharingController) {
            onStopSharing()
        }

        func cloudSharingController(_ csc: UICloudSharingController, failedToSaveShareWithError error: any Error) {
            print("[YuTrack] Freigabe konnte nicht gesichert werden: \(error)")
        }
    }
}
