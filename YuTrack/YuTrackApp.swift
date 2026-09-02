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
    @UIApplicationDelegateAdaptor(YuTrackAppDelegate.self) private var appDelegate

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
            TransactionAttachment.self,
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
            ReceiptMerchantRule.self,
            FoodServingRule.self
        ])
        do {
            return try ModelContainer(for: schema, configurations: [configuration(for: schema)])
        } catch {
            fatalError("Could not create ModelContainer: \(error)")
        }
    }()

    static let appGroupIdentifier = "group.Paul-Simon.YuTrack"

    static var sharedStoreURL: URL? {
        FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: appGroupIdentifier)?
            .appending(path: "YuTrack.store")
    }

    static var isRunningInExtension: Bool {
        Bundle.main.bundleURL.pathExtension == "appex"
    }

    private static func configuration(for schema: Schema) -> ModelConfiguration {
        // Um iCloud/CloudKit spaeter zu aktivieren:
        // 1. iCloud Capability in Xcode hinzufügen
        // 2. cloudKitDatabase: .private("iCloud.Paul-Simon.YuTrack") hier wieder einfuegen
        //
        // Der Pfad steht ausgeschrieben, weil `groupContainer: .automatic` seit der
        // App-Group-Berechtigung in den Gruppen-Container aufloest statt nach
        // Application Support -- und damit am vorhandenen Store vorbeizeigt.
        let localURL = localStoreURL
        reportStoreLocations(local: localURL)
        return ModelConfiguration(schema: schema, url: localURL)
    }

    static var localStoreURL: URL {
        URL.applicationSupportDirectory.appending(path: "default.store")
    }

    private static func reportStoreLocations(local: URL) {
        print("[YuTrack] Lokaler Store:  \(describe(local))")
        print("[YuTrack] Gruppen-Store:  \(sharedStoreURL.map(describe) ?? "Gruppe nicht verfuegbar")")
    }

    private static func describe(_ url: URL) -> String {
        let path = url.path(percentEncoded: false)
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: path),
              let size = attributes[.size] as? Int else {
            return "fehlt  <- \(path)"
        }
        return "\(size) Bytes  <- \(path)"
    }
}
