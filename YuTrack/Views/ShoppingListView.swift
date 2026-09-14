import AppIntents
import PhotosUI
import Intents
import SwiftData
import SwiftUI
import NaturalLanguage
import UIKit
import UniformTypeIdentifiers
#if canImport(FoundationModels)
import FoundationModels
#endif

struct ShoppingQuickAction: Equatable {
    enum Kind: String {
        case addItem = "add"
        case startShopping = "start"
    }

    var listID: UUID?
    var kind: Kind?

    init(listID: UUID?, kind: Kind?) {
        self.listID = listID
        self.kind = kind
    }

    init?(url: URL) {
        guard url.scheme == "yutrack", url.host == "shopping" else { return nil }
        let path = url.path().trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        kind = Kind(rawValue: path)
        listID = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?
            .first { $0.name == "list" }
            .flatMap { $0.value }
            .flatMap(UUID.init(uuidString:))
    }
}

struct ShoppingListView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.measurementSystem) private var measurementSystem
    @Bindable var list: ShoppingList
    @Binding var scrollTargetItemID: UUID?
    @Binding var pendingQuickAction: ShoppingQuickAction?

    @Query(sort: \ShoppingLayout.createdAt) private var allLayouts: [ShoppingLayout]
    @Query(sort: \ShoppingCategory.sortOrder) private var allCategories: [ShoppingCategory]
    @Query(sort: \ShoppingListItem.createdAt, order: .reverse) private var allItems: [ShoppingListItem]
    @Query(sort: \ShoppingCategoryRule.updatedAt, order: .reverse) private var allCategoryRules: [ShoppingCategoryRule]
    @Query(filter: #Predicate<UserSettings> { $0.id == "singleton" }) private var settings: [UserSettings]

    @State private var showingLayoutsSheet = false
    @State private var showingNewLayoutAlert = false
    @State private var newLayoutName = ""

    // Which list is open is decided a level up (ShoppingListsHomeView); this
    // screen only owns which LAYOUT that list currently uses.
    private var selectedLayout: ShoppingLayout? {
        list.layout
    }

    // Ein Gast-Layout gehoert genau zu einer geteilten Liste. In der Auswahl einer anderen
    // Liste hat es nichts verloren -- sonst waehlt man ein Layout, das jemand anderes pflegt.
    private var availableLayouts: [ShoppingLayout] {
        allLayouts.filter { !$0.isGuestLayout || $0.sharedFromListID == list.id }
    }

    // `navigationTitle` nimmt nur schmucklosen Text -- ein Symbol darin quittiert SwiftUI mit
    // "Only unstyled text can be used with navigationTitle(_:)". Der Hinweis, dass das Layout
    // dem Eigentuemer gehoert, steht deshalb im Untertitel.
    private var layoutTitle: Text {
        Text(selectedLayout?.name ?? String(localized: "Layout wählen"))
    }

    private var categories: [ShoppingCategory] {
        guard let layoutID = selectedLayout?.id else { return [] }
        return allCategories.filter { $0.layout?.id == layoutID }
    }

    private var items: [ShoppingListItem] {
        allItems.filter { $0.list?.id == list.id }
    }

    private var categoryRules: [ShoppingCategoryRule] {
        guard let layoutID = selectedLayout?.id else { return [] }
        return allCategoryRules.filter { $0.layout?.id == layoutID }
    }

    @State private var itemName = ""
    @State private var quantity: Double? = 1
    @State private var selectedUnit = ShoppingUnit.defaultUnit
    @State private var showingImportSheet = false
    @State private var showingVoiceInput = false
    @State private var showingPhotoCapture = false
    @State private var photoForNewItem: ShoppingPhotoDraft?
    @State private var sharedImportText: String = ""
    @State private var editingItem: ShoppingListItem?
    @State private var unreadSince: Date?
    @State private var previewedImageItem: ShoppingListItem?
    private let shoppingSession = ShoppingSessionStore.shared

    @State private var inputFocusToken: UUID?
    @State private var isResolvingCategory = false
    // Gehalten statt gerechnet: beide Listen gehen ueber alle Regeln, Artikel und die ganze
    // Kaufhistorie -- und der Body dieser Ansicht laeuft bei jedem Abhaken, jedem Abgleich und
    // jeder Aenderung im Mitgliederverzeichnis.
    @State private var cachedSuggestions: [ShoppingSuggestion] = []
    @State private var cachedDueSuggestions: [ShoppingSuggestion] = []
    @State private var categoryToastMessage: String?
    @State private var categoryToastItemID: UUID?
    @State private var categoryToastID = UUID()
    @State private var showingShareSheet = false
    @State private var showingInviteSheet = false
    @State private var isMovingItem = false
    @State private var movingItemResetTask: Task<Void, Never>?
    @State private var movingItemIdleTask: Task<Void, Never>?
    @State private var requestedReceiptSource: ReceiptSourceOption?
    @State private var showingBookingPrompt = false
    @State private var pendingBooking: TransactionPrefill?

    private var activeCategories: [ShoppingCategory] {
        if categories.isEmpty {
            return ShoppingCategoryDefaults.names.enumerated().map { index, name in
                ShoppingCategory(name: name, sortOrder: index)
            }
        }
        return categories.sorted { $0.sortOrder < $1.sortOrder }
    }

    private var categoryNames: [String] {
        let names = activeCategories.map(\.name)
        if names.contains(ShoppingCategoryDefaults.fallbackName) {
            return names
        }
        return names + [ShoppingCategoryDefaults.fallbackName]
    }

    private var trimmedItemName: String {
        itemName.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var isShoppingMode: Bool {
        shoppingSession.isRunning(for: list.id)
    }

    // `categoryRules` steht absteigend nach `updatedAt`: der erste Treffer ist die zuletzt
    // geschriebene Regel, und die gilt. Ueberschreiben liesse die aelteste gewinnen.
    private var learnedCategoryByItemName: [String: String] {
        var rulesByName: [String: String] = [:]
        for rule in categoryRules where categoryNames.contains(rule.categoryName) {
            if rulesByName[rule.normalizedItemName] == nil {
                rulesByName[rule.normalizedItemName] = rule.categoryName
            }
        }
        return rulesByName
    }

    private var activeItems: [ShoppingListItem] {
        items.filter { !$0.isCompleted }
    }

    private var completedItems: [ShoppingListItem] {
        items
            .filter(\.isCompleted)
            .sorted { $0.createdAt > $1.createdAt }
    }

    private var exportText: String {
        var lines: [String] = []
        for category in activeCategories {
            let categoryItems = activeItems
                .filter { $0.categoryName == category.name }
                .sorted { $0.createdAt > $1.createdAt }
            for item in categoryItems {
                if item.quantity > 1 {
                    lines.append("\(item.name) \(ShoppingUnit.quantityLabel(quantity: item.quantity, unit: item.unit, system: measurementSystem))")
                } else {
                    lines.append(item.name)
                }
            }
        }
        return lines.joined(separator: "\n")
    }

    var body: some View {
        ScrollViewReader { scrollProxy in
                ScrollView {
                listContent
                    .padding()
                    .disabled(!canEdit)
            }
            .refreshable {
                await ShoppingSyncEngine.shared.syncIfPossible(in: modelContext)
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(layoutTitle)
            .navigationBarTitleDisplayMode(.inline)
            // Everything layout-related hangs off the title dropdown, so the
            // title reads as "which layout am I shopping with" and owns
            // switching, creating and managing layouts in one place.
            //
            // Using `toolbarTitleMenu` rather than a custom `.principal`
            // toolbar item: a principal item keeps its intrinsic width and
            // happily draws over the back button and the trailing controls,
            // whereas the title menu is laid out and truncated by the
            // navigation bar itself, so it can never overlap them.
            .toolbarTitleMenu { layoutTitleMenu }
            .toolbar {
                // The nav bar deliberately holds ONE trailing control. Sharing
                // it with the "Einkaufen" action meant iOS merged both into a
                // single capsule (making the primary action read as part of the
                // menu), and every extra item there is another candidate for
                // colliding with the back button and the title. "Einkaufen" now
                // lives in the bottom bar instead -- see safeAreaInset below.
                ToolbarItem(placement: .topBarTrailing) {
                    Menu { overflowMenu } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                }
            }
            .safeAreaInset(edge: .bottom) { bottomBar.disabled(!canEdit) }
            .task(id: suggestionKey) {
                refreshSuggestions()
            }
            .receiptCapture(requestedSource: $requestedReceiptSource, pendingBooking: $pendingBooking, defaultGroupID: list.financeGroupID)
            .sheet(isPresented: $showingLayoutsSheet) {
                ShoppingLayoutsView()
            }
            .sheet(isPresented: $showingInviteSheet) {
                ShoppingListManagementView(list: list)
            }
            .sheet(isPresented: $showingImportSheet) {
                ShoppingListImportView(initialText: sharedImportText) { text in
                    importItems(text: text)
                }
            }
            .sheet(isPresented: $showingVoiceInput) {
                ShoppingVoiceInputView { parsedItems in
                    importParsedItems(parsedItems)
                }
            }
            .fullScreenCover(isPresented: $showingPhotoCapture) { photoCaptureSheet }
            .sheet(item: $photoForNewItem) { draft in photoItemSheet(for: draft) }
            .sheet(item: $editingItem) { item in
                ShoppingItemEditor(item: item)
            }
            .sheet(item: $previewedImageItem) { item in
                ShoppingItemImageViewer(item: item)
            }
            .alert("Neues Layout", isPresented: $showingNewLayoutAlert) {
                TextField("Layoutname", text: $newLayoutName)
                Button("Abbrechen", role: .cancel) { newLayoutName = "" }
                Button("Erstellen") { createAndAssignNewLayout() }
            }
            .task {
                seedDefaultCategoriesIfNeeded()
                if isShoppingMode {
                    updateShoppingLiveActivity()
                }
                // Der Stand **vor** dem Abhaken: er faerbt die neuen Artikel, solange man auf
                // diesem Bildschirm ist. Danach gilt alles als gesehen, und beim naechsten
                // Hinschauen ist die Faerbung weg.
                unreadSince = ShoppingUnreadStore.lastSeen(listID: list.id)
                ShoppingUnreadStore.markSeen(listID: list.id)
                // Gesehen heisst auch: die Mitteilungen ueber genau diese Artikel haben sich
                // erledigt.
                ShoppingPushNotifications.clearDelivered(listID: list.id)
                await ShoppingSyncEngine.shared.syncIfPossible(in: modelContext)
                // Ein zweites Mal nach dem Abgleich: was er gerade hereingeholt hat, hat man
                // beim Hinschauen ebenfalls gesehen.
                ShoppingUnreadStore.markSeen(listID: list.id)
                ShoppingPushNotifications.clearDelivered(listID: list.id)
            }
            .onDisappear {
                ShoppingUnreadStore.markSeen(listID: list.id)
                ShoppingPushNotifications.clearDelivered(listID: list.id)
            }
            .onChange(of: liveActivitySnapshot) { _, _ in
                guard isShoppingMode else { return }
                updateShoppingLiveActivity()
            }
            .onAppear {
                shoppingSession.visibleListID = list.id
                scrollToTarget(scrollTargetItemID, proxy: scrollProxy)
            }
            .onDisappear {
                if shoppingSession.visibleListID == list.id {
                    shoppingSession.visibleListID = nil
                }
            }
            .onChange(of: pendingQuickAction, initial: true) { _, action in
                perform(action)
            }
            .onChange(of: scrollTargetItemID) { _, itemID in
                scrollToTarget(itemID, proxy: scrollProxy)
            }
            .onChange(of: items.map(\.id)) { _, _ in
                scrollToTarget(scrollTargetItemID, proxy: scrollProxy)
            }
        }
    }

    @ViewBuilder
    private var listContent: some View {
        VStack(spacing: 20) {
            if list.isReadOnlyShare {
                ShoppingReadOnlyBanner(
                    ownerName: list.shareOwnerDisplayName,
                    isLockedBySubscription: list.isLockedByOwnerSubscription,
                    isLockedByOwnPlan: list.isLockedByOwnPlan
                )
            }
            if items.isEmpty {
                ContentUnavailableView(
                    "Keine Artikel",
                    systemImage: "cart",
                    description: Text("Füge unten einen Artikel hinzu oder übernimm Lebensmittel aus dem Food Log.")
                )
                .padding(.top, 40)
            } else {
                ForEach(activeCategories) { category in
                    let categoryItems = itemsForCategory(category.name)
                    if isMovingItem || !categoryItems.isEmpty {
                        ShoppingCategorySection(
                            category: category,
                            items: categoryItems,
                            isShoppingMode: isShoppingMode,
                            participantInfo: participantInfo,
                            isAddedDuringShopping: isAddedDuringShopping,
                            onEdit: { editingItem = $0 },
                            onShowImage: { previewedImageItem = $0 },
                            unreadSince: unreadSince,
                            onDelete: deleteItem,
                            onMoveStarted: startMovingItem,
                            onTargetingChanged: dragTargetingChanged,
                            onDrop: { ids in
                                handleDrop(ids, to: category.name)
                            }
                        )
                    }
                }

                if isShoppingMode && !completedItems.isEmpty {
                    ShoppingCompletedSection(
                        items: completedItems,
                        participantInfo: participantInfo,
                        onShowImage: { previewedImageItem = $0 },
                        onDelete: deleteItem,
                        onUncomplete: uncompleteItem
                    )
                }
            }
        }
    }

    @ViewBuilder
    private var layoutTitleMenu: some View {
                ForEach(availableLayouts) { layoutOption in
                    Button {
                        switchLayout(to: layoutOption)
                    } label: {
                        if layoutOption.id == list.layout?.id {
                            Label(layoutOption.name, systemImage: "checkmark")
                        } else if layoutOption.isGuestLayout {
                            Label(layoutOption.name, systemImage: "person.2")
                        } else {
                            Text(layoutOption.name)
                        }
                    }
                }

                Divider()

                Button {
                    showingNewLayoutAlert = true
                } label: {
                    Label("Neues Layout", systemImage: "plus")
                }
                Button {
                    showingLayoutsSheet = true
                } label: {
                    Label("Layouts verwalten", systemImage: "square.grid.2x2")
                }
    }

    // Die Kategorien haben hier keinen eigenen Eintrag mehr: sie gehoeren zum Layout und werden
    // dort verwaltet.
    @ViewBuilder
    private var overflowMenu: some View {
        if BackendEnvironment.shared.isConfigured {
            Button {
                showingInviteSheet = true
            } label: {
                Label("Liste verwalten", systemImage: "slider.horizontal.3")
            }

            Divider()
        }

        Button {
            showingImportSheet = true
        } label: {
            Label("Liste importieren", systemImage: "square.and.arrow.down")
        }

        if !items.isEmpty {
            ShareLink(item: exportText) {
                Label("Liste als Text teilen", systemImage: "square.and.arrow.up")
            }
        }
    }

    @ViewBuilder
    private var bottomBar: some View {
        VStack(spacing: 8) {
            if let categoryToastMessage {
                ShoppingCategoryToast(message: categoryToastMessage) {
                    scrollTargetItemID = categoryToastItemID
                }
                .padding(.horizontal, 20)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            ShoppingBottomBar(
                isShoppingMode: isShoppingMode,
                activeCount: activeItems.count,
                completedCount: completedItems.count,
                onToggleShoppingMode: {
                    if isShoppingMode {
                        finishShoppingMode()
                    } else {
                        startShoppingMode()
                    }
                },
                itemName: $itemName,
                quantity: $quantity,
                selectedUnit: $selectedUnit,
                inputFocusToken: $inputFocusToken,
                suggestions: cachedSuggestions,
                dueSuggestions: trimmedItemName.isEmpty ? cachedDueSuggestions : [],
                canAdd: !trimmedItemName.isEmpty && !isResolvingCategory,
                onAdd: addItem,
                onVoiceInput: { showingVoiceInput = true },
                onPhotoInput: { showingPhotoCapture = true },
                showsBookingPrompt: showingBookingPrompt,
                onPickReceiptSource: { option in
                    dismissBookingPrompt()
                    requestedReceiptSource = option
                },
                onBookAmount: {
                    dismissBookingPrompt()
                    pendingBooking = bookingPrefill
                },
                onDismissBooking: dismissBookingPrompt
            )
        }
    }

    // Der Titel nennt das Marktlayout, nicht die Liste: "Einkauf - Rewe" sagt mehr als
    // "Einkauf - Wocheneinkauf".
    private var bookingPrefill: TransactionPrefill {
        let place = list.layout?.name ?? list.name
        return TransactionPrefill(
            title: String(localized: "Einkauf - \(place)"),
            categoryName: list.defaultFinanceCategoryName,
            groupID: list.financeGroupID
        )
    }

    private var canEdit: Bool {
        !list.isReadOnlyShare
    }

    // Der Abgleich haengt sonst allein an `ModelContext.didSave`. Die Einkaufsliste sichert
    // aber nicht selbst, sondern ueberlaesst das der Autosave -- und die laeuft nicht
    // zuverlaessig gleich nach dem Tippen. Ohne diesen Anstoss blieb eine Aenderung liegen,
    // bis zufaellig etwas anderes gesichert hat.
    private func notifyShareOfLocalChange(_ reason: String) {
        // Zwei Wege nebeneinander, solange die alte Freigabe noch existiert: iCloud nur fuer
        // geteilte Listen, der Server fuer alle.
        Task { await ShoppingSyncEngine.shared.pushLocalChanges(in: modelContext) }

        guard list.isShared else { return }
    }

    // Der Weg ueber das Konto statt ueber iCloud. Dieselbe Darstellung, andere Quelle: die
    // Mitglieder und ihre Namen kommen aus dem Abgleich, nicht aus dem CKShare.
    private func serverParticipantInfo(for item: ShoppingListItem) -> ShoppingItemParticipantInfo? {
        let directory = ShoppingMemberDirectory.shared
        guard directory.isShared(listID: list.id) else { return nil }

        // Eigene Artikel tragen kein Bild: man weiss, was man selbst aufgeschrieben hat. Dieselbe
        // Regel wie bei den ungelesenen und den waehrend des Einkaufs nachgetragenen Artikeln --
        // der Avatar sagt "das war jemand anderes", und bei einer Reihe eigener Zeilen sagte er
        // nichts und nahm nur Platz.
        let creator = item.addedByUserRecordName.flatMap(UUID.init(uuidString:))
        guard let creator, !directory.isCurrentUser(creator) else { return nil }

        return ShoppingItemParticipantInfo(
            displayName: directory.displayName(for: creator) ?? String(localized: "Unbekannt"),
            identityKey: creator.uuidString,
            colorSlot: directory.colorSlot(for: creator),
            photoData: directory.photo(for: creator)
        )
    }

    // Nicht in einer `@State`-Kopie festhalten: die wurde nur einmal beim Erscheinen der View
    // gesetzt und blieb `nil` stehen, wenn genau dieser eine Aufloesungsversuch scheiterte
    private func participantInfo(for item: ShoppingListItem) -> ShoppingItemParticipantInfo? {
        guard settings.first?.showsShoppingParticipantAvatars ?? true else { return nil }
        return serverParticipantInfo(for: item)
    }

    // Waehrend des Einkaufs steht man im Laden und liest die Liste von oben nach unten. Traegt
    // jemand anderes in diesem Moment etwas nach, faellt es sonst nirgends auf -- es steht in
    // seiner Kategorie, als haette es immer schon dort gestanden.
    //
    // Eigene Artikel bleiben ungefaerbt: man weiss, was man selbst aufgeschrieben hat. Ein
    // abgehakter ebenfalls -- wer ihn abhakt, hat ihn gesehen.
    private func isAddedDuringShopping(_ item: ShoppingListItem) -> Bool {
        guard isShoppingMode, !item.isCompleted else { return false }
        guard let startedAt = shoppingSession.startedAt, item.createdAt > startedAt else { return false }

        let directory = ShoppingMemberDirectory.shared
        guard directory.isShared(listID: list.id) else { return false }

        let creator = item.addedByUserRecordName.flatMap(UUID.init(uuidString:))
        guard let creator else { return false }
        return !directory.isCurrentUser(creator)
    }

    private func itemsForCategory(_ categoryName: String) -> [ShoppingListItem] {
        activeItems
            .filter { $0.categoryName == categoryName }
            .sorted { $0.createdAt > $1.createdAt }
    }

    private func addItem() {
        guard canEdit, !trimmedItemName.isEmpty, !isResolvingCategory else { return }
        let pendingName = trimmedItemName
        let pendingQuantity = max(quantity ?? 1, 0.1)
        let pendingUnit = selectedUnit

        isResolvingCategory = true
        itemName = ""
        quantity = 1

        Task {
            await addItem(name: pendingName, quantity: pendingQuantity, unit: pendingUnit)
        }
    }

    @MainActor
    private func addItem(name: String, quantity: Double, unit: String) async {
        defer { isResolvingCategory = false }
        await addSingleItem(name: name, quantity: quantity, unit: unit)
    }

    private func importParsedItems(_ parsedItems: [ShoppingItemParser.Result]) {
        guard canEdit, !parsedItems.isEmpty else { return }

        isResolvingCategory = true
        Task {
            for item in parsedItems {
                await addSingleItem(name: item.name, quantity: item.quantity, unit: item.unit)
            }
            isResolvingCategory = false
        }
    }

    private func importItems(text: String) {
        let trimmedText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedText.isEmpty else { return }

        isResolvingCategory = true
        let vocabulary = knownShoppingItems
        Task {
            let parsedItems = await ShoppingUtteranceInterpreter.interpret(trimmedText, knownItems: vocabulary)
            for item in parsedItems {
                await addSingleItem(name: item.name, quantity: item.quantity, unit: item.unit)
            }
            isResolvingCategory = false
        }
    }

    private var knownShoppingItems: [ShoppingKnownItem] {
        ShoppingKnownItemBuilder.build(items: allItems, categoryRules: allCategoryRules)
    }

    private var shoppingSuggestions: [ShoppingSuggestion] {
        ShoppingSuggestionBuilder.build(items: allItems, categoryRules: allCategoryRules)
    }

    // Der Schluessel, an dem die gehaltenen Vorschlaege haengen: die Generationen der drei
    // Arten, aus denen sie entstehen, dazu Liste, Layout und Tag -- faellig ist eine Frage der Zeit.
    private var suggestionKey: String {
        let log = LocalChangeLog.shared
        return [
            String(log.generation(of: ShoppingListItem.self)),
            String(log.generation(of: ShoppingCategoryRule.self)),
            String(log.generation(of: ShoppingPurchaseEvent.self)),
            list.id.uuidString,
            selectedLayout?.id.uuidString ?? "",
            String(Calendar.current.startOfDay(for: Date()).timeIntervalSinceReferenceDate)
        ].joined(separator: "|")
    }

    private func refreshSuggestions() {
        cachedSuggestions = shoppingSuggestions
        cachedDueSuggestions = dueSuggestions
    }

    // Was schon auf der Liste steht, ist nicht faellig -- auch nicht, wenn es abgehakt im
    // laufenden Einkauf haengt. Ausgewertet wird nur bei leerem Eingabefeld (siehe
    // Aufrufstelle), sonst liefe die Kaufhistorie bei jedem Tastendruck erneut durch.
    // Die Kaufhistorie wird geholt, wenn die Vorschlaege neu gerechnet werden -- nicht als
    // `@Query` gehalten: die haette jede Speicherung irgendwo in der App die ganze Historie neu
    // laden lassen, und dieser Body laeuft ohnehin oft genug.
    private var dueSuggestions: [ShoppingSuggestion] {
        let onList = Set(items.map { ShoppingCategoryDefaults.normalized($0.name) })
        let due = ShoppingDueSuggestionRanker.rank(
            records: ShoppingPurchaseHistory.records(forListID: list.id, in: modelContext),
            excludedNormalizedNames: onList
        )
        return ShoppingSuggestionBuilder.dueSuggestions(due, categoryRules: allCategoryRules)
    }

    @MainActor
    @discardableResult
    private func addSingleItem(name: String, quantity: Double, unit: String) async -> ShoppingListItem {
        seedDefaultCategoriesIfNeeded()
        seedFallbackCategoryIfNeeded()
        let resolution = await categoryResolution(for: name)
        let newItem = ShoppingListItem(
            name: name,
            quantity: quantity,
            unit: unit,
            categoryName: resolution.categoryName,
            list: list
        )
        modelContext.insert(newItem)
        UIImpactFeedbackGenerator(style: .soft).impactOccurred(intensity: 0.75)
        // Der Rueckfall wird nicht gemerkt -- festgeschrieben verhinderte er jede spaetere bessere
        // Zuordnung. Alles andere schon, damit ein Layoutwechsel es wiederfindet.
        if ShoppingLayoutMemory.shouldRemember(
            resolution.categoryName,
            fallbackName: ShoppingCategoryDefaults.fallbackName
        ) {
            rememberCategory(resolution.categoryName, for: name)
        }
        // Der Toast bleibt an `shouldRemember` gebunden: er kuendigt eine Entscheidung an, bei der
        // sich das Modell festgelegt hat. Gemerkt wird trotzdem jede -- siehe `ShoppingLayoutMemory`.
        if resolution.shouldRemember {
            showCategoryToast(for: resolution.categoryName, itemID: newItem.id)
        }
        rememberPreferredUnit(unit, for: name, categoryName: resolution.categoryName)
        rememberUsage(quantity: quantity, for: name)
        ShoppingPurchaseHistory.record(name: name, listID: list.id, in: modelContext)
        notifyShareOfLocalChange("Artikel hinzugefuegt")
        return newItem
    }

    // Eigene Eigenschaften statt inline im Body: die Kette der Sheets bringt den Typechecker
    // sonst zum Aufgeben (siehe die Notiz zu verschachtelten Bodies in CLAUDE.md).
    private var photoCaptureSheet: some View {
        CameraPhotoPicker(
            onCapture: { data in
                showingPhotoCapture = false
                // Verkleinert wird sofort: das Rohbild der Kamera ist mehrere Megabyte gross,
                // und es geht sowohl in die Erkennung als auch in den Datensatz.
                guard let prepared = ShoppingItemImage.prepare(data) else { return }
                photoForNewItem = ShoppingPhotoDraft(
                    imageData: prepared.full,
                    thumbnailData: prepared.thumbnail
                )
            },
            onCancel: { showingPhotoCapture = false }
        )
        .ignoresSafeArea()
    }

    private func photoItemSheet(for draft: ShoppingPhotoDraft) -> some View {
        ShoppingPhotoItemSheet(
            draft: draft,
            accent: settings.first?.theme.primaryAccent ?? .blue
        ) { name, quantity, unit in
            addItemFromPhoto(name: name, quantity: quantity, unit: unit, draft: draft)
        }
    }

    // Derselbe Weg wie beim Tippen (`addSingleItem`), nur mit Bild: Kategorie lernen, Einheit
    // merken, Kaufhistorie schreiben und die Freigabe anstossen gehoeren auch hier dazu.
    private func addItemFromPhoto(name: String, quantity: Double, unit: String, draft: ShoppingPhotoDraft) {
        guard !list.isReadOnlyShare else { return }
        let canonicalUnit = ShoppingUnit.canonical(unit)

        Task { @MainActor in
            let created = await addSingleItem(name: name, quantity: quantity, unit: canonicalUnit)
            // Beide Groessen wie beim Anhaengen im Editor: ohne das Vorschaubild bliebe die Zeile
            // in der Liste ohne Bild, obwohl der Artikel eines hat.
            created.imageData = draft.imageData
            created.imageThumbnailData = draft.thumbnailData
            try? modelContext.save()
            notifyShareOfLocalChange("Artikel aus Foto")
        }
    }

    @MainActor
    private func showCategoryToast(for categoryName: String, itemID: UUID) {
        let toastID = UUID()
        categoryToastID = toastID
        categoryToastItemID = itemID
        withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
            categoryToastMessage = String(localized: "Zu \(categoryName) hinzugefügt")
        }

        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.8))
            guard categoryToastID == toastID else { return }
            withAnimation(.easeOut(duration: 0.2)) {
                categoryToastMessage = nil
                categoryToastItemID = nil
            }
        }
    }

    private func scrollToTarget(_ itemID: UUID?, proxy: ScrollViewProxy) {
        guard let itemID, items.contains(where: { $0.id == itemID }) else { return }
        DispatchQueue.main.async {
            withAnimation(.easeInOut(duration: 0.25)) {
                proxy.scrollTo(itemID, anchor: .center)
            }
            scrollTargetItemID = nil
        }
    }

    private func deleteItem(_ item: ShoppingListItem) {
        guard canEdit else { return }
        modelContext.delete(item)
        notifyShareOfLocalChange("Artikel geloescht")
    }

    private func uncompleteItem(_ item: ShoppingListItem) {
        guard canEdit else { return }
        withAnimation {
            item.isCompleted = false
        }
        notifyShareOfLocalChange("Artikel wieder offen")
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    private func handleDrop(_ itemIDs: [String], to categoryName: String) -> Bool {
        guard canEdit, !itemIDs.isEmpty else { return false }
        stopMovingItem()
        
        // Delay the model update slightly to allow the drop animation to complete.
        // If the source row is removed instantly, SwiftUI aborts the drop animation and snaps back.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            moveDroppedItems(itemIDs, to: categoryName)
        }
        
        return true
    }

    // SwiftUI meldet kein "Ziehen zu Ende": Ein abgebrochener Zug loeste frueher gar nichts aus,
    // die leeren Kategorien blieben bis zum Rueckfall nach zwoelf Sekunden stehen.
    //
    // Das brauchbare Signal ist das *Verlassen* eines Ablageziels: endet der Zug -- egal ob
    // abgelegt oder losgelassen --, meldet das Ziel unter dem Finger `isTargeted == false`.
    // Wandert der Finger dagegen nur weiter, folgt sofort das Betreten des naechsten Ziels und
    // hebt die Frist wieder auf. Deshalb zwei Zeiten: eine kurze nach dem Verlassen und ein langer
    // Rueckfall, falls gar keine Meldung mehr kommt.
    //
    // Auf eine laufende Frist *waehrend* des Ziehens laesst sich das nicht bauen: `isTargeted`
    // feuert nur an den Grenzen. Wer ueber einer Kategorie ueberlegt, bekaeme sonst mitten im Zug
    // die Kategorien weggeklappt.
    private static let dragIdleTimeout = Duration.milliseconds(1200)
    private static let dragFallbackTimeout = Duration.seconds(12)

    private func startMovingItem() {
        movingItemIdleTask?.cancel()
        movingItemIdleTask = nil
        movingItemResetTask?.cancel()

        if !isMovingItem {
            withAnimation(.easeOut(duration: 0.2)) {
                isMovingItem = true
            }
        }

        movingItemResetTask = Task { @MainActor in
            try? await Task.sleep(for: Self.dragFallbackTimeout)
            guard !Task.isCancelled else { return }
            stopMovingItem()
        }
    }

    private func dragTargetingChanged(_ isTargeted: Bool) {
        guard !isTargeted else {
            startMovingItem()
            return
        }

        movingItemIdleTask?.cancel()
        movingItemIdleTask = Task { @MainActor in
            try? await Task.sleep(for: Self.dragIdleTimeout)
            guard !Task.isCancelled else { return }
            stopMovingItem()
        }
    }

    private func stopMovingItem() {
        movingItemIdleTask?.cancel()
        movingItemIdleTask = nil
        movingItemResetTask?.cancel()
        movingItemResetTask = nil
        guard isMovingItem else { return }
        withAnimation(.easeOut(duration: 0.2)) {
            isMovingItem = false
        }
    }

    private func moveDroppedItems(_ itemIDs: [String], to categoryName: String) {
        guard !list.isReadOnlyShare else { return }

        var didMove = false
        var cameFromOtherList = false

        for itemID in itemIDs {
            guard let id = UUID(uuidString: itemID) else { continue }

            let descriptor = FetchDescriptor<ShoppingListItem>(predicate: #Predicate { $0.id == id })
            guard let item = try? modelContext.fetch(descriptor).first else { continue }

            // Der Artikel kann aus einer anderen Liste stammen: aufgenommen, hierher navigiert und
            // auf einer Kategorie abgelegt. Ohne das Umhaengen bekaeme er nur die neue Kategorie
            // und bliebe in seiner alten Liste -- dort, wo es diese Kategorie vielleicht gar nicht
            // gibt.
            if item.list?.id != list.id {
                item.list = list
                cameFromOtherList = true
                didMove = true
            }

            if item.categoryName != categoryName {
                item.categoryName = categoryName
                rememberCategory(categoryName, for: item.name)
                didMove = true
            }
        }

        guard didMove else { return }

        try? modelContext.save()
        notifyShareOfLocalChange(cameFromOtherList ? "Artikel verschoben" : "Artikel umsortiert")
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()

        // Kam er aus einer anderen Liste, hat sich auch dort etwas geaendert.
        if cameFromOtherList {
            YuTrackWidgetSnapshotWriter.refresh(in: modelContext)
        }
    }

    private func perform(_ action: ShoppingQuickAction?) {
        guard let action, action.listID == nil || action.listID == list.id else { return }
        pendingQuickAction = nil

        switch action.kind {
        case .addItem:
            inputFocusToken = UUID()
        case .startShopping:
            guard !isShoppingMode else { return }
            startShoppingMode()
            UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
        case nil:
            break
        }
    }

    private func startShoppingMode() {
        shoppingSession.start(list.id)
        updateShoppingLiveActivity()
    }

    private func finishShoppingMode() {
        guard canEdit else {
            shoppingSession.end()
            endShoppingLiveActivity()
            return
        }
        let boughtSomething = !completedItems.isEmpty

        for item in completedItems {
            modelContext.delete(item)
        }
        notifyShareOfLocalChange("Einkauf beendet")
        shoppingSession.end()
        endShoppingLiveActivity()

        guard boughtSomething else { return }
        withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
            showingBookingPrompt = true
        }
    }

    private func dismissBookingPrompt() {
        withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
            showingBookingPrompt = false
        }
    }

    private var liveActivitySnapshot: [String] {
        items
            .sorted { $0.createdAt > $1.createdAt }
            .map { item in
                "\(item.id.uuidString)|\(item.name)|\(item.quantity)|\(item.unit)|\(item.isCompleted)"
            }
    }

    private func updateShoppingLiveActivity() {
        #if canImport(ActivityKit)
        if #available(iOS 16.1, *) {
            Task {
                await ShoppingLiveActivityController.startOrUpdate(items: items, categoryOrder: categoryNames)
            }
        }
        #endif
    }

    private func endShoppingLiveActivity() {
        #if canImport(ActivityKit)
        if #available(iOS 16.1, *) {
            Task {
                await ShoppingLiveActivityController.end()
            }
        }
        #endif
    }

    private func createAndAssignNewLayout() {
        let trimmed = newLayoutName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let layout = ShoppingLayout(name: trimmed)
        modelContext.insert(layout)
        for (index, name) in ShoppingCategoryDefaults.names.enumerated() {
            modelContext.insert(ShoppingCategory(name: name, sortOrder: index, layout: layout))
        }
        newLayoutName = ""
        switchLayout(to: layout)
    }

    private func switchLayout(to newLayout: ShoppingLayout) {
        list.hasCustomLayoutChoice = !newLayout.isGuestLayout
        guard newLayout.id != list.layout?.id else { return }
        list.layout = newLayout
        Task { await recategorizeItemsForCurrentLayout() }
    }

    @MainActor
    private func recategorizeItemsForCurrentLayout() async {
        guard let layout = list.layout else { return }
        isResolvingCategory = true
        defer { isResolvingCategory = false }
        await ShoppingLayoutRefiler.refileItems(of: list, into: layout, context: modelContext)
    }

    private func seedDefaultCategoriesIfNeeded() {
        guard categories.isEmpty, let layout = selectedLayout else { return }
        for (index, name) in ShoppingCategoryDefaults.names.enumerated() {
            modelContext.insert(ShoppingCategory(name: name, sortOrder: index, layout: layout))
        }
    }

    private func seedFallbackCategoryIfNeeded() {
        guard !categories.isEmpty,
              !categories.contains(where: { $0.name == ShoppingCategoryDefaults.fallbackName }),
              let layout = selectedLayout else {
            return
        }

        let nextSortOrder = (categories.map(\.sortOrder).max() ?? 0) + 1
        modelContext.insert(
            ShoppingCategory(
                name: ShoppingCategoryDefaults.fallbackName,
                sortOrder: nextSortOrder,
                layout: layout
            )
        )
    }

    private func categoryResolution(for itemName: String) async -> ShoppingCategoryResolution {
        let normalizedName = ShoppingCategoryDefaults.normalized(itemName)
        if let learnedCategory = learnedCategoryByItemName[normalizedName] {
            return ShoppingCategoryResolution(categoryName: learnedCategory, shouldRemember: false)
        }

        return await ShoppingCategoryResolver.resolve(
            itemName: itemName,
            categoryNames: categoryNames,
            existingItems: items,
            categoryRules: categoryRules
        )
    }

    private func rememberPreferredUnit(_ unit: String, for itemName: String, categoryName: String) {
        guard unit != ShoppingUnit.defaultUnit else { return }
        let normalizedName = ShoppingCategoryDefaults.normalized(itemName)
        guard !normalizedName.isEmpty else { return }

        if let existingRule = allCategoryRules.first(where: { $0.normalizedItemName == normalizedName }) {
            existingRule.preferredUnit = unit
            existingRule.updatedAt = Date()
        } else if categoryName != ShoppingCategoryDefaults.fallbackName, let layout = selectedLayout {
            modelContext.insert(
                ShoppingCategoryRule(
                    normalizedItemName: normalizedName,
                    displayName: itemName.trimmingCharacters(in: .whitespacesAndNewlines),
                    categoryName: categoryName,
                    preferredUnit: unit,
                    layout: layout
                )
            )
        }
    }

    private func rememberUsage(quantity: Double, for itemName: String) {
        let normalizedName = ShoppingCategoryDefaults.normalized(itemName)
        guard !normalizedName.isEmpty,
              let rule = allCategoryRules.first(where: { $0.normalizedItemName == normalizedName }) else {
            return
        }

        if rule.displayName.isEmpty {
            rule.displayName = itemName.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        rule.preferredQuantity = quantity
        rule.usageCount += 1
        rule.updatedAt = Date()
    }

    private func rememberCategory(_ categoryName: String, for itemName: String) {
        guard let layout = selectedLayout else { return }
        ShoppingCategoryRuleStore.remember(
            categoryName: categoryName,
            itemName: itemName,
            layout: layout,
            in: modelContext
        )
    }
}

struct ShoppingItemParticipantInfo {
    let displayName: String
    let identityKey: String
    let colorSlot: Int?
    let photoData: Data?
}

private struct ShoppingCategorySection: View {
    @Environment(\.appTheme) private var theme: AppTheme

    let category: ShoppingCategory
    let items: [ShoppingListItem]
    let isShoppingMode: Bool
    let participantInfo: (ShoppingListItem) -> ShoppingItemParticipantInfo?
    let isAddedDuringShopping: (ShoppingListItem) -> Bool
    let onEdit: (ShoppingListItem) -> Void
    let onShowImage: (ShoppingListItem) -> Void
    // Der Stand, mit dem dieser Bildschirm geoeffnet wurde -- nicht der laufende: der wird beim
    // Hinschauen sofort fortgeschrieben, und die Faerbung waere im selben Moment wieder weg.
    let unreadSince: Date?
    let onDelete: (ShoppingListItem) -> Void
    let onMoveStarted: () -> Void
    let onTargetingChanged: (Bool) -> Void
    let onDrop: ([String]) -> Bool

    // Dieselbe Regel, die auch die Zahl in der Uebersicht zaehlt -- Zahl und Faerbung duerfen nie
    // verschiedene Artikel meinen.
    private func isNewSinceLastVisit(_ item: ShoppingListItem) -> Bool {
        ShoppingUnread.isUnread(
            ShoppingUnread.Entry(
                createdAt: item.createdAt,
                createdBy: item.addedByUserRecordName,
                isCompleted: item.isCompleted
            ),
            since: unreadSince,
            currentUserID: ShoppingMemberDirectory.shared.currentUserID?.uuidString
        )
    }

    private func extractID(from url: URL?) -> String? {
        guard let str = url?.absoluteString, str.hasPrefix("shoppingitem://") else { return nil }
        return String(str.dropFirst("shoppingitem://".count))
    }

    @ViewBuilder
    // Drei Staerken, und die Reihenfolge ist Absicht: waehrend des Einkaufs nachgetragen ist das
    // dringendste Signal und behaelt den Balken; neu seit dem letzten Hinschauen ist nur ein
    // Hauch, damit die Liste nicht bunt wird.
    private func rowBackground(for item: ShoppingListItem) -> some View {
        Group {
            if isAddedDuringShopping(item) {
                Color(uiColor: .secondarySystemGroupedBackground)
                    .overlay(theme.primaryAccent.opacity(0.16))
                    .overlay(alignment: .leading) {
                        theme.primaryAccent.frame(width: 4)
                    }
            } else if isNewSinceLastVisit(item) {
                Color(uiColor: .secondarySystemGroupedBackground)
                    .overlay(theme.primaryAccent.opacity(0.08))
            } else {
                Color(uiColor: .secondarySystemGroupedBackground)
            }
        }
    }

    @State private var isTargeted = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(category.name)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 16)
                .textCase(.uppercase)

            VStack(spacing: 0) {
                if items.isEmpty {
                    // Statt einer gezeichneten Drop-Zone macht die Kategorie einfach Platz: die
                    // Flaeche ist unsichtbar und waechst erst, wenn der Artikel darueber schwebt.
                    // Die Resthoehe im Ruhezustand ist noetig, damit sie ueberhaupt getroffen wird.
                    Color.clear
                        .frame(height: isTargeted ? 44 : 18)
                        .contentShape(Rectangle())
                        .dropDestination(for: URL.self, action: { urls, _ in
                            let ids = urls.compactMap(extractID)
                            return onDrop(ids)
                        }, isTargeted: { targeted in
                            onTargetingChanged(targeted)
                            withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                                isTargeted = targeted
                            }
                        })
                } else {
                    ForEach(items) { item in
                        if let itemURL = URL(string: "shoppingitem://\(item.id.uuidString)") {
                            SwipeToDeleteView(isEnabled: !isShoppingMode, name: item.name, action: {
                                onDelete(item)
                            }) {
                                ShoppingItemRow(
                                    item: item,
                                    isShoppingMode: isShoppingMode,
                                    participant: participantInfo(item),
                                    onShowImage: { onShowImage(item) }
                                )
                                    .padding(.horizontal, 16)
                                    .padding(.vertical, 10)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(rowBackground(for: item))
                                    .contentShape(Rectangle())
                                    .onTapGesture {
                                        if isShoppingMode {
                                            item.isCompleted.toggle()
                                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                        } else {
                                            onEdit(item)
                                        }
                                    }
                            }
                            .draggable(itemURL) {
                                ShoppingDragPreview(
                                    item: item,
                                    onMoveStarted: onMoveStarted
                                )
                            }
                            .dropDestination(for: URL.self, action: { urls, _ in
                                let ids = urls.compactMap(extractID)
                                return onDrop(ids)
                            }, isTargeted: onTargetingChanged)
                            .id(item.id)

                            if item.id != items.last?.id {
                                Divider()
                                    .padding(.leading)
                            }
                        }
                    }
                }
            }
            .background(items.isEmpty ? Color.clear : Color(uiColor: .secondarySystemGroupedBackground))
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .dropDestination(for: URL.self, action: { urls, _ in
                let ids = urls.compactMap(extractID)
                return onDrop(ids)
            }, isTargeted: onTargetingChanged)
        }
    }
}

// Die Frage nach der Buchung gehoert in die Leiste, nicht in ein Blatt darueber: ein Dialog, der
// nach dem Einkauf aufspringt, unterbricht und gehoert strukturell zu nichts.
private struct ShoppingBookingBar: View {
    @Environment(\.appTheme) private var theme: AppTheme
    let onPickReceiptSource: (ReceiptSourceOption) -> Void
    let onBookAmount: () -> Void
    let onDismiss: () -> Void

    private var accent: Color {
        theme.primaryAccent
    }

    var body: some View {
        HStack(spacing: 12) {
            Text("Einkauf buchen")
                .font(.subheadline.weight(.semibold))

            Spacer(minLength: 4)

            Menu {
                ForEach(ReceiptSourceOption.allCases) { option in
                    if option.isAvailable {
                        Button {
                            onPickReceiptSource(option)
                        } label: {
                            Label(option.displayName, systemImage: option.systemImageName)
                        }
                    }
                }
            } label: {
                Label("Beleg", systemImage: "doc.viewfinder")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(accent)
            }

            Button(action: onBookAmount) {
                Label("Betrag", systemImage: "eurosign")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(accent)
            }
            .buttonStyle(.plain)

            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Nicht buchen")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }
}

struct ShoppingCategoryToast: View {
    let message: String
    let systemImage: String
    let onTap: (() -> Void)?

    init(message: String, systemImage: String = "folder.fill", onTap: (() -> Void)? = nil) {
        self.message = message
        self.systemImage = systemImage
        self.onTap = onTap
    }

    var body: some View {
        Group {
            if let onTap {
                Button(action: onTap) {
                    content
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(.isButton)
            } else {
                content
                    .allowsHitTesting(false)
                    .accessibilityAddTraits(.isStaticText)
            }
        }
    }

    private var content: some View {
        Label(message, systemImage: systemImage)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(.black.opacity(0.82), in: Capsule())
            .shadow(color: .black.opacity(0.18), radius: 10, y: 4)
    }
}

/// The list screen's mode switch, as a row of the bottom bar rather than a
/// button floating over the content.
///
/// A free-floating pill read as an afterthought because it belonged to nothing:
/// it hovered above the list with no structural relationship to the interface.
/// As a full-width row sharing the bottom bar's background and separated by
/// hairlines, it becomes part of the chrome instead.
///
/// It also earns its space by changing job with the mode. While planning it is
/// the entry point plus a quiet item count; while shopping it turns into the
/// live progress readout (the same information the Live Activity shows) with
/// the exit sitting exactly where the entry was.
private struct ShoppingModeBar: View {
    @Environment(\.appTheme) private var theme: AppTheme
    let isShoppingMode: Bool
    let activeCount: Int
    let completedCount: Int
    let onToggle: () -> Void

    private var accent: Color {
        theme.primaryAccent
    }

    private var totalCount: Int {
        activeCount + completedCount
    }

    private var progress: Double {
        guard totalCount > 0 else { return 0 }
        return Double(completedCount) / Double(totalCount)
    }

    var body: some View {
        Group {
            if isShoppingMode {
                shoppingModeContent
            } else {
                planningModeContent
            }
        }
        .animation(.spring(response: 0.3, dampingFraction: 0.85), value: isShoppingMode)
    }

    // Mirrors the shopping-mode row exactly: status on the left, action on the
    // right. Both modes therefore put their button in the same place, so the
    // control doesn't jump sides when the mode flips.
    private var planningModeContent: some View {
        HStack(spacing: 14) {
            if totalCount > 0 {
                Text(totalCount == 1 ? "1 Artikel" : "\(totalCount) Artikel")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 8)

            Button(action: onToggle) {
                Label("Einkaufen", systemImage: "cart.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(accent)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private var shoppingModeContent: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Text(activeCount == 0 ? "Alles erledigt" : "\(activeCount) offen")
                        .font(.subheadline.weight(.semibold))
                    Text("\(completedCount)/\(totalCount)")
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }

                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(.secondary.opacity(0.18))
                        Capsule()
                            .fill(accent)
                            .frame(width: proxy.size.width * progress)
                    }
                }
                .frame(height: 3)
                .animation(.easeInOut(duration: 0.25), value: progress)
            }

            Button("Fertig", action: onToggle)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(accent)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(completedCount) von \(totalCount) Artikeln erledigt")
    }
}

private struct ShoppingInputBar: View {
    @Environment(\.appTheme) private var theme: AppTheme
    @Environment(\.measurementSystem) private var measurementSystem
    @Binding var itemName: String
    @Binding var quantity: Double?
    @Binding var selectedUnit: String
    @Binding var inputFocusToken: UUID?

    let suggestions: [ShoppingSuggestion]
    let dueSuggestions: [ShoppingSuggestion]
    let canAdd: Bool
    let onAdd: () -> Void
    let onVoiceInput: () -> Void
    let onPhotoInput: () -> Void
    // Nach oben gemeldet: die Zeile ueber der Eingabe weicht, solange getippt wird.
    @Binding var isExpanded: Bool

    @State private var focusedField: ShoppingInputField?

    private var trimmedName: String {
        itemName.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var accent: Color {
        theme.primaryAccent
    }

    private var suggestionsByID: [String: ShoppingSuggestion] {
        Dictionary(
            (dueSuggestions + suggestions).map { (SuggestionMatcher.normalized($0.name), $0) },
            uniquingKeysWith: { first, _ in first }
        )
    }

    private var matchedSuggestions: [InputSuggestion] {
        let matches = SuggestionMatcher.matches(chips(for: suggestions), query: itemName)
        guard trimmedName.isEmpty else { return matches }

        let due = chips(for: dueSuggestions)
        let dueIDs = Set(due.map(\.id))
        return Array((due + matches.filter { !dueIDs.contains($0.id) }).prefix(12))
    }

    private func chips(for suggestions: [ShoppingSuggestion]) -> [InputSuggestion] {
        suggestions.map { suggestion in
            InputSuggestion(
                id: SuggestionMatcher.normalized(suggestion.name),
                title: suggestion.name,
                detail: detail(for: suggestion)
            )
        }
    }

    private func detail(for suggestion: ShoppingSuggestion) -> String? {
        guard suggestion.quantity != 1 || suggestion.unit != ShoppingUnit.defaultUnit else { return nil }
        return ShoppingUnit.quantityLabel(quantity: suggestion.quantity, unit: suggestion.unit, system: measurementSystem)
    }

    private func applySuggestion(_ selection: InputSuggestion) {
        guard let suggestion = suggestionsByID[selection.id] else { return }
        withAnimation(nil) {
            itemName = suggestion.name
            quantity = suggestion.quantity
            selectedUnit = suggestion.unit
        }
        UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.7)
    }

    // Solange niemand im Feld steht und nichts drinsteht, ist die Leiste eine Zeile mit zwei
    // Wegen hinein: tippen, sprechen oder fotografieren. Menge und Einheit gehoeren erst dazu,
    // wenn es einen Artikel gibt, auf den sie sich beziehen koennen.
    private var inputRow: some View {
        HStack(spacing: InputBarStyle.barSpacing) {
            HStack(spacing: InputBarStyle.fieldContentSpacing) {
                Image(systemName: "cart")
                    .font(.body.weight(.medium))
                    .foregroundStyle(.secondary)

                SelectAllShoppingTextField(
                    placeholder: "Artikel hinzufügen",
                    text: $itemName,
                    focusedField: $focusedField,
                    field: .name,
                    returnKeyType: .done,
                    borderStyle: .none,
                    selectsAllOnFocus: false,
                    font: InputBarStyle.textFieldFont,
                    suppressesSystemSuggestions: true,
                    onSubmit: {
                        if canAdd {
                            onAdd()
                        } else if trimmedName.isEmpty {
                            focusedField = nil
                        }
                    }
                )
                .frame(height: InputBarStyle.fieldHeight)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .inputFieldSurface()

            // Zwei gleich grosse Knoepfe dicht nebeneinander: sie sind zwei Wege in dieselbe
            // Eingabe und sollen als Paar lesbar sein, nicht als Haupt- und Nebenknopf.
            if !shouldExpand, CameraPhotoPicker.isAvailable {
                AccentCircleButton(systemImage: "camera.fill", accent: accent) {
                    focusedField = nil
                    onPhotoInput()
                }
                .accessibilityLabel("Artikel fotografieren")
                .transition(.scale.combined(with: .opacity))
            }

            AccentCircleButton(
                systemImage: primaryAction.systemImageName,
                accent: accent,
                isEnabled: primaryAction != .disabled
            ) {
                switch primaryAction {
                case .add:
                    onAdd()
                    focusedField = .name
                case .voiceInput:
                    focusedField = nil
                    onVoiceInput()
                case .disabled:
                    break
                }
            }
            .accessibilityLabel(primaryAction.accessibilityLabel)
            .animation(.easeInOut(duration: 0.18), value: primaryAction)
        }
    }

    // Menge und Einheit stehen frei unter der Zeile, nicht in der Kapsel: sie gehoeren zur
    // Eingabe, sind aber kein Text -- und die Kapsel bleibt so immer einzeilig.
    private var quantityRow: some View {
        HStack(spacing: 8) {
            SelectAllShoppingDecimalField(
                placeholder: "Menge",
                value: $quantity,
                focusedField: $focusedField,
                field: .quantity,
                onSubmit: {
                    if canAdd {
                        onAdd()
                        focusedField = .name
                    }
                }
            )
            .frame(width: 44, height: 28)
            .padding(.horizontal, 8)
            .background(.secondary.opacity(0.12), in: Capsule())

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(ShoppingUnit.quickUnits(for: measurementSystem), id: \.self) { unit in
                        Button(ShoppingUnit.displayName(unit)) {
                            withAnimation(nil) {
                                selectedUnit = unit
                            }
                        }
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(
                            selectedUnit == unit ? accent : Color.secondary.opacity(0.12),
                            in: Capsule()
                        )
                        .foregroundStyle(selectedUnit == unit ? .white : .primary)
                        .transaction { transaction in
                            transaction.animation = nil
                            transaction.disablesAnimations = true
                        }
                    }
                }
            }
            .frame(height: 30)
        }
    }

    private var shouldExpand: Bool {
        focusedField != nil || !trimmedName.isEmpty
    }

    private var primaryAction: ShoppingInputBarAction {
        if canAdd { return .add }
        return shouldExpand ? .disabled : .voiceInput
    }


    // Kein eigener Rahmen: den bringt die umschliessende ShoppingBottomBar mit, damit Modus-Zeile
    // und Eingabe als eine Flaeche gelesen werden.
    //
    // Drei Ebenen statt eines Blocks: Vorschlaege darueber, die Eingabezeile mit ihren Knoepfen,
    // Menge und Einheit darunter. Vorher steckte alles in derselben Kapsel -- die war fuer eine
    // Zeile gedacht, wuchs zum Kasten und liess den Knopf daneben schweben.
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if shouldExpand, !matchedSuggestions.isEmpty {
                SuggestionChipsRow(
                    suggestions: matchedSuggestions,
                    accent: accent,
                    onSelect: applySuggestion
                )
                .frame(height: 32)
            }

            inputRow

            if shouldExpand {
                quantityRow
            }
        }
        .padding(.horizontal)
        .padding(.vertical, InputBarStyle.barVerticalPadding)
        .onChange(of: shouldExpand, initial: true) { _, newValue in
            isExpanded = newValue
        }
        .onChange(of: inputFocusToken, initial: true) { _, token in
            guard token != nil else { return }
            focusedField = .name
            inputFocusToken = nil
        }
    }
}

/// Single surface at the bottom of the list screen: mode row on top, add-item
/// row below, one shared background. Composing them here (instead of letting
/// each element bring its own background and float independently) is what makes
/// the shopping toggle read as part of the interface.
private struct ShoppingBottomBar: View {
    let isShoppingMode: Bool
    let activeCount: Int
    let completedCount: Int
    let onToggleShoppingMode: () -> Void

    @Binding var itemName: String
    @Binding var quantity: Double?
    @Binding var selectedUnit: String
    @Binding var inputFocusToken: UUID?
    let suggestions: [ShoppingSuggestion]
    let dueSuggestions: [ShoppingSuggestion]
    let canAdd: Bool
    let onAdd: () -> Void
    let onVoiceInput: () -> Void
    let onPhotoInput: () -> Void

    @State private var isInputExpanded = false

    var showsBookingPrompt: Bool = false
    var onPickReceiptSource: (ReceiptSourceOption) -> Void = { _ in }
    var onBookAmount: () -> Void = {}
    var onDismissBooking: () -> Void = {}

    var body: some View {
        VStack(spacing: 0) {
            Divider()

            if showsBookingPrompt {
                ShoppingBookingBar(
                    onPickReceiptSource: onPickReceiptSource,
                    onBookAmount: onBookAmount,
                    onDismiss: onDismissBooking
                )

                Divider()
                    .padding(.leading, 16)
            }

            // Waehrend getippt wird, zaehlt nur die Eingabe. Die Zeile weicht ihr -- das haelt
            // nebenbei die Hoehe der Leiste stabil, weil dafuer Menge und Einheit erscheinen.
            if !isInputExpanded {
                ShoppingModeBar(
                    isShoppingMode: isShoppingMode,
                    activeCount: activeCount,
                    completedCount: completedCount,
                    onToggle: onToggleShoppingMode
                )

                Divider()
                    .padding(.leading, 16)
            }

            ShoppingInputBar(
                itemName: $itemName,
                quantity: $quantity,
                selectedUnit: $selectedUnit,
                inputFocusToken: $inputFocusToken,
                suggestions: suggestions,
                dueSuggestions: dueSuggestions,
                canAdd: canAdd,
                onAdd: onAdd,
                onVoiceInput: onVoiceInput,
                onPhotoInput: onPhotoInput,
                isExpanded: $isInputExpanded
            )
        }
        .background(Color(uiColor: .systemGroupedBackground))
    }
}

private struct ShoppingCompletedSection: View {
    let items: [ShoppingListItem]
    let participantInfo: (ShoppingListItem) -> ShoppingItemParticipantInfo?
    let onShowImage: (ShoppingListItem) -> Void
    let onDelete: (ShoppingListItem) -> Void
    let onUncomplete: (ShoppingListItem) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Abgehakt")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 16)
                .textCase(.uppercase)

            VStack(spacing: 0) {
                ForEach(items) { item in
                    row(for: item)

                    if item.id != items.last?.id {
                        Divider()
                            .padding(.leading)
                    }
                }
            }
            .background(Color(uiColor: .secondarySystemGroupedBackground))
            .clipShape(RoundedRectangle(cornerRadius: 10))
        }
    }

    private func row(for item: ShoppingListItem) -> some View {
        SwipeToDeleteView(name: item.name, action: { onDelete(item) }) {
            ShoppingItemRow(
                item: item,
                isShoppingMode: true,
                participant: participantInfo(item),
                onShowImage: { onShowImage(item) }
            )
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(uiColor: .secondarySystemGroupedBackground))
                .contentShape(Rectangle())
                .onTapGesture { onUncomplete(item) }
        }
    }
}

private struct ShoppingItemRow: View {
    @Environment(\.appTheme) private var theme: AppTheme
    @Environment(\.measurementSystem) private var measurementSystem
    @Bindable var item: ShoppingListItem
    let isShoppingMode: Bool
    let participant: ShoppingItemParticipantInfo?
    let onShowImage: () -> Void

    private static let participantAvatarDiameter: CGFloat = 34

    private var themeAccent: Color {
        theme.primaryAccent
    }

    var body: some View {
        HStack(spacing: 12) {
            if isShoppingMode {
                Image(systemName: item.isCompleted ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(item.isCompleted ? themeAccent : .secondary)
            }

            if let thumbnail = item.imageThumbnailData {
                ShoppingItemThumbnail(data: thumbnail, size: 34)
                    .onTapGesture(perform: onShowImage)
            }

            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(item.name)
                    .font(.headline)
                    .strikethrough(item.isCompleted)
                    .foregroundStyle(item.isCompleted ? .secondary : .primary)

                if isShoppingMode && item.quantity != 1 {
                    Text(ShoppingUnit.quantityLabel(quantity: item.quantity, unit: item.unit, system: measurementSystem))
                        .font(.subheadline.bold())
                        .foregroundStyle(themeAccent)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(themeAccent.opacity(0.15))
                        .clipShape(Capsule())
                } else {
                    Text(ShoppingUnit.quantityLabel(quantity: item.quantity, unit: item.unit, system: measurementSystem))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }

            Spacer()

            if let participant {
                ShoppingParticipantAvatar(
                    displayName: participant.displayName,
                    identityKey: participant.identityKey,
                    colorSlot: participant.colorSlot,
                    photoData: participant.photoData,
                    diameter: Self.participantAvatarDiameter
                )
            }
        }
        .frame(minHeight: Self.participantAvatarDiameter)
        .padding(.vertical, 2)
    }
}

private struct ShoppingItemThumbnail: View {
    let data: Data
    let size: CGFloat

    @State private var image: UIImage?

    private var cornerRadius: CGFloat { size / 5.5 }

    var body: some View {
        RoundedRectangle(cornerRadius: cornerRadius)
            .fill(Color(uiColor: .tertiarySystemFill))
            .frame(width: size, height: size)
            .overlay {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius))
            .task(id: data.count) {
                image = UIImage(data: data)
            }
    }
}

private struct ShoppingDragPreview: View {
    @Environment(\.measurementSystem) private var measurementSystem
    let item: ShoppingListItem
    let onMoveStarted: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "cart")
                .foregroundStyle(.blue)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.name)
                    .font(.headline)
                Text(ShoppingUnit.quantityLabel(quantity: item.quantity, unit: item.unit, system: measurementSystem))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
        .onAppear {
            onMoveStarted()
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        }
    }
}

private enum ShoppingInputField {
    case name
    case quantity
}

private enum ShoppingInputBarAction: Equatable {
    case add
    case voiceInput
    case disabled

    var systemImageName: String {
        switch self {
        case .add, .disabled: "plus"
        case .voiceInput: "mic.fill"
        }
    }

    var accessibilityLabel: String {
        switch self {
        case .add, .disabled: String(localized: "Artikel hinzufügen")
        case .voiceInput: String(localized: "Artikel diktieren")
        }
    }
}

private struct SelectAllShoppingTextField: UIViewRepresentable {
    let placeholder: LocalizedStringResource
    @Binding var text: String
    @Binding var focusedField: ShoppingInputField?
    let field: ShoppingInputField
    let returnKeyType: UIReturnKeyType
    var borderStyle: UITextField.BorderStyle = .roundedRect
    var selectsAllOnFocus: Bool = true
    var font: UIFont = .preferredFont(forTextStyle: .body)
    var suppressesSystemSuggestions: Bool = false
    let onSubmit: () -> Void

    func makeUIView(context: Context) -> UITextField {
        let textField = UITextField()
        textField.placeholder = String(localized: placeholder)
        textField.borderStyle = borderStyle
        textField.returnKeyType = returnKeyType
        textField.font = font
        textField.adjustsFontForContentSizeCategory = true
        if suppressesSystemSuggestions {
            textField.autocorrectionType = .no
            textField.spellCheckingType = .no
            textField.inlinePredictionType = .no
        }
        textField.delegate = context.coordinator
        textField.addTarget(context.coordinator, action: #selector(Coordinator.textDidChange(_:)), for: .editingChanged)
        textField.setContentHuggingPriority(.defaultHigh, for: .vertical)
        textField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return textField
    }

    func updateUIView(_ uiView: UITextField, context: Context) {
        context.coordinator.parent = self
        if uiView.text != text {
            uiView.text = text
        }

        if focusedField == field, !uiView.isFirstResponder {
            uiView.becomeFirstResponder()
        } else if focusedField != field, uiView.isFirstResponder {
            uiView.resignFirstResponder()
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    final class Coordinator: NSObject, UITextFieldDelegate {
        var parent: SelectAllShoppingTextField

        init(parent: SelectAllShoppingTextField) {
            self.parent = parent
        }

        func textFieldDidBeginEditing(_ textField: UITextField) {
            parent.focusedField = parent.field
            guard parent.selectsAllOnFocus else { return }
            DispatchQueue.main.async {
                textField.selectAll(nil)
            }
        }

        func textFieldDidEndEditing(_ textField: UITextField) {
            if parent.focusedField == parent.field {
                parent.focusedField = nil
            }
        }

        func textFieldShouldReturn(_ textField: UITextField) -> Bool {
            parent.onSubmit()
            return false
        }

        @objc func textDidChange(_ textField: UITextField) {
            parent.text = textField.text ?? ""
        }
    }
}

private struct SelectAllShoppingDecimalField: UIViewRepresentable {
    let placeholder: LocalizedStringResource
    @Binding var value: Double?
    @Binding var focusedField: ShoppingInputField?
    let field: ShoppingInputField
    let onSubmit: () -> Void

    func makeUIView(context: Context) -> UITextField {
        let textField = UITextField()
        textField.placeholder = String(localized: placeholder)
        textField.borderStyle = .none // Modern: No old-school borders
        textField.backgroundColor = .clear
        textField.keyboardType = .decimalPad
        textField.returnKeyType = .done
        textField.textAlignment = .left
        textField.font = UIFont.preferredFont(forTextStyle: .body)
        textField.adjustsFontForContentSizeCategory = true
        textField.delegate = context.coordinator
        textField.addTarget(context.coordinator, action: #selector(Coordinator.textDidChange(_:)), for: .editingChanged)
        
        // Ensure it doesn't take more space than needed
        textField.setContentHuggingPriority(.defaultHigh, for: .vertical)
        textField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        
        return textField
    }

    func updateUIView(_ uiView: UITextField, context: Context) {
        context.coordinator.parent = self
        let formattedValue = value.map { $0.formattedForShopping } ?? ""
        
        // Only update text if it's different and user is NOT typing
        if uiView.text != formattedValue, !uiView.isFirstResponder {
            uiView.text = formattedValue
        }

        if focusedField == field {
            if !uiView.isFirstResponder {
                uiView.becomeFirstResponder()
            }
        } else if uiView.isFirstResponder {
            uiView.resignFirstResponder()
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    final class Coordinator: NSObject, UITextFieldDelegate {
        var parent: SelectAllShoppingDecimalField

        init(parent: SelectAllShoppingDecimalField) {
            self.parent = parent
        }

        func textFieldDidBeginEditing(_ textField: UITextField) {
            parent.focusedField = parent.field
            DispatchQueue.main.async {
                textField.selectAll(nil)
            }
        }

        func textFieldDidEndEditing(_ textField: UITextField) {
            if parent.focusedField == parent.field {
                parent.focusedField = nil
            }
        }

        func textFieldShouldReturn(_ textField: UITextField) -> Bool {
            parent.onSubmit()
            return false
        }

        @objc func textDidChange(_ textField: UITextField) {
            let normalizedText = (textField.text ?? "").replacingOccurrences(of: ",", with: ".")
            parent.value = Double(normalizedText)
        }
    }
}

/// Full add/rename/reorder/delete UI for a single layout's categories.
/// Embedded in `ShoppingLayoutDetailView` (reached from "Layouts verwalten"),
/// so a layout's categories can be managed even without first assigning it to
/// a list -- and so they are managed in exactly one place.
private struct ShoppingCategoryListEditor: View {
    @Environment(\.modelContext) private var modelContext
    @Bindable var layout: ShoppingLayout

    // Fetched unfiltered and scoped down below: categories/rules/items are shared
    // model types across ALL layouts, so a naive global query here would let a
    // rename in one layout bleed into every other layout that happens to reuse
    // the same category name (e.g. the "Sonstiges" fallback every layout gets).
    @Query(sort: \ShoppingListItem.createdAt, order: .reverse) private var allItems: [ShoppingListItem]
    @Query(sort: \ShoppingCategoryRule.updatedAt, order: .reverse) private var allCategoryRules: [ShoppingCategoryRule]

    @State private var newCategoryName = ""
    @FocusState private var isTextFieldFocused: Bool

    private var categories: [ShoppingCategory] {
        layout.categories
    }

    private var items: [ShoppingListItem] {
        allItems.filter { $0.list?.layout?.id == layout.id }
    }

    private var categoryRules: [ShoppingCategoryRule] {
        allCategoryRules.filter { $0.layout?.id == layout.id }
    }

    private var sortedCategories: [ShoppingCategory] {
        layout.categories.sorted { $0.sortOrder < $1.sortOrder }
    }

    private var trimmedName: String {
        newCategoryName.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        Group {
            Section("Neue Kategorie") {
                HStack {
                    TextField("Name", text: $newCategoryName)
                        .focused($isTextFieldFocused)
                        .onSubmit { addCategory() }
                    Button("Hinzufügen") { addCategory() }
                        .disabled(trimmedName.isEmpty)
                }
            }

            Section("Reihenfolge") {
                if sortedCategories.isEmpty {
                    Text("Keine Kategorien")
                        .foregroundStyle(.secondary)
                } else {
                    // Renaming used to require tapping a row to open a
                    // sheet/alert with its own "Sichern" button -- a separate
                    // confirmation step, and (nested three presentation layers
                    // deep under "Layouts verwalten") the thing that kept
                    // getting torn down right after opening. Editing the name
                    // directly in the row removes both problems: no modal to
                    // present at all, and every keystroke saves immediately.
                    ForEach(sortedCategories) { category in
                        VStack(alignment: .leading, spacing: 2) {
                            TextField("Name", text: renameBinding(for: category))
                                .textInputAutocapitalization(.words)

                            if isDuplicateName(category) {
                                Text("Name bereits vergeben")
                                    .font(.caption2)
                                    .foregroundStyle(.red)
                            }
                        }
                    }
                    .onMove(perform: moveCategories)
                    .onDelete(perform: deleteCategories)
                }
            }
        }
    }

    private func addCategory() {
        guard !trimmedName.isEmpty else { return }
        let nextOrder = (categories.map(\.sortOrder).max() ?? -1) + 1
        modelContext.insert(ShoppingCategory(name: trimmedName, sortOrder: nextOrder, layout: layout))
        // Commit immediately instead of waiting for the context's autosave.
        // The rows are driven by the `layout.categories` relationship, and on
        // the Enter path the pending insert wasn't flushed until some later
        // autosave tick -- which is why a submitted category showed up seconds
        // after a tapped one appeared instantly.
        try? modelContext.save()
        newCategoryName = ""

        // Re-assert focus on the next runloop turn. Return key = UIKit resigns
        // first responder, and setting focus back synchronously fights that
        // teardown mid-flight: the keyboard fully collapses and rebuilds, and
        // the List (in edit mode) re-lays out with it. Deferring by one tick
        // keeps the keyboard up and the insert renders right away.
        DispatchQueue.main.async {
            isTextFieldFocused = true
        }
    }

    private func moveCategories(from source: IndexSet, to destination: Int) {
        var ordered = sortedCategories
        ordered.move(fromOffsets: source, toOffset: destination)
        for (index, category) in ordered.enumerated() {
            category.sortOrder = index
        }
    }

    private func deleteCategories(_ offsets: IndexSet) {
        let ordered = sortedCategories
        for index in offsets {
            modelContext.delete(ordered[index])
        }
        for (index, category) in sortedCategories.enumerated() {
            category.sortOrder = index
        }
    }

    private func isDuplicateName(_ category: ShoppingCategory) -> Bool {
        let trimmed = category.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        return categories.contains { other in
            other.id != category.id
                && other.name.trimmingCharacters(in: .whitespacesAndNewlines).localizedCaseInsensitiveCompare(trimmed) == .orderedSame
        }
    }

    /// Live-renames a category as the user types, with no separate save step.
    /// Every keystroke also cascades the old -> new name to any items/rules
    /// still tagged with the previous name, so nothing silently falls out of
    /// its category mid-edit.
    private func renameBinding(for category: ShoppingCategory) -> Binding<String> {
        Binding(
            get: { category.name },
            set: { newValue in
                let oldName = category.name
                guard newValue != oldName else { return }
                category.name = newValue

                for item in items where item.categoryName == oldName {
                    item.categoryName = newValue
                }
                for rule in categoryRules where rule.categoryName == oldName {
                    rule.categoryName = newValue
                    rule.updatedAt = Date()
                }
            }
        )
    }
}

private struct ShoppingItemEditor: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.measurementSystem) private var measurementSystem
    @Environment(\.dateDisplayFormat) private var dateDisplayFormat
    @Query(filter: #Predicate<UserSettings> { $0.id == "singleton" }) private var settings: [UserSettings]
    @Bindable var item: ShoppingListItem
    @State private var focusedField: ShoppingInputField?
    @State private var showingCamera = false
    @State private var selectedPhoto: PhotosPickerItem?
    @State private var showingImage = false
    
    private var displayedUnit: String {
        ShoppingUnit.converted(quantity: item.quantity, unit: item.unit, to: measurementSystem).unit
    }

    private var availableUnits: [String] {
        var units = ShoppingUnit.quickUnits(for: measurementSystem)
        if !units.contains(displayedUnit) {
            units.append(displayedUnit)
        }
        return units
    }

    private var editedQuantity: Binding<Double?> {
        Binding(
            get: { ShoppingUnit.converted(quantity: item.quantity, unit: item.unit, to: measurementSystem).quantity },
            set: { newValue in
                let unit = displayedUnit
                item.quantity = newValue ?? 0
                item.unit = unit
            }
        )
    }

    private var editedUnit: Binding<String> {
        Binding(
            get: { displayedUnit },
            set: { newUnit in
                item.quantity = ShoppingUnit.converted(quantity: item.quantity, unit: item.unit, to: measurementSystem).quantity
                item.unit = newUnit
            }
        )
    }
    
    // In der Zeile bleibt der eigene Artikel ohne Bild -- hier steht der Urheber trotzdem, auch
    // wenn man es selbst war. Die Zeile soll ruhig bleiben, die Detailansicht vollstaendig sein.
    @ViewBuilder
    private var authorSection: some View {
        if let listID = item.list?.id,
           ShoppingMemberDirectory.shared.isShared(listID: listID),
           let author {
            Section {
                HStack(spacing: 12) {
                    ShoppingParticipantAvatar(
                        displayName: author.displayName,
                        identityKey: author.identityKey,
                        colorSlot: author.colorSlot,
                        photoData: author.photoData,
                        diameter: 36
                    )

                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: author.displayName)
                        Text(item.createdAt.formatted(
                            DateDisplay.styled(.dateTime.day().month().year().hour().minute(), format: dateDisplayFormat)
                        ))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                }
            } header: {
                Text("Hinzugefügt von")
            }
        }
    }

    private var author: ShoppingItemParticipantInfo? {
        let directory = ShoppingMemberDirectory.shared
        let creator = item.addedByUserRecordName.flatMap(UUID.init(uuidString:))

        guard let creator, !directory.isCurrentUser(creator) else {
            return ShoppingItemParticipantInfo(
                displayName: String(localized: "Du"),
                identityKey: directory.currentUserID?.uuidString ?? "me",
                colorSlot: settings.first?.shareAvatarColorSlot,
                photoData: settings.first?.shareAvatarPhotoData
            )
        }

        return ShoppingItemParticipantInfo(
            displayName: directory.displayName(for: creator) ?? String(localized: "Unbekannt"),
            identityKey: creator.uuidString,
            colorSlot: directory.colorSlot(for: creator),
            photoData: directory.photo(for: creator)
        )
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Details") {
                    HStack {
                        Text("Name")
                        Spacer()
                        SelectAllShoppingTextField(
                            placeholder: "Name",
                            text: $item.name,
                            focusedField: $focusedField,
                            field: .name,
                            returnKeyType: .next,
                            onSubmit: { focusedField = .quantity }
                        )
                        .frame(width: 200, height: 32)
                    }
                    
                    HStack {
                        Text("Menge")
                        Spacer()
                        SelectAllShoppingDecimalField(
                            placeholder: "Menge",
                            value: editedQuantity,
                            focusedField: $focusedField,
                            field: .quantity,
                            onSubmit: { focusedField = nil }
                        )
                        .frame(width: 100, height: 32)
                    }
                    
                    Picker("Einheit", selection: editedUnit) {
                        ForEach(availableUnits, id: \.self) { unit in
                            Text(ShoppingUnit.displayName(unit)).tag(unit)
                        }
                    }
                    .pickerStyle(.navigationLink)
                }

                Section("Bild") {
                    if let thumbnail = item.imageThumbnailData {
                        Button {
                            showingImage = true
                        } label: {
                            HStack(spacing: 12) {
                                ShoppingItemThumbnail(data: thumbnail, size: 64)

                                Text("Vergrößern")
                                    .foregroundStyle(.primary)

                                Spacer()

                                Image(systemName: "arrow.up.left.and.arrow.down.right")
                                    .foregroundStyle(.secondary)
                            }
                        }

                        Button("Bild entfernen", role: .destructive) {
                            item.imageData = nil
                            item.imageThumbnailData = nil
                        }
                    } else {
                        if CameraPhotoPicker.isAvailable {
                            Button {
                                showingCamera = true
                            } label: {
                                Label("Foto aufnehmen", systemImage: "camera")
                            }
                        }

                        PhotosPicker(selection: $selectedPhoto, matching: .images, photoLibrary: .shared()) {
                            Label("Aus Fotos wählen", systemImage: "photo.on.rectangle")
                        }
                    }
                }

                authorSection
            }
            .navigationTitle("Artikel bearbeiten")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fertig") { dismiss() }
                }
            }
            .fullScreenCover(isPresented: $showingCamera) {
                CameraPhotoPicker(
                    onCapture: { data in
                        showingCamera = false
                        attachImage(data)
                    },
                    onCancel: { showingCamera = false }
                )
                .ignoresSafeArea()
            }
            .sheet(isPresented: $showingImage) {
                ShoppingItemImageViewer(item: item)
            }
            .onChange(of: selectedPhoto) { _, photo in
                guard let photo else { return }
                selectedPhoto = nil
                Task {
                    guard let data = try? await PhotoImport.data(from: photo) else { return }
                    attachImage(data)
                }
            }
        }
    }

    private func attachImage(_ data: Data) {
        guard let prepared = ShoppingItemImage.prepare(data) else { return }
        item.imageData = prepared.full
        item.imageThumbnailData = prepared.thumbnail
        UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
    }
}

private struct ShoppingItemImageViewer: View {
    let item: ShoppingListItem

    private var documents: [ReceiptDocument] {
        guard let data = item.imageData else { return [] }
        return [
            ReceiptDocument(
                id: item.id,
                fileName: item.name,
                typeIdentifier: UTType.jpeg.identifier,
                data: data
            )
        ]
    }

    var body: some View {
        ReceiptViewer(documents: documents)
    }
}

struct ShoppingCategoryResolution {
    let categoryName: String
    let shouldRemember: Bool
}

/// Re-files a list's items into a different layout's categories.
///
/// Categories belong to a layout, so an item's `categoryName` is only
/// meaningful within the layout it was filed under. Switching a list to another
/// layout used to leave its items pointing at category names that don't exist
/// there -- the items were still in the database but rendered under no section,
/// so they simply vanished from the screen.
///
/// Every item is treated as if it were being added to the new layout for the
/// first time: a rule already learned for this layout wins outright, otherwise
/// the normal classifier picks the best-fitting category and its verdict is
/// remembered, so switching back and forth is instant afterwards.
///
/// Shared by the layout dropdown on the list screen and by the layout picker in
/// the list editor, so both paths behave identically.
enum ShoppingLayoutRefiler {
    @MainActor
    static func refileItems(of list: ShoppingList, into layout: ShoppingLayout, context: ModelContext) async {
        // Fetched rather than read off a @Query: for a layout created moments
        // ago the @Query arrays haven't caught up with the inserts yet.
        var targetCategories = ((try? context.fetch(
            FetchDescriptor<ShoppingCategory>(sortBy: [SortDescriptor(\.sortOrder)])
        )) ?? []).filter { $0.layout?.id == layout.id }

        if targetCategories.isEmpty {
            for (index, name) in ShoppingCategoryDefaults.names.enumerated() {
                let category = ShoppingCategory(name: name, sortOrder: index, layout: layout)
                context.insert(category)
                targetCategories.append(category)
            }
        }

        var targetNames = targetCategories.map(\.name)
        if !targetNames.contains(ShoppingCategoryDefaults.fallbackName) {
            let nextSortOrder = (targetCategories.map(\.sortOrder).max() ?? 0) + 1
            context.insert(
                ShoppingCategory(
                    name: ShoppingCategoryDefaults.fallbackName,
                    sortOrder: nextSortOrder,
                    layout: layout
                )
            )
            targetNames.append(ShoppingCategoryDefaults.fallbackName)
        }

        let rules = ((try? context.fetch(
            FetchDescriptor<ShoppingCategoryRule>(sortBy: [SortDescriptor(\.updatedAt, order: .reverse)])
        )) ?? []).filter { $0.layout?.id == layout.id }

        let listID = list.id
        let itemsToRefile = ((try? context.fetch(
            FetchDescriptor<ShoppingListItem>(sortBy: [SortDescriptor(\.createdAt, order: .reverse)])
        )) ?? []).filter { $0.list?.id == listID }

        guard !itemsToRefile.isEmpty else {
            try? context.save()
            return
        }

        // Grows as items are placed, so later items can be matched against
        // items already filed in this layout -- the same signal a fresh add
        // gets from the existing list contents.
        var placedItems: [ShoppingListItem] = []

        let fallbackName = targetNames.first { $0 == ShoppingCategoryDefaults.fallbackName }
            ?? ShoppingCategoryDefaults.fallbackName

        for item in itemsToRefile {
            if let learned = ShoppingCategoryRuleStore.learnedCategoryName(
                for: item.name,
                availableCategories: targetNames,
                rules: rules
            ) {
                item.categoryName = learned
                placedItems.append(item)
                continue
            }

            let resolution = await ShoppingCategoryResolver.resolve(
                itemName: item.name,
                categoryNames: targetNames,
                existingItems: placedItems,
                categoryRules: rules
            )
            item.categoryName = resolution.categoryName
            placedItems.append(item)

            // Nicht an `shouldRemember` gebunden: was in diesem Layout einmal irgendwo gelandet
            // ist, soll dort bleiben. Sonst ordnet jeder Wechsel alles neu ein -- und womoeglich
            // anders als beim letzten Mal.
            guard ShoppingLayoutMemory.shouldRemember(resolution.categoryName, fallbackName: fallbackName) else {
                continue
            }
            ShoppingCategoryRuleStore.remember(
                categoryName: resolution.categoryName,
                itemName: item.name,
                layout: layout,
                in: context
            )
        }

        try? context.save()
    }
}

private struct ShoppingReadOnlyBanner: View {
    let ownerName: String?
    var isLockedBySubscription = false
    var isLockedByOwnPlan = false

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "eye")
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text("Nur lesen")
                    .font(.subheadline.weight(.semibold))
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))
    }

    private var subtitle: String {
        // Eine eigene Liste ohne Abo: der Einkauf bleibt kostenlos, aber **eigene** Listen sind
        // der bezahlte Teil davon. Mitmachen in einer fremden geht weiter.
        if isLockedByOwnPlan {
            return String(localized: "Eigene Listen gehören zu YuTrack Pro. In Listen, zu denen du eingeladen wurdest, kannst du weiterhin alles ändern.")
        }
        // Der Grund gehoert dazu: "nur lesen" ohne ihn sieht wie ein Fehler aus, und in diesem
        // Fall kann der Nutzer sogar etwas dagegen tun.
        if isLockedBySubscription {
            guard let ownerName, !ownerName.isEmpty else {
                return String(localized: "Die Liste lässt sich ändern, sobald ihr Eigentümer wieder YuTrack Pro hat.")
            }
            return String(localized: "\(ownerName) hat gerade kein YuTrack Pro. Die Liste bleibt lesbar und lässt sich wieder ändern, sobald das Abo läuft – oder wenn die Liste an jemanden mit Pro übergeben wird.")
        }
        guard let ownerName, !ownerName.isEmpty else {
            return String(localized: "Diese Liste wurde dir nur zum Lesen freigegeben.")
        }
        return String(localized: "\(ownerName) hat dir diese Liste nur zum Lesen freigegeben.")
    }
}

enum ShoppingCategoryResolver {
    static func resolve(
        itemName: String,
        categoryNames: [String],
        existingItems: [ShoppingListItem],
        categoryRules: [ShoppingCategoryRule]
    ) async -> ShoppingCategoryResolution {
        let fallbackName = categoryNames.first { $0 == ShoppingCategoryDefaults.fallbackName }
            ?? categoryNames.first
            ?? ShoppingCategoryDefaults.fallbackName
        let normalizedName = ShoppingCategoryDefaults.normalized(itemName)

        guard !normalizedName.isEmpty, !categoryNames.isEmpty else {
            return ShoppingCategoryResolution(categoryName: fallbackName, shouldRemember: false)
        }

        if let learnedCategory = categoryRules.first(where: { rule in
            rule.normalizedItemName == normalizedName && categoryNames.contains(rule.categoryName)
        })?.categoryName {
            return ShoppingCategoryResolution(categoryName: learnedCategory, shouldRemember: false)
        }

        if let modelCategory = await FoundationShoppingCategoryClassifier.classify(
            itemName: itemName,
            categoryNames: categoryNames,
            fallbackName: fallbackName
        ) {
            return ShoppingCategoryResolution(categoryName: modelCategory, shouldRemember: modelCategory != fallbackName)
        }

        return resolveSynchronously(
            itemName: itemName,
            categoryNames: categoryNames,
            existingItems: existingItems,
            categoryRules: categoryRules
        )
    }

    static func resolveSynchronously(
        itemName: String,
        categoryNames: [String],
        existingItems: [ShoppingListItem],
        categoryRules: [ShoppingCategoryRule]
    ) -> ShoppingCategoryResolution {
        let fallbackName = categoryNames.first { $0 == ShoppingCategoryDefaults.fallbackName }
            ?? categoryNames.first
            ?? ShoppingCategoryDefaults.fallbackName
        let normalizedName = ShoppingCategoryDefaults.normalized(itemName)

        guard !normalizedName.isEmpty, !categoryNames.isEmpty else {
            return ShoppingCategoryResolution(categoryName: fallbackName, shouldRemember: false)
        }

        if let learnedCategory = categoryRules.first(where: { rule in
            rule.normalizedItemName == normalizedName && categoryNames.contains(rule.categoryName)
        })?.categoryName {
            return ShoppingCategoryResolution(categoryName: learnedCategory, shouldRemember: false)
        }

        guard let embedding = ShoppingCategoryEmbedding.best() else {
            ShoppingCategoryDiagnostics.reportNoEmbedding()
            return ShoppingCategoryResolution(categoryName: fallbackName, shouldRemember: false)
        }
        ShoppingCategoryDiagnostics.reportEmbedding(embedding.kind)

        let candidates = categoryNames.map { categoryName in
            let matchingItems = existingItems
                .filter { $0.categoryName == categoryName }
                .map(\.name)
            let matchingRules = categoryRules
                .filter { $0.categoryName == categoryName }
                .map(\.normalizedItemName)
            return ShoppingCategoryCandidate(
                categoryName: categoryName,
                phrases: [categoryName] + matchingItems + matchingRules,
                hasLearnedEvidence: !matchingItems.isEmpty || !matchingRules.isEmpty
            )
        }

        let scoredCandidates = candidates.compactMap { candidate -> (categoryName: String, distance: Double, hasLearnedEvidence: Bool)? in
            let distances = candidate.phrases.compactMap { phrase -> Double? in
                let normalizedPhrase = ShoppingCategoryDefaults.normalized(phrase)
                guard !normalizedPhrase.isEmpty else { return nil }
                let distance = embedding.distance(between: normalizedName, and: normalizedPhrase)
                guard distance.isFinite, distance < 1.5 else { return nil }
                return distance
            }

            guard let bestDistance = distances.min() else { return nil }
            return (candidate.categoryName, bestDistance, candidate.hasLearnedEvidence)
        }
        .sorted { $0.distance < $1.distance }

        guard let bestCandidate = scoredCandidates.first,
              bestCandidate.categoryName != fallbackName else {
            return ShoppingCategoryResolution(categoryName: fallbackName, shouldRemember: false)
        }

        let secondBestDistance = scoredCandidates.dropFirst().first?.distance ?? 2.0
        let requiredDistance = embedding.requiredDistance(hasLearnedEvidence: bestCandidate.hasLearnedEvidence)
        guard bestCandidate.distance <= requiredDistance,
              secondBestDistance - bestCandidate.distance >= 0.08 else {
            return ShoppingCategoryResolution(categoryName: fallbackName, shouldRemember: false)
        }

        return ShoppingCategoryResolution(categoryName: bestCandidate.categoryName, shouldRemember: true)
    }
}

// Ohne Satzvektoren fiel die Einordnung bisher sofort auf "Sonstiges" zurueck. Wortvektoren
// gibt es auf mehr Geraeten und in mehr Sprachen, und fuer einwortige Artikelnamen sind sie
// ohnehin das passendere Mass -- sie kennen aber nur einzelne Woerter, deshalb der Vergleich
// Wort gegen Wort.
nonisolated struct ShoppingCategoryEmbedding {
    enum Kind {
        case sentence
        case word
    }

    let embedding: NLEmbedding
    let kind: Kind

    static func best(language: NLLanguage = .german) -> ShoppingCategoryEmbedding? {
        if let sentence = NLEmbedding.sentenceEmbedding(for: language) {
            return ShoppingCategoryEmbedding(embedding: sentence, kind: .sentence)
        }
        if let word = NLEmbedding.wordEmbedding(for: language) {
            return ShoppingCategoryEmbedding(embedding: word, kind: .word)
        }
        if let sentence = NLEmbedding.sentenceEmbedding(for: .english) {
            return ShoppingCategoryEmbedding(embedding: sentence, kind: .sentence)
        }
        if let word = NLEmbedding.wordEmbedding(for: .english) {
            return ShoppingCategoryEmbedding(embedding: word, kind: .word)
        }
        return nil
    }

    func distance(between item: String, and phrase: String) -> Double {
        switch kind {
        case .sentence:
            return embedding.distance(between: item, and: phrase, distanceType: .cosine)
        case .word:
            let itemWords = item.split(separator: " ").map(String.init)
            let phraseWords = phrase.split(separator: " ").map(String.init)
            var best = Double.infinity
            for itemWord in itemWords {
                for phraseWord in phraseWords {
                    let distance = embedding.distance(between: itemWord, and: phraseWord, distanceType: .cosine)
                    guard distance.isFinite else { continue }
                    best = min(best, distance)
                }
            }
            return best
        }
    }

    // Wortvektoren liegen naeher beieinander als Satzvektoren; mit der Schwelle der
    // Satzvektoren wuerde nie etwas durchkommen.
    func requiredDistance(hasLearnedEvidence: Bool) -> Double {
        switch kind {
        case .sentence: return hasLearnedEvidence ? 0.56 : 0.34
        case .word: return hasLearnedEvidence ? 0.86 : 0.72
        }
    }
}

nonisolated enum ShoppingCategoryDiagnostics {
    nonisolated(unsafe) private static var reportedModel = false
    nonisolated(unsafe) private static var reportedEmbedding = false

    #if canImport(FoundationModels)
    @available(iOS 26.0, *)
    static func reportModelUnavailable(_ availability: SystemLanguageModel.Availability) {
        guard !reportedModel else { return }
        reportedModel = true
        let reason: String
        switch availability {
        case .available:
            reason = "verfuegbar"
        case .unavailable(.deviceNotEligible):
            reason = "Geraet nicht geeignet"
        case .unavailable(.appleIntelligenceNotEnabled):
            reason = "Apple Intelligence nicht eingeschaltet"
        case .unavailable(.modelNotReady):
            reason = "Modell noch nicht geladen"
        case .unavailable:
            reason = "unbekannter Grund"
        }
        print("[YuTrack] Kategorie: On-Device-Modell nicht nutzbar -- \(reason)")
    }
    #endif

    static func reportNoEmbedding() {
        guard !reportedEmbedding else { return }
        reportedEmbedding = true
        print("[YuTrack] Kategorie: kein NLEmbedding verfuegbar -- alles faellt auf \(ShoppingCategoryDefaults.fallbackName)")
    }

    static func reportEmbedding(_ kind: ShoppingCategoryEmbedding.Kind) {
        guard !reportedEmbedding else { return }
        reportedEmbedding = true
        print("[YuTrack] Kategorie: NLEmbedding \(kind == .sentence ? "Satzvektoren" : "Wortvektoren")")
    }
}

private struct ShoppingCategoryCandidate {
    let categoryName: String
    let phrases: [String]
    let hasLearnedEvidence: Bool
}

enum FoundationShoppingCategoryClassifier {
    static func classify(itemName: String, categoryNames: [String], fallbackName: String) async -> String? {
        #if canImport(FoundationModels)
        if #available(iOS 18.0, *) {
            return await classifyWithFoundationModels(
                itemName: itemName,
                categoryNames: categoryNames,
                fallbackName: fallbackName
            )
        }
        #endif

        return nil
    }

    #if canImport(FoundationModels)
    @available(iOS 18.0, *)
    private static func classifyWithFoundationModels(
        itemName: String,
        categoryNames: [String],
        fallbackName: String
    ) async -> String? {
        let model = SystemLanguageModel.default
        guard model.isAvailable else {
            ShoppingCategoryDiagnostics.reportModelUnavailable(model.availability)
            return nil
        }

        let allowedCategories = categoryNames.joined(separator: "\n- ")
        let instructions = """
        Du klassifizierst Einkaufslisten-Artikel in genau eine vorhandene Kategorie.
        Antworte ausschliesslich mit einem exakten Kategorienamen aus der Liste.
        Wenn keine Kategorie eindeutig passt, antworte mit \(fallbackName).
        """
        let prompt = """
        Artikel: \(itemName)

        Vorhandene Kategorien:
        - \(allowedCategories)
        """

        do {
            let session = LanguageModelSession(instructions: instructions)
            let response = try await session.respond(to: prompt)
            let categoryName = response.content.trimmingCharacters(in: .whitespacesAndNewlines)

            if categoryNames.contains(categoryName) {
                return categoryName
            }

            return categoryNames.first { categoryName.localizedCaseInsensitiveContains($0) }
                ?? categoryNames.first { $0.localizedCaseInsensitiveContains(categoryName) }
        } catch {
            return nil
        }
    }
    #endif
}

private extension Double {
    var formattedForShopping: String {
        ShoppingUnit.formattedQuantity(self)
    }
}

private func dismissShoppingKeyboard() {
    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
}
// Geloescht wird erst nach einer Rueckfrage. Ohne sie reichte ein Wischen -- und beim Scrollen
// driftet der Finger fast immer ein Stueck zur Seite, sodass unbemerkt etwas vom Zettel
// verschwand. Der Weg bleibt derselbe kurze; nur das Ende ist jetzt eine Frage.
private struct SwipeToDeleteView<Content: View>: View {
    let isEnabled: Bool
    let name: String?
    let action: () -> Void
    let content: Content

    @State private var offset: CGFloat = 0
    @State private var didTriggerDeleteFeedback = false
    @State private var isConfirmingDelete = false

    private let deleteThreshold: CGFloat = 80

    private var screenWidth: CGFloat {
        if let windowScene = UIApplication.shared.connectedScenes.first(where: { $0.activationState == .foregroundActive }) as? UIWindowScene {
            return windowScene.screen.bounds.width
        }
        return 500 // fallback
    }

    init(
        isEnabled: Bool = true,
        name: String? = nil,
        action: @escaping () -> Void,
        @ViewBuilder content: () -> Content
    ) {
        self.isEnabled = isEnabled
        self.name = name
        self.action = action
        self.content = content()
    }

    var body: some View {
        ZStack(alignment: .trailing) {
            // Nur waehrend des Wischens zeichnen. Lag die rote Flaeche dauerhaft unter der Zeile,
            // blitzte sie bei jedem Ein- und Ausblenden auf -- etwa beim Ab- und Enthaken, wo die
            // Zeile die Flaeche waehrend der Animation nicht mehr vollstaendig verdeckt.
            if offset < 0 {
                Color.red
                Image(systemName: "trash")
                    .foregroundColor(.white)
                    .padding(.trailing, 20)
            }

            content
                .offset(x: offset)
                .gesture(
                    isEnabled ? DragGesture(minimumDistance: 30, coordinateSpace: .local)
                        .onChanged { value in
                            if value.translation.width < 0 {
                                offset = value.translation.width

                                if offset <= -deleteThreshold, !didTriggerDeleteFeedback {
                                    UISelectionFeedbackGenerator().selectionChanged()
                                    didTriggerDeleteFeedback = true
                                }
                            }
                        }
                        .onEnded { value in
                            didTriggerDeleteFeedback = false

                            guard value.translation.width < -deleteThreshold else {
                                withAnimation(.spring()) { offset = 0 }
                                return
                            }

                            // Die Zeile bleibt stehen, wo der Finger sie gelassen hat. Faehrt sie
                            // fuer die Rueckfrage zurueck und danach noch einmal hinaus, sieht
                            // dieselbe Geste zweimal aus -- so haelt sie an und laeuft von dort
                            // weiter oder zurueck.
                            offset = value.translation.width
                            isConfirmingDelete = true
                        } : nil
                )
        }
        .clipped()
        .alert(confirmationTitle, isPresented: $isConfirmingDelete) {
            Button("Löschen", role: .destructive, action: confirmDeletion)
            Button("Abbrechen", role: .cancel) {
                withAnimation(.spring()) { offset = 0 }
            }
        }
    }

    private var confirmationTitle: String {
        guard let name, !name.isEmpty else { return String(localized: "Artikel löschen?") }
        return String(format: String(localized: "„%@“ löschen?"), name)
    }

    // Weiter von dort, wo die Zeile haengengeblieben ist -- nicht von vorn.
    private func confirmDeletion() {
        withAnimation(.easeOut(duration: 0.2)) {
            offset = -screenWidth
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
            action()
            offset = 0
        }
    }
}

private struct ShoppingListImportView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var importText: String
    let onImport: (String) -> Void

    init(initialText: String = "", onImport: @escaping (String) -> Void) {
        _importText = State(initialValue: initialText)
        self.onImport = onImport
    }

    var body: some View {
        NavigationStack {
            TextEditor(text: $importText)
                .padding()
                .overlay(alignment: .topLeading) {
                    if importText.isEmpty {
                        Text("Ein Artikel pro Zeile. Mengen und Einheiten werden erkannt.")
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 21)
                            .padding(.vertical, 24)
                            .allowsHitTesting(false)
                    }
                }
                .navigationTitle("Liste importieren")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Abbrechen") { dismiss() }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Importieren") {
                            onImport(importText)
                            dismiss()
                        }
                        .disabled(importText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
        }
    }
}

struct ShoppingLayoutsView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    @Query(sort: \ShoppingLayout.createdAt) private var allLayouts: [ShoppingLayout]
    @State private var newLayoutName = ""
    @State private var blockedDeletionMessage: String?
    @State private var copiedLayoutName: String?

    // Gast-Layouts gehoeren einer geteilten Liste und werden nicht hier verwaltet.
    private var layouts: [ShoppingLayout] {
        allLayouts.filter { !$0.isGuestLayout }
    }

    private var guestLayouts: [ShoppingLayout] {
        allLayouts.filter(\.isGuestLayout)
    }

    var body: some View {
        NavigationStack {
            List {
                Section("Neues Layout") {
                    HStack {
                        TextField("Layout Name", text: $newLayoutName)
                            .onSubmit { addLayout() }
                        Button("Hinzufügen") { addLayout() }
                            .disabled(newLayoutName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }

                Section {
                    NavigationLink {
                        CommunityLayoutsView()
                    } label: {
                        Label("Community Layouts", systemImage: "square.grid.2x2.fill")
                    }
                } footer: {
                    Text("Layouts, die andere veröffentlicht haben. Gespeicherte werden zu einer eigenen Kopie.")
                }

                Section("Vorhandene Layouts") {
                    ForEach(layouts) { layout in
                        NavigationLink {
                            ShoppingLayoutDetailView(layout: layout)
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(layout.name)
                                if !layout.lists.isEmpty {
                                    Text(layout.lists.count == 1 ? "Verwendet von 1 Liste" : "Verwendet von \(layout.lists.count) Listen")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                    .onDelete(perform: deleteLayouts)
                }

                if !guestLayouts.isEmpty {
                    Section {
                        ForEach(guestLayouts) { layout in
                            Button {
                                copy(layout)
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(layout.name)
                                        if let listName = layout.lists.first?.name {
                                            Text("Aus „\(listName)“")
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                        }
                                    }
                                    Spacer()
                                    Image(systemName: "square.and.arrow.down")
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    } header: {
                        Text("Aus geteilten Listen")
                    } footer: {
                        Text("Diese Layouts bestimmt der Eigentümer der Liste. Tippen legt eine eigene Kopie an, die du bearbeiten kannst.")
                    }
                }
            }
            .navigationTitle("Layouts verwalten")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fertig") { dismiss() }
                }
            }
            .alert("Kopiert", isPresented: copyAlertBinding) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("„\(copiedLayoutName ?? "")“ liegt jetzt als eigenes Layout bei dir und lässt sich bearbeiten.")
            }
            .alert(
                "Layout kann nicht gelöscht werden",
                isPresented: Binding(
                    get: { blockedDeletionMessage != nil },
                    set: { isPresented in if !isPresented { blockedDeletionMessage = nil } }
                )
            ) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(blockedDeletionMessage ?? "")
            }
        }
    }

    private var copyAlertBinding: Binding<Bool> {
        Binding(get: { copiedLayoutName != nil }, set: { if !$0 { copiedLayoutName = nil } })
    }

    private func copy(_ layout: ShoppingLayout) {
        let copy = ShoppingLayoutDuplicator.copy(layout, in: modelContext)
        UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
        copiedLayoutName = copy.name
    }

    private func addLayout() {
        let name = newLayoutName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }

        let newLayout = ShoppingLayout(name: name)
        modelContext.insert(newLayout)

        for (index, catName) in ShoppingCategoryDefaults.names.enumerated() {
            modelContext.insert(ShoppingCategory(name: catName, sortOrder: index, layout: newLayout))
        }

        // Same reason as addCategory(): flush now so the new row appears
        // immediately on the Enter path too, not at the next autosave.
        try? modelContext.save()
        newLayoutName = ""
    }

    private func deleteLayouts(offsets: IndexSet) {
        let ordered = layouts
        for index in offsets {
            let layout = ordered[index]

            guard layouts.count > 1 else {
                blockedDeletionMessage = String(localized: "Es muss mindestens ein Layout vorhanden sein.")
                continue
            }
            guard layout.lists.isEmpty else {
                let names = layout.lists.map(\.name).joined(separator: ", ")
                blockedDeletionMessage = String(localized: "\"\(layout.name)\" wird noch von folgenden Listen verwendet: \(names). Weise diesen Listen zuerst ein anderes Layout zu (unter \"Listen verwalten\").")
                continue
            }
            modelContext.delete(layout)
        }
    }
}

private struct ShoppingLayoutDetailView: View {
    @Bindable var layout: ShoppingLayout
    // Delete/reorder controls are always visible -- no separate "Bearbeiten"
    // mode to activate first. This used to conflict with a row Button that
    // opened a rename sheet/alert on tap (see ShoppingCategoryListEditor),
    // but renaming is now inline editing with no modal presentation at all,
    // so there's nothing left for the always-on edit affordances to collide
    // with. Kept as a real @State (not `.constant()`) purely for stability.
    @State private var editMode: EditMode = .active

    var body: some View {
        List {
            Section("Layout Name") {
                TextField("Name", text: $layout.name)
            }

            ShoppingCategoryListEditor(layout: layout)

            CommunityLayoutPublishSection(layout: layout)
        }
        .environment(\.editMode, $editMode)
        .navigationTitle(layout.name)
        .navigationBarTitleDisplayMode(.inline)
    }
}

enum ShoppingListEditorMode: Identifiable {
    case create
    case edit(ShoppingList)

    var id: String {
        switch self {
        case .create: return "create"
        case .edit(let list): return list.id.uuidString
        }
    }
}

/// Creates a new list or edits an existing one, including which Markt-Layout
/// it uses. This is the only place a list's layout can be chosen, so it's what
/// makes "different layouts per list" actually usable — without it every new
/// list would silently inherit whatever layout happened to be created first.
struct ShoppingListEditorView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \ShoppingLayout.createdAt) private var allLayouts: [ShoppingLayout]
    @Query(sort: \ShoppingList.createdAt) private var allLists: [ShoppingList]

    private var layouts: [ShoppingLayout] {
        allLayouts.filter { !$0.isGuestLayout || $0.sharedFromListID == editedListID }
    }

    private var editedListID: UUID? {
        if case .edit(let list) = mode { return list.id }
        return nil
    }
    @Query(sort: \TransactionCategory.sortOrder) private var financeCategories: [TransactionCategory]

    let mode: ShoppingListEditorMode
    var onSave: (UUID) -> Void = { _ in }

    @Environment(EntitlementController.self) private var entitlement

    @State private var name: String
    @State private var emoji: String
    @State private var selectedLayoutID: UUID?
    @State private var selectedFinanceCategoryName: String?
    @State private var showingNewLayoutAlert = false
    @State private var newLayoutName = ""
    @State private var showingDeleteConfirmation = false
    // Nur Ziffern, hoechstens sechs. Die Luecke ist Anzeige und steht in `inviteFieldText`.
    @State private var inviteInput = ""
    @State private var isJoining = false
    @State private var joinErrorMessage: String?
    @State private var leaveErrorMessage: String?
    @State private var pasteFailed = false
    // Ein Fehlversuch zaehlt beim Server gegen die Bremse. Derselbe Code wird deshalb nicht
    // zweimal von selbst probiert -- nur auf ausdruecklichen Druck.
    @State private var autoAttemptedCode: String?

    init(mode: ShoppingListEditorMode, onSave: @escaping (UUID) -> Void = { _ in }) {
        self.mode = mode
        self.onSave = onSave
        switch mode {
        case .create:
            _name = State(initialValue: "")
            _emoji = State(initialValue: ShoppingList.fallbackEmoji)
            _selectedLayoutID = State(initialValue: nil)
            _selectedFinanceCategoryName = State(initialValue: nil)
        case .edit(let list):
            _name = State(initialValue: list.name)
            _emoji = State(initialValue: list.displayEmoji)
            _selectedLayoutID = State(initialValue: list.layout?.id)
            _selectedFinanceCategoryName = State(initialValue: list.defaultFinanceCategoryName)
        }
    }

    private var isEditing: Bool {
        if case .edit = mode { return true }
        return false
    }

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // Eine eigene Liste anzulegen ist bezahlt, das Mitmachen in einer fremden nicht. Deshalb
    // bleibt dieses Blatt fuer alle erreichbar -- es ist zugleich der einzige Weg hinein
    // ("Beigetreten wird beim Anlegen einer Liste") -- und schrumpft fuer nicht zahlende Nutzer
    // auf genau diesen Teil zusammen.
    private var canCreate: Bool {
        isEditing || entitlement.allows(.ownShoppingLists)
    }

    private var canSave: Bool {
        canCreate && !trimmedName.isEmpty
    }

    private var isGuestShare: Bool {
        guard case .edit(let list) = mode else { return false }
        return !ShoppingListRemoval.canManageList(list)
    }

    private var isGuestList: Bool {
        guard case .edit(let list) = mode else { return false }
        return ShoppingListRemoval.leavesInsteadOfDeleting(list)
    }

    private var isLastRemainingList: Bool {
        guard case .edit(let list) = mode else { return false }
        return allLists.count <= 1 && allLists.contains(where: { $0.id == list.id })
    }

    var body: some View {
        NavigationStack {
            Form {
                if canCreate {
                    Section {
                        HStack(spacing: 12) {
                            EmojiKeyboardButton(emoji: $emoji)
                                .disabled(isGuestShare)
                            TextField("Listenname", text: $name)
                        }
                    } header: {
                        Text("Name")
                    } footer: {
                        if isGuestShare {
                            Text("Symbol und Name legt der Eigentümer der Liste fest.")
                        }
                    }

                    Section {
                        Picker("Markt-Layout", selection: $selectedLayoutID) {
                            ForEach(layouts) { layout in
                                Text(layout.name).tag(Optional(layout.id))
                            }
                        }
                        Button("Neues Layout erstellen...") {
                            showingNewLayoutAlert = true
                        }
                    } footer: {
                        Text("Legt fest, welche Kategorien und deren Reihenfolge diese Liste verwendet.")
                    }

                    Section {
                        Picker("Finanzkategorie", selection: $selectedFinanceCategoryName) {
                            Text("Keine").tag(String?.none)
                            ForEach(financeCategories) { category in
                                Text("\(category.emoji) \(category.name)").tag(Optional(category.name))
                            }
                        }
                    } footer: {
                        Text("Wird vorgeschlagen, wenn du nach einem Einkauf eine Buchung anlegst.")
                    }
                }

                if !isEditing {
                    joinSection

                    if !canCreate {
                        Section {
                            Text("Eigene Listen anlegen gehört zu YuTrack Pro. Mitmachen kannst du überall, wo du eingeladen wirst.")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                if isEditing {
                    Section {
                        DestructiveRowButton(title: isGuestList ? "Liste verlassen" : "Liste löschen") {
                            showingDeleteConfirmation = true
                        }
                        .disabled(!isGuestList && isLastRemainingList)
                    } footer: {
                        if isGuestList {
                            Text("Die Liste gehört jemand anderem. Sie verschwindet nur bei dir – für alle anderen bleibt sie stehen.")
                        } else if isLastRemainingList {
                            Text("Die letzte verbleibende Liste kann nicht gelöscht werden.")
                        }
                    }
                }
            }
            .navigationTitle(editorTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Abbrechen") { dismiss() }
                }
                if canCreate {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Sichern") { save() }
                            .disabled(!canSave)
                    }
                }
            }
            .onAppear {
                if selectedLayoutID == nil {
                    selectedLayoutID = layouts.first?.id
                }
            }
            .alert("Neues Layout", isPresented: $showingNewLayoutAlert) {
                TextField("Layoutname", text: $newLayoutName)
                Button("Abbrechen", role: .cancel) { newLayoutName = "" }
                Button("Erstellen") { createLayout() }
            }
            .alert("Beitreten nicht möglich", isPresented: joinErrorBinding) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(joinErrorMessage ?? "")
            }
            .alert("Verlassen nicht möglich", isPresented: leaveErrorBinding) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(leaveErrorMessage ?? "")
            }
            .alert(
                isGuestList ? "Liste verlassen?" : "Liste löschen?",
                isPresented: $showingDeleteConfirmation
            ) {
                if isGuestList {
                    Button("Verlassen", role: .destructive) { leaveList() }
                } else {
                    Button("Löschen", role: .destructive) { deleteList() }
                }
                Button("Abbrechen", role: .cancel) {}
            } message: {
                Text(isGuestList
                     ? "Du siehst die Liste danach nicht mehr. Für alle anderen bleibt sie unverändert."
                     : "Alle Artikel dieser Liste werden ebenfalls gelöscht.")
            }
        }
    }

    // Ein Code wird vorgelesen und abgetippt, ein Link angetippt und eingefuegt -- beide Wege
    // muenden in `InviteCode.extract`, damit es egal ist, was hier landet.
    private var editorTitle: LocalizedStringKey {
        if isEditing { return "Liste bearbeiten" }
        return canCreate ? "Neue Liste" : "Liste beitreten"
    }

    private var joinSection: some View {
        Section {
            HStack {
                // Zifferntastatur: der Code besteht aus sechs Ziffern, und ein Link kommt ueber
                // den Einfuegen-Knopf herein, nicht ueber die Tastatur.
                TextField("Sechsstelliger Code", text: inviteFieldText)
                    .keyboardType(.numberPad)
                    .font(.system(.body, design: .rounded))
                    .monospacedDigit()
                    .onSubmit { join(silently: false) }

                PasteButton(payloadType: String.self) { strings in
                    paste(strings.first)
                }
                .labelStyle(.iconOnly)
                .buttonBorderShape(.capsule)
            }

            // Ohne diesen Hinweis tut ein Einfuegen, das keinen Code enthaelt, sichtbar gar nichts.
            // Beim Tippen steht er nicht da: eine halb eingegebene Zahl ist kein Fehler.
            if pasteFailed {
                Label("Das ergibt keinen Code. Sechs Ziffern oder ein Einladungslink.", systemImage: "exclamationmark.circle")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            Button {
                join(silently: false)
            } label: {
                if isJoining {
                    ProgressView()
                } else {
                    Label("Liste beitreten", systemImage: "person.badge.plus")
                }
            }
            .disabled(isJoining || InviteCode.extract(from: inviteInput) == nil)
        } header: {
            Text("Geteilte Liste")
        } footer: {
            Text("Wer dir eine Liste freigibt, schickt dir einen Link oder einen sechsstelligen Code. Beides gehört hier hinein.")
        }
        // Sobald die sechste Ziffer steht, wird es versucht -- ohne dass jemand noch einen Knopf
        // sucht. Geht es schief, bleibt die Maske stehen und sagt nichts: wer gerade tippt, hat
        // sich vielleicht nur vertippt, und ein Fehler mitten in der Eingabe waere im Weg.
        .onChange(of: inviteInput) { _, _ in
            pasteFailed = false
            guard let code = InviteCode.extract(from: inviteInput), code != autoAttemptedCode else { return }
            autoAttemptedCode = code
            join(silently: true)
        }
    }

    // Ziffern hinein, Luecke heraus: gespeichert wird der Code ohne Luecke, im Feld steht er mit.
    private var inviteFieldText: Binding<String> {
        Binding(
            get: { InviteCode.spaced(inviteInput) },
            set: { inviteInput = InviteCode.digits(from: $0) }
        )
    }

    // Eingefuegt wird meist ein Link, nicht eine Zahl -- deshalb erst herausloesen, dann ins Feld.
    private func paste(_ text: String?) {
        guard let text, let code = InviteCode.extract(from: text) else {
            pasteFailed = true
            return
        }
        pasteFailed = false
        inviteInput = code
    }

    private var joinErrorBinding: Binding<Bool> {
        Binding(get: { joinErrorMessage != nil }, set: { if !$0 { joinErrorMessage = nil } })
    }

    private var leaveErrorBinding: Binding<Bool> {
        Binding(get: { leaveErrorMessage != nil }, set: { if !$0 { leaveErrorMessage = nil } })
    }

    private func join(silently: Bool) {
        guard let code = InviteCode.extract(from: inviteInput), !isJoining else { return }

        isJoining = true
        Task {
            defer { isJoining = false }

            switch await ShoppingInviteAcceptor.shared.join(code: code, in: modelContext) {
            case let .failed(message):
                guard !silently else { return }
                joinErrorMessage = message
            case let .joined(listID):
                UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
                refreshSiriListVocabulary()
                onSave(listID)
                dismiss()
            }
        }
    }

    private func createLayout() {
        let trimmed = newLayoutName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let layout = ShoppingLayout(name: trimmed)
        modelContext.insert(layout)
        for (index, catName) in ShoppingCategoryDefaults.names.enumerated() {
            modelContext.insert(ShoppingCategory(name: catName, sortOrder: index, layout: layout))
        }
        selectedLayoutID = layout.id
        newLayoutName = ""
    }

    private func save() {
        guard canSave else { return }
        let resolvedLayout = layouts.first(where: { $0.id == selectedLayoutID }) ?? layouts.first

        switch mode {
        case .create:
            let newList = ShoppingList(
                name: trimmedName,
                layout: resolvedLayout,
                defaultFinanceCategoryName: selectedFinanceCategoryName
            )
            newList.emoji = emoji
            modelContext.insert(newList)
            onSave(newList.id)
        case .edit(let list):
            list.name = trimmedName
            list.emoji = emoji
            list.defaultFinanceCategoryName = selectedFinanceCategoryName
            let previousLayoutID = list.layout?.id
            list.layout = resolvedLayout
            if let resolvedLayout, previousLayoutID != resolvedLayout.id {
                list.hasCustomLayoutChoice = !resolvedLayout.isGuestLayout
            }
            // Same rule as the layout dropdown on the list screen: changing a
            // list's layout has to re-file its items, or they'd keep pointing
            // at categories that don't exist in the new layout and drop out of
            // the list entirely.
            if let resolvedLayout, previousLayoutID != resolvedLayout.id {
                let context = modelContext
                Task { @MainActor in
                    await ShoppingLayoutRefiler.refileItems(of: list, into: resolvedLayout, context: context)
                }
            }
            onSave(list.id)
        }
        try? modelContext.save()
        refreshSiriListVocabulary()
        dismiss()
    }

    private func leaveList() {
        guard case .edit(let list) = mode else { return }
        let remainingList = allLists.first { $0.id != list.id }

        Task {
            if let message = await ShoppingListRemoval.leave(list, in: modelContext) {
                leaveErrorMessage = message
                return
            }
            refreshSiriListVocabulary()
            if let remainingList { onSave(remainingList.id) }
            dismiss()
        }
    }

    private func deleteList() {
        guard case .edit(let list) = mode, !isLastRemainingList else { return }
        let remainingList = allLists.first { $0.id != list.id }
        ShoppingPurchaseHistory.deleteEvents(forListID: list.id, in: modelContext)
        ShoppingUnreadStore.forget(listID: list.id)
        ShoppingPushNotifications.clearDelivered(listID: list.id)
        modelContext.delete(list)
        try? modelContext.save()
        refreshSiriListVocabulary()
        if let remainingList {
            onSave(remainingList.id)
        }
        dismiss()
    }
}

/// The app's actual navigation root for the shopping tab: choose which list
/// to view. Creating, renaming, reassigning a layout to, or deleting a list
/// -- "Listen verwalten" -- all happens here, one level above the list's own
/// item screen, instead of being buried in a menu inside it. On launch this
/// skips straight past itself into the last-used list; the picker is only
/// what you land on again via the back arrow.
struct ShoppingListsHomeView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(
        sort: [SortDescriptor(\ShoppingList.sortOrder), SortDescriptor(\ShoppingList.createdAt)]
    ) private var lists: [ShoppingList]
    @Query(filter: #Predicate<UserSettings> { $0.id == "singleton" }) private var settings: [UserSettings]

    @Binding var scrollTargetItemID: UUID?
    @Binding var pendingQuickAction: ShoppingQuickAction?

    // Eine Auswahl statt eines Pfades: auf dem iPhone wird daraus der Stapel, auf dem iPad die
    // Spalte rechts. Beide Layouts arbeiten damit auf demselben Zustand.
    @State private var selectedList: ShoppingList?
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var editingList: ShoppingList?
    @State private var sharingList: ShoppingList?
    @State private var showingNewListSheet = false
    @State private var blockedDeletionMessage: String?
    // Eine beigetretene Liste steht erst nach dem Abgleich im Speicher, und `@Query` holt sie
    // nicht im selben Moment nach. Ohne dieses Merken landet man nach dem Beitreten in der
    // Uebersicht statt in der Liste, der man gerade beigetreten ist.
    @State private var pendingSelectionID: UUID?
    // The auto-open must fire exactly once per app launch. `.task` on the root
    // also re-runs whenever the root reappears (i.e. every time you navigate
    // back), which used to re-push the last-used list -- so a subsequent tap on
    // a different list landed on top of it and you saw list 2 flash by before
    // list 1, as if you'd navigated 2 -> 1.
    @State private var didAutoNavigate = false
    @State private var dropTargetListID: UUID?
    @State private var unreadCounts: [UUID: Int] = [:]
    @State private var unreadSummaries: [UUID: String] = [:]
    @Query private var allItemsForBadges: [ShoppingListItem]

    // Die Zahl haengt an drei Dingen, die sich unabhaengig voneinander aendern: den Artikeln, dem
    // zuletzt gesehenen Stand und dem eigenen Konto. Deshalb einmal berechnet und gehalten, statt
    // in jeder Zeile bei jeder Body-Auswertung neu.
    private func refreshUnreadCounts() {
        let directory = ShoppingMemberDirectory.shared
        let currentUserID = directory.currentUserID?.uuidString
        var counts: [UUID: Int] = [:]
        var summaries: [UUID: String] = [:]

        for list in lists {
            ShoppingUnreadStore.seedIfNeeded(listID: list.id)
            let entries = allItemsForBadges
                .filter { $0.list?.id == list.id }
                .map {
                    ShoppingUnread.Entry(
                        createdAt: $0.createdAt,
                        createdBy: $0.addedByUserRecordName,
                        isCompleted: $0.isCompleted
                    )
                }
            let since = ShoppingUnreadStore.lastSeen(listID: list.id)

            counts[list.id] = ShoppingUnread.count(entries, since: since, currentUserID: currentUserID)

            let names = Dictionary(
                entries.compactMap { entry -> (String, String)? in
                    guard let createdBy = entry.createdBy,
                          let id = UUID(uuidString: createdBy),
                          let name = directory.displayName(for: id)
                    else { return nil }
                    return (createdBy, name)
                },
                uniquingKeysWith: { first, _ in first }
            )

            summaries[list.id] = ShoppingUnreadSummary.text(
                for: ShoppingUnreadSummary.contributions(
                    entries,
                    since: since,
                    currentUserID: currentUserID,
                    namesByUser: names
                )
            )
        }

        unreadCounts = counts
        unreadSummaries = summaries
    }

    // Ohne Bearbeitungsmodus: ein langer Druck hebt die Zeile auf. Sie traegt zwar auch ein
    // Ablageziel fuer Artikel, aber das greift nur, wenn tatsaechlich ein Artikel gezogen wird.
    private func moveLists(from source: IndexSet, to destination: Int) {
        var ordered = lists
        ordered.move(fromOffsets: source, toOffset: destination)
        for (index, list) in ordered.enumerated() where list.sortOrder != index {
            list.sortOrder = index
        }
        try? modelContext.save()
        UIImpactFeedbackGenerator(style: .medium).impactOccurred(intensity: 0.8)
    }

    private func moveDroppedItems(_ urls: [URL], to list: ShoppingList) -> Bool {
        guard !list.isReadOnlyShare else { return false }
        let ids = urls.compactMap(ShoppingItemMover.itemID(from:))
        guard !ids.isEmpty else { return false }

        let moved = ShoppingItemMover.move(itemIDs: ids, to: list, in: modelContext)
        guard !moved.isEmpty else { return false }

        UIImpactFeedbackGenerator(style: .heavy).impactOccurred(intensity: 0.8)
        // Beide Listen haben sich geaendert -- die Quelle hat den Artikel verloren.
        YuTrackWidgetSnapshotWriter.refresh(in: modelContext)
        refreshLiveActivityIfNeeded(movedFrom: moved)
        return true
    }

    // Laeuft gerade ein Einkauf, kann ein verschobener Artikel aus genau dieser Liste stammen --
    // der Sperrbildschirm zeigte ihn sonst weiter an.
    private func refreshLiveActivityIfNeeded(movedFrom moved: [ShoppingListItem]) {
        guard let activeListID = shoppingSession.activeListID,
              let activeList = lists.first(where: { $0.id == activeListID })
        else { return }

        let items = activeList.items
        let categoryOrder = (activeList.layout?.categories ?? [])
            .sorted { $0.sortOrder < $1.sortOrder }
            .map(\.name)

        Task {
            await ShoppingLiveActivityController.update(items: items, categoryOrder: categoryOrder)
        }
    }

    // `nil` heisst: das System zeichnet die Zeile selbst -- samt seiner Auswahl-Hervorhebung.
    // Eine eigene Flaeche, auch eine durchsichtige, wuerde sie ersetzen.
    private func dropHighlight(for list: ShoppingList) -> AnyView? {
        guard dropTargetListID == list.id else { return nil }
        return AnyView(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill((settings.first?.theme.primaryAccent ?? .blue).opacity(0.18))
        )
    }

    private let shoppingSession = ShoppingSessionStore.shared

    @AppStorage(ShoppingDefaultsResolver.lastUsedListIDKey) private var lastUsedListIDString: String = ""

    // Auf breiten Schirmen stehen die Listen links und die geoeffnete rechts daneben; sonst
    // fuehrt die Auswahl wie bisher einen Stapel weiter. Beide Zweige zeigen denselben Inhalt.
    var body: some View {
        Group {
            if horizontalSizeClass == .regular {
                // Feste Zweispaltigkeit: die Listen sind der Einstieg in den Bereich, sie
                // wegklappen zu koennen hiesse, ihn ohne Einstieg zu lassen. Deshalb auch kein
                // Umschalter in der Leiste.
                NavigationSplitView(columnVisibility: .constant(.doubleColumn)) {
                    listColumn
                        .navigationSplitViewColumnWidth(min: 260, ideal: 300, max: 380)
                        .toolbar(removing: .sidebarToggle)
                        .toolbar(.hidden, for: .navigationBar)
                        .safeAreaInset(edge: .top) { sidebarHeader }
                        .ignoresSafeArea(.container, edges: .top)
                } detail: {
                    NavigationStack {
                        detailColumn
                    }
                }
            } else {
                NavigationStack(path: stackPath) {
                    listColumn
                        .navigationDestination(for: ShoppingList.self) { list in
                            listDetail(for: list)
                        }
                }
            }
        }
        .background(Color(uiColor: .systemGroupedBackground).ignoresSafeArea())
        .sheet(item: $editingList) { list in
            ShoppingListEditorView(mode: .edit(list)) { resultID in
                guard selectedList?.id == list.id else { return }
                selectedList = lists.first { $0.id == resultID }
            }
        }
        .sheet(item: $sharingList) { list in
            ShoppingListManagementView(list: list)
        }
        .sheet(isPresented: $showingNewListSheet) {
            ShoppingListEditorView(mode: .create) { newID in
                if let newList = lists.first(where: { $0.id == newID }) {
                    selectedList = newList
                } else {
                    pendingSelectionID = newID
                }
            }
        }
        .onChange(of: lists.map(\.id)) { _, _ in
            guard let pendingSelectionID, let match = lists.first(where: { $0.id == pendingSelectionID }) else {
                return
            }
            selectedList = match
            self.pendingSelectionID = nil
        }
        .alert(
            "Liste kann nicht gelöscht werden",
            isPresented: Binding(
                get: { blockedDeletionMessage != nil },
                set: { isPresented in if !isPresented { blockedDeletionMessage = nil } }
            )
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(blockedDeletionMessage ?? "")
        }
        .task {
            navigateToInitialListIfNeeded()
            requestSiriAccessIfNeeded()
            refreshSiriListVocabulary()
            refreshUnreadCounts()
        }
        .onChange(of: allItemsForBadges.count) { _, _ in
            refreshUnreadCounts()
        }
        .onChange(of: selectedList) { _, current in
            // Zurueck aus einer Liste: dort gilt jetzt alles als gesehen.
            guard current == nil else { return }
            refreshUnreadCounts()
        }
        .onChange(of: selectedList) { _, current in
            guard let current else { return }
            lastUsedListIDString = current.id.uuidString
        }
        .onChange(of: scrollTargetItemID) { _, itemID in
            navigateToList(containing: itemID)
        }
        .onChange(of: pendingQuickAction, initial: true) { _, action in
            guard let action else { return }
            navigateToList(withID: action.listID)
        }
    }

    // Der Stapel des iPhones ist die Auswahl als Pfad gelesen -- damit bleibt ein Zustand statt
    // zweier, die auseinanderlaufen koennen.
    private var stackPath: Binding<[ShoppingList]> {
        Binding(
            get: { selectedList.map { [$0] } ?? [] },
            set: { selectedList = $0.last }
        )
    }

    private var listColumn: some View {
        List(selection: $selectedList) {
            ForEach(lists) { list in
                NavigationLink(value: list) {
                    ShoppingListRow(
                        list: list,
                        unreadCount: unreadCounts[list.id] ?? 0,
                        unreadSummary: unreadSummaries[list.id]
                    )
                }
                // Ein Artikel laesst sich aus einer Liste heraus aufnehmen, hierher
                // zurueckwandern und auf einer anderen Liste ablegen. Eine nur lesbare
                // Freigabe nimmt nichts an -- sonst faenge man einen Artikel ein, den der
                // Server gleich wieder zurueckweist.
                .dropDestination(for: URL.self) { urls, _ in
                    moveDroppedItems(urls, to: list)
                } isTargeted: { isTargeted in
                    dropTargetListID = isTargeted ? list.id : (dropTargetListID == list.id ? nil : dropTargetListID)
                }
                .listRowBackground(dropHighlight(for: list))
                .swipeActions(edge: .leading) {
                    // Nicht fuer Gaeste: Name, Symbol und Layout bestimmen Eigentuemer und
                    // Admins. Der Weg hinaus liegt in der Wischgeste nach links.
                    if ShoppingListRemoval.canManageList(list) {
                        Button {
                            editingList = list
                        } label: {
                            Label("Bearbeiten", systemImage: "pencil")
                        }
                        .tint(.orange)
                    }

                    Button {
                        sharingList = list
                    } label: {
                        Label("Verwalten", systemImage: "person.2")
                    }
                    .tint(.blue)
                }
                // Ausdruecklich statt der Standardgeste von `onDelete`: die heisst immer
                // "Löschen", und bei einer fremden Liste waere das das falsche Wort fuer das,
                // was passiert.
                .swipeActions(edge: .trailing) {
                    let isGuest = ShoppingListRemoval.leavesInsteadOfDeleting(list)
                    Button(role: .destructive) {
                        remove(list)
                    } label: {
                        Label(
                            isGuest ? "Verlassen" : "Löschen",
                            systemImage: isGuest ? "rectangle.portrait.and.arrow.right" : "trash"
                        )
                    }
                    // Ohne diese Zeile schlaegt der Akzent aus `ContentView` bis hierher durch
                    // und faerbt die Wisch-Aktion orange statt rot.
                    .tint(AppTheme.standard.destructiveColor)
                }
            }
            .onMove(perform: moveLists)
        }
        // Eine leere Geste sah aus wie eine, die etwas tut.
        .refreshable {
            await ShoppingSyncEngine.shared.syncIfPossible(in: modelContext)
        }
        // In der Seitenleiste steht der Bereichsname schon in der Tab-Leiste, und die Ueberschrift
        // draengt die Listen nach unten. Auf dem iPhone ist sie dagegen die einzige Beschriftung
        // des Bildschirms -- dort ausdruecklich gross, weil der Standardwert vom Umfeld abhaengt.
        .navigationTitle("Meine Listen")

        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showingNewListSheet = true
                } label: {
                    Image(systemName: "plus")
                }
            }
        }
    }

    private var sidebarHeader: some View {
        HStack {
            Spacer(minLength: 0)
            Button {
                showingNewListSheet = true
            } label: {
                Image(systemName: "plus")
                    .font(.title3)
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel("Neue Liste")
        }
        .padding(.trailing, 8)
    }

    @ViewBuilder
    private var detailColumn: some View {
        if let selectedList {
            listDetail(for: selectedList)
        } else {
            ContentUnavailableView(
                "Keine Liste gewählt",
                systemImage: "cart",
                description: Text("Wähle links eine Liste aus.")
            )
        }
    }

    private func listDetail(for list: ShoppingList) -> some View {
        ShoppingListView(
            list: list,
            scrollTargetItemID: $scrollTargetItemID,
            pendingQuickAction: $pendingQuickAction
        )
    }

    /// Opens straight into the last-used list (falling back to the app's
    /// default list) instead of always stopping at the picker first.
    /// Runs once per launch only -- see `didAutoNavigate`.
    private func navigateToInitialListIfNeeded() {
        guard !didAutoNavigate else { return }
        didAutoNavigate = true
        guard selectedList == nil else { return }

        // Ein laufender Einkauf schlaegt das eingestellte Startverhalten -- sonst
        // landet man auf der Uebersicht, waehrend die Live Activity noch laeuft.
        if let running = runningShoppingList() {
            selectedList = running
            return
        }
        guard !startsOnListOverview else { return }

        selectedList = ShoppingDefaultsResolver.resolveDefaultList(in: modelContext)
    }

    private func runningShoppingList() -> ShoppingList? {
        guard let activeID = shoppingSession.activeListID else { return nil }
        guard let list = lists.first(where: { $0.id == activeID }) else {
            shoppingSession.end()
            return nil
        }
        return list
    }

    private var startsOnListOverview: Bool {
        guard let settings = settings.first else { return false }
        return settings.startPage == .shopping && settings.shoppingStartDestination == .overview
    }

    private func navigateToList(withID listID: UUID?) {
        guard let target = lists.first(where: { $0.id == listID })
            ?? (selectedList == nil ? ShoppingDefaultsResolver.resolveDefaultList(in: modelContext) : nil) else {
            return
        }
        guard selectedList?.id != target.id else { return }
        selectedList = target
    }

    private func navigateToList(containing itemID: UUID?) {
        guard let itemID else { return }
        let descriptor = FetchDescriptor<ShoppingListItem>(predicate: #Predicate { $0.id == itemID })
        guard let item = try? modelContext.fetch(descriptor).first, let targetList = item.list else { return }
        if selectedList?.id != targetList.id {
            selectedList = targetList
        }
    }

    // Eine geloeschte Liste wird beim naechsten Abgleich zum Grabstein und verschwindet damit
    // auch bei den Eingeladenen -- dafuer braucht es hier nichts weiter.
    private func endSharingBeforeDeleting(_ list: ShoppingList) {}

    private func remove(_ list: ShoppingList) {
        guard let index = lists.firstIndex(where: { $0.id == list.id }) else { return }
        deleteLists(offsets: IndexSet(integer: index))
    }

    private func deleteLists(offsets: IndexSet) {
        for index in offsets {
            let list = lists[index]

            // Eine fremde Liste wird verlassen, nicht geloescht -- und das darf auch die letzte
            // sein: sonst sitzt man in der Liste eines anderen fest. Fehlt danach jede, legt
            // `ShoppingDefaultsResolver` eine neue an.
            if ShoppingListRemoval.leavesInsteadOfDeleting(list) {
                leave(list)
                continue
            }

            guard lists.count > 1 else {
                blockedDeletionMessage = String(localized: "Es muss mindestens eine Liste vorhanden sein.")
                continue
            }
            let wasSelected = selectedList?.id == list.id
            shoppingSession.endIfRunning(for: list.id)
            endSharingBeforeDeleting(list)
            ShoppingPurchaseHistory.deleteEvents(forListID: list.id, in: modelContext)
        ShoppingUnreadStore.forget(listID: list.id)
            ShoppingPushNotifications.clearDelivered(listID: list.id)
            modelContext.delete(list)
            if selectedList?.id == list.id { selectedList = nil }
            if lastUsedListIDString == list.id.uuidString {
                lastUsedListIDString = ""
            }
            if wasSelected, selectedList == nil, let fallback = lists.first(where: { $0.id != list.id }) {
                selectedList = fallback
            }
        }
        try? modelContext.save()
        refreshSiriListVocabulary()
    }

    private func leave(_ list: ShoppingList) {
        let listID = list.id
        let wasSelected = selectedList?.id == listID
        shoppingSession.endIfRunning(for: listID)

        Task {
            if let message = await ShoppingListRemoval.leave(list, in: modelContext) {
                blockedDeletionMessage = message
                return
            }

            if lastUsedListIDString == listID.uuidString { lastUsedListIDString = "" }
            if selectedList?.id == listID { selectedList = nil }
            if wasSelected, selectedList == nil {
                selectedList = lists.first { $0.id != listID }
            }
            refreshSiriListVocabulary()
        }
    }
}

private struct ShoppingListRow: View {
    @Environment(\.appTheme) private var theme: AppTheme

    let list: ShoppingList
    let unreadCount: Int
    let unreadSummary: String?

    var body: some View {
        HStack(spacing: 12) {
            Text(list.displayEmoji)
                .font(.title3)
                .frame(width: 28)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(list.name)
                    if list.isShared {
                        Image(systemName: "person.2.fill")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if unreadCount > 0 {
                Spacer(minLength: 8)

                Text(verbatim: unreadCount > 99 ? "99+" : "\(unreadCount)")
                    .font(.caption.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(.white)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(theme.primaryAccent, in: Capsule())
                    .accessibilityLabel(Text("\(unreadCount) neue Artikel"))
            }
        }
    }

    // Steht etwas Neues an, beantwortet die Zeile das -- Layout und Freigabe sagen in diesem
    // Moment nichts, wonach jemand gefragt haette.
    private var subtitle: String {
        if let unreadSummary { return unreadSummary }

        let layoutName = list.layout?.name ?? String(localized: "Kein Layout")
        guard list.isShared else { return layoutName }
        return "\(layoutName) · \(shareDescription)"
    }

    private var shareDescription: String {
        if list.isSharedByMe {
            let count = list.shareMemberCount
            if count == 0 { return String(localized: "Freigegeben") }
            return count == 1
                ? String(localized: "Freigegeben für 1 Person")
                : String(localized: "Freigegeben für \(count) Personen")
        }
        guard let owner = list.shareOwnerName, !owner.isEmpty else {
            return String(localized: "Für dich freigegeben")
        }
        return String(localized: "Von \(owner) freigegeben")
    }
}

func refreshSiriListVocabulary() {
    if #available(iOS 17.0, *) {
        YuTrackAppShortcuts.updateAppShortcutParameters()
    }

    // Damit Siri "auf die Wocheneinkauf-Liste" der richtigen Liste zuordnet, muessen die Namen als
    // Vokabular hinterlegt sein -- Phrasen allein reichen dafuer nicht.
    let context = YuTrackModelContainer.shared.mainContext
    let names = ((try? context.fetch(
        FetchDescriptor<ShoppingList>(sortBy: [SortDescriptor(\.createdAt)])
    )) ?? []).map(\.name).filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    guard SiriEntitlement.isActive else { return }
    let itemNames = siriItemVocabulary(in: context)

    // `setVocabularyStrings` ist laut Apple langsam und gehoert nicht auf den Main-Thread. Die
    // Namen werden deshalb vorher gelesen -- der ModelContext gehoert dorthin -- und nur das
    // Eintragen laeuft daneben.
    Task.detached(priority: .utility) {
        if !names.isEmpty {
            INVocabulary.shared().setVocabularyStrings(NSOrderedSet(array: names), of: .notebookItemGroupName)
        }
        if !itemNames.isEmpty {
            INVocabulary.shared().setVocabularyStrings(NSOrderedSet(array: itemNames), of: .notebookItemTitle)
        }
    }
}

// Ohne diesen Wortschatz raet Siri bei allem, was nicht im Alltagswortschatz steht: "Setz Burrata
// auf die Liste" kam als ein einziges verklebtes Wort an ("Setzbora"), weil die Erkennung weder
// "Burrata" kannte noch eine Wortgrenze vermutete. Die Namen stehen deshalb als
// `notebookItemTitle` bereit -- dieselbe Rolle, die `contextualStrings` fuer das Diktat in der App
// spielt. Mehrwortige Artikel zuerst: die sind es, die die Erkennung von sich aus nicht trifft.
private func siriItemVocabulary(in context: ModelContext) -> [String] {
    let items = (try? context.fetch(
        FetchDescriptor<ShoppingListItem>(sortBy: [SortDescriptor(\.createdAt, order: .reverse)])
    )) ?? []
    let rules = (try? context.fetch(
        FetchDescriptor<ShoppingCategoryRule>(sortBy: [SortDescriptor(\.updatedAt, order: .reverse)])
    )) ?? []

    let known = ShoppingKnownItemBuilder.prioritized(
        ShoppingKnownItemBuilder.build(items: items, categoryRules: rules)
    )
    return Array(known.map(\.name).prefix(siriItemVocabularyLimit))
}

private let siriItemVocabularyLimit = 300

func requestSiriAccessIfNeeded() {
    guard SiriEntitlement.isActive else { return }
    guard INPreferences.siriAuthorizationStatus() == .notDetermined else { return }
    INPreferences.requestSiriAuthorization { _ in }
}
