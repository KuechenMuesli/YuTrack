import SwiftData
import SwiftUI
import UIKit

nonisolated enum FinanceGroupDestination: Hashable {
    case overview
    case group(UUID)
}

// Ein Ziel ueber die Kennung statt ueber das Objekt: aus einer Mitteilung oder einer angepinnten
// Zeile heraus steht die Gruppe noch nicht in der Hand -- und eine, die es nicht mehr gibt, darf
// den Weg nicht sprengen.
struct FinanceGroupDestinationView: View {
    let destination: FinanceGroupDestination

    @Query(sort: \FinanceGroup.createdAt) private var groups: [FinanceGroup]

    var body: some View {
        switch destination {
        case .overview:
            FinanceGroupsView()
        case .group(let id):
            if let group = groups.first(where: { $0.id == id }) {
                FinanceGroupDetailView(group: group)
            } else {
                ContentUnavailableView(
                    "Gruppe nicht gefunden",
                    systemImage: "person.2.slash",
                    description: Text("Die Gruppe ist auf diesem Gerät noch nicht angekommen oder du gehörst nicht mehr dazu.")
                )
            }
        }
    }
}

// Die angepinnten Gruppen direkt in der Finanzuebersicht, mit denselben Zahlen wie in der
// Gruppenuebersicht -- und dazu, ob man selbst irgendwo markiert ist.
struct FinanceGroupPinnedRows: View {
    @AppStorage(FinanceGroupPins.key) private var pinnedRaw = ""
    @Query(sort: \FinanceGroup.createdAt) private var groups: [FinanceGroup]
    @Query private var transactions: [FinanceGroupTransaction]
    @Query private var shares: [FinanceGroupShare]

    private var pinnedGroups: [FinanceGroup] {
        FinanceGroupPins.decode(pinnedRaw).compactMap { id in groups.first { $0.id == id } }
    }

    var body: some View {
        ForEach(pinnedGroups) { group in
            NavigationLink(value: FinanceGroupDestination.group(group.id)) {
                FinanceGroupRow(
                    group: group,
                    potBalance: FinanceGroupSummary.potBalance(of: group, transactions: transactions),
                    openCount: FinanceGroupSummary.openCount(of: group, transactions: transactions, shares: shares),
                    activity: unread.activity(forGroup: group.id)
                )
            }
        }
    }

    private let unread = UnreadIndicators.shared
}

// Die Zahlen einer Gruppe fuer ihre Zeile -- an einer Stelle, weil zwei Uebersichten sie zeigen.
enum FinanceGroupSummary {
    static func potBalance(of group: FinanceGroup, transactions: [FinanceGroupTransaction]) -> Double {
        FinanceGroupLedger.potBalance(
            transactions
                .filter { $0.groupID == group.id }
                .map { FinanceGroupLedger.Entry(kind: $0.kind, amount: $0.amount, potAmount: $0.potAmount) }
        )
    }

    static func openCount(of group: FinanceGroup, transactions: [FinanceGroupTransaction], shares: [FinanceGroupShare]) -> Int {
        let sharesByTransaction = Dictionary(grouping: shares.filter { $0.groupID == group.id }, by: \.transactionID)
        return transactions
            .filter { $0.groupID == group.id && $0.kind == .expense }
            .count { transaction in
                FinanceGroupLedger.openAmount(
                    amount: transaction.amount,
                    potAmount: transaction.potAmount,
                    shares: (sharesByTransaction[transaction.id] ?? []).map(\.amount)
                ) > 0
            }
    }

}

// Der Einstieg in die geteilten Finanzen, sichtbar in der Uebersicht neben den Budgets.
struct FinanceGroupLink: View {
    @Environment(\.appTheme) private var theme: AppTheme
    @Query(sort: \FinanceGroup.createdAt) private var groups: [FinanceGroup]

    private let unread = UnreadIndicators.shared

    var body: some View {
        NavigationLink(value: FinanceGroupDestination.overview) {
            HStack(spacing: 10) {
                Image(systemName: "person.2.fill")
                    .foregroundStyle(theme.primaryAccent)

                Text("Gruppen")

                Spacer(minLength: 8)

                if !groups.isEmpty {
                    Text(groups.count == 1 ? String(localized: "1 Gruppe") : String(format: String(localized: "%lld Gruppen"), groups.count))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                FinanceGroupActivityBadge(activity: unread.financeGroupActivityTotal)
            }
        }
    }
}

// Eine Kapsel fuer alles, was in einer Gruppe wartet: "@1 · 2" heisst eine Markierung und zwei
// weitere neue Buchungen; "@1" nur Markierungen, "2" nur Neues. Zwei Plaketten nebeneinander
// sahen unaufgeraeumt aus, und eine markierte Buchung ist ohnehin auch neu -- sie zaehlt einmal.
struct FinanceGroupActivityBadge: View {
    @Environment(\.appTheme) private var theme: AppTheme
    let activity: UnreadIndicators.GroupActivity

    var body: some View {
        if !activity.isEmpty {
            HStack(spacing: 5) {
                if activity.mentions > 0 {
                    HStack(spacing: 1) {
                        Image(systemName: "at")
                            .font(.caption.weight(.bold))
                        Text(verbatim: clipped(activity.mentions))
                    }
                }
                if activity.mentions > 0, activity.otherNew > 0 {
                    Text(verbatim: "·")
                        .opacity(0.7)
                }
                if activity.otherNew > 0 {
                    Text(verbatim: clipped(activity.otherNew))
                }
            }
            .font(.caption.weight(.semibold))
            .monospacedDigit()
            .foregroundStyle(.white)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(theme.primaryAccent, in: Capsule())
            .accessibilityLabel(accessibilityText)
        }
    }

    private func clipped(_ count: Int) -> String {
        count > 99 ? "99+" : "\(count)"
    }

    private var accessibilityText: String {
        var parts: [String] = []
        if activity.mentions > 0 {
            parts.append(activity.mentions == 1 ? String(localized: "1 Markierung") : String(format: String(localized: "%lld Markierungen"), activity.mentions))
        }
        if activity.otherNew > 0 {
            parts.append(activity.otherNew == 1 ? String(localized: "1 neue Buchung") : String(format: String(localized: "%lld neue Buchungen"), activity.otherNew))
        }
        return parts.joined(separator: ", ")
    }
}

// Alle Gruppen mit dem Stand ihrer Kasse und dem, was darin noch offen ist. Angelegt oder
// beigetreten wird auf demselben Blatt -- der Weg hinein ist derselbe Wunsch wie "neue Gruppe".
struct FinanceGroupsView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.appTheme) private var theme: AppTheme
    @Query(sort: \FinanceGroup.createdAt) private var groups: [FinanceGroup]
    @Query private var transactions: [FinanceGroupTransaction]
    @Query private var shares: [FinanceGroupShare]

    var showsProHint = false

    @AppStorage(FinanceGroupPins.key) private var pinnedRaw = ""
    @State private var showingNewGroup = false
    private let unread = UnreadIndicators.shared

    var body: some View {
        List {
            if showsProHint {
                Section {
                    NavigationLink {
                        ProPaywallView(highlighted: .finance, accent: theme.primaryAccent)
                    } label: {
                        Label {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Eigene Finanzen")
                                    .font(.subheadline.weight(.semibold))
                                Text("Buchungen, Budgets und Auswertungen gehören zu YuTrack Pro. Gruppen, zu denen du eingeladen wirst, kannst du kostenlos nutzen.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        } icon: {
                            Image(systemName: "eurosign.circle.fill")
                                .foregroundStyle(theme.primaryAccent)
                        }
                    }
                }
            }

            if groups.isEmpty {
                Section {
                    ContentUnavailableView(
                        "Keine Gruppen",
                        systemImage: "person.2",
                        description: Text("In einer Gruppe teilt ihr Ausgaben untereinander auf. Die Kasse ist euer gemeinsames Geld; was nicht aus ihr kommt, tragen die Mitglieder als Anteile.")
                    )
                }
            } else {
                Section {
                    ForEach(groups) { group in
                        NavigationLink(value: group) {
                            FinanceGroupRow(
                                group: group,
                                potBalance: FinanceGroupSummary.potBalance(of: group, transactions: transactions),
                                openCount: FinanceGroupSummary.openCount(of: group, transactions: transactions, shares: shares),
                                activity: unread.activity(forGroup: group.id)
                            )
                        }
                        .swipeActions(edge: .leading, allowsFullSwipe: true) {
                            Button {
                                pinnedRaw = FinanceGroupPins.toggled(pinnedRaw, group.id)
                                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                            } label: {
                                Label(
                                    FinanceGroupPins.contains(pinnedRaw, group.id) ? "Lösen" : "Anpinnen",
                                    systemImage: FinanceGroupPins.contains(pinnedRaw, group.id) ? "pin.slash" : "pin"
                                )
                            }
                            .tint(theme.primaryAccent)
                        }
                    }
                } footer: {
                    Text("Nach rechts wischen pinnt eine Gruppe direkt in die Finanzübersicht.")
                }
            }

            Section {
                Button {
                    showingNewGroup = true
                } label: {
                    Label(showsProHint ? "Gruppe beitreten" : "Gruppe anlegen oder beitreten", systemImage: "plus.circle")
                }
            }
        }
        .navigationTitle("Gruppen")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(for: FinanceGroup.self) { group in
            FinanceGroupDetailView(group: group)
        }
        .sheet(isPresented: $showingNewGroup) {
            FinanceGroupNewSheet()
        }
    }
}

struct FinanceGroupRow: View {
    @Environment(\.appTheme) private var theme: AppTheme
    let group: FinanceGroup
    let potBalance: Double
    let openCount: Int
    var activity = UnreadIndicators.GroupActivity()

    var body: some View {
        HStack(spacing: 12) {
            Text(group.emoji.isEmpty ? "👥" : group.emoji)
                .font(.title2)
                .frame(width: 40, height: 40)
                .background(Color.secondary.opacity(0.1), in: Circle())

            VStack(alignment: .leading, spacing: 2) {
                Text(group.name)
                    .font(.headline)
                if openCount > 0 {
                    Text(openCount == 1 ? String(localized: "1 offene Buchung") : String(format: String(localized: "%lld offene Buchungen"), openCount))
                        .font(.caption)
                        .foregroundStyle(theme.primaryAccent)
                } else {
                    Text("Nichts offen")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Spacer()

            // Wartet etwas, steht die Kapsel an der Stelle der Kasse -- beides nebeneinander war
            // zu viel fuer eine Zeile. Der Kassenstand steht ohnehin in der Gruppe selbst.
            if activity.isEmpty {
                VStack(alignment: .trailing, spacing: 2) {
                    Text(potBalance, format: .currency(code: "EUR"))
                        .font(.body.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(potBalance < 0 ? theme.expenseColor : .primary)
                    Text("Kasse")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            } else {
                FinanceGroupActivityBadge(activity: activity)
            }
        }
        .padding(.vertical, 4)
    }
}

// Anlegen und Beitreten auf einem Blatt: oben der Name fuer eine neue Gruppe, darunter der Code
// fuer eine bestehende. Sobald die sechste Ziffer steht, laeuft der Beitritt von selbst.
private struct FinanceGroupNewSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(EntitlementController.self) private var entitlement
    @Query(sort: \TransactionCategory.sortOrder) private var ownCategories: [TransactionCategory]

    @State private var name = ""
    @State private var emoji = "👥"
    @State private var code = ""
    @State private var isJoining = false
    @State private var errorMessage: String?
    @State private var autoAttemptedCode: String?
    @FocusState private var nameFocused: Bool

    private var backend: BackendEnvironment { .shared }

    // Wie bei den Listen: anlegen ist bezahlt, mitmachen nicht. Ohne Pro schrumpft das Blatt auf
    // den Beitritt zusammen -- es bleibt der einzige Weg in eine fremde Gruppe.
    private var canCreate: Bool { entitlement.allows(.finance) }

    var body: some View {
        NavigationStack {
            Form {
                if canCreate {
                    Section {
                        HStack(spacing: 16) {
                            EmojiKeyboardButton(emoji: $emoji)
                            TextField("Name der Gruppe", text: $name)
                                .focused($nameFocused)
                                .submitLabel(.done)
                                .onSubmit(createGroup)
                        }
                    } header: {
                        Text("Neue Gruppe")
                    } footer: {
                        Text("Du bist Eigentümer und kannst andere per Code einladen.")
                    }
                }

                Section {
                    HStack {
                        TextField("Sechsstelliger Code", text: $code)
                            .keyboardType(.numberPad)
                            .font(.system(.title3, design: .rounded, weight: .semibold))
                            .monospacedDigit()
                            .onChange(of: code) { _, newValue in
                                let digits = String(InviteCode.digits(from: newValue).prefix(6))
                                if digits != newValue { code = digits }
                                guard digits.count == 6, autoAttemptedCode != digits else { return }
                                autoAttemptedCode = digits
                                Task { await join(reporting: false) }
                            }
                        if isJoining {
                            ProgressView()
                        }
                    }
                    Button {
                        Task { await join(reporting: true) }
                    } label: {
                        Label("Gruppe beitreten", systemImage: "person.badge.plus")
                    }
                    .disabled(code.count != 6 || isJoining || !backend.isConfigured)
                } header: {
                    Text("Bestehender Gruppe beitreten")
                } footer: {
                    Text("Den Code bekommst du vom Eigentümer der Gruppe.")
                }

                if !canCreate {
                    Section {
                        Text("Eigene Gruppen anlegen gehört zu YuTrack Pro. Mitmachen kannst du überall, wo du eingeladen wirst – je Mitglied mit Pro haben drei Personen ohne Pro Platz.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle(canCreate ? "Neue Gruppe" : "Gruppe beitreten")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Abbrechen") { dismiss() }
                }
                if canCreate {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Hinzufügen", action: createGroup)
                            .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
            }
            .onAppear { nameFocused = canCreate }
            .alert("Das hat nicht geklappt", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(errorMessage ?? "")
            }
        }
    }

    private func createGroup() {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard canCreate, !trimmed.isEmpty else { return }
        let group = FinanceGroup(name: trimmed, emoji: emoji, ownerID: AccountScope.lastUserID)
        modelContext.insert(group)
        // Die Gruppe faengt mit den eigenen Kategorien an -- Name und Symbol wie in den eigenen
        // Finanzen. Wer sie anlegt, kennt sie; die anderen ordnen sie sich beim Abgleich zu.
        for (index, category) in ownCategories.enumerated() {
            modelContext.insert(FinanceGroupCategory(groupID: group.id, name: category.name, emoji: category.emoji, sortOrder: index))
        }
        try? modelContext.save()
        UIImpactFeedbackGenerator(style: .heavy).impactOccurred(intensity: 0.8)
        Task { await FinanceGroupSyncEngine.shared.pushLocalChanges(in: modelContext) }
        dismiss()
    }

    private func join(reporting: Bool) async {
        guard !isJoining else { return }
        isJoining = true
        defer { isJoining = false }

        switch await FinanceGroupInviteAcceptor.shared.join(code: code, in: modelContext) {
        case .joined:
            UIImpactFeedbackGenerator(style: .heavy).impactOccurred(intensity: 0.8)
            dismiss()
        case .failed(let message):
            if reporting { errorMessage = message }
        }
    }
}

// Der Weg herein per Link oder Code -- die Gruppe kommt mit dem naechsten Abgleich, deshalb wird
// er sofort angestossen.
@MainActor
final class FinanceGroupInviteAcceptor {
    static let shared = FinanceGroupInviteAcceptor()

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

    func join(code: String, in modelContext: ModelContext) async -> FinanceGroupInviteOutcome {
        guard backend.isConfigured else {
            return .failed(BackendError.notConfigured.errorDescription ?? "")
        }
        do {
            let groupID = try await backend.financeGroups.acceptInvite(code: code)
            await FinanceGroupSyncEngine.shared.syncIfPossible(in: modelContext)
            return .joined(groupID)
        } catch {
            return .failed(error.localizedDescription)
        }
    }
}

nonisolated enum FinanceGroupInviteOutcome: Sendable {
    case joined(UUID)
    case failed(String)
}
