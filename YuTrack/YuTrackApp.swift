//
//  YuTrackApp.swift
//  YuTrack
//
//  Created by Paul Simon on 05.06.26.
//

import SwiftUI
import SwiftData
import AppIntents

@main
struct YuTrackApp: App {
    var sharedModelContainer: ModelContainer = YuTrackModelContainer.shared

    init() {
        if #available(iOS 17.0, *) {
            YuTrackAppShortcuts.updateAppShortcutParameters()
        }
        ShoppingDataMigrations.runIfNeeded(in: YuTrackModelContainer.shared.mainContext)
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
        }
        .modelContainer(sharedModelContainer)
    }
}

enum YuTrackModelContainer {
    static let shared: ModelContainer = {
        let schema = Schema([
            Transaction.self,
            RecurringTransaction.self,
            FoodLog.self,
            FoodIconRule.self,
            FoodLogDayStatus.self,
            DailyCalorieTargetLog.self,
            CustomFoodRecipe.self,
            ShoppingLayout.self,
            ShoppingList.self,
            ShoppingCategory.self,
            ShoppingListItem.self,
            ShoppingCategoryRule.self,
            WeightLog.self,
            UserSettings.self,
            TransactionCategory.self,
            FoodServingRule.self
        ])
        let modelConfiguration = ModelConfiguration(
            schema: schema,
            isStoredInMemoryOnly: false
            // Um iCloud/CloudKit spaeter zu aktivieren:
            // 1. iCloud Capability in Xcode hinzufügen
            // 2. cloudKitDatabase: .private("iCloud.Paul-Simon.YuTrack") hier wieder einfuegen
        )

        do {
            return try ModelContainer(for: schema, configurations: [modelConfiguration])
        } catch {
            fatalError("Could not create ModelContainer: \(error)")
        }
    }()
}
