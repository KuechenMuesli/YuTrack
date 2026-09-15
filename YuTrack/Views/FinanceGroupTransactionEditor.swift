import PhotosUI
import SwiftData
import SwiftUI
import UIKit
import UniformTypeIdentifiers

// Eine Buchung der Gruppe -- Ausgabe oder Einnahme, mit derselben Maske wie in den eigenen
// Finanzen: Art, Betrag, Beschreibung, Kategorie, Datum, Belege. Darunter die Aufteilung: bei
// einer Ausgabe, was aus der Kasse kommt und was jedes Mitglied traegt; bei einer Einnahme, wer
// eingezahlt hat. Anteile lassen sich als Betrag tippen oder als Prozentsatz waehlen -- der
// gleiche Anteil aller, die Haelfte, alles, oder ein eigener Wert. Wer einen Anteil traegt,
// bekommt dafuer eine Buchung im eigenen Konto, siehe `FinanceGroupMirror`.
struct FinanceGroupTransactionEditor: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(\.appTheme) private var theme: AppTheme
    @Query private var groupCategories: [FinanceGroupCategory]
    @Query private var groupTransactions: [FinanceGroupTransaction]
    @Query private var existingShares: [FinanceGroupShare]
    @Query private var existingAttachments: [FinanceGroupAttachment]
    @Query private var merchantRules: [ReceiptMerchantRule]

    let group: FinanceGroup
    let transaction: FinanceGroupTransaction?

    @State private var type: TransactionType
    @State private var title: String
    @State private var cents: Int
    @State private var date: Date
    @State private var category: String
    @State private var notes: String
    @State private var potCents: Int
    @State private var shareCents: [UUID: Int] = [:]
    @State private var mentioned: Set<UUID>
    @State private var loadedShares = false
    @State private var hasUserPickedCategory = false
    @State private var pendingAttachments: [PendingReceiptAttachment]
    @State private var showingScanner = false
    @State private var showingPhotoPicker = false
    @State private var showingFileImporter = false
    @State private var selectedPhoto: PhotosPickerItem?
    @State private var openedReceipt: ReceiptDocument?
    @State private var isReadingReceipt = false
    @FocusState private var titleFocused: Bool

    private let initialCents: Int
    private let initialTitle: String
    private let draftCategoryName: String?
    private let groupSwitch: TransactionGroupSwitch?
    private let directory = FinanceGroupDirectory.shared
    private let people = ShoppingMemberDirectory.shared

    init(
        group: FinanceGroup,
        transaction: FinanceGroupTransaction?,
        draft: TransactionDraft? = nil,
        groupSwitch: TransactionGroupSwitch? = nil
    ) {
        self.group = group
        self.transaction = transaction
        self.groupSwitch = transaction == nil ? groupSwitch : nil
        self.draftCategoryName = draft?.categoryName
        let cents = draft?.cents ?? FinanceGroupLedger.cents(transaction?.amount ?? 0)
        let title = draft?.title ?? transaction?.title ?? ""
        _type = State(initialValue: draft?.type ?? (transaction?.kind == .income ? .income : .expense))
        _title = State(initialValue: title)
        _cents = State(initialValue: cents)
        _date = State(initialValue: draft?.date ?? transaction?.date ?? Date())
        _category = State(initialValue: transaction?.category ?? "")
        _notes = State(initialValue: draft?.notes ?? transaction?.notes ?? "")
        _potCents = State(initialValue: FinanceGroupLedger.cents(transaction?.potAmount ?? 0))
        _mentioned = State(initialValue: Set(transaction?.mentionedUserIDs ?? []))
        _pendingAttachments = State(initialValue: draft?.attachments ?? [])
        initialCents = cents
        initialTitle = title
        let groupID = group.id
        let transactionID = transaction?.id ?? UUID()
        _groupCategories = Query(filter: #Predicate<FinanceGroupCategory> { $0.groupID == groupID }, sort: \.sortOrder)
        _groupTransactions = Query(filter: #Predicate<FinanceGroupTransaction> { $0.groupID == groupID })
        _existingShares = Query(filter: #Predicate<FinanceGroupShare> { $0.transactionID == transactionID })
        _existingAttachments = Query(filter: #Predicate<FinanceGroupAttachment> { $0.transactionID == transactionID }, sort: \.createdAt)
    }

    private var isIncome: Bool { type == .income }

    private var currentDraft: TransactionDraft {
        TransactionDraft(
            type: type,
            cents: cents,
            title: title,
            date: date,
            notes: notes,
            categoryName: category.isEmpty ? nil : category,
            attachments: pendingAttachments
        )
    }

    private var members: [RemoteFinanceGroupMember] {
        // Man selbst zuerst: der eigene Anteil ist der, den man meistens eintraegt.
        directory.members(of: group.id).sorted { lhs, rhs in
            let mine = directory.currentUserID
            if lhs.userID == mine { return true }
            if rhs.userID == mine { return false }
            return lhs.joinedAt < rhs.joinedAt
        }
    }

    // Die haeufigsten Kategorien der Gruppe vorn, wie in den eigenen Finanzen.
    private var categoryChoices: [CategoryChoice] {
        let usage = Dictionary(grouping: groupTransactions, by: \.category).mapValues(\.count)
        return groupCategories
            .sorted { lhs, rhs in
                let lhsCount = usage[lhs.name, default: 0]
                let rhsCount = usage[rhs.name, default: 0]
                if lhsCount != rhsCount { return lhsCount > rhsCount }
                return lhs.sortOrder < rhs.sortOrder
            }
            .map { CategoryChoice(name: $0.name, emoji: $0.emoji) }
    }

    private var categorySelection: Binding<String?> {
        Binding(
            get: { category.isEmpty ? nil : category },
            set: { newValue in
                category = newValue ?? ""
                hasUserPickedCategory = true
            }
        )
    }

    private var sharesTotalCents: Int { shareCents.values.reduce(0, +) }

    // Der Teil, der ueberhaupt auf Mitglieder faellt -- die Bezugsgroesse jedes Prozentsatzes.
    private var shareableCents: Int {
        isIncome ? cents : max(0, cents - potCents)
    }

    private var openCents: Int {
        isIncome ? 0 : max(0, cents - potCents - sharesTotalCents)
    }

    private var fits: Bool {
        if isIncome {
            return sharesTotalCents <= cents && shareCents.values.allSatisfy { $0 >= 0 }
        }
        return FinanceGroupLedger.fits(
            amount: FinanceGroupLedger.amount(cents: cents),
            potAmount: FinanceGroupLedger.amount(cents: potCents),
            shares: shareCents.values.map(FinanceGroupLedger.amount(cents:))
        )
    }

    private var canSave: Bool {
        cents > 0 && !title.trimmingCharacters(in: .whitespaces).isEmpty && fits
    }

    private var suggestions: [FinanceGroupSplit.Suggestion] {
        FinanceGroupSplit.suggestions(memberCount: members.count)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                VStack(spacing: 16) {
                    TransactionTypePicker(selection: $type)

                    CentAmountInput(
                        cents: $cents,
                        autoFocus: transaction == nil && initialCents == 0,
                        onNext: { titleFocused = true },
                        keyboardLeading: {
                            ReceiptKeyboardButton(accent: theme.primaryAccent, onSelect: handleSourceSelection)
                        }
                    )
                    .foregroundStyle(isIncome ? theme.incomeColor : .primary)
                }
                .padding(.vertical, 32)
                .padding(.horizontal)
                .frame(maxWidth: .infinity)
                .background(Color(uiColor: .systemGroupedBackground))

                Form {
                    if let groupSwitch {
                        TransactionGroupPickerRow(groupSwitch: groupSwitch, currentDraft: { currentDraft })
                    }

                    Section {
                        TextField("Beschreibung", text: $title)
                            .focused($titleFocused)
                    }

                    splitSection

                    Section("Kategorie") {
                        CategoryChipPicker(choices: categoryChoices, selection: categorySelection) { choice in
                            FinanceGroupCategoryEditor(
                                group: group,
                                category: choice.flatMap { choice in groupCategories.first { $0.name == choice.name } }
                            ) { name in
                                if choice == nil || category == choice?.name {
                                    category = name
                                    hasUserPickedCategory = true
                                }
                            }
                        }
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                    }

                    ReceiptAttachmentsSection(
                        existing: existingAttachments.map {
                            StoredReceiptAttachment(id: $0.id, fileName: $0.fileName, typeIdentifier: $0.typeIdentifier, data: $0.data)
                        },
                        pending: $pendingAttachments,
                        isReading: isReadingReceipt,
                        onDeleteExisting: deleteExistingAttachments,
                        onSelectSource: handleSourceSelection,
                        onOpenDocument: { openedReceipt = $0 }
                    )

                    Section {
                        DatePicker("Datum", selection: $date, displayedComponents: .date)
                        TextField("Notiz", text: $notes, axis: .vertical)
                    }
                }
                .scrollDismissesKeyboard(.interactively)
            }
            .navigationTitle(transaction == nil ? "Neue Buchung" : "Buchung bearbeiten")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Abbrechen") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(transaction == nil ? "Hinzufügen" : "Speichern", action: save)
                        .disabled(!canSave)
                }
            }
            .sheet(isPresented: $showingScanner) {
                ReceiptDocumentScanner(
                    onScan: { data in
                        showingScanner = false
                        appendAttachment(data: data, typeIdentifier: UTType.jpeg.identifier, fileName: "Bon.jpg")
                    },
                    onCancel: { showingScanner = false }
                )
                .ignoresSafeArea()
            }
            .fileImporter(
                isPresented: $showingFileImporter,
                allowedContentTypes: [.pdf, .image],
                allowsMultipleSelection: false,
                onCompletion: handleFileSelection
            )
            .photosPicker(isPresented: $showingPhotoPicker, selection: $selectedPhoto, matching: .images, photoLibrary: .shared())
            .onChange(of: selectedPhoto) { _, item in
                guard let item else { return }
                selectedPhoto = nil
                Task { await appendPickedPhoto(item) }
            }
            .sheet(item: $openedReceipt) { document in
                ReceiptViewer(documents: receiptDocuments, initialSelection: document.id)
            }
            .onAppear {
                loadShares()
                // Wie in den eigenen Finanzen: die haeufigste Kategorie ist vorgewaehlt, ein Tipp
                // tauscht sie -- ein leeres Feld hiesse, dass man erst etwas waehlen muss.
                if transaction == nil, category.isEmpty {
                    if let name = draftCategoryName, categoryChoices.contains(where: { $0.name == name }) {
                        category = name
                    } else if let first = categoryChoices.first {
                        category = first.name
                    }
                }
            }
            .onChange(of: type) { _, newType in
                // Der Kassenanteil gehoert nur zur Ausgabe; eine Einnahme geht ganz hinein.
                if newType == .income { potCents = 0 }
            }
        }
    }

    @ViewBuilder
    private var splitSection: some View {
        Section {
            if !isIncome {
                FinanceGroupShareRow(
                    leading: .pot,
                    name: String(localized: "Kasse"),
                    cents: $potCents,
                    totalCents: cents,
                    remainderCents: cents,
                    suggestions: [.percent(50), .percent(100)]
                )
            }

            ForEach(members, id: \.userID) { member in
                FinanceGroupShareRow(
                    leading: .member(member.userID),
                    name: name(of: member.userID),
                    cents: Binding(
                        get: { shareCents[member.userID] ?? 0 },
                        set: { shareCents[member.userID] = $0 }
                    ),
                    totalCents: cents,
                    remainderCents: shareableCents,
                    restCents: max(0, shareableCents - (sharesTotalCents - (shareCents[member.userID] ?? 0))),
                    suggestions: suggestions,
                    isMentioned: mentioned.contains(member.userID),
                    onToggleMention: isCurrentUser(member.userID) ? nil : { toggleMention(member.userID) }
                )
            }

            if shareableCents > 0, !members.isEmpty {
                Button {
                    splitEqually()
                } label: {
                    Label("Gleich aufteilen", systemImage: "divide")
                }
            }
        } header: {
            Text(isIncome ? "Wer hat eingezahlt" : "Aufteilung")
        } footer: {
            splitFooter
        }
    }

    @ViewBuilder
    private var splitFooter: some View {
        if !mentioned.isEmpty {
            Text("Markiert: \(mentionedNames). Markierte sehen das in der Gruppe und bekommen eine Mitteilung, wenn sie sie eingeschaltet haben.")
        } else if members.count > 1 {
            Text("Tippe auf ein Bild, um jemanden zu markieren – zum Beispiel, wenn er noch etwas begleichen soll.")
        }
        if !fits {
            Text(isIncome ? "Die Anteile sind zusammen mehr als die Einnahme." : "Kasse und Anteile sind zusammen mehr als die Ausgabe.")
                .foregroundStyle(theme.expenseColor)
        } else if isIncome {
            Text("Der ganze Betrag kommt in die Kasse. Wer hier steht, hat aus eigener Tasche eingezahlt und bekommt dafür eine Ausgabe im eigenen Konto.")
        } else if openCents > 0 {
            Text("Offen: \(FinanceGroupLedger.amount(cents: openCents).formatted(.currency(code: "EUR"))) – das können Mitglieder später übernehmen.")
        } else {
            Text("Vollständig aufgeteilt.")
        }
    }

    private func name(of userID: UUID) -> String {
        if isCurrentUser(userID) { return String(localized: "Du") }
        return people.displayName(for: userID) ?? String(localized: "Mitglied")
    }

    private func isCurrentUser(_ userID: UUID) -> Bool {
        people.isCurrentUser(userID) || userID == directory.currentUserID
    }

    private var mentionedNames: String {
        members.filter { mentioned.contains($0.userID) }.map { name(of: $0.userID) }.joined(separator: ", ")
    }

    private func toggleMention(_ userID: UUID) {
        if mentioned.contains(userID) {
            mentioned.remove(userID)
        } else {
            mentioned.insert(userID)
        }
        UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.7)
    }

    private func loadShares() {
        guard !loadedShares else { return }
        loadedShares = true
        for share in existingShares {
            shareCents[share.userID, default: 0] += FinanceGroupLedger.cents(share.amount)
        }
    }

    // Alles, was nicht aus der Kasse kommt, auf alle Mitglieder -- auf den Cent genau. Ersetzt,
    // was vorher eingetragen war; wer die Aufteilung dann noch anpasst, tut es je Zeile.
    private func splitEqually() {
        let parts = FinanceGroupLedger.equalSplit(FinanceGroupLedger.amount(cents: shareableCents), count: members.count)
        shareCents = [:]
        for (member, part) in zip(members, parts) {
            shareCents[member.userID] = FinanceGroupLedger.cents(part)
        }
        UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.7)
    }

    // MARK: - Belege

    private func handleSourceSelection(_ option: ReceiptSourceOption) {
        switch option {
        case .scanner: showingScanner = true
        case .photos: showingPhotoPicker = true
        case .files: showingFileImporter = true
        }
    }

    private func handleFileSelection(_ result: Result<[URL], Error>) {
        guard case .success(let urls) = result, let url = urls.first else { return }
        guard url.startAccessingSecurityScopedResource() else { return }
        defer { url.stopAccessingSecurityScopedResource() }

        guard let data = try? Data(contentsOf: url) else { return }
        let typeIdentifier = UTType(filenameExtension: url.pathExtension)?.identifier ?? UTType.data.identifier
        appendAttachment(data: data, typeIdentifier: typeIdentifier, fileName: url.lastPathComponent)
    }

    private func appendPickedPhoto(_ item: PhotosPickerItem) async {
        guard let data = try? await PhotoImport.data(from: item) else { return }
        appendAttachment(data: data, typeIdentifier: UTType.jpeg.identifier, fileName: "Bon.jpg")
    }

    private func appendAttachment(data: Data, typeIdentifier: String, fileName: String) {
        let prepared = ReceiptImportService.prepare(data: data, typeIdentifier: typeIdentifier, fileName: fileName)
        pendingAttachments.append(
            PendingReceiptAttachment(data: prepared.data, fileName: prepared.fileName, typeIdentifier: prepared.typeIdentifier)
        )
        UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.7)
        readAttachedReceipt(data: prepared.data, typeIdentifier: prepared.typeIdentifier, fileName: prepared.fileName)
    }

    // Wer einen Bon anhaengt, hat die Angaben darauf schon -- wie in den eigenen Finanzen wird
    // vorbelegt, was der Nutzer noch nicht selbst eingetragen hat.
    private func readAttachedReceipt(data: Data, typeIdentifier: String, fileName: String) {
        guard !isReadingReceipt else { return }
        let amountPristine = cents == initialCents
        let titlePristine = title == initialTitle
        let categoryPristine = !hasUserPickedCategory
        guard amountPristine || titlePristine || categoryPristine else { return }

        isReadingReceipt = true
        let categoryNames = groupCategories.map(\.name)
        let knownMerchants = ReceiptMerchantBuilder.build(rules: merchantRules)

        Task {
            let draft = await ReceiptImportService.makeDraft(
                data: data,
                typeIdentifier: typeIdentifier,
                fileName: fileName,
                categoryNames: categoryNames,
                knownMerchants: knownMerchants
            )
            isReadingReceipt = false
            var changed = false
            if amountPristine, let amount = draft.suggestion.amount, amount > 0 {
                cents = Int((abs(amount) * 100).rounded())
                changed = true
            }
            if titlePristine, let suggested = draft.suggestion.title, !suggested.isEmpty {
                title = suggested
                changed = true
            }
            if categoryPristine, let name = draft.suggestion.categoryName, categoryNames.contains(name) {
                category = name
                changed = true
            }
            if changed {
                UIImpactFeedbackGenerator(style: .heavy).impactOccurred(intensity: 0.8)
            }
        }
    }

    private var receiptDocuments: [ReceiptDocument] {
        existingAttachments.compactMap { attachment in
            guard let data = attachment.data else { return nil }
            return ReceiptDocument(id: attachment.id, fileName: attachment.fileName, typeIdentifier: attachment.typeIdentifier, data: data)
        } + pendingAttachments.map {
            ReceiptDocument(id: $0.id, fileName: $0.fileName, typeIdentifier: $0.typeIdentifier, data: $0.data)
        }
    }

    private func deleteExistingAttachments(_ offsets: IndexSet) {
        let attachments = existingAttachments
        for index in offsets where attachments.indices.contains(index) {
            modelContext.delete(attachments[index])
        }
    }

    // MARK: - Speichern

    private func save() {
        let target: FinanceGroupTransaction
        if let transaction {
            target = transaction
        } else {
            target = FinanceGroupTransaction(
                groupID: group.id,
                kind: isIncome ? .income : .expense,
                title: "",
                amount: 0,
                potAmount: 0,
                date: date,
                createdBy: directory.currentUserID ?? AccountScope.lastUserID
            )
            modelContext.insert(target)
        }
        target.kind = isIncome ? .income : .expense
        target.title = title.trimmingCharacters(in: .whitespaces)
        target.amount = FinanceGroupLedger.amount(cents: cents)
        target.potAmount = isIncome ? target.amount : FinanceGroupLedger.amount(cents: potCents)
        target.date = date
        target.category = category
        target.notes = notes
        target.mentionedUserIDs = Array(mentioned)

        // Ein Anteil je Mitglied: geaendert, angelegt oder -- bei null -- entfernt.
        var byUser = Dictionary(grouping: existingShares, by: \.userID)
        for (userID, value) in shareCents {
            let amount = FinanceGroupLedger.amount(cents: value)
            let current = byUser.removeValue(forKey: userID) ?? []
            if let first = current.first {
                if value > 0 {
                    first.amount = amount
                } else {
                    modelContext.delete(first)
                }
                for duplicate in current.dropFirst() { modelContext.delete(duplicate) }
            } else if value > 0 {
                modelContext.insert(FinanceGroupShare(
                    transactionID: target.id,
                    groupID: group.id,
                    userID: userID,
                    amount: amount,
                    createdBy: directory.currentUserID ?? AccountScope.lastUserID
                ))
            }
        }
        for leftover in byUser.values.flatMap({ $0 }) {
            modelContext.delete(leftover)
        }

        for pending in pendingAttachments {
            modelContext.insert(FinanceGroupAttachment(
                transactionID: target.id,
                groupID: group.id,
                fileName: pending.fileName,
                typeIdentifier: pending.typeIdentifier,
                data: pending.data,
                createdBy: directory.currentUserID ?? AccountScope.lastUserID
            ))
        }
        pendingAttachments = []

        try? modelContext.save()
        UIImpactFeedbackGenerator(style: .heavy).impactOccurred(intensity: 0.8)
        Task { await FinanceGroupSyncEngine.shared.pushLocalChanges(in: modelContext) }
        dismiss()
    }
}

// Der Anteil eines Mitglieds (oder der Kasse): Betrag und Prozentsatz stehen beide da, der
// gerade eingegebene gross, der andere klein darunter. Der Pfeilknopf davor schaltet um, sonst
// nichts -- die Vorschlaege (gleicher Anteil, Haelfte, alles) liegen ueber der Tastatur, in
// beiden Betriebsarten. Prozent heisst immer: vom ganzen Betrag, und mehr als 100 laesst das
// Feld gar nicht erst zu.
private struct FinanceGroupShareRow: View {
    enum Leading {
        case pot
        case member(UUID)
    }

    @Environment(\.appTheme) private var theme: AppTheme
    let leading: Leading
    let name: String
    @Binding var cents: Int
    let totalCents: Int
    let remainderCents: Int
    // Was nach den anderen noch uebrig ist -- der Vorschlag "Rest" fuer diese Zeile.
    var restCents: Int? = nil
    let suggestions: [FinanceGroupSplit.Suggestion]
    var isMentioned = false
    var onToggleMention: (() -> Void)? = nil

    @State private var percentMode = false
    @State private var percentText = ""
    @State private var wantsFocus = false

    private let people = ShoppingMemberDirectory.shared

    private var percent: Double { FinanceGroupSplit.percent(cents: cents, ofCents: totalCents) }

    var body: some View {
        HStack(spacing: 10) {
            switch leading {
            case .pot:
                Image(systemName: "tray.full")
                    .foregroundStyle(theme.primaryAccent)
                    .frame(width: 32, height: 32)
            case .member(let userID):
                let avatar = ShoppingParticipantAvatar(
                    displayName: name,
                    identityKey: userID.uuidString,
                    colorSlot: people.colorSlot(for: userID),
                    photoData: people.photo(for: userID),
                    diameter: 32
                )
                .overlay {
                    if isMentioned {
                        Circle().strokeBorder(theme.primaryAccent, lineWidth: 2.5)
                    }
                }
                .overlay(alignment: .bottomTrailing) {
                    if isMentioned {
                        Image(systemName: "at")
                            .font(.system(size: 9, weight: .heavy))
                            .foregroundStyle(.white)
                            .padding(3)
                            .background(theme.primaryAccent, in: Circle())
                            .offset(x: 3, y: 3)
                    }
                }
                if let onToggleMention {
                    Button(action: onToggleMention) { avatar }
                        .buttonStyle(.plain)
                        .accessibilityLabel(isMentioned ? "Markierung entfernen" : "Markieren")
                } else {
                    avatar
                }
            }
            Text(name)
                .lineLimit(1)
            Spacer()

            Button {
                toggleMode()
            } label: {
                Image(systemName: "arrow.up.arrow.down")
                    .font(.caption.weight(.semibold))
                    .frame(width: 28, height: 28)
                    .background(theme.primaryAccent.opacity(0.12), in: Circle())
                    .foregroundStyle(theme.primaryAccent)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(percentMode ? "Betrag eingeben" : "Prozent eingeben")

            // Feste Breite, damit der Knopf davor beim Umschalten nicht wandert.
            VStack(alignment: .trailing, spacing: 2) {
                if percentMode {
                    HStack(spacing: 4) {
                        PercentInput(
                            text: $percentText,
                            autoFocus: wantsFocus,
                            suggestions: suggestionChips,
                            accent: theme.primaryAccent,
                            onSelectSuggestion: { chip in
                                guard let index = Int(chip.id), rowSuggestions.indices.contains(index) else { return }
                                apply(rowSuggestions[index])
                            }
                        )
                        .onChange(of: percentText) { _, newValue in
                            guard let value = FinanceGroupSplit.parsePercent(newValue) else { return }
                            let wanted = FinanceGroupSplit.cents(percent: value, ofCents: totalCents)
                            if wanted != cents { cents = wanted }
                        }
                        Text(verbatim: "%")
                            .font(.system(size: 20, weight: .bold, design: .rounded))
                            .foregroundStyle(.secondary)
                    }
                } else {
                    CentInput(
                        cents: $cents,
                        autoFocus: wantsFocus,
                        suggestions: suggestionChips,
                        accent: theme.primaryAccent,
                        onSelectSuggestion: { chip in
                            guard let index = Int(chip.id), rowSuggestions.indices.contains(index) else { return }
                            apply(rowSuggestions[index])
                        }
                    )
                }
                Group {
                    if percentMode {
                        Text(FinanceGroupLedger.amount(cents: cents), format: .currency(code: "EUR"))
                    } else {
                        Text(verbatim: "\(FinanceGroupSplit.percentString(percent)) %")
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()
            }
            .frame(width: 120, alignment: .trailing)
        }
        .onAppear { syncPercentText() }
        .onChange(of: cents) { _, _ in syncPercentText() }
        .onChange(of: totalCents) { _, _ in syncPercentText() }
    }

    // Dazu "Rest", wenn er etwas Neues bringt -- dieselbe Regel wie beim Uebernehmen.
    private var rowSuggestions: [FinanceGroupSplit.Suggestion] {
        guard let restCents else { return suggestions }
        let taken = Set(suggestions.map { FinanceGroupSplit.cents(for: $0, totalCents: totalCents, remainderCents: remainderCents) })
        guard restCents > 0, !taken.contains(restCents) else { return suggestions }
        return suggestions + [.rest(cents: restCents)]
    }

    // Die Vorschlaege als Chips, in der Waehrung des Feldes: im Prozentfeld Prozent, im
    // Betragsfeld Euro -- der andere Wert klein darunter. Der gleiche Anteil und der Rest tragen
    // ihren Namen, die festen Saetze stehen nackt. Die Kennung ist die Stelle in der Liste,
    // damit der Chip seinen Vorschlag wiederfindet.
    private var suggestionChips: [InputSuggestion] {
        rowSuggestions.enumerated().map { index, suggestion in
            let amountCents = FinanceGroupSplit.cents(for: suggestion, totalCents: totalCents, remainderCents: remainderCents)
            let percentLabel = FinanceGroupSplit.label(for: suggestion, totalCents: totalCents, remainderCents: remainderCents)
            let amountLabel = FinanceGroupLedger.amount(cents: amountCents).formatted(.currency(code: "EUR"))
            let primary = percentMode ? percentLabel : amountLabel
            let secondary = percentMode ? amountLabel : "\(FinanceGroupSplit.percentString(FinanceGroupSplit.percent(cents: amountCents, ofCents: totalCents))) %"
            switch suggestion {
            case .equalShare:
                return InputSuggestion(id: String(index), title: String(localized: "Gleicher Anteil"), detail: primary)
            case .rest:
                return InputSuggestion(id: String(index), title: String(localized: "Rest"), detail: primary)
            case .percent:
                return InputSuggestion(id: String(index), title: primary, detail: percentMode ? nil : secondary)
            }
        }
    }

    // Beim Umschalten bleibt die Tastatur offen, nur das Feld wechselt. Der Fokuswunsch gilt
    // fuer den Moment des Wechsels -- ein Feld, das beim Zurueckscrollen von selbst die Tastatur
    // oeffnet, waere eine Falle.
    private func toggleMode() {
        percentMode.toggle()
        wantsFocus = true
        Task {
            try? await Task.sleep(for: .milliseconds(600))
            wantsFocus = false
        }
    }

    // Nur nachziehen, wenn das Feld nicht ohnehin schon diesen Betrag meint -- sonst rundet ein
    // getippter Betrag ueber den Prozentsatz auf sich selbst zurueck und wird dabei kleiner.
    private func syncPercentText() {
        let fromText = FinanceGroupSplit.parsePercent(percentText).map { FinanceGroupSplit.cents(percent: $0, ofCents: totalCents) }
        guard fromText != cents else { return }
        percentText = cents > 0 ? FinanceGroupSplit.percentString(percent) : ""
    }

    private func apply(_ suggestion: FinanceGroupSplit.Suggestion) {
        cents = FinanceGroupSplit.cents(for: suggestion, totalCents: totalCents, remainderCents: remainderCents)
        percentText = FinanceGroupSplit.percentString(percent)
        UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.6)
    }
}

// Ein Betragsfeld in Cent mit Zifferntastatur und derselben Chip-Leiste wie das Prozentfeld --
// `CentAmountInput` haengt an der SwiftUI-Tastaturleiste, und die zeichnet Chips zerhackt.
// Getippt werden Ziffern, die von rechts hereinschieben; angezeigt wird der Betrag formatiert.
struct CentInput: UIViewRepresentable {
    @Binding var cents: Int
    var fontSize: CGFloat = 20
    var autoFocus = false
    var suggestions: [InputSuggestion] = []
    var accent: Color = .accentColor
    var onSelectSuggestion: (InputSuggestion) -> Void = { _ in }

    static func formatted(_ cents: Int) -> String {
        FinanceGroupLedger.amount(cents: cents).formatted(.currency(code: "EUR"))
    }

    func makeUIView(context: Context) -> UITextField {
        let textField = UITextField()
        textField.borderStyle = .none
        textField.keyboardType = .numberPad
        textField.textAlignment = .right
        textField.font = UIFont.systemFont(ofSize: fontSize, weight: .bold).rounded
        textField.adjustsFontForContentSizeCategory = false
        textField.delegate = context.coordinator
        textField.text = Self.formatted(cents)
        textField.addTarget(context.coordinator, action: #selector(Coordinator.textDidChange(_:)), for: .editingChanged)
        textField.setContentHuggingPriority(.defaultHigh, for: .vertical)
        textField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        if autoFocus {
            DispatchQueue.main.async { textField.becomeFirstResponder() }
        }
        return textField
    }

    func updateUIView(_ uiView: UITextField, context: Context) {
        context.coordinator.parent = self
        let shown = Self.formatted(cents)
        if uiView.text != shown {
            uiView.text = shown
        }
        context.coordinator.accessory.apply(
            suggestions: suggestions,
            accent: accent,
            background: nil,
            to: uiView,
            onSelect: onSelectSuggestion,
            onDone: { [weak uiView] in uiView?.resignFirstResponder() }
        )
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    final class Coordinator: NSObject, UITextFieldDelegate {
        var parent: CentInput
        let accessory = SuggestionAccessoryController()

        init(parent: CentInput) {
            self.parent = parent
        }

        // Der Cursor steht immer am Ende: Ziffern kommen von rechts herein, ein Loeschen nimmt
        // die letzte weg -- wie bei einer Kasse.
        func textFieldDidBeginEditing(_ textField: UITextField) {
            DispatchQueue.main.async {
                let end = textField.endOfDocument
                textField.selectedTextRange = textField.textRange(from: end, to: end)
            }
        }

        func textField(_ textField: UITextField, shouldChangeCharactersIn range: NSRange, replacementString string: String) -> Bool {
            let digits = string.filter(\.isNumber)
            var value = parent.cents
            if string.isEmpty {
                value /= 10
            } else if !digits.isEmpty {
                for digit in digits {
                    guard value < 100_000_000, let number = digit.wholeNumberValue else { break }
                    value = value * 10 + number
                }
            }
            if value != parent.cents {
                parent.cents = value
            }
            textField.text = CentInput.formatted(value)
            let end = textField.endOfDocument
            textField.selectedTextRange = textField.textRange(from: end, to: end)
            return false
        }

        @objc func textDidChange(_ textField: UITextField) {}
    }
}

// Ein Prozentfeld mit Zifferntastatur. Die Vorschlaege stehen als Chips ueber der Tastatur --
// dieselbe Leiste wie in der Einkaufsliste (`SuggestionAccessoryController`), mit "Fertig" am
// rechten Rand, denn die Zifferntastatur hat keine Eingabetaste. Mehr als 100 nimmt das Feld
// nicht an, und ausser Ziffern und einem Trenner auch nichts.
struct PercentInput: UIViewRepresentable {
    @Binding var text: String
    var fontSize: CGFloat = 20
    var autoFocus = false
    var suggestions: [InputSuggestion] = []
    var accent: Color = .accentColor
    var onSelectSuggestion: (InputSuggestion) -> Void = { _ in }

    func makeUIView(context: Context) -> UITextField {
        let textField = UITextField()
        textField.placeholder = "0"
        textField.borderStyle = .none
        textField.keyboardType = .decimalPad
        textField.textAlignment = .right
        textField.font = UIFont.systemFont(ofSize: fontSize, weight: .bold).rounded
        textField.adjustsFontForContentSizeCategory = false
        textField.delegate = context.coordinator
        textField.addTarget(context.coordinator, action: #selector(Coordinator.textDidChange(_:)), for: .editingChanged)
        textField.setContentHuggingPriority(.defaultHigh, for: .vertical)
        textField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        if autoFocus {
            DispatchQueue.main.async { textField.becomeFirstResponder() }
        }
        return textField
    }

    func updateUIView(_ uiView: UITextField, context: Context) {
        context.coordinator.parent = self
        if uiView.text != text {
            uiView.text = text
        }
        context.coordinator.accessory.apply(
            suggestions: suggestions,
            accent: accent,
            background: nil,
            to: uiView,
            onSelect: onSelectSuggestion,
            onDone: { [weak uiView] in uiView?.resignFirstResponder() }
        )
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    static func sanitized(_ raw: String) -> String {
        var result = ""
        var hasSeparator = false
        for character in raw {
            if character.isNumber {
                result.append(character)
            } else if (character == "," || character == "."), !hasSeparator {
                hasSeparator = true
                result.append(character)
            }
        }
        if let value = FinanceGroupSplit.parsePercent(result), value >= 100 {
            return "100"
        }
        return result
    }

    final class Coordinator: NSObject, UITextFieldDelegate {
        var parent: PercentInput
        let accessory = SuggestionAccessoryController()

        init(parent: PercentInput) {
            self.parent = parent
        }

        @objc func textDidChange(_ textField: UITextField) {
            let cleaned = PercentInput.sanitized(textField.text ?? "")
            if cleaned != textField.text {
                textField.text = cleaned
            }
            if parent.text != cleaned {
                parent.text = cleaned
            }
        }
    }
}

private extension UIFont {
    var rounded: UIFont {
        guard let descriptor = fontDescriptor.withDesign(.rounded) else { return self }
        return UIFont(descriptor: descriptor, size: pointSize)
    }
}

// Ein Mitglied uebernimmt etwas von einer offenen Ausgabe -- vorbelegt mit allem, was offen ist.
// Darueber die Prozentvorschlaege: gleicher Anteil aller, die Haelfte, alles, oder ein eigener
// Wert. Der Prozentsatz bezieht sich auf die ganze Ausgabe ohne den Teil aus der Kasse; was
// darueber hinaus schon andere tragen, deckelt der offene Rest.
struct FinanceGroupClaimSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(\.appTheme) private var theme: AppTheme
    @Query private var ownShares: [FinanceGroupShare]

    let group: FinanceGroup
    let transaction: FinanceGroupTransaction
    let openAmount: Double

    @State private var cents: Int
    @State private var percentText: String

    private let directory = FinanceGroupDirectory.shared

    init(group: FinanceGroup, transaction: FinanceGroupTransaction, openAmount: Double) {
        self.group = group
        self.transaction = transaction
        self.openAmount = openAmount
        let openCents = FinanceGroupLedger.cents(openAmount)
        _cents = State(initialValue: openCents)
        _percentText = State(initialValue: FinanceGroupSplit.percentString(FinanceGroupSplit.percent(cents: openCents, ofCents: FinanceGroupLedger.cents(transaction.amount))))
        let transactionID = transaction.id
        let userID = FinanceGroupDirectory.shared.currentUserID ?? AccountScope.lastUserID ?? UUID()
        _ownShares = Query(filter: #Predicate<FinanceGroupShare> { $0.transactionID == transactionID && $0.userID == userID })
    }

    private var maximumCents: Int { FinanceGroupLedger.cents(openAmount) }

    private var totalCents: Int { FinanceGroupLedger.cents(transaction.amount) }

    private var remainderCents: Int {
        max(0, totalCents - FinanceGroupLedger.cents(transaction.potAmount))
    }

    private var suggestions: [FinanceGroupSplit.Suggestion] {
        FinanceGroupSplit.claimSuggestions(
            memberCount: directory.members(of: group.id).count,
            openCents: maximumCents,
            totalCents: totalCents,
            remainderCents: remainderCents
        )
    }

    private var isCapped: Bool { cents == maximumCents && maximumCents < remainderCents }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                CentAmountInput(cents: $cents, autoFocus: false)
                    .padding(.vertical, 24)
                    .padding(.horizontal)
                    .frame(maxWidth: .infinity)
                    .background(Color(uiColor: .systemGroupedBackground))
                    .onChange(of: cents) { _, newValue in
                        // Nur nachziehen, wenn das Feld nicht ohnehin schon diesen Betrag meint --
                        // sonst rundet ein getippter Betrag ueber den Prozentsatz auf sich selbst
                        // zurueck und wird dabei kleiner.
                        let fromText = FinanceGroupSplit.parsePercent(percentText).map { FinanceGroupSplit.cents(percent: $0, ofCents: totalCents) }
                        if fromText != newValue {
                            percentText = FinanceGroupSplit.percentString(FinanceGroupSplit.percent(cents: newValue, ofCents: totalCents))
                        }
                    }

                Form {
                    Section {
                        HStack(spacing: 8) {
                            ForEach(Array(suggestions.enumerated()), id: \.offset) { _, suggestion in
                                Button {
                                    apply(exactCents: FinanceGroupSplit.cents(for: suggestion, totalCents: totalCents, remainderCents: remainderCents))
                                } label: {
                                    Text(verbatim: FinanceGroupSplit.label(for: suggestion, totalCents: totalCents, remainderCents: remainderCents))
                                        .font(.subheadline.weight(.semibold))
                                        .frame(maxWidth: .infinity, minHeight: 36)
                                }
                                .buttonStyle(.bordered)
                                .tint(theme.primaryAccent)
                            }
                        }
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                    } header: {
                        Text("Dein Anteil")
                    }
                    .listSectionSpacing(8)

                    Section {
                        HStack {
                            Label("Prozent", systemImage: "percent")
                            Spacer()
                            HStack(spacing: 4) {
                                PercentInput(
                                    text: $percentText,
                                    suggestions: suggestions.enumerated().map { index, suggestion in
                                        InputSuggestion(id: String(index), title: FinanceGroupSplit.label(for: suggestion, totalCents: totalCents, remainderCents: remainderCents))
                                    },
                                    accent: theme.primaryAccent,
                                    onSelectSuggestion: { chip in
                                        guard let index = Int(chip.id), suggestions.indices.contains(index) else { return }
                                        apply(exactCents: FinanceGroupSplit.cents(for: suggestions[index], totalCents: totalCents, remainderCents: remainderCents))
                                    }
                                )
                                Text(verbatim: "%")
                                    .font(.system(size: 20, weight: .bold, design: .rounded))
                                    .foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: 120)
                                .onChange(of: percentText) { _, newValue in
                                    guard newValue != FinanceGroupSplit.percentString(FinanceGroupSplit.percent(cents: cents, ofCents: totalCents)),
                                          let percent = FinanceGroupSplit.parsePercent(newValue)
                                    else { return }
                                    let wanted = FinanceGroupSplit.cents(percent: percent, ofCents: totalCents)
                                    let capped = min(maximumCents, wanted)
                                    if capped != cents { cents = capped }
                                }
                        }
                    } footer: {
                        if isCapped {
                            Text("Mehr als den offenen Rest kannst du nicht übernehmen.")
                        } else {
                            Text("Prozent der ganzen Ausgabe (\(FinanceGroupLedger.amount(cents: totalCents).formatted(.currency(code: "EUR")))).")
                        }
                    }

                    Section {
                        LabeledContent("Ausgabe", value: transaction.title)
                        LabeledContent("Offen", value: openAmount.formatted(.currency(code: "EUR")))
                    } footer: {
                        Text("Dein Anteil wird in deinem Konto als Ausgabe gebucht.")
                    }
                }
            }
            .navigationTitle("Übernehmen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Abbrechen") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Übernehmen", action: save)
                        .disabled(cents <= 0 || cents > maximumCents)
                }
            }
        }
    }

    private func apply(exactCents: Int) {
        cents = min(maximumCents, exactCents)
        percentText = FinanceGroupSplit.percentString(FinanceGroupSplit.percent(cents: cents, ofCents: totalCents))
        UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.7)
    }

    private func save() {
        guard let userID = directory.currentUserID ?? AccountScope.lastUserID else { return }
        let amount = FinanceGroupLedger.amount(cents: cents)
        if let existing = ownShares.first {
            existing.amount = FinanceGroupLedger.amount(cents: FinanceGroupLedger.cents(existing.amount) + cents)
        } else {
            modelContext.insert(FinanceGroupShare(
                transactionID: transaction.id,
                groupID: group.id,
                userID: userID,
                amount: amount,
                createdBy: userID
            ))
        }
        try? modelContext.save()
        UIImpactFeedbackGenerator(style: .heavy).impactOccurred(intensity: 0.8)
        Task { await FinanceGroupSyncEngine.shared.pushLocalChanges(in: modelContext) }
        dismiss()
    }
}

// Eine Kategorie der Gruppe: Symbol und Name, fuer alle Mitglieder dieselbe. Beim Umbenennen
// ziehen die Buchungen der Gruppe und die eigene Zuordnung mit -- die Zuordnungen der anderen
// erreicht das nicht, die legen sich beim naechsten Abgleich neu an.
struct FinanceGroupCategoryEditor: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Query private var categories: [FinanceGroupCategory]
    @Query private var transactions: [FinanceGroupTransaction]
    @Query private var rules: [FinanceGroupCategoryRule]

    let group: FinanceGroup
    let category: FinanceGroupCategory?
    let onSaved: (String) -> Void

    @State private var name: String
    @State private var emoji: String

    init(group: FinanceGroup, category: FinanceGroupCategory?, onSaved: @escaping (String) -> Void) {
        self.group = group
        self.category = category
        self.onSaved = onSaved
        _name = State(initialValue: category?.name ?? "")
        _emoji = State(initialValue: category?.emoji ?? "💰")
        let groupID = group.id
        _categories = Query(filter: #Predicate<FinanceGroupCategory> { $0.groupID == groupID })
        _transactions = Query(filter: #Predicate<FinanceGroupTransaction> { $0.groupID == groupID })
        _rules = Query(filter: #Predicate<FinanceGroupCategoryRule> { $0.groupID == groupID })
    }

    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var isDuplicate: Bool {
        categories.contains { $0.id != category?.id && $0.name.localizedCaseInsensitiveCompare(trimmedName) == .orderedSame }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 12) {
                        EmojiKeyboardButton(emoji: $emoji)
                        TextField("Name", text: $name)
                    }
                    .padding(.vertical, 4)
                } header: {
                    Text("Kategorie")
                } footer: {
                    if isDuplicate {
                        Text("Diese Kategorie gibt es in der Gruppe schon.")
                    } else {
                        Text("Alle Mitglieder sehen diese Kategorie. Wie sie in deinen eigenen Finanzen heißt, legst du unter „Gruppe verwalten“ fest.")
                    }
                }

                if let category {
                    Section {
                        DestructiveRowButton(title: "Kategorie löschen", systemImage: "trash") {
                            delete(category)
                        }
                    }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(category == nil ? "Kategorie erstellen" : "Kategorie bearbeiten")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Abbrechen") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(category == nil ? "Hinzufügen" : "Speichern", action: save)
                        .disabled(trimmedName.isEmpty || emoji.isEmpty || isDuplicate)
                }
            }
        }
    }

    private func save() {
        if let category {
            let oldName = category.name
            if oldName != trimmedName {
                for transaction in transactions where transaction.category == oldName {
                    transaction.category = trimmedName
                }
                for rule in rules where rule.groupCategory == oldName {
                    rule.groupCategory = trimmedName
                }
            }
            category.name = trimmedName
            category.emoji = emoji
        } else {
            let nextSortOrder = (categories.map(\.sortOrder).max() ?? -1) + 1
            modelContext.insert(FinanceGroupCategory(groupID: group.id, name: trimmedName, emoji: emoji, sortOrder: nextSortOrder))
        }
        try? modelContext.save()
        Task { await FinanceGroupSyncEngine.shared.pushLocalChanges(in: modelContext) }
        onSaved(trimmedName)
        dismiss()
    }

    // Die Buchungen behalten den Namen als Text -- er steht dann ohne Kachel da, wie eine
    // Kategorie, die es nie gab.
    private func delete(_ category: FinanceGroupCategory) {
        modelContext.delete(category)
        try? modelContext.save()
        Task { await FinanceGroupSyncEngine.shared.pushLocalChanges(in: modelContext) }
        dismiss()
    }
}
