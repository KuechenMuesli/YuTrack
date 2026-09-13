import AVFoundation
import Charts
import SwiftUI
import SwiftData
import UIKit
#if canImport(FoundationModels)
import FoundationModels
#endif

struct CalorieView: View {
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var availableWidth: CGFloat = 0
    @State private var cachedTargets: NutritionTargets = .fallback
    @State private var hasComputedTargets = false
    // Zaehlt jede Speicherung. Ohne ihn muesste die Auswertung raten, wann sie veraltet ist --
    // und raet dann bei jedem Neuzeichnen.
    @State private var dataRevision = 0

    // Dieselbe Schwelle wie in der Finanzansicht -- iPad-Querformat liegt deutlich darueber, ein
    // schmales Splitview darunter.
    private static let wideLayoutThreshold: CGFloat = 820

    private var isWideLayout: Bool {
        horizontalSizeClass == .regular && availableWidth >= Self.wideLayoutThreshold
    }
    let onOpenShoppingItem: (UUID) -> Void

    init(onOpenShoppingItem: @escaping (UUID) -> Void) {
        self.onOpenShoppingItem = onOpenShoppingItem
        let calendar = Calendar.current
        let start = calendar.date(
            byAdding: .day,
            value: -(NutritionTargetCalculator.maximumHistoryDays + 7),
            to: calendar.startOfDay(for: Date())
        ) ?? Date.distantPast
        _weightLogs = Query(filter: #Predicate<WeightLog> { $0.date >= start }, sort: \.date, order: .reverse)
    }

    @Query(sort: \FoodLog.date, order: .reverse) private var logs: [FoodLog]
    @Query(sort: \FoodLogDayStatus.date, order: .reverse) private var foodLogDayStatuses: [FoodLogDayStatus]
    @Query(sort: \DailyCalorieTargetLog.date, order: .reverse) private var dailyCalorieTargets: [DailyCalorieTargetLog]
    // Nur das Fenster, das die Zielwerte auswerten: jede Speicherung irgendwo in der App laesst
    // jede `@Query` neu laden, und tausende Gewichte aus Jahren davor braucht hier niemand --
    // das Diagramm holt sich fuer "Max" den ganzen Bestand selbst.
    @Query private var weightLogs: [WeightLog]
    @Query(sort: \CustomFoodRecipe.createdAt, order: .reverse) private var recipes: [CustomFoodRecipe]
    @Query(sort: \FoodIconRule.updatedAt, order: .reverse) private var foodIconRules: [FoodIconRule]
    @Query(filter: #Predicate<UserSettings> { $0.id == "singleton" }) private var settings: [UserSettings]
    @Environment(\.modelContext) private var modelContext

    @State private var selectedProduct: ScannedFoodProduct?
    @State private var editingLog: FoodLog?
    @State private var showingScanner = false
    @State private var isSearchFocused = false
    @State private var alertMessage: String?
    @State private var confirmationMessage: String?
    @State private var confirmationToastID = UUID()
    @State private var isSelectingLogs = false
    @State private var selectedLogIDs = Set<UUID>()
    @State private var showingLogActions = false
    @State private var selectedLogDate = Date()
    @State private var isJournalActive = false

    private let productLookupService = FoodProductLookupService()
    private let targetCalculator = NutritionTargetCalculator()

    @State private var targetsCache = NutritionTargetsCache()

    private var userSettings: UserSettings? {
        settings.first
    }

    private var goalProfile: NutritionGoalProfile {
        NutritionGoalProfile(
            targetWeightKilograms: userSettings?.targetWeightKilograms ?? 0,
            heightCentimeters: userSettings?.heightCentimeters ?? 0,
            ageYears: userSettings?.ageYears ?? 0,
            sex: ProfileSex(rawValue: userSettings?.profileSex ?? "") ?? .other,
            activityFactor: userSettings?.activityFactor ?? ActivityLevel.light.factor,
            weeklyChangePercent: userSettings?.weeklyWeightChangePercent ?? 0
        )
    }

    // **Gehalten, nicht gerechnet.** `NutritionTargetsFingerprint.make` laeuft ueber *jeden*
    // Gewichts- und Mahlzeiteneintrag -- bei ein paar tausend Gewichten sind das mehrere tausend
    // Zugriffe auf SwiftData-Objekte. Als berechnete Property lief das bei **jeder** Referenz
    // erneut, und der Body nennt sie ein Dutzend Mal: eine Auswertung kostete so ein Vielfaches
    // dessen, was sie muss, und zwar bei jedem Scrollschritt.
    //
    // Gerechnet wird jetzt nur noch, wenn sich wirklich etwas geaendert hat -- dasselbe Muster wie
    // `FinanceAggregateStore`: ein Zaehler aus `ModelContext.didSave` plus der Tageswechsel.
    private var nutritionTargets: NutritionTargets { cachedTargets }

    private func recomputeNutritionTargets() {
        defer { hasComputedTargets = true }

        cachedTargets = targetsCache.targets(
            fingerprint: NutritionTargetsFingerprint.make(
                profile: goalProfile,
                weightLogs: weightLogs,
                foodLogs: logs,
                dayStatuses: foodLogDayStatuses
            )
        ) {
            targetCalculator.targets(
                profile: goalProfile,
                weightLogs: weightLogs,
                foodLogs: logs,
                dayStatuses: foodLogDayStatuses
            )
        }
    }

    private var selectedDayLogs: [FoodLog] {
        logs
            .filter { Calendar.current.isDate($0.date, inSameDayAs: selectedLogDate) }
            .sorted { $0.date > $1.date }
    }

    private var selectedDayCalories: Int {
        selectedDayLogs.reduce(0) { $0 + $1.calories }
    }

    private var selectedDayProtein: Double {
        selectedDayLogs.reduce(0) { $0 + ($1.proteinGrams ?? 0) }
    }

    private var selectedDayFat: Double {
        selectedDayLogs.reduce(0) { $0 + ($1.fatGrams ?? 0) }
    }

    private var selectedDayCarbohydrates: Double {
        selectedDayLogs.reduce(0) { $0 + ($1.carbohydrateGrams ?? 0) }
    }

    private var selectedDayStatus: FoodLogDayStatus? {
        let selectedDay = Calendar.current.startOfDay(for: selectedLogDate)
        return foodLogDayStatuses.first { Calendar.current.isDate($0.date, inSameDayAs: selectedDay) }
    }

    private var isSelectedDayComplete: Bool {
        selectedDayStatus?.isComplete ?? true
    }

    private var selectedDayCompleteBinding: Binding<Bool> {
        Binding(
            get: { isSelectedDayComplete },
            set: { setSelectedDayComplete($0) }
        )
    }

    private var remainingCalories: Int {
        nutritionTargets.calories - selectedDayCalories
    }

    private var calorieProgress: Double {
        guard nutritionTargets.calories > 0 else { return 0 }
        return min(Double(selectedDayCalories) / Double(nutritionTargets.calories), 1)
    }

    private var selectedLogs: [FoodLog] {
        logs
            .filter { selectedLogIDs.contains($0.id) }
            .sorted { $0.date < $1.date }
    }

    private var defaultNewLogDate: Date {
        let calendar = Calendar.current
        let nowComponents = calendar.dateComponents([.hour, .minute, .second], from: Date())
        return calendar.date(
            bySettingHour: nowComponents.hour ?? 0,
            minute: nowComponents.minute ?? 0,
            second: nowComponents.second ?? 0,
            of: selectedLogDate
        ) ?? selectedLogDate
    }

    private static let manualServingOptions: [FoodServingOption] = [
        FoodServingOption(
            id: "portion",
            title: "Portion",
            defaultQuantity: 1,
            unit: "Portion",
            gramEquivalent: nil,
            nutritionPerUnit: nil
        ),
        FoodServingOption(
            id: "100g",
            title: "g",
            defaultQuantity: 100,
            unit: "g",
            gramEquivalent: 1,
            nutritionPerUnit: nil
        ),
        FoodServingOption(
            id: "ml",
            title: "ml",
            defaultQuantity: 100,
            unit: "ml",
            gramEquivalent: 1,
            nutritionPerUnit: nil
        )
    ]

    // Auf dem iPad im Querformat stehen die Auswertungen links und das Protokoll rechts, statt
    // dass letzteres hinter einem Tipp liegt -- dieselbe Aufteilung wie in der Finanzansicht.
    // Hochkant bleibt es beim Weg ueber die Zeile: nebeneinander waere dort fuer beides zu wenig
    // Platz.
    //
    // Die Bausteine liegen einzeln vor, damit der Typechecker den Body noch bewaeltigt (siehe die
    // Notiz zu verschachtelten Bodies in CLAUDE.md).
    @ViewBuilder
    private var content: some View {
        if isWideLayout {
            HStack(spacing: 0) {
                List {
                    overviewSections
                }
                .frame(width: max(availableWidth * 0.42, 360))
                .scrollDismissesKeyboard(.interactively)

                journal
            }
        } else {
            List {
                overviewSections
            }
            .scrollDismissesKeyboard(.interactively)
        }
    }

    @ViewBuilder
    private var overviewSections: some View {
        Section {
            DailyNutritionSummary(
                date: selectedLogDate,
                calories: selectedDayCalories,
                remainingCalories: remainingCalories,
                calorieGoal: nutritionTargets.calories,
                calorieProgress: calorieProgress,
                protein: selectedDayProtein,
                fat: selectedDayFat,
                carbohydrates: selectedDayCarbohydrates,
                proteinGoal: nutritionTargets.proteinGrams,
                fatGoal: nutritionTargets.fatGrams,
                carbohydrateGoal: nutritionTargets.carbohydrateGrams,
                trendWeight: nutritionTargets.currentTrendWeight,
                explanation: nutritionTargets.explanation,
                logs: logs
            )

            // Nur schmal: breit steht das Protokoll schon daneben, und eine Zeile, die auf etwas
            // Sichtbares zeigt, ist ein Weg ins Nichts.
            if !isWideLayout {
                NavigationLink {
                    journal
                } label: {
                    Label("Ernährungsprotokoll", systemImage: "fork.knife")
                }
            }
        }

        Section("Gewicht") {
            WeightTrendChart(weightLogs: weightLogs, revision: dataRevision, targetWeight: userSettings?.targetWeightKilograms ?? 0)

            NavigationLink {
                AdditionalNutritionStatisticsView(
                    calculator: targetCalculator,
                    profile: goalProfile,
                    weightLogs: weightLogs,
                    foodLogs: logs,
                    dayStatuses: foodLogDayStatuses,
                    dailyCalorieTargets: dailyCalorieTargets
                )
            } label: {
                Label("Weitere Statistiken", systemImage: "chart.xyaxis.line")
            }
        }
    }

    private var journal: some View {
        MealJournalView(
            selectedDate: $selectedLogDate,
            logs: logs,
            calorieGoal: nutritionTargets.calories,
            isDayComplete: selectedDayCompleteBinding,
            selectedLogIDs: $selectedLogIDs,
            isSelectingLogs: $isSelectingLogs,
            showingLogActions: $showingLogActions,
            onEditLog: { editingLog = $0 },
            onDeleteLogs: deleteLogs,
            recipes: recipes,
            isSearchFocused: $isSearchFocused,
            onScan: requestScannerAccess,
            onSelectProduct: { selectProduct($0) },
            makeProductFromLog: product(from:),
            makeProductFromRecipe: product(from:),
            isJournalActive: $isJournalActive,
            isEmbedded: isWideLayout
        )
    }

    var body: some View {
        NavigationStack {
            content
            .onGeometryChange(for: CGFloat.self) { proxy in
                proxy.size.width
            } action: { newWidth in
                availableWidth = newWidth
            }
            // Nur Speicherungen, die in die Zielwerte eingehen: Mahlzeiten, Gewichte, Tagesstatus
            // und das Profil. Ein Tastendruck in der Einkaufsliste rechnete sonst die ganze
            // Auswertung neu.
            .onReceive(NotificationCenter.default.publisher(for: ModelContext.didSave)) { notification in
                guard ModelSaveChanges(notification).affects(anyOf: YuTrackModelContainer.nutritionModels + [UserSettings.self]) else { return }
                dataRevision += 1
            }
            // Der Tageswechsel gehoert in die Kennung: die Zielwerte haengen am heutigen Datum,
            // und ohne ihn blieben sie ueber Mitternacht hinweg die von gestern.
            .task(id: "\(dataRevision)|\(Calendar.current.startOfDay(for: Date()).timeIntervalSinceReferenceDate)") {
                recomputeNutritionTargets()
            }
            .scrollDismissesKeyboard(.interactively)
            .simultaneousGesture(
                DragGesture().onChanged { _ in
                    if isSearchFocused {
                        isSearchFocused = false
                        dismissKeyboard()
                    }
                }
            )
            // Auf breiten Schirmen traegt die Tab-Leiste den Bereichsnamen schon; der grosse Titel
            // kostet dort nur Hoehe und schiebt sich beim Scrollen ueber den Inhalt.
            .navigationTitle(horizontalSizeClass == .regular ? Text(verbatim: "") : Text("Kalorien & Makros"))
            .navigationBarTitleDisplayMode(horizontalSizeClass == .regular ? .inline : .large)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        openManualProduct()
                    } label: {
                        Image(systemName: "square.and.pencil")
                    }
                    .accessibilityLabel("Manuell hinzufügen")
                }
            }
            // Breit traegt das Protokoll seine eigene Suchleiste, und es ist immer da -- die
            // aeussere haengt deshalb nicht nur an `isJournalActive`, das erst ein `onAppear`
            // setzt. Sonst stuenden beide fuer einen Moment nebeneinander.
            .foodProductSearch(
                isPresented: !isJournalActive && !isWideLayout,
                isSearchFocused: $isSearchFocused,
                logs: logs,
                recipes: recipes,
                makeProductFromLog: product(from:),
                makeProductFromRecipe: product(from:),
                onScan: requestScannerAccess,
                onSelect: selectProduct
            )
            .onChange(of: selectedLogDate) { _, _ in
                selectedLogIDs.removeAll()
            }
            .onAppear {
                saveTodayCalorieTargetSnapshot()
            }
            .onChange(of: nutritionTargets.calories) { _, _ in
                saveTodayCalorieTargetSnapshot()
            }
            .sheet(item: $selectedProduct) { product in
                FoodMacroDetailView(
                    product: product,
                    initialDate: defaultNewLogDate,
                    onOpenShoppingItem: onOpenShoppingItem
                )
            }
            .sheet(item: $editingLog) { log in
                FoodMacroDetailView(
                    product: product(from: log),
                    editingLog: log,
                    onOpenShoppingItem: onOpenShoppingItem
                )
            }
            .sheet(isPresented: $showingLogActions) {
                LogBatchActionView(
                    logs: selectedLogs,
                    onCopy: copySelectedLogs,
                    onMove: moveSelectedLogs,
                    onDelete: deleteSelectedLogs,
                    onCreateRecipe: createRecipe
                )
            }
            .sheet(isPresented: $showingScanner) {
                NavigationStack {
                    BarcodeScannerView { code in
                        showingScanner = false
                        lookupScannedProduct(for: code)
                    } onError: { message in
                        showingScanner = false
                        alertMessage = message
                    }
                    .ignoresSafeArea()
                    .navigationTitle("Barcode scannen")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Schließen") {
                                showingScanner = false
                            }
                        }
                    }
                }
            }
            .alert("Produkt", isPresented: alertBinding) {
                Button("OK", role: .cancel) { }
            } message: {
                Text(alertMessage ?? "")
            }
            .overlay(alignment: .bottom) {
                if let confirmationMessage {
                    ShoppingCategoryToast(message: confirmationMessage, systemImage: "checkmark.circle.fill")
                        .padding(.horizontal, 20)
                        .padding(.bottom, 96)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
        }
    }

    private var alertBinding: Binding<Bool> {
        Binding(
            get: { alertMessage != nil },
            set: { isPresented in
                if !isPresented {
                    alertMessage = nil
                }
            }
        )
    }

    // **Der Rueckfallwert wird nie festgeschrieben.** Bei unvollstaendigem Profil rechnet der
    // Zielwert nicht, sondern liefert 2000 kcal -- und diese Historie wird abgeglichen und geht in
    // die Berechnung des Erhaltungsbedarfs ein. Ein Geraet, dem das Profil fehlt, verdarb damit
    // die Zahlen fuer alle.
    //
    // Zwei Bedingungen, weil zwei Wege dorthin fuehren: ein wirklich unvollstaendiges Profil, und
    // der Moment nach dem Erscheinen, in dem die Auswertung noch nicht gelaufen ist.
    private func saveTodayCalorieTargetSnapshot() {
        guard goalProfile.isComplete, hasComputedTargets else { return }

        DailyCalorieTargetLog.upsert(
            calories: nutritionTargets.calories,
            for: Date(),
            in: modelContext
        )
    }

    private func deleteLogs(_ logsToDelete: [FoodLog]) {
        for log in logsToDelete {
            modelContext.delete(log)
        }
    }

    private func setSelectedDayComplete(_ isComplete: Bool) {
        if let selectedDayStatus {
            if isComplete {
                modelContext.delete(selectedDayStatus)
            } else {
                selectedDayStatus.isComplete = false
            }
        } else if !isComplete {
            modelContext.insert(FoodLogDayStatus(date: selectedLogDate, isComplete: false))
        }
    }

    private func copySelectedLogs(to date: Date) {
        for log in selectedLogs {
            modelContext.insert(log.copy(at: date))
        }
        finishLogSelection(message: String(localized: "\(selectedLogs.count) Einträge kopiert."))
    }

    private func moveSelectedLogs(to date: Date) {
        for log in selectedLogs {
            log.date = date
        }
        finishLogSelection(message: String(localized: "\(selectedLogs.count) Einträge verschoben."))
    }

    private func deleteSelectedLogs() {
        let count = selectedLogs.count
        for log in selectedLogs {
            modelContext.delete(log)
        }
        finishLogSelection(message: String(localized: "\(count) Einträge gelöscht."))
    }

    private func createRecipe(name: String, unitName: String) {
        let recipeLogs = selectedLogs
        guard !recipeLogs.isEmpty else { return }

        modelContext.insert(
            CustomFoodRecipe(
                name: name,
                unitName: unitName,
                calories: recipeLogs.reduce(0) { $0 + $1.calories },
                proteinGrams: recipeLogs.sumOptional(\.proteinGrams),
                fatGrams: recipeLogs.sumOptional(\.fatGrams),
                carbohydrateGrams: recipeLogs.sumOptional(\.carbohydrateGrams),
                ingredients: recipeLogs.map { FoodRecipeIngredient(log: $0) }
            )
        )
        finishLogSelection(message: String(localized: "Rezept gespeichert."))
    }

    private func finishLogSelection(message: String) {
        showingLogActions = false
        isSelectingLogs = false
        selectedLogIDs.removeAll()
        showConfirmation(message)
    }

    private func showConfirmation(_ message: String) {
        let toastID = UUID()
        confirmationToastID = toastID
        withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
            confirmationMessage = message
        }

        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.8))
            guard confirmationToastID == toastID else { return }
            withAnimation(.easeOut(duration: 0.2)) {
                confirmationMessage = nil
            }
        }
    }

    private func selectProduct(_ product: ScannedFoodProduct) {
        selectedProduct = product
        isSearchFocused = false
        dismissKeyboard()
        enrichHistoryProductIfPossible(product)
    }

    private func enrichHistoryProductIfPossible(_ product: ScannedFoodProduct) {
        guard product.source == .history,
              let barcode = product.barcode?.trimmingCharacters(in: .whitespacesAndNewlines),
              !barcode.isEmpty else { return }

        let selectedID = product.id
        Task {
            guard let enrichedProduct = try? await productLookupService.product(for: barcode) else { return }
            let mergedProduct = product.mergingHistorySelection(with: enrichedProduct)
            await MainActor.run {
                guard selectedProduct?.id == selectedID else { return }
                selectedProduct = mergedProduct
            }
        }
    }

    private func product(from log: FoodLog) -> ScannedFoodProduct {
        let parsedServing = LoggedServingDescription(log.servingDescription)
        let totalNutrition = FoodNutrition(
            calories: Double(log.calories),
            proteinGrams: log.proteinGrams,
            fatGrams: log.fatGrams,
            carbohydrateGrams: log.carbohydrateGrams
        )
        let perUnitNutrition = totalNutrition.scaled(by: 1 / parsedServing.quantity)
        let nutritionPer100g = parsedServing.gramEquivalent.map {
            totalNutrition.scaled(by: 100 / (parsedServing.quantity * $0))
        } ?? totalNutrition

        let servingOption = FoodServingOption(
            id: "history-\(parsedServing.unit.lowercased())",
            title: parsedServing.unit,
            defaultQuantity: parsedServing.quantity,
            unit: parsedServing.unit,
            gramEquivalent: parsedServing.gramEquivalent,
            nutritionPerUnit: parsedServing.gramEquivalent == nil ? perUnitNutrition : nil
        )

        var servingOptions = [servingOption]
        if let gramEquivalent = parsedServing.gramEquivalent,
           parsedServing.unit.lowercased() != "g" {
            servingOptions.append(
                FoodServingOption(
                    id: "history-g",
                    title: "g",
                    defaultQuantity: parsedServing.quantity * gramEquivalent,
                    unit: "g",
                    gramEquivalent: 1,
                    nutritionPerUnit: nil
                )
            )
        }

        return ScannedFoodProduct(
            name: log.name,
            barcode: log.barcode,
            brand: nil,
            calories: log.calories,
            servingDescription: log.servingDescription ?? "1 Portion",
            proteinGrams: log.proteinGrams,
            fatGrams: log.fatGrams,
            carbohydrateGrams: log.carbohydrateGrams,
            source: .history,
            nutritionPer100g: nutritionPer100g,
            servingOptions: servingOptions,
            icon: FoodIconResolver.icon(for: log.name, barcode: log.barcode, explicitIcon: log.icon, rules: foodIconRules)
        )
    }

    private func product(from recipe: CustomFoodRecipe) -> ScannedFoodProduct {
        let nutritionPerUnit = FoodNutrition(
            calories: Double(recipe.calories),
            proteinGrams: recipe.proteinGrams,
            fatGrams: recipe.fatGrams,
            carbohydrateGrams: recipe.carbohydrateGrams
        )
        let unit = recipe.unitName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Portion" : recipe.unitName

        return ScannedFoodProduct(
            name: recipe.name,
            barcode: nil,
            brand: nil,
            calories: recipe.calories,
            servingDescription: "1 \(unit)",
            proteinGrams: recipe.proteinGrams,
            fatGrams: recipe.fatGrams,
            carbohydrateGrams: recipe.carbohydrateGrams,
            source: .recipe,
            nutritionPer100g: nutritionPerUnit,
            servingOptions: [
                FoodServingOption(
                    id: "recipe-\(recipe.id.uuidString)",
                    title: unit,
                    defaultQuantity: 1,
                    unit: unit,
                    gramEquivalent: nil,
                    nutritionPerUnit: nutritionPerUnit
                )
            ],
            recipeIngredients: recipe.ingredients,
            icon: FoodIconResolver.icon(for: recipe.name, rules: foodIconRules)
        )
    }

    private func openManualProduct() {
        selectedProduct = ScannedFoodProduct(
            name: "",
            barcode: nil,
            brand: nil,
            calories: 0,
            servingDescription: "1 Portion",
            proteinGrams: nil,
            fatGrams: nil,
            carbohydrateGrams: nil,
            source: .manual,
            nutritionPer100g: FoodNutrition(calories: nil, proteinGrams: nil, fatGrams: nil, carbohydrateGrams: nil),
            servingOptions: Self.manualServingOptions
        )
    }

    private func requestScannerAccess() {
        guard Bundle.main.object(forInfoDictionaryKey: "NSCameraUsageDescription") != nil else {
            alertMessage = String(localized: "Der Kamera-Hinweis fehlt in den Target-Einstellungen. Füge NSCameraUsageDescription hinzu, bevor der Scanner auf einem echten Gerät gestartet wird.")
            return
        }

        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            showingScanner = true
			UIImpactFeedbackGenerator(style: .medium).impactOccurred(intensity: 1.0)
        case .notDetermined:
            Task {
                let granted = await AVCaptureDevice.requestAccess(for: .video)
                await MainActor.run {
                    if granted {
                        showingScanner = true
                    } else {
                        alertMessage = String(localized: "YuTrack darf die Kamera nicht verwenden. Erlaube den Zugriff in den iOS-Einstellungen, um Barcodes zu scannen.")
                    }
                }
            }
        case .denied, .restricted:
            alertMessage = String(localized: "YuTrack darf die Kamera nicht verwenden. Erlaube den Zugriff in den iOS-Einstellungen, um Barcodes zu scannen.")
        @unknown default:
            alertMessage = String(localized: "Der Kamerazugriff ist auf diesem Gerät nicht verfügbar.")
        }
    }

    private func lookupScannedProduct(for code: String) {
        if let localLog = logs.first(where: { $0.barcode?.trimmingCharacters(in: .whitespacesAndNewlines) == code }) {
            selectedProduct = product(from: localLog)
            return
        }

        Task {
            do {
                let product = try await productLookupService.product(for: code)
                await MainActor.run {
                    selectedProduct = product
                }
            } catch {
                await MainActor.run {
                    selectedProduct = ScannedFoodProduct(
                        name: String(localized: "Unbekanntes Produkt"),
                        barcode: code,
                        brand: nil,
                        calories: 0,
                        servingDescription: "1 Portion",
                        proteinGrams: nil,
                        fatGrams: nil,
                        carbohydrateGrams: nil,
                        source: .manual,
                        nutritionPer100g: FoodNutrition(calories: nil, proteinGrams: nil, fatGrams: nil, carbohydrateGrams: nil),
                        servingOptions: Self.manualServingOptions
                    )
                    alertMessage = String(localized: "Produkt nicht gefunden. Du kannst die Makros manuell eintragen.")
                }
            }
        }
    }
}

private extension ScannedFoodProduct {
    func mergingHistorySelection(with enrichedProduct: ScannedFoodProduct) -> ScannedFoodProduct {
        var seenServingTitles = Set<String>()
        let mergedServingOptions = (servingOptions + enrichedProduct.servingOptions).filter { option in
            let key = option.displayTitle.trimmingCharacters(in: .whitespacesAndNewlines).localizedLowercase
            return seenServingTitles.insert(key).inserted
        }

        return ScannedFoodProduct(
            id: id,
            name: name,
            barcode: barcode,
            brand: enrichedProduct.brand ?? brand,
            calories: calories,
            servingDescription: servingDescription,
            proteinGrams: proteinGrams,
            fatGrams: fatGrams,
            carbohydrateGrams: carbohydrateGrams,
            source: source,
            nutritionPer100g: enrichedProduct.nutritionPer100g,
            servingOptions: mergedServingOptions,
            recipeIngredients: recipeIngredients,
            icon: icon ?? enrichedProduct.icon
        )
    }
}

struct LoggedServingDescription {
    let quantity: Double
    let unit: String
    let gramEquivalent: Double?

    init(_ description: String?) {
        let fallback = (quantity: 1.0, unit: "Portion", gramEquivalent: Optional<Double>.none)
        guard let description else {
            quantity = fallback.quantity
            unit = fallback.unit
            gramEquivalent = fallback.gramEquivalent
            return
        }

        let cleaned = description.trimmingCharacters(in: .whitespacesAndNewlines)
        let pattern = #"^\s*([0-9]+(?:[\.,][0-9]+)?)\s*(.+?)(?:\s*\(([0-9]+(?:[\.,][0-9]+)?)\s*g\))?\s*$"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: cleaned, range: NSRange(cleaned.startIndex..<cleaned.endIndex, in: cleaned)),
              match.numberOfRanges == 4,
              let quantityRange = Range(match.range(at: 1), in: cleaned),
              let unitRange = Range(match.range(at: 2), in: cleaned),
              let parsedQuantity = Double(cleaned[quantityRange].replacingOccurrences(of: ",", with: ".")) else {
            quantity = fallback.quantity
            unit = cleaned.isEmpty ? fallback.unit : cleaned
            gramEquivalent = fallback.gramEquivalent
            return
        }

        quantity = max(parsedQuantity, 0.1)
        unit = Self.cleanedUnit(String(cleaned[unitRange]))

        if match.range(at: 3).location != NSNotFound,
           let gramsRange = Range(match.range(at: 3), in: cleaned),
           let grams = Double(cleaned[gramsRange].replacingOccurrences(of: ",", with: ".")) {
            gramEquivalent = grams
        } else {
            gramEquivalent = Self.gramEquivalent(forDirectUnit: unit)
        }
    }

    private static func cleanedUnit(_ rawUnit: String) -> String {
        var value = rawUnit.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.localizedCaseInsensitiveContains(" x ") {
            value = value.components(separatedBy: " x ").last ?? value
        }
        if value.count > 1, value.lowercased().hasPrefix("x"), value.dropFirst().first?.isLetter == false {
            value = String(value.dropFirst()).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return value.trimmingCharacters(in: CharacterSet(charactersIn: ".,;: "))
    }

    private static func gramEquivalent(forDirectUnit unit: String) -> Double? {
        switch unit.lowercased() {
        case "g", "ml":
            return 1
        case "kg", "l":
            return 1000
        case "mg":
            return 0.001
        default:
            return nil
        }
    }
}

private struct WeightTrendChart: View {
    @Environment(\.measurementSystem) private var measurementSystem
    @Environment(\.modelContext) private var modelContext
    let weightLogs: [WeightLog]
    let revision: Int
    let targetWeight: Double

    @State private var selectedRange: WeightChartRange = .month
    // Gehalten statt gerechnet: die Aufbereitung geht ueber jeden Gewichtseintrag -- Tag
    // bestimmen, gruppieren, sortieren -- und lief als berechnete Property bei jeder Auswertung
    // des Bodys darueber, also bei jedem Tastendruck in der Suche.
    @State private var chartData = WeightChartData.empty

    var body: some View {
        chart
            .task(id: "\(revision)|\(selectedRange.rawValue)|\(measurementSystem)") {
                // "Max" reicht weiter zurueck als das Fenster der Zielwerte -- dafuer den ganzen
                // Bestand holen, und nur dann.
                let logs = selectedRange == .max
                    ? (try? modelContext.fetch(FetchDescriptor<WeightLog>(sortBy: [SortDescriptor(\.date, order: .reverse)]))) ?? weightLogs
                    : weightLogs
                chartData = WeightChartData(weightLogs: logs, range: selectedRange, system: measurementSystem)
            }
    }

    @ViewBuilder
    private var chart: some View {
        if chartData.measuredPoints.isEmpty {
            ContentUnavailableView(
                "Noch keine Gewichtsdaten",
                systemImage: "chart.line.uptrend.xyaxis",
                description: Text("Speichere dein Gewicht in den Einstellungen oder importiere es aus Health.")
            )
            .frame(minHeight: 180)
        } else {
            WeightTrendChartContent(
                chartData: chartData,
                selectedRange: $selectedRange
            )
        }
    }
}

private struct WeightTrendChartContent: View {
    @Environment(\.dateDisplayFormat) private var dateDisplayFormat
    @Environment(\.appTheme) private var theme: AppTheme
    @Environment(\.measurementSystem) private var measurementSystem
    let chartData: WeightChartData
    @Binding var selectedRange: WeightChartRange

    @State private var selectedDate: Date?

    private var selectedPoint: WeightChartSelectionPoint? {
        guard !chartData.selectionPoints.isEmpty else { return nil }
        guard let selectedDate else { return chartData.selectionPoints.last }

        return chartData.selectionPoints.nearest(to: selectedDate)
    }

    // Derselbe Punkt noch einmal hebt die Auswahl auf, jeder andere wird gewaehlt.
    private func toggleSelection(_ proxy: ChartProxy, _ x: CGFloat) {
        guard let date: Date = proxy.value(atX: x) else { return }
        if let current = selectedDate,
           chartData.selectionPoints.nearest(to: current)?.date == chartData.selectionPoints.nearest(to: date)?.date {
            selectedDate = nil
        } else {
            selectedDate = date
        }
    }

    private func nearestDate(_ proxy: ChartProxy, _ x: CGFloat) -> Date? {
        (proxy.value(atX: x) as Date?).flatMap { chartData.selectionPoints.nearest(to: $0)?.date }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Gewichtsverlauf")
                            .font(.headline)
                        if let selectedPoint {
                            Text(selectedPoint.date.formatted(DateDisplay.styled(.dateTime.day().month().year(), format: dateDisplayFormat)))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }

                    Spacer()
                }

                Picker("Zeitraum", selection: $selectedRange) {
                    ForEach(WeightChartRange.allCases) { range in
                        Text(range.title).tag(range)
                    }
                }
                .pickerStyle(.segmented)
            }

            if let selectedPoint {
                HStack(spacing: 16) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Gewicht")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Text(verbatim: String(format: "%.1f %@", selectedPoint.weight, BodyMeasurement.weightUnit(measurementSystem)))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(theme.primaryAccent)
                    }

                    VStack(alignment: .leading, spacing: 2) {
                        Text("Trendgewicht")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Text(selectedPoint.trendWeight.map { String(format: "%.1f %@", $0, BodyMeasurement.weightUnit(measurementSystem)) } ?? "-")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(theme.proteinColor)
                    }
                }
            }

            Chart {
                ForEach(chartData.measuredPoints) { point in
                    LineMark(
                        x: .value("Datum", point.date),
                        y: .value("Gewicht", point.weight)
                    )
                    .foregroundStyle(by: .value("Reihe", WeightSeriesLabel.measured))
                    .interpolationMethod(.catmullRom)
                }

                if selectedRange.showsMeasuredPointMarks {
                    ForEach(chartData.measuredPoints) { point in
                        PointMark(
                            x: .value("Datum", point.date),
                            y: .value("Gewicht", point.weight)
                        )
                        .foregroundStyle(by: .value("Reihe", WeightSeriesLabel.measured))
                    }
                }

                ForEach(chartData.trendPoints) { point in
                    LineMark(
                        x: .value("Datum", point.date),
                        y: .value("Trendgewicht", point.weight)
                    )
                    .foregroundStyle(by: .value("Reihe", WeightSeriesLabel.trend))
                    .lineStyle(StrokeStyle(lineWidth: 2, dash: [5, 4]))
                    .opacity(theme == .monochrome ? 0.5 : 1.0)
                }

                if let selectedPoint {
                    RuleMark(x: .value("Auswahl", selectedPoint.date))
                        .foregroundStyle(.secondary.opacity(0.6))
                        .lineStyle(StrokeStyle(lineWidth: 1))

                    PointMark(
                        x: .value("Datum", selectedPoint.date),
                        y: .value("Gewicht", selectedPoint.weight)
                    )
                    .foregroundStyle(theme.primaryAccent)
                    .symbolSize(70)

                    if let trendWeight = selectedPoint.trendWeight {
                        PointMark(
                            x: .value("Datum", selectedPoint.date),
                            y: .value("Trendgewicht", trendWeight)
                        )
                        .foregroundStyle(theme.proteinColor)
                        .symbolSize(70)
                    }
                }
            }
            .frame(height: 210)
            .chartYScale(domain: chartData.yDomain)
            .chartForegroundStyleScale([
                WeightSeriesLabel.measured: theme.primaryAccent,
                WeightSeriesLabel.trend: theme.proteinColor
            ])
            .chartXSelection(value: $selectedDate)
            // Ein Tipp waehlt den Tag (derselbe noch einmal hebt auf), Halten und Ziehen wandert,
            // Ziehen allein scrollt die Seite.
            .chartTapOrHoldSelection(
                tap: { proxy, x in toggleSelection(proxy, x) },
                scrubBegan: { proxy, x in toggleSelection(proxy, x) },
                scrubChanged: { proxy, x in proxy.selectXValue(at: x) },
                scrubEnded: { _ in },
                scrubKey: { proxy, x in nearestDate(proxy, x) }
            )
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 4)) { value in
                    AxisGridLine()
                    AxisTick()
                    AxisValueLabel {
                        if let date = value.as(Date.self) {
                            Text(date.formatted(DateDisplay.styled(.dateTime.day().month(.abbreviated), format: dateDisplayFormat)))
                        }
                    }
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading)
            }
        }
        .padding(.vertical, 4)
        .onChange(of: selectedRange) { _, _ in
            selectedDate = nil
        }
    }
}

private struct WeightChartData {
    let measuredPoints: [WeightChartPoint]
    let trendPoints: [WeightChartPoint]
    let selectionPoints: [WeightChartSelectionPoint]
    let yDomain: ClosedRange<Double>

    static let empty = WeightChartData(measuredPoints: [], trendPoints: [], selectionPoints: [], yDomain: 0...1)

    private init(
        measuredPoints: [WeightChartPoint],
        trendPoints: [WeightChartPoint],
        selectionPoints: [WeightChartSelectionPoint],
        yDomain: ClosedRange<Double>
    ) {
        self.measuredPoints = measuredPoints
        self.trendPoints = trendPoints
        self.selectionPoints = selectionPoints
        self.yDomain = yDomain
    }

    init(weightLogs: [WeightLog], range: WeightChartRange, system: MeasurementSystem) {
        let calendar = Calendar.current
        let now = Date()
        let latestLogByDay = Dictionary(grouping: weightLogs) { log in
            calendar.startOfDay(for: log.date)
        }
        .compactMapValues { logs in
            logs.max { $0.date < $1.date }
        }

        let allPoints = latestLogByDay
            .map { day, log in
                WeightChartPoint(date: day, weight: BodyMeasurement.displayWeight(kilograms: log.weightKilograms, system: system))
            }
            .sorted { $0.date < $1.date }

        let visiblePoints: [WeightChartPoint]
        if let dayCount = range.dayCount,
           let startDate = calendar.date(byAdding: .day, value: -dayCount, to: now) {
            visiblePoints = allPoints.filter { $0.date >= startDate && $0.date <= now }
        } else {
            visiblePoints = allPoints
        }

        let computedTrendPoints = WeightTrendLine.points(from: visiblePoints)
        let computedSelectionPoints = visiblePoints.map { point in
            let trendAtDate = computedTrendPoints.first(where: { calendar.isDate($0.date, inSameDayAs: point.date) })?.weight
            return WeightChartSelectionPoint(
                date: point.date,
                weight: point.weight,
                trendWeight: trendAtDate
            )
        }

        let values = visiblePoints.map(\.weight) + computedTrendPoints.map(\.weight)

        if let minimum = values.min(), let maximum = values.max() {
            let padding = max((maximum - minimum) * 0.15, 0.5)
            yDomain = (minimum - padding)...(maximum + padding)
        } else {
            yDomain = 0...100
        }

        measuredPoints = visiblePoints
        trendPoints = computedTrendPoints
        selectionPoints = computedSelectionPoints
    }
}

private struct AdditionalNutritionStatisticsView: View {
    let calculator: NutritionTargetCalculator
    let profile: NutritionGoalProfile
    let weightLogs: [WeightLog]
    let foodLogs: [FoodLog]
    let dayStatuses: [FoodLogDayStatus]
    let dailyCalorieTargets: [DailyCalorieTargetLog]

    var body: some View {
        Form {
            Section("Verbrauch") {
                EnergyExpenditureChart(
                    points: calculator.energyExpenditureHistory(
                        weightLogs: weightLogs,
                        foodLogs: foodLogs,
                        dayStatuses: dayStatuses
                    )
                )
            }

            Section("Kalorienaufnahme") {
                CalorieIntakeChart(
                    foodLogs: foodLogs,
                    dailyCalorieTargets: dailyCalorieTargets
                )
            }
        }
        .navigationTitle("Weitere Statistiken")
    }
}

private struct EnergyExpenditureChart: View {
    let points: [EnergyExpenditurePoint]

    @State private var selectedRange: WeightChartRange = .month

    private var chartData: EnergyExpenditureChartData {
        EnergyExpenditureChartData(points: points, range: selectedRange)
    }

    var body: some View {
        let chartData = chartData

        if chartData.points.isEmpty {
            ContentUnavailableView(
                "Noch keine Verbrauchsdaten",
                systemImage: "flame",
                description: Text("Vollständige Food-Log-Tage und Gewichtsdaten werden benötigt, um den Verbrauch über mehrere Wochen zu schätzen.")
            )
            .frame(minHeight: 180)
        } else {
            EnergyExpenditureChartContent(
                chartData: chartData,
                selectedRange: $selectedRange
            )
        }
    }
}

private struct EnergyExpenditureChartContent: View {
    @Environment(\.dateDisplayFormat) private var dateDisplayFormat
    @Environment(\.appTheme) private var theme: AppTheme
    let chartData: EnergyExpenditureChartData
    @Binding var selectedRange: WeightChartRange

    @State private var selectedDate: Date?

    private var selectedPoint: EnergyExpenditurePoint? {
        guard !chartData.points.isEmpty else { return nil }
        guard let selectedDate else { return chartData.points.last }
        return chartData.points.nearest(to: selectedDate)
    }

    // Derselbe Punkt noch einmal hebt die Auswahl auf, jeder andere wird gewaehlt.
    private func toggleSelection(_ proxy: ChartProxy, _ x: CGFloat) {
        guard let date: Date = proxy.value(atX: x) else { return }
        if let current = selectedDate,
           chartData.points.nearest(to: current)?.date == chartData.points.nearest(to: date)?.date {
            selectedDate = nil
        } else {
            selectedDate = date
        }
    }

    private func nearestDate(_ proxy: ChartProxy, _ x: CGFloat) -> Date? {
        (proxy.value(atX: x) as Date?).flatMap { chartData.points.nearest(to: $0)?.date }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Verbrauch")
                            .font(.headline)
                        if let selectedPoint {
                            Text(selectedPoint.date.formatted(DateDisplay.styled(.dateTime.day().month().year(), format: dateDisplayFormat)))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }

                    Spacer()
                }

                Picker("Zeitraum", selection: $selectedRange) {
                    ForEach(WeightChartRange.allCases) { range in
                        Text(range.title).tag(range)
                    }
                }
                .pickerStyle(.segmented)
            }

            if let selectedPoint {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Verbrauch")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Text(selectedPoint.averageCalories.map { "\(Int($0.rounded())) kcal" } ?? "-")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(theme.proteinColor)
                }
            }

            Chart {
                ForEach(chartData.points) { point in
                    if let averageCalories = point.averageCalories {
                        LineMark(
                            x: .value("Datum", point.date),
                            y: .value("Verbrauch", averageCalories)
                        )
                        .foregroundStyle(theme.proteinColor)
                        .lineStyle(StrokeStyle(lineWidth: 2.5))
                        .interpolationMethod(.catmullRom)
                    }
                }

                if let selectedPoint, let averageCalories = selectedPoint.averageCalories {
                    RuleMark(x: .value("Auswahl", selectedPoint.date))
                        .foregroundStyle(.secondary.opacity(0.6))
                        .lineStyle(StrokeStyle(lineWidth: 1))

                    PointMark(
                        x: .value("Datum", selectedPoint.date),
                        y: .value("Verbrauch", averageCalories)
                    )
                    .foregroundStyle(theme.proteinColor)
                    .symbolSize(70)
                }
            }
            .frame(height: 210)
            .chartYScale(domain: chartData.yDomain)
            .chartXSelection(value: $selectedDate)
            // Ein Tipp waehlt den Tag (derselbe noch einmal hebt auf), Halten und Ziehen wandert,
            // Ziehen allein scrollt die Seite.
            .chartTapOrHoldSelection(
                tap: { proxy, x in toggleSelection(proxy, x) },
                scrubBegan: { proxy, x in toggleSelection(proxy, x) },
                scrubChanged: { proxy, x in proxy.selectXValue(at: x) },
                scrubEnded: { _ in },
                scrubKey: { proxy, x in nearestDate(proxy, x) }
            )
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 4)) { value in
                    AxisGridLine()
                    AxisTick()
                    AxisValueLabel {
                        if let date = value.as(Date.self) {
                            Text(date.formatted(DateDisplay.styled(.dateTime.day().month(.abbreviated), format: dateDisplayFormat)))
                        }
                    }
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading) { value in
                    AxisGridLine()
                    AxisTick()
                    if let calories = value.as(Double.self) {
                        AxisValueLabel("\(Int(calories))")
                    }
                }
            }
        }
        .padding(.vertical, 4)
        .onChange(of: selectedRange) { _, _ in
            selectedDate = nil
        }
    }
}

private struct EnergyExpenditureChartData {
    static let approximationLoggedDayCount = 30

    let points: [EnergyExpenditurePoint]
    let yDomain: ClosedRange<Double>

    init(points: [EnergyExpenditurePoint], range: WeightChartRange) {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        let sortedPoints = points.sorted { $0.date < $1.date }
        let visibleDates = Self.visibleDates(for: range, today: today, sourcePoints: sortedPoints, calendar: calendar)
        let visiblePoints = visibleDates.compactMap { date -> EnergyExpenditurePoint? in
            let completedWindow = sortedPoints
                .filter { $0.date <= date }
                .suffix(Self.approximationLoggedDayCount)
            guard !completedWindow.isEmpty else { return nil }

            let average = completedWindow.reduce(0) { $0 + $1.calories } / Double(completedWindow.count)
            return EnergyExpenditurePoint(
                date: date,
                calories: average,
                averageCalories: average
            )
        }

        let values = visiblePoints.compactMap(\.averageCalories)
        if let minimum = values.min(), let maximum = values.max() {
            let padding = max((maximum - minimum) * 0.15, 150)
            yDomain = max(0, minimum - padding)...(maximum + padding)
        } else {
            yDomain = 0...4000
        }

        self.points = visiblePoints
    }

    private static func visibleDates(
        for range: WeightChartRange,
        today: Date,
        sourcePoints: [EnergyExpenditurePoint],
        calendar: Calendar
    ) -> [Date] {
        if let dayCount = range.dayCount {
            return (1...dayCount).compactMap { offset in
                calendar.date(byAdding: .day, value: offset - dayCount - 1, to: today)
            }
        }

        guard let firstDate = sourcePoints.first?.date,
              let yesterday = calendar.date(byAdding: .day, value: -1, to: today) else {
            return []
        }

        let start = calendar.startOfDay(for: firstDate)
        let daysCount = calendar.dateComponents([.day], from: start, to: yesterday).day ?? 0
        guard daysCount >= 0 else { return [] }

        return (0...daysCount).compactMap { offset in
            calendar.date(byAdding: .day, value: offset, to: start)
        }
    }
}

private extension Array where Element == EnergyExpenditurePoint {
    func nearest(to date: Date) -> EnergyExpenditurePoint? {
        guard !isEmpty else { return nil }

        var lowerBound = 0
        var upperBound = count - 1

        while lowerBound < upperBound {
            let middle = (lowerBound + upperBound) / 2
            if self[middle].date < date {
                lowerBound = middle + 1
            } else {
                upperBound = middle
            }
        }

        let next = self[lowerBound]
        guard lowerBound > 0 else { return next }

        let previous = self[lowerBound - 1]
        return abs(previous.date.timeIntervalSince(date)) <= abs(next.date.timeIntervalSince(date)) ? previous : next
    }
}

private struct CalorieIntakeChart: View {
    let foodLogs: [FoodLog]
    let dailyCalorieTargets: [DailyCalorieTargetLog]

    @State private var selectedRange: WeightChartRange = .month

    private var chartData: CalorieIntakeChartData {
        CalorieIntakeChartData(
            foodLogs: foodLogs,
            dailyCalorieTargets: dailyCalorieTargets,
            range: selectedRange
        )
    }

    var body: some View {
        let chartData = chartData

        if chartData.points.isEmpty {
            ContentUnavailableView(
                "Noch keine Kaloriendaten",
                systemImage: "chart.bar.xaxis",
                description: Text("Führe dein Ernährungsprotokoll, um deine Kalorienaufnahme mit den historischen Zielwerten zu vergleichen.")
            )
            .frame(minHeight: 180)
        } else {
            CalorieIntakeChartContent(chartData: chartData, selectedRange: $selectedRange)
        }
    }
}

private struct CalorieIntakeChartContent: View {
    @Environment(\.dateDisplayFormat) private var dateDisplayFormat
    @Environment(\.appTheme) private var theme: AppTheme
    let chartData: CalorieIntakeChartData
    @Binding var selectedRange: WeightChartRange

    @State private var selectedDate: Date?

    private var selectedPoint: CalorieIntakePoint? {
        guard !chartData.points.isEmpty else { return nil }
        guard let selectedDate else { return chartData.points.last }
        return chartData.points.nearest(to: selectedDate)
    }

    // Derselbe Punkt noch einmal hebt die Auswahl auf, jeder andere wird gewaehlt.
    private func toggleSelection(_ proxy: ChartProxy, _ x: CGFloat) {
        guard let date: Date = proxy.value(atX: x) else { return }
        if let current = selectedDate,
           chartData.points.nearest(to: current)?.date == chartData.points.nearest(to: date)?.date {
            selectedDate = nil
        } else {
            selectedDate = date
        }
    }

    private func nearestDate(_ proxy: ChartProxy, _ x: CGFloat) -> Date? {
        (proxy.value(atX: x) as Date?).flatMap { chartData.points.nearest(to: $0)?.date }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Kalorienaufnahme")
                            .font(.headline)
                        if let selectedPoint {
                            Text(selectedPoint.title)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }

                    Spacer()
                }

                Picker("Zeitraum", selection: $selectedRange) {
                    ForEach(WeightChartRange.allCases) { range in
                        Text(range.title).tag(range)
                    }
                }
                .pickerStyle(.segmented)
            }

            if let selectedPoint {
                HStack(spacing: 16) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(chartData.isAggregated ? "Ø gegessen" : "Gegessen")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Text("\(selectedPoint.calories) kcal")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(theme.primaryAccent)
                    }

                    VStack(alignment: .leading, spacing: 2) {
                        Text("Ziel")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Text(selectedPoint.targetCalories.map { "\($0) kcal" } ?? "-")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(theme.proteinColor)
                    }
                }
            }

            Chart {
                ForEach(chartData.points) { point in
                    RectangleMark(
                        xStart: .value("Start", point.barStartDate),
                        xEnd: .value("Ende", point.barEndDate),
                        yStart: .value("Basis", 0),
                        yEnd: .value("Gegessen", point.calories)
                    )
                    .foregroundStyle(theme.primaryAccent)
                    .opacity(0.75)
                }

                ForEach(chartData.points) { point in
                    if let targetCalories = point.targetCalories {
                        LineMark(
                            x: .value("Datum", point.midDate),
                            y: .value("Ziel", targetCalories)
                        )
                        .foregroundStyle(theme.proteinColor)
                        .lineStyle(StrokeStyle(lineWidth: 2.5))
                        .interpolationMethod(.catmullRom)
                    }
                }

                if let selectedPoint {
                    RuleMark(x: .value("Auswahl", selectedPoint.midDate))
                        .foregroundStyle(.secondary.opacity(0.6))
                        .lineStyle(StrokeStyle(lineWidth: 1))

                    if let targetCalories = selectedPoint.targetCalories {
                        PointMark(
                            x: .value("Datum", selectedPoint.midDate),
                            y: .value("Ziel", targetCalories)
                        )
                        .foregroundStyle(theme.proteinColor)
                        .symbolSize(70)
                    }
                }
            }
            .frame(height: 210)
            .chartYScale(domain: chartData.yDomain)
            .chartXSelection(value: $selectedDate)
            // Ein Tipp waehlt den Tag (derselbe noch einmal hebt auf), Halten und Ziehen wandert,
            // Ziehen allein scrollt die Seite.
            .chartTapOrHoldSelection(
                tap: { proxy, x in toggleSelection(proxy, x) },
                scrubBegan: { proxy, x in toggleSelection(proxy, x) },
                scrubChanged: { proxy, x in proxy.selectXValue(at: x) },
                scrubEnded: { _ in },
                scrubKey: { proxy, x in nearestDate(proxy, x) }
            )
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 4)) { value in
                    AxisGridLine()
                    AxisTick()
                    AxisValueLabel {
                        if let date = value.as(Date.self) {
                            Text(date.formatted(DateDisplay.styled(.dateTime.day().month(.abbreviated), format: dateDisplayFormat)))
                        }
                    }
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading) { value in
                    AxisGridLine()
                    AxisTick()
                    if let calories = value.as(Int.self) {
                        AxisValueLabel("\(calories)")
                    }
                }
            }
        }
        .padding(.vertical, 4)
        .onChange(of: selectedRange) { _, _ in
            selectedDate = nil
        }
    }
}

private struct CalorieIntakeChartData {
    let points: [CalorieIntakePoint]
    let yDomain: ClosedRange<Int>
    let isAggregated: Bool

    init(
        foodLogs: [FoodLog],
        dailyCalorieTargets: [DailyCalorieTargetLog],
        range: WeightChartRange
    ) {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        let visibleDates = Self.visibleDates(for: range, today: today, foodLogs: foodLogs, calendar: calendar)
        let caloriesByDay = Dictionary(grouping: foodLogs) { log in
            calendar.startOfDay(for: log.date)
        }
        .mapValues { logs in
            logs.reduce(0) { $0 + $1.calories }
        }
        let targetsByDay = Dictionary(
            dailyCalorieTargets.map { target in
                (calendar.startOfDay(for: target.date), target)
            },
            uniquingKeysWith: { lhs, rhs in lhs.updatedAt >= rhs.updatedAt ? lhs : rhs }
        )
        .mapValues(\.calories)

        let dailyPoints = visibleDates.map { date in
            CalorieIntakePoint(
                date: date,
                calories: caloriesByDay[date] ?? 0,
                targetCalories: targetsByDay[date]
            )
        }
        let granularity = CalorieIntakeGranularity(range: range)
        isAggregated = granularity != .day
        points = Self.aggregate(dailyPoints, granularity: granularity, calendar: calendar)

        let values = points.flatMap { point -> [Int] in
            var values = [point.calories]
            if let targetCalories = point.targetCalories {
                values.append(targetCalories)
            }
            return values
        }
        if let maximum = values.max() {
            let paddedMaximum = max(Int((Double(maximum) * 1.12 / 100).rounded(.up) * 100), 100)
            yDomain = 0...paddedMaximum
        } else {
            yDomain = 0...3000
        }
    }

    private static func aggregate(_ points: [CalorieIntakePoint], granularity: CalorieIntakeGranularity, calendar: Calendar) -> [CalorieIntakePoint] {
        guard granularity != .day else { return points }

        let grouped = Dictionary(grouping: points) { point in
            granularity.bucketStart(for: point.date, calendar: calendar)
        }

        return grouped.keys.sorted().map { start in
            let bucketPoints = grouped[start, default: []]
            let targetValues = bucketPoints.compactMap(\.targetCalories)
            let averagedTarget = targetValues.isEmpty ? nil : Int((Double(targetValues.reduce(0, +)) / Double(targetValues.count)).rounded())
            let averagedCalories = bucketPoints.isEmpty ? 0 : Int((Double(bucketPoints.reduce(0) { $0 + $1.calories }) / Double(bucketPoints.count)).rounded())
            return CalorieIntakePoint(
                date: start,
                endDate: granularity.bucketEnd(for: start, calendar: calendar),
                displayEndDate: bucketPoints.map(\.date).max() ?? start,
                calories: averagedCalories,
                targetCalories: averagedTarget
            )
        }
    }

    private static func visibleDates(
        for range: WeightChartRange,
        today: Date,
        foodLogs: [FoodLog],
        calendar: Calendar
    ) -> [Date] {
        if let dayCount = range.dayCount {
            return (0..<dayCount).compactMap { offset in
                calendar.date(byAdding: .day, value: offset - dayCount + 1, to: today)
            }
        }

        guard let firstDate = foodLogs.map({ calendar.startOfDay(for: $0.date) }).min() else {
            return []
        }
        let start = calendar.startOfDay(for: firstDate)
        let daysCount = calendar.dateComponents([.day], from: start, to: today).day ?? 0
        guard daysCount >= 0 else { return [] }

        return (0...daysCount).compactMap { offset in
            calendar.date(byAdding: .day, value: offset, to: start)
        }
    }
}

private enum CalorieIntakeGranularity: Equatable {
    case day
    case week
    case month

    init(range: WeightChartRange) {
        switch range {
        case .week, .month:
            self = .day
        case .threeMonths:
            self = .week
        case .year, .max:
            self = .month
        }
    }

    func bucketStart(for date: Date, calendar: Calendar) -> Date {
        switch self {
        case .day:
            return calendar.startOfDay(for: date)
        case .week:
            let components = calendar.dateComponents([.yearForWeekOfYear, .weekOfYear], from: date)
            return calendar.date(from: components).map { calendar.startOfDay(for: $0) } ?? calendar.startOfDay(for: date)
        case .month:
            let components = calendar.dateComponents([.year, .month], from: date)
            return calendar.date(from: components).map { calendar.startOfDay(for: $0) } ?? calendar.startOfDay(for: date)
        }
    }

    func bucketEnd(for start: Date, calendar: Calendar) -> Date {
        switch self {
        case .day:
            return calendar.date(byAdding: .day, value: 1, to: start) ?? start
        case .week:
            return calendar.date(byAdding: .day, value: 7, to: start) ?? start
        case .month:
            return calendar.date(byAdding: .month, value: 1, to: start) ?? start
        }
    }
}

private struct CalorieIntakePoint: Identifiable {
    let date: Date
    let endDate: Date
    let displayEndDate: Date
    let calories: Int
    let targetCalories: Int?

    init(date: Date, endDate: Date? = nil, displayEndDate: Date? = nil, calories: Int, targetCalories: Int?) {
        self.date = date
        self.endDate = endDate ?? Calendar.current.date(byAdding: .day, value: 1, to: date) ?? date
        self.displayEndDate = displayEndDate ?? date
        self.calories = calories
        self.targetCalories = targetCalories
    }

    var id: TimeInterval {
        date.timeIntervalSinceReferenceDate
    }

    var midDate: Date {
        date.addingTimeInterval(endDate.timeIntervalSince(date) / 2)
    }

    var barStartDate: Date {
        insetDate(fromStart: true)
    }

    var barEndDate: Date {
        insetDate(fromStart: false)
    }

    private func insetDate(fromStart: Bool) -> Date {
        let interval = endDate.timeIntervalSince(date)
        guard interval > 0 else { return date }
        let inset = interval * 0.08
        return fromStart ? date.addingTimeInterval(inset) : endDate.addingTimeInterval(-inset)
    }

    var title: String {
        if Calendar.current.isDate(date, inSameDayAs: displayEndDate) {
            return date.formatted(DateDisplay.styled(.dateTime.day().month().year()))
        }
        return String(localized: "\(date.formatted(DateDisplay.styled(.dateTime.day().month().year()))) bis \(displayEndDate.formatted(DateDisplay.styled(.dateTime.day().month().year())))")
    }
}

private extension Array where Element == CalorieIntakePoint {
    func nearest(to date: Date) -> CalorieIntakePoint? {
        guard !isEmpty else { return nil }

        var lowerBound = 0
        var upperBound = count - 1

        while lowerBound < upperBound {
            let middle = (lowerBound + upperBound) / 2
            if self[middle].midDate < date {
                lowerBound = middle + 1
            } else {
                upperBound = middle
            }
        }

        let next = self[lowerBound]
        guard lowerBound > 0 else { return next }

        let previous = self[lowerBound - 1]
        return abs(previous.midDate.timeIntervalSince(date)) <= abs(next.midDate.timeIntervalSince(date)) ? previous : next
    }
}

private struct ChartLegendItem: View {
    let title: String
    let color: Color

    var body: some View {
        Label {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
        } icon: {
            Circle()
                .fill(color)
                .frame(width: 8, height: 8)
        }
    }
}

private struct WeightChartPoint: Identifiable {
    let date: Date
    let weight: Double

    var id: TimeInterval {
        date.timeIntervalSinceReferenceDate
    }
}

private struct WeightChartSelectionPoint {
    let date: Date
    let weight: Double
    let trendWeight: Double?
}

private enum WeightChartRange: String, CaseIterable, Identifiable {
    case week
    case month
    case threeMonths
    case year
    case max

    var id: String { rawValue }

    var title: String {
        switch self {
        case .week:
            return String(localized: "1W")
        case .month:
            return String(localized: "1M")
        case .threeMonths:
            return String(localized: "3M")
        case .year:
            return String(localized: "1J")
        case .max:
            return String(localized: "Max")
        }
    }

    var dayCount: Int? {
        switch self {
        case .week:
            return 7
        case .month:
            return 30
        case .threeMonths:
            return 90
        case .year:
            return 365
        case .max:
            return nil
        }
    }


    var showsMeasuredPointMarks: Bool {
        switch self {
        case .week, .month:
            return true
        case .threeMonths, .year, .max:
            return false
        }
    }
}

private extension Array where Element == WeightChartSelectionPoint {
    func nearest(to date: Date) -> WeightChartSelectionPoint? {
        guard !isEmpty else { return nil }

        var lowerBound = 0
        var upperBound = count - 1

        while lowerBound < upperBound {
            let middle = (lowerBound + upperBound) / 2
            if self[middle].date < date {
                lowerBound = middle + 1
            } else {
                upperBound = middle
            }
        }

        let next = self[lowerBound]
        guard lowerBound > 0 else { return next }

        let previous = self[lowerBound - 1]
        return abs(previous.date.timeIntervalSince(date)) <= abs(next.date.timeIntervalSince(date)) ? previous : next
    }
}

private struct WeightTrendLine {
    static func points(from measuredPoints: [WeightChartPoint]) -> [WeightChartPoint] {
        guard !measuredPoints.isEmpty else { return [] }

        let alpha = 0.1
        var currentTrend = measuredPoints[0].weight
        var trendPoints: [WeightChartPoint] = []
        
        let calendar = Calendar.current
        guard let firstDate = measuredPoints.first?.date,
              let lastDate = measuredPoints.last?.date else { return [] }
        
        let daysCount = calendar.dateComponents([.day], from: firstDate, to: lastDate).day ?? 0
        
        for i in 0...daysCount {
            if let date = calendar.date(byAdding: .day, value: i, to: firstDate) {
                if let measurement = measuredPoints.first(where: { calendar.isDate($0.date, inSameDayAs: date) }) {
                    currentTrend = currentTrend + alpha * (measurement.weight - currentTrend)
                }
                trendPoints.append(WeightChartPoint(date: date, weight: currentTrend))
            }
        }
        
        return trendPoints
    }
}

enum MacroKind: Hashable, Identifiable {
    case protein
    case fat
    case carbohydrates

    var id: Self { self }

    var title: String {
        switch self {
        case .protein:
            return String(localized: "Protein")
        case .fat:
            return String(localized: "Fett")
        case .carbohydrates:
            return String(localized: "Kohlenhydrate")
        }
    }

    var shortTitle: String {
        switch self {
        case .protein: return String(localized: "P")
        case .fat: return String(localized: "F")
        case .carbohydrates: return String(localized: "K")
        }
    }

    func grams(from log: FoodLog) -> Double {
        switch self {
        case .protein: return log.proteinGrams ?? 0
        case .fat: return log.fatGrams ?? 0
        case .carbohydrates: return log.carbohydrateGrams ?? 0
        }
    }

    func color(for theme: AppTheme) -> Color {
        switch self {
        case .protein: return theme.proteinColor
        case .fat: return theme.fatColor
        case .carbohydrates: return theme.carbColor
        }
    }
}

private struct MacroDisplay {
    static func grams(_ value: Double?) -> String {
        guard let value else { return "-" }
        return String(format: "%.1fg", value)
    }
}

private struct MealJournalView: View {
    @Query(sort: \FoodIconRule.updatedAt, order: .reverse) private var foodIconRules: [FoodIconRule]

    @Binding var selectedDate: Date
    let logs: [FoodLog]
    let calorieGoal: Int
    @Binding var isDayComplete: Bool
    @Binding var selectedLogIDs: Set<UUID>
    @Binding var isSelectingLogs: Bool
    @Binding var showingLogActions: Bool
    let onEditLog: (FoodLog) -> Void
    let onDeleteLogs: ([FoodLog]) -> Void

    let recipes: [CustomFoodRecipe]
    @Binding var isSearchFocused: Bool
    let onScan: () -> Void
    let onSelectProduct: (ScannedFoodProduct) -> Void
    let makeProductFromLog: (FoodLog) -> ScannedFoodProduct
    let makeProductFromRecipe: (CustomFoodRecipe) -> ScannedFoodProduct
    @Binding var isJournalActive: Bool
    // Eingebettet als Spalte statt als eigener Bildschirm: dann traegt die Ansicht darum herum
    // schon den Titel, und ein zweiter ueberschriebe ihn.
    var isEmbedded = false

    private var dayLogs: [FoodLog] {
        logs
            .filter { Calendar.current.isDate($0.date, inSameDayAs: selectedDate) }
            .sorted { $0.date < $1.date }
    }

    private var hourGroups: [MealJournalHourGroup] {
        let calendar = Calendar.current
        let grouped = Dictionary(grouping: dayLogs) { log in
            calendar.component(.hour, from: log.date)
        }

        return grouped.keys.sorted().map { hour in
            MealJournalHourGroup(hour: hour, logs: grouped[hour, default: []].sorted { $0.date < $1.date })
        }
    }

    private var calories: Int {
        dayLogs.reduce(0) { $0 + $1.calories }
    }

    private var protein: Double {
        dayLogs.reduce(0) { $0 + ($1.proteinGrams ?? 0) }
    }

    private var fat: Double {
        dayLogs.reduce(0) { $0 + ($1.fatGrams ?? 0) }
    }

    private var carbohydrates: Double {
        dayLogs.reduce(0) { $0 + ($1.carbohydrateGrams ?? 0) }
    }

    var body: some View {
        List {
            Section {
                FoodLogDateNavigator(
                    selectedDate: $selectedDate,
                    onPreviousDay: { changeSelectedDate(by: -1) },
                    onNextDay: { changeSelectedDate(by: 1) }
                )

                MealJournalSummaryCard(
                    calories: calories,
                    calorieGoal: calorieGoal,
                    protein: protein,
                    fat: fat,
                    carbohydrates: carbohydrates
                )

                Toggle("Tag vollständig geloggt", isOn: $isDayComplete)

                if !isDayComplete {
                    Text("Dieser Tag wird nicht für dynamische Zielwerte verwendet.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if dayLogs.isEmpty {
                Section {
                    ContentUnavailableView(
                        "Kein Protokoll",
                        systemImage: "fork.knife",
                        description: Text("Für diesen Tag wurden noch keine Lebensmittel geloggt.")
                    )
                    .frame(minHeight: 180)
                }
            } else {
                ForEach(hourGroups) { group in
                    Section {
                        ForEach(group.logs) { log in
                            mealRow(log)
                        }
                        .onDelete { offsets in
                            deleteLogs(at: offsets, in: group)
                        }
                    } header: {
                        MealJournalHourHeader(group: group)
                    }
                }
            }
        }
        .simultaneousGesture(
            DragGesture().onChanged { _ in
                if isSearchFocused {
                    isSearchFocused = false
                    dismissKeyboard()
                }
            }
        )
        .navigationTitle(isEmbedded ? Text(verbatim: "") : Text("Ernährungsprotokoll"))
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if isSelectingLogs {
                    Button("Aktionen") {
                        showingLogActions = true
                    }
                    .disabled(selectedLogIDs.isEmpty)

                    Button("Fertig") {
                        isSelectingLogs = false
                        selectedLogIDs.removeAll()
                    }
                } else {
                    Button("Auswählen") {
                        isSelectingLogs = true
                    }
                    .disabled(dayLogs.isEmpty)
                }
            }
        }
        .onChange(of: selectedDate) { _, _ in
            selectedLogIDs.removeAll()
        }
        .onAppear {
            isJournalActive = true
        }
        .onDisappear {
            isJournalActive = false
            isSearchFocused = false
            dismissKeyboard()
            if isSelectingLogs {
                isSelectingLogs = false
                selectedLogIDs.removeAll()
            }
        }
        .foodProductSearch(
            isPresented: true,
            isSearchFocused: $isSearchFocused,
            logs: logs,
            recipes: recipes,
            makeProductFromLog: makeProductFromLog,
            makeProductFromRecipe: makeProductFromRecipe,
            onScan: onScan,
            onSelect: onSelectProduct
        )
    }

    @ViewBuilder
    private func mealRow(_ log: FoodLog) -> some View {
        if isSelectingLogs {
            Button {
                toggleSelection(log)
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: selectedLogIDs.contains(log.id) ? "checkmark.circle.fill" : "circle")
                        .font(.title3)
                        .foregroundStyle(selectedLogIDs.contains(log.id) ? .blue : .secondary)
                        .frame(width: 28)

                    FoodLogRow(log: log, iconRules: foodIconRules)
                }
            }
            .buttonStyle(.plain)
        } else {
            Button {
                onEditLog(log)
            } label: {
                FoodLogRow(log: log, iconRules: foodIconRules)
            }
            .buttonStyle(.plain)
        }
    }

    private func changeSelectedDate(by dayDelta: Int) {
        selectedDate = Calendar.current.date(byAdding: .day, value: dayDelta, to: selectedDate) ?? selectedDate
    }

    private func toggleSelection(_ log: FoodLog) {
        if selectedLogIDs.contains(log.id) {
            selectedLogIDs.remove(log.id)
        } else {
            selectedLogIDs.insert(log.id)
        }
    }

    private func deleteLogs(at offsets: IndexSet, in group: MealJournalHourGroup) {
        let logsToDelete = offsets.map { group.logs[$0] }
        selectedLogIDs.subtract(logsToDelete.map(\.id))
        onDeleteLogs(logsToDelete)
    }
}

private struct MealJournalHourGroup: Identifiable {
    let hour: Int
    let logs: [FoodLog]

    var id: Int { hour }

    var title: String {
        String(format: String(localized: "%02d Uhr"), hour)
    }

    var calories: Int {
        logs.reduce(0) { $0 + $1.calories }
    }

    var protein: Double {
        logs.reduce(0) { $0 + ($1.proteinGrams ?? 0) }
    }

    var fat: Double {
        logs.reduce(0) { $0 + ($1.fatGrams ?? 0) }
    }

    var carbohydrates: Double {
        logs.reduce(0) { $0 + ($1.carbohydrateGrams ?? 0) }
    }
}

private struct MealJournalHourHeader: View {
    let group: MealJournalHourGroup

    var body: some View {
        HStack(spacing: 8) {
            Text(group.title)

            Spacer(minLength: 12)

            HStack(spacing: 12) {
                MealJournalHourMetric(value: group.calories) {
                    Image(systemName: "flame.fill")
                        .font(.caption2.weight(.bold))
                }

                MealJournalHourMetric(value: displayValue(for: group.protein)) {
                    Text("P")
                }

                MealJournalHourMetric(value: displayValue(for: group.fat)) {
                    Text("F")
                }

                MealJournalHourMetric(value: displayValue(for: group.carbohydrates)) {
                    Text("K")
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.8)
        }
    }

    private func displayValue(for value: Double) -> Int {
        Int(value.rounded())
    }
}

private struct MealJournalHourMetric<Badge: View>: View {
    let value: Int
    @ViewBuilder let badge: () -> Badge

    var body: some View {
        HStack(spacing: 4) {
            Text("\(value)")
                .font(.caption.weight(.semibold))
                .monospacedDigit()
                .fixedSize(horizontal: true, vertical: false)

            badge()
                .font(.caption.weight(.bold))
                .foregroundStyle(.primary)
                .frame(width: 22, height: 22)
                .background(Color.secondary.opacity(0.16), in: Circle())
        }
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: true, vertical: false)
        .layoutPriority(1)
    }
}

private struct MealJournalSummaryCard: View {
    let calories: Int
    let calorieGoal: Int
    let protein: Double
    let fat: Double
    let carbohydrates: Double

    private var calorieText: String {
        guard calorieGoal > 0 else { return "\(calories) kcal" }
        return "\(calories) / \(calorieGoal) kcal"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(calorieText)
                    .font(.headline)
                Spacer()
                Text("Gesamt")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 6) {
                MacroValueChip(kind: .protein, value: protein)
                MacroValueChip(kind: .fat, value: fat)
                MacroValueChip(kind: .carbohydrates, value: carbohydrates)
            }
        }
        .padding(.vertical, 4)
    }
}

private struct FoodLogDateNavigator: View {
    @Binding var selectedDate: Date
    let onPreviousDay: () -> Void
    let onNextDay: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Button(action: onPreviousDay) {
                Image(systemName: "chevron.left")
                    .frame(width: 32, height: 32)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Vorheriger Tag")

            DatePicker(
                "Datum",
                selection: $selectedDate,
                displayedComponents: [.date]
            )
            .labelsHidden()
            .datePickerStyle(.compact)
            .frame(maxWidth: .infinity)

            Button(action: onNextDay) {
                Image(systemName: "chevron.right")
                    .frame(width: 32, height: 32)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Nächster Tag")
        }
        .frame(maxWidth: .infinity)
    }
}

private struct DailyNutritionSummary: View {
    @Environment(\.dateDisplayFormat) private var dateDisplayFormat
    @Environment(\.measurementSystem) private var measurementSystem
    @State private var summaryMode: CalorieSummaryMode = .consumed
    @State private var selectedMacro: MacroKind?

    let date: Date
    let calories: Int
    let remainingCalories: Int
    let calorieGoal: Int
    let calorieProgress: Double
    let protein: Double
    let fat: Double
    let carbohydrates: Double
    let proteinGoal: Double
    let fatGoal: Double
    let carbohydrateGoal: Double
    let trendWeight: Double?
    let explanation: String
    let logs: [FoodLog]

    private var dateTitle: String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) {
            return String(localized: "Heute")
        }
        if calendar.isDateInYesterday(date) {
            return String(localized: "Gestern")
        }
        if calendar.isDateInTomorrow(date) {
            return String(localized: "Morgen")
        }
        return date.formatted(
            DateDisplay.styled(.dateTime.day().month(.wide).year(), format: dateDisplayFormat)
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(dateTitle)
                    .font(.headline)
            }
            .padding(.leading, 8)

            CalorieGoalRing(
                calories: calories,
                remainingCalories: remainingCalories,
                calorieGoal: calorieGoal,
                consumedProgress: calorieProgress,
                mode: summaryMode
            )
            .frame(maxWidth: .infinity)

            HStack(spacing: 8) {
                MacroSummaryPill(kind: .protein, value: protein, goal: proteinGoal, mode: summaryMode)
                    .onTapGesture { selectedMacro = .protein }
                MacroSummaryPill(kind: .fat, value: fat, goal: fatGoal, mode: summaryMode)
                    .onTapGesture { selectedMacro = .fat }
                MacroSummaryPill(kind: .carbohydrates, value: carbohydrates, goal: carbohydrateGoal, mode: summaryMode)
                    .onTapGesture { selectedMacro = .carbohydrates }
            }

            VStack(alignment: .leading, spacing: 2) {
                if let trendWeight {
                    Text(String(format: String(localized: "Trendgewicht: %.1f %@"), BodyMeasurement.displayWeight(kilograms: trendWeight, system: measurementSystem), BodyMeasurement.weightUnit(measurementSystem)))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Text(explanation)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            Picker("Kalorienansicht", selection: $summaryMode) {
                ForEach(CalorieSummaryMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .pickerStyle(.segmented)
        }
        .padding(.vertical, 4)
        .sheet(item: $selectedMacro) { macro in
            MacroDetailSheet(macro: macro, initialDate: date, logs: logs)
        }
    }
}

private enum CalorieSummaryMode: String, CaseIterable, Identifiable {
    case consumed
    case remaining

    var id: String { rawValue }

    var title: String {
        switch self {
        case .consumed:
            return String(localized: "Verbraucht")
        case .remaining:
            return String(localized: "Übrig")
        }
    }
}

private struct CalorieGoalRing: View {
    @Environment(\.appTheme) private var theme: AppTheme
    let calories: Int
    let remainingCalories: Int
    let calorieGoal: Int
    let consumedProgress: Double
    let mode: CalorieSummaryMode

    private var isOverGoal: Bool {
        calorieGoal > 0 && remainingCalories < 0
    }

    private var displayedValue: Int {
        switch mode {
        case .consumed:
            return calories
        case .remaining:
            return abs(remainingCalories)
        }
    }

    private var displayedLabel: String {
        switch mode {
        case .consumed:
            return String(localized: "verbraucht")
        case .remaining:
            return isOverGoal ? String(localized: "drüber") : String(localized: "übrig")
        }
    }

    private var ringProgress: Double {
        switch mode {
        case .consumed:
            return consumedProgress
        case .remaining:
            guard calorieGoal > 0 else { return 0 }
            guard !isOverGoal else { return 1 }
            return min(Double(remainingCalories) / Double(calorieGoal), 1)
        }
    }

    private var ringColor: Color {
        guard !isOverGoal else { return theme.expenseColor }

        switch mode {
        case .consumed:
            return theme.primaryAccent
        case .remaining:
            return theme.proteinColor
        }
    }

    private var ringDirection: RingDirection {
        switch mode {
        case .consumed:
            return .forward
        case .remaining:
            return .backward
        }
    }

    private var leadingMetricValue: Int {
        switch mode {
        case .consumed:
            return abs(remainingCalories)
        case .remaining:
            return calories
        }
    }

    private var leadingMetricTitle: String {
        switch mode {
        case .consumed:
            return isOverGoal ? String(localized: "Drüber") : String(localized: "Übrig")
        case .remaining:
            return String(localized: "Verbraucht")
        }
    }

    private var leadingMetricColor: Color? {
        mode == .consumed && isOverGoal ? theme.expenseColor : nil
    }

    var body: some View {
        GeometryReader { proxy in
            let sideWidth = min(max(proxy.size.width * 0.18, 54), 66)
            let ringWidth = max(proxy.size.width - sideWidth * 2 - 12, 168)

            HStack(alignment: .center, spacing: 6) {
                CalorieSideMetric(
                    value: leadingMetricValue,
                    title: "\(leadingMetricTitle)",
                    width: sideWidth,
                    valueColor: leadingMetricColor
                )

                ZStack {
                    ThreeQuarterRing(progress: 1, direction: .forward)
                        .stroke(.secondary.opacity(0.18), style: StrokeStyle(lineWidth: 16, lineCap: .round))

                    ThreeQuarterRing(progress: ringProgress, direction: ringDirection)
                        .stroke(ringColor, style: StrokeStyle(lineWidth: 16, lineCap: .round))
                        .animation(.easeOut(duration: 0.35), value: ringProgress)

                    VStack(spacing: 3) {
                        Text("\(displayedValue)")
                            .font(.system(size: 38, weight: .bold, design: .rounded))
                            .foregroundStyle(isOverGoal ? theme.expenseColor : .primary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.58)
                            .monospacedDigit()
                            .contentTransition(.numericText())
                            .animation(.easeOut(duration: 0.25), value: displayedValue)
                            .frame(maxWidth: min(ringWidth * 0.62, 138))
                        Text(displayedLabel)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(width: ringWidth, height: 184)

                CalorieSideMetric(value: calorieGoal, title: "Ziel", width: sideWidth)
            }
            .frame(width: proxy.size.width, height: 184)
        }
        .frame(height: 184)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Kalorien")
        .accessibilityValue("\(displayedValue) Kilokalorien \(displayedLabel), Ziel \(calorieGoal) Kilokalorien")
        .sensoryFeedback(.warning, trigger: isOverGoal) { previous, current in
            !previous && current
        }
    }
}

private enum WeightSeriesLabel {
    static let measured = String(localized: "Gewicht")
    static let trend = String(localized: "Trendgewicht")
}

private struct CalorieSideMetric: View {
    let value: Int
    let title: LocalizedStringResource
    let width: CGFloat
    var valueColor: Color?

    var body: some View {
        VStack(spacing: 2) {
            Text("\(value)")
                .font(.title3.weight(.bold))
                .foregroundStyle(valueColor ?? .primary)
                .monospacedDigit()
                .contentTransition(.numericText())
                .animation(.easeOut(duration: 0.25), value: value)
                .lineLimit(1)
                .minimumScaleFactor(0.62)
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.78)
        }
        .frame(width: width)
    }
}

private struct ThreeQuarterRing: Shape {
    var progress: Double
    var direction: RingDirection

    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let clampedProgress = min(max(progress, 0), 1)
        let arcDegrees = 270 * clampedProgress
        let radius = min(rect.width, rect.height) * 0.40
        let center = CGPoint(x: rect.midX, y: rect.minY + radius + 8)
        let startAngle: Angle
        let endAngle: Angle
        let clockwise: Bool

        switch direction {
        case .forward:
            startAngle = .degrees(135)
            endAngle = .degrees(135 + arcDegrees)
            clockwise = false
        case .backward:
            startAngle = .degrees(45)
            endAngle = .degrees(45 - arcDegrees)
            clockwise = true
        }

        path.addArc(
            center: center,
            radius: radius,
            startAngle: startAngle,
            endAngle: endAngle,
            clockwise: clockwise
        )
        return path
    }
}

private enum RingDirection {
    case forward
    case backward
}

private struct MacroSummaryPill: View {
    @Environment(\.appTheme) private var theme: AppTheme
    let kind: MacroKind
    let value: Double
    let goal: Double
    let mode: CalorieSummaryMode

    private var macroColor: Color {
        switch kind {
        case .protein: return theme.proteinColor
        case .fat: return theme.fatColor
        case .carbohydrates: return theme.carbColor
        }
    }

    private var isOverGoal: Bool {
        goal > 0 && value > goal
    }

    private var barColor: Color {
        isOverGoal ? theme.expenseColor : macroColor
    }

    private var displayedValue: Double {
        switch mode {
        case .consumed:
            return value
        case .remaining:
            return abs(goal - value)
        }
    }

    private var progress: Double {
        guard goal > 0 else { return 0 }
        guard !isOverGoal else { return 1 }

        switch mode {
        case .consumed:
            return min(max(value / goal, 0), 1)
        case .remaining:
            return min(max((goal - value) / goal, 0), 1)
        }
    }

    private var valueText: String {
        switch mode {
        case .consumed:
            return String(format: "%.1f / %.0f g", displayedValue, goal)
        case .remaining:
            return isOverGoal
                ? String(format: String(localized: "%.1f g drüber"), displayedValue)
                : String(format: String(localized: "%.1f g übrig"), displayedValue)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(kind.title)
                .font(.caption2)
                .foregroundStyle(.secondary)
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Rectangle()
                        .fill(barColor.opacity(0.18))
                    Rectangle()
                        .fill(barColor)
                        .frame(width: proxy.size.width * progress)
                }
            }
            .frame(height: 4)
            Text(valueText)
                .font(.caption.weight(.semibold))
                .foregroundStyle(barColor)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(barColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
    }
}


private extension View {
    func foodProductSearch(
        isPresented: Bool,
        isSearchFocused: Binding<Bool>,
        logs: [FoodLog],
        recipes: [CustomFoodRecipe],
        makeProductFromLog: @escaping (FoodLog) -> ScannedFoodProduct,
        makeProductFromRecipe: @escaping (CustomFoodRecipe) -> ScannedFoodProduct,
        onScan: @escaping () -> Void,
        onSelect: @escaping (ScannedFoodProduct) -> Void
    ) -> some View {
        modifier(
            FoodProductSearchModifier(
                isPresented: isPresented,
                isSearchFocused: isSearchFocused,
                logs: logs,
                recipes: recipes,
                makeProductFromLog: makeProductFromLog,
                makeProductFromRecipe: makeProductFromRecipe,
                onScan: onScan,
                onSelect: onSelect
            )
        )
    }
}

private struct FoodProductSearchModifier: ViewModifier {
    let isPresented: Bool
    @Binding var isSearchFocused: Bool
    let logs: [FoodLog]
    let recipes: [CustomFoodRecipe]
    let makeProductFromLog: (FoodLog) -> ScannedFoodProduct
    let makeProductFromRecipe: (CustomFoodRecipe) -> ScannedFoodProduct
    let onScan: () -> Void
    let onSelect: (ScannedFoodProduct) -> Void

    @State private var searchText = ""
    @State private var localProducts: [ScannedFoodProduct] = []
    @State private var remoteProducts: [ScannedFoodProduct] = []
    @State private var isSearching = false
    @State private var localSearchTask: Task<Void, Never>?
    @State private var searchTask: Task<Void, Never>?

    private let productLookupService = FoodProductLookupService()
    private let maxLocalSuggestionCount = 8

    private var trimmedSearchText: String {
        searchText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var shouldShowSearchResults: Bool {
        isPresented && isSearchFocused
    }

    private var isShowingRecents: Bool {
        trimmedSearchText.isEmpty
    }

    func body(content: Content) -> some View {
        content
            .safeAreaInset(edge: .bottom) {
                if isPresented {
                    FoodSearchBar(
                        searchText: $searchText,
                        isSearchFocused: $isSearchFocused,
                        isSearching: isSearching,
                        onScan: onScan
                    )
                }
            }
            .overlay(alignment: .bottom) {
                if shouldShowSearchResults {
                    ProductSearchResultsPanel(
                        title: isShowingRecents ? "Zuletzt getrackt" : "Vorschläge",
                        emptyMessage: isShowingRecents
                            ? "Noch nichts getrackt. Tippe einen Namen, um zu suchen."
                            : "Keine Treffer im Verlauf oder in Open Food Facts.",
                        localProducts: localProducts,
                        remoteProducts: remoteProducts,
                        isSearching: isSearching,
                        onClose: {
                            isSearchFocused = false
                            dismissKeyboard()
                        },
                        onSelect: onSelect
                    )
                    .padding(.horizontal)
                    .padding(.bottom, 78)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(.easeInOut(duration: 0.18), value: shouldShowSearchResults)
            .onChange(of: searchText) { _, _ in
                updateSearchResults()
            }
            .onChange(of: logs.count) { _, _ in
                scheduleLocalSuggestions()
            }
            .onChange(of: recipes.count) { _, _ in
                scheduleLocalSuggestions()
            }
            .onChange(of: isPresented) { _, isPresented in
                if !isPresented {
                    resetSearch()
                }
            }
            .onChange(of: isSearchFocused) { _, isFocused in
                if isFocused, trimmedSearchText.isEmpty {
                    refreshLocalSuggestions(matching: "")
                }
            }
            .onDisappear {
                localSearchTask?.cancel()
                searchTask?.cancel()
            }
    }

    private func updateSearchResults() {
        scheduleLocalSuggestions()
        scheduleRemoteSearch()
    }

    private func scheduleLocalSuggestions() {
        localSearchTask?.cancel()

        let query = trimmedSearchText
        guard !query.isEmpty else {
            refreshLocalSuggestions(matching: "")
            return
        }

        localSearchTask = Task {
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled else { return }

            await MainActor.run {
                guard trimmedSearchText == query else { return }
                refreshLocalSuggestions(matching: query)
            }
        }
    }

    private func refreshLocalSuggestions(matching searchText: String? = nil) {
        let suggestions = makeLocalSuggestions(matching: searchText ?? trimmedSearchText)
        if suggestions != localProducts {
            localProducts = suggestions
        }
    }

    private func makeLocalSuggestions(matching searchText: String) -> [ScannedFoodProduct] {
        let query = searchText.localizedLowercase
        guard !query.isEmpty else { return recentlyTrackedSuggestions() }

        var seenKeys = Set<String>()
        var products: [ScannedFoodProduct] = []
        products.reserveCapacity(maxLocalSuggestionCount)

        for recipe in recipes {
            guard recipe.name.localizedLowercase.contains(query) else { continue }

            products.append(makeProductFromRecipe(recipe))
            guard products.count < maxLocalSuggestionCount else { return products }
        }

        for log in logs {
            let barcode = log.barcode?.trimmingCharacters(in: .whitespacesAndNewlines)
            let normalizedName = log.name.localizedLowercase
            let nameMatches = normalizedName.contains(query)
            let barcodeMatches = barcode?.contains(query) == true
            guard nameMatches || barcodeMatches else { continue }

            let key = barcode?.isEmpty == false ? "barcode:\(barcode ?? "")" : "name:\(normalizedName)"
            guard seenKeys.insert(key).inserted else { continue }

            products.append(makeProductFromLog(log))
            guard products.count < maxLocalSuggestionCount else { return products }
        }

        return products
    }

    private func scheduleRemoteSearch() {
        searchTask?.cancel()

        let query = trimmedSearchText
        if !remoteProducts.isEmpty {
            remoteProducts = []
        }

        guard query.count >= 2 else {
            if isSearching {
                isSearching = false
            }
            return
        }

        if !isSearching {
            isSearching = true
        }

        searchTask = Task {
            try? await Task.sleep(for: .milliseconds(450))
            guard !Task.isCancelled else { return }

            do {
                let products = try await productLookupService.searchProducts(matching: query)
                await MainActor.run {
                    guard trimmedSearchText == query else { return }
                    remoteProducts = products
                    isSearching = false
                }
            } catch {
                await MainActor.run {
                    guard trimmedSearchText == query else { return }
                    remoteProducts = []
                    isSearching = false
                }
            }
        }
    }

    private func recentlyTrackedSuggestions() -> [ScannedFoodProduct] {
        var seenKeys = Set<String>()
        var products: [ScannedFoodProduct] = []
        products.reserveCapacity(maxLocalSuggestionCount)

        for log in logs {
            let barcode = log.barcode?.trimmingCharacters(in: .whitespacesAndNewlines)
            let key = barcode?.isEmpty == false ? "barcode:\(barcode ?? "")" : "name:\(log.name.localizedLowercase)"
            guard seenKeys.insert(key).inserted else { continue }

            products.append(makeProductFromLog(log))
            guard products.count < maxLocalSuggestionCount else { break }
        }

        return products
    }

    private func resetSearch() {
        localSearchTask?.cancel()
        searchTask?.cancel()
        searchText = ""
        localProducts = []
        remoteProducts = []
        isSearching = false
        isSearchFocused = false
    }
}

private struct ProductSearchResultsPanel: View {
    @Query(sort: \FoodIconRule.updatedAt, order: .reverse) private var foodIconRules: [FoodIconRule]
    @Environment(\.appTheme) private var theme: AppTheme
    let title: LocalizedStringResource
    let emptyMessage: LocalizedStringResource
    let localProducts: [ScannedFoodProduct]
    let remoteProducts: [ScannedFoodProduct]
    let isSearching: Bool
    let onClose: () -> Void
    let onSelect: (ScannedFoodProduct) -> Void

    private var hasResults: Bool {
        !localProducts.isEmpty || !remoteProducts.isEmpty
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(title)
                    .font(.headline)

                Spacer()

                Button(action: onClose) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Suche schließen")
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)

            Divider()

            if hasResults {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(localProducts) { product in
                            ProductSuggestionRow(product: product, iconRules: foodIconRules, theme: theme, onSelect: onSelect)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 10)
                            Divider()
                                .padding(.leading, 14)
                        }

                        ForEach(remoteProducts) { product in
                            ProductSuggestionRow(product: product, iconRules: foodIconRules, theme: theme, onSelect: onSelect)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 10)
                            Divider()
                                .padding(.leading, 14)
                        }
                    }
                }
                .frame(maxHeight: 340)
            } else {
                HStack(spacing: 10) {
                    if isSearching {
                        ProgressView()
                            .controlSize(.small)
                        Text("Suche Produkte...")
                    } else {
                        Image(systemName: "magnifyingglass")
                        Text(emptyMessage)
                    }
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, minHeight: 78)
                .padding(.horizontal, 16)
            }
        }
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(.separator.opacity(0.35), lineWidth: 1)
        }
        .shadow(color: .black.opacity(0.16), radius: 18, y: 8)
    }
}

private struct ProductSuggestionRow: View {
    let product: ScannedFoodProduct
    let iconRules: [FoodIconRule]
    let theme: AppTheme
    let onSelect: (ScannedFoodProduct) -> Void

    var body: some View {
        Button {
            onSelect(product)
        } label: {
            HStack(spacing: 10) {
                FoodIconView(icon: FoodIconResolver.icon(for: product.name, barcode: product.barcode, explicitIcon: product.icon, rules: iconRules))

                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        Text(product.name)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)

                        Spacer()

                        Text("\(product.calories) kcal")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(theme.primaryAccent)
                    }

                    HStack {
                        if let brand = product.brand, !brand.isEmpty {
                            Text(brand)
                                .lineLimit(1)
                        }

                        Text(product.servingDescription)

                        Text("•")

                        Text(product.source.rawValue)

                        Spacer()

                        HStack(spacing: 4) {
                            MacroValueChip(kind: .protein, value: product.proteinGrams)
                            MacroValueChip(kind: .fat, value: product.fatGrams)
                            MacroValueChip(kind: .carbohydrates, value: product.carbohydrateGrams)
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                }
            }
        }
    }

}

private struct FoodSearchBar: View {
    @Environment(\.appTheme) private var theme: AppTheme
    @Binding var searchText: String
    @Binding var isSearchFocused: Bool
    let isSearching: Bool
    let onScan: () -> Void
    
    var body: some View {
        HStack(spacing: InputBarStyle.barSpacing) {
            HStack(spacing: InputBarStyle.fieldContentSpacing) {
                Image(systemName: "magnifyingglass")
                    .font(.body.weight(.medium))
                    .foregroundStyle(.secondary)
                
                SelectAllSearchField(
                    placeholder: "Lebensmittel suchen",
                    text: $searchText,
                    isFocused: $isSearchFocused,
                    onSubmit: {
                        isSearchFocused = false
                    }
                )
                .frame(height: InputBarStyle.fieldHeight)
                
                if isSearching {
                    ProgressView()
                        .controlSize(.small)
                }
            }
            .inputFieldSurface()
            
            AccentCircleButton(
                systemImage: "barcode.viewfinder",
                accent: theme.primaryAccent
            ) {
                isSearchFocused = false
                onScan()
            }
        }
        .inputBarContainer()
    }
}

private struct MacroValueChip: View {
    @Environment(\.appTheme) private var theme: AppTheme
    let kind: MacroKind
    let value: Double?

    private var macroColor: Color {
        let theme = theme
        switch kind {
        case .protein: return theme.proteinColor
        case .fat: return theme.fatColor
        case .carbohydrates: return theme.carbColor
        }
    }

    var body: some View {
        Text("\(kind.shortTitle) \(MacroDisplay.grams(value))")
            .font(.caption2.weight(.semibold))
            .foregroundStyle(macroColor)
            .padding(.horizontal, 6)
            .frame(height: 20)
            .background(macroColor.opacity(0.10), in: RoundedRectangle(cornerRadius: 6))
    }
}

struct SelectAllSearchField: UIViewRepresentable {
    let placeholder: LocalizedStringResource
    @Binding var text: String
    @Binding var isFocused: Bool
    let onSubmit: () -> Void

    func makeUIView(context: Context) -> UITextField {
        let textField = UITextField()
        textField.placeholder = String(localized: placeholder)
        textField.autocapitalizationType = .none
        textField.autocorrectionType = .no
        textField.returnKeyType = .search
        textField.clearButtonMode = .whileEditing
        textField.font = InputBarStyle.textFieldFont
        textField.adjustsFontForContentSizeCategory = true
        textField.setContentHuggingPriority(.defaultLow, for: .horizontal)
        textField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        textField.delegate = context.coordinator
        textField.addTarget(context.coordinator, action: #selector(Coordinator.textDidChange(_:)), for: .editingChanged)
        return textField
    }

    func updateUIView(_ uiView: UITextField, context: Context) {
        context.coordinator.parent = self
        if uiView.text != text {
            uiView.text = text
        }

        if isFocused && !uiView.isFirstResponder {
            if uiView.window != nil {
                uiView.becomeFirstResponder()
            }
        } else if !isFocused && uiView.isFirstResponder {
            uiView.resignFirstResponder()
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    final class Coordinator: NSObject, UITextFieldDelegate {
        var parent: SelectAllSearchField

        init(parent: SelectAllSearchField) {
            self.parent = parent
        }

        func textFieldDidBeginEditing(_ textField: UITextField) {
            DispatchQueue.main.async {
                self.parent.isFocused = true
                textField.selectAll(nil)
            }
        }

        func textFieldDidEndEditing(_ textField: UITextField) {
            DispatchQueue.main.async {
                self.parent.isFocused = false
            }
        }

        func textFieldShouldReturn(_ textField: UITextField) -> Bool {
            parent.onSubmit()
            return true
        }

        @objc func textDidChange(_ textField: UITextField) {
            parent.text = textField.text ?? ""
        }
    }
}

private struct MacroInputRow: View {
    @Environment(\.appTheme) private var theme: AppTheme
    let kind: MacroKind
    @Binding var value: Double?

    private var macroColor: Color {
        let theme = theme
        switch kind {
        case .protein: return theme.proteinColor
        case .fat: return theme.fatColor
        case .carbohydrates: return theme.carbColor
        }
    }

    var body: some View {
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 2)
                .fill(macroColor)
                .frame(width: 4, height: 30)

            Text(kind.title)
                .foregroundStyle(.primary)

            Spacer()

            HStack(spacing: 4) {
                TextField("0,0", value: $value, format: .number.precision(.fractionLength(0...1)))
                    .keyboardType(.decimalPad)
                    .multilineTextAlignment(.trailing)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(macroColor)
                    .frame(width: 72)

                Text("g")
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }
}

private struct LogBatchActionView: View {
    @Environment(\.dismiss) private var dismiss

    let logs: [FoodLog]
    let onCopy: (Date) -> Void
    let onMove: (Date) -> Void
    let onDelete: () -> Void
    let onCreateRecipe: (String, String) -> Void

    @State private var targetDate = Date()
    @State private var recipeName = ""
    @State private var recipeUnit = "Portion"

    private var totalCalories: Int {
        logs.reduce(0) { $0 + $1.calories }
    }

    private var trimmedRecipeName: String {
        recipeName.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var trimmedRecipeUnit: String {
        recipeUnit.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var canCreateRecipe: Bool {
        !logs.isEmpty && !trimmedRecipeName.isEmpty && !trimmedRecipeUnit.isEmpty
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Auswahl") {
                    LabeledContent("Einträge", value: "\(logs.count)")
                    LabeledContent("Kalorien", value: "\(totalCalories) kcal")
                }

                Section("Zeitpunkt") {
                    DatePicker(
                        "Datum & Uhrzeit",
                        selection: $targetDate,
                        displayedComponents: [.date, .hourAndMinute]
                    )

                    Button {
                        onCopy(targetDate)
                    } label: {
                        Label("Zu Zeitpunkt kopieren", systemImage: "doc.on.doc")
                    }
                    .disabled(logs.isEmpty)

                    Button {
                        onMove(targetDate)
                    } label: {
                        Label("Zu Zeitpunkt verschieben", systemImage: "arrow.right")
                    }
                    .disabled(logs.isEmpty)
                }

                Section("Rezept") {
                    TextField("Name", text: $recipeName)
                    TextField("Einheit", text: $recipeUnit)

                    Button {
                        onCreateRecipe(trimmedRecipeName, trimmedRecipeUnit)
                    } label: {
                        Label("Aus Auswahl Rezept erstellen", systemImage: "book.closed")
                    }
                    .disabled(!canCreateRecipe)
                }

                Section {
                    Button(role: .destructive) {
                        onDelete()
                    } label: {
                        Label("Ausgewählte Einträge löschen", systemImage: "trash")
                    }
                    .disabled(logs.isEmpty)
                }
            }
            .navigationTitle("Einträge")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Schließen") { dismiss() }
                }
            }
        }
    }
}

struct RecipeIngredientInput: Identifiable {
    let id: UUID
    let name: String
    var baseQuantity: Double
    var quantity: Double?
    var unit: String
    var calories: Int
    var proteinGrams: Double?
    var fatGrams: Double?
    var carbohydrateGrams: Double?

    nonisolated init(ingredient: FoodRecipeIngredient) {
        id = ingredient.id
        name = ingredient.name
        baseQuantity = ingredient.quantity
        quantity = ingredient.quantity
        unit = ingredient.unit
        calories = ingredient.calories
        proteinGrams = ingredient.proteinGrams
        fatGrams = ingredient.fatGrams
        carbohydrateGrams = ingredient.carbohydrateGrams
    }

    nonisolated static func rows(from ingredients: [FoodRecipeIngredient]) -> [RecipeIngredientInput] {
        ingredients.map { RecipeIngredientInput(ingredient: $0) }
    }

    var scaleFactor: Double {
        guard baseQuantity > 0 else { return 0 }
        return max(quantity ?? 0, 0) / baseQuantity
    }

    var scaledCalories: Double {
        Double(calories) * scaleFactor
    }

    var scaledProteinGrams: Double? {
        proteinGrams.map { $0 * scaleFactor }
    }

    var scaledFatGrams: Double? {
        fatGrams.map { $0 * scaleFactor }
    }

    var scaledCarbohydrateGrams: Double? {
        carbohydrateGrams.map { $0 * scaleFactor }
    }
}

private struct RecipeIngredientInputRow: View {
    @Binding var ingredient: RecipeIngredientInput
    let onChange: () -> Void

    @Query(sort: \FoodIconRule.updatedAt, order: .reverse) private var foodIconRules: [FoodIconRule]

    var body: some View {
        HStack(spacing: 12) {
            FoodIconView(icon: FoodIconResolver.icon(for: ingredient.name, rules: foodIconRules))

            VStack(alignment: .leading, spacing: 3) {
                Text(ingredient.name)
                    .font(.subheadline.weight(.medium))
                Text("\(ingredient.scaledCalories.roundedIntForInput) kcal")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            HStack(spacing: 4) {
                SelectAllDecimalField(
                    placeholder: "0",
                    value: $ingredient.quantity,
                    onValueChange: onChange
                )
                .frame(width: 72, height: 34)

                Text(ingredient.unit)
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 42, alignment: .leading)
            }
        }
        .padding(.vertical, 2)
    }
}

struct SelectAllDecimalField: UIViewRepresentable {
    let placeholder: LocalizedStringResource
    @Binding var value: Double?
    let isFocused: Binding<Bool>?
    var textAlignment: NSTextAlignment = .right
    let onValueChange: () -> Void

    init(
        placeholder: LocalizedStringResource,
        value: Binding<Double?>,
        isFocused: Binding<Bool>? = nil,
        textAlignment: NSTextAlignment = .right,
        onValueChange: @escaping () -> Void
    ) {
        self.placeholder = placeholder
        _value = value
        self.isFocused = isFocused
        self.textAlignment = textAlignment
        self.onValueChange = onValueChange
    }

    func makeUIView(context: Context) -> UITextField {
        let textField = UITextField()
        textField.placeholder = String(localized: placeholder)
        textField.keyboardType = .decimalPad
        textField.textAlignment = textAlignment
        textField.font = InputBarStyle.textFieldFont
        textField.adjustsFontForContentSizeCategory = true
        textField.inputAccessoryView = context.coordinator.makeAccessoryToolbar()
        textField.delegate = context.coordinator
        textField.addTarget(context.coordinator, action: #selector(Coordinator.textDidChange(_:)), for: .editingChanged)
        return textField
    }

    func updateUIView(_ uiView: UITextField, context: Context) {
        uiView.textAlignment = textAlignment
        let formattedValue = value.map { $0.formattedForServingInput } ?? ""
        if uiView.text != formattedValue, !uiView.isFirstResponder {
            uiView.text = formattedValue
        }

        guard let isFocused else { return }

        if isFocused.wrappedValue, !uiView.isFirstResponder {
            DispatchQueue.main.async {
                uiView.becomeFirstResponder()
            }
        } else if !isFocused.wrappedValue, uiView.isFirstResponder {
            uiView.resignFirstResponder()
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(value: $value, isFocused: isFocused, onValueChange: onValueChange)
    }

    final class Coordinator: NSObject, UITextFieldDelegate {
        @Binding private var value: Double?
        private let isFocused: Binding<Bool>?
        private let onValueChange: () -> Void

        init(value: Binding<Double?>, isFocused: Binding<Bool>?, onValueChange: @escaping () -> Void) {
            _value = value
            self.isFocused = isFocused
            self.onValueChange = onValueChange
        }

        func textFieldDidBeginEditing(_ textField: UITextField) {
            isFocused?.wrappedValue = true
            DispatchQueue.main.async {
                textField.selectAll(nil)
            }
        }

        func textFieldDidEndEditing(_ textField: UITextField) {
            isFocused?.wrappedValue = false
        }

        func makeAccessoryToolbar() -> UIToolbar {
            let toolbar = UIToolbar()
            toolbar.sizeToFit()
            toolbar.items = [
                UIBarButtonItem(systemItem: .flexibleSpace),
                UIBarButtonItem(title: String(localized: "Fertig"), style: .plain, target: self, action: #selector(doneTapped))
            ]
            return toolbar
        }

        @objc private func doneTapped() {
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        }

        @objc func textDidChange(_ textField: UITextField) {
            let normalizedText = (textField.text ?? "").replacingOccurrences(of: ",", with: ".")
            value = Double(normalizedText)
            onValueChange()
        }
    }
}

private struct FoodLogRow: View {
    @Environment(\.dateDisplayFormat) private var dateDisplayFormat
    let log: FoodLog
    let iconRules: [FoodIconRule]

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            FoodIconView(icon: FoodIconResolver.icon(for: log.name, barcode: log.barcode, explicitIcon: log.icon, rules: iconRules))

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(log.name)
                        .font(.headline)
                        .lineLimit(1)

                    Spacer()

                    Text("\(log.calories) kcal")
                        .font(.body.weight(.semibold))
                }

                HStack(spacing: 6) {
                    Text(log.date.formatted(DateDisplay.styled(.dateTime.hour().minute(), format: dateDisplayFormat)))

                    if let servingDescription = log.servingDescription, !servingDescription.isEmpty {
                        Text("•")
                        Text(servingDescription)
                            .lineLimit(1)
                    }

                    Spacer()

                    HStack(spacing: 4) {
                        MacroValueChip(kind: .protein, value: log.proteinGrams)
                        MacroValueChip(kind: .fat, value: log.fatGrams)
                        MacroValueChip(kind: .carbohydrates, value: log.carbohydrateGrams)
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }

}

struct FoodIconView: View {
    let icon: String

    var body: some View {
        Text(icon)
            .font(.title3)
            .frame(width: 34, height: 34)
            .background(.thinMaterial, in: Circle())
            .accessibilityHidden(true)
    }
}

enum FoodIconResolver {
    static let fallbackIcon = "🍽️"

    static func icon(for name: String, barcode: String? = nil, explicitIcon: String? = nil, rules storedRules: [FoodIconRule] = []) -> String {
        if let explicitIcon, !explicitIcon.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return explicitIcon
        }

        let key = FoodIconRule.key(barcode: barcode, name: name)
        if let storedIcon = storedRules.first(where: { $0.key == key })?.icon,
           !storedIcon.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return storedIcon
        }

        return fallbackIcon
    }
}

private enum FoodIconClassifier {
    static func classify(productName: String, brand: String?) async -> String? {
        #if canImport(FoundationModels)
        if #available(iOS 18.0, *) {
            return await classifyWithFoundationModels(productName: productName, brand: brand)
        }
        #endif

        return nil
    }

    #if canImport(FoundationModels)
    @available(iOS 18.0, *)
    private static func classifyWithFoundationModels(productName: String, brand: String?) async -> String? {
        let model = SystemLanguageModel.default
        guard model.isAvailable else { return nil }

        let instructions = """
        Du waehlst fuer ein Lebensmittel genau ein passendes Emoji aus.
        Antworte ausschliesslich mit einem einzelnen Emoji, ohne Text, ohne Erklaerung.
        Wenn es kein exaktes Produkt-Emoji gibt, waehle ein thematisch verwandtes Emoji.
        """
        let prompt = """
        Lebensmittel: \(productName)
        Marke: \(brand?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false ? brand! : "-")
        """

        do {
            let session = LanguageModelSession(instructions: instructions)
            let response = try await session.respond(to: prompt)
            return sanitizedEmoji(response.content)
        } catch {
            return nil
        }
    }
    #endif

    private static func sanitizedEmoji(_ value: String) -> String? {
        let trimmedValue = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let firstCharacter = trimmedValue.first else { return nil }
        let emoji = String(firstCharacter)
        guard emoji != FoodIconResolver.fallbackIcon,
              emoji.rangeOfCharacter(from: .letters) == nil,
              emoji.rangeOfCharacter(from: .decimalDigits) == nil else {
            return nil
        }
        return emoji
    }
}

private extension FoodLog {
    func copy(at date: Date) -> FoodLog {
        FoodLog(
            name: name,
            calories: calories,
            date: date,
            barcode: barcode,
            servingDescription: servingDescription,
            proteinGrams: proteinGrams,
            fatGrams: fatGrams,
            carbohydrateGrams: carbohydrateGrams,
            icon: icon
        )
    }
}

private extension FoodRecipeIngredient {
    init(log: FoodLog) {
        let serving = LoggedServingDescription(log.servingDescription)
        self.init(
            name: log.name,
            quantity: serving.quantity,
            unit: serving.unit,
            calories: log.calories,
            proteinGrams: log.proteinGrams,
            fatGrams: log.fatGrams,
            carbohydrateGrams: log.carbohydrateGrams
        )
    }
}

private extension Array where Element == FoodLog {
    func sumOptional(_ keyPath: KeyPath<FoodLog, Double?>) -> Double? {
        let values = compactMap { $0[keyPath: keyPath] }
        guard !values.isEmpty else { return nil }
        return values.reduce(0, +).roundedForInput
    }
}

private extension Array where Element == RecipeIngredientInput {
    func sumOptional(_ keyPath: KeyPath<RecipeIngredientInput, Double?>) -> Double? {
        let values = compactMap { $0[keyPath: keyPath] }
        guard !values.isEmpty else { return nil }
        return values.reduce(0, +).roundedForInput
    }
}

private struct FoodMacroDetailView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \FoodIconRule.updatedAt, order: .reverse) private var foodIconRules: [FoodIconRule]
    @Query(sort: \FoodServingRule.updatedAt, order: .reverse) private var foodServingRules: [FoodServingRule]

    let product: ScannedFoodProduct
    let editingLog: FoodLog?
    let initialDate: Date
    let onOpenShoppingItem: (UUID) -> Void

    @State private var name: String
    @State private var calories: Int?
    @State private var servingQuantity: Double?
    @State private var selectedServingOptionID: String
    @State private var hasEditedServingQuantity = false
    @State private var logDate: Date
    @State private var proteinGrams: Double?
    @State private var fatGrams: Double?
    @State private var carbohydrateGrams: Double?
    @State private var icon: String
    @State private var recipeIngredientRows: [RecipeIngredientInput]
    @State private var addedToShoppingList = false
    @State private var addedShoppingItemID: UUID?
    @State private var isResolvingShoppingCategory = false
    @State private var shoppingCategoryToastMessage: String?
    @State private var shoppingCategoryToastID = UUID()
    @State private var lastResolvedName: String = ""
    @State private var newPortionTitle: String = ""
    @State private var newPortionGrams: Double? = nil
    @State private var isServingQuantityFocused = false

    init(
        product: ScannedFoodProduct,
        editingLog: FoodLog? = nil,
        initialDate: Date = Date(),
        onOpenShoppingItem: @escaping (UUID) -> Void = { _ in }
    ) {
        self.product = product
        self.editingLog = editingLog
        self.initialDate = initialDate
        self.onOpenShoppingItem = onOpenShoppingItem
        let firstServing = product.servingOptions.first ?? FoodServingOption(
            id: "portion",
            title: "Portion",
            defaultQuantity: 1,
            unit: "Portion",
            gramEquivalent: nil,
            nutritionPerUnit: nil
        )

        _name = State(initialValue: product.name)
        _calories = State(initialValue: product.calories > 0 ? product.calories : nil)
        _servingQuantity = State(initialValue: firstServing.defaultQuantity)
        _selectedServingOptionID = State(initialValue: firstServing.id)
        _logDate = State(initialValue: editingLog?.date ?? initialDate)
        _proteinGrams = State(initialValue: product.proteinGrams)
        _fatGrams = State(initialValue: product.fatGrams)
        _carbohydrateGrams = State(initialValue: product.carbohydrateGrams)
        _icon = State(initialValue: editingLog?.icon ?? product.icon ?? FoodIconResolver.fallbackIcon)
        _recipeIngredientRows = State(initialValue: RecipeIngredientInput.rows(from: product.recipeIngredients))
        _lastResolvedName = State(initialValue: product.name)
    }

    private var servingOptions: [FoodServingOption] {
        var options = product.servingOptions
        if options.isEmpty {
            options.append(FoodServingOption(
                id: "portion",
                title: "Portion",
                defaultQuantity: 1.0,
                unit: "Portion",
                gramEquivalent: nil,
                nutritionPerUnit: nil
            ))
        }

        let key = FoodIconRule.key(barcode: product.barcode, name: name)
        let customOptions = foodServingRules
            .filter { $0.key == key }
            .map { rule in
                FoodServingOption(
                    id: "custom-\(rule.id.uuidString)",
                    title: rule.title,
                    defaultQuantity: rule.defaultQuantity,
                    unit: rule.unit,
                    gramEquivalent: rule.gramEquivalent,
                    nutritionPerUnit: nil
                )
            }

        options.append(contentsOf: customOptions)

        options.append(FoodServingOption(
            id: "new_custom",
            title: String(localized: "+ Neue Portion..."),
            defaultQuantity: 1.0,
            unit: "Portion",
            gramEquivalent: nil,
            nutritionPerUnit: nil
        ))

        return options
    }

    private var selectedServingOption: FoodServingOption {
        servingOptions.first { $0.id == selectedServingOptionID } ?? servingOptions[0]
    }

    private var quantity: Double {
        servingQuantity ?? selectedServingOption.defaultQuantity
    }

    private var servingDescription: String {
        "\(quantity.formattedForServingInput) \(selectedServingOption.displayTitle)"
    }

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var canSave: Bool {
        !trimmedName.isEmpty && quantity > 0 && (calories ?? 0) > 0
    }

    private var isRecipeProduct: Bool {
        product.source == .recipe && !recipeIngredientRows.isEmpty && editingLog == nil
    }

    private var shouldAutofocusServingQuantity: Bool {
        editingLog == nil && product.source != .manual
    }

    private var canSaveNewPortion: Bool {
        !newPortionTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && (newPortionGrams ?? 0) > 0
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Produkt") {
                    HStack(spacing: 12) {
                        EmojiKeyboardButton(emoji: $icon)

                        TextField("Name", text: $name)
                            .submitLabel(.done)
                            .onSubmit {
                                let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
                                guard !trimmed.isEmpty, trimmed != lastResolvedName else { return }
                                Task {
                                    await resolveIcon(ignoreExplicit: true)
                                    lastResolvedName = trimmed
                                }
                            }
                    }

                    HStack(spacing: 12) {
                        SelectAllDecimalField(
                            placeholder: "Menge",
                            value: $servingQuantity,
                            isFocused: $isServingQuantityFocused,
                            onValueChange: {
                                hasEditedServingQuantity = true
                                updateNutritionFromServing()
                            }
                        )
                        .frame(width: 86, height: 34)

                        Picker("", selection: $selectedServingOptionID) {
                            ForEach(servingOptions) { option in
                                Text(option.displayTitle).tag(option.id)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .onChange(of: selectedServingOptionID) { _, _ in
                            withAnimation(.easeInOut(duration: 0.2)) {
                                if selectedServingOptionID == "new_custom" {
                                    newPortionTitle = ""
                                    newPortionGrams = nil
                                } else {
                                    if !hasEditedServingQuantity || servingQuantity == nil {
                                        servingQuantity = selectedServingOption.defaultQuantity
                                    }
                                    updateNutritionFromServing()
                                }
                            }
                        }

                        if selectedServingOptionID.hasPrefix("custom-") {
                            Button(role: .destructive) {
                                if let ruleToDelete = foodServingRules.first(where: { "custom-\($0.id.uuidString)" == selectedServingOptionID }) {
                                    deleteCustomServing(ruleToDelete)
                                }
                            } label: {
                                Image(systemName: "trash")
                                    .foregroundStyle(.red)
                            }
                            .buttonStyle(.borderless)
                        }
                    }

                    if selectedServingOptionID == "new_custom" {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Eigene Portion hinzufügen")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.secondary)

                            HStack(spacing: 12) {
                                TextField("Name (z.B. Stück)", text: $newPortionTitle)
                                    .textFieldStyle(.roundedBorder)

                                HStack(spacing: 4) {
                                    TextField("Gewicht", value: $newPortionGrams, format: .number)
                                        .keyboardType(.decimalPad)
                                        .textFieldStyle(.roundedBorder)
                                        .frame(width: 76)
                                    Text("g")
                                        .foregroundStyle(.secondary)
                                }

                                Button {
                                    saveNewCustomPortion()
                                } label: {
                                    Image(systemName: "checkmark.circle.fill")
                                        .font(.title2)
                                        .foregroundColor(canSaveNewPortion ? .green : .gray)
                                }
                                .disabled(!canSaveNewPortion)
                                .buttonStyle(.borderless)
                            }
                        }
                        .padding(.vertical, 4)
                        .transition(.move(edge: .top).combined(with: .opacity))
                    }

                    if let brand = product.brand, !brand.isEmpty {
                        LabeledContent("Marke", value: brand)
                    }

                    LabeledContent("Quelle", value: product.source.rawValue)

                    Button {
                        Task {
                            await addToShoppingList()
                        }
                    } label: {
                        Label(
                            addedToShoppingList ? "Auf Einkaufsliste" : "Auf Einkaufsliste setzen",
                            systemImage: addedToShoppingList ? "checkmark.circle.fill" : "cart.badge.plus"
                        )
                    }
                    .disabled(addedToShoppingList || isResolvingShoppingCategory)
                }

                Section("Zeitpunkt") {
                    DatePicker(
                        "Datum & Uhrzeit",
                        selection: $logDate,
                        displayedComponents: [.date, .hourAndMinute]
                    )
                }

                if isRecipeProduct {
                    Section("Zutaten") {
                        ForEach($recipeIngredientRows) { $ingredient in
                            RecipeIngredientInputRow(ingredient: $ingredient) {
                                updateNutritionFromRecipeIngredients()
                            }
                        }
                    }
                }

                Section("Makros") {
                    TextField("Kalorien", value: $calories, format: .number)
                        .keyboardType(.numberPad)

                    MacroInputRow(kind: .protein, value: $proteinGrams)
                    MacroInputRow(kind: .fat, value: $fatGrams)
                    MacroInputRow(kind: .carbohydrates, value: $carbohydrateGrams)
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(editingLog == nil ? "Makros" : "Eintrag bearbeiten")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Abbrechen") { dismiss() }
                }

                ToolbarItem(placement: .confirmationAction) {
                    Button(editingLog == nil ? "Tracken" : "Speichern") { save() }
                        .disabled(!canSave)
                }
            }
            .task {
                await resolveIcon(ignoreExplicit: false)
                lastResolvedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            .task(id: product.id) {
                guard shouldAutofocusServingQuantity else { return }
                try? await Task.sleep(for: .milliseconds(250))
                isServingQuantityFocused = true
            }
            .overlay(alignment: .bottom) {
                if let shoppingCategoryToastMessage {
                    ShoppingCategoryToast(message: shoppingCategoryToastMessage) {
                        openAddedShoppingItem()
                    }
                    .padding(.horizontal, 20)
                    .padding(.bottom, 16)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
        }
    }

    private func saveNewCustomPortion() {
        guard let newPortionGrams, !newPortionTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let title = newPortionTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let key = FoodIconRule.key(barcode: product.barcode, name: trimmedName)
        let newRule = FoodServingRule(key: key, title: title, defaultQuantity: 1.0, unit: title, gramEquivalent: newPortionGrams)
        modelContext.insert(newRule)
        try? modelContext.save()

        withAnimation(.easeInOut(duration: 0.2)) {
            selectedServingOptionID = "custom-\(newRule.id.uuidString)"
            servingQuantity = 1.0
            updateNutritionFromServing()
        }
    }

    private func deleteCustomServing(_ rule: FoodServingRule) {
        let customID = "custom-\(rule.id.uuidString)"
        if selectedServingOptionID == customID {
            selectedServingOptionID = servingOptions.first?.id ?? "portion"
        }
        modelContext.delete(rule)
        try? modelContext.save()

        // Trigger nutrition update
        DispatchQueue.main.async {
            updateNutritionFromServing()
        }
    }

    private func updateNutritionFromServing() {
        if isRecipeProduct {
            updateNutritionFromRecipeIngredients()
            return
        }

        guard quantity > 0 else { return }
        let nutrition = selectedServingOption.nutrition(
            for: quantity,
            nutritionPer100g: product.nutritionPer100g
        )

        if let calculatedCalories = nutrition.calories?.roundedIntForInput {
            calories = calculatedCalories
        }

        if let protein = nutrition.proteinGrams?.roundedForInput {
            proteinGrams = protein
        }

        if let fat = nutrition.fatGrams?.roundedForInput {
            fatGrams = fat
        }

        if let carbohydrates = nutrition.carbohydrateGrams?.roundedForInput {
            carbohydrateGrams = carbohydrates
        }
    }

    private func updateNutritionFromRecipeIngredients() {
        guard isRecipeProduct else { return }

        let scaledCalories = recipeIngredientRows.reduce(0) { $0 + $1.scaledCalories }
        calories = scaledCalories.roundedIntForInput
        proteinGrams = recipeIngredientRows.sumOptional(\.scaledProteinGrams)
        fatGrams = recipeIngredientRows.sumOptional(\.scaledFatGrams)
        carbohydrateGrams = recipeIngredientRows.sumOptional(\.scaledCarbohydrateGrams)
    }

    @MainActor
    private func resolveIcon(ignoreExplicit: Bool = false) async {
        let resolvedIcon = FoodIconResolver.icon(
            for: name,
            barcode: product.barcode,
            explicitIcon: ignoreExplicit ? nil : (editingLog?.icon ?? product.icon),
            rules: foodIconRules
        )
        if resolvedIcon != FoodIconResolver.fallbackIcon {
            icon = resolvedIcon
            return
        }

        guard let modelIcon = await FoodIconClassifier.classify(productName: name, brand: product.brand) else { return }
        icon = modelIcon
    }

    private func save() {
        guard let calories, calories > 0 else { return }

        if let editingLog {
            editingLog.name = trimmedName
            editingLog.calories = calories
            editingLog.date = logDate
            editingLog.barcode = product.barcode
            editingLog.servingDescription = servingDescription
            editingLog.proteinGrams = proteinGrams
            editingLog.fatGrams = fatGrams
            editingLog.carbohydrateGrams = carbohydrateGrams
            editingLog.icon = icon
        } else {
            let newLog = FoodLog(
                name: trimmedName,
                calories: calories,
                date: logDate,
                barcode: product.barcode,
                servingDescription: servingDescription,
                proteinGrams: proteinGrams,
                fatGrams: fatGrams,
                carbohydrateGrams: carbohydrateGrams,
                icon: icon
            )

            modelContext.insert(newLog)
			UIImpactFeedbackGenerator(style: .heavy).impactOccurred(intensity: 1.0)
        }

        rememberFoodIcon()
        dismiss()
    }

    private func rememberFoodIcon() {
        let trimmedIcon = icon.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedIcon.isEmpty else { return }

        let key = FoodIconRule.key(barcode: product.barcode, name: trimmedName)
        if let existingRule = foodIconRules.first(where: { $0.key == key }) {
            existingRule.icon = trimmedIcon
            existingRule.productName = trimmedName
            existingRule.barcode = product.barcode
            existingRule.updatedAt = Date()
        } else {
            modelContext.insert(
                FoodIconRule(
                    key: key,
                    icon: trimmedIcon,
                    productName: trimmedName,
                    barcode: product.barcode
                )
            )
        }
    }

    @MainActor
    private func addToShoppingList() async {
        guard !addedToShoppingList, !isResolvingShoppingCategory else { return }
        isResolvingShoppingCategory = true
        defer { isResolvingShoppingCategory = false }

        // Adding an item here has no notion of a "currently open" list (this view
        // isn't inside ShoppingListView), so -- same convention as the Siri
        // Shortcut -- it targets the app's default (oldest) list. Without this,
        // items created here had no `list`/`layout` at all and simply vanished:
        // every list's item feed is filtered by `list.id`, so a list-less item
        // never showed up anywhere.
        let targetList = ShoppingDefaultsResolver.resolveDefaultList(in: modelContext)
        guard let layout = targetList.layout else { return }

        var categories = ((try? modelContext.fetch(
            FetchDescriptor<ShoppingCategory>(sortBy: [SortDescriptor(\.sortOrder)])
        )) ?? []).filter { $0.layout?.id == layout.id }

        if categories.isEmpty {
            for (index, name) in ShoppingCategoryDefaults.names.enumerated() {
                let category = ShoppingCategory(name: name, sortOrder: index, layout: layout)
                modelContext.insert(category)
                categories.append(category)
            }
        } else if !categories.contains(where: { $0.name == ShoppingCategoryDefaults.fallbackName }) {
            let nextSortOrder = (categories.map(\.sortOrder).max() ?? 0) + 1
            let fallback = ShoppingCategory(
                name: ShoppingCategoryDefaults.fallbackName,
                sortOrder: nextSortOrder,
                layout: layout
            )
            modelContext.insert(fallback)
            categories.append(fallback)
        }

        let categoryNames = shoppingCategoryNames(from: categories)

        let existingItems = ((try? modelContext.fetch(
            FetchDescriptor<ShoppingListItem>(sortBy: [SortDescriptor(\.createdAt, order: .reverse)])
        )) ?? []).filter { $0.list?.id == targetList.id }

        let categoryRules = ((try? modelContext.fetch(
            FetchDescriptor<ShoppingCategoryRule>(sortBy: [SortDescriptor(\.updatedAt, order: .reverse)])
        )) ?? []).filter { $0.layout?.id == layout.id }

        let shoppingName = trimmedName.isEmpty ? product.name : trimmedName
        let unit = shoppingUnitName(from: selectedServingOption)
        let categoryResolution = await shoppingCategoryResolution(
            for: shoppingName,
            categoryNames: categoryNames,
            existingItems: existingItems,
            categoryRules: categoryRules
        )

        let newItem = ShoppingListItem(
            name: shoppingName,
            quantity: 1,
            unit: unit,
            categoryName: categoryResolution.categoryName,
            list: targetList
        )
        modelContext.insert(newItem)
        ShoppingPurchaseHistory.record(name: shoppingName, listID: targetList.id, in: modelContext)
		UIImpactFeedbackGenerator(style: .heavy).impactOccurred(intensity: 1.0)
        if categoryResolution.shouldRemember {
            rememberShoppingCategory(
                categoryResolution.categoryName,
                for: shoppingName,
                layout: layout,
                categoryRules: categoryRules
            )
        }
        try? modelContext.save()
        addedToShoppingList = true
        addedShoppingItemID = newItem.id
        showShoppingCategoryToast(for: categoryResolution.categoryName)
    }

    private func openAddedShoppingItem() {
        guard let addedShoppingItemID else { return }
        onOpenShoppingItem(addedShoppingItemID)
        dismiss()
    }

    private func showShoppingCategoryToast(for categoryName: String) {
        let toastID = UUID()
        shoppingCategoryToastID = toastID
        withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
            shoppingCategoryToastMessage = String(localized: "Zu \(categoryName) hinzugefügt")
        }

        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.8))
            guard shoppingCategoryToastID == toastID else { return }
            withAnimation(.easeOut(duration: 0.2)) {
                shoppingCategoryToastMessage = nil
            }
        }
    }

    private func shoppingUnitName(from option: FoodServingOption) -> String {
        let unit = option.unit.trimmingCharacters(in: .whitespacesAndNewlines)
        if unit.isEmpty || unit.localizedCaseInsensitiveContains("portion") {
            return ShoppingUnit.defaultUnit
        }
        return unit
    }

    private func shoppingCategoryResolution(
        for itemName: String,
        categoryNames: [String],
        existingItems: [ShoppingListItem],
        categoryRules: [ShoppingCategoryRule]
    ) async -> ShoppingCategoryResolution {
        let normalizedName = ShoppingCategoryDefaults.normalized(itemName)
        if let learnedCategory = categoryRules.first(where: { $0.normalizedItemName == normalizedName })?.categoryName,
           categoryNames.contains(learnedCategory) {
            return ShoppingCategoryResolution(categoryName: learnedCategory, shouldRemember: false)
        }

        return await ShoppingCategoryResolver.resolve(
            itemName: itemName,
            categoryNames: categoryNames,
            existingItems: existingItems,
            categoryRules: categoryRules
        )
    }

    private func rememberShoppingCategory(
        _ categoryName: String,
        for itemName: String,
        layout: ShoppingLayout,
        categoryRules: [ShoppingCategoryRule]
    ) {
        let normalizedName = ShoppingCategoryDefaults.normalized(itemName)
        guard !normalizedName.isEmpty else { return }

        if let existingRule = categoryRules.first(where: { $0.normalizedItemName == normalizedName }) {
            existingRule.categoryName = categoryName
            existingRule.displayName = itemName.trimmingCharacters(in: .whitespacesAndNewlines)
            existingRule.updatedAt = Date()
        } else {
            modelContext.insert(
                ShoppingCategoryRule(
                    normalizedItemName: normalizedName,
                    displayName: itemName.trimmingCharacters(in: .whitespacesAndNewlines),
                    categoryName: categoryName,
                    layout: layout
                )
            )
        }
    }

    private func shoppingCategoryNames(from categories: [ShoppingCategory]) -> [String] {
        if categories.isEmpty {
            return ShoppingCategoryDefaults.names
        }
        let names = categories
            .sorted { $0.sortOrder < $1.sortOrder }
            .map(\.name)
        if names.contains(ShoppingCategoryDefaults.fallbackName) {
            return names
        }
        return names + [ShoppingCategoryDefaults.fallbackName]
    }
}

private func dismissKeyboard() {
    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
}

extension Double {
    var roundedForInput: Double {
        (self * 10).rounded() / 10
    }

    var roundedIntForInput: Int {
        Int(rounded())
    }

    var formattedForServingInput: String {
        if rounded() == self {
            return String(format: "%.0f", self)
        }

        return String(format: "%.1f", self)
    }
}

// AddFoodServingRuleView removed to implement polished inline flow.
