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
        // Vor der ersten Speicherung: was danach gesichert wird, soll gezaehlt sein.
        LocalChangeLog.shared.start()
        // Vor allem anderen: der Einkauf muss in seinem neuen Speicher stehen, bevor irgendeine
        // Ansicht ihn liest -- sonst sieht der Nutzer einmal eine leere App.
        SettingsStoreMigration.runIfNeeded(into: YuTrackModelContainer.shared)
        ShoppingStoreMigration.runIfNeeded(into: YuTrackModelContainer.shared)
        FinanceStoreMigration.runIfNeeded(into: YuTrackModelContainer.shared)
        NutritionStoreMigration.runIfNeeded(into: YuTrackModelContainer.shared)
        ShoppingDataMigrations.runIfNeeded(in: YuTrackModelContainer.shared.mainContext)
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                // Jede Tastatur in der App geht mit einem Wisch nach unten zu -- ausnahmslos.
                // Der Wert wandert als Umgebung in jede Liste, jedes Formular und jedes Blatt.
                .scrollDismissesKeyboard(.interactively)
        }
        .modelContainer(sharedModelContainer)
    }
}

enum YuTrackModelContainer {
    // Der Einkauf gleicht ueber das Konto ab, nicht mehr ueber iCloud. Weil CloudKit an der
    // *Konfiguration* haengt und nicht am einzelnen Modell, braucht es dafuer zwei: eine mit
    // iCloud fuer Finanzen und Kalorien, eine rein lokale fuer den Einkauf. Ziel ist, dass auch
    // die erste verschwindet, sobald Finanzen und Kalorien ihren eigenen Abgleich haben.
    // Die Finanzen gleichen ueber das Konto ab und brauchen iCloud nicht mehr. `ReceiptMerchantRule`
    // bleibt vorerst drueben: die gelernten Bon-Zuordnungen traegt der Server noch nicht, und ohne
    // iCloud waeren sie ab sofort geraetegebunden.
    static let financeModels: [any PersistentModel.Type] = [
        Transaction.self,
        TransactionAttachment.self,
        TransactionCategory.self,
        RecurringTransaction.self,
        FinanceBudget.self,
        FinanceSavingsPot.self,
        FinanceSavingsPotTransfer.self,
        FinanceInvestment.self,
        FinanceInvestmentEntry.self,
        FinanceRecurringPlan.self,
        FinanceAccountState.self,
        FinanceGroup.self,
        FinanceGroupTransaction.self,
        FinanceGroupShare.self,
        FinanceGroupCategoryRule.self,
        FinanceGroupCategory.self,
        FinanceGroupAttachment.self,
        FinanceTrashEntry.self
    ]

    static let shoppingModels: [any PersistentModel.Type] = [
        ShoppingLayout.self,
        ShoppingList.self,
        ShoppingCategory.self,
        ShoppingListItem.self,
        ShoppingCategoryRule.self,
        ShoppingPurchaseEvent.self
    ]

    // Das Gesamtschema entsteht aus den beiden Teilmengen und wird nicht daneben gepflegt:
    // steht ein Modell in keiner der beiden, weiss SwiftData beim Einfuegen nicht, in welche Datei
    // es gehoert, und wirft "Can't assign an object to a store that does not contain the object's
    // entity" -- erst beim Anlegen, nicht beim Start.
    static var allModels: [any PersistentModel.Type] {
        cloudModels + financeModels + shoppingModels + nutritionModels
    }

    // Kein iCloud mehr, nirgends. Der letzte Speicher daran (`default.store`, Einstellungen und
    // Bon-Zuordnungen) liess sich mit dem Schema der geteilten Finanzen nicht mehr migrieren --
    // "UNIQUE constraint failed: ANSCKRECORDMETADATA" --, und die App kam gar nicht mehr hoch.
    // Er wird nicht mehr geoeffnet; was darin stand, holt `SettingsStoreMigration` einmalig per
    // SQLite herueber. Die Datei bleibt liegen.
    static let shared: ModelContainer = {
        let schema = Schema(allModels)
        do {
            return try ModelContainer(for: schema, configurations: configurations())
        } catch {
            fatalError("Could not create ModelContainer: \(error)")
        }
    }()

    static let cloudKitContainerIdentifier = "iCloud.Paul-Simon.YuTrack"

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
    private static func configurations() -> [ModelConfiguration] {
        reportStoreLocations(local: settingsStoreURL)

        // Benannt, weil SwiftData mit mehreren Speichern anhand der Konfiguration entscheidet,
        // wohin ein neu eingefuegtes Objekt gehoert.
        let shoppingConfiguration = ModelConfiguration(
            "shopping",
            schema: Schema(shoppingModels),
            url: shoppingStoreURL,
            cloudKitDatabase: .none
        )

        // `.none` muss ausdruecklich stehen: ohne Angabe nimmt SwiftData `.automatic` und
        // schaltet CloudKit ein, sobald die iCloud-Berechtigung vorhanden ist.
        let settingsConfiguration = ModelConfiguration(
            "settings",
            schema: Schema(cloudModels),
            url: settingsStoreURL,
            cloudKitDatabase: .none
        )

        let financeConfiguration = ModelConfiguration(
            "finance",
            schema: Schema(financeModels),
            url: financeStoreURL,
            cloudKitDatabase: .none
        )

        let nutritionConfiguration = ModelConfiguration(
            "nutrition",
            schema: Schema(nutritionModels),
            url: nutritionStoreURL,
            cloudKitDatabase: .none
        )

        return [settingsConfiguration, financeConfiguration, shoppingConfiguration, nutritionConfiguration]
    }

    static let nutritionModels: [any PersistentModel.Type] = [
        FoodLog.self,
        FoodIconRule.self,
        FoodLogDayStatus.self,
        DailyCalorieTargetLog.self,
        CustomFoodRecipe.self,
        WeightLog.self,
        FoodServingRule.self,
        NutritionTrashEntry.self
    ]

    // Die Einstellungen und die gelernten Bon-Zuordnungen. Sie hingen als letzte an iCloud; jetzt
    // sind sie geraetegebunden -- das Koerperprofil, Name und Bild reisen laengst ueber den Server.
    static let cloudModels: [any PersistentModel.Type] = [
        UserSettings.self,
        ReceiptMerchantRule.self
    ]

    // Der alte, gemeinsame Speicher. Er bleibt liegen: die Finanz- und Kalorienmodelle wohnen
    // weiterhin darin, und die Einkaufstabellen stehen unberuehrt daneben -- der Rueckfall,
    // falls beim Umzug etwas schiefgeht.
    static var legacyStoreURL: URL { localStoreURL }

    static var shoppingStoreURL: URL {
        URL.applicationSupportDirectory.appending(path: "shopping.store")
    }

    static var financeStoreURL: URL {
        URL.applicationSupportDirectory.appending(path: "finance.store")
    }

    static var nutritionStoreURL: URL {
        URL.applicationSupportDirectory.appending(path: "nutrition.store")
    }

    static var settingsStoreURL: URL {
        URL.applicationSupportDirectory.appending(path: "settings.store")
    }

    static var localStoreURL: URL {
        URL.applicationSupportDirectory.appending(path: "default.store")
    }

    private static func reportStoreLocations(local: URL) {
        print("[YuTrack] Einstellungen: \(describe(local))")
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
