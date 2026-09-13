import PhotosUI
import SwiftData
import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct SettingsView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(SettingsView.latestWeightDescriptor) private var latestWeightLogs: [WeightLog]
    @Query(sort: \TransactionCategory.sortOrder) private var transactionCategories: [TransactionCategory]
    @Query(sort: \RecurringTransaction.createdAt, order: .reverse) private var recurringTransactions: [RecurringTransaction]
    @Query(filter: #Predicate<UserSettings> { $0.id == "singleton" }) private var settings: [UserSettings]

    @State private var currentWeightInput: Double?
    @State private var alertMessage: String?
    @State private var isImportingHealth = false
    @State private var isImportingNutrition = false
    @State private var isImportingFinance = false
    @State private var showingNutritionFileImporter = false
    @State private var showingFinanceFileImporter = false
    @State private var showingAddTransactionCategory = false
    @State private var editingTransactionCategory: TransactionCategory?
    @State private var selectedFinanceDeletionPeriod: FinanceDeletionPeriod = .last30Days
    @State private var showingDeleteFinanceTransactionsConfirmation = false
    @State private var selectedNutritionImportSource: NutritionImportSource = .macroFactor
    @State private var selectedFinanceImportSource: FinanceImportSource = .yuTrack
    @State private var financeDeletionCount = 0
    @State private var pendingProfileCrop: ProfilePhotoCropRequest?
    @State private var selectedPage: SettingsPage? = .profile
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    // Die aktuelle Wiegung darf aelter sein als das Auswertungsfenster, deshalb eine eigene
    // Abfrage -- eine einzelne Zeile, nicht der Bestand.
    private static var latestWeightDescriptor: FetchDescriptor<WeightLog> {
        var descriptor = FetchDescriptor<WeightLog>(sortBy: [SortDescriptor(\.date, order: .reverse)])
        descriptor.fetchLimit = 1
        return descriptor
    }

    private let healthProfileService = HealthProfileService()
    private let targetCalculator = NutritionTargetCalculator()


    @Environment(FinanceLockController.self) private var financeLock
    @Environment(EntitlementController.self) private var entitlement
    @Environment(AccountController.self) private var appleSignIn
    @Environment(\.measurementSystem) private var measurementSystem

    private var userSettings: UserSettings? {
        settings.first
    }

    private var selectedActivityLevel: Binding<ActivityLevel> {
        Binding(
            get: { ActivityLevel.closest(to: userSettings?.activityFactor ?? ActivityLevel.light.factor) },
            set: { userSettings?.activityFactor = $0.factor }
        )
    }

    private var selectedSex: Binding<ProfileSex> {
        Binding(
            get: { ProfileSex(rawValue: userSettings?.profileSex ?? "") ?? .other },
            set: { userSettings?.profileSex = $0.rawValue }
        )
    }

    private var profile: NutritionGoalProfile {
        NutritionGoalProfile(
            targetWeightKilograms: userSettings?.targetWeightKilograms ?? 0,
            heightCentimeters: userSettings?.heightCentimeters ?? 0,
            ageYears: userSettings?.ageYears ?? 0,
            sex: ProfileSex(rawValue: userSettings?.profileSex ?? "") ?? .other,
            activityFactor: userSettings?.activityFactor ?? ActivityLevel.light.factor,
            weeklyChangePercent: userSettings?.weeklyWeightChangePercent ?? 0
        )
    }

    private var latestWeight: WeightLog? {
        latestWeightLogs.first
    }

    private var financeDeletionDescriptor: FetchDescriptor<Transaction> {
        guard let interval = selectedFinanceDeletionPeriod.dateInterval else {
            return FetchDescriptor<Transaction>()
        }
        let start = interval.start
        let end = interval.end
        return FetchDescriptor<Transaction>(predicate: #Predicate { $0.date >= start && $0.date < end })
    }

    // Gezaehlt statt geladen: fuer die Beschriftung braucht es die Buchungen nicht, und "alle"
    // heisst hier wirklich alle.
    private func refreshFinanceDeletionCount() {
        financeDeletionCount = (try? modelContext.fetchCount(financeDeletionDescriptor)) ?? 0
    }

    var body: some View {
        let _ = MainThreadHangWatch.note("SettingsView.body")
        Group {
            if horizontalSizeClass == .regular {
                // Dieselbe Machart wie im Einkauf: feste Zweispaltigkeit, kein Umschalter, und
                // statt des mittig sitzenden Leistentitels eine eigene Ueberschrift links oben --
                // sonst steht ueber der Leiste ein Streifen, den niemand gefuellt hat.
                NavigationSplitView(columnVisibility: .constant(.doubleColumn)) {
                    sidebar
                        .navigationSplitViewColumnWidth(min: 260, ideal: 300, max: 380)
                        .toolbar(removing: .sidebarToggle)
                        .toolbar(.hidden, for: .navigationBar)
                        .safeAreaInset(edge: .top) { sidebarHeader }
                        .ignoresSafeArea(.container, edges: .top)
                } detail: {
                    NavigationStack {
                        detailPage
                    }
                }
            } else {
                NavigationStack {
                    settingsList
                }
            }
        }
        // Ohne eigene Flaeche schimmert das weisse Fenster oben durch, wo die Uhrzeit steht --
        // dieselbe Stelle wie im Einkauf.
        .background(Color(uiColor: .systemGroupedBackground).ignoresSafeArea())
        // Die Blaetter haengen ueber beiden Aufteilungen: im Stapel steht das Ziel im selben
        // Bildschirm, in der Seitenleiste in der zweiten Spalte -- ein Dateiwaehler, der nur an
        // einer der beiden haengt, geht in der anderen nie auf.
        .fileImporter(
            isPresented: $showingNutritionFileImporter,
            allowedContentTypes: [.macroFactorWorkbook],
            allowsMultipleSelection: false,
            onCompletion: handleNutritionImportSelection
        )
        .fileImporter(
            isPresented: $showingFinanceFileImporter,
            allowedContentTypes: UTType.financeImportFile,
            allowsMultipleSelection: false,
            onCompletion: handleFinanceImportSelection
        )
        .sheet(isPresented: $showingAddTransactionCategory) {
            AddTransactionCategoryView()
        }
        .sheet(item: $editingTransactionCategory) { category in
            AddTransactionCategoryView(category: category)
        }
        .alert("Profil", isPresented: alertBinding) {
            Button("OK", role: .cancel) { }
        } message: {
            Text(alertMessage ?? "")
        }
        .onAppear {
            currentWeightInput = latestWeight?.weightKilograms
            if settings.isEmpty {
                modelContext.insert(UserSettings())
            }
        }
        // Kein Blatt, sondern eine Schicht darueber. Als `fullScreenCover` verschwand das
        // Zuschneiden gelegentlich sofort wieder: der Bildwaehler schloss sich noch, und UIKit
        // laesst waehrenddessen keine zweite Praesentation zu -- ob es klappte, hing daran, wie
        // schnell das Foto geladen war. Eine Ueberlagerung ist keine Praesentation und kann
        // deshalb nicht verworfen werden.
        .overlay {
            if let request = pendingProfileCrop, let userSettings {
                ShoppingParticipantPhotoCropView(
                    image: request.image,
                    onDone: { data in
                        userSettings.shareAvatarPhotoData = data
                        userSettings.shareAvatarSourcePhotoData = request.sourceData
                        pendingProfileCrop = nil
                    },
                    onCancel: { pendingProfileCrop = nil }
                )
                .ignoresSafeArea()
                .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: pendingProfileCrop?.id)
        // Die Tab-Leiste gehoert nicht zur Ueberlagerung und stuende sonst darunter -- man koennte
        // mitten im Zuschneiden den Bereich wechseln.
        .toolbar(pendingProfileCrop == nil ? .visible : .hidden, for: .tabBar)
    }


    @ViewBuilder
    private var settingsList: some View {
        if userSettings != nil {
            Form {
                Section {
                    NavigationLink {
                        profileDestination
                    } label: {
                        profileLabel
                    }
                }

                Section {
                    ForEach(SettingsPage.pushablePages) { page in
                        NavigationLink {
                            destination(for: page)
                        } label: {
                            Label(page.title, systemImage: page.systemImage)
                        }
                    }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Einstellungen")
        } else {
            ProgressView()
        }
    }

    // Auf dem iPad steht der Bereich links und sein Inhalt daneben. Eine Liste ueber die volle
    // Breite, die ihren Inhalt hinter einem Wechsel des ganzen Bildschirms versteckt, verschenkt
    // genau den Platz, der dort da ist.
    @ViewBuilder
    private var sidebar: some View {
        if userSettings != nil {
            List(selection: $selectedPage) {
                Section {
                    profileLabel
                        .tag(SettingsPage.profile)
                }

                Section {
                    ForEach(SettingsPage.pushablePages) { page in
                        Label(page.title, systemImage: page.systemImage)
                            .tag(page)
                    }
                }
            }
        } else {
            ProgressView()
        }
    }

    private var sidebarHeader: some View {
        Text("Einstellungen")
            .font(.title2.weight(.bold))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 20)
            .padding(.top, 12)
            .padding(.bottom, 8)
    }

    @ViewBuilder
    private var profileLabel: some View {
        if let userSettings {
            ProfileSummaryRow(controller: appleSignIn, settings: userSettings)
        }
    }

    @ViewBuilder
    private var detailPage: some View {
        if let selectedPage {
            destination(for: selectedPage)
        } else {
            ContentUnavailableView(
                "Einstellungen",
                systemImage: "gearshape",
                description: Text("Wähle links einen Bereich.")
            )
        }
    }

    @ViewBuilder
    private func destination(for page: SettingsPage) -> some View {
        switch page {
        case .profile: profileDestination
        case .app: appDestination
        case .notifications: notificationsDestination
        case .nutrition: nutritionDestination
        case .shopping: shoppingDestination
        case .finance: financeDestination
        }
    }

    @ViewBuilder
    private var profileDestination: some View {
        if let userSettings {
            ProfileAccountView(
                controller: appleSignIn,
                settings: userSettings,
                pendingCrop: $pendingProfileCrop
            )
        }
    }

    @ViewBuilder
    private var notificationsDestination: some View {
        if let userSettings {
            NotificationSettingsView(settings: userSettings)
        }
    }

    @ViewBuilder
    private var shoppingDestination: some View {
        if let userSettings {
            @Bindable var bindableSettings = userSettings
            Form {
                Section {
                    Toggle("Profilbilder in der Liste", isOn: $bindableSettings.showsShoppingParticipantAvatars)
                } footer: {
                    Text("Zeigt am Ende jeder Zeile, wer den Artikel aufgeschrieben hat. Nur in geteilten Listen.")
                }
            }
            .navigationTitle("Einkauf")
        }
    }

    @ViewBuilder
    private var appDestination: some View {
        if let userSettings {
            @Bindable var bindableSettings = userSettings
            Form {
                ProSettingsSection(entitlement: entitlement, accent: userSettings.theme.primaryAccent)

                AppStartSettingsSection(settings: userSettings)

                MeasurementSettingsSection(settings: userSettings)

                Section("Design") {
                    Picker("Erscheinungsbild", selection: $bindableSettings.appearance) {
                        ForEach(AppAppearance.allCases) { appearance in
                            Text(appearance.displayName).tag(appearance)
                        }
                    }

                    Picker("Farb-Schema", selection: $bindableSettings.theme) {
                        ForEach(AppTheme.allCases) { theme in
                            Text(theme.displayName).tag(theme)
                        }
                    }
                }

                Section("Über YuTrack") {
                    LabeledContent("Version", value: "0.1.0 (MVP)")
                    LabeledContent("Entwickler", value: "Paul Simon")
                }
            }
            .navigationTitle("App")
        }
    }

    @ViewBuilder
    private var nutritionDestination: some View {
        if let userSettings {
            @Bindable var bindableSettings = userSettings
            Form {
                WeightGoalSection(
                    settings: userSettings,
                    latestWeight: latestWeight,
                    currentWeightInput: $currentWeightInput,
                    onSave: saveCurrentWeight
                )

                Section("Profil") {
                    HeightInputRow(settings: userSettings)

                    Stepper(value: $bindableSettings.ageYears, in: 0...120) {
                        LabeledContent("Alter", value: bindableSettings.ageYears > 0 ? String(localized: "\(bindableSettings.ageYears) Jahre") : String(localized: "Nicht gesetzt"))
                    }

                    Picker("Geschlecht", selection: selectedSex) {
                        ForEach(ProfileSex.allCases) { sex in
                            Text(sex.displayName).tag(sex)
                        }
                    }
                }

                Section {
                    Picker("Aktivität", selection: selectedActivityLevel) {
                        ForEach(ActivityLevel.allCases) { level in
                            Text(level.title).tag(level)
                        }
                    }

                    Text(selectedActivityLevel.wrappedValue.subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } header: {
                    Text("Aktivität")
                } footer: {
                    Text("Aus Größe, Gewicht, Alter und Aktivität wird dein Erhaltungsbedarf geschätzt (Mifflin-St Jeor). Gewichtsverlauf und Protokoll verfeinern ihn, können ihn aber nicht beliebig weit verschieben.")
                }

                WeeklyChangeRateSection(
                    settings: bindableSettings,
                    currentWeight: latestWeightLogs.first?.weightKilograms
                )

                Section {
                    NavigationLink {
                        Form {
                            Section("Health App") {
                                Button {
                                    importHealthProfile(userSettings: userSettings)
                                } label: {
                                    if isImportingHealth {
                                        ProgressView()
                                    } else {
                                        Label("Daten aus Health importieren", systemImage: "heart.text.square")
                                    }
                                }
                                .disabled(isImportingHealth)

                                Text("Liest Gewicht, Körpergröße, Alter und Geschlecht, wenn HealthKit im Target aktiviert ist und du den Zugriff erlaubst.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)

                                if HealthExportService.isSupported {
                                    Toggle("Nach Health schreiben", isOn: healthExportBinding(userSettings: userSettings))

                                    Text("Getrackte Kalorien, Protein, Fett und Kohlenhydrate sowie selbst erfasste Gewichte gehen nach Health. Gewicht, das von dort kam, bleibt außen vor. Wird die Einstellung wieder ausgeschaltet, bleibt das Geschriebene in Health stehen.")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }

                            Section("Datenimport") {
                                Picker("Quelle", selection: $selectedNutritionImportSource) {
                                    ForEach(NutritionImportSource.allCases) { source in
                                        Text(source.rawValue).tag(source)
                                    }
                                }

                                Button {
                                    showingNutritionFileImporter = true
                                } label: {
                                    if isImportingNutrition {
                                        ProgressView()
                                    } else {
                                        Label("Makro-Daten importieren", systemImage: "square.and.arrow.down")
                                    }
                                }
                                .disabled(isImportingNutrition)

                                Text("Importierte Tage werden durch einen Eintrag \"Import von \(selectedNutritionImportSource.rawValue)\" mit den Tagesnaehrwerten ersetzt.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .navigationTitle("Datenimport")
                    } label: {
                        Label("Datenimport", systemImage: "square.and.arrow.down")
                    }
                }

                NutritionTargetsPreviewSection(profile: profile, calculator: targetCalculator)

                Section("Rezepte") {
                    NavigationLink {
                        RecipeManagerView()
                    } label: {
                        Label("Rezepte verwalten", systemImage: "book.closed")
                    }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Ernährung & Ziele")
        }
    }

    @ViewBuilder
    private var financeDestination: some View {
        if let userSettings {
            @Bindable var bindableSettings = userSettings
            FinanceLockGate(
                isEnabled: userSettings.financeRequiresBiometrics,
                isActive: true,
                accent: userSettings.theme.primaryAccent,
                lock: financeLock
            ) {
                Form {
                    FinanceSecuritySettingsSection(settings: userSettings)

                    Section("Datenimport") {
                        Picker("Quelle", selection: $selectedFinanceImportSource) {
                            ForEach(FinanceImportSource.allCases) { source in
                                Text(source.displayName).tag(source)
                            }
                        }

                        Button {
                            showingFinanceFileImporter = true
                        } label: {
                            if isImportingFinance {
                                ProgressView()
                            } else {
                                Label("Buchungen importieren", systemImage: "square.and.arrow.down")
                            }
                        }
                        .disabled(isImportingFinance)

                        Text(selectedFinanceImportSource.supportedFileDescription)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    Section("Verwaltung") {
                        NavigationLink {
                            FinanceCategorySettingsView(
                                categories: transactionCategories,
                                showingAddCategory: $showingAddTransactionCategory,
                                editingCategory: $editingTransactionCategory
                            )
                        } label: {
                            Label("Kategorien", systemImage: "square.grid.2x2")
                        }
                    
                        NavigationLink {
                            RecurringTransactionSettingsView(
                                recurringTransactions: recurringTransactions,
                                modelContext: modelContext
                            )
                        } label: {
                            Label("Wiederkehrende Buchungen", systemImage: "arrow.triangle.2.circlepath")
                        }

                        NavigationLink {
                            FinanceBudgetOverviewView()
                        } label: {
                            Label("Budgets", systemImage: "gauge.with.dots.needle.bottom.50percent")
                        }

                        NavigationLink {
                            FinanceDuplicateCleanupView()
                        } label: {
                            Label("Doppelte Buchungen", systemImage: "doc.on.doc")
                        }
                    }

                    Section("Buchungen löschen") {
                        Picker("Zeitraum", selection: $selectedFinanceDeletionPeriod) {
                            ForEach(FinanceDeletionPeriod.allCases) { period in
                                Text(period.title).tag(period)
                            }
                        }

                        Button(role: .destructive) {
                            showingDeleteFinanceTransactionsConfirmation = true
                        } label: {
                            Label("\(financeDeletionCount) Buchungen löschen", systemImage: "trash")
                                .foregroundStyle(.red)
                        }
                        .disabled(financeDeletionCount == 0)
                    }
                }
                .confirmationDialog(
                    "Buchungen löschen?",
                    isPresented: $showingDeleteFinanceTransactionsConfirmation,
                    titleVisibility: .visible
                ) {
                    Button("\(financeDeletionCount) Buchungen endgültig löschen", role: .destructive) {
                        deleteFinanceTransactionsInSelectedPeriod()
                    }
                    Button("Abbrechen", role: .cancel) { }
                } message: {
                    Text("Diese Aktion kann nicht rückgängig gemacht werden.")
                }
            }
            .navigationTitle("Finanzen")
            .task(id: selectedFinanceDeletionPeriod) {
                refreshFinanceDeletionCount()
            }
        }
    }

    private var alertBinding: Binding<Bool> {
        Binding(
            get: { alertMessage != nil },
            set: { if !$0 { alertMessage = nil } }
        )
    }

    private func saveCurrentWeight() {
        guard let currentWeightInput, currentWeightInput > 0 else { return }
        modelContext.insert(WeightLog(weightKilograms: currentWeightInput, source: "Manuell"))
        alertMessage = String(localized: "Gewicht gespeichert.")
    }

    // Erst die Erlaubnis, dann der erste Abgleich -- ohne Erlaubnis schriebe der Export ins Leere,
    // und der Schalter stuende auf an, ohne dass je etwas in Health ankommt.
    private func healthExportBinding(userSettings: UserSettings) -> Binding<Bool> {
        Binding(
            get: { userSettings.healthExportEnabled },
            set: { isOn in
                userSettings.healthExportEnabled = isOn
                try? modelContext.save()
                guard isOn else { return }

                Task {
                    do {
                        try await HealthExportService.shared.requestAuthorization()
                        await HealthExportService.shared.exportIfEnabled(in: modelContext, verifyingHealthContents: true)
                    } catch {
                        userSettings.healthExportEnabled = false
                        try? modelContext.save()
                        alertMessage = error.localizedDescription
                    }
                }
            }
        )
    }

    private func importHealthProfile(userSettings: UserSettings) {
        isImportingHealth = true
        Task {
            do {
                let imported = try await healthProfileService.importProfile()
                await MainActor.run {
                    if let weight = imported.weightKilograms {
                        currentWeightInput = weight
                    }
                    _ = HealthDataSync.mergeWeightSamples(
                        imported.weightSamples,
                        into: modelContext,
                        existingLogs: allWeightLogs()
                    )
                    if let height = imported.heightCentimeters {
                        userSettings.heightCentimeters = height
                    }
                    if let age = imported.ageYears {
                        userSettings.ageYears = age
                    }
                    if let sex = imported.sex {
                        userSettings.profileSex = sex.rawValue
                    }
                    isImportingHealth = false
                    alertMessage = String(localized: "Health-Daten importiert.")
                }
            } catch {
                await MainActor.run {
                    isImportingHealth = false
                    alertMessage = error.localizedDescription
                }
            }
        }
    }

    private func handleNutritionImportSelection(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            guard let url = urls.first else { return }
            importNutrition(from: url, source: selectedNutritionImportSource)
        case .failure(let error):
            alertMessage = error.localizedDescription
        }
    }

    private func importNutrition(from url: URL, source: NutritionImportSource) {
        isImportingNutrition = true
        Task {
            do {
                let didAccess = url.startAccessingSecurityScopedResource()
                defer {
                    if didAccess {
                        url.stopAccessingSecurityScopedResource()
                    }
                }

                let importedDays = try NutritionImportService().importDays(from: url, source: source)
                apply(importedDays, source: source)
                isImportingNutrition = false
                alertMessage = String(localized: "\(importedDays.count) Tage aus \(source.rawValue) importiert.")
            } catch {
                await MainActor.run {
                    isImportingNutrition = false
                    alertMessage = error.localizedDescription
                }
            }
        }
    }

    private func apply(_ importedDays: [ImportedNutritionDay], source: NutritionImportSource) {
        let calendar = Calendar.current
        let importedDates = Set(importedDays.map { calendar.startOfDay(for: $0.date) })

        for log in allFoodLogs() where importedDates.contains(calendar.startOfDay(for: log.date)) {
            modelContext.delete(log)
        }

        for status in allFoodLogDayStatuses() where importedDates.contains(calendar.startOfDay(for: status.date)) {
            modelContext.delete(status)
        }

        for importedDay in importedDays {
            modelContext.insert(
                FoodLog(
                    name: String(localized: "Import von \(source.rawValue)"),
                    calories: importedDay.calories,
                    date: calendar.startOfDay(for: importedDay.date),
                    servingDescription: "Tagesimport",
                    proteinGrams: importedDay.proteinGrams,
                    fatGrams: importedDay.fatGrams,
                    carbohydrateGrams: importedDay.carbohydrateGrams
                )
            )
        }
    }

    private func handleFinanceImportSelection(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            guard let url = urls.first else { return }
            importFinance(from: url, source: selectedFinanceImportSource)
        case .failure(let error):
            alertMessage = error.localizedDescription
        }
    }

    private func importFinance(from url: URL, source: FinanceImportSource) {
        isImportingFinance = true
        Task {
            do {
                let didAccess = url.startAccessingSecurityScopedResource()
                defer {
                    if didAccess {
                        url.stopAccessingSecurityScopedResource()
                    }
                }

                let result = try FinanceImportService().importTransactions(from: url, source: source)
                let summary = await apply(result.transactions)
                isImportingFinance = false
                refreshFinanceDeletionCount()
                alertMessage = String(localized: "\(summary.insertedCount) Buchungen aus \(source.rawValue) importiert. \(summary.skippedDuplicateCount) Duplikate uebersprungen.")
            } catch {
                await MainActor.run {
                    isImportingFinance = false
                    alertMessage = error.localizedDescription
                }
            }
        }
    }

    // Ueber welche Zeilen ueberhaupt entschieden wird, steht **vor** der Kategorie fest. Vorher
    // ging die vom Modell bestimmte Kategorie in den Vergleichsschluessel ein -- beim zweiten
    // Import derselben Datei fiel sie anders aus, der Schluessel passte nicht mehr, und jede Zeile
    // wurde erneut angelegt. Nebenbei spart das die Modellaufrufe fuer uebersprungene Zeilen.
    private func apply(_ importedTransactions: [ImportedFinanceTransaction]) async -> FinanceImportSummary {
        ensureDefaultTransactionCategoriesIfNeeded()
        let categoryNames = activeTransactionCategoryNames

        let existingTransactions = allTransactions()
        let decisions = FinanceDuplicateFinder.importDecisions(
            existing: existingTransactions.map {
                FinanceDuplicateKey(date: $0.date, amount: $0.amount, title: $0.title)
            },
            incoming: importedTransactions.map {
                FinanceDuplicateKey(date: $0.date, amount: $0.amount, title: $0.title)
            }
        )

        var insertedCount = 0
        var skippedDuplicateCount = 0

        for (importedTransaction, shouldInsert) in zip(importedTransactions, decisions) {
            guard shouldInsert else {
                skippedDuplicateCount += 1
                continue
            }

            let resolution = await FinanceCategoryResolver.resolve(
                sourceCategory: importedTransaction.sourceCategory,
                title: importedTransaction.title,
                categoryNames: categoryNames,
                existingTransactions: existingTransactions
            )
            modelContext.insert(
                Transaction(
                    title: importedTransaction.title,
                    amount: importedTransaction.amount,
                    date: importedTransaction.date,
                    category: resolution.categoryName
                )
            )
            insertedCount += 1
        }

        return FinanceImportSummary(insertedCount: insertedCount, skippedDuplicateCount: skippedDuplicateCount)
    }

    // Import und Abgleich brauchen den vollen Bestand, die Oberflaeche nicht: geholt wird er
    // deshalb im Moment der Aktion und haengt nicht als Abfrage am Tab.
    private func allWeightLogs() -> [WeightLog] {
        (try? modelContext.fetch(FetchDescriptor<WeightLog>(sortBy: [SortDescriptor(\.date, order: .reverse)]))) ?? []
    }

    private func allFoodLogs() -> [FoodLog] {
        (try? modelContext.fetch(FetchDescriptor<FoodLog>())) ?? []
    }

    private func allFoodLogDayStatuses() -> [FoodLogDayStatus] {
        (try? modelContext.fetch(FetchDescriptor<FoodLogDayStatus>())) ?? []
    }

    private func allTransactions() -> [Transaction] {
        (try? modelContext.fetch(FetchDescriptor<Transaction>(sortBy: [SortDescriptor(\.date, order: .reverse)]))) ?? []
    }

    private var activeTransactionCategoryNames: [String] {
        if transactionCategories.isEmpty {
            return defaultTransactionCategories.map(\.name)
        }
        return transactionCategories.map(\.name)
    }

    private var defaultTransactionCategories: [TransactionCategory] {
        [
            TransactionCategory(name: "Lebensmittel", emoji: "🛒", sortOrder: 0),
            TransactionCategory(name: "Miete", emoji: "🏠", sortOrder: 1),
            TransactionCategory(name: "Freizeit", emoji: "🎭", sortOrder: 2),
            TransactionCategory(name: "Gehalt", emoji: "💰", sortOrder: 3),
            TransactionCategory(name: "Transport", emoji: "🚗", sortOrder: 4),
            TransactionCategory(name: "Sonstiges", emoji: "📦", sortOrder: 5)
        ]
    }

    private func deleteFinanceTransactionsInSelectedPeriod() {
        let doomed = (try? modelContext.fetch(financeDeletionDescriptor)) ?? []
        for transaction in doomed {
            modelContext.delete(transaction)
        }
        alertMessage = String(localized: "\(doomed.count) Buchungen gelöscht.")
        refreshFinanceDeletionCount()
    }

    private func ensureDefaultTransactionCategoriesIfNeeded() {
        guard transactionCategories.isEmpty else { return }
        for category in defaultTransactionCategories {
            modelContext.insert(category)
        }
    }

}

// Der Stand des Abos, und ein Weg zu dem, was dazugehoert. Sichtbar erst, wenn ueberhaupt etwas
// erzwungen wird -- solange es nichts zu kaufen gibt, waere jeder Hinweis darauf Werbung fuer
// etwas, das es nicht gibt.
private struct ProSettingsSection: View {
    let entitlement: EntitlementController
    let accent: Color

    var body: some View {
        if entitlement.showsUpgradePaths {
            Section {
                NavigationLink {
                    ProPaywallView(highlighted: .calories, accent: accent)
                        .navigationTitle("YuTrack Pro")
                        .navigationBarTitleDisplayMode(.inline)
                } label: {
                    LabeledContent("YuTrack Pro") {
                        Text(entitlement.isPro ? "Aktiv" : "Nicht aktiv")
                    }
                }
            }
        }

        #if DEBUG
        Section {
            // Der Schalter haengt am **Abo** des Kontos, nicht an `isPro`: solange nichts
            // erzwungen wird, ist `isPro` fuer jeden wahr, und der Schalter spraenge sofort
            // zurueck.
            Toggle("YuTrack Pro für dieses Konto", isOn: Binding(
                get: { entitlement.hasSubscription },
                set: { newValue in Task { await entitlement.setPro(newValue) } }
            ))

            // Ohne diese Zeile sieht ein abgeschalteter Toggle aus, der nichts bewirkt, wie ein
            // Fehler aus -- dabei ist die Schranke schlicht nicht scharf.
            // Zwei getrennte `Text` statt eines Ternaers: aus einem Ternaer holt die
            // String-Extraktion nichts heraus, und die Eintraege standen danach als "stale" im
            // Katalog -- der Weg, auf dem ein String spaeter aus dem Bundle faellt.
            LabeledContent("Schranke aktiv") {
                if entitlement.isEnforced {
                    Text("Ja")
                } else {
                    Text("Nein")
                }
            }
        } header: {
            Text("Nur in der Entwicklung")
        } footer: {
            Text(entitlement.isEnforced
                 ? "Schaltet den Abo-Stand des Kontos auf dem Server um – auch für die anderen Geräte und für geteilte Listen."
                 : "Schaltet den Abo-Stand des Kontos auf dem Server um. Sichtbar wird das erst, wenn app_settings.paid_features_enforced auf true steht – vorher gilt jeder als berechtigt.")
        }
        #endif
    }
}

private struct AppStartSettingsSection: View {
    @Bindable var settings: UserSettings

    var body: some View {
        Section {
            Picker("Startseite", selection: $settings.startPage) {
                ForEach(AppStartPage.allCases) { page in
                    Text(page.displayName).tag(page)
                }
            }

            if settings.startPage == .shopping {
                Picker("Startet in", selection: $settings.shoppingStartDestination) {
                    ForEach(ShoppingStartDestination.allCases) { destination in
                        Text(destination.displayName).tag(destination)
                    }
                }
            }
        } header: {
            Text("Start")
        } footer: {
            Text("„Letzte Seite“ öffnet den Bereich, der zuletzt benutzt wurde.")
        }
    }
}

private struct WeightGoalSection: View {
    @Environment(\.measurementSystem) private var measurementSystem
    @Bindable var settings: UserSettings
    let latestWeight: WeightLog?
    @Binding var currentWeightInput: Double?
    let onSave: () -> Void

    private var newWeightField: Binding<Double?> {
        displayBinding(
            get: { currentWeightInput },
            set: { currentWeightInput = $0 }
        )
    }

    private var targetWeightField: Binding<Double?> {
        displayBinding(
            get: { settings.targetWeightKilograms },
            set: { settings.targetWeightKilograms = max($0 ?? 0, 0) }
        )
    }

    private func displayBinding(
        get: @escaping () -> Double?,
        set: @escaping (Double?) -> Void
    ) -> Binding<Double?> {
        Binding(
            get: { get().map { BodyMeasurement.displayWeight(kilograms: $0, system: measurementSystem) } },
            set: { set($0.map { BodyMeasurement.kilograms(fromDisplayWeight: $0, system: measurementSystem) }) }
        )
    }

    var body: some View {
        Section("Ziel") {
            LabeledContent("Aktuelles Gewicht") {
                Text(
                    latestWeight.map {
                        BodyMeasurement.formattedWeight(kilograms: $0.weightKilograms, system: measurementSystem)
                    } ?? String(localized: "Nicht gesetzt")
                )
                .foregroundStyle(.secondary)
            }

            HStack {
                SelectAllDecimalField(
                    placeholder: "Neues Gewicht",
                    value: newWeightField,
                    textAlignment: .left,
                    onValueChange: {}
                )
                .frame(height: 34)
                Text(BodyMeasurement.weightUnit(measurementSystem))
                    .foregroundStyle(.secondary)
            }

            Button("Gewicht speichern", action: onSave)
                .disabled((currentWeightInput ?? 0) <= 0)

            LabeledContent("Zielgewicht") {
                HStack {
                    SelectAllDecimalField(
                        placeholder: "Zielwert",
                        value: targetWeightField,
                        onValueChange: {}
                    )
                    .frame(width: 86, height: 34)
                    Text(String(format: String(localized: "%@ Ziel"), BodyMeasurement.weightUnit(measurementSystem)))
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}

// Wie schnell es gehen soll. Steht nur da, wenn es eine Richtung gibt -- wer sein Gewicht halten
// will, hat kein Tempo einzustellen, und eine Zeile dafuer waere eine Frage ohne Sinn.
//
// In Prozent des Koerpergewichts je Woche, nicht in Kilogramm: darauf beziehen sich die
// Empfehlungen, und ein Kilo ist fuer 60 kg etwas anderes als fuer 110 kg. Das Kilogramm steht
// trotzdem daneben -- es ist die Zahl, die man auf der Waage sieht.
private struct WeeklyChangeRateSection: View {
    @Environment(\.measurementSystem) private var measurementSystem
    @Bindable var settings: UserSettings
    let currentWeight: Double?

    private var direction: WeightGoalDirection {
        guard let currentWeight, settings.targetWeightKilograms > 0 else { return .maintain }
        return NutritionTargetCalculator.goalDirection(
            currentWeight: currentWeight,
            targetWeight: settings.targetWeightKilograms
        )
    }

    private var effectivePercent: Double {
        WeeklyWeightChangeRate.effective(settings.weeklyWeightChangePercent, for: direction)
    }

    private var isRecommended: Bool {
        settings.weeklyWeightChangePercent <= 0
            || abs(effectivePercent - WeeklyWeightChangeRate.default(for: direction)) < 0.001
    }

    private var percentBinding: Binding<Double> {
        Binding(
            get: { effectivePercent },
            set: { settings.weeklyWeightChangePercent = WeeklyWeightChangeRate.clamped($0, for: direction) }
        )
    }

    var body: some View {
        if direction != .maintain, let currentWeight {
            Section {
                Stepper(
                    value: percentBinding,
                    in: WeeklyWeightChangeRate.minimum...WeeklyWeightChangeRate.maximum(for: direction),
                    step: 0.05
                ) {
                    LabeledContent(direction == .lose ? "Abnehmen" : "Zunehmen") {
                        Text(effectivePercent.formatted(.percent.scale(1).precision(.fractionLength(0...2))))
                            .monospacedDigit()
                        + Text(verbatim: " / ")
                        + Text("Woche")
                    }
                }

                LabeledContent("Entspricht") {
                    Text(kilogramsText)
                        .monospacedDigit()
                }

                if !isRecommended {
                    Button("Auf Empfehlung zurücksetzen") {
                        settings.weeklyWeightChangePercent = 0
                    }
                }
            } header: {
                Text("Tempo")
            } footer: {
                Text(footer)
            }
        }
    }

    private var kilogramsText: String {
        guard let currentWeight else { return "" }
        let kilograms = WeeklyWeightChangeRate.kilogramsPerWeek(percent: effectivePercent, bodyWeight: currentWeight)
        return String(
            format: String(localized: "etwa %@ pro Woche"),
            BodyMeasurement.formattedWeight(kilograms: kilograms, fractionDigits: 2, system: measurementSystem)
        )
    }

    private var footer: String {
        switch direction {
        case .lose:
            String(localized: "Empfohlen sind 0,5 % je Woche – schnell genug, um voranzukommen, und langsam genug, um vor allem Fett statt Muskulatur zu verlieren. Bis 1 % gilt noch als vertretbar, darüber nimmt der Muskelverlust deutlich zu. Unter deinen Grundumsatz geht die App nie.")
        case .gain:
            String(localized: "Empfohlen sind 0,25 % je Woche. Was darüber hinausgeht, wird überwiegend als Fett angesetzt; mehr als 0,5 % bringt beim Aufbau nichts.")
        case .maintain:
            ""
        }
    }
}

private struct HeightInputRow: View {
    @Environment(\.measurementSystem) private var measurementSystem
    @Bindable var settings: UserSettings

    private var feet: Binding<Int> {
        Binding(
            get: { BodyMeasurement.feetAndInches(fromCentimeters: settings.heightCentimeters).feet },
            set: { settings.heightCentimeters = BodyMeasurement.centimeters(feet: $0, inches: inches.wrappedValue) }
        )
    }

    private var inches: Binding<Int> {
        Binding(
            get: { BodyMeasurement.feetAndInches(fromCentimeters: settings.heightCentimeters).inches },
            set: { settings.heightCentimeters = BodyMeasurement.centimeters(feet: feet.wrappedValue, inches: $0) }
        )
    }

    var body: some View {
        switch measurementSystem {
        case .metric:
            HStack {
                TextField("Körpergröße", value: $settings.heightCentimeters, format: .number.precision(.fractionLength(0...1)))
                    .keyboardType(.decimalPad)
                Text("cm")
                    .foregroundStyle(.secondary)
            }
        case .imperial:
            LabeledContent("Körpergröße") {
                HStack(spacing: 12) {
                    Picker("Fuß", selection: feet) {
                        ForEach(0...8, id: \.self) { value in
                            Text(verbatim: "\(value)′").tag(value)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)

                    Picker("Zoll", selection: inches) {
                        ForEach(0...11, id: \.self) { value in
                            Text(verbatim: "\(value)″").tag(value)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                }
            }
        }
    }
}

// Der Einstieg ins Profil: Bild, Name und Mail auf einen Blick, so wie das Konto oben in den
// Systemeinstellungen steht.
// Die Vorschau der Zielwerte samt den drei Abfragen, die sie braucht -- als eigener View, damit
// ein Jahr Gewichte und Mahlzeiten nur geladen wird, solange diese Seite offen ist, und nicht
// am Einstellungen-Tab haengt, der nach dem ersten Besuch dauerhaft steht. Nur das Fenster, das
// die Zielwerte ueberhaupt auswerten -- nicht jeden Eintrag, den es je gab.
private struct NutritionTargetsPreviewSection: View {
    @Environment(\.measurementSystem) private var measurementSystem
    @Query private var weightLogs: [WeightLog]
    @Query private var foodLogs: [FoodLog]
    @Query private var foodLogDayStatuses: [FoodLogDayStatus]

    let profile: NutritionGoalProfile
    let calculator: NutritionTargetCalculator

    // Gehalten statt gerechnet: die Vorschau ging bei jeder Auswertung des Bodys siebenmal ueber
    // ein Jahr Gewichte und Mahlzeiten, um festzustellen, dass sich nichts geaendert hat.
    @State private var targets: NutritionTargets = .fallback
    @State private var revision = 0

    init(profile: NutritionGoalProfile, calculator: NutritionTargetCalculator) {
        self.profile = profile
        self.calculator = calculator

        let calendar = Calendar.current
        let start = calendar.date(
            byAdding: .day,
            value: -NutritionTargetCalculator.maximumHistoryDays,
            to: calendar.startOfDay(for: Date())
        ) ?? Date.distantPast

        _weightLogs = Query(filter: #Predicate<WeightLog> { $0.date >= start }, sort: \.date, order: .reverse)
        _foodLogs = Query(filter: #Predicate<FoodLog> { $0.date >= start }, sort: \.date, order: .reverse)
        _foodLogDayStatuses = Query(
            filter: #Predicate<FoodLogDayStatus> { $0.date >= start },
            sort: \.date,
            order: .reverse
        )
    }

    // Das Profil steht mit im Schluessel, weil ein Schritt am Stepper sofort zaehlen soll -- die
    // Speicherung dahinter kommt erst mit der Autosave.
    private var key: String {
        let day = Calendar.current.startOfDay(for: Date()).timeIntervalSinceReferenceDate
        return [
            String(revision), String(day),
            String(profile.targetWeightKilograms), String(profile.heightCentimeters), String(profile.ageYears),
            profile.sex.rawValue, String(profile.activityFactor), String(profile.weeklyChangePercent)
        ].joined(separator: "|")
    }

    var body: some View {
        Section("Dynamische Zielwerte") {
            LabeledContent("Kalorien", value: "\(targets.calories) kcal")
            LabeledContent("Protein", value: String(format: "%.1f g", targets.proteinGrams))
            LabeledContent("Fett", value: String(format: "%.1f g", targets.fatGrams))
            LabeledContent("Kohlenhydrate", value: String(format: "%.1f g", targets.carbohydrateGrams))

            if let trendWeight = targets.currentTrendWeight {
                LabeledContent("Trendgewicht", value: BodyMeasurement.formattedWeight(kilograms: trendWeight, system: measurementSystem))
            }

            if let weeklyTrend = targets.weeklyWeightTrend {
                LabeledContent("Trend", value: BodyMeasurement.formattedWeeklyTrend(kilograms: weeklyTrend, system: measurementSystem))
            }

            Text(targets.explanation)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .onReceive(NotificationCenter.default.publisher(for: ModelContext.didSave)) { notification in
            guard ModelSaveChanges(notification).affects(anyOf: YuTrackModelContainer.nutritionModels + [UserSettings.self]) else { return }
            revision += 1
        }
        .task(id: key) {
            targets = calculator.targets(
                profile: profile,
                weightLogs: weightLogs,
                foodLogs: foodLogs,
                dayStatuses: foodLogDayStatuses
            )
        }
    }
}

nonisolated enum SettingsPage: String, Identifiable, CaseIterable {
    case profile
    case app
    case notifications
    case nutrition
    case shopping
    case finance

    var id: Self { self }

    // Alles ausser dem Profil: das steht als eigene Zeile mit Bild und Namen darueber.
    static var pushablePages: [SettingsPage] { [.app, .notifications, .nutrition, .shopping, .finance] }

    var title: LocalizedStringKey {
        switch self {
        case .profile: "Profil & Account"
        case .app: "App"
        case .notifications: "Mitteilungen"
        case .nutrition: "Ernährung & Ziele"
        case .shopping: "Einkauf"
        case .finance: "Finanzen"
        }
    }

    var systemImage: String {
        switch self {
        case .profile: "person.crop.circle"
        case .app: "app"
        case .notifications: "bell.badge"
        case .nutrition: "flame"
        case .shopping: "cart"
        case .finance: "chart.pie"
        }
    }
}

private struct ProfileSummaryRow: View {
    let controller: AccountController
    @Bindable var settings: UserSettings

    private var effectiveSlot: Int {
        settings.shareAvatarColorSlot ?? ShoppingParticipantColorSlot.pickableSlots[0]
    }

    var body: some View {
        HStack(spacing: 14) {
            ShoppingParticipantAvatar(
                displayName: settings.shareDisplayNameForAvatar ?? String(localized: "Du"),
                identityKey: "me",
                colorSlot: effectiveSlot,
                photoData: settings.shareAvatarPhotoData,
                diameter: 52
            )

            VStack(alignment: .leading, spacing: 2) {
                Text(settings.shareDisplayNameForAvatar ?? String(localized: "Profil & Account"))
                    .font(.headline)

                if let email = controller.accountEmail ?? controller.account?.email {
                    Text(email)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
        }
        .padding(.vertical, 6)
    }
}

private struct MeasurementSettingsSection: View {
    @Bindable var settings: UserSettings

    var body: some View {
        Section {
            Picker("Einheiten", selection: $settings.measurementSystem) {
                ForEach(MeasurementSystem.allCases) { system in
                    Text(system.displayName).tag(system)
                }
            }

            Text(settings.measurementSystem.summary)
                .font(.caption)
                .foregroundStyle(.secondary)

            Picker("Datumsformat", selection: $settings.dateDisplayFormat) {
                ForEach(DateDisplayFormat.allCases) { format in
                    Text(format.displayName).tag(format)
                }
            }

            Text(settings.dateDisplayFormat.example)
                .font(.caption)
                .foregroundStyle(.secondary)
        } header: {
            Text("Einheiten & Datum")
        } footer: {
            Text("Gilt für Gewicht, Körpergröße und die Mengen auf der Einkaufsliste. Bereits erfasste Werte werden umgerechnet, nicht überschrieben. Nährwerte bleiben in Gramm. Das Datumsformat betrifft nur die Anzeige – Export und Import behalten ihr festes Format.")
        }
    }
}

private struct FinanceSecuritySettingsSection: View {
    @Bindable var settings: UserSettings

    private var method: FinanceLockMethod { .available }

    var body: some View {
        Section {
            Toggle(isOn: $settings.financeRequiresBiometrics) {
                Label(method.toggleTitle, systemImage: method.symbolName)
            }
        } header: {
            Text("Sicherheit")
        } footer: {
            Text(footerText)
        }
    }

    private var footerText: String {
        if method == .none {
            return String(localized: "Ohne Code auf dem Gerät bleiben die Finanzen offen.")
        }
        return String(localized: "Die Finanzen werden beim Wechsel in den Hintergrund wieder gesperrt.")
    }
}

private struct FinanceImportSummary {
    let insertedCount: Int
    let skippedDuplicateCount: Int
}

private struct FinanceCategorySettingsView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.appTheme) private var theme: AppTheme

    let categories: [TransactionCategory]
    @Binding var showingAddCategory: Bool
    @Binding var editingCategory: TransactionCategory?

    @State private var categoryToDelete: TransactionCategory?
    @State private var pendingImpact: FinanceCategoryRemoval.Impact?
    @State private var replacementName: String?

    var body: some View {
        Form {
            Section {
                if categories.isEmpty {
                    Text("Keine Kategorien vorhanden.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(categories) { category in
                        Button {
                            editingCategory = category
                        } label: {
                            HStack(spacing: 12) {
                                Text(category.emoji)
                                    .font(.title2)
                                    .frame(width: 36, height: 36)
                                    .background(Color.secondary.opacity(0.1), in: Circle())
                                Text(category.name)
                                    .foregroundStyle(.primary)
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.tertiary)
                            }
                        }
                        .buttonStyle(.plain)
                        .swipeActions(edge: .trailing) {
                            // Die letzte Kategorie bleibt: eine Buchung ohne Kategorie kann es
                            // nicht geben, und es gaebe nichts, worauf sie umziehen koennte.
                            if categories.count > 1 {
                                Button(role: .destructive) {
                                    prepareDeletion(of: category)
                                } label: {
                                    Label("Löschen", systemImage: "trash")
                                }
                                .tint(theme.destructiveColor)
                            }
                        }
                    }
                }
            } footer: {
                if categories.count > 1 {
                    Text("Zum Löschen nach links wischen. Buchungen der gelöschten Kategorie ziehen um, sie gehen nicht verloren.")
                }
            }
            
            Section {
                Button {
                    showingAddCategory = true
                } label: {
                    Label("Kategorie hinzufügen", systemImage: "plus.circle")
                }
            }
        }
        .navigationTitle("Kategorien")
        .confirmationDialog(
            deletionTitle,
            isPresented: deletionDialogBinding,
            titleVisibility: .visible
        ) {
            Button("Löschen", role: .destructive, action: confirmDeletion)
            Button("Abbrechen", role: .cancel) { categoryToDelete = nil }
        } message: {
            Text(deletionMessage)
        }
    }

    private var deletionDialogBinding: Binding<Bool> {
        Binding(
            get: { categoryToDelete != nil },
            set: { if !$0 { categoryToDelete = nil } }
        )
    }

    private var deletionTitle: String {
        guard let categoryToDelete else { return String(localized: "Kategorie löschen?") }
        return String(format: String(localized: "„%@“ löschen?"), categoryToDelete.name)
    }

    // Der Dialog sagt, was passiert -- nicht nur, dass etwas passiert: Buchungen ziehen um,
    // Budgets verlieren die Kategorie aus ihrer Auswahl.
    private var deletionMessage: String {
        guard let pendingImpact, let replacementName else {
            return String(localized: "Die Kategorie wird entfernt.")
        }

        var parts: [String] = []
        if pendingImpact.transactionCount > 0 {
            parts.append(
                String(
                    format: String(localized: "%1$lld Buchungen wechseln zu „%2$@“."),
                    pendingImpact.transactionCount,
                    replacementName
                )
            )
        }
        if pendingImpact.recurringCount > 0 {
            parts.append(
                String(
                    format: String(localized: "%1$lld wiederkehrende Buchungen wechseln zu „%2$@“."),
                    pendingImpact.recurringCount,
                    replacementName
                )
            )
        }
        if pendingImpact.budgetCount > 0 {
            parts.append(
                String(
                    format: String(localized: "%lld Budgets verlieren diese Kategorie."),
                    pendingImpact.budgetCount
                )
            )
        }

        guard !parts.isEmpty else { return String(localized: "Die Kategorie wird entfernt.") }
        return parts.joined(separator: " ")
    }

    private func prepareDeletion(of category: TransactionCategory) {
        pendingImpact = FinanceCategoryRemoval.impact(of: category, in: modelContext)
        replacementName = FinanceCategoryRemoval.replacementName(
            for: category.name,
            in: categories.map(\.name)
        )
        categoryToDelete = category
    }

    private func confirmDeletion() {
        guard let categoryToDelete else { return }
        _ = FinanceCategoryRemoval.delete(categoryToDelete, in: modelContext)
        self.categoryToDelete = nil
        pendingImpact = nil
        replacementName = nil
    }
}

private struct RecurringTransactionSettingsView: View {
    let recurringTransactions: [RecurringTransaction]
    let modelContext: ModelContext
    
    @State private var editingRecurringTransaction: RecurringTransaction?

    private var sortedRecurringTransactions: [RecurringTransaction] {
        let service = RecurringTransactionService()
        return recurringTransactions.sorted { lhs, rhs in
            if lhs.isActive != rhs.isActive {
                return lhs.isActive
            }

            let lhsDate = service.nextOccurrence(for: lhs) ?? .distantFuture
            let rhsDate = service.nextOccurrence(for: rhs) ?? .distantFuture
            if lhsDate != rhsDate {
                return lhsDate < rhsDate
            }

            return lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending
        }
    }
    
    var body: some View {
        Form {
            Section {
                if recurringTransactions.isEmpty {
                    ContentUnavailableView(
                        "Keine wiederkehrenden Buchungen",
                        systemImage: "arrow.triangle.2.circlepath",
                        description: Text("Neue Regeln erstellst du beim Anlegen einer Buchung.")
                    )
                    .frame(minHeight: 180)
                } else {
                    ForEach(sortedRecurringTransactions) { recurringTransaction in
                        RecurringTransactionSettingsRow(
                            recurringTransaction: recurringTransaction,
                            edit: {
                                editingRecurringTransaction = recurringTransaction
                            }
                        )
                    }
                    .onDelete(perform: deleteRecurringTransactions)
                }
            }
        }
        .navigationTitle("Wiederkehrend")
        .sheet(item: $editingRecurringTransaction) { recurringTransaction in
            EditRecurringTransactionView(recurringTransaction: recurringTransaction)
        }
    }
    
    private func deleteRecurringTransactions(offsets: IndexSet) {
        for index in offsets {
            let recurringTransaction = sortedRecurringTransactions[index]
            Task {
                await RecurringTransactionService().removeReminderNotifications(for: recurringTransaction)
            }
            modelContext.delete(recurringTransaction)
        }
    }
}

private struct RecurringTransactionSettingsRow: View {
    @Environment(\.dateDisplayFormat) private var dateDisplayFormat
    @Bindable var recurringTransaction: RecurringTransaction
    let edit: () -> Void

    private var nextOccurrence: Date? {
        RecurringTransactionService().nextOccurrence(for: recurringTransaction)
    }
    
    var body: some View {
        Button(action: edit) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(recurringTransaction.title)
                        .font(.headline)
                        .foregroundStyle(.primary)
                    Text(recurringTransaction.recurrenceDescription)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if let nextOccurrence {
                        Text("Nächste Buchung: \(nextOccurrence.formatted(DateDisplay.styled(.dateTime.day().month().year(), format: dateDisplayFormat)))")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                    if !recurringTransaction.reminderLeadTimes.isEmpty {
                        Label(recurringTransaction.reminderDescription, systemImage: "bell")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                
                Spacer()
                
                VStack(alignment: .trailing, spacing: 8) {
                    Text(recurringTransaction.amount, format: .currency(code: "EUR"))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(recurringTransaction.amount >= 0 ? .green : .primary)
                    Toggle("", isOn: $recurringTransaction.isActive)
                        .labelsHidden()
                }
            }
        }
        .buttonStyle(.plain)
        .onChange(of: recurringTransaction.isActive) { _, isActive in
            Task {
                if isActive {
                    await RecurringTransactionService().scheduleReminderNotifications(for: recurringTransaction)
                } else {
                    await RecurringTransactionService().removeReminderNotifications(for: recurringTransaction)
                }
            }
        }
    }
}

private struct EditRecurringTransactionView: View {
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \TransactionCategory.sortOrder) private var categories: [TransactionCategory]
    
    @Bindable var recurringTransaction: RecurringTransaction
    @State private var cents: Int
    @State private var transactionType: RecurringTransactionType
    @State private var reminderLeadTimes: [RecurringTransactionReminderLeadTime]
    
    init(recurringTransaction: RecurringTransaction) {
        self.recurringTransaction = recurringTransaction
        _cents = State(initialValue: Int((abs(recurringTransaction.amount) * 100).rounded()))
        _transactionType = State(initialValue: recurringTransaction.amount >= 0 ? .income : .expense)
        _reminderLeadTimes = State(initialValue: recurringTransaction.reminderLeadTimes)
    }
    
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Buchungsart", selection: $transactionType) {
                        ForEach(RecurringTransactionType.allCases) { type in
                            Text(type.title).tag(type)
                        }
                    }
                    .pickerStyle(.segmented)
                    
                    CentAmountInput(cents: $cents)
                    
                    TextField("Beschreibung", text: $recurringTransaction.title)
                    DatePicker("Startdatum", selection: $recurringTransaction.startDate, displayedComponents: .date)
                    Picker("Kategorie", selection: $recurringTransaction.category) {
                        ForEach(categories) { category in
                            Text("\(category.emoji) \(category.name)").tag(category.name)
                        }
                    }
                }
                
                Section("Wiederholung") {
                    Stepper(value: $recurringTransaction.intervalValue, in: 1...999) {
                        LabeledContent("Alle", value: "\(recurringTransaction.intervalValue)")
                    }
                    
                    Picker("Einheit", selection: recurringIntervalUnitBinding) {
                        ForEach(RecurringTransactionIntervalUnit.allCases) { unit in
                            Text(unit.title).tag(unit)
                        }
                    }
                    
                    Toggle("Aktiv", isOn: $recurringTransaction.isActive)
                }

                Section("Erinnerung") {
                    RecurringReminderEditor(leadTimes: $reminderLeadTimes)
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Wiederkehrend")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Schließen") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Speichern") {
                        recurringTransaction.amount = transactionType == .income ? Double(cents) / 100 : -Double(cents) / 100
                        recurringTransaction.reminderLeadTimes = reminderLeadTimes
                        Task {
                            if !reminderLeadTimes.isEmpty {
                                await RecurringTransactionService().scheduleReminderNotifications(for: recurringTransaction)
                            } else {
                                await RecurringTransactionService().removeReminderNotifications(for: recurringTransaction)
                            }
                        }
                        dismiss()
                    }
                    .disabled(cents == 0 || recurringTransaction.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
    
    private var recurringIntervalUnitBinding: Binding<RecurringTransactionIntervalUnit> {
        Binding(
            get: { recurringTransaction.intervalUnit },
            set: { recurringTransaction.intervalUnit = $0 }
        )
    }
}

private enum RecurringTransactionType: CaseIterable, Identifiable {
    case expense
    case income
    
    var id: Self { self }
    
    var title: String {
        switch self {
        case .expense: String(localized: "Ausgabe")
        case .income: String(localized: "Einnahme")
        }
    }
}

private enum FinanceDeletionPeriod: String, CaseIterable, Identifiable {
    case last7Days
    case last30Days
    case currentMonth
    case currentYear
    case all
    
    var id: Self { self }
    
    var title: String {
        switch self {
        case .last7Days: String(localized: "Letzte 7 Tage")
        case .last30Days: String(localized: "Letzte 30 Tage")
        case .currentMonth: String(localized: "Laufender Monat")
        case .currentYear: String(localized: "Laufendes Jahr")
        case .all: String(localized: "Alle Buchungen")
        }
    }
    
    var dateInterval: DateInterval? {
        let calendar = Calendar.current
        let now = Date()
        let today = calendar.startOfDay(for: now)
        let end = calendar.date(byAdding: .day, value: 1, to: today) ?? now
        
        switch self {
        case .last7Days:
            let start = calendar.date(byAdding: .day, value: -6, to: today) ?? today
            return DateInterval(start: start, end: end)
        case .last30Days:
            let start = calendar.date(byAdding: .day, value: -29, to: today) ?? today
            return DateInterval(start: start, end: end)
        case .currentMonth:
            let start = calendar.dateInterval(of: .month, for: now)?.start ?? today
            return DateInterval(start: start, end: end)
        case .currentYear:
            let start = calendar.dateInterval(of: .year, for: now)?.start ?? today
            return DateInterval(start: start, end: end)
        case .all:
            return nil
        }
    }
}

private extension UTType {
    static let macroFactorWorkbook = UTType(filenameExtension: "xlsx") ?? UTType(importedAs: "org.openxmlformats.spreadsheetml.sheet")
    static let financeImportFile: [UTType] = [
        UTType(filenameExtension: "xlsx") ?? UTType(importedAs: "org.openxmlformats.spreadsheetml.sheet"),
        UTType(filenameExtension: "csv") ?? .commaSeparatedText,
        .json
    ]
}

private func dismissSettingsKeyboard() {
    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
}

