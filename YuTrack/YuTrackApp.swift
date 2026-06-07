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
            FoodLog.self,
            CustomFoodRecipe.self,
            ShoppingCategory.self,
            ShoppingListItem.self,
            ShoppingCategoryRule.self,
            WeightLog.self
        ])
        let modelConfiguration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: false)

        do {
            return try ModelContainer(for: schema, configurations: [modelConfiguration])
        } catch {
            fatalError("Could not create ModelContainer: \(error)")
        }
    }()
}
