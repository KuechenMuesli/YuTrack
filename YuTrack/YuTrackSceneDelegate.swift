import CloudKit
import UIKit

// Eine angenommene iCloud-Freigabe erreicht die App ausschliesslich ueber den Scene-Delegate:
// implementiert ihn keiner, ruft iOS die gleichnamige Methode am App-Delegate gar nicht erst
// auf. SwiftUI setzt selbst keinen -- deshalb haengt er hier an der Scene-Konfiguration.
final class YuTrackSceneDelegate: NSObject, UIWindowSceneDelegate {
    var window: UIWindow?

    func scene(
        _ scene: UIScene,
        willConnectTo session: UISceneSession,
        options connectionOptions: UIScene.ConnectionOptions
    ) {
        if let metadata = connectionOptions.cloudKitShareMetadata {
            Task { @MainActor in
                await ShoppingShareCoordinator.accept(metadata)
            }
        }
    }

    func windowScene(
        _ windowScene: UIWindowScene,
        userDidAcceptCloudKitShareWith cloudKitShareMetadata: CKShare.Metadata
    ) {
        Task { @MainActor in
            await ShoppingShareCoordinator.accept(cloudKitShareMetadata)
        }
    }
}
