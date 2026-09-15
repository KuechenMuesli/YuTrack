import SwiftData
import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct ContentView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase

    @State private var selectedTab: AppTab?
    @AppStorage(AppStartDefaults.lastUsedTabKey) private var lastUsedTabRaw: String = AppTab.shopping.rawValue
    @State private var shoppingScrollTargetItemID: UUID?
    @State private var pendingShoppingQuickAction: ShoppingQuickAction?
    @State private var isSyncingHealth = false
    @State private var incomingReceipt: ReceiptFileRequest?
    @State private var pendingFinanceAddTransaction = false
    @State private var pendingFinanceGroupID: UUID?
    private let unreadIndicators = UnreadIndicators.shared
    @State private var financeLock = FinanceLockController()
    @State private var entitlement: EntitlementController
    @State private var proStore: ProStore
    // Der zusammengefasste Upload. Ein neuer Anlass ersetzt den wartenden, statt einen zweiten
    // Durchgang danebenzustellen.
    @State private var pendingPush: Task<Void, Never>?
    @State private var appleSignIn = AccountController()
    @State private var inviteMessage: String?

    private let shoppingSession = ShoppingSessionStore.shared

    private let healthProfileService = HealthProfileService()

    init() {
        let entitlement = EntitlementController()
        _entitlement = State(initialValue: entitlement)
        _proStore = State(initialValue: ProStore(entitlement: entitlement))
    }

    var body: some View {
        SettingsProvider { settings in
            TabView(selection: tabSelection(for: settings)) {
                Tab("Kalorien", systemImage: "flame.fill", value: AppTab.calories) {
                    ProGate(feature: .calories, accent: settings.theme.primaryAccent) {
                        CalorieView { itemID in
                            openShoppingList(scrollingTo: itemID)
                        }
                    }
                }

                Tab("Einkauf", systemImage: "cart.fill", value: AppTab.shopping) {
                    ShoppingListsHomeView(
                        isActive: selectedTab == .shopping,
                        scrollTargetItemID: $shoppingScrollTargetItemID,
                        pendingQuickAction: $pendingShoppingQuickAction
                    )
                }
                .badge(UnreadIndicators.dot(unreadIndicators.shoppingItems))

                Tab("Finanzen", systemImage: "eurosign.circle.fill", value: AppTab.finance) {
                    FinanceTab(
                        settings: settings,
                        isActive: selectedTab == .finance,
                        lock: financeLock,
                        requestsAddTransaction: gatedAddTransaction(for: settings),
                        requestedGroupID: $pendingFinanceGroupID
                    )
                }
                .badge(UnreadIndicators.dot(unreadIndicators.financeGroupTransactions))

                Tab("Einstellungen", systemImage: "gearshape.fill", value: AppTab.settings) {
                    SettingsView()
                }
            }
            .tabViewBottomAccessory(isEnabled: showsShoppingSessionAccessory) {
                if let listID = shoppingSession.activeListID {
                    ShoppingSessionAccessory(listID: listID, accent: settings.theme.primaryAccent) {
                        returnToShoppingSession(listID: listID)
                    }
                }
            }
            .preferredColorScheme(settings.appearance.colorScheme)
            .tint(settings.theme.primaryAccent)
            .appleSignInGate(controller: appleSignIn, accent: settings.theme.primaryAccent)
            .alert("Einladung", isPresented: Binding(get: { inviteMessage != nil }, set: { if !$0 { inviteMessage = nil } })) {
                Button("OK", role: .cancel) { }
            } message: {
                Text(inviteMessage ?? "")
            }
            // Es gibt genau einen Namen: `UserSettings.shareDisplayName`. Was Apple bei der
            // Anmeldung liefert, ist nur sein erster Wert -- und nur, solange nichts drinsteht.
            .onChange(of: appleSignIn.account, initial: true) { _, account in
                guard let name = account?.fullName,
                      !name.isEmpty,
                      (settings.shareDisplayName ?? "").trimmingCharacters(in: .whitespaces).isEmpty
                else { return }
                settings.shareDisplayName = name
                try? modelContext.save()
            }
            // Sofort nach dem Anmelden abgleichen: dabei faellt auf, wenn der lokale Bestand zu
            // einem anderen Konto gehoert -- sonst saehe man dessen Daten bis zum naechsten Takt.
            .onChange(of: appleSignIn.isSignedIn) { _, isSignedIn in
                guard isSignedIn else { return }
                Task {
                    await ShoppingSyncEngine.shared.syncIfPossible(in: modelContext)
                    await FinanceSyncEngine.shared.syncIfPossible(in: modelContext)
                await FinanceGroupSyncEngine.shared.syncIfPossible(in: modelContext)
                    await NutritionSyncEngine.shared.syncIfPossible(in: modelContext)
                    await entitlement.refresh()
                    await appleSignIn.refreshAccountDetails()
                    // Das Geraetetoken gehoert jetzt zu diesem Konto -- ohne diesen Schritt
                    // bekaeme der Vorige die Mitteilungen.
                    await PushRegistration.shared.syncIfPossible()
                }
            }
            // Vom Server herein: auf einem neuen Geraet steht lokal noch nichts, das Profil aber
            // kennt den Namen laengst.
            .onChange(of: appleSignIn.displayName) { _, name in
                guard let name, !name.isEmpty,
                      (settings.shareDisplayName ?? "").trimmingCharacters(in: .whitespaces).isEmpty
                else { return }
                settings.shareDisplayName = name
                try? modelContext.save()
            }
            // Und hinaus: wer den Namen im Profil aendert, aendert ihn ueberall.
            .onChange(of: settings.shareDisplayName) { _, name in
                guard let name = name?.trimmingCharacters(in: .whitespaces), !name.isEmpty else { return }
                Task { await appleSignIn.publishProfile(preferredName: name) }
            }
            .environment(financeLock)
            .environment(entitlement)
            .environment(proStore)
            .environment(appleSignIn)
            .environment(\.appTheme, settings.theme)
            .environment(\.measurementSystem, settings.measurementSystem)
            .environment(\.dateDisplayFormat, settings.dateDisplayFormat)
            .onChange(of: settings.measurementSystem, initial: true) { _, newSystem in
                MeasurementSystem.current = newSystem
            }
            .onChange(of: settings.dateDisplayFormat, initial: true) { _, newFormat in
                DateDisplayFormat.current = newFormat
            }
            .modifier(TabBadgeTint(
                theme: settings.theme,
                showsDots: unreadIndicators.shoppingItems > 0 || unreadIndicators.financeGroupTransactions > 0
            ))
            // Ein Beobachter fuer alle vier Werte: der Abzug in den `UserDefaults` ist das, woran
            // Abgleich und Erinnerungsplanung haengen, und geplante Termine stehen im System --
            // eine geaenderte Uhrzeit erreicht sie nur, wenn sie neu geplant werden.
            .onChange(of: settings.notificationPreferences, initial: true) { _, preferences in
                NotificationPreferences.current = preferences
                NotificationScheduler.scheduleRefresh(in: modelContext)
                // Der globale Schalter fuer neue Artikel steht am Geraetetoken: der Server
                // entscheidet, an wen er schickt, und ein Geraet, das erst beim Empfangen
                // schweigt, ist zu spaet.
                Task { await PushRegistration.shared.syncIfPossible() }
            }
            // Der Schnappschuss traegt den Berechtigungsstand mit. Er wird beim Start geschrieben,
            // **bevor** die Antwort des Servers da ist -- ohne diesen Beobachter zeigte das Widget
            // bis zum naechsten Anlass die Zahlen, die es nicht mehr zeigen darf.
            .onChange(of: entitlement.snapshot) { _, _ in
                YuTrackWidgetSnapshotWriter.refresh(in: modelContext)
            }
            .task {
                // Zuerst der Takt, dann alles andere: das Health-Auslesen darunter dauert, und ein
                // `.task` wird abgebrochen, sobald seine Ansicht verschwindet. Stand der Start am
                // Ende, lief der Abgleich danach gar nicht mehr von selbst.
                ShoppingSyncEngine.shared.startLiveUpdates(in: modelContext)
                ShoppingRecentlyDeleted.purgeExpired(in: modelContext)
                FinanceTrash.purgeExpired(in: modelContext)
                NutritionTrash.purgeExpired(in: modelContext)
                MainThreadCost.measure("Widget-Schnappschuss") {
                    YuTrackWidgetSnapshotWriter.refresh(in: modelContext)
                }
                unreadIndicators.refresh(in: modelContext)
                await entitlement.refresh()
                await proStore.resubmitUnfinished()
                await ShoppingSyncEngine.shared.syncIfPossible(in: modelContext)
                await FinanceSyncEngine.shared.syncIfPossible(in: modelContext)
                await FinanceGroupSyncEngine.shared.syncIfPossible(in: modelContext)
                await NutritionSyncEngine.shared.syncIfPossible(in: modelContext)
                await syncHealthDataIfPossible(settings: settings)
                await HealthExportService.shared.exportIfEnabled(in: modelContext, verifyingHealthContents: true)
                await appleSignIn.refreshAccountDetails()
            }
            // Jede Speicherung geht sofort hinaus. Der Takt weiter unten holt nur noch, was von
            // anderswo kam -- Hochladen an ihn zu haengen hiess, dass ein Essen, eine Buchung oder
            // ein Artikel bis zu acht Sekunden lang nur hier stand.
            //
            // **Zusammengefasst, nicht je Speicherung.** Ein Durchgang bildet Fingerabdruecke ueber
            // den gesamten oertlichen Bestand -- bei ein paar tausend Datensaetzen ist das nichts,
            // was zwischen zwei Tastendruecke gehoert. Beim Tippen in der Einkaufsliste speichert
            // die App mehrmals je Sekunde, und jeder dieser Durchgaenge lief bisher einzeln.
            // Eine kurze Ruhe fasst sie zusammen; kuerzer als das Auge, laenger als die Autosave.
            .onReceive(NotificationCenter.default.publisher(for: ModelContext.didSave)) { _ in
                pendingPush?.cancel()
                pendingPush = Task {
                    try? await Task.sleep(for: .milliseconds(350))
                    guard !Task.isCancelled else { return }
                    await ShoppingSyncEngine.shared.pushLocalChanges(in: modelContext)
                    await FinanceSyncEngine.shared.pushLocalChanges(in: modelContext)
                    await FinanceGroupSyncEngine.shared.pushLocalChanges(in: modelContext)
                    await NutritionSyncEngine.shared.pushLocalChanges(in: modelContext)
                }
            }
            // Der Rueckweg aus der Zuruecksetzen-Mail endet hier und nicht in den Einstellungen:
            // der Link kann die App in jedem Bereich oeffnen, und ohne diesen Schritt wuesste
            // niemand, dass jetzt ein neues Passwort faellig ist.
            .sheet(isPresented: Binding(
                get: { appleSignIn.requiresNewPassword },
                set: { if !$0 { appleSignIn.requiresNewPassword = false } }
            )) {
                NewPasswordSheet(controller: appleSignIn)
            }
            .onChange(of: scenePhase) { _, newPhase in
                if newPhase == .background {
                    // Im Hintergrund laeuft nichts weiter: ein Timer, der dort weiterliefe, wuerde
                    // vom System ohnehin angehalten und weckte beim Zurueckkommen nur Verwirrung.
                    ShoppingSyncEngine.shared.stopLiveUpdates()
                    financeLock.lock()
                    YuTrackWidgetSnapshotWriter.refresh(in: modelContext)
                    Task {
                        await HealthExportService.shared.exportIfEnabled(in: modelContext)
                        await FinanceSyncEngine.shared.syncIfPossible(in: modelContext)
                await FinanceGroupSyncEngine.shared.syncIfPossible(in: modelContext)
                        await NutritionSyncEngine.shared.syncIfPossible(in: modelContext)
                    }
                }
                guard newPhase == .active else { return }
                // Der Abgleich liefert Doppel auch dann, wenn die App schon laeuft -- beim Start
                // allein aufzuraeumen liesse sie bis zum naechsten Kaltstart stehen.
                MainThreadCost.measure("Kategorien aufraeumen") {
                    ShoppingDataMigrations.deduplicateCategories(in: modelContext)
                }
                ShoppingSyncEngine.shared.startLiveUpdates(in: modelContext)
                Task {
                    await ShoppingSyncEngine.shared.syncIfPossible(in: modelContext)
                    await FinanceSyncEngine.shared.syncIfPossible(in: modelContext)
                await FinanceGroupSyncEngine.shared.syncIfPossible(in: modelContext)
                    await NutritionSyncEngine.shared.syncIfPossible(in: modelContext)
                    await syncHealthDataIfPossible(settings: settings)
                    // Beim Wechsel in den Hintergrund bleibt der App oft keine Zeit mehr dafuer --
                    // der Weg nach vorn ist der verlaessliche.
                    await HealthExportService.shared.exportIfEnabled(in: modelContext)
                }
            }
            .onAppear {
                if selectedTab == nil {
                    selectedTab = startTab(for: settings)
                }
            }
            .onChange(of: selectedTab) { _, newTab in
                guard let newTab else { return }
                guard newTab != .settings else { return }
                lastUsedTabRaw = newTab.rawValue
            }
            .receiptCapture(incomingFile: gatedIncomingReceipt(for: settings))
            .onOpenURL { url in
                if url.isFileURL {
                    acceptIncomingReceipt(at: url)
                    return
                }
                guard url.scheme == "yutrack" else { return }
                if url.host == AuthCallback.host {
                    Task { await appleSignIn.handleAuthCallback(url) }
                    return
                }
                if url.host == "invite" {
                    selectedTab = .shopping
                    Task {
                        inviteMessage = await ShoppingInviteAcceptor.shared.accept(url, in: modelContext)
                            ?? String(localized: "Einladung angenommen. Die Liste erscheint gleich.")
                    }
                    return
                }
                if url.host == "group-invite" {
                    selectedTab = .finance
                    Task {
                        inviteMessage = await FinanceGroupInviteAcceptor.shared.accept(url, in: modelContext)
                            ?? String(localized: "Einladung angenommen. Die Gruppe steht unter Finanzen › Gruppen.")
                    }
                    return
                }
                switch url.host {
                case "shopping":
                    selectedTab = .shopping
                    pendingShoppingQuickAction = ShoppingQuickAction(url: url)
                case "calories":
                    selectedTab = .calories
                case "finance":
                    selectedTab = .finance
                    pendingFinanceAddTransaction = FinanceQuickAction(url: url) == .addTransaction
                    if let groupID = FinanceQuickAction.groupID(from: url) {
                        pendingFinanceGroupID = groupID
                    }
                default:
                    break
                }
            }
        }
    }

    private func tabSelection(for settings: UserSettings) -> Binding<AppTab> {
        Binding(
            get: { selectedTab ?? startTab(for: settings) },
            set: { selectedTab = $0 }
        )
    }

    // Wie `gatedIncomingReceipt`: das Sheet darf erst durch, wenn die Finanzen offen sind -- sonst
    // steht die Buchungsmaske ueber dem Sperrbildschirm.
    private func gatedAddTransaction(for settings: UserSettings) -> Binding<Bool> {
        Binding(
            get: {
                guard !settings.financeRequiresBiometrics || financeLock.isUnlocked else { return false }
                return pendingFinanceAddTransaction
            },
            set: { pendingFinanceAddTransaction = $0 }
        )
    }

    private func gatedIncomingReceipt(for settings: UserSettings) -> Binding<ReceiptFileRequest?> {
        Binding(
            get: {
                guard !settings.financeRequiresBiometrics || financeLock.isUnlocked else { return nil }
                return incomingReceipt
            },
            set: { incomingReceipt = $0 }
        )
    }

    // Ein laufender Einkauf ist der Grund, warum die App ueberhaupt wieder geoeffnet
    // wird -- er schlaegt deshalb die eingestellte Startseite.
    private func startTab(for settings: UserSettings) -> AppTab {
        if shoppingSession.isRunning { return .shopping }
        switch settings.startPage {
        case .last: return AppTab(rawValue: lastUsedTabRaw) ?? .shopping
        case .calories: return .calories
        case .shopping: return .shopping
        case .finance: return .finance
        }
    }

    private func acceptIncomingReceipt(at url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }

        guard let data = try? Data(contentsOf: url) else { return }

        selectedTab = .finance
        incomingReceipt = ReceiptFileRequest(
            data: data,
            fileName: url.lastPathComponent,
            typeIdentifier: UTType(filenameExtension: url.pathExtension)?.identifier ?? UTType.data.identifier
        )

        // Die Datei liegt als Kopie im Inbox-Ordner der App; die Bytes sind gelesen,
        // sonst sammeln sich dort mit jedem Import weitere Kopien an.
        if url.path(percentEncoded: false).contains("/Inbox/") {
            try? FileManager.default.removeItem(at: url)
        }
    }

    private var showsShoppingSessionAccessory: Bool {
        guard shoppingSession.isRunning else { return false }
        return !(selectedTab == .shopping && shoppingSession.visibleListID == shoppingSession.activeListID)
    }

    private func returnToShoppingSession(listID: UUID) {
        selectedTab = .shopping
        pendingShoppingQuickAction = ShoppingQuickAction(listID: listID, kind: nil)
    }

    private func openShoppingList(scrollingTo itemID: UUID) {
        shoppingScrollTargetItemID = itemID
        selectedTab = .shopping
    }

    private func syncHealthDataIfPossible(settings: UserSettings) async {
        guard !isSyncingHealth else { return }
        isSyncingHealth = true
        defer { isSyncingHealth = false }

        do {
            let imported = try await healthProfileService.importProfile()
            apply(imported, to: settings)
        } catch {
            // Auto-Sync bleibt still, damit fehlende HealthKit-Rechte die App nicht beim Start stoeren.
        }
    }

    // Bewusst geholt statt als `@Query` am Wurzel-View: der Bestand wird nur beim Abgleich mit
    // Health gebraucht, als Abfrage haenge er dagegen an der TabView und liesse sie bei jedem
    // neuen Gewichtseintrag neu auswerten.
    @MainActor
    private func apply(_ imported: ImportedHealthProfile, to settings: UserSettings) {
        let existingLogs = MainThreadCost.measure("Health-Import: Gewichte lesen") {
            (try? modelContext.fetch(
                FetchDescriptor<WeightLog>(sortBy: [SortDescriptor(\.date, order: .reverse)])
            )) ?? []
        }

        MainThreadCost.measure("Health-Import: Gewichte abgleichen (\(imported.weightSamples.count) Werte)") {
            _ = HealthDataSync.mergeWeightSamples(
                imported.weightSamples,
                into: modelContext,
                existingLogs: existingLogs
            )
        }

        // Nur schreiben, was anders ist: jede Zuweisung gilt als Aenderung, und eine Speicherung
        // der Einstellungen stoesst die iCloud-Spiegelung des alten Speichers an.
        if let height = imported.heightCentimeters, settings.heightCentimeters != height {
            settings.heightCentimeters = height
        }
        if let age = imported.ageYears, settings.ageYears != age {
            settings.ageYears = age
        }
        if let sex = imported.sex, settings.profileSex != sex.rawValue {
            settings.profileSex = sex.rawValue
        }
    }
}

// Zwei Schranken uebereinander, und die Reihenfolge ist keine Geschmacksfrage: die Pro-Schranke
// liegt **aussen**, sonst fragt die Finanzsperre nach Face ID, bevor ueberhaupt feststeht, dass
// der Bereich zu sehen ist.
//
// Als eigener View und nicht inline: `ContentView.body` steht mit der `TabView` schon dicht an
// der Grenze des Typecheckers, und eine weitere Verschachtelungsebene meldet er als "Cannot find
// X in scope" an voellig gesunden Stellen.
// Ohne Pro bleiben die Gruppen: wer eingeladen wird, macht dort kostenlos mit -- dieselbe Regel
// wie bei den Einkaufslisten. Die eigenen Finanzen dahinter sind der bezahlte Teil.
private struct FinanceTab: View {
    let settings: UserSettings
    let isActive: Bool
    let lock: FinanceLockController
    @Binding var requestsAddTransaction: Bool
    @Binding var requestedGroupID: UUID?

    @Environment(EntitlementController.self) private var entitlement
    @State private var groupsPath = NavigationPath()

    var body: some View {
        FinanceLockGate(
            isEnabled: settings.financeRequiresBiometrics,
            isActive: isActive,
            accent: settings.theme.primaryAccent,
            lock: lock
        ) {
            if entitlement.allows(.finance) {
                FinanceView(requestsAddTransaction: $requestsAddTransaction, requestedGroupID: $requestedGroupID)
            } else {
                NavigationStack(path: $groupsPath) {
                    FinanceGroupsView(showsProHint: true)
                        .navigationDestination(for: FinanceGroupDestination.self) { destination in
                            FinanceGroupDestinationView(destination: destination)
                        }
                }
                .onChange(of: requestedGroupID, initial: true) { _, groupID in
                    guard let groupID else { return }
                    requestedGroupID = nil
                    groupsPath = NavigationPath()
                    groupsPath.append(FinanceGroupDestination.group(groupID))
                }
            }
        }
    }
}

// Der Punkt am Reiter in der Akzentfarbe statt in Systemrot. SwiftUI kennt dafuer keinen
// Modifier; die Leiste ist UIKit. Der Erscheinungs-Proxy allein reichte nicht -- er gilt nur fuer
// Leisten, die danach entstehen, und die Leiste war beim ersten Setzen schon gebaut --, deshalb
// bekommen die Leisten in den offenen Fenstern die Farbe direkt. Die vorhandene Erscheinung wird
// dabei nur ergaenzt, nicht ersetzt: eine frische wuerde das Aussehen der Leiste mit umstellen.
// Beim Themenwechsel und immer, wenn ein Punkt erscheint: dann steht die Leiste sicher im
// Fenster, und die Plakette wird gerade erst gebaut. Einmal sofort, einmal einen Umlauf spaeter.
private struct TabBadgeTint: ViewModifier {
    let theme: AppTheme
    let showsDots: Bool

    func body(content: Content) -> some View {
        content
            .onChange(of: theme, initial: true) { _, _ in apply() }
            .onChange(of: showsDots) { _, _ in apply() }
    }

    private func apply() {
        let color = UIColor(theme.primaryAccent)
        TabBadgeAppearance.apply(color)
        DispatchQueue.main.async {
            TabBadgeAppearance.apply(color)
        }
    }
}

@MainActor
private enum TabBadgeAppearance {
    static func apply(_ color: UIColor) {
        UITabBarItem.appearance().badgeColor = color

        let windows = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
        for tabBar in windows.flatMap({ tabBars(in: $0) }) {
            tabBar.standardAppearance = tinted(tabBar.standardAppearance, color)
            if let scrollEdge = tabBar.scrollEdgeAppearance {
                tabBar.scrollEdgeAppearance = tinted(scrollEdge, color)
            }
            for item in tabBar.items ?? [] {
                item.badgeColor = color
            }
        }
    }

    private static func tinted(_ appearance: UITabBarAppearance, _ color: UIColor) -> UITabBarAppearance {
        let copy = appearance.copy()
        for layout in [copy.stackedLayoutAppearance, copy.inlineLayoutAppearance, copy.compactInlineLayoutAppearance] {
            for state in [layout.normal, layout.selected, layout.disabled, layout.focused] {
                state.badgeBackgroundColor = color
            }
        }
        return copy
    }

    private static func tabBars(in view: UIView) -> [UITabBar] {
        if let tabBar = view as? UITabBar { return [tabBar] }
        return view.subviews.flatMap { tabBars(in: $0) }
    }
}

private struct ShoppingSessionAccessory: View {
    @Query(sort: \ShoppingList.createdAt) private var lists: [ShoppingList]
    @Query private var allItems: [ShoppingListItem]

    let listID: UUID
    let accent: Color
    let onOpen: () -> Void

    private var list: ShoppingList? {
        lists.first { $0.id == listID }
    }

    private var items: [ShoppingListItem] {
        allItems.filter { $0.list?.id == listID && $0.deletedAt == nil }
    }

    var body: some View {
        Button(action: onOpen) {
            HStack(spacing: 10) {
                Image(systemName: "cart.fill")
                    .font(.system(size: 17))
                    .foregroundStyle(accent)

                VStack(alignment: .leading, spacing: 1) {
                    Text("Einkauf läuft")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .lineLimit(1)

                Spacer(minLength: 8)

                Image(systemName: "chevron.forward")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var subtitle: String {
        guard let list else { return String(localized: "Zurück zum Einkauf") }
        let done = items.filter(\.isCompleted).count
        return String(localized: "\(list.name) · \(done) von \(items.count) erledigt")
    }
}

private enum AppTab: String, Hashable {
    case calories
    case shopping
    case finance
    case settings
}

private enum AppStartDefaults {
    static let lastUsedTabKey = "lastUsedAppTab"
}
