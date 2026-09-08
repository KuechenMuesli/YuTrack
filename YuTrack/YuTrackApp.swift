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
        // Vor allem anderen: der Einkauf muss in seinem neuen Speicher stehen, bevor irgendeine
        // Ansicht ihn liest -- sonst sieht der Nutzer einmal eine leere App.
        ShoppingStoreMigration.runIfNeeded(into: YuTrackModelContainer.shared)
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
    // Der Einkauf gleicht ueber das Konto ab, nicht mehr ueber iCloud. Weil CloudKit an der
    // *Konfiguration* haengt und nicht am einzelnen Modell, braucht es dafuer zwei: eine mit
    // iCloud fuer Finanzen und Kalorien, eine rein lokale fuer den Einkauf. Ziel ist, dass auch
    // die erste verschwindet, sobald Finanzen und Kalorien ihren eigenen Abgleich haben.
    static let shoppingModels: [any PersistentModel.Type] = [
        ShoppingLayout.self,
        ShoppingList.self,
        ShoppingCategory.self,
        ShoppingListItem.self,
        ShoppingCategoryRule.self,
        ShoppingPurchaseEvent.self
    ]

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
            ShoppingPurchaseEvent.self,
            WeightLog.self,
            UserSettings.self,
            TransactionCategory.self,
            ReceiptMerchantRule.self,
            FoodServingRule.self,
            FinanceBudget.self
        ])
        do {
            return try ModelContainer(for: schema, configurations: configurations(syncsWithCloud: true))
        } catch {
            // Ohne Rueckfall bliebe die App beim Start stehen -- etwa wenn kein iCloud-Account
            // angemeldet ist oder das Schema die CloudKit-Pruefung nicht besteht. Lieber lokal
            // weiterarbeiten als gar nicht starten; die Daten bleiben dieselben, nur ohne Abgleich.
            print("[YuTrack] iCloud-Abgleich nicht moeglich, weiter ohne Sync: \(error)")
            do {
                return try ModelContainer(for: schema, configurations: configurations(syncsWithCloud: false))
            } catch {
                fatalError("Could not create ModelContainer: \(error)")
            }
        }
    }()

    static let cloudKitContainerIdentifier = "iCloud.Paul-Simon.YuTrack"

    // Geteilte Listen liegen in einem EIGENEN Container. NSPersistentCloudKitContainer -- der
    // Unterbau von SwiftData -- holt Datenbank-Aenderungen fuer *alle* Zonen seiner privaten
    // Datenbank und versucht auch fremde zu importieren. Lagen unsere Freigabe-Zonen daneben,
    // scheiterte der Import ("Zone Not Found"), und der Spiegel setzte sich komplett zurueck
    // ('ZoneDeleted') -- was ohne @Attribute(.unique) Listen und Artikel verdoppelt.
    static let sharingCloudKitContainerIdentifier = "iCloud.Paul-Simon.YuTrack.Sharing"

    static let appGroupIdentifier = "group.Paul-Simon.YuTrack"

    static var sharedStoreURL: URL? {
        FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: appGroupIdentifier)?
            .appending(path: "YuTrack.store")
    }

    static var isRunningInExtension: Bool {
        Bundle.main.bundleURL.pathExtension == "appex"
    }

    // Der Pfad steht ausgeschrieben, weil `groupContainer: .automatic` seit der
    // App-Group-Berechtigung in den Gruppen-Container aufloest statt nach
    // Application Support -- und damit am vorhandenen Store vorbeizeigt.
    private static func configurations(syncsWithCloud: Bool) -> [ModelConfiguration] {
        let localURL = localStoreURL
        reportStoreLocations(local: localURL)

        let shoppingConfiguration = ModelConfiguration(
            schema: Schema(shoppingModels),
            url: shoppingStoreURL,
            cloudKitDatabase: .none
        )

        // `.none` muss ausdruecklich stehen: ohne Angabe nimmt SwiftData `.automatic` und
        // schaltet CloudKit ein, sobald die iCloud-Berechtigung vorhanden ist -- dann waere der
        // Rueckfall keiner und die App startet gar nicht.
        let cloudConfiguration = ModelConfiguration(
            schema: Schema(cloudModels),
            url: localURL,
            cloudKitDatabase: syncsWithCloud ? .private(cloudKitContainerIdentifier) : .none
        )

        return [cloudConfiguration, shoppingConfiguration]
    }

    static let cloudModels: [any PersistentModel.Type] = [
        Transaction.self,
        TransactionAttachment.self,
        RecurringTransaction.self,
        FoodLog.self,
        FoodIconRule.self,
        FoodLogDayStatus.self,
        DailyCalorieTargetLog.self,
        CustomFoodRecipe.self,
        WeightLog.self,
        UserSettings.self,
        TransactionCategory.self,
        ReceiptMerchantRule.self,
        FoodServingRule.self,
        FinanceBudget.self
    ]

    // Der alte, gemeinsame Speicher. Er bleibt liegen: die Finanz- und Kalorienmodelle wohnen
    // weiterhin darin, und die Einkaufstabellen stehen unberuehrt daneben -- der Rueckfall,
    // falls beim Umzug etwas schiefgeht.
    static var legacyStoreURL: URL { localStoreURL }

    static var shoppingStoreURL: URL {
        URL.applicationSupportDirectory.appending(path: "shopping.store")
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
