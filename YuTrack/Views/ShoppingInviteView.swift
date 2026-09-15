import SwiftData
import SwiftUI
import UIKit

// Einladen ueber das Konto, nicht ueber iCloud. Der Bildschirm steht bewusst neben der bisherigen
// Freigabe: solange beide Wege existieren, soll erkennbar bleiben, welcher gerade benutzt wird.
struct ShoppingListManagementView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(\.appTheme) private var theme: AppTheme
    @Environment(\.dateDisplayFormat) private var dateDisplayFormat

    @Bindable var list: ShoppingList

    @Query(sort: \ShoppingLayout.createdAt) private var allLayouts: [ShoppingLayout]
    @Query(sort: \TransactionCategory.sortOrder) private var financeCategories: [TransactionCategory]
    @Query(sort: \FinanceGroup.createdAt) private var financeGroups: [FinanceGroup]

    @State private var errorMessage: String?
    @State private var members: [RemoteShoppingMember] = []
    @State private var names: [UUID: String] = [:]
    @State private var showingLeaveConfirmation = false
    // An der eigenen Mitgliedszeile auf dem Server, nicht am Geraet: der Server entscheidet, an
    // wen er ueberhaupt schickt -- ein Geraet, das erst beim Empfangen schweigt, ist zu spaet.
    // Hier steht nur die Anzeige; ohne sie spraenge der Schalter zurueck, bis die Mitglieder neu
    // geladen sind.
    @State private var itemNotificationsEnabled = true

    private var backend: BackendEnvironment { .shared }

    var body: some View {
        NavigationStack {
            Form {
                headerSection

                if canManage {
                    Section {
                        Picker("Standard-Layout", selection: layoutBinding) {
                            ForEach(selectableLayouts) { layout in
                                Text(layout.name).tag(Optional(layout.id))
                            }
                        }
                    } footer: {
                        Text("Legt fest, welche Kategorien und deren Reihenfolge diese Liste verwendet – für alle.")
                    }
                }

                Section {
                    Picker("Finanzkategorie", selection: $list.defaultFinanceCategoryName) {
                        Text("Keine").tag(String?.none)
                        ForEach(financeCategories) { category in
                            Text("\(category.emoji) \(category.name)").tag(Optional(category.name))
                        }
                    }

                    Toggle("Mitteilung bei neuen Artikeln", isOn: Binding(
                        get: { itemNotificationsEnabled },
                        set: { isEnabled in
                            itemNotificationsEnabled = isEnabled
                            setItemNotifications(isEnabled)
                        }
                    ))
                } header: {
                    Text("Nur für dich")
                } footer: {
                    Text("Meldet, wenn jemand anderes etwas auf diese Liste setzt. Unter Einstellungen → Mitteilungen für alle Listen zugleich abschaltbar.")
                }

                if !linkableGroups.isEmpty, ownsList || linkedGroup != nil {
                    Section {
                        Picker("Finanzgruppe", selection: financeGroupBinding) {
                            Text("Keine").tag(UUID?.none)
                            ForEach(linkableGroups) { group in
                                Text(verbatim: "\(group.emoji.isEmpty ? "👥" : group.emoji) \(group.name)").tag(Optional(group.id))
                            }
                        }
                        .disabled(!ownsList)
                    } footer: {
                        Text(financeGroupFooter)
                    }
                }

                if canManage {
                    Section {
                        NavigationLink {
                            ShoppingInviteDetailView(list: list)
                        } label: {
                            Label("Einladen", systemImage: "person.badge.plus")
                        }
                    }
                }

                membersSection

                Section {
                    DestructiveRowButton(title: isLastMember ? "Liste löschen" : "Liste verlassen") {
                        showingLeaveConfirmation = true
                    }
                } footer: {
                    Text(leaveFooter)
                }
            }
            // Die Emoji-Tastatur laesst sich damit nach unten wegwischen -- sie hat keine eigene
            // Taste dafuer.
            .scrollDismissesKeyboard(.interactively)
            .task {
                await loadMembers()
            }
            .navigationTitle("Liste verwalten")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fertig") { dismiss() }
                }
            }
            // Fehler als Hinweis, wie im Blatt der Gruppe -- nicht als rote Zeile am Ende des
            // Formulars, die man erst beim Scrollen findet.
            .alert("Das hat nicht geklappt", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(errorMessage ?? "")
            }
            .alert(
                isLastMember ? "Liste löschen?" : "Liste verlassen?",
                isPresented: $showingLeaveConfirmation
            ) {
                Button(isLastMember ? "Löschen" : "Verlassen", role: .destructive) { leave() }
                Button("Abbrechen", role: .cancel) {}
            } message: {
                Text(leaveFooter)
            }
        }
    }

    // Emoji und Name stehen mittig ueber allem: sie sind die Liste, alles andere sind Angaben zu
    // ihr. Wer sie nicht aendern darf, sieht sie trotzdem -- nur eben nicht als Eingabefeld.
    @ViewBuilder
    private var headerSection: some View {
        Section {
            VStack(spacing: 6) {
                if canManage {
                    EmojiKeyboardButton(emoji: emojiBinding, diameter: 96)
                } else {
                    Text(list.displayEmoji)
                        .font(.system(size: 56))
                }

                if canManage {
                    TextField("Listenname", text: $list.name)
                        .font(.title2.weight(.semibold))
                        .multilineTextAlignment(.center)
                } else {
                    Text(verbatim: list.name)
                        .font(.title2.weight(.semibold))
                }
            }
            .frame(maxWidth: .infinity)
            .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
        }
    }

    @ViewBuilder
    private var membersSection: some View {
        if !members.isEmpty {
            Section {
                ForEach(members, id: \.userID) { member in
                    let isMe = member.userID == ShoppingMemberDirectory.shared.currentUserID
                    let mayManage = canManage && member.role != .owner && !isMe

                    NavigationLink {
                        ShoppingMemberDetailView(
                            member: member,
                            name: names[member.userID],
                            isMe: isMe,
                            canManage: canManage,
                            canTransferOwnership: isOwner,
                            onChangeRole: { newRole in await change(member, to: newRole) },
                            onTransferOwnership: { await transferOwnership(to: member) },
                            onRemove: { await remove(member) }
                        ) {
                            ShoppingListMemberInsights(list: list, userID: member.userID)
                        }
                    } label: {
                        ShoppingMemberRow(
                            member: member,
                            name: names[member.userID],
                            isMe: isMe,
                            canManage: mayManage,
                            onRemove: { Task { _ = await remove(member) } }
                        )
                    }
                }
            } header: {
                Text("Mitglieder")
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    SeatStatusFooter(seats: ShoppingMemberDirectory.shared.seats(of: list.id))
                    if canManage {
                        Text("Tippe auf eine Person, um ihre Rechte zu ändern.")
                    }
                }
            }
        }
    }

    private func setItemNotifications(_ isEnabled: Bool) {
        if !isEnabled { ShoppingPushNotifications.clearDelivered(listID: list.id) }
        Task {
            do {
                try await backend.shopping.setNotifications(isEnabled, forList: list.id)
            } catch {
                // Zurueck auf den Stand, den der Server kennt -- ein Schalter, der steht, ohne
                // etwas geaendert zu haben, ist schlimmer als einer, der zurueckspringt.
                itemNotificationsEnabled = !isEnabled
                errorMessage = error.localizedDescription
            }
        }
    }

    private var canManage: Bool {
        ShoppingListRemoval.canManageList(list)
    }

    // Gast-Layouts gehoeren zu genau einer geteilten Liste und haben in der Auswahl einer anderen
    // nichts verloren.
    private var selectableLayouts: [ShoppingLayout] {
        allLayouts.filter { !$0.isGuestLayout || $0.sharedFromListID == list.id }
    }

    private var layoutBinding: Binding<UUID?> {
        Binding(
            get: { list.layout?.id },
            set: { newID in
                guard let layout = selectableLayouts.first(where: { $0.id == newID }),
                      layout.id != list.layout?.id
                else { return }

                list.layout = layout
                list.hasCustomLayoutChoice = !layout.isGuestLayout
                let context = modelContext
                Task { @MainActor in
                    await ShoppingLayoutRefiler.refileItems(of: list, into: layout, context: context)
                }
            }
        )
    }

    private var emojiBinding: Binding<String> {
        Binding(get: { list.displayEmoji }, set: { list.emoji = $0 })
    }

    private var linkedGroup: FinanceGroup? {
        guard let id = list.financeGroupID else { return nil }
        return financeGroups.first { $0.id == id }
    }

    // Verknuepfen laesst sich nur eine eigene Gruppe -- und die schon verknuepfte bleibt in der
    // Auswahl stehen, auch wenn sie inzwischen jemand anderem gehoert: sonst zeigte der Waehler
    // "Keine" fuer eine Liste, die sehr wohl verknuepft ist.
    private var linkableGroups: [FinanceGroup] {
        financeGroups.filter { FinanceGroupDirectory.shared.isOwner(of: $0.id) || $0.id == list.financeGroupID }
    }

    private var financeGroupBinding: Binding<UUID?> {
        Binding(
            get: { linkedGroup?.id },
            set: { newID in
                guard newID != linkedGroup?.id else { return }
                list.financeGroupID = newID
                try? modelContext.save()
                UIImpactFeedbackGenerator(style: .heavy).impactOccurred(intensity: 0.8)
                Task { await ShoppingSyncEngine.shared.pushLocalChanges(in: modelContext) }
            }
        )
    }

    private var ownsList: Bool {
        ShoppingMemberDirectory.shared.isOwnedByCurrentUser(listID: list.id)
    }

    private var financeGroupFooter: String {
        if !ownsList {
            return String(localized: "Die Verknüpfung stellt der Eigentümer der Liste her.")
        }
        if linkedGroup != nil {
            return String(localized: "Wer zur Liste gehört, gehört auch zur Gruppe – und umgekehrt. Nach einem Einkauf wird die Buchung als Gruppenbuchung vorgeschlagen.")
        }
        return String(localized: "Verknüpft die Liste mit einer deiner Finanzgruppen: Mitglieder teilen sich beides, und Einkäufe werden als Gruppenbuchung vorgeschlagen.")
    }

    // Die Mitgliederliste kommt erst nach dem Laden; solange sie leer ist, ist man allein --
    // eine Liste ohne geladene Mitglieder ist entweder nicht geteilt oder noch nicht geantwortet.
    private var isLastMember: Bool {
        members.count <= 1
    }

    private var leaveFooter: String {
        if isLastMember {
            return String(localized: "Du bist die einzige Person in dieser Liste – sie wird damit gelöscht.")
        }
        if isOwner {
            return String(localized: "Die Liste bleibt bestehen. Ein Admin übernimmt sie, sonst jemand anderes aus der Liste.")
        }
        return String(localized: "Du siehst die Liste danach nicht mehr. Für alle anderen bleibt sie unverändert.")
    }

    private func leave() {
        Task {
            if let message = await ShoppingListRemoval.leave(list, in: modelContext) {
                errorMessage = message
                return
            }
            dismiss()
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
            if let own = loaded.first(where: { $0.userID == ShoppingMemberDirectory.shared.currentUserID }) {
                itemNotificationsEnabled = own.notifiesNewItems
            }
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
                .tint(AppTheme.standard.destructiveColor)
            }
        }
    }
}

// Alles zu einer Person an einer Stelle: Bild und Name oben, darunter was sie darf, darunter der
// Weg hinaus. Die beiden schweren Schritte -- Eigentum uebergeben und entfernen -- fragen nach.
// Die eine Seite zu einer Person -- ob aus der Mitgliederliste oder per Tipp auf ein Bild:
// oben Bild, Name und Rolle, dann was sie hier tut (`details`, je nach Liste oder Gruppe), und
// darunter die Rechte und der Rauswurf fuer die, die das duerfen.
struct ShoppingMemberDetailView<Details: View>: View {
    @Environment(\.dismiss) private var dismiss

    // Dieselbe Seite fuer Listen und Finanzgruppen -- nur die Woerter unterscheiden sich.
    enum Subject {
        case list
        case group
    }

    let member: RemoteShoppingMember
    var subject: Subject = .list
    let name: String?
    let isMe: Bool
    let canManage: Bool
    let canTransferOwnership: Bool
    // Melden zurueck, was schiefging -- nil heisst: hat geklappt. Ohne diese Antwort stuende die
    // Anzeige auf einem Wert, den der Server nie angenommen hat.
    let onChangeRole: (RemoteShoppingRole) async -> String?
    let onTransferOwnership: () async -> String?
    let onRemove: () async -> String?
    @ViewBuilder let details: () -> Details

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
        subject: Subject = .list,
        name: String?,
        isMe: Bool,
        canManage: Bool,
        canTransferOwnership: Bool,
        onChangeRole: @escaping (RemoteShoppingRole) async -> String?,
        onTransferOwnership: @escaping () async -> String?,
        onRemove: @escaping () async -> String?,
        @ViewBuilder details: @escaping () -> Details = { EmptyView() }
    ) {
        self.member = member
        self.subject = subject
        self.name = name
        self.isMe = isMe
        self.canManage = canManage
        self.canTransferOwnership = canTransferOwnership
        self.onChangeRole = onChangeRole
        self.onTransferOwnership = onTransferOwnership
        self.onRemove = onRemove
        self.details = details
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

            details()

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
                    if subject == .group {
                        Text("Ein Admin darf einladen, Mitglieder verwalten und Name und Symbol ändern. Löschen und Übergeben bleiben beim Eigentümer.")
                    } else {
                        Text("Ein Admin darf einladen, Mitglieder verwalten und das Layout ändern – das gilt dann auf allen Geräten. Löschen und Übergeben bleiben beim Eigentümer.")
                    }
                }

                Section {
                    DestructiveRowButton(title: "Nutzer entfernen") {
                        showingRemovalConfirmation = true
                    }
                    .disabled(isWorking)
                } footer: {
                    if subject == .group {
                        Text("Die Gruppe verschwindet bei dieser Person. Ihre eigenen Buchungen bleiben.")
                    } else {
                        Text("Die Liste verschwindet bei dieser Person. Ihre Kopie bleibt stehen, sie wird nur nicht mehr abgeglichen.")
                    }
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
        .alert(subject == .group ? "Gruppe übergeben?" : "Liste übergeben?", isPresented: $showingTransferConfirmation) {
            Button("Übertragen", role: .destructive) {
                perform { await onTransferOwnership() } onSuccess: { dismiss() }
            }
            Button("Abbrechen", role: .cancel) {}
        } message: {
            if subject == .group {
                Text("\(displayName) wird Eigentümer der Gruppe. Du wirst Admin und kannst die Gruppe danach weder löschen noch weitergeben.")
            } else {
                Text("\(displayName) wird Eigentümer der Liste. Du wirst Admin und kannst die Liste danach weder löschen noch weitergeben.")
            }
        }
        .alert("Person entfernen?", isPresented: $showingRemovalConfirmation) {
            Button("Entfernen", role: .destructive) {
                perform { await onRemove() } onSuccess: { dismiss() }
            }
            Button("Abbrechen", role: .cancel) {}
        } message: {
            if subject == .group {
                Text("\(displayName) sieht die Gruppe danach nicht mehr.")
            } else {
                Text("\(displayName) sieht die Liste danach nicht mehr.")
            }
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
