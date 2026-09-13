import SwiftUI
import SwiftData

struct SettingsProvider<Content: View>: View {
    @Query(filter: #Predicate<UserSettings> { $0.id == "singleton" }) private var settings: [UserSettings]
    @Environment(\.modelContext) private var modelContext
    
    let content: (UserSettings) -> Content
    
    init(@ViewBuilder content: @escaping (UserSettings) -> Content) {
        self.content = content
    }
    
    var body: some View {
        let _ = MainThreadHangWatch.note("SettingsProvider.body")
        if let first = settings.first {
            content(first)
        } else {
            Color.clear
                .onAppear {
                    let newSettings = UserSettings()
                    modelContext.insert(newSettings)
                }
        }
    }
}
