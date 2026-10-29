import SwiftData
import SwiftUI
import UIKit

nonisolated enum FinanceSavingsPotDestination: Hashable {
    case overview
}

struct FinanceAccountBalanceOverviewRow: View {
    @Environment(\.appTheme) private var theme: AppTheme

    let realBalance: Double
    let actualBalance: Double
    let potsTotal: Double
    let potsCount: Int
    let onCorrectBalance: () -> Void

    var body: some View {
        Button(action: onCorrectBalance) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Verfügbar")
                            .font(.caption)
                            .foregroundStyle(.secondary)

                        Text(realBalance, format: .currency(code: "EUR"))
                            .font(.title2.weight(.bold))
                            .monospacedDigit()
                            .foregroundStyle(realBalance < 0 ? theme.expenseColor : .primary)
                    }

                    Spacer(minLength: 12)

                    HStack(spacing: 4) {
                        Image(systemName: "slider.horizontal.3")
                            .font(.caption.weight(.semibold))
                        Text("Korrigieren")
                            .font(.caption.weight(.semibold))
                    }
                    .foregroundStyle(theme.primaryAccent)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(theme.primaryAccent.opacity(0.12), in: Capsule())
                }

                HStack(spacing: 16) {
                    HStack(spacing: 4) {
                        Text("Kontostand:")
                            .foregroundStyle(.secondary)
                        Text(actualBalance, format: .currency(code: "EUR"))
                            .fontWeight(.medium)
                            .monospacedDigit()
                            .foregroundStyle(.primary)
                    }

                    if potsCount > 0 {
                        HStack(spacing: 4) {
                            Text("Spartöpfe:")
                                .foregroundStyle(.secondary)
                            Text(potsTotal, format: .currency(code: "EUR"))
                                .fontWeight(.medium)
                                .monospacedDigit()
                                .foregroundStyle(.primary)
                        }
                    }

                    Spacer(minLength: 0)
                }
                .font(.caption)
            }
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct FinanceSavingsPotLink: View {
    @Environment(\.appTheme) private var theme: AppTheme

    let potsCount: Int
    let potsTotal: Double

    var body: some View {
        NavigationLink(value: FinanceSavingsPotDestination.overview) {
            HStack(spacing: 10) {
                Image(systemName: "banknote")
                    .foregroundStyle(theme.primaryAccent)

                Text("Spartöpfe")

                Spacer(minLength: 8)

                if potsCount > 0 {
                    Text(potsTotal, format: .currency(code: "EUR"))
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}

struct FinanceSavingsPotOverviewView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.appTheme) private var theme: AppTheme

    @Query(sort: \FinanceSavingsPot.sortOrder) private var pots: [FinanceSavingsPot]
    @Query private var accountStates: [FinanceAccountState]
    @Query(filter: #Predicate<Transaction> { !$0.needsReview }) private var transactions: [Transaction]
    @Query(sort: \RecurringTransaction.createdAt, order: .reverse) private var recurringTransactions: [RecurringTransaction]

    @State private var showingNewPot = false
    @State private var showingBalanceCorrection = false
    @State private var transferRequest: FinanceSavingsPotTransferRequest?
    @State private var summary = FinanceAccountBalanceCalculator.Summary.empty
    @State private var fixedCostsResult = FinanceFixedCostsCalculator.Result.empty()

    private var balanceOffset: Double {
        accountStates.first?.balanceOffset ?? 0
    }

    private var fixedCostsConfiguration: FinanceFixedCostsCalculator.Configuration {
        accountStates.first?.fixedCostsConfiguration ?? .init()
    }

    private var recomputeKey: String {
        let potPart = pots.map { "\($0.id)\($0.name)\($0.emoji)\($0.baseAmount)\($0.sortOrder)" }.joined()
        let config = fixedCostsConfiguration
        let configPart = "\(config.isEnabled)|\(config.horizonMode.rawValue)|\(config.cutoffDay)|\(config.rollingDays)|\(config.prorateLongIntervals)|\(config.incomeSelection.rawValue)"
        let recurringPart = recurringTransactions.map {
            "\($0.id)\($0.title)\($0.amount)\($0.category)\($0.startDate.timeIntervalSince1970)\($0.intervalValue)\($0.intervalUnitRawValue)\($0.isActive)\($0.savingsPotID?.uuidString ?? "")\($0.excludedFromFixedCosts)"
        }.joined()
        return "\(balanceOffset)|\(transactions.count)|\(potPart)|\(configPart)|\(recurringPart)"
    }

    private func computeFixedCosts() -> FinanceFixedCostsCalculator.Result {
        FinanceFixedCostsCalculator.calculate(
            templates: recurringTransactions.map(\.fixedCostsTemplate),
            configuration: fixedCostsConfiguration,
            bookedOccurrenceKeys: transactions.futureBookedRecurringOccurrenceKeys()
        )
    }

    private func computeSummary(fixedCostsReserved: Double) -> FinanceAccountBalanceCalculator.Summary {
        FinanceAccountBalanceCalculator.summary(
            balanceOffset: balanceOffset,
            pots: pots.map {
                FinanceAccountBalanceCalculator.Pot(
                    id: $0.id,
                    name: $0.name,
                    emoji: $0.emoji,
                    baseAmount: $0.baseAmount,
                    sortOrder: $0.sortOrder
                )
            },
            bookings: transactions.map {
                FinanceAccountBalanceCalculator.Booking(
                    amount: $0.amount,
                    savingsPotID: $0.savingsPotID
                )
            },
            fixedCostsReserved: fixedCostsReserved
        )
    }

    private func refreshCalculations() {
        let fixedCosts = computeFixedCosts()
        fixedCostsResult = fixedCosts
        summary = computeSummary(fixedCostsReserved: fixedCosts.totalReserved)
    }

    var body: some View {
        List {
            Section {
                FinanceSavingsPotBalanceHeaderCard(
                    summary: summary,
                    theme: theme,
                    onCorrectBalance: { showingBalanceCorrection = true }
                )
            } header: {
                Text("Übersicht")
            } footer: {
                Text("Der Kontostand ist die Summe aus deinem verfügbaren Betrag und allen Spartöpfen.")
            }

            Section("Automatisch") {
                FinanceFixedCostsOverviewRow(
                    result: fixedCostsResult,
                    theme: theme
                )
            }

            if pots.isEmpty {
                Section {
                    ContentUnavailableView(
                        "Keine Spartöpfe",
                        systemImage: "banknote",
                        description: Text("Lege Spartöpfe wie „Urlaub“ oder „Rücklagen“ an, um Geld vom verfügbaren Betrag zurückzulegen.")
                    )
                }
            } else {
                Section("Spartöpfe") {
                    ForEach(pots) { pot in
                        let potBalance = summary.balance(forPotID: pot.id)
                        FinanceSavingsPotOverviewRow(
                            pot: pot,
                            currentBalance: potBalance,
                            theme: theme,
                            onDeposit: {
                                transferRequest = FinanceSavingsPotTransferRequest(pot: pot, mode: .deposit)
                            },
                            onWithdraw: {
                                transferRequest = FinanceSavingsPotTransferRequest(pot: pot, mode: .withdraw)
                            }
                        )
                    }
                    .onMove(perform: movePots)
                    .onDelete(perform: deletePots)
                }
            }

            Section {
                Button {
                    showingNewPot = true
                } label: {
                    Label("Spartopf hinzufügen", systemImage: "plus.circle")
                }
            }
        }
        .navigationTitle("Spartöpfe")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(for: FinanceSavingsPot.self) { pot in
            FinanceSavingsPotDetailView(pot: pot)
        }
        .navigationDestination(for: FinanceFixedCostsDestination.self) { _ in
            FinanceFixedCostsDetailView()
        }
        .sheet(isPresented: $showingNewPot) {
            FinanceSavingsPotEditorView(
                pot: nil,
                currentBookingsSum: 0,
                currentSummary: summary
            )
        }
        .sheet(isPresented: $showingBalanceCorrection) {
            FinanceBalanceCorrectionSheet(summary: summary)
        }
        .sheet(item: $transferRequest) { request in
            FinanceSavingsPotTransferSheet(
                pot: request.pot,
                initialMode: request.mode,
                summary: summary
            )
        }
        .task(id: recomputeKey) {
            refreshCalculations()
        }
        .onAppear {
            refreshCalculations()
        }
    }

    private func movePots(from source: IndexSet, to destination: Int) {
        var ordered = pots
        ordered.move(fromOffsets: source, toOffset: destination)
        for (index, pot) in ordered.enumerated() where pot.sortOrder != index {
            pot.sortOrder = index
        }
        try? modelContext.save()
        refreshCalculations()
        UIImpactFeedbackGenerator(style: .medium).impactOccurred(intensity: 0.8)
    }

    private func deletePots(at offsets: IndexSet) {
        for index in offsets where pots.indices.contains(index) {
            let pot = pots[index]
            FinanceSavingsPotCleaner.delete(pot, in: modelContext)
        }
        try? modelContext.save()
        refreshCalculations()
    }
}

private struct FinanceSavingsPotBalanceHeaderCard: View {
    let summary: FinanceAccountBalanceCalculator.Summary
    let theme: AppTheme
    let onCorrectBalance: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Verfügbar")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    Text(summary.realBalance, format: .currency(code: "EUR"))
                        .font(.title.weight(.bold))
                        .monospacedDigit()
                        .foregroundStyle(summary.realBalance < 0 ? theme.expenseColor : .primary)
                }

                Spacer()
            }

            Divider()

            HStack {
                Text("Spartöpfe")
                    .foregroundStyle(.secondary)
                Spacer()
                Text(summary.totalPotsBalance, format: .currency(code: "EUR"))
                    .fontWeight(.medium)
                    .monospacedDigit()
            }
            .font(.subheadline)

            HStack {
                Text("Kontostand")
                    .foregroundStyle(.secondary)
                Spacer()
                Text(summary.actualBalance, format: .currency(code: "EUR"))
                    .fontWeight(.semibold)
                    .monospacedDigit()
            }
            .font(.subheadline)

            Button(action: onCorrectBalance) {
                HStack(spacing: 6) {
                    Image(systemName: "slider.horizontal.3")
                    Text("Kontostand korrigieren")
                }
                .font(.subheadline.weight(.medium))
                .foregroundStyle(theme.primaryAccent)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 2)
            }
            .buttonStyle(.plain)
        }
        .padding(.vertical, 4)
    }
}

private struct FinanceSavingsPotOverviewRow: View {
    let pot: FinanceSavingsPot
    let currentBalance: Double
    let theme: AppTheme
    let onDeposit: () -> Void
    let onWithdraw: () -> Void

    var body: some View {
        NavigationLink(value: pot) {
            HStack(spacing: 12) {
                Text(pot.emoji.isEmpty ? "🐷" : pot.emoji)
                    .font(.title2)
                    .frame(width: 40, height: 40)
                    .background(Color.secondary.opacity(0.1), in: Circle())

                VStack(alignment: .leading, spacing: 2) {
                    Text(pot.name)
                        .font(.headline)

                    Text(currentBalance, format: .currency(code: "EUR"))
                        .font(.subheadline.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(currentBalance < 0 ? theme.expenseColor : .secondary)
                }

                Spacer(minLength: 8)

                HStack(spacing: 8) {
                    Button(action: onWithdraw) {
                        Image(systemName: "arrow.up.circle")
                            .font(.title3)
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Abheben")

                    Button(action: onDeposit) {
                        Image(systemName: "arrow.down.circle")
                            .font(.title3)
                            .foregroundStyle(theme.primaryAccent)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Einzahlen")
                }
            }
            .padding(.vertical, 2)
        }
        .swipeActions(edge: .leading) {
            Button(action: onDeposit) {
                Label("Einzahlen", systemImage: "arrow.down.circle")
            }
            .tint(theme.primaryAccent)

            Button(action: onWithdraw) {
                Label("Abheben", systemImage: "arrow.up.circle")
            }
            .tint(.secondary)
        }
    }
}

struct FinanceSavingsPotDetailView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var theme: AppTheme

    @Bindable var pot: FinanceSavingsPot

    @Query(sort: \TransactionCategory.sortOrder) private var categories: [TransactionCategory]
    @Query(sort: \FinanceSavingsPot.sortOrder) private var allPots: [FinanceSavingsPot]
    @Query private var accountStates: [FinanceAccountState]
    @Query(filter: #Predicate<Transaction> { !$0.needsReview }) private var allTransactions: [Transaction]
    @Query(sort: \RecurringTransaction.createdAt, order: .reverse) private var recurringTransactions: [RecurringTransaction]

    @State private var showingEditor = false
    @State private var showingAddBooking = false
    @State private var transferMode: FinanceSavingsPotTransferMode?
    @State private var editingTransaction: Transaction?
    @State private var shownReceipts: PotReceiptRequest?
    @State private var visibleTransactionLimit = FinanceSavingsPotDetailView.transactionPageSize
    @AppStorage(FinanceTransactionSortStorage.key) private var transactionSortRaw = FinanceTransactionSort.default.rawValue

    private static let transactionPageSize = 50

    private var transactionSort: FinanceTransactionSort {
        FinanceTransactionSort(rawValue: transactionSortRaw) ?? .default
    }

    private var sortBinding: Binding<FinanceTransactionSort> {
        Binding(
            get: { transactionSort },
            set: { newSort in
                transactionSortRaw = newSort.rawValue
                visibleTransactionLimit = Self.transactionPageSize
            }
        )
    }

    private var summary: FinanceAccountBalanceCalculator.Summary {
        let fixedCostsReserved = FinanceFixedCostsCalculator.calculate(
            templates: recurringTransactions.map(\.fixedCostsTemplate),
            configuration: accountStates.first?.fixedCostsConfiguration ?? .init(),
            bookedOccurrenceKeys: allTransactions.futureBookedRecurringOccurrenceKeys()
        ).totalReserved

        return FinanceAccountBalanceCalculator.summary(
            balanceOffset: accountStates.first?.balanceOffset ?? 0,
            pots: allPots.map {
                FinanceAccountBalanceCalculator.Pot(
                    id: $0.id,
                    name: $0.name,
                    emoji: $0.emoji,
                    baseAmount: $0.baseAmount,
                    sortOrder: $0.sortOrder
                )
            },
            bookings: allTransactions.map {
                FinanceAccountBalanceCalculator.Booking(
                    amount: $0.amount,
                    savingsPotID: $0.savingsPotID
                )
            },
            fixedCostsReserved: fixedCostsReserved
        )
    }

    private var potTransactions: [Transaction] {
        let matching = allTransactions.filter { $0.savingsPotID == pot.id }
        return transactionSort.sorted(matching)
    }

    var body: some View {
        let currentSummary = summary
        let currentBalance = currentSummary.balance(forPotID: pot.id)
        let bookingsSum = currentSummary.bookingsSum(forPotID: pot.id)
        let matching = potTransactions

        List {
            Section {
                FinanceSavingsPotDetailHeader(
                    pot: pot,
                    currentBalance: currentBalance,
                    bookingsSum: bookingsSum,
                    realBalance: currentSummary.realBalance,
                    theme: theme,
                    onDeposit: { transferMode = .deposit },
                    onWithdraw: { transferMode = .withdraw },
                    onBookTransaction: { showingAddBooking = true }
                )
            }

            if !matching.isEmpty {
                Section {
                    ForEach(matching.prefix(visibleTransactionLimit)) { transaction in
                        Button {
                            editingTransaction = transaction
                        } label: {
                            FinanceTransactionRow(
                                transaction: transaction,
                                categories: categories,
                                savingsPots: allPots,
                                onOpenReceipts: { openReceipts(for: transaction) }
                            )
                        }
                        .buttonStyle(.plain)
                    }
                    .onDelete { offsets in
                        deleteTransactions(offsets.compactMap { matching.indices.contains($0) ? matching[$0] : nil })
                    }

                    if matching.count > visibleTransactionLimit {
                        Button("Weitere anzeigen") {
                            visibleTransactionLimit += Self.transactionPageSize
                        }
                    }
                } header: {
                    HStack {
                        Text("Buchungen")
                        Text("\(matching.count)")
                            .foregroundStyle(.secondary)
                        Spacer()
                        FinanceTransactionSortMenu(sort: sortBinding)
                    }
                }
            }
        }
        .navigationTitle(pot.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button {
                        showingEditor = true
                    } label: {
                        Label("Spartopf bearbeiten", systemImage: "pencil")
                    }

                    Button(role: .destructive, action: deletePot) {
                        Label("Spartopf löschen", systemImage: "trash")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
        }
        .sheet(isPresented: $showingEditor) {
            FinanceSavingsPotEditorView(
                pot: pot,
                currentBookingsSum: bookingsSum,
                currentSummary: currentSummary
            )
        }
        .sheet(item: $transferMode) { mode in
            FinanceSavingsPotTransferSheet(
                pot: pot,
                initialMode: mode,
                summary: currentSummary
            )
        }
        .sheet(isPresented: $showingAddBooking) {
            AddTransactionView(
                prefill: TransactionPrefill(title: "", savingsPotID: pot.id)
            )
        }
        .sheet(item: $editingTransaction) { transaction in
            AddTransactionView(transaction: transaction)
        }
        .sheet(item: $shownReceipts) { request in
            ReceiptViewer(documents: request.documents)
        }
    }

    private func deleteTransactions(_ items: [Transaction]) {
        for transaction in items {
            FinanceTrash.moveToTrash(transaction, in: modelContext)
        }
        try? modelContext.save()
        Task { await FinanceSyncEngine.shared.pushLocalChanges(in: modelContext) }
    }

    private func openReceipts(for transaction: Transaction) {
        let documents = transaction.attachments
            .sorted { $0.createdAt < $1.createdAt }
            .compactMap(ReceiptDocument.init)
        guard !documents.isEmpty else { return }
        shownReceipts = PotReceiptRequest(documents: documents)
    }

    private func deletePot() {
        FinanceSavingsPotCleaner.delete(pot, in: modelContext)
        try? modelContext.save()
        dismiss()
    }
}

private struct PotReceiptRequest: Identifiable {
    let id = UUID()
    let documents: [ReceiptDocument]
}

private struct FinanceSavingsPotDetailHeader: View {
    let pot: FinanceSavingsPot
    let currentBalance: Double
    let bookingsSum: Double
    let realBalance: Double
    let theme: AppTheme
    let onDeposit: () -> Void
    let onWithdraw: () -> Void
    let onBookTransaction: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
                Text(pot.emoji.isEmpty ? "🐷" : pot.emoji)
                    .font(.largeTitle)
                    .frame(width: 56, height: 56)
                    .background(Color.secondary.opacity(0.1), in: Circle())

                VStack(alignment: .leading, spacing: 2) {
                    Text("Aktueller Stand")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    Text(currentBalance, format: .currency(code: "EUR"))
                        .font(.title.weight(.bold))
                        .monospacedDigit()
                        .foregroundStyle(currentBalance < 0 ? theme.expenseColor : .primary)
                }

                Spacer()
            }

            if bookingsSum != 0 {
                HStack(spacing: 16) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Einlagen")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Text(pot.baseAmount, format: .currency(code: "EUR"))
                            .font(.caption.weight(.medium))
                            .monospacedDigit()
                    }

                    VStack(alignment: .leading, spacing: 1) {
                        Text("Buchungen")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Text(bookingsSum, format: .currency(code: "EUR"))
                            .font(.caption.weight(.medium))
                            .monospacedDigit()
                            .foregroundStyle(bookingsSum < 0 ? theme.expenseColor : theme.incomeColor)
                    }

                    Spacer()
                }
            }

            HStack(spacing: 10) {
                Button(action: onDeposit) {
                    Label("Einzahlen", systemImage: "arrow.down.circle.fill")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(theme.primaryAccent.opacity(0.14), in: RoundedRectangle(cornerRadius: 10))
                        .foregroundStyle(theme.primaryAccent)
                }
                .buttonStyle(.plain)

                Button(action: onWithdraw) {
                    Label("Abheben", systemImage: "arrow.up.circle.fill")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
                        .foregroundStyle(.primary)
                }
                .buttonStyle(.plain)
            }

            Button(action: onBookTransaction) {
                Label("Buchung für diesen Spartopf erfassen", systemImage: "plus.circle")
                    .font(.subheadline)
                    .foregroundStyle(theme.primaryAccent)
            }
            .buttonStyle(.plain)
        }
        .padding(.vertical, 4)
    }
}

enum FinanceSavingsPotTransferMode: String, CaseIterable, Identifiable {
    case deposit
    case withdraw

    var id: Self { self }

    var title: String {
        switch self {
        case .deposit: String(localized: "Einzahlen")
        case .withdraw: String(localized: "Abheben")
        }
    }

    var systemImage: String {
        switch self {
        case .deposit: "arrow.down.circle"
        case .withdraw: "arrow.up.circle"
        }
    }
}

private struct FinanceSavingsPotTransferRequest: Identifiable {
    let id = UUID()
    let pot: FinanceSavingsPot
    let mode: FinanceSavingsPotTransferMode
}

struct FinanceSavingsPotTransferSheet: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var theme: AppTheme

    let pot: FinanceSavingsPot
    let summary: FinanceAccountBalanceCalculator.Summary

    @State private var mode: FinanceSavingsPotTransferMode
    @State private var cents: Int = 0

    init(
        pot: FinanceSavingsPot,
        initialMode: FinanceSavingsPotTransferMode,
        summary: FinanceAccountBalanceCalculator.Summary
    ) {
        self.pot = pot
        self.summary = summary
        _mode = State(initialValue: initialMode)
    }

    private var transferAmount: Double {
        Double(cents) / 100.0
    }

    private var signedDelta: Double {
        mode == .deposit ? transferAmount : -transferAmount
    }

    private var currentPotBalance: Double {
        summary.balance(forPotID: pot.id)
    }

    private var projectedPotBalance: Double {
        currentPotBalance + signedDelta
    }

    private var projectedRealBalance: Double {
        summary.realBalance - signedDelta
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                VStack(spacing: 16) {
                    Picker("Aktion", selection: $mode) {
                        ForEach(FinanceSavingsPotTransferMode.allCases) { option in
                            Label(option.title, systemImage: option.systemImage)
                                .tag(option)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(maxWidth: 320)

                    CentAmountInput(cents: $cents, autoFocus: true)
                        .foregroundStyle(mode == .deposit ? theme.primaryAccent : .primary)
                }
                .padding(.vertical, 28)
                .padding(.horizontal)
                .frame(maxWidth: .infinity)
                .background(Color(uiColor: .systemGroupedBackground))

                Form {
                    Section {
                        HStack {
                            Text("\(pot.emoji) \(pot.name)")
                            Spacer()
                            Text(projectedPotBalance, format: .currency(code: "EUR"))
                                .fontWeight(.semibold)
                                .monospacedDigit()
                                .foregroundStyle(projectedPotBalance < 0 ? theme.expenseColor : .primary)
                        }

                        HStack {
                            Text("Verfügbar danach")
                            Spacer()
                            Text(projectedRealBalance, format: .currency(code: "EUR"))
                                .fontWeight(.semibold)
                                .monospacedDigit()
                                .foregroundStyle(projectedRealBalance < 0 ? theme.expenseColor : .primary)
                        }

                        HStack {
                            Text("Kontostand")
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text(summary.actualBalance, format: .currency(code: "EUR"))
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                    } header: {
                        Text("Vorschau")
                    } footer: {
                        Text(
                            mode == .deposit
                                ? "Beim Einzahlen wandert der Betrag aus „Verfügbar“ in diesen Spartopf. Dein Kontostand bleibt gleich."
                                : "Beim Abheben wandert der Betrag aus diesem Spartopf zurück nach „Verfügbar“. Dein Kontostand bleibt gleich."
                        )
                    }
                }
            }
            .navigationTitle("\(pot.emoji) \(pot.name)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Abbrechen") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Speichern", action: save)
                        .disabled(cents == 0)
                }
            }
        }
    }

    private func save() {
        pot.baseAmount += signedDelta
        try? modelContext.save()
        UIImpactFeedbackGenerator(style: .heavy).impactOccurred(intensity: 0.8)
        dismiss()
    }
}

struct FinanceSavingsPotEditorView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var theme: AppTheme

    @Query(sort: \FinanceSavingsPot.sortOrder) private var pots: [FinanceSavingsPot]

    private let pot: FinanceSavingsPot?
    private let currentBookingsSum: Double
    private let currentSummary: FinanceAccountBalanceCalculator.Summary

    @State private var name: String
    @State private var emoji: String
    @State private var cents: Int
    @FocusState private var isNameFocused: Bool

    private static let presets: [(emoji: String, name: String)] = [
        ("🏦", String(localized: "Rücklagen")),
        ("🏖️", String(localized: "Urlaub")),
        ("🚗", String(localized: "Auto")),
        ("🎁", String(localized: "Geschenke"))
    ]

    init(
        pot: FinanceSavingsPot?,
        currentBookingsSum: Double,
        currentSummary: FinanceAccountBalanceCalculator.Summary
    ) {
        self.pot = pot
        self.currentBookingsSum = currentBookingsSum
        self.currentSummary = currentSummary

        let currentAmount = pot.map { $0.baseAmount + currentBookingsSum } ?? 0
        _name = State(initialValue: pot?.name ?? "")
        _emoji = State(initialValue: pot?.emoji ?? "🐷")
        _cents = State(initialValue: max(0, Int((currentAmount * 100).rounded())))
    }

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var canSave: Bool {
        !trimmedName.isEmpty && !emoji.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var enteredAmount: Double {
        Double(cents) / 100.0
    }

    private var previousPotBalance: Double {
        guard let pot else { return 0 }
        return currentSummary.balance(forPotID: pot.id)
    }

    private var projectedRealBalance: Double {
        currentSummary.realBalance + previousPotBalance - enteredAmount
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                VStack(spacing: 12) {
                    Text("Betrag im Spartopf")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    CentAmountInput(
                        cents: $cents,
                        autoFocus: pot == nil,
                        onNext: { isNameFocused = true }
                    )
                }
                .padding(.vertical, 28)
                .padding(.horizontal)
                .frame(maxWidth: .infinity)
                .background(Color(uiColor: .systemGroupedBackground))

                Form {
                    Section("Spartopf") {
                        HStack(spacing: 12) {
                            EmojiKeyboardButton(emoji: $emoji)

                            TextField("Name (z. B. Urlaub, Rücklagen)", text: $name)
                                .focused($isNameFocused)
                        }
                        .padding(.vertical, 4)

                        if pot == nil {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 8) {
                                    ForEach(Self.presets, id: \.name) { preset in
                                        Button {
                                            emoji = preset.emoji
                                            name = preset.name
                                            UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.6)
                                        } label: {
                                            Text("\(preset.emoji) \(preset.name)")
                                                .font(.caption.weight(.medium))
                                                .padding(.horizontal, 10)
                                                .padding(.vertical, 6)
                                                .background(
                                                    trimmedName == preset.name
                                                        ? theme.primaryAccent.opacity(0.16)
                                                        : Color.secondary.opacity(0.12),
                                                    in: Capsule()
                                                )
                                                .foregroundStyle(trimmedName == preset.name ? theme.primaryAccent : .primary)
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }
                            .padding(.vertical, 2)
                        }
                    }

                    Section {
                        HStack {
                            Text("Verfügbar danach")
                            Spacer()
                            Text(projectedRealBalance, format: .currency(code: "EUR"))
                                .fontWeight(.semibold)
                                .monospacedDigit()
                                .foregroundStyle(projectedRealBalance < 0 ? theme.expenseColor : .primary)
                        }

                        HStack {
                            Text("Kontostand")
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text(currentSummary.actualBalance, format: .currency(code: "EUR"))
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                    } header: {
                        Text("Vorschau")
                    } footer: {
                        Text("Der Betrag im Spartopf wird vom Kontostand abgezogen, damit unter „Verfügbar“ nur das frei nutzbare Geld steht.")
                    }

                    if pot != nil {
                        Section {
                            DestructiveRowButton(title: "Spartopf löschen", action: deletePot)
                        }
                    }
                }
            }
            .navigationTitle(pot == nil ? "Neuer Spartopf" : "Spartopf bearbeiten")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Abbrechen") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(pot == nil ? "Hinzufügen" : "Speichern", action: save)
                        .disabled(!canSave)
                }
            }
        }
    }

    private func save() {
        let newBaseAmount = FinanceAccountBalanceCalculator.baseAmount(
            forTargetPotBalance: enteredAmount,
            bookingsSum: currentBookingsSum
        )

        if let pot {
            pot.name = trimmedName
            pot.emoji = emoji
            pot.baseAmount = newBaseAmount
        } else {
            let nextSortOrder = (pots.map(\.sortOrder).max() ?? -1) + 1
            let created = FinanceSavingsPot(
                name: trimmedName,
                emoji: emoji,
                baseAmount: newBaseAmount,
                sortOrder: nextSortOrder
            )
            modelContext.insert(created)
        }

        try? modelContext.save()
        UIImpactFeedbackGenerator(style: .heavy).impactOccurred(intensity: 0.8)
        dismiss()
    }

    private func deletePot() {
        guard let pot else { return }
        FinanceSavingsPotCleaner.delete(pot, in: modelContext)
        try? modelContext.save()
        dismiss()
    }
}

struct FinanceBalanceCorrectionSheet: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var theme: AppTheme

    @Query private var accountStates: [FinanceAccountState]

    let summary: FinanceAccountBalanceCalculator.Summary

    @State private var cents: Int
    @State private var isNegative: Bool

    init(summary: FinanceAccountBalanceCalculator.Summary) {
        self.summary = summary
        let initialCents = Int((abs(summary.actualBalance) * 100).rounded())
        _cents = State(initialValue: initialCents)
        _isNegative = State(initialValue: summary.actualBalance < 0)
    }

    private var enteredActualBalance: Double {
        let value = Double(cents) / 100.0
        return isNegative ? -value : value
    }

    private var projectedRealBalance: Double {
        enteredActualBalance - summary.totalPotsBalance
    }

    private var correctionDelta: Double {
        enteredActualBalance - summary.actualBalance
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                VStack(spacing: 14) {
                    Text("Kontostand")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    CentAmountInput(
                        cents: $cents,
                        autoFocus: true,
                        keyboardLeading: {
                            Button {
                                isNegative.toggle()
                                UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.6)
                            } label: {
                                Text(isNegative ? "− Im Minus" : "+ Guthaben")
                                    .font(.subheadline.weight(.medium))
                            }
                        }
                    )
                    .foregroundStyle(isNegative && cents > 0 ? theme.expenseColor : .primary)
                }
                .padding(.vertical, 28)
                .padding(.horizontal)
                .frame(maxWidth: .infinity)
                .background(Color(uiColor: .systemGroupedBackground))

                Form {
                    Section {
                        HStack {
                            Text("Kontostand")
                            Spacer()
                            Text(enteredActualBalance, format: .currency(code: "EUR"))
                                .fontWeight(.semibold)
                                .monospacedDigit()
                        }

                        HStack {
                            Text("Spartöpfe")
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text(-summary.totalPotsBalance, format: .currency(code: "EUR"))
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }

                        HStack {
                            Text("Verfügbar")
                                .fontWeight(.semibold)
                            Spacer()
                            Text(projectedRealBalance, format: .currency(code: "EUR"))
                                .fontWeight(.bold)
                                .monospacedDigit()
                                .foregroundStyle(projectedRealBalance < 0 ? theme.expenseColor : theme.incomeColor)
                        }

                        if abs(correctionDelta) >= 0.005 {
                            HStack {
                                Text("Korrektur")
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Text(
                                    correctionDelta,
                                    format: .currency(code: "EUR").sign(strategy: .always())
                                )
                                .font(.caption.weight(.semibold))
                                .monospacedDigit()
                                .foregroundStyle(correctionDelta >= 0 ? theme.incomeColor : theme.expenseColor)
                            }
                        }
                    } header: {
                        Text("Berechnung")
                    } footer: {
                        Text("Der Kontostand entspricht dem Geld auf der Bank (Verfügbar + Spartöpfe). Eine Korrektur passt standardmäßig deinen verfügbaren Betrag an.")
                    }
                }
            }
            .navigationTitle("Kontostand korrigieren")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Abbrechen") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Speichern", action: save)
                }
            }
        }
    }

    private func save() {
        let newOffset = FinanceAccountBalanceCalculator.balanceOffset(
            forTargetActualBalance: enteredActualBalance,
            totalTransactionsSum: summary.totalTransactionsSum
        )

        if let existing = accountStates.first {
            existing.balanceOffset = newOffset
            existing.updatedAt = Date()
        } else {
            let state = FinanceAccountState(balanceOffset: newOffset)
            modelContext.insert(state)
        }

        try? modelContext.save()
        UIImpactFeedbackGenerator(style: .heavy).impactOccurred(intensity: 0.8)
        dismiss()
    }
}

@MainActor
enum FinanceSavingsPotCleaner {
    static func delete(_ pot: FinanceSavingsPot, in modelContext: ModelContext) {
        let potID: UUID? = pot.id
        let transactionDescriptor = FetchDescriptor<Transaction>(
            predicate: #Predicate<Transaction> { $0.savingsPotID == potID }
        )
        for transaction in (try? modelContext.fetch(transactionDescriptor)) ?? [] {
            transaction.savingsPotID = nil
        }

        let recurringDescriptor = FetchDescriptor<RecurringTransaction>(
            predicate: #Predicate<RecurringTransaction> { $0.savingsPotID == potID }
        )
        for recurring in (try? modelContext.fetch(recurringDescriptor)) ?? [] {
            recurring.savingsPotID = nil
        }

        modelContext.delete(pot)
    }
}
