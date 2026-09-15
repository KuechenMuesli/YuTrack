import AppIntents
import Foundation
import SwiftData

// Die Schranke fuer die Wege ausserhalb der Oberflaeche. `ProGate` greift nur dort, wo eine View
// steht -- ein Intent laeuft daran vorbei und legte sonst Buchungen an, die der Nutzer in der App
// gar nicht zu sehen bekommt.
//
// Gelesen wird der Abzug aus den `UserDefaults` (`ProEntitlement.current`), nicht der Controller:
// Siri startet die App im Hintergrund, und ein Ruf zum Server je Intent reisst das knappe
// Zeitbudget -- dieselbe Ueberlegung wie beim On-Device-Modell im Siri-Pfad.
@available(iOS 17.0, *)
nonisolated enum PaidFeatureGate {
    struct NotEntitled: Swift.Error, CustomLocalizedStringResourceConvertible {
        var localizedStringResource: LocalizedStringResource {
            "Die Finanzen gehören zu YuTrack Pro. Öffne die App, um mehr zu erfahren."
        }
    }

    static func requireEntitlement() throws {
        guard !ProEntitlement.current.blocksPaidFeatures else { throw NotEntitled() }
    }
}

@available(iOS 17.0, *)
struct AddFinanceTransactionIntent: AppIntent {
    static var title: LocalizedStringResource = "Finanzbuchung erstellen"
    static var description = IntentDescription("Erstellt eine neue Buchung im Finanz-Tracker. Der Buchungstyp legt fest, ob der Wert als Einnahme oder Ausgabe gespeichert wird.")
    static var openAppWhenRun: Bool = false

    @Parameter(title: "Beschreibung", requestValueDialog: "Wie soll die Buchung beschrieben werden?")
    var transactionDescription: String

    @Parameter(title: "Wert", requestValueDialog: "Welcher Betrag soll gebucht werden?")
    var amount: Double

    @Parameter(title: "Ist Einnahme", default: false)
    var isIncome: Bool

    @Parameter(title: "Kategorie", requestValueDialog: "Welche Kategorie soll verwendet werden?", optionsProvider: FinanceCategoryOptionsProvider())
    var category: String

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        try PaidFeatureGate.requireEntitlement()

        let trimmedDescription = transactionDescription.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedCategory = category.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !trimmedDescription.isEmpty else {
            throw IntentError.emptyDescription
        }
        guard !trimmedCategory.isEmpty else {
            throw IntentError.emptyCategory
        }
        guard amount.isFinite && amount != 0 else {
            throw IntentError.invalidAmount
        }

        let normalizedAmount = abs(amount)
        let signedAmount = isIncome ? normalizedAmount : -normalizedAmount

        let context = YuTrackModelContainer.shared.mainContext
        var categories = try fetchOrSeedFinanceCategories(in: context)
        if !categories.contains(where: { $0.name.localizedCaseInsensitiveCompare(trimmedCategory) == .orderedSame }) {
            let nextSortOrder = (categories.map(\.sortOrder).max() ?? 0) + 1
            let newCategory = TransactionCategory(name: trimmedCategory, emoji: "💰", sortOrder: nextSortOrder)
            context.insert(newCategory)
            categories.append(newCategory)
        }

        context.insert(
            Transaction(
                title: trimmedDescription,
                amount: signedAmount,
                date: Date(),
                category: trimmedCategory
            )
        )
        try context.save()

        let formattedAmount = normalizedAmount.formatted(.currency(code: Locale.current.currency?.identifier ?? "EUR"))
        let typeText = isIncome ? String(localized: "Einnahme") : String(localized: "Ausgabe")
        return .result(dialog: IntentDialog("\(trimmedDescription) wurde als \(typeText) mit \(formattedAmount) in \(trimmedCategory) gespeichert."))
    }

    enum IntentError: Swift.Error, CustomLocalizedStringResourceConvertible {
        case emptyDescription
        case emptyCategory
        case invalidAmount

        var localizedStringResource: LocalizedStringResource {
            switch self {
            case .emptyDescription: "Die Beschreibung darf nicht leer sein."
            case .emptyCategory: "Die Kategorie darf nicht leer sein."
            case .invalidAmount: "Der Wert muss ungleich 0 sein."
            }
        }
    }
}

// Der Weg fuer die Kurzbefehle-Automation "Transaktion": sie feuert bei jeder Apple-Pay-Zahlung
// und reicht Haendler, Betrag (als Text) und Karte herein. Anders als `AddFinanceTransactionIntent`
// verlangt dieser Intent keine Kategorie -- die kommt aus der gelernten Haendlerregel oder der
// Historie desselben Haendlers, sonst aus "Sonstiges" -- und die Buchung steht danach als
// "zu prüfen" in den Finanzen. Ein Kauf am Terminal ist eine Ausgabe; ein negativer Betrag
// (Erstattung) wird zur Einnahme.
@available(iOS 17.0, *)
struct AddWalletTransactionIntent: AppIntent {
    static var title: LocalizedStringResource = "Zahlung aus Wallet buchen"
    static var description = IntentDescription("Legt aus einer Apple-Pay-Zahlung eine Buchung an. Für die Automation „Transaktion“ in Kurzbefehle: Händler und Betrag aus der Transaktion übergeben, die Kategorie merkt sich YuTrack je Händler.")
    static var openAppWhenRun: Bool = false

    @Parameter(title: "Händler", requestValueDialog: "Bei welchem Händler wurde gezahlt?")
    var merchant: String

    @Parameter(title: "Betrag", requestValueDialog: "Welcher Betrag wurde gezahlt?")
    var amountText: String

    @Parameter(title: "Karte", default: nil)
    var card: String?

    @Parameter(title: "Zeitpunkt", default: nil)
    var date: Date?

    static var parameterSummary: some ParameterSummary {
        Summary("\(\.$amountText) bei \(\.$merchant) buchen") {
            \.$card
            \.$date
        }
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        try PaidFeatureGate.requireEntitlement()

        let title = WalletMerchantTitle.clean(merchant)
        guard !title.isEmpty else { throw IntentError.emptyMerchant }
        guard let parsed = WalletAmountParser.parse(amountText) else { throw IntentError.unreadableAmount(amountText) }

        let bookedAt = date ?? Date()
        let signedAmount = parsed.isNegative ? parsed.amount : -parsed.amount

        let context = YuTrackModelContainer.shared.mainContext
        let categories = try fetchOrSeedFinanceCategories(in: context)
        let categoryNames = categories.map(\.name)

        let since = bookedAt.addingTimeInterval(-400 * 24 * 60 * 60)
        let history = try context.fetch(FetchDescriptor<Transaction>(
            predicate: #Predicate { $0.date >= since },
            sortBy: [SortDescriptor(\.date, order: .reverse)]
        ))

        if WalletMerchantResolver.isDuplicate(
            merchant: title, amount: signedAmount, date: bookedAt,
            previous: history.map { (title: $0.title, amount: $0.amount, date: $0.date) }
        ) {
            return .result(dialog: IntentDialog("\(title) ist schon gebucht."))
        }

        let rules = try context.fetch(FetchDescriptor<ReceiptMerchantRule>()).map {
            WalletMerchantResolver.Rule(key: $0.normalizedMerchant, category: $0.categoryName, isConfirmed: $0.isConfirmed, updatedAt: $0.updatedAt)
        }
        // Erst, was der Nutzer gelehrt hat; dann, was er bei diesem Haendler schon einmal gebucht
        // hat; dann die Vermutung aus Haendlerwissen, Modell und Aehnlichkeit. "Sonstiges" erst,
        // wenn es sonst nichts gibt -- eine Vermutung kostet denselben Tipp, eine richtige spart ihn.
        let fallback = WalletMerchantResolver.fallbackCategory(from: categoryNames)
        let category: String
        if let learned = WalletMerchantResolver.category(fromRules: rules, key: ReceiptParser.merchantKey(title), availableCategories: categoryNames) {
            category = learned
        } else if let seen = WalletMerchantResolver.category(
            forMerchant: title,
            previous: history.map { WalletMerchantResolver.Previous(title: $0.title, category: $0.category, date: $0.date) },
            availableCategories: categoryNames,
            fallback: nil
        ) {
            category = seen
        } else if let guessed = await WalletMerchantClassifier.classify(merchant: title, categoryNames: categoryNames, fallback: fallback) {
            category = guessed
        } else {
            category = fallback ?? ""
        }
        guard !category.isEmpty else { throw IntentError.noCategories }

        let transaction = Transaction(title: title, amount: signedAmount, date: bookedAt, category: category)
        var tags = [WalletTransactionTag.name]
        if let card = card?.trimmingCharacters(in: .whitespacesAndNewlines), !card.isEmpty {
            tags.append(card)
        }
        transaction.tags = tags
        transaction.needsReview = true
        context.insert(transaction)
        try context.save()

        Task { await FinanceSyncEngine.shared.pushLocalChanges(in: context) }

        let formattedAmount = parsed.amount.formatted(.currency(code: Locale.current.currency?.identifier ?? "EUR"))
        return .result(dialog: IntentDialog("\(formattedAmount) bei \(title) in \(category) gebucht."))
    }

    enum IntentError: Swift.Error, CustomLocalizedStringResourceConvertible {
        case emptyMerchant
        case unreadableAmount(String)
        case noCategories

        var localizedStringResource: LocalizedStringResource {
            switch self {
            case .emptyMerchant: "Der Händler darf nicht leer sein."
            case let .unreadableAmount(text): "„\(text)“ ist kein Betrag."
            case .noCategories: "Es gibt keine Finanzkategorie, in die die Buchung passen könnte."
            }
        }
    }
}

// Das Schlagwort, das jede Buchung aus der Wallet-Automation traegt -- so lassen sie sich
// filtern und in Budgets zaehlen, und es reist mit dem Abgleich auf die anderen Geraete.
nonisolated enum WalletTransactionTag {
    static let name = "Wallet"
}

@available(iOS 17.0, *)
struct GetFinanceCategoriesIntent: AppIntent {
    static var title: LocalizedStringResource = "Finanzkategorien abrufen"
    static var description = IntentDescription("Gibt alle Finanzkategorien als Liste zurück.")
    static var openAppWhenRun: Bool = false

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<[String]> & ProvidesDialog {
        try PaidFeatureGate.requireEntitlement()

        let context = YuTrackModelContainer.shared.mainContext
        let categories = try fetchOrSeedFinanceCategories(in: context)
        let names = categories.map(\.name)
        return .result(
            value: names,
            dialog: IntentDialog(names.isEmpty ? "Keine Kategorien vorhanden." : "\(names.count) Kategorien gefunden.")
        )
    }
}

@available(iOS 17.0, *)
struct FinanceCategoryOptionsProvider: DynamicOptionsProvider {
    // Auch hier: die Kategorien sind Finanzdaten, und die Auswahlliste eines Kurzbefehls zeigt sie
    // sonst, ohne dass der Intent je laufen muss.
    @MainActor
    func results() async throws -> [String] {
        guard !ProEntitlement.current.blocksPaidFeatures else { return [] }
        return try fetchOrSeedFinanceCategories(in: YuTrackModelContainer.shared.mainContext).map(\.name)
    }
}

@MainActor
private func fetchOrSeedFinanceCategories(in context: ModelContext) throws -> [TransactionCategory] {
    var categories = try context.fetch(
        FetchDescriptor<TransactionCategory>(sortBy: [SortDescriptor(\.sortOrder)])
    )
    guard categories.isEmpty else { return categories }

    let defaults = [
        TransactionCategory(name: "Lebensmittel", emoji: "🛒", sortOrder: 0),
        TransactionCategory(name: "Miete", emoji: "🏠", sortOrder: 1),
        TransactionCategory(name: "Freizeit", emoji: "🎭", sortOrder: 2),
        TransactionCategory(name: "Gehalt", emoji: "💰", sortOrder: 3),
        TransactionCategory(name: "Transport", emoji: "🚗", sortOrder: 4),
        TransactionCategory(name: "Sonstiges", emoji: "📦", sortOrder: 5)
    ]

    for category in defaults {
        context.insert(category)
    }
    try context.save()
    categories = defaults
    return categories
}
