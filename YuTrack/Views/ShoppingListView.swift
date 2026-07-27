import SwiftData
import SwiftUI
import NaturalLanguage
import UIKit
import UniformTypeIdentifiers
#if canImport(FoundationModels)
import FoundationModels
#endif

struct ShoppingListView: View {
    @Environment(\.modelContext) private var modelContext
    @Binding var scrollTargetItemID: UUID?
    @Query(sort: \ShoppingCategory.sortOrder) private var categories: [ShoppingCategory]
    @Query(sort: \ShoppingListItem.createdAt, order: .reverse) private var items: [ShoppingListItem]
    @Query(sort: \ShoppingCategoryRule.updatedAt, order: .reverse) private var categoryRules: [ShoppingCategoryRule]

    @State private var itemName = ""
    @State private var quantity: Double? = 1
    @State private var selectedUnit = ShoppingUnit.defaultUnit
    @State private var showingCategoryEditor = false
    @State private var showingImportSheet = false
    @State private var sharedImportText: String = ""
    @State private var editingItem: ShoppingListItem?
    @State private var isShoppingMode = false
    @State private var isResolvingCategory = false
    @State private var categoryToastMessage: String?
    @State private var categoryToastItemID: UUID?
    @State private var categoryToastID = UUID()
    @State private var showingShareSheet = false
    @State private var isMovingItem = false
    @State private var movingItemResetTask: Task<Void, Never>?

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

    private var learnedCategoryByItemName: [String: String] {
        var rulesByName: [String: String] = [:]
        for rule in categoryRules where categoryNames.contains(rule.categoryName) {
            rulesByName[rule.normalizedItemName] = rule.categoryName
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
                    lines.append("\(item.name) \(item.quantity.formattedForShopping) \(item.unit)")
                } else {
                    lines.append(item.name)
                }
            }
        }
        return lines.joined(separator: "\n")
    }

    var body: some View {
        NavigationStack {
            ScrollViewReader { scrollProxy in
                ScrollView {
                VStack(spacing: 20) {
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
                                    onEdit: { editingItem = $0 },
                                    onDelete: deleteItem,
                                    onMoveStarted: startMovingItem,
                                    onDrop: { ids in
                                        handleDrop(ids, to: category.name)
                                    }
                                )
                            }
                        }

                        if isShoppingMode && !completedItems.isEmpty {
                            VStack(alignment: .leading, spacing: 8) {
                                Text("Abgehakt")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 16)
                                    .textCase(.uppercase)

                                VStack(spacing: 0) {
                                    ForEach(completedItems) { item in
                                        SwipeToDeleteView(action: {
                                            deleteItem(item)
                                        }) {
                                            ShoppingItemRow(item: item, isShoppingMode: true)
                                                .padding()
                                                .frame(maxWidth: .infinity, alignment: .leading)
                                                .background(Color(uiColor: .secondarySystemGroupedBackground))
                                                .contentShape(Rectangle())
                                                .onTapGesture {
                                                    withAnimation {
                                                        item.isCompleted = false
                                                    }
                                                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                                }
                                        }

                                        if item.id != completedItems.last?.id {
                                            Divider()
                                                .padding(.leading)
                                        }
                                    }
                                }
                                .background(Color(uiColor: .secondarySystemGroupedBackground))
                                .clipShape(RoundedRectangle(cornerRadius: 10))
                            }
                        }
                    }
                }
                .padding()
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Einkaufsliste")
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button(isShoppingMode ? "Beenden" : "Einkaufen") {
                        if isShoppingMode {
                            finishShoppingMode()
                        } else {
                            isShoppingMode = true
                            updateShoppingLiveActivity()
                        }
                    }

                    Menu {
                        Button {
                            showingCategoryEditor = true
                        } label: {
                            Label("Kategorien bearbeiten", systemImage: "folder.badge.gearshape")
                        }
                        
                        Button {
                            showingImportSheet = true
                        } label: {
                            Label("Liste importieren", systemImage: "square.and.arrow.down")
                        }
                        
                        if !items.isEmpty {
                            ShareLink(item: exportText) {
                                Label("Liste teilen", systemImage: "square.and.arrow.up")
                            }
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 8) {
                    if let categoryToastMessage {
                        ShoppingCategoryToast(message: categoryToastMessage) {
                            scrollTargetItemID = categoryToastItemID
                        }
                        .padding(.horizontal, 20)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                    }

                    ShoppingInputBar(
                        itemName: $itemName,
                        quantity: $quantity,
                        selectedUnit: $selectedUnit,
                        canAdd: !trimmedItemName.isEmpty && !isResolvingCategory,
                        onAdd: addItem
                    )
                }
            }
            .sheet(isPresented: $showingCategoryEditor) {
                ShoppingCategoryEditor(categories: categories)
            }
            .sheet(isPresented: $showingImportSheet) {
                ShoppingListImportView(initialText: sharedImportText) { lines in
                    importItems(lines: lines)
                }
            }
            .sheet(item: $editingItem) { item in
                ShoppingItemEditor(item: item)
            }
            .task {
                seedDefaultCategoriesIfNeeded()
            }
            .onChange(of: liveActivitySnapshot) { _, _ in
                guard isShoppingMode else { return }
                updateShoppingLiveActivity()
            }
            .onAppear {
                scrollToTarget(scrollTargetItemID, proxy: scrollProxy)
            }
            .onChange(of: scrollTargetItemID) { _, itemID in
                scrollToTarget(itemID, proxy: scrollProxy)
            }
            .onChange(of: items.map(\.id)) { _, _ in
                scrollToTarget(scrollTargetItemID, proxy: scrollProxy)
            }
            }
        }
    }

    private func itemsForCategory(_ categoryName: String) -> [ShoppingListItem] {
        activeItems
            .filter { $0.categoryName == categoryName }
            .sorted { $0.createdAt > $1.createdAt }
    }

    private func addItem() {
        guard !trimmedItemName.isEmpty, !isResolvingCategory else { return }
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

    private func importItems(lines: [String]) {
        let validLines = lines.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        guard !validLines.isEmpty else { return }
        
        isResolvingCategory = true
        Task {
            for line in validLines {
                let parsed = ShoppingItemParser.parse(line)
                await addSingleItem(name: parsed.name, quantity: parsed.quantity, unit: parsed.unit)
            }
            isResolvingCategory = false
        }
    }

    @MainActor
    private func addSingleItem(name: String, quantity: Double, unit: String) async {
        seedDefaultCategoriesIfNeeded()
        seedFallbackCategoryIfNeeded()
        let resolution = await categoryResolution(for: name)
        let newItem = ShoppingListItem(
            name: name,
            quantity: quantity,
            unit: unit,
            categoryName: resolution.categoryName
        )
        modelContext.insert(newItem)
        UIImpactFeedbackGenerator(style: .soft).impactOccurred(intensity: 0.75)
        if resolution.shouldRemember {
            rememberCategory(resolution.categoryName, for: name)
            showCategoryToast(for: resolution.categoryName, itemID: newItem.id)
        }
    }

    @MainActor
    private func showCategoryToast(for categoryName: String, itemID: UUID) {
        let toastID = UUID()
        categoryToastID = toastID
        categoryToastItemID = itemID
        withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
            categoryToastMessage = "Zu \(categoryName) hinzugefügt"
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
        modelContext.delete(item)
    }

    private func handleDrop(_ itemIDs: [String], to categoryName: String) -> Bool {
        guard !itemIDs.isEmpty else { return false }
        stopMovingItem()
        
        // Delay the model update slightly to allow the drop animation to complete.
        // If the source row is removed instantly, SwiftUI aborts the drop animation and snaps back.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            moveDroppedItems(itemIDs, to: categoryName)
        }
        
        return true
    }

    private func startMovingItem() {
        movingItemResetTask?.cancel()
        isMovingItem = true
        movingItemResetTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(12))
            isMovingItem = false
            movingItemResetTask = nil
        }
    }

    private func stopMovingItem() {
        movingItemResetTask?.cancel()
        movingItemResetTask = nil
        isMovingItem = false
    }

    private func moveDroppedItems(_ itemIDs: [String], to categoryName: String) {
        var didMove = false
        for itemID in itemIDs {
            guard let id = UUID(uuidString: itemID) else { continue }
            
            let descriptor = FetchDescriptor<ShoppingListItem>(predicate: #Predicate { $0.id == id })
            if let item = try? modelContext.fetch(descriptor).first, item.categoryName != categoryName {
                item.categoryName = categoryName
                rememberCategory(categoryName, for: item.name)
                didMove = true
            }
        }

        if didMove {
            try? modelContext.save()
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        }
    }

    private func finishShoppingMode() {
        for item in completedItems {
            modelContext.delete(item)
        }
        isShoppingMode = false
        endShoppingLiveActivity()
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

    private func seedDefaultCategoriesIfNeeded() {
        guard categories.isEmpty else { return }
        for (index, name) in ShoppingCategoryDefaults.names.enumerated() {
            modelContext.insert(ShoppingCategory(name: name, sortOrder: index))
        }
    }

    private func seedFallbackCategoryIfNeeded() {
        guard !categories.isEmpty,
              !categories.contains(where: { $0.name == ShoppingCategoryDefaults.fallbackName }) else {
            return
        }

        let nextSortOrder = (categories.map(\.sortOrder).max() ?? 0) + 1
        modelContext.insert(
            ShoppingCategory(
                name: ShoppingCategoryDefaults.fallbackName,
                sortOrder: nextSortOrder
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

    private func rememberCategory(_ categoryName: String, for itemName: String) {
        let normalizedName = ShoppingCategoryDefaults.normalized(itemName)
        guard !normalizedName.isEmpty else { return }

        if let existingRule = categoryRules.first(where: { $0.normalizedItemName == normalizedName }) {
            existingRule.categoryName = categoryName
            existingRule.updatedAt = Date()
        } else {
            modelContext.insert(
                ShoppingCategoryRule(
                    normalizedItemName: normalizedName,
                    categoryName: categoryName
                )
            )
        }
    }
}

private struct ShoppingCategorySection: View {
    let category: ShoppingCategory
    let items: [ShoppingListItem]
    let isShoppingMode: Bool
    let onEdit: (ShoppingListItem) -> Void
    let onDelete: (ShoppingListItem) -> Void
    let onMoveStarted: () -> Void
    let onDrop: ([String]) -> Bool

    private func extractID(from url: URL?) -> String? {
        guard let str = url?.absoluteString, str.hasPrefix("shoppingitem://") else { return nil }
        return String(str.dropFirst("shoppingitem://".count))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(category.name)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 16)
                .textCase(.uppercase)

            VStack(spacing: 0) {
                if items.isEmpty {
                    // Minimal drop zone – compact dashed border, no text
                    RoundedRectangle(cornerRadius: 8)
                        .strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [5, 3]))
                        .foregroundStyle(.quaternary)
                        .frame(height: 28)
                        .contentShape(Rectangle())
                        .dropDestination(for: URL.self) { urls, _ in
                            let ids = urls.compactMap(extractID)
                            return onDrop(ids)
                        }
                } else {
                    ForEach(items) { item in
                        if let itemURL = URL(string: "shoppingitem://\(item.id.uuidString)") {
                            SwipeToDeleteView(isEnabled: !isShoppingMode, action: {
                                onDelete(item)
                            }) {
                                ShoppingItemRow(item: item, isShoppingMode: isShoppingMode)
                                    .padding()
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(Color(uiColor: .secondarySystemGroupedBackground))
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
                            .dropDestination(for: URL.self) { urls, _ in
                                let ids = urls.compactMap(extractID)
                                return onDrop(ids)
                            }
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
            .dropDestination(for: URL.self) { urls, _ in
                let ids = urls.compactMap(extractID)
                return onDrop(ids)
            }
        }
    }
}

struct ShoppingCategoryToast: View {
    let message: String
    let onTap: (() -> Void)?

    init(message: String, onTap: (() -> Void)? = nil) {
        self.message = message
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
        Label(message, systemImage: "folder.fill")
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(.black.opacity(0.82), in: Capsule())
            .shadow(color: .black.opacity(0.18), radius: 10, y: 4)
    }
}

private struct ShoppingInputBar: View {
    @Query(filter: #Predicate<UserSettings> { $0.id == "singleton" }) private var settings: [UserSettings]
    @Binding var itemName: String
    @Binding var quantity: Double?
    @Binding var selectedUnit: String

    let canAdd: Bool
    let onAdd: () -> Void

    @FocusState private var focusedField: ShoppingInputField?

    var body: some View {
        VStack(spacing: 0) {
            Divider()
            
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 8) {
                    TextField("Artikel hinzufügen", text: $itemName)
                        .focused($focusedField, equals: .name)
                        .font(.body.weight(.medium))
                        .submitLabel(.done)
                        .onSubmit {
                            if canAdd {
                                onAdd()
                                focusedField = .name
                            }
                        }
                    
                    HStack(spacing: 8) {
                        SelectAllShoppingDecimalField(
                            placeholder: "Menge",
                            value: $quantity,
                            focusedField: Binding(get: { focusedField }, set: { focusedField = $0 }),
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
                        .background(.secondary.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
                        
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(ShoppingUnit.quickUnits, id: \.self) { unit in
                                    Button(unit) {
                                        withAnimation(nil) {
                                            selectedUnit = unit
                                        }
                                    }
                                    .font(.caption2.weight(.semibold))
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(
                                        selectedUnit == unit ? (settings.first?.theme.primaryAccent ?? Color.blue) : Color.secondary.opacity(0.1),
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
                        .frame(height: 28)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                
                Button {
                    if canAdd {
                        onAdd()
                        focusedField = .name
                    }
                } label: {
                    Image(systemName: "plus.circle.fill")
                        .font(.system(size: 32))
                        .foregroundStyle(canAdd ? (settings.first?.theme.primaryAccent ?? .blue) : .secondary.opacity(0.3))
                        .symbolEffect(.bounce, value: itemName)
                }
                .disabled(!canAdd)
            }
            .padding(12)
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .shadow(color: .black.opacity(0.05), radius: 10, y: 4)
            .padding(.horizontal)
            .padding(.vertical, 12)
        }
        .background(Color(uiColor: .systemGroupedBackground))
    }
}

private struct ShoppingItemRow: View {
    @Query(filter: #Predicate<UserSettings> { $0.id == "singleton" }) private var settings: [UserSettings]
    @Bindable var item: ShoppingListItem
    let isShoppingMode: Bool

    private var themeAccent: Color {
        settings.first?.theme.primaryAccent ?? .orange
    }

    var body: some View {
        HStack(spacing: 12) {
            if isShoppingMode {
                Image(systemName: item.isCompleted ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(item.isCompleted ? themeAccent : .secondary)
            }

            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(item.name)
                    .font(.headline)
                    .strikethrough(item.isCompleted)
                    .foregroundStyle(item.isCompleted ? .secondary : .primary)

                if isShoppingMode && item.quantity != 1 {
                    Text("\(item.quantity.formattedForShopping) \(item.unit)")
                        .font(.subheadline.bold())
                        .foregroundStyle(themeAccent)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(themeAccent.opacity(0.15))
                        .clipShape(Capsule())
                } else {
                    Text("\(item.quantity.formattedForShopping) \(item.unit)")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }

            Spacer()
        }
        .padding(.vertical, 2)
    }
}

private struct ShoppingDragPreview: View {
    let item: ShoppingListItem
    let onMoveStarted: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "cart")
                .foregroundStyle(.blue)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.name)
                    .font(.headline)
                Text("\(item.quantity.formattedForShopping) \(item.unit)")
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

private struct SelectAllShoppingTextField: UIViewRepresentable {
    let placeholder: String
    @Binding var text: String
    @Binding var focusedField: ShoppingInputField?
    let field: ShoppingInputField
    let returnKeyType: UIReturnKeyType
    let onSubmit: () -> Void

    func makeUIView(context: Context) -> UITextField {
        let textField = UITextField()
        textField.placeholder = placeholder
        textField.borderStyle = .roundedRect
        textField.returnKeyType = returnKeyType
        textField.font = UIFont.preferredFont(forTextStyle: .body)
        textField.adjustsFontForContentSizeCategory = true
        textField.delegate = context.coordinator
        textField.addTarget(context.coordinator, action: #selector(Coordinator.textDidChange(_:)), for: .editingChanged)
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
    let placeholder: String
    @Binding var value: Double?
    @Binding var focusedField: ShoppingInputField?
    let field: ShoppingInputField
    let onSubmit: () -> Void

    func makeUIView(context: Context) -> UITextField {
        let textField = UITextField()
        textField.placeholder = placeholder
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
        } else if focusedField != nil, uiView.isFirstResponder {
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

private struct ShoppingCategoryEditor: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \ShoppingListItem.createdAt, order: .reverse) private var items: [ShoppingListItem]
    @Query(sort: \ShoppingCategoryRule.updatedAt, order: .reverse) private var categoryRules: [ShoppingCategoryRule]

    let categories: [ShoppingCategory]
    @State private var newCategoryName = ""
    @State private var editingCategory: ShoppingCategory?
    @FocusState private var isTextFieldFocused: Bool

    private var sortedCategories: [ShoppingCategory] {
        categories.sorted { $0.sortOrder < $1.sortOrder }
    }

    private var trimmedName: String {
        newCategoryName.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        NavigationStack {
            List {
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
                    ForEach(sortedCategories) { category in
                        Button {
                            editingCategory = category
                        } label: {
                            HStack {
                                Text(category.name)
                                    .foregroundStyle(.primary)
                                Spacer()
                                Image(systemName: "pencil")
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .onMove(perform: moveCategories)
                    .onDelete(perform: deleteCategories)
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Kategorien")
            .navigationBarTitleDisplayMode(.inline)
            .environment(\.editMode, .constant(.active))
            .onAppear {
                isTextFieldFocused = true
            }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fertig") { dismiss() }
                }
            }
            .sheet(item: $editingCategory) { category in
                ShoppingCategoryRenameView(
                    category: category,
                    categories: categories,
                    items: items,
                    categoryRules: categoryRules
                )
            }
        }
    }

    private func addCategory() {
        guard !trimmedName.isEmpty else { return }
        let nextOrder = (categories.map(\.sortOrder).max() ?? -1) + 1
        modelContext.insert(ShoppingCategory(name: trimmedName, sortOrder: nextOrder))
        newCategoryName = ""
        isTextFieldFocused = true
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
}

private struct ShoppingCategoryRenameView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext

    @Bindable var category: ShoppingCategory
    let categories: [ShoppingCategory]
    let items: [ShoppingListItem]
    let categoryRules: [ShoppingCategoryRule]

    @State private var categoryName: String

    private var trimmedName: String {
        categoryName.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var isDuplicateName: Bool {
        categories.contains { existingCategory in
            existingCategory.id != category.id
                && existingCategory.name.localizedCaseInsensitiveCompare(trimmedName) == .orderedSame
        }
    }

    private var canSave: Bool {
        !trimmedName.isEmpty && !isDuplicateName && trimmedName != category.name
    }

    init(
        category: ShoppingCategory,
        categories: [ShoppingCategory],
        items: [ShoppingListItem],
        categoryRules: [ShoppingCategoryRule]
    ) {
        self.category = category
        self.categories = categories
        self.items = items
        self.categoryRules = categoryRules
        _categoryName = State(initialValue: category.name)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Kategorie") {
                    TextField("Name", text: $categoryName)
                        .textInputAutocapitalization(.words)

                    if isDuplicateName {
                        Text("Eine Kategorie mit diesem Namen existiert bereits.")
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle("Umbenennen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Abbrechen") { dismiss() }
                }

                ToolbarItem(placement: .confirmationAction) {
                    Button("Sichern") { renameCategory() }
                        .disabled(!canSave)
                }
            }
        }
    }

    private func renameCategory() {
        let oldName = category.name
        let newName = trimmedName
        guard canSave else { return }

        category.name = newName

        for item in items where item.categoryName == oldName {
            item.categoryName = newName
        }

        for rule in categoryRules where rule.categoryName == oldName {
            rule.categoryName = newName
            rule.updatedAt = Date()
        }

        try? modelContext.save()
        dismiss()
    }
}

private struct ShoppingItemEditor: View {
    @Environment(\.dismiss) private var dismiss
    @Bindable var item: ShoppingListItem
    @State private var focusedField: ShoppingInputField?
    
    private var availableUnits: [String] {
        var units = ShoppingUnit.quickUnits
        if !units.contains(item.unit) {
            units.append(item.unit)
        }
        return units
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
                            value: Binding(
                                get: { item.quantity },
                                set: { item.quantity = $0 ?? 0 }
                            ),
                            focusedField: $focusedField,
                            field: .quantity,
                            onSubmit: { focusedField = nil }
                        )
                        .frame(width: 100, height: 32)
                    }
                    
                    Picker("Einheit", selection: $item.unit) {
                        ForEach(availableUnits, id: \.self) { unit in
                            Text(unit).tag(unit)
                        }
                    }
                    .pickerStyle(.navigationLink)
                }
            }
            .navigationTitle("Artikel bearbeiten")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fertig") { dismiss() }
                }
            }
        }
    }
}

enum ShoppingCategoryDefaults {
    static let fallbackName = "Sonstiges"
    static let names = ["Obst & Gemüse", "Kühlregal", "Trockenware", "Getränke", fallbackName]

    static func normalized(_ value: String) -> String {
        value
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }
}

struct ShoppingCategoryResolution {
    let categoryName: String
    let shouldRemember: Bool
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

        guard let embedding = NLEmbedding.sentenceEmbedding(for: .german)
            ?? NLEmbedding.sentenceEmbedding(for: .english) else {
            return ShoppingCategoryResolution(categoryName: fallbackName, shouldRemember: false)
        }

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
                let distance = embedding.distance(between: normalizedName, and: normalizedPhrase, distanceType: .cosine)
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
        let requiredDistance = bestCandidate.hasLearnedEvidence ? 0.56 : 0.34
        guard bestCandidate.distance <= requiredDistance,
              secondBestDistance - bestCandidate.distance >= 0.08 else {
            return ShoppingCategoryResolution(categoryName: fallbackName, shouldRemember: false)
        }

        return ShoppingCategoryResolution(categoryName: bestCandidate.categoryName, shouldRemember: true)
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
        guard model.isAvailable else { return nil }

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

enum ShoppingUnit {
    static let defaultUnit = "Stück"
    static let quickUnits = ["Stück", "Packung", "g", "kg", "ml", "l"]
}

private extension Double {
    var formattedForShopping: String {
        if rounded() == self {
            return String(format: "%.0f", self)
        }
        return String(format: "%.1f", self)
    }
}

private func dismissShoppingKeyboard() {
    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
}
private struct SwipeToDeleteView<Content: View>: View {
    let isEnabled: Bool
    let action: () -> Void
    let content: Content

    @State private var offset: CGFloat = 0
    @State private var didTriggerDeleteFeedback = false

    private let deleteThreshold: CGFloat = 80

    private var screenWidth: CGFloat {
        if let windowScene = UIApplication.shared.connectedScenes.first(where: { $0.activationState == .foregroundActive }) as? UIWindowScene {
            return windowScene.screen.bounds.width
        }
        return 500 // fallback
    }

    init(isEnabled: Bool = true, action: @escaping () -> Void, @ViewBuilder content: () -> Content) {
        self.isEnabled = isEnabled
        self.action = action
        self.content = content()
    }

    var body: some View {
        ZStack(alignment: .trailing) {
            Color.red
            Image(systemName: "trash")
                .foregroundColor(.white)
                .padding(.trailing, 20)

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

                            if value.translation.width < -deleteThreshold {
                                withAnimation(.easeOut(duration: 0.2)) {
                                    offset = -screenWidth
                                }
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                                    action()
                                    offset = 0
                                }
                            } else {
                                withAnimation(.spring()) {
                                    offset = 0
                                }
                            }
                        } : nil
                )
        }
        .clipped()
    }
}

private struct ShoppingListImportView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var importText: String
    let onImport: ([String]) -> Void
    
    init(initialText: String = "", onImport: @escaping ([String]) -> Void) {
        _importText = State(initialValue: initialText)
        self.onImport = onImport
    }
    
    var body: some View {
        NavigationStack {
            TextEditor(text: $importText)
                .padding()
                .navigationTitle("Liste importieren")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Abbrechen") { dismiss() }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Importieren") {
                            let lines = importText.components(separatedBy: .newlines)
                            onImport(lines)
                            dismiss()
                        }
                        .disabled(importText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
        }
    }
}

struct ShoppingItemParser {
    struct Result {
        let name: String
        let quantity: Double
        let unit: String
    }
    
    static func parse(_ line: String) -> Result {
        var name = line.trimmingCharacters(in: .whitespacesAndNewlines)
        var quantity: Double = 1
        var unit = ShoppingUnit.defaultUnit
        
        let pattern = "(?i)(\\b\\d+(?:[.,]\\d+)?)\\s*(x|packung|packungen|g|kg|ml|l|liter|stück|stk)?\\b"
        
        if let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) {
            let matches = regex.matches(in: line, range: NSRange(line.startIndex..., in: line))
            
            var bestMatch: NSTextCheckingResult? = nil
            for match in matches {
                if match.range(at: 2).location != NSNotFound {
                    bestMatch = match
                    break
                }
            }
            if bestMatch == nil {
                bestMatch = matches.last
            }
            
            if let match = bestMatch {
                let nsString = line as NSString
                
                let qtyRange = match.range(at: 1)
                if qtyRange.location != NSNotFound {
                    let qtyString = nsString.substring(with: qtyRange).replacingOccurrences(of: ",", with: ".")
                    if let parsedQty = Double(qtyString) {
                        quantity = parsedQty
                    }
                }
                
                let unitRange = match.range(at: 2)
                if unitRange.location != NSNotFound {
                    let parsedUnit = nsString.substring(with: unitRange).lowercased()
                    switch parsedUnit {
                    case "packung", "packungen": unit = "Packung"
                    case "g", "kg", "ml", "l": unit = parsedUnit
                    case "liter": unit = "l"
                    case "x", "stück", "stk": unit = "Stück"
                    default: break
                    }
                }
                
                let matchRange = match.range
                var newName = nsString.replacingCharacters(in: matchRange, with: "")
                newName = newName.trimmingCharacters(in: .whitespacesAndNewlines)
                newName = newName.trimmingCharacters(in: CharacterSet(charactersIn: "-, ")).trimmingCharacters(in: .whitespaces)
                
                if !newName.isEmpty {
                    name = newName
                }
            }
        }
        
        return Result(name: name, quantity: quantity, unit: unit)
    }
}
