import Foundation
import SwiftData

// Ein geloeschter Essens-Eintrag, eingefroren -- dasselbe Muster wie `FinanceTrashEntry`: an
// `FoodLog` haengen Tagesziele, Statistiken, Health-Export und der Abgleich; eine Zeile mit
// `deletedAt` muesste ueberall herausgefiltert werden, ein Schnappschuss nicht. Zurueckholen
// legt den Eintrag mit derselben Kennung wieder an, der Abgleich hebt den Grabstein auf.
@Model
final class NutritionTrashEntry {
    var id: UUID = UUID()
    var name: String = ""
    var calories: Int = 0
    var date: Date = Date()
    var icon: String?
    var deletedAt: Date = Date()
    @Attribute(.externalStorage) var payload: Data?

    init(id: UUID, name: String, calories: Int, date: Date, icon: String?, payload: Data, deletedAt: Date = Date()) {
        self.id = id
        self.name = name
        self.calories = calories
        self.date = date
        self.icon = icon
        self.payload = payload
        self.deletedAt = deletedAt
    }
}

nonisolated struct NutritionTrashSnapshot: Codable, Sendable {
    var id: UUID
    var name: String
    var calories: Int
    var date: Date
    var barcode: String?
    var servingDescription: String?
    var proteinGrams: Double?
    var fatGrams: Double?
    var carbohydrateGrams: Double?
    var icon: String?
}

@MainActor
enum NutritionTrash {
    static func moveToTrash(_ log: FoodLog, in context: ModelContext, now: Date = Date()) {
        let snapshot = NutritionTrashSnapshot(
            id: log.id, name: log.name, calories: log.calories, date: log.date,
            barcode: log.barcode, servingDescription: log.servingDescription,
            proteinGrams: log.proteinGrams, fatGrams: log.fatGrams, carbohydrateGrams: log.carbohydrateGrams,
            icon: log.icon
        )
        guard let payload = try? JSONEncoder().encode(snapshot) else { return }
        context.insert(NutritionTrashEntry(
            id: log.id, name: log.name, calories: log.calories, date: log.date, icon: log.icon,
            payload: payload, deletedAt: now
        ))
        context.delete(log)
    }

    @discardableResult
    static func restore(_ entry: NutritionTrashEntry, in context: ModelContext) -> Bool {
        guard let payload = entry.payload,
              let snapshot = try? JSONDecoder().decode(NutritionTrashSnapshot.self, from: payload)
        else { return false }

        let log = FoodLog(
            name: snapshot.name, calories: snapshot.calories, date: snapshot.date,
            barcode: snapshot.barcode, servingDescription: snapshot.servingDescription,
            proteinGrams: snapshot.proteinGrams, fatGrams: snapshot.fatGrams,
            carbohydrateGrams: snapshot.carbohydrateGrams, icon: snapshot.icon
        )
        log.id = snapshot.id
        context.insert(log)
        context.delete(entry)
        return true
    }

    @discardableResult
    static func purgeExpired(in context: ModelContext, now: Date = Date()) -> Int {
        let entries = (try? context.fetch(FetchDescriptor<NutritionTrashEntry>())) ?? []
        let expired = entries.filter { RecentlyDeletedPolicy.isExpired(deletedAt: $0.deletedAt, now: now) }
        for entry in expired {
            context.delete(entry)
        }
        if !expired.isEmpty {
            try? context.save()
        }
        return expired.count
    }
}
