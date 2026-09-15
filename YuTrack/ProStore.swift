import Foundation
import Observation
import StoreKit

// Die Produkte, wie sie in App Store Connect angelegt sind. Eine Abo-Gruppe, zwei Laufzeiten.
nonisolated enum ProProduct: String, CaseIterable, Sendable {
    case monthly = "yutrack.pro.monthly"
    case yearly = "yutrack.pro.yearly"

    static var identifiers: [String] { allCases.map(\.rawValue) }
}

// Der Weg vom Kauf zum Server. StoreKit prueft den Kauf auf dem Geraet, der Server prueft ihn
// noch einmal gegen Apples Signatur und schreibt erst dann den Stand in `subscriptions` --
// die App darf dort nichts schreiben, und `EntitlementController` liest danach einfach nach.
//
// `finish()` kommt **nach** der Antwort des Servers. Ein Kauf, den der Server nie gesehen hat,
// bleibt so offen und kommt beim naechsten Start ueber `Transaction.unfinished` wieder -- ohne
// diese Reihenfolge waere ein bezahlter Kauf bei einem Netzfehler einfach weg.
@MainActor
@Observable
final class ProStore {
    enum Activity: Equatable {
        case idle
        case loading
        case purchasing(String)
        case restoring
    }

    private(set) var products: [Product] = []
    private(set) var activity: Activity = .idle
    private(set) var loadFailed = false
    private(set) var loadFailure: String?
    private(set) var message: String?

    private let backend: BackendEnvironment
    private let entitlement: EntitlementController
    private var updates: Task<Void, Never>?

    init(entitlement: EntitlementController, backend: BackendEnvironment = .shared) {
        self.entitlement = entitlement
        self.backend = backend
        updates = Task { [weak self] in
            for await result in StoreKit.Transaction.updates {
                await self?.accept(result, reportingFailure: false)
            }
        }
    }

    var isBusy: Bool { activity != .idle }

    func loadProducts(force: Bool = false) async {
        guard force || (products.isEmpty && !loadFailed), activity != .loading else { return }
        activity = .loading
        defer { activity = .idle }
        do {
            products = try await Product.products(for: ProProduct.identifiers).sorted { $0.price < $1.price }
            loadFailed = products.isEmpty
            loadFailure = loadFailed ? String(localized: "Der App Store kennt die Produkte noch nicht.") : nil
        } catch {
            loadFailed = true
            loadFailure = error.localizedDescription
        }
    }

    // Der Kauf selbst laeuft ueber die SwiftUI-Aktion `purchase`, die das Blatt mitbringt --
    // sie weiss, in welcher Szene Apples Bestaetigung erscheinen soll. Hier steht, was davor
    // und danach passiert.
    func purchase(
        _ product: Product,
        using perform: (Set<Product.PurchaseOption>) async throws -> Product.PurchaseResult
    ) async {
        guard activity == .idle else { return }
        activity = .purchasing(product.id)
        defer { activity = .idle }
        message = nil

        do {
            let result = try await perform(await purchaseOptions())
            switch result {
            case .success(let verification):
                await accept(verification, reportingFailure: true)
            case .pending:
                message = String(localized: "Der Kauf wartet auf eine Freigabe. Sobald sie da ist, wird Pro freigeschaltet.")
            case .userCancelled:
                break
            @unknown default:
                break
            }
        } catch {
            message = Self.describe(error)
        }
    }

    func restore() async {
        guard activity == .idle else { return }
        activity = .restoring
        defer { activity = .idle }
        message = nil

        try? await AppStore.sync()

        var found = false
        for await result in StoreKit.Transaction.currentEntitlements {
            found = true
            guard await accept(result, reportingFailure: true) else { return }
        }

        if !found {
            message = String(localized: "Für diese Apple-ID wurde kein Kauf gefunden.")
        } else if entitlement.hasSubscription {
            message = String(localized: "Käufe wiederhergestellt.")
        }
    }

    func resubmitUnfinished() async {
        for await result in StoreKit.Transaction.unfinished {
            await accept(result, reportingFailure: false)
        }
    }

    // Die Nutzerkennung reist als `appAccountToken` mit dem Kauf. Daran erkennt der Server bei
    // jeder spaeteren Nachricht von Apple, wem das Abo gehoert -- auch ohne dass die App laeuft.
    private func purchaseOptions() async -> Set<Product.PurchaseOption> {
        guard let userID = try? await backend.sessions?.currentUserID() else { return [] }
        return [.appAccountToken(userID)]
    }

    @discardableResult
    private func accept(_ result: VerificationResult<StoreKit.Transaction>, reportingFailure: Bool) async -> Bool {
        switch result {
        case .verified(let transaction):
            do {
                _ = try await backend.entitlements.submit(signedTransaction: result.jwsRepresentation)
                await transaction.finish()
                await entitlement.refresh()
                return true
            } catch {
                if reportingFailure { message = Self.describe(error) }
                print("[YuTrack] Kauf nicht eingereicht: \(Self.describe(error))")
                return false
            }
        case .unverified(_, let error):
            if reportingFailure { message = Self.describe(error) }
            return false
        }
    }

    private static func describe(_ error: Error) -> String {
        if let backendError = error as? BackendError, let description = backendError.errorDescription {
            return description
        }
        return error.localizedDescription
    }
}
