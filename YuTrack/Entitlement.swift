import Foundation
import Observation
import SwiftUI

// Was bezahlt ist. Die Einkaufsliste steht bewusst **nicht** darin: sie ist der kostenlose Teil,
// und zwar ganz -- abhaken, hinzufuegen, umsortieren. Bezahlt ist an ihr allein das **Anlegen**
// einer eigenen Liste; wer eingeladen wird, macht ohne Konto und ohne Abo mit.
nonisolated enum PaidFeature: String, CaseIterable, Identifiable, Sendable {
    case calories
    case finance
    case ownShoppingLists

    var id: String { rawValue }

    var title: LocalizedStringResource {
        switch self {
        case .calories: "Kalorien und Makros"
        case .finance: "Finanzen"
        case .ownShoppingLists: "Eigene Einkaufslisten"
        }
    }

    var explanation: LocalizedStringResource {
        switch self {
        case .calories: "Essen tracken, Ziele berechnen, Gewicht und Rezepte."
        case .finance: "Buchungen, Budgets, Belege und Auswertungen."
        case .ownShoppingLists: "Eigene Listen anlegen und andere dazu einladen."
        }
    }

    var systemImage: String {
        switch self {
        case .calories: "flame.fill"
        case .finance: "eurosign.circle.fill"
        case .ownShoppingLists: "cart.fill"
        }
    }
}

// Die eine Stelle, die beantwortet, ob jemand die bezahlten Funktionen benutzen darf.
//
// Zwei Dinge daran sind wichtiger als der Rest:
//
//   * **Im Zweifel offen.** Der Anfangswert ist "berechtigt", und ein misslungener Ruf zum Server
//     aendert daran nichts. Eine Schranke, die aus einem Netzfehler entsteht, nimmt dem Nutzer
//     seine eigenen Daten weg -- und zwar genau dann, wenn er ohnehin schon ein Problem hat.
//   * **Erzwungen wird erst, wenn es etwas zu kaufen gibt.** Solange `isEnforced` falsch ist --
//     und das entscheidet der Server, nicht die App --, ist jeder berechtigt. Die Schranken
//     stehen trotzdem schon im Code, damit sie nicht nachtraeglich in jede Ansicht eingefaedelt
//     werden muessen.
@MainActor
@Observable
final class EntitlementController {
    private(set) var isEnforced = false
    private(set) var hasSubscription = true

    private let backend: BackendEnvironment
    private var isRefreshing = false

    init(backend: BackendEnvironment = .shared) {
        self.backend = backend
    }

    var isPro: Bool {
        #if DEBUG
        if previewsFreeAccount { return false }
        #endif
        return !isEnforced || hasSubscription
    }

    func allows(_ feature: PaidFeature) -> Bool {
        isPro
    }

    // Ob ueberhaupt von "Pro" die Rede sein soll. Solange nichts erzwungen wird, waere jeder
    // Hinweis darauf eine Werbung fuer etwas, das es nicht gibt.
    var showsUpgradePaths: Bool {
        #if DEBUG
        if previewsFreeAccount { return true }
        #endif
        return isEnforced
    }

    func refresh() async {
        guard backend.isConfigured, !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }

        guard let entitlement = try? await backend.entitlements.entitlement() else { return }
        isEnforced = entitlement.isEnforced
        hasSubscription = entitlement.isPro
    }

    #if DEBUG
    // Nur zum Ansehen: wie sieht die App aus, solange niemand bezahlt hat? Ohne diesen Schalter
    // liesse sich das erst pruefen, wenn die Schranke fuer alle scharf ist -- also genau dann,
    // wenn ein Fehler darin am teuersten waere.
    private static let previewKey = "previewsFreeAccount"

    var previewsFreeAccount: Bool {
        get {
            access(keyPath: \.previewsFreeAccount)
            return UserDefaults.standard.bool(forKey: Self.previewKey)
        }
        set {
            withMutation(keyPath: \.previewsFreeAccount) {
                UserDefaults.standard.set(newValue, forKey: Self.previewKey)
            }
        }
    }
    #endif
}
