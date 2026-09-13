import SwiftData
import SwiftUI
import UIKit

// Eine Buchung der Gruppe -- Ausgabe oder Einnahme, mit derselben Maske wie in den eigenen
// Finanzen: Art, Betrag, Beschreibung, Kategorie, Datum. Darunter die Aufteilung: bei einer
// Ausgabe, was aus der Kasse kommt und was jedes Mitglied traegt; bei einer Einnahme, wer
// eingezahlt hat. Wer einen Anteil traegt, bekommt dafuer eine Buchung im eigenen Konto, siehe
// `FinanceGroupMirror`.
struct FinanceGroupTransactionEditor: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(\.appTheme) private var theme: AppTheme
    @Query(sort: \TransactionCategory.sortOrder) private var categories: [TransactionCategory]
    @Query private var existingShares: [FinanceGroupShare]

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
    @State private var loadedShares = false
    @State private var showingAddCategory = false
    @State private var editingCategory: TransactionCategory?
    @FocusState private var titleFocused: Bool

    private let directory = FinanceGroupDirectory.shared
    private let people = ShoppingMemberDirectory.shared

    init(group: FinanceGroup, transaction: FinanceGroupTransaction?) {
        self.group = group
        self.transaction = transaction
        _type = State(initialValue: transaction?.kind == .income ? .income : .expense)
        _title = State(initialValue: transaction?.title ?? "")
        _cents = State(initialValue: FinanceGroupLedger.cents(transaction?.amount ?? 0))
        _date = State(initialValue: transaction?.date ?? Date())
        _category = State(initialValue: transaction?.category ?? "")
        _notes = State(initialValue: transaction?.notes ?? "")
        _potCents = State(initialValue: FinanceGroupLedger.cents(transaction?.potAmount ?? 0))
        let transactionID = transaction?.id ?? UUID()
        _existingShares = Query(filter: #Predicate<FinanceGroupShare> { $0.transactionID == transactionID })
    }

    private var isIncome: Bool { type == .income }

    private var members: [RemoteFinanceGroupMember] {
        // Man selbst zuerst: der eigene Anteil ist der, den man meistens eintraegt.
        directory.members(of: group.id).sorted { lhs, rhs in
            let mine = directory.currentUserID
            if lhs.userID == mine { return true }
            if rhs.userID == mine { return false }
            return lhs.joinedAt < rhs.joinedAt
        }
    }

    private var sortedCategories: [TransactionCategory] {
        categories.sorted { $0.sortOrder < $1.sortOrder }
    }

    private var categoryColumns: [GridItem] {
        [GridItem(.adaptive(minimum: 86, maximum: 96), spacing: 12)]
    }

    private var sharesTotalCents: Int { shareCents.values.reduce(0, +) }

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

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                VStack(spacing: 16) {
                    TransactionTypePicker(selection: $type)

                    CentAmountInput(cents: $cents, autoFocus: transaction == nil, onNext: { titleFocused = true })
                        .foregroundStyle(isIncome ? theme.incomeColor : .primary)
                }
                .padding(.vertical, 32)
                .padding(.horizontal)
                .frame(maxWidth: .infinity)
                .background(Color(uiColor: .systemGroupedBackground))

                Form {
                    Section {
                        TextField("Beschreibung", text: $title)
                            .focused($titleFocused)
                    }

                    Section("Kategorie") {
                        LazyVGrid(columns: categoryColumns, alignment: .leading, spacing: 12) {
                            ForEach(sortedCategories) { item in
                                CategoryTile(
                                    title: item.name,
                                    symbol: item.emoji,
                                    isSelected: category == item.name,
                                    onLongPress: { editingCategory = item }
                                ) {
                                    category = category == item.name ? "" : item.name
                                }
                            }

                            AddCategoryTile {
                                showingAddCategory = true
                            }
                        }
                        .padding(.vertical, 8)
                        .listRowBackground(Color.clear)
                    }

                    Section {
                        DatePicker("Datum", selection: $date, displayedComponents: .date)
                        TextField("Notiz", text: $notes, axis: .vertical)
                    }

                    Section {
                        if !isIncome {
                            FinanceGroupCentRow(title: String(localized: "Aus der Kasse"), symbol: "tray.full", cents: $potCents)
                        }

                        ForEach(members, id: \.userID) { member in
                            FinanceGroupCentRow(
                                title: name(of: member.userID),
                                symbol: "person",
                                cents: Binding(
                                    get: { shareCents[member.userID] ?? 0 },
                                    set: { shareCents[member.userID] = $0 }
                                )
                            )
                        }

                        if !isIncome, openCents > 0, !members.isEmpty {
                            Button {
                                splitOpenEqually()
                            } label: {
                                Label("Rest gleich aufteilen", systemImage: "divide")
                            }
                        }
                    } header: {
                        Text(isIncome ? "Wer hat eingezahlt" : "Aufteilung")
                    } footer: {
                        splitFooter
                    }
                }
                .scrollDismissesKeyboard(.interactively)
            }
            .navigationTitle(transaction == nil ? "Buchung" : "Buchung bearbeiten")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Abbrechen") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Sichern", action: save)
                        .disabled(!canSave)
                }
            }
            .sheet(isPresented: $showingAddCategory) {
                AddTransactionCategoryView()
            }
            .sheet(item: $editingCategory) { item in
                AddTransactionCategoryView(category: item)
            }
            .onAppear(perform: loadShares)
            .onChange(of: type) { _, newType in
                // Der Kassenanteil gehoert nur zur Ausgabe; eine Einnahme geht ganz hinein.
                if newType == .income { potCents = 0 }
            }
        }
    }

    @ViewBuilder
    private var splitFooter: some View {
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
        if people.isCurrentUser(userID) || userID == directory.currentUserID { return String(localized: "Du") }
        return people.displayName(for: userID) ?? String(localized: "Mitglied")
    }

    private func loadShares() {
        guard !loadedShares else { return }
        loadedShares = true
        for share in existingShares {
            shareCents[share.userID, default: 0] += FinanceGroupLedger.cents(share.amount)
        }
    }

    private func splitOpenEqually() {
        let parts = FinanceGroupLedger.equalSplit(FinanceGroupLedger.amount(cents: openCents), count: members.count)
        for (member, part) in zip(members, parts) {
            shareCents[member.userID, default: 0] += FinanceGroupLedger.cents(part)
        }
    }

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

        try? modelContext.save()
        UIImpactFeedbackGenerator(style: .heavy).impactOccurred(intensity: 0.8)
        Task { await FinanceGroupSyncEngine.shared.pushLocalChanges(in: modelContext) }
        dismiss()
    }
}

// Eine Zeile mit Betrag in Cent -- fuer Kasse und Anteile dieselbe.
private struct FinanceGroupCentRow: View {
    let title: String
    let symbol: String
    @Binding var cents: Int

    var body: some View {
        HStack {
            Label(title, systemImage: symbol)
            Spacer()
            CentAmountInput(cents: $cents, fontSize: 20, autoFocus: false)
                .frame(maxWidth: 140)
        }
    }
}

// Ein Mitglied uebernimmt etwas von einer offenen Ausgabe -- vorbelegt mit allem, was offen ist.
struct FinanceGroupClaimSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Query private var ownShares: [FinanceGroupShare]

    let group: FinanceGroup
    let transaction: FinanceGroupTransaction
    let openAmount: Double

    @State private var cents: Int

    private let directory = FinanceGroupDirectory.shared

    init(group: FinanceGroup, transaction: FinanceGroupTransaction, openAmount: Double) {
        self.group = group
        self.transaction = transaction
        self.openAmount = openAmount
        _cents = State(initialValue: FinanceGroupLedger.cents(openAmount))
        let transactionID = transaction.id
        let userID = FinanceGroupDirectory.shared.currentUserID ?? AccountScope.lastUserID ?? UUID()
        _ownShares = Query(filter: #Predicate<FinanceGroupShare> { $0.transactionID == transactionID && $0.userID == userID })
    }

    private var maximumCents: Int { FinanceGroupLedger.cents(openAmount) }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                CentAmountInput(cents: $cents, autoFocus: false)
                    .padding(.vertical, 24)
                    .padding(.horizontal)
                    .frame(maxWidth: .infinity)
                    .background(Color(uiColor: .systemGroupedBackground))

                Form {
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
