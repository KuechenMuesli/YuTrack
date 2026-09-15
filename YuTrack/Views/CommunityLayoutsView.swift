import SwiftData
import SwiftUI
import UIKit

struct CommunityLayoutsView: View {
    @Environment(\.appTheme) private var theme: AppTheme

    @State private var layouts: [RemoteCommunityLayout] = []
    @State private var sort: CommunityLayoutSort = .popular
    @State private var searchText = ""
    @State private var isLoading = false
    @State private var isLoadingMore = false
    @State private var hasMore = true
    @State private var errorMessage: String?
    @State private var savedLayoutName: String?

    private var backend: BackendEnvironment { .shared }

    private static let pageSize = 30

    var body: some View {
        List {
            ForEach(layouts) { layout in
                NavigationLink {
                    CommunityLayoutDetailView(
                        layout: layout,
                        onToggleLike: { toggleLike(layout) },
                        onSaved: { savedLayoutName = layout.name },
                        onHidden: { Task { await reload() } }
                    )
                } label: {
                    CommunityLayoutRow(layout: layout, onToggleLike: { toggleLike(layout) })
                }
                .onAppear {
                    guard layout.id == layouts.last?.id else { return }
                    Task { await loadMore() }
                }
            }

            if isLoadingMore {
                HStack {
                    Spacer()
                    ProgressView()
                    Spacer()
                }
            }
        }
        .overlay {
            if layouts.isEmpty {
                emptyState
            }
        }
        .searchable(text: $searchText, prompt: Text("Layout suchen"))
        .navigationTitle("Community Layouts")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Picker("Sortierung", selection: $sort) {
                        ForEach(CommunityLayoutSort.allCases) { option in
                            Text(option.displayName).tag(option)
                        }
                    }
                } label: {
                    Label("Sortierung", systemImage: "arrow.up.arrow.down")
                }
            }
        }
        .refreshable { await reload() }
        // Die Suche laeuft bei jedem Tastendruck durch diesen Schritt -- ohne die kurze Pause
        // stellt jedes Zeichen eine eigene Anfrage.
        .task(id: reloadKey) {
            if !searchText.isEmpty {
                try? await Task.sleep(for: .milliseconds(300))
                guard !Task.isCancelled else { return }
            }
            await reload()
        }
        .alert("Gespeichert", isPresented: savedAlertBinding) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("„\(savedLayoutName ?? "")“ liegt jetzt als eigenes Layout bei dir. Änderungen daran wirken sich nicht auf das Original aus.")
        }
        .alert("Fehler", isPresented: errorAlertBinding) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private var reloadKey: String {
        "\(sort.rawValue)|\(searchText)"
    }

    @ViewBuilder
    private var emptyState: some View {
        if isLoading {
            ProgressView()
        } else if !searchText.isEmpty {
            ContentUnavailableView.search(text: searchText)
        } else {
            ContentUnavailableView(
                "Noch keine Layouts",
                systemImage: "square.grid.2x2",
                description: Text("Veröffentliche eines deiner Layouts, damit es hier auftaucht.")
            )
        }
    }

    private var savedAlertBinding: Binding<Bool> {
        Binding(get: { savedLayoutName != nil }, set: { if !$0 { savedLayoutName = nil } })
    }

    private var errorAlertBinding: Binding<Bool> {
        Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })
    }

    private func reload() async {
        isLoading = true
        defer { isLoading = false }

        do {
            let page = try await backend.communityLayouts.layouts(
                sort: sort,
                search: searchText,
                limit: Self.pageSize,
                offset: 0
            )
            layouts = page
            hasMore = page.count == Self.pageSize
        } catch {
            layouts = []
            hasMore = false
            errorMessage = error.localizedDescription
        }
    }

    private func loadMore() async {
        guard hasMore, !isLoading, !isLoadingMore else { return }
        isLoadingMore = true
        defer { isLoadingMore = false }

        do {
            let page = try await backend.communityLayouts.layouts(
                sort: sort,
                search: searchText,
                limit: Self.pageSize,
                offset: layouts.count
            )
            let known = Set(layouts.map(\.id))
            layouts.append(contentsOf: page.filter { !known.contains($0.id) })
            hasMore = page.count == Self.pageSize
        } catch {
            hasMore = false
        }
    }

    // Der Haken sitzt sofort, gesendet wird danach: alles andere liesse den Finger auf das Netz
    // warten. Scheitert es, faellt die Anzeige auf den alten Stand zurueck.
    private func toggleLike(_ layout: RemoteCommunityLayout) {
        guard let index = layouts.firstIndex(where: { $0.id == layout.id }) else { return }

        let wasLiked = layouts[index].isLiked
        layouts[index].isLiked = !wasLiked
        layouts[index].likeCount += wasLiked ? -1 : 1
        UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.7)

        Task {
            do {
                try await backend.communityLayouts.setLiked(!wasLiked, layoutID: layout.id)
            } catch {
                guard let current = layouts.firstIndex(where: { $0.id == layout.id }) else { return }
                layouts[current].isLiked = wasLiked
                layouts[current].likeCount += wasLiked ? 1 : -1
                errorMessage = error.localizedDescription
            }
        }
    }
}

private struct CommunityLayoutRow: View {
    @Environment(\.appTheme) private var theme: AppTheme

    let layout: RemoteCommunityLayout
    let onToggleLike: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(layout.name)
                    .font(.body.weight(.medium))
                    .lineLimit(1)

                Text(CommunityLayoutSubtitle.text(
                    authorName: layout.authorName,
                    categoryCount: layout.categoryNames.count
                ))
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }

            Spacer(minLength: 8)

            CommunityLikeButton(
                isLiked: layout.isLiked,
                count: layout.likeCount,
                action: onToggleLike
            )
        }
        .padding(.vertical, 2)
    }
}

private struct CommunityLikeButton: View {
    @Environment(\.appTheme) private var theme: AppTheme

    let isLiked: Bool
    let count: Int
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: isLiked ? "heart.fill" : "heart")
                    .font(.footnote.weight(.semibold))
                Text("\(count)")
                    .font(.footnote.weight(.medium))
                    .monospacedDigit()
            }
            .foregroundStyle(isLiked ? theme.primaryAccent : Color.secondary)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(
                (isLiked ? theme.primaryAccent : Color.secondary).opacity(0.12),
                in: Capsule()
            )
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isLiked ? Text("Gefällt mir nicht mehr") : Text("Gefällt mir"))
    }
}

nonisolated enum CommunityLayoutSubtitle {
    static func text(authorName: String?, categoryCount: Int) -> String {
        let categories = categoryCount == 1
            ? String(localized: "1 Kategorie")
            : String(format: String(localized: "%lld Kategorien"), categoryCount)

        guard let name = authorName?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else {
            return categories
        }
        return "\(name) · \(categories)"
    }
}

struct CommunityLayoutDetailView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var theme: AppTheme

    let layout: RemoteCommunityLayout
    let onToggleLike: () -> Void
    let onSaved: () -> Void
    // Nach Melden oder Blockieren: die Liste laedt neu, ohne den "gespeichert"-Hinweis.
    let onHidden: () -> Void

    @State private var isSaved = false
    @State private var showingReportReasons = false
    @State private var showingBlockConfirmation = false
    @State private var isWorking = false
    @State private var errorMessage: String?

    private var backend: BackendEnvironment { .shared }
    private var isOwn: Bool { layout.authorID == ShoppingMemberDirectory.shared.currentUserID }

    var body: some View {
        List {
            Section {
                LabeledContent("Von") {
                    Text(layout.authorName ?? String(localized: "Unbekannt"))
                }
                LabeledContent("Gefällt") {
                    Text("\(layout.likeCount)")
                        .monospacedDigit()
                }
            }

            Section("Kategorien") {
                ForEach(Array(layout.categoryNames.enumerated()), id: \.offset) { _, name in
                    Text(name)
                }
            }

            Section {
                Button {
                    save()
                } label: {
                    Label(
                        isSaved ? "Gespeichert" : "Als eigenes Layout speichern",
                        systemImage: isSaved ? "checkmark" : "square.and.arrow.down"
                    )
                }
                .disabled(isSaved || layout.categoryNames.isEmpty)
            } footer: {
                Text("Du bekommst eine eigene Kopie. Änderungen daran wirken sich nicht auf das Original aus.")
            }
        }
        .navigationTitle(layout.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                CommunityLikeButton(
                    isLiked: layout.isLiked,
                    count: layout.likeCount,
                    action: onToggleLike
                )
            }
            // Fremde Inhalte brauchen einen Weg, sie zu melden und ihren Urheber auszublenden --
            // beides wirkt sofort, der Server filtert danach.
            if !isOwn {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button {
                            showingReportReasons = true
                        } label: {
                            Label("Layout melden", systemImage: "exclamationmark.bubble")
                        }
                        Button(role: .destructive) {
                            showingBlockConfirmation = true
                        } label: {
                            Label("Autor blockieren", systemImage: "hand.raised")
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                    .disabled(isWorking)
                }
            }
        }
        .confirmationDialog("Warum meldest du dieses Layout?", isPresented: $showingReportReasons, titleVisibility: .visible) {
            ForEach(CommunityReportReason.allCases) { reason in
                Button(reason.title) {
                    Task { await report(reason) }
                }
            }
            Button("Abbrechen", role: .cancel) {}
        } message: {
            Text("Das Layout verschwindet sofort aus deiner Ansicht. Gemeldete Layouts werden geprüft; ab drei Meldungen sind sie für alle ausgeblendet.")
        }
        .confirmationDialog("Diese Person blockieren?", isPresented: $showingBlockConfirmation, titleVisibility: .visible) {
            Button("Blockieren", role: .destructive) {
                Task { await block() }
            }
            Button("Abbrechen", role: .cancel) {}
        } message: {
            Text("Du siehst keine Layouts dieser Person mehr. Deine gespeicherten Kopien bleiben.")
        }
        .alert("Das hat nicht geklappt", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private func report(_ reason: CommunityReportReason) async {
        await moderate { try await backend.communityLayouts.report(layoutID: layout.id, reason: reason.rawValue) }
    }

    private func block() async {
        await moderate { try await backend.communityLayouts.block(authorID: layout.authorID) }
    }

    // Danach ist das Layout auf dem Server fuer diesen Nutzer weg; die Liste laedt neu und
    // dieses Blatt geht zu.
    private func moderate(_ action: () async throws -> Void) async {
        guard !isWorking else { return }
        isWorking = true
        defer { isWorking = false }
        do {
            try await action()
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            onHidden()
            dismiss()
        } catch {
            errorMessage = (error as? BackendError)?.errorDescription ?? error.localizedDescription
        }
    }


    // Die Kopie ist ein gewoehnliches eigenes Layout: eigene Kennung, eigene Kategorien. Nichts
    // verbindet sie danach noch mit dem Original -- genau das ist der Sinn des Speicherns.
    private func save() {
        ShoppingLayoutDuplicator.copy(
            name: layout.name,
            categoryNames: layout.categoryNames,
            in: modelContext
        )
        isSaved = true
        UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
        onSaved()
        dismiss()
    }
}

// Die Gruende stehen als feste Kennungen auf dem Server, damit sich Meldungen zaehlen und
// vergleichen lassen; angezeigt wird die Uebersetzung.
nonisolated enum CommunityReportReason: String, CaseIterable, Identifiable, Sendable {
    case inappropriate
    case spam
    case misleading
    case other

    var id: String { rawValue }

    var title: LocalizedStringResource {
        switch self {
        case .inappropriate: "Anstößig oder beleidigend"
        case .spam: "Spam oder Werbung"
        case .misleading: "Irreführend oder unbrauchbar"
        case .other: "Etwas anderes"
        }
    }
}

// Steht in der Detailansicht eines eigenen Layouts. Ob es schon veroeffentlicht ist, sagt der
// Server: die Kennung ist auf beiden Seiten dieselbe, im lokalen Modell steht dafuer nichts.
struct CommunityLayoutPublishSection: View {
    let layout: ShoppingLayout

    @State private var published: RemoteCommunityLayout?
    @State private var isLoading = true
    @State private var isWorking = false
    @State private var errorMessage: String?
    @State private var showingWithdrawConfirmation = false

    private var backend: BackendEnvironment { .shared }

    private var categoryNames: [String] {
        layout.categories
            .sorted { $0.sortOrder < $1.sortOrder }
            .map(\.name)
    }

    private var isOutdated: Bool {
        guard let published else { return false }
        return published.name != layout.name || published.categoryNames != categoryNames
    }

    var body: some View {
        Section {
            if isLoading {
                HStack {
                    Text("Community")
                    Spacer()
                    ProgressView()
                }
            } else if published == nil {
                Button {
                    Task { await publish() }
                } label: {
                    Label("Veröffentlichen", systemImage: "square.and.arrow.up")
                }
                .disabled(isWorking || categoryNames.isEmpty)
            } else {
                LabeledContent("Gefällt") {
                    Text("\(published?.likeCount ?? 0)")
                        .monospacedDigit()
                }

                if isOutdated {
                    Button {
                        Task { await update() }
                    } label: {
                        Label("Veröffentlichte Fassung aktualisieren", systemImage: "arrow.triangle.2.circlepath")
                    }
                    .disabled(isWorking)
                }

                Button(role: .destructive) {
                    showingWithdrawConfirmation = true
                } label: {
                    Label("Zurückziehen", systemImage: "eye.slash")
                }
                .disabled(isWorking)
            }
        } header: {
            Text("Community")
        } footer: {
            Text(published == nil
                 ? "Andere sehen Name und Kategorien und können sich eine eigene Kopie speichern."
                 : "Wer sich schon eine Kopie gespeichert hat, behält sie.")
        }
        .task { await refresh() }
        .confirmationDialog(
            "Layout zurückziehen?",
            isPresented: $showingWithdrawConfirmation,
            titleVisibility: .visible
        ) {
            Button("Zurückziehen", role: .destructive) {
                Task { await withdraw() }
            }
            Button("Abbrechen", role: .cancel) {}
        } message: {
            Text("Es taucht dann nicht mehr in den Community Layouts auf. Die Likes sind damit weg.")
        }
        .alert("Fehler", isPresented: errorAlertBinding) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private var errorAlertBinding: Binding<Bool> {
        Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })
    }

    private func refresh() async {
        isLoading = true
        defer { isLoading = false }
        published = try? await backend.communityLayouts.layout(id: layout.id)
    }

    private func publish() async {
        isWorking = true
        defer { isWorking = false }

        do {
            try await backend.communityLayouts.publish(
                id: layout.id,
                name: layout.name,
                categoryNames: categoryNames
            )
            UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
            await refresh()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func update() async {
        isWorking = true
        defer { isWorking = false }

        do {
            try await backend.communityLayouts.update(
                id: layout.id,
                name: layout.name,
                categoryNames: categoryNames
            )
            UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
            await refresh()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func withdraw() async {
        isWorking = true
        defer { isWorking = false }

        do {
            try await backend.communityLayouts.withdraw(id: layout.id)
            published = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
