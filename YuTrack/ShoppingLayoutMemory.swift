import Foundation
import SwiftData

// Was ein Layout ueber einen Artikel schon weiss. Die Zuordnung gehoert zum Layout und nicht zum
// Artikel: derselbe Artikel liegt bei Rewe unter "Getraenke" und bei Netto unter "Fluessigkeiten".
//
// Rein und ohne SwiftData, damit sich isoliert pruefen laesst, was ein Wechsel hin und zurueck
// ergibt -- genau daran haengt, ob eine einmal getroffene Zuordnung haelt.
nonisolated enum ShoppingLayoutMemory {
    struct Rule: Equatable {
        let normalizedItemName: String
        let categoryName: String
        let updatedAt: Date

        init(normalizedItemName: String, categoryName: String, updatedAt: Date) {
            self.normalizedItemName = normalizedItemName
            self.categoryName = categoryName
            self.updatedAt = updatedAt
        }
    }

    // Die zuletzt geschriebene Regel gewinnt, und nur eine, deren Kategorie es im Layout noch
    // gibt: eine geloeschte oder umbenannte Kategorie waere ein Name, unter dem nichts erscheint.
    static func categoryName(
        forNormalized normalizedItemName: String,
        availableCategories: [String],
        rules: [Rule]
    ) -> String? {
        guard !normalizedItemName.isEmpty else { return nil }

        let available = Set(availableCategories)
        return rules
            .filter { $0.normalizedItemName == normalizedItemName && available.contains($0.categoryName) }
            .max { $0.updatedAt < $1.updatedAt }?
            .categoryName
    }

    // Gemerkt wird **jede** Einordnung, nicht nur eine, bei der sich das Modell sicher war: sonst
    // faengt jeder Layoutwechsel wieder von vorn an und faellt womoeglich anders aus als beim
    // letzten Mal. Ausgenommen ist allein der Rueckfall -- "weiss ich nicht" ist keine Zuordnung,
    // und festgeschrieben verhinderte er jede spaetere bessere. Eine Zuordnung von Hand geht nicht
    // durch diese Pruefung: die zaehlt immer, auch auf "Sonstiges".
    static func shouldRemember(_ categoryName: String, fallbackName: String) -> Bool {
        !categoryName.isEmpty && categoryName != fallbackName
    }
}

@MainActor
enum ShoppingCategoryRuleStore {
    static func rules(of layout: ShoppingLayout, in context: ModelContext) -> [ShoppingCategoryRule] {
        ((try? context.fetch(
            FetchDescriptor<ShoppingCategoryRule>(sortBy: [SortDescriptor(\.updatedAt, order: .reverse)])
        )) ?? []).filter { $0.layout?.id == layout.id }
    }

    static func learnedCategoryName(
        for itemName: String,
        availableCategories: [String],
        rules: [ShoppingCategoryRule]
    ) -> String? {
        ShoppingLayoutMemory.categoryName(
            forNormalized: ShoppingCategoryDefaults.normalized(itemName),
            availableCategories: availableCategories,
            rules: rules.map {
                ShoppingLayoutMemory.Rule(
                    normalizedItemName: $0.normalizedItemName,
                    categoryName: $0.categoryName,
                    updatedAt: $0.updatedAt
                )
            }
        )
    }

    // Aktualisieren statt einfuegen: zwei Regeln fuer dasselbe Layout und denselben Artikel
    // widersprechen sich, und beim Nachschlagen gewinnt dann die zufaellig neuere. Genau daran lag
    // es, dass ein von Hand einsortierter Artikel nach einem Layoutwechsel wieder woanders lag.
    //
    // Gesucht wird ueber einen frischen `fetch` und nicht ueber ein `@Query`: eine Regel, die
    // wenige Augenblicke vorher eingefuegt wurde, steht dort noch nicht -- und genau dann entstuende
    // das Doppel, das dieser Weg verhindern soll.
    static func remember(
        categoryName: String,
        itemName: String,
        layout: ShoppingLayout,
        in context: ModelContext
    ) {
        let normalizedName = ShoppingCategoryDefaults.normalized(itemName)
        guard !normalizedName.isEmpty, !categoryName.isEmpty else { return }

        let displayName = itemName.trimmingCharacters(in: .whitespacesAndNewlines)
        let existing = ((try? context.fetch(FetchDescriptor<ShoppingCategoryRule>())) ?? [])
            .filter { $0.layout?.id == layout.id && $0.normalizedItemName == normalizedName }

        guard let rule = existing.max(by: { $0.updatedAt < $1.updatedAt }) else {
            context.insert(
                ShoppingCategoryRule(
                    normalizedItemName: normalizedName,
                    displayName: displayName,
                    categoryName: categoryName,
                    layout: layout
                )
            )
            return
        }

        for duplicate in existing where duplicate !== rule {
            context.delete(duplicate)
        }

        guard rule.categoryName != categoryName || rule.displayName != displayName else { return }
        rule.categoryName = categoryName
        rule.displayName = displayName
        rule.updatedAt = Date()
    }
}
