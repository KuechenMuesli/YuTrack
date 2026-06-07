import SwiftData
import SwiftUI

struct ContentView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase
    @Query(sort: \WeightLog.date, order: .reverse) private var weightLogs: [WeightLog]

    @AppStorage("heightCentimeters") private var heightCentimeters: Double = 0
    @AppStorage("ageYears") private var ageYears: Int = 0
    @AppStorage("profileSex") private var profileSex: String = ProfileSex.other.rawValue

    @State private var selectedTab: AppTab = .calories
    @State private var shoppingScrollTargetItemID: UUID?
    @State private var isSyncingHealth = false

    private let healthProfileService = HealthProfileService()

    var body: some View {
        TabView(selection: $selectedTab) {
            CalorieView { itemID in
                openShoppingList(scrollingTo: itemID)
            }
            .tabItem {
                Label("Kalorien", systemImage: "flame.fill")
            }
            .tag(AppTab.calories)

            ShoppingListView(scrollTargetItemID: $shoppingScrollTargetItemID)
                .tabItem {
                    Label("Einkauf", systemImage: "cart.fill")
                }
                .tag(AppTab.shopping)

            SettingsView()
                .tabItem {
                    Label("Einstellungen", systemImage: "gear")
                }
                .tag(AppTab.settings)
        }
        .task {
            await syncHealthDataIfPossible()
        }
        .onChange(of: scenePhase) { _, newPhase in
            guard newPhase == .active else { return }
            Task {
                await syncHealthDataIfPossible()
            }
        }
        .onOpenURL { url in
            guard url.scheme == "yutrack", url.host == "shopping" else { return }
            selectedTab = .shopping
        }
    }

    private func openShoppingList(scrollingTo itemID: UUID) {
        shoppingScrollTargetItemID = itemID
        selectedTab = .shopping
    }

    private func syncHealthDataIfPossible() async {
        guard !isSyncingHealth else { return }
        isSyncingHealth = true
        defer { isSyncingHealth = false }

        do {
            let imported = try await healthProfileService.importProfile()
            apply(imported)
        } catch {
            // Auto-Sync bleibt still, damit fehlende HealthKit-Rechte die App nicht beim Start stoeren.
        }
    }

    @MainActor
    private func apply(_ imported: ImportedHealthProfile) {
        _ = HealthDataSync.mergeWeightSamples(
            imported.weightSamples,
            into: modelContext,
            existingLogs: weightLogs
        )

        if let height = imported.heightCentimeters {
            heightCentimeters = height
        }
        if let age = imported.ageYears {
            ageYears = age
        }
        if let sex = imported.sex {
            profileSex = sex.rawValue
        }
    }
}

private enum AppTab: Hashable {
    case calories
    case shopping
    case settings
}
