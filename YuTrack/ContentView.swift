import SwiftData
import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase
    @Query(sort: \WeightLog.date, order: .reverse) private var weightLogs: [WeightLog]

    @State private var selectedTab: AppTab = .shopping
    @State private var shoppingScrollTargetItemID: UUID?
    @State private var isSyncingHealth = false
    @State private var incomingReceipt: ReceiptFileRequest?
    @State private var showingReceiptPrompt = false

    private let healthProfileService = HealthProfileService()

    var body: some View {
        SettingsProvider { settings in
            TabView(selection: $selectedTab) {
                CalorieView { itemID in
                    openShoppingList(scrollingTo: itemID)
                }
                .tabItem {
                    Label("Kalorien", systemImage: "flame.fill")
                }
                .tag(AppTab.calories)

                ShoppingListsHomeView(scrollTargetItemID: $shoppingScrollTargetItemID)
                    .tabItem {
                        Label("Einkauf", systemImage: "cart.fill")
                    }
                    .tag(AppTab.shopping)

                FinanceView()
                    .tabItem {
                        Label("Finanzen", systemImage: "eurosign.circle.fill")
                    }
                    .tag(AppTab.finance)

                SettingsView()
                    .tabItem {
                        Label("Einstellungen", systemImage: "gear")
                    }
                    .tag(AppTab.settings)
            }
            .preferredColorScheme(settings.appearance.colorScheme)
            .tint(settings.theme.primaryAccent)
            .task {
                await syncHealthDataIfPossible(settings: settings)
            }
            .onChange(of: scenePhase) { _, newPhase in
                guard newPhase == .active else { return }
                acceptSharedReceipts()
                Task {
                    await syncHealthDataIfPossible(settings: settings)
                }
            }
            .receiptCapture(isPresented: $showingReceiptPrompt, incomingFile: $incomingReceipt)
            .onOpenURL { url in
                if url.isFileURL {
                    acceptIncomingReceipt(at: url)
                    return
                }
                guard url.scheme == "yutrack" else { return }
                switch url.host {
                case "shopping":
                    selectedTab = .shopping
                case "receipt":
                    acceptSharedReceipts()
                default:
                    break
                }
            }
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

    // Aus dem Teilen-Blatt uebergebene Belege liegen im geteilten Container. Es wird immer nur
    // der aelteste angeboten -- der Import-Flow fuehrt durch genau eine Buchung.
    private func acceptSharedReceipts() {
        guard incomingReceipt == nil else { return }

        let pending = SharedReceiptInbox.pendingFiles()
        guard let next = pending.first else { return }

        defer { SharedReceiptInbox.remove(next) }
        guard let data = try? Data(contentsOf: next) else { return }

        selectedTab = .finance
        incomingReceipt = ReceiptFileRequest(
            data: data,
            fileName: SharedReceiptInbox.displayName(for: next),
            typeIdentifier: SharedReceiptInbox.typeIdentifier(for: next)
        )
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

    @MainActor
    private func apply(_ imported: ImportedHealthProfile, to settings: UserSettings) {
        _ = HealthDataSync.mergeWeightSamples(
            imported.weightSamples,
            into: modelContext,
            existingLogs: weightLogs
        )

        if let height = imported.heightCentimeters {
            settings.heightCentimeters = height
        }
        if let age = imported.ageYears {
            settings.ageYears = age
        }
        if let sex = imported.sex {
            settings.profileSex = sex.rawValue
        }
    }
}

private enum AppTab: Hashable {
    case calories
    case shopping
    case finance
    case settings
}
