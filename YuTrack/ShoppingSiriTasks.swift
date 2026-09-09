import Foundation
import Intents
import SwiftData
import UIKit
import UserNotifications

// App Intents verlangen den App-Namen in der Phrase und koennen Freitext nicht als Slot fuehren.
// Die SiriKit-Domaene fuer Listen kann beides: "Setz Gurken und Kaffee auf die Einkaufsliste"
// kommt hier als INAddTasksIntent mit fertig getrennten Titeln an, ohne Rueckfrage und ohne
// App-Namen. Gehandhabt wird das im App-Prozess (`application(_:handlerFor:)`), eine eigene
// Intents-Extension braucht es dafuer nicht.
final class ShoppingSiriTasksHandler: NSObject, INAddTasksIntentHandling {
    func resolveTargetTaskList(for intent: INAddTasksIntent) async -> INTaskListResolutionResult {
        let resolved = await MainActor.run { () -> INTaskList in
            let context = YuTrackModelContainer.shared.mainContext
            let list = ShoppingSiriListResolver.list(matching: intent.targetTaskList, in: context)
            return ShoppingSiriTaskWriter.taskList(for: list, tasks: [])
        }
        return .success(with: resolved)
    }

    func resolveTaskTitles(for intent: INAddTasksIntent) async -> [INSpeakableStringResolutionResult] {
        let titles = intent.taskTitles ?? []
        guard !titles.isEmpty else { return [.needsValue()] }
        return titles.map { .success(with: $0) }
    }

    func handle(intent: INAddTasksIntent) async -> INAddTasksIntentResponse {
        let spoken = (intent.taskTitles ?? [])
            .map(\.spokenPhrase)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        guard !spoken.isEmpty else {
            return INAddTasksIntentResponse(code: .failure, userActivity: nil)
        }

        return await ShoppingSiriTaskWriter.add(spokenTitles: spoken, targetTaskList: intent.targetTaskList)
    }
}

nonisolated enum ShoppingSiriTaskWriter {
    // Siri trennt "Gurken und Kaffee" meist schon selbst in zwei Titel. Jeder Titel laeuft trotzdem
    // durch den Parser, damit "zwei Kilo Hackfleisch" Menge und Einheit behaelt und ein nicht
    // getrennter Titel nachtraeglich zerfaellt.
    //
    // Hier laeuft bewusst **kein** On-Device-Modell -- weder zum Zerlegen noch zum Einordnen.
    // Siri startet die App im Hintergrund und gibt der Antwort nur wenige Sekunden; ein Modellaufruf
    // je Artikel reisst dieses Budget und Siri meldet bloss "Irgendwas funktioniert nicht".
    // Deshalb der deterministische Weg: parseList zum Zerlegen, resolveSynchronously zum Einordnen.
    @MainActor
    static func add(
        spokenTitles: [String],
        targetTaskList: INTaskList?
    ) async -> INAddTasksIntentResponse {
        let context = YuTrackModelContainer.shared.mainContext
        let selectedList = ShoppingSiriListResolver.list(matching: targetTaskList, in: context)
        let layoutID = selectedList.layout?.id

        var categories = ((try? context.fetch(
            FetchDescriptor<ShoppingCategory>(sortBy: [SortDescriptor(\.sortOrder)])
        )) ?? []).filter { $0.layout?.id == layoutID }

        if categories.isEmpty, let layout = selectedList.layout {
            for (index, name) in ShoppingCategoryDefaults.names.enumerated() {
                let category = ShoppingCategory(name: name, sortOrder: index, layout: layout)
                context.insert(category)
                categories.append(category)
            }
        }

        let listID = selectedList.id
        let existingItems = ((try? context.fetch(
            FetchDescriptor<ShoppingListItem>(sortBy: [SortDescriptor(\.createdAt, order: .reverse)])
        )) ?? []).filter { $0.list?.id == listID }

        var categoryRules = ((try? context.fetch(
            FetchDescriptor<ShoppingCategoryRule>(sortBy: [SortDescriptor(\.updatedAt, order: .reverse)])
        )) ?? []).filter { $0.layout?.id == layoutID }

        let knownItems = ShoppingKnownItemBuilder.build(items: existingItems, categoryRules: categoryRules)
        var addedTasks: [INTask] = []

        for title in spokenTitles {
            var parsed = ShoppingItemParser.parseList(title).filter { !$0.name.isEmpty }
            if parsed.isEmpty {
                parsed = [ShoppingItemParser.Result(name: title, quantity: 1, unit: ShoppingUnit.defaultUnit)]
            }
            // Namenskorrektur wie beim Diktat: "Guhrke" wird zu "Gurke", wenn der Artikel bekannt
            // ist. Die Schwellen sind bewusst streng, ein falsch korrigierter Name waere schlimmer.
            parsed = parsed.map { result in
                guard let match = ShoppingNameCorrector.match(for: result.name, in: knownItems) else {
                    return result
                }
                var corrected = result
                corrected.name = match.name
                if result.unit == ShoppingUnit.defaultUnit, let preferred = match.preferredUnit {
                    corrected.unit = preferred
                }
                return corrected
            }

            for result in parsed {
                let resolution = ShoppingCategoryResolver.resolveSynchronously(
                    itemName: result.name,
                    categoryNames: categories.map(\.name),
                    existingItems: existingItems,
                    categoryRules: categoryRules
                )

                let item = ShoppingListItem(
                    name: result.name,
                    quantity: max(result.quantity, 0.1),
                    unit: result.unit,
                    categoryName: resolution.categoryName,
                    list: selectedList
                )
                context.insert(item)
                ShoppingPurchaseHistory.record(name: result.name, listID: selectedList.id, in: context)
                addedTasks.append(task(for: item, listName: selectedList.name))

                guard resolution.shouldRemember, let layout = selectedList.layout else { continue }
                let normalizedName = ShoppingCategoryDefaults.normalized(result.name)
                if let existingRule = categoryRules.first(where: { $0.normalizedItemName == normalizedName }) {
                    existingRule.categoryName = resolution.categoryName
                    existingRule.displayName = result.name
                    existingRule.updatedAt = Date()
                } else {
                    let rule = ShoppingCategoryRule(
                        normalizedItemName: normalizedName,
                        displayName: result.name,
                        categoryName: resolution.categoryName,
                        layout: layout
                    )
                    context.insert(rule)
                    categoryRules.append(rule)
                }
            }
        }

        guard !addedTasks.isEmpty else {
            return INAddTasksIntentResponse(code: .failure, userActivity: nil)
        }

        try? context.save()

        let updatedItems = ((try? context.fetch(
            FetchDescriptor<ShoppingListItem>(sortBy: [SortDescriptor(\.createdAt, order: .reverse)])
        )) ?? []).filter { $0.list?.id == listID }
        await ShoppingLiveActivityController.update(items: updatedItems, categoryOrder: categories.map(\.name))
        YuTrackWidgetSnapshotWriter.refresh(in: context)

        // Ohne `modifiedTaskList` verwirft Siri die Antwort, obwohl der Handler die Artikel schon
        // angelegt hat: sie sind auf der Liste, und Siri sagt trotzdem "hat nicht funktioniert".
        // Die Liste ist es, aus der Siri die Bestaetigung baut -- sie gehoert immer mit dazu.
        let response = INAddTasksIntentResponse(code: .success, userActivity: nil)
        response.addedTasks = addedTasks
        response.modifiedTaskList = taskList(for: selectedList, tasks: addedTasks)
        return response
    }

    @MainActor
    static func taskList(for list: ShoppingList, tasks: [INTask]) -> INTaskList {
        INTaskList(
            title: INSpeakableString(spokenPhrase: list.name),
            tasks: tasks,
            groupName: nil,
            createdDateComponents: dateComponents(from: list.createdAt),
            modifiedDateComponents: dateComponents(from: Date()),
            identifier: list.id.uuidString
        )
    }

    private static func dateComponents(from date: Date) -> DateComponents {
        Calendar.current.dateComponents(
            [.year, .month, .day, .hour, .minute, .second],
            from: date
        )
    }

    @MainActor
    private static func task(for item: ShoppingListItem, listName: String) -> INTask {
        INTask(
            title: INSpeakableString(spokenPhrase: item.name),
            status: .notCompleted,
            taskType: .completable,
            spatialEventTrigger: nil,
            temporalEventTrigger: nil,
            createdDateComponents: dateComponents(from: item.createdAt),
            modifiedDateComponents: dateComponents(from: item.createdAt),
            identifier: item.id.uuidString
        )
    }
}

nonisolated enum ShoppingSiriListResolver {
    @MainActor
    static func list(matching taskList: INTaskList?, in context: ModelContext) -> ShoppingList {
        let spoken = taskList?.title.spokenPhrase.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !spoken.isEmpty else { return ShoppingDefaultsResolver.resolveDefaultList(in: context) }

        if let identifier = taskList?.identifier,
           let id = UUID(uuidString: identifier),
           let match = try? context.fetch(FetchDescriptor<ShoppingList>(predicate: #Predicate { $0.id == id })).first {
            return match
        }

        let lists = (try? context.fetch(
            FetchDescriptor<ShoppingList>(sortBy: [SortDescriptor(\.createdAt)])
        )) ?? []
        let normalizedSpoken = ShoppingCategoryDefaults.normalized(spoken)
        let match = lists.first { ShoppingCategoryDefaults.normalized($0.name) == normalizedSpoken }
            ?? lists.first { $0.name.localizedCaseInsensitiveContains(spoken) }
        return match ?? ShoppingDefaultsResolver.resolveDefaultList(in: context)
    }
}

final class YuTrackAppDelegate: NSObject, UIApplicationDelegate {
    private let shoppingTasksHandler = ShoppingSiriTasksHandler()

    // Ohne APNs-Registrierung erreicht die App keine CloudKit-Push-Nachricht, und
    // CKSyncEngine holt fremde Aenderungen dann nur, wenn wir selbst `fetchChanges`
    // aufrufen -- geteilte Listen blieben so stehen, bis jemand die App neu oeffnet.
    // Fuer stille Pushes braucht es keine Erlaubnis des Nutzers.
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        application.registerForRemoteNotifications()
        // Ohne Delegate zeigt iOS eine eigene Mitteilung nicht an, solange die App vorn ist.
        UNUserNotificationCenter.current().delegate = YuTrackNotificationPresenter.shared
        return true
    }

    func application(
        _ application: UIApplication,
        didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data
    ) {
        PushRegistration.shared.apply(deviceToken: deviceToken)
    }

    func application(
        _ application: UIApplication,
        didFailToRegisterForRemoteNotificationsWithError error: any Error
    ) {
        print("[YuTrack] Freigabe: Push-Registrierung fehlgeschlagen: \(error.localizedDescription)")
    }

    func application(_ application: UIApplication, handlerFor intent: INIntent) -> Any? {
        intent is INAddTasksIntent ? shoppingTasksHandler : nil
    }

}
