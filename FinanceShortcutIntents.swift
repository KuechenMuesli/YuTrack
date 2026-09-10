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
