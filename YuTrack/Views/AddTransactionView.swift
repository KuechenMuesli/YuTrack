import SwiftUI
import SwiftData
import PhotosUI
import UIKit
import UniformTypeIdentifiers

struct AddTransactionView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \TransactionCategory.sortOrder) private var categories: [TransactionCategory]
    @Query(sort: \FinanceSavingsPot.sortOrder) private var savingsPots: [FinanceSavingsPot]
    @Query private var potTransfers: [FinanceSavingsPotTransfer]
    @Query(sort: \FinanceInvestment.sortOrder) private var investments: [FinanceInvestment]
    @Query private var investmentEntries: [FinanceInvestmentEntry]
    @Query private var transactions: [Transaction]
    @Query private var recurringTransactions: [RecurringTransaction]
    @Environment(\.appTheme) private var theme: AppTheme
    @Query private var merchantRules: [ReceiptMerchantRule]
    
    @State private var cents: Int
    @State private var title: String
    @State private var date: Date
    @State private var selectedCategory: TransactionCategory?
    @State private var selectedSavingsPotID: UUID?
    @State private var selectedInvestmentID: UUID?
    @State private var investmentMode: FinanceInvestmentTransferMode = .deposit
    @State private var isInvestmentBooking = false
    @State private var investmentPlanPreset: FinancePlanRecurrencePreset = .monthly
    @State private var includePlanInFixedCosts = true
    @State private var showingNewInvestmentSheet = false
    @State private var transactionType: TransactionType
    @State private var isRecurring: Bool
    @State private var recurrencePreset: RecurrencePreset = .monthly
    @State private var customRecurrenceValue = 1
    @State private var customRecurrenceUnit: RecurringTransactionIntervalUnit = .month
    @State private var reminderLeadTimes: [RecurringTransactionReminderLeadTime] = []
    @State private var titleHistory: [FinanceTitleSuggestion] = []
    @State private var notes: String
    @State private var tags: [String]
    @State private var tagInput = ""
    @State private var tagDistances: [String: Double] = [:]
    @State private var pendingAttachments: [PendingReceiptAttachment]
    @State private var showingScanner = false
    @State private var showingFileImporter = false
    @State private var showingPhotoPicker = false
    @State private var selectedPhoto: PhotosPickerItem?
    @State private var openedReceipt: ReceiptDocument?
    @State private var hasUserPickedCategory = false
    @State private var isReadingReceipt = false
    @State private var isTitleFocused = false

    private let transaction: Transaction?
    private let receiptMerchant: String?
    private let receiptCategoryName: String?
    private let prefilledCategoryName: String?
    private let groupSwitch: TransactionGroupSwitch?
    private let initialTitle: String
    private let initialCents: Int

    init(
        transaction: Transaction? = nil,
        receipt: ReceiptDraft? = nil,
        prefill: TransactionPrefill? = nil,
        draft: TransactionDraft? = nil,
        groupSwitch: TransactionGroupSwitch? = nil
    ) {
        self.transaction = transaction
        self.receiptMerchant = receipt?.suggestion.merchant
        self.receiptCategoryName = receipt?.suggestion.categoryName
        self.prefilledCategoryName = draft?.categoryName ?? prefill?.categoryName
        self.groupSwitch = transaction == nil ? groupSwitch : nil

        let initialAmount = receipt?.suggestion.amount ?? transaction?.amount ?? 0
        let cents = draft?.cents ?? Int((abs(initialAmount) * 100).rounded())
        let title = draft?.title ?? receipt?.suggestion.title ?? transaction?.title ?? prefill?.title ?? ""
        self.initialCents = cents
        self.initialTitle = title
        _cents = State(initialValue: cents)
        _title = State(initialValue: title)
        _date = State(initialValue: draft?.date ?? transaction?.date ?? Date())
        _transactionType = State(initialValue: draft?.type ?? ((transaction?.amount ?? -1) >= 0 ? .income : .expense))
        _isRecurring = State(initialValue: false)
        _notes = State(initialValue: draft?.notes ?? transaction?.notes ?? "")
        _tags = State(initialValue: transaction?.tags ?? [])
        _selectedSavingsPotID = State(initialValue: draft?.savingsPotID ?? transaction?.savingsPotID ?? prefill?.savingsPotID)
        _pendingAttachments = State(
            initialValue: draft?.attachments ?? receipt.map {
                [PendingReceiptAttachment(data: $0.data, fileName: $0.fileName, typeIdentifier: $0.typeIdentifier)]
            } ?? []
        )
    }

    private var currentDraft: TransactionDraft {
        TransactionDraft(
            type: transactionType,
            cents: cents,
            title: title,
            date: date,
            notes: notes,
            categoryName: selectedCategory?.name,
            savingsPotID: selectedSavingsPotID,
            attachments: pendingAttachments
        )
    }

    private var existingAttachments: [TransactionAttachment] {
        (transaction?.attachments ?? []).sorted { $0.createdAt < $1.createdAt }
    }
    
    private var amount: Double {
        let val = Double(cents) / 100.0
        return transactionType == .income ? val : -val
    }
    
    private var navigationTitle: String {
        transaction == nil ? String(localized: "Neue Buchung") : String(localized: "Buchung bearbeiten")
    }
    
    private var accent: Color {
        theme.primaryAccent
    }

    // Was beim Sichern wirklich drankommt: ein angefangener, aber nicht bestaetigter Tag zaehlt
    // mit -- sonst tippt man ihn und er ist beim Speichern weg.
    private var pendingTags: [String] {
        FinanceTagList.adding(tagInput, to: tags)
    }

    // Alle schon vergebenen Tags mit ihrer Haeufigkeit, ohne die bereits gewaehlten.
    private var tagSuggestions: [String] {
        var counts: [String: (tag: String, count: Int)] = [:]
        for transaction in transactions {
            for tag in transaction.tags {
                let key = FinanceTagList.comparisonKey(tag)
                counts[key, default: (tag, 0)].count += 1
            }
        }

        let candidates = counts.values
            .filter { entry in !tags.contains { FinanceTagList.matches($0, entry.tag) } }
            .map { entry in
                FinanceTagSuggestionRanker.Candidate(
                    tag: entry.tag,
                    usageCount: entry.count,
                    distance: tagDistances[FinanceTagList.comparisonKey(entry.tag)]
                )
            }

        return FinanceTagSuggestionRanker.ranked(candidates, query: tagInput, limit: 8)
    }

    // Der Abstand wird im Hintergrund gerechnet und nicht bei jedem Tastendruck: das Modell
    // braucht ein paar Millisekunden je Tag, und der Titel aendert sich waehrend des Tippens
    // staendig.
    private func refreshTagDistances() async {
        try? await Task.sleep(for: .milliseconds(400))
        guard !Task.isCancelled else { return }

        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmedTitle.count >= 3 else {
            tagDistances = [:]
            return
        }

        let knownTags = Array(Set(transactions.flatMap(\.tags)))
        guard !knownTags.isEmpty else { return }

        let computed = await Task.detached(priority: .utility) {
            FinanceTagSemantics.distances(from: trimmedTitle, to: knownTags)
        }.value

        guard !Task.isCancelled else { return }
        tagDistances = computed
    }

    private var matchedTitleSuggestions: [InputSuggestion] {
        SuggestionMatcher.matches(
            titleHistory.map { suggestion in
                InputSuggestion(
                    id: SuggestionMatcher.normalized(suggestion.title),
                    title: suggestion.title,
                    detail: suggestion.category
                )
            },
            query: title
        )
    }

    private var categoryChoices: [CategoryChoice] {
        sortedCategories.map { CategoryChoice(name: $0.name, emoji: $0.emoji) }
    }

    private var categorySelection: Binding<String?> {
        Binding(
            get: { selectedCategory?.name },
            set: { newValue in
                selectedCategory = newValue.flatMap { name in categories.first { $0.name == name } }
                hasUserPickedCategory = true
            }
        )
    }
    
    private var sortedCategories: [TransactionCategory] {
        let usageCounts = Dictionary(grouping: transactions, by: \.category)
            .mapValues(\.count)
        
        return categories.sorted { lhs, rhs in
            let lhsCount = usageCounts[lhs.name, default: 0]
            let rhsCount = usageCounts[rhs.name, default: 0]
            
            if lhsCount != rhsCount {
                return lhsCount > rhsCount
            }
            
            if lhs.sortOrder != rhs.sortOrder {
                return lhs.sortOrder < rhs.sortOrder
            }
            
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }
    
    private var resolvedInvestmentID: UUID? {
        if let selectedInvestmentID, investments.contains(where: { $0.id == selectedInvestmentID }) {
            return selectedInvestmentID
        }
        return investments.first?.id
    }

    private var canSaveCurrentEntry: Bool {
        if transaction == nil && isInvestmentBooking {
            return cents > 0 && resolvedInvestmentID != nil
        }
        return cents > 0 && !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var personalBookingSelection: Binding<PersonalBookingKind> {
        Binding(
            get: {
                if isInvestmentBooking { return .investment }
                return transactionType == .income ? .income : .expense
            },
            set: { newValue in
                switch newValue {
                case .expense:
                    isInvestmentBooking = false
                    transactionType = .expense
                case .income:
                    isInvestmentBooking = false
                    transactionType = .income
                case .investment:
                    isInvestmentBooking = true
                    if selectedInvestmentID == nil {
                        selectedInvestmentID = investments.first?.id
                    }
                }
            }
        )
    }

    private var amountForegroundColor: Color {
        if transaction == nil && isInvestmentBooking {
            return investmentMode == .deposit ? theme.primaryAccent : theme.incomeColor
        }
        return transactionType == .income ? theme.incomeColor : .primary
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                VStack(spacing: 16) {
                    if transaction == nil {
                        PersonalBookingKindPicker(selection: personalBookingSelection)
                    } else {
                        TransactionTypePicker(selection: $transactionType)
                    }
                    
                    CentAmountInput(
                        cents: $cents,
                        autoFocus: initialCents == 0,
                        onNext: { isTitleFocused = true },
                        keyboardLeading: {
                            if !(transaction == nil && isInvestmentBooking) {
                                ReceiptKeyboardButton(accent: accent, onSelect: handleSourceSelection)
                            }
                        }
                    )
                    .foregroundStyle(amountForegroundColor)
                }
                .padding(.vertical, 32)
                .padding(.horizontal)
                .frame(maxWidth: .infinity)
                .background(Color(uiColor: .systemGroupedBackground))
                
                if transaction == nil && isInvestmentBooking {
                    AddTransactionInvestmentForm(
                        investments: investments,
                        investmentEntries: investmentEntries,
                        selectedInvestmentID: Binding(
                            get: { resolvedInvestmentID },
                            set: { selectedInvestmentID = $0 }
                        ),
                        mode: $investmentMode,
                        title: $title,
                        date: $date,
                        notes: $notes,
                        isRecurring: $isRecurring,
                        preset: $investmentPlanPreset,
                        customValue: $customRecurrenceValue,
                        customUnit: $customRecurrenceUnit,
                        includeInFixedCosts: $includePlanInFixedCosts,
                        onCreateInvestment: { showingNewInvestmentSheet = true }
                    )
                    .scrollDismissesKeyboard(.interactively)
                } else {
                    Form {
                        if let groupSwitch {
                            TransactionGroupPickerRow(groupSwitch: groupSwitch, currentDraft: { currentDraft })
                        }

                        Section {
                            SuggestionTextField(
                                placeholder: "Beschreibung",
                                text: $title,
                                isFocused: $isTitleFocused,
                                suggestions: matchedTitleSuggestions,
                                accent: accent,
                                onSelect: applySuggestion,
                                onSubmit: {}
                            )
                        }

                        Section("Kategorie") {
                            CategoryChipPicker(choices: categoryChoices, selection: categorySelection) { choice in
                                AddTransactionCategoryView(category: choice.flatMap { choice in categories.first { $0.name == choice.name } })
                            }
                            .listRowInsets(EdgeInsets())
                            .listRowBackground(Color.clear)
                        }

                        if !savingsPots.isEmpty {
                            TransactionSavingsPotPickerSection(
                                pots: savingsPots,
                                transactions: transactions,
                                potTransfers: potTransfers,
                                transactionType: transactionType,
                                selection: $selectedSavingsPotID
                            )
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

                            TextField("Notizen", text: $notes, axis: .vertical)
                                .lineLimit(1...4)
                        }

                        FinanceTagEditor(
                            tags: $tags,
                            input: $tagInput,
                            suggestions: tagSuggestions,
                            accent: accent
                        )
                        .task(id: title) { await refreshTagDistances() }

                        if transaction == nil {
                            Section {
                                Toggle("Wiederkehrende Buchung", isOn: $isRecurring.animation())
                                
                                if isRecurring {
                                    RecurrenceEditor(
                                        preset: $recurrencePreset,
                                        customValue: $customRecurrenceValue,
                                        customUnit: $customRecurrenceUnit,
                                        reminderLeadTimes: $reminderLeadTimes
                                    )
                                }
                            }
                        }
                    }
                    .scrollDismissesKeyboard(.interactively)
                }
            }
            .navigationTitle(navigationTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Abbrechen") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Speichern") {
                        saveTransaction()
                    }
                    .disabled(!canSaveCurrentEntry)
                }
            }
            .sheet(isPresented: $showingNewInvestmentSheet) {
                FinanceInvestmentEditorView(investment: nil) { created in
                    selectedInvestmentID = created.id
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
                if selectedCategory == nil {
                    selectedCategory = sortedCategories.first { $0.name == receiptCategoryName }
                        ?? sortedCategories.first { $0.name == transaction?.category }
                        ?? sortedCategories.first { $0.name == prefilledCategoryName }
                        ?? sortedCategories.first
                }
                titleHistory = FinanceSuggestionBuilder.build(transactions: transactions)
            }
            .onChange(of: transactions.count) { _, _ in
                titleHistory = FinanceSuggestionBuilder.build(transactions: transactions)
            }
        }
    }
    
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
        let prepared = ReceiptImportService.prepare(
            data: data,
            typeIdentifier: typeIdentifier,
            fileName: fileName
        )
        pendingAttachments.append(
            PendingReceiptAttachment(
                data: prepared.data,
                fileName: prepared.fileName,
                typeIdentifier: prepared.typeIdentifier
            )
        )
        UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.7)

        readAttachedReceipt(
            data: prepared.data,
            typeIdentifier: prepared.typeIdentifier,
            fileName: prepared.fileName
        )
    }

    // Wer einen Bon anhaengt, hat die Angaben darauf schon -- sie noch einmal abzutippen ist
    // ueberfluessig. Ueberschrieben wird aber nichts, was der Nutzer selbst eingetragen hat.
    private func readAttachedReceipt(data: Data, typeIdentifier: String, fileName: String) {
        guard !isReadingReceipt else { return }
        guard isAmountPristine || isTitlePristine || isCategoryPristine else { return }

        isReadingReceipt = true
        let categoryNames = categories.map(\.name)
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
            fillPristineFields(from: draft.suggestion)
        }
    }

    private func dismissAmountKeyboard() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }

    private var isAmountPristine: Bool { cents == initialCents }
    private var isTitlePristine: Bool { title == initialTitle }
    private var isCategoryPristine: Bool { !hasUserPickedCategory }

    private func fillPristineFields(from suggestion: ReceiptSuggestion) {
        var changed = false

        var amountFilled = false
        if isAmountPristine, let amount = suggestion.amount, amount > 0 {
            cents = Int((abs(amount) * 100).rounded())
            changed = true
            amountFilled = true
        }
        if isTitlePristine, let suggestedTitle = suggestion.title, !suggestedTitle.isEmpty {
            title = suggestedTitle
            changed = true
        }
        if isCategoryPristine,
           let name = suggestion.categoryName,
           let match = categories.first(where: { $0.name == name }) {
            selectedCategory = match
            changed = true
        }

        if changed {
            UIImpactFeedbackGenerator(style: .heavy).impactOccurred(intensity: 0.8)
        }
        if amountFilled {
            dismissAmountKeyboard()
        }
    }

    private var receiptDocuments: [ReceiptDocument] {
        existingAttachments.compactMap(ReceiptDocument.init) + pendingAttachments.map {
            ReceiptDocument(
                id: $0.id,
                fileName: $0.fileName,
                typeIdentifier: $0.typeIdentifier,
                data: $0.data
            )
        }
    }

    private func deleteExistingAttachments(_ offsets: IndexSet) {
        let attachments = existingAttachments
        for index in offsets where attachments.indices.contains(index) {
            FinanceRecurrencePropagator.removeShared(attachments[index], in: modelContext)
            modelContext.delete(attachments[index])
        }
    }

    // Bestaetigt ist eine Zuordnung nur, wenn der Nutzer vom Vorschlag abgewichen ist. Ein
    // unveraendert durchgewinkter Vorschlag ist keine Entscheidung -- so wurde eine geratene
    // Kategorie fruher dauerhaft zur Regel.
    private func rememberMerchant(categoryName: String) {
        guard let receiptMerchant, !receiptMerchant.isEmpty else { return }
        remember(merchant: receiptMerchant, categoryName: categoryName, confirmed: categoryName != receiptCategoryName)
    }

    private func remember(merchant: String, categoryName: String, confirmed: Bool) {
        let key = ReceiptParser.merchantKey(merchant)
        guard !key.isEmpty else { return }

        if let existing = merchantRules.first(where: { $0.normalizedMerchant == key }) {
            existing.categoryName = categoryName
            existing.displayName = merchant
            existing.usageCount += 1
            existing.updatedAt = Date()
            existing.isConfirmed = existing.isConfirmed || confirmed
        } else {
            modelContext.insert(
                ReceiptMerchantRule(
                    normalizedMerchant: key,
                    displayName: merchant,
                    categoryName: categoryName,
                    usageCount: 1,
                    isConfirmed: confirmed
                )
            )
        }
    }

    private func attachPending(to target: Transaction) {
        for pending in pendingAttachments {
            let attachment = TransactionAttachment(
                fileName: pending.fileName,
                typeIdentifier: pending.typeIdentifier,
                data: pending.data,
                transaction: target
            )
            // Ein Beleg an einer wiederkehrenden Buchung gilt fuer die ganze Wiederholung. Die
            // eigene Kennung ist dabei die geteilte: jede Kopie traegt sie weiter, und daran
            // erkennt der Abgleich, welche Instanz sie noch nicht hat.
            if target.recurrenceID != nil {
                attachment.sharedID = attachment.id
            }
            modelContext.insert(attachment)
        }
        pendingAttachments = []
    }

    private func applySuggestion(_ selection: InputSuggestion) {
        guard let suggestion = titleHistory.first(where: {
            SuggestionMatcher.normalized($0.title) == selection.id
        }) else {
            return
        }

        title = suggestion.title

        if let category = categories.first(where: { $0.name == suggestion.category }) {
            selectedCategory = category
        }

        if cents == 0 {
            cents = Int((abs(suggestion.amount) * 100).rounded())
            transactionType = suggestion.amount >= 0 ? .income : .expense
        }

        UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.7)
    }

    private func saveTransaction() {
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedNotes = notes.trimmingCharacters(in: .whitespacesAndNewlines)

        if transaction == nil && isInvestmentBooking {
            guard let targetID = resolvedInvestmentID else { return }
            let val = Double(cents) / 100.0

            if investmentMode == .deposit && isRecurring {
                let resolvedTitle = trimmedTitle.isEmpty ? String(localized: "Sparplan") : trimmedTitle
                let interval = investmentPlanPreset.resolved(
                    customValue: customRecurrenceValue,
                    customUnit: customRecurrenceUnit
                )
                let plan = FinanceRecurringPlan(
                    targetKind: .investment,
                    targetID: targetID,
                    title: resolvedTitle,
                    amount: val,
                    startDate: date,
                    intervalValue: interval.value,
                    intervalUnit: interval.unit,
                    isActive: true,
                    excludedFromFixedCosts: !includePlanInFixedCosts
                )
                modelContext.insert(plan)
                FinanceRecurringPlanService().materializeDuePlans(in: modelContext)
            } else {
                let resolvedTitle = trimmedTitle.isEmpty
                    ? (investmentMode == .deposit ? String(localized: "Einzahlung") : String(localized: "Auszahlung"))
                    : trimmedTitle
                let signedVal = investmentMode == .deposit ? val : -val
                let entry = FinanceInvestmentEntry(
                    investmentID: targetID,
                    title: resolvedTitle,
                    amount: signedVal,
                    date: date,
                    notes: trimmedNotes
                )
                modelContext.insert(entry)
            }

            try? modelContext.save()
            UIImpactFeedbackGenerator(style: .heavy).impactOccurred(intensity: 1.0)
            dismiss()
            return
        }
        
        let categoryName = selectedCategory?.name ?? "Sonstiges"

        if let transaction {
            // Eine geprüfte Wallet-Buchung lehrt die Haendlerregel -- dieselbe wie beim Bon-Scan.
            // So landet die naechste Zahlung bei diesem Haendler ohne Nachsehen richtig.
            if transaction.needsReview {
                remember(merchant: trimmedTitle, categoryName: categoryName, confirmed: true)
                transaction.needsReview = false
            }
            transaction.title = trimmedTitle
            transaction.amount = amount
            transaction.date = date
            transaction.category = categoryName
            transaction.notes = trimmedNotes
            transaction.tags = pendingTags
            transaction.savingsPotID = selectedSavingsPotID
            attachPending(to: transaction)
            rememberMerchant(categoryName: categoryName)
            FinanceRecurrencePropagator.propagate(from: transaction, in: modelContext)
        } else {
            let recurrenceID = isRecurring ? UUID() : nil
            let transaction = Transaction(
                title: trimmedTitle,
                amount: amount,
                date: date,
                category: selectedCategory?.name ?? "Sonstiges",
                recurrenceID: recurrenceID
            )
            transaction.notes = trimmedNotes
            transaction.tags = pendingTags
            transaction.savingsPotID = selectedSavingsPotID
            modelContext.insert(transaction)
            attachPending(to: transaction)
            rememberMerchant(categoryName: categoryName)

            if isRecurring, let recurrenceID {
                let recurrence = recurrenceSettings
                let recurringTransaction = RecurringTransaction(
                    title: trimmedTitle,
                    amount: amount,
                    category: selectedCategory?.name ?? "Sonstiges",
                    startDate: date,
                    intervalValue: recurrence.value,
                    intervalUnit: recurrence.unit,
                    reminderLeadTimes: reminderLeadTimes
                )
                recurringTransaction.id = recurrenceID
                recurringTransaction.tagsRaw = transaction.tagsRaw
                recurringTransaction.savingsPotID = selectedSavingsPotID
                modelContext.insert(recurringTransaction)
                if !reminderLeadTimes.isEmpty {
                    Task {
                        await RecurringTransactionService().scheduleReminderNotifications(for: recurringTransaction)
                    }
                }
            }
			UIImpactFeedbackGenerator(style: .heavy).impactOccurred(intensity: 1.0)
        }
        
        dismiss()
    }
    
    private var recurrenceSettings: (value: Int, unit: RecurringTransactionIntervalUnit) {
        switch recurrencePreset {
        case .daily:
            return (1, .day)
        case .weekly:
            return (1, .week)
        case .monthly:
            return (1, .month)
        case .yearly:
            return (1, .year)
        case .custom:
            return (max(1, customRecurrenceValue), customRecurrenceUnit)
        }
    }
}

enum TransactionType: String, CaseIterable, Identifiable {
    case expense = "Ausgabe"
    case income = "Einnahme"

    var id: Self { self }

    var displayName: String {
        switch self {
        case .expense: String(localized: "Ausgabe")
        case .income: String(localized: "Einnahme")
        }
    }
}

private enum RecurrencePreset: String, CaseIterable, Identifiable {
    case daily = "Täglich"
    case weekly = "Wöchentlich"
    case monthly = "Monatlich"
    case yearly = "Jährlich"
    case custom = "Eigene Regel"

    var id: Self { self }

    var displayName: String {
        switch self {
        case .daily: String(localized: "Täglich")
        case .weekly: String(localized: "Wöchentlich")
        case .monthly: String(localized: "Monatlich")
        case .yearly: String(localized: "Jährlich")
        case .custom: String(localized: "Eigene Regel")
        }
    }
}

struct TransactionTypePicker: View {
    @Binding var selection: TransactionType
    
    var body: some View {
        Picker("Buchungsart", selection: $selection) {
            ForEach(TransactionType.allCases) { type in
                Label(type.displayName, systemImage: type == .income ? "arrow.down.circle" : "arrow.up.circle")
                    .tag(type)
            }
        }
        .pickerStyle(.segmented)
        .frame(maxWidth: 320)
    }
}

private struct RecurrenceEditor: View {
    @Binding var preset: RecurrencePreset
    @Binding var customValue: Int
    @Binding var customUnit: RecurringTransactionIntervalUnit
    @Binding var reminderLeadTimes: [RecurringTransactionReminderLeadTime]
    
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("Wiederholung", selection: $preset) {
                ForEach(RecurrencePreset.allCases) { preset in
                    Text(preset.displayName).tag(preset)
                }
            }
            .pickerStyle(.menu)
            
            if preset == .custom {
                HStack(spacing: 12) {
                    Text("Alle")
                        .foregroundStyle(.secondary)
                    
                    Stepper(value: $customValue, in: 1...999) {
                        Text("\(customValue)")
                            .font(.body.monospacedDigit())
                            .frame(minWidth: 32, alignment: .trailing)
                    }
                    
                    Picker("", selection: $customUnit) {
                        ForEach(RecurringTransactionIntervalUnit.allCases) { unit in
                            Text(unit.title).tag(unit)
                        }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .frame(maxWidth: 120)
                }
            }

            RecurringReminderEditor(leadTimes: $reminderLeadTimes)
        }
        .padding(.vertical, 4)
    }
}

struct AddTransactionCategoryView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Query private var transactions: [Transaction]
    @Query(sort: \TransactionCategory.sortOrder) private var categories: [TransactionCategory]
    
    @State private var name: String
    @State private var emoji: String
    
    private let category: TransactionCategory?
    private let originalName: String?
    
    init(category: TransactionCategory? = nil) {
        self.category = category
        self.originalName = category?.name
        _name = State(initialValue: category?.name ?? "")
        _emoji = State(initialValue: category?.emoji ?? "💰")
    }
    
    private var navigationTitle: String {
        category == nil ? String(localized: "Kategorie erstellen") : String(localized: "Kategorie bearbeiten")
    }
    
    private var saveTitle: String {
        category == nil ? String(localized: "Hinzufügen") : String(localized: "Speichern")
    }
    
    var body: some View {
        NavigationStack {
            Form {
                Section("Kategorie") {
                    HStack(spacing: 12) {
                        EmojiKeyboardButton(emoji: $emoji)
                        
                        TextField("Name", text: $name)
                    }
                    .padding(.vertical, 4)
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(navigationTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Abbrechen") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(saveTitle) {
                        saveCategory()
                    }
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || emoji.isEmpty)
                }
            }
        }
    }
    
    private func saveCategory() {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        
        if let category {
            if let originalName, originalName != trimmedName {
                for transaction in transactions where transaction.category == originalName {
                    transaction.category = trimmedName
                }
            }
            category.name = trimmedName
            category.emoji = emoji
        } else {
            let nextSortOrder = (categories.map(\.sortOrder).max() ?? -1) + 1
            modelContext.insert(
                TransactionCategory(name: trimmedName, emoji: emoji, sortOrder: nextSortOrder)
            )
        }
        
        dismiss()
    }
}

struct EmojiKeyboardButton: View {
    @Binding var emoji: String
    // Der Standard ist die Groesse in den Formularzeilen; wo das Emoji die Ueberschrift ist,
    // bekommt es mehr Platz.
    var diameter: CGFloat = 48
    @State private var isKeyboardActive = false
    
    var body: some View {
        Button {
            isKeyboardActive = true
        } label: {
            Text(emoji)
                .font(.system(size: diameter * 0.55))
                .frame(width: diameter, height: diameter)
                .background(Color(uiColor: .secondarySystemGroupedBackground), in: Circle())
                .overlay {
                    Circle()
                        .stroke(Color.secondary.opacity(0.2), lineWidth: 1)
                }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Emoji auswählen")
        .background {
            EmojiKeyboardTextField(emoji: $emoji, isFirstResponder: $isKeyboardActive)
                .frame(width: 0, height: 0)
        }
    }
}

private struct EmojiKeyboardTextField: UIViewRepresentable {
    @Binding var emoji: String
    @Binding var isFirstResponder: Bool
    
    func makeUIView(context: Context) -> UITextField {
        let textField = UITextField(frame: .zero)
        textField.keyboardType = .emoji
        textField.textColor = .clear
        textField.tintColor = .clear
        textField.autocorrectionType = .no
        textField.delegate = context.coordinator
        textField.addTarget(context.coordinator, action: #selector(Coordinator.textDidChange(_:)), for: .editingChanged)
        return textField
    }
    
    func updateUIView(_ uiView: UITextField, context: Context) {
        context.coordinator.parent = self
        
        if isFirstResponder && !uiView.isFirstResponder {
            uiView.becomeFirstResponder()
        } else if !isFirstResponder && uiView.isFirstResponder {
            uiView.resignFirstResponder()
        }
    }
    
    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }
    
    final class Coordinator: NSObject, UITextFieldDelegate {
        var parent: EmojiKeyboardTextField
        
        init(parent: EmojiKeyboardTextField) {
            self.parent = parent
        }
        
        @objc func textDidChange(_ textField: UITextField) {
            guard let text = textField.text, let selectedEmoji = text.last else { return }
            parent.emoji = String(selectedEmoji)
            textField.text = ""
        }
        
        func textFieldDidEndEditing(_ textField: UITextField) {
            parent.isFirstResponder = false
        }
    }
}

private extension UIKeyboardType {
    static let emoji = UIKeyboardType(rawValue: 124) ?? .default
}


// Der Bon gehoert dorthin, wo die Buchung entsteht: ueber die Zahlentastatur, die beim Oeffnen
// ohnehin schon steht. Ein Tap scannt, der lange Druck bietet Foto und Datei an -- der haeufige
// Fall kostet damit keinen Auswahlschritt und keinen Weg durch das Formular.
struct ReceiptKeyboardButton: View {
    let accent: Color
    let onSelect: (ReceiptSourceOption) -> Void

    private var alternativeSources: [ReceiptSourceOption] {
        ReceiptSourceOption.allCases.filter { $0 != .scanner && $0.isAvailable }
    }

    var body: some View {
        if ReceiptSourceOption.scanner.isAvailable {
            Menu {
                sourceButtons
            } label: {
                label
            } primaryAction: {
                UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.7)
                onSelect(.scanner)
            }
        } else {
            Menu {
                sourceButtons
            } label: {
                label
            }
        }
    }

    private var label: some View {
        Label("Bon scannen", systemImage: "doc.viewfinder")
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(accent)
    }

    @ViewBuilder
    private var sourceButtons: some View {
        ForEach(alternativeSources) { source in
            Button {
                onSelect(source)
            } label: {
                Label(source.displayName, systemImage: source.systemImageName)
            }
        }
    }
}

// Tags ohne Auswahlschritt: was schon vergeben wurde, steht als Vorschlag daneben und ist einen
// Tipp entfernt. Ein neuer Tag entsteht durch Tippen und Return -- kein Blatt, kein Dialog.
private struct FinanceTagEditor: View {
    @Binding var tags: [String]
    @Binding var input: String
    let suggestions: [String]
    let accent: Color

    private var canCommit: Bool {
        FinanceTagList.normalized(input) != nil
    }

    var body: some View {
        Section {
            if !tags.isEmpty {
                FinanceTagChips(tags: tags, accent: accent) { tag in
                    tags = FinanceTagList.removing(tag, from: tags)
                }
            }

            HStack {
                TextField("Tag hinzufügen", text: $input)
                    .autocorrectionDisabled()
                    .onSubmit(commit)
                    .submitLabel(.done)

                if canCommit {
                    Button(action: commit) {
                        Image(systemName: "plus.circle.fill")
                            .foregroundStyle(accent)
                    }
                    .buttonStyle(.plain)
                }
            }

            if !suggestions.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(suggestions, id: \.self) { suggestion in
                            Button {
                                tags = FinanceTagList.adding(suggestion, to: tags)
                                input = ""
                            } label: {
                                Text(suggestion)
                                    .font(.subheadline)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .background(Color.secondary.opacity(0.14), in: Capsule())
                                    .foregroundStyle(.primary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 2)
                }
                .scrollClipDisabled()
            }
        } header: {
            Text("Tags")
        }
    }

    private func commit() {
        tags = FinanceTagList.adding(input, to: tags)
        input = ""
    }
}

// Gewaehlte Tags, jeder einzeln wieder wegtippbar. Steht an zwei Stellen -- an der Buchung und am
// Budget -- und ist deshalb ein eigener View.
struct FinanceTagChips: View {
    let tags: [String]
    let accent: Color
    let onRemove: (String) -> Void

    var body: some View {
        FinanceTagFlow(spacing: 6) {
            ForEach(tags, id: \.self) { tag in
                Button {
                    onRemove(tag)
                } label: {
                    HStack(spacing: 4) {
                        Text(tag)
                        Image(systemName: "xmark")
                            .font(.caption2.weight(.semibold))
                    }
                    .font(.subheadline)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(accent.opacity(0.16), in: Capsule())
                    .foregroundStyle(accent)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical, 2)
    }
}

// Tags sind verschieden lang und sollen umbrechen statt zu scrollen -- ein `HStack` schiebt sie
// sonst aus der Zeile heraus.
struct FinanceTagFlow: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        let rows = arrange(subviews: subviews, in: width)
        let height = rows.reduce(0) { $0 + $1.height } + spacing * CGFloat(max(0, rows.count - 1))
        return CGSize(width: proposal.width ?? rows.map(\.width).max() ?? 0, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(subviews: subviews, in: bounds.width) {
            var x = bounds.minX
            for index in row.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private struct Row {
        var indices: [Int] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func arrange(subviews: Subviews, in width: CGFloat) -> [Row] {
        var rows: [Row] = []
        var current = Row()

        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            let needed = current.indices.isEmpty ? size.width : current.width + spacing + size.width

            if needed > width, !current.indices.isEmpty {
                rows.append(current)
                current = Row()
                current.indices = [index]
                current.width = size.width
                current.height = size.height
            } else {
                current.indices.append(index)
                current.width = needed
                current.height = max(current.height, size.height)
            }
        }

        if !current.indices.isEmpty { rows.append(current) }
        return rows
    }
}

// Ein schon gespeicherter Beleg, so wie die Liste ihn braucht -- unabhaengig davon, ob er an
// einer eigenen Buchung oder an einer der Gruppe haengt.
struct StoredReceiptAttachment: Identifiable {
    let id: UUID
    let fileName: String
    let typeIdentifier: String
    let data: Data?

    var document: ReceiptDocument? {
        guard let data else { return nil }
        return ReceiptDocument(id: id, fileName: fileName, typeIdentifier: typeIdentifier, data: data)
    }
}

struct ReceiptAttachmentsSection: View {
    let existing: [StoredReceiptAttachment]
    @Binding var pending: [PendingReceiptAttachment]
    let isReading: Bool
    let onDeleteExisting: (IndexSet) -> Void
    let onSelectSource: (ReceiptSourceOption) -> Void
    let onOpenDocument: (ReceiptDocument) -> Void

    var body: some View {
        Section("Beleg") {
            if isReading {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("Beleg wird gelesen …")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }

            ForEach(existing) { attachment in
                ReceiptAttachmentRow(
                    typeIdentifier: attachment.typeIdentifier,
                    data: attachment.data,
                    fileName: attachment.fileName,
                    onOpen: {
                        if let document = attachment.document { onOpenDocument(document) }
                    }
                )
            }
            .onDelete(perform: onDeleteExisting)

            ForEach(pending) { attachment in
                ReceiptAttachmentRow(
                    typeIdentifier: attachment.typeIdentifier,
                    data: attachment.data,
                    fileName: attachment.fileName,
                    onOpen: {
                        onOpenDocument(
                            ReceiptDocument(
                                id: attachment.id,
                                fileName: attachment.fileName,
                                typeIdentifier: attachment.typeIdentifier,
                                data: attachment.data
                            )
                        )
                    }
                )
            }
            .onDelete { pending.remove(atOffsets: $0) }

            Menu {
                ForEach(ReceiptSourceOption.allCases) { option in
                    if option.isAvailable {
                        Button {
                            onSelectSource(option)
                        } label: {
                            Label(option.rawValue, systemImage: option.systemImageName)
                        }
                    }
                }
            } label: {
                Label("Beleg hinzufügen", systemImage: "paperclip")
            }
        }
    }
}

private struct ReceiptAttachmentRow: View {
    let typeIdentifier: String
    let data: Data?
    let fileName: String
    let onOpen: () -> Void

    var body: some View {
        Button(action: onOpen) {
            HStack(spacing: 12) {
                ReceiptAttachmentThumbnail(typeIdentifier: typeIdentifier, data: data)

                VStack(alignment: .leading, spacing: 2) {
                    Text(fileName)
                        .lineLimit(1)
                        .foregroundStyle(.primary)
                    if let data {
                        Text(data.count.formatted(.byteCount(style: .file)))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Spacer(minLength: 8)

                Image(systemName: "arrow.up.left.and.arrow.down.right")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(data == nil)
    }
}

private struct TransactionSavingsPotPickerSection: View {
    let pots: [FinanceSavingsPot]
    let transactions: [Transaction]
    let potTransfers: [FinanceSavingsPotTransfer]
    let transactionType: TransactionType
    @Binding var selection: UUID?

    private func currentBalance(for pot: FinanceSavingsPot) -> Double {
        let bookingsSum = transactions
            .filter { !$0.needsReview && $0.savingsPotID == pot.id }
            .reduce(0) { $0 + $1.amount }
        let transfersSum = potTransfers
            .filter { $0.potID == pot.id }
            .reduce(0) { $0 + $1.amount }
        return pot.baseAmount + bookingsSum + transfersSum
    }

    var body: some View {
        Section {
            Picker(
                transactionType == .expense ? "Aus Spartopf" : "In Spartopf",
                selection: $selection
            ) {
                Text("Keiner").tag(UUID?.none)
                ForEach(pots) { pot in
                    Text(
                        verbatim: "\(pot.emoji.isEmpty ? "🐷" : pot.emoji) \(pot.name) (\(currentBalance(for: pot).formatted(.currency(code: "EUR"))))"
                    )
                    .tag(Optional(pot.id))
                }
            }
            .pickerStyle(.menu)
        } footer: {
            if selection != nil {
                Text(
                    transactionType == .expense
                        ? "Diese Ausgabe wird vom gewählten Spartopf abgezogen. Dein verfügbarer Betrag bleibt unverändert."
                        : "Diese Einnahme wird in den gewählten Spartopf eingezahlt. Dein verfügbarer Betrag bleibt unverändert."
                )
            }
        }
    }
}

private enum PersonalBookingKind: String, CaseIterable, Identifiable {
    case expense
    case income
    case investment

    var id: Self { self }

    var title: String {
        switch self {
        case .expense: String(localized: "Ausgabe")
        case .income: String(localized: "Einnahme")
        case .investment: String(localized: "Investment")
        }
    }
}

private struct PersonalBookingKindPicker: View {
    @Binding var selection: PersonalBookingKind

    var body: some View {
        Picker("Buchungsart", selection: $selection) {
            ForEach(PersonalBookingKind.allCases) { kind in
                Text(kind.title).tag(kind)
            }
        }
        .pickerStyle(.segmented)
        .frame(maxWidth: 360)
    }
}

private struct AddTransactionInvestmentForm: View {
    let investments: [FinanceInvestment]
    let investmentEntries: [FinanceInvestmentEntry]
    @Binding var selectedInvestmentID: UUID?
    @Binding var mode: FinanceInvestmentTransferMode
    @Binding var title: String
    @Binding var date: Date
    @Binding var notes: String
    @Binding var isRecurring: Bool
    @Binding var preset: FinancePlanRecurrencePreset
    @Binding var customValue: Int
    @Binding var customUnit: RecurringTransactionIntervalUnit
    @Binding var includeInFixedCosts: Bool
    let onCreateInvestment: () -> Void

    private func netInvested(for investment: FinanceInvestment) -> Double {
        let delta = investmentEntries
            .filter { $0.investmentID == investment.id }
            .reduce(0) { $0 + $1.amount }
        return max(0, investment.initialInvestedAmount + delta)
    }

    var body: some View {
        Form {
            Section {
                if investments.isEmpty {
                    Button(action: onCreateInvestment) {
                        Label("Erstes Investment anlegen…", systemImage: "plus.circle")
                    }
                } else {
                    Picker("Investment", selection: $selectedInvestmentID) {
                        ForEach(investments) { inv in
                            Text(
                                verbatim: "\(inv.emoji.isEmpty ? "📈" : inv.emoji) \(inv.name) (\(netInvested(for: inv).formatted(.currency(code: "EUR"))))"
                            )
                            .tag(Optional(inv.id))
                        }
                    }
                    .pickerStyle(.menu)

                    Button(action: onCreateInvestment) {
                        Label("Neues Investment anlegen…", systemImage: "plus.circle")
                    }
                }

                Picker("Aktion", selection: $mode) {
                    ForEach(FinanceInvestmentTransferMode.allCases) { option in
                        Text(option.title).tag(option)
                    }
                }
            } footer: {
                Text(
                    mode == .deposit
                        ? "Wird nicht als Ausgabe gezählt: Kontostand und „Verfügbar“ sinken, während der eingezahlte Betrag im Investment steigt."
                        : "Fließt zurück auf dein Konto: Kontostand und „Verfügbar“ steigen."
                )
            }

            Section {
                TextField(
                    mode == .deposit ? "Beschreibung (z. B. MSCI World, optional)" : "Beschreibung (optional)",
                    text: $title
                )

                DatePicker(
                    mode == .deposit && isRecurring ? "Startdatum" : "Datum",
                    selection: $date,
                    displayedComponents: .date
                )

                TextField("Notizen", text: $notes, axis: .vertical)
                    .lineLimit(1...3)
            }

            if mode == .deposit {
                Section {
                    Toggle("Wiederkehrend (Sparplan)", isOn: $isRecurring.animation())

                    if isRecurring {
                        FinancePlanIntervalControls(
                            preset: $preset,
                            customValue: $customValue,
                            customUnit: $customUnit
                        )

                        Toggle("In Fixkosten reservieren", isOn: $includeInFixedCosts)
                    }
                }
            }
        }
    }
}
