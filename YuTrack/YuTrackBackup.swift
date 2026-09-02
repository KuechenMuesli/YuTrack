import Foundation
import SwiftData

nonisolated struct YuTrackBackupSummary: Sendable {
    let fileName: String
    let byteCount: Int
    let countsByEntity: [String: Int]

    var totalRecords: Int {
        countsByEntity.values.reduce(0, +)
    }

    var report: String {
        countsByEntity
            .sorted { $0.key < $1.key }
            .map { "\($0.key): \($0.value)" }
            .joined(separator: "\n")
    }
}

enum YuTrackBackupError: LocalizedError {
    case encodingFailed
    case writeFailed(String)

    var errorDescription: String? {
        switch self {
        case .encodingFailed:
            String(localized: "Die Sicherung konnte nicht kodiert werden.")
        case .writeFailed(let reason):
            String(localized: "Die Sicherung konnte nicht geschrieben werden: \(reason)")
        }
    }
}

enum YuTrackBackupBuilder {
    static let formatVersion = 1

    static func write(from context: ModelContext) throws -> (url: URL, summary: YuTrackBackupSummary) {
        var counts: [String: Int] = [:]

        func fetch<T: PersistentModel>(_ type: T.Type, _ label: String) -> [T] {
            let records = (try? context.fetch(FetchDescriptor<T>())) ?? []
            counts[label] = records.count
            return records
        }

        let archive = YuTrackArchive(
            formatVersion: formatVersion,
            exportedAt: Date(),
            transactions: fetch(Transaction.self, String(localized: "Buchungen")).map(TransactionRecord.init),
            transactionAttachments: fetch(TransactionAttachment.self, String(localized: "Anhänge")).map(AttachmentRecord.init),
            transactionCategories: fetch(TransactionCategory.self, String(localized: "Finanzkategorien")).map(TransactionCategoryRecord.init),
            recurringTransactions: fetch(RecurringTransaction.self, String(localized: "Wiederkehrende Buchungen")).map(RecurringTransactionRecord.init),
            foodLogs: fetch(FoodLog.self, String(localized: "Mahlzeiten")).map(FoodLogRecord.init),
            foodIconRules: fetch(FoodIconRule.self, String(localized: "Icon-Regeln")).map(FoodIconRuleRecord.init),
            foodServingRules: fetch(FoodServingRule.self, String(localized: "Portions-Regeln")).map(FoodServingRuleRecord.init),
            foodLogDayStatuses: fetch(FoodLogDayStatus.self, String(localized: "Tagesstatus")).map(FoodLogDayStatusRecord.init),
            customFoodRecipes: fetch(CustomFoodRecipe.self, String(localized: "Rezepte")).map(CustomFoodRecipeRecord.init),
            dailyCalorieTargets: fetch(DailyCalorieTargetLog.self, String(localized: "Kalorienziele")).map(DailyCalorieTargetRecord.init),
            weightLogs: fetch(WeightLog.self, String(localized: "Gewicht")).map(WeightLogRecord.init),
            shoppingLayouts: fetch(ShoppingLayout.self, String(localized: "Layouts")).map(ShoppingLayoutRecord.init),
            shoppingCategories: fetch(ShoppingCategory.self, String(localized: "Einkaufskategorien")).map(ShoppingCategoryRecord.init),
            shoppingLists: fetch(ShoppingList.self, String(localized: "Listen")).map(ShoppingListRecord.init),
            shoppingListItems: fetch(ShoppingListItem.self, String(localized: "Artikel")).map(ShoppingListItemRecord.init),
            shoppingCategoryRules: fetch(ShoppingCategoryRule.self, String(localized: "Gelernte Regeln")).map(ShoppingCategoryRuleRecord.init),
            userSettings: fetch(UserSettings.self, String(localized: "Einstellungen")).map(UserSettingsRecord.init)
        )

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601

        guard let data = try? encoder.encode(archive) else {
            throw YuTrackBackupError.encodingFailed
        }

        let fileName = "YuTrack-Sicherung-\(fileStamp()).json"
        let url = FileManager.default.temporaryDirectory.appending(path: fileName)

        do {
            try data.write(to: url, options: .atomic)
        } catch {
            throw YuTrackBackupError.writeFailed(error.localizedDescription)
        }

        return (
            url,
            YuTrackBackupSummary(fileName: fileName, byteCount: data.count, countsByEntity: counts)
        )
    }

    private static func fileStamp() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd-HHmm"
        return formatter.string(from: Date())
    }
}

private struct YuTrackArchive: Encodable {
    let formatVersion: Int
    let exportedAt: Date
    let transactions: [TransactionRecord]
    let transactionAttachments: [AttachmentRecord]
    let transactionCategories: [TransactionCategoryRecord]
    let recurringTransactions: [RecurringTransactionRecord]
    let foodLogs: [FoodLogRecord]
    let foodIconRules: [FoodIconRuleRecord]
    let foodServingRules: [FoodServingRuleRecord]
    let foodLogDayStatuses: [FoodLogDayStatusRecord]
    let customFoodRecipes: [CustomFoodRecipeRecord]
    let dailyCalorieTargets: [DailyCalorieTargetRecord]
    let weightLogs: [WeightLogRecord]
    let shoppingLayouts: [ShoppingLayoutRecord]
    let shoppingCategories: [ShoppingCategoryRecord]
    let shoppingLists: [ShoppingListRecord]
    let shoppingListItems: [ShoppingListItemRecord]
    let shoppingCategoryRules: [ShoppingCategoryRuleRecord]
    let userSettings: [UserSettingsRecord]
}

private struct TransactionRecord: Encodable {
    let id: UUID
    let title: String
    let amount: Double
    let date: Date
    let category: String
    let recurrenceID: UUID?
    let notes: String

    init(_ model: Transaction) {
        id = model.id
        title = model.title
        amount = model.amount
        date = model.date
        category = model.category
        recurrenceID = model.recurrenceID
        notes = model.notes
    }
}

private struct AttachmentRecord: Encodable {
    let id: UUID
    let transactionID: UUID?
    let fileName: String
    let typeIdentifier: String
    let createdAt: Date
    let base64Data: String?

    init(_ model: TransactionAttachment) {
        id = model.id
        transactionID = model.transaction?.id
        fileName = model.fileName
        typeIdentifier = model.typeIdentifier
        createdAt = model.createdAt
        base64Data = model.data?.base64EncodedString()
    }
}

private struct TransactionCategoryRecord: Encodable {
    let id: UUID
    let name: String
    let emoji: String
    let sortOrder: Int

    init(_ model: TransactionCategory) {
        id = model.id
        name = model.name
        emoji = model.emoji
        sortOrder = model.sortOrder
    }
}

private struct RecurringTransactionRecord: Encodable {
    let id: UUID
    let title: String
    let amount: Double
    let category: String
    let startDate: Date
    let intervalValue: Int
    let intervalUnitRawValue: String
    let isActive: Bool
    let reminderLeadTimeMinutes: Int?
    let createdAt: Date

    init(_ model: RecurringTransaction) {
        id = model.id
        title = model.title
        amount = model.amount
        category = model.category
        startDate = model.startDate
        intervalValue = model.intervalValue
        intervalUnitRawValue = model.intervalUnitRawValue
        isActive = model.isActive
        reminderLeadTimeMinutes = model.reminderLeadTimeMinutes
        createdAt = model.createdAt
    }
}

private struct FoodLogRecord: Encodable {
    let id: UUID
    let name: String
    let calories: Int
    let date: Date
    let barcode: String?
    let servingDescription: String?
    let proteinGrams: Double?
    let fatGrams: Double?
    let carbohydrateGrams: Double?
    let icon: String?

    init(_ model: FoodLog) {
        id = model.id
        name = model.name
        calories = model.calories
        date = model.date
        barcode = model.barcode
        servingDescription = model.servingDescription
        proteinGrams = model.proteinGrams
        fatGrams = model.fatGrams
        carbohydrateGrams = model.carbohydrateGrams
        icon = model.icon
    }
}

private struct FoodIconRuleRecord: Encodable {
    let id: UUID
    let key: String
    let icon: String
    let productName: String
    let barcode: String?
    let updatedAt: Date

    init(_ model: FoodIconRule) {
        id = model.id
        key = model.key
        icon = model.icon
        productName = model.productName
        barcode = model.barcode
        updatedAt = model.updatedAt
    }
}

private struct FoodServingRuleRecord: Encodable {
    let id: UUID
    let key: String
    let title: String
    let defaultQuantity: Double
    let unit: String
    let gramEquivalent: Double?
    let updatedAt: Date

    init(_ model: FoodServingRule) {
        id = model.id
        key = model.key
        title = model.title
        defaultQuantity = model.defaultQuantity
        unit = model.unit
        gramEquivalent = model.gramEquivalent
        updatedAt = model.updatedAt
    }
}

private struct FoodLogDayStatusRecord: Encodable {
    let id: UUID
    let date: Date
    let isComplete: Bool

    init(_ model: FoodLogDayStatus) {
        id = model.id
        date = model.date
        isComplete = model.isComplete
    }
}

private struct CustomFoodRecipeRecord: Encodable {
    let id: UUID
    let name: String
    let unitName: String
    let calories: Int
    let proteinGrams: Double?
    let fatGrams: Double?
    let carbohydrateGrams: Double?
    let ingredientsJSON: String?
    let createdAt: Date

    init(_ model: CustomFoodRecipe) {
        id = model.id
        name = model.name
        unitName = model.unitName
        calories = model.calories
        proteinGrams = model.proteinGrams
        fatGrams = model.fatGrams
        carbohydrateGrams = model.carbohydrateGrams
        ingredientsJSON = model.ingredientsJSON
        createdAt = model.createdAt
    }
}

private struct DailyCalorieTargetRecord: Encodable {
    let id: UUID
    let dayKey: Int64
    let date: Date
    let calories: Int
    let createdAt: Date
    let updatedAt: Date

    init(_ model: DailyCalorieTargetLog) {
        id = model.id
        dayKey = model.dayKey
        date = model.date
        calories = model.calories
        createdAt = model.createdAt
        updatedAt = model.updatedAt
    }
}

private struct WeightLogRecord: Encodable {
    let id: UUID
    let weightKilograms: Double
    let date: Date
    let source: String

    init(_ model: WeightLog) {
        id = model.id
        weightKilograms = model.weightKilograms
        date = model.date
        source = model.source
    }
}

private struct ShoppingLayoutRecord: Encodable {
    let id: UUID
    let name: String
    let createdAt: Date

    init(_ model: ShoppingLayout) {
        id = model.id
        name = model.name
        createdAt = model.createdAt
    }
}

private struct ShoppingCategoryRecord: Encodable {
    let id: UUID
    let layoutID: UUID?
    let name: String
    let sortOrder: Int
    let createdAt: Date

    init(_ model: ShoppingCategory) {
        id = model.id
        layoutID = model.layout?.id
        name = model.name
        sortOrder = model.sortOrder
        createdAt = model.createdAt
    }
}

private struct ShoppingListRecord: Encodable {
    let id: UUID
    let layoutID: UUID?
    let name: String
    let createdAt: Date

    init(_ model: ShoppingList) {
        id = model.id
        layoutID = model.layout?.id
        name = model.name
        createdAt = model.createdAt
    }
}

private struct ShoppingListItemRecord: Encodable {
    let id: UUID
    let listID: UUID?
    let name: String
    let quantity: Double
    let unit: String
    let categoryName: String
    let isCompleted: Bool
    let createdAt: Date

    init(_ model: ShoppingListItem) {
        id = model.id
        listID = model.list?.id
        name = model.name
        quantity = model.quantity
        unit = model.unit
        categoryName = model.categoryName
        isCompleted = model.isCompleted
        createdAt = model.createdAt
    }
}

private struct ShoppingCategoryRuleRecord: Encodable {
    let id: UUID
    let layoutID: UUID?
    let normalizedItemName: String
    let displayName: String
    let categoryName: String
    let preferredUnit: String
    let preferredQuantity: Double
    let usageCount: Int
    let updatedAt: Date

    init(_ model: ShoppingCategoryRule) {
        id = model.id
        layoutID = model.layout?.id
        normalizedItemName = model.normalizedItemName
        displayName = model.displayName
        categoryName = model.categoryName
        preferredUnit = model.preferredUnit
        preferredQuantity = model.preferredQuantity
        usageCount = model.usageCount
        updatedAt = model.updatedAt
    }
}

private struct UserSettingsRecord: Encodable {
    let id: String
    let targetWeightKilograms: Double
    let heightCentimeters: Double
    let ageYears: Int
    let profileSex: String
    let activityFactor: Double
    let appearance: String
    let theme: String
    let measurementSystem: String
    let dateDisplayFormat: String

    init(_ model: UserSettings) {
        id = model.id
        targetWeightKilograms = model.targetWeightKilograms
        heightCentimeters = model.heightCentimeters
        ageYears = model.ageYears
        profileSex = model.profileSex
        activityFactor = model.activityFactor
        appearance = model.appearance.rawValue
        theme = model.theme.rawValue
        measurementSystem = model.measurementSystem.rawValue
        dateDisplayFormat = model.dateDisplayFormat.rawValue
    }
}
