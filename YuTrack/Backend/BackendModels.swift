import Foundation

// Die Uebertragungsform der geteilten Daten. Bewusst eigene Typen und **nicht** die `@Model`-
// Klassen: die Modelle folgen dem, was die Oberflaeche braucht, das Schema dem, was uebertragen
// wird. Wer beides zusammenlegt, kann keines von beiden mehr ohne das andere aendern.
nonisolated struct RemoteShoppingList: Codable, Equatable, Sendable, Identifiable {
    var id: UUID
    var ownerID: UUID
    var name: String
    var emoji: String?
    var layoutName: String?
    var categoryNames: [String]
    var financeGroupID: UUID? = nil
    var updatedAt: Date
    // Ein Grabstein statt einer geloeschten Zeile: ohne ihn erfaehrt ein Geraet nie, dass etwas
    // weg ist -- es kennt den Eintrag noch und legt ihn beim naechsten Senden wieder an.
    var deletedAt: Date?

    var isDeleted: Bool { deletedAt != nil }
}

nonisolated struct RemoteShoppingItem: Codable, Equatable, Sendable, Identifiable {
    var id: UUID
    var listID: UUID
    var name: String
    var quantity: Double
    var unit: String?
    var categoryName: String
    var isCompleted: Bool
    var sortOrder: Int
    var createdByUserID: UUID?
    var imagePath: String?
    var createdAt: Date
    var updatedAt: Date
    var deletedAt: Date?

    var isDeleted: Bool { deletedAt != nil }
}

nonisolated enum RemoteShoppingRole: String, Codable, Sendable, CaseIterable {
    case owner
    // Alles, was der Eigentuemer darf, ausser der Liste ihren Eigentuemer nehmen: einladen,
    // Mitglieder verwalten, Name, Symbol und Layout aendern. Loeschen bleibt beim Eigentuemer.
    case admin
    case editor
    case viewer

    var canEdit: Bool { self != .viewer }

    var canManageMembers: Bool { self == .owner || self == .admin }

    var displayName: String {
        switch self {
        case .owner: String(localized: "Eigentümer")
        case .admin: String(localized: "Admin")
        case .editor: String(localized: "Darf ändern")
        case .viewer: String(localized: "Darf nur lesen")
        }
    }
}

nonisolated struct RemoteShoppingMember: Codable, Equatable, Sendable {
    var listID: UUID
    var userID: UUID
    var role: RemoteShoppingRole
    var displayName: String?
    // Ob **diese Person** ueber neue Artikel dieser Liste etwas hoeren will. Der Schalter steht
    // hier und nicht am Geraet, weil der Server entscheidet, an wen er ueberhaupt schickt -- ein
    // Geraet, das dabei schweigt, ist zu spaet.
    var notifiesNewItems: Bool = true
}

// Ob die bezahlten Funktionen ueberhaupt erzwungen werden, und ob dieser Nutzer berechtigt ist.
// Beides in einer Antwort: zwei getrennte Abfragen waeren zwei Staende, die kurz auseinanderlaufen
// koennen -- und man saehe fuer einen Moment eine Schranke, die es nicht gibt.
nonisolated struct RemoteEntitlement: Equatable, Sendable {
    var isEnforced: Bool
    var isPro: Bool
    // Ob wirklich ein Abo laeuft -- **nicht** dasselbe wie `isPro`: solange nichts erzwungen wird,
    // ist jeder berechtigt, ohne deswegen ein Abo zu haben.
    var hasSubscription: Bool = false

    // Solange nichts anderes bekannt ist, ist alles offen. Ein Fehler beim Nachfragen darf nie
    // sperren: eine Schranke, die aus einem Netzfehler entsteht, nimmt dem Nutzer seine eigenen
    // Daten weg.
    static let unrestricted = RemoteEntitlement(isEnforced: false, isPro: true, hasSubscription: false)
}

// Was der Server zu einem eingereichten Kauf sagt. `isActive` heisst: laufend oder in der
// Kulanzfrist -- dieselbe Regel wie `is_pro_user`.
nonisolated struct RemoteSubscriptionState: Equatable, Sendable {
    var isActive: Bool
    var productID: String
    var expiresAt: Date?
}

// Plaetze fuer Personen ohne Pro in einer Liste oder Gruppe: je Mitglied mit Pro drei. Nur
// Zahlen -- wer davon Pro hat, geht die anderen nichts an.
nonisolated struct RemoteSeatStatus: Codable, Equatable, Sendable {
    enum Kind: String, Codable, Sendable {
        case list
        case group
    }

    var kind: Kind
    var id: UUID
    var proMembers: Int
    var taken: Int
    var capacity: Int

    var isOverCapacity: Bool { taken > capacity }
    var freeSeats: Int { max(0, capacity - taken) }
}

// Kennung und Zeitstempel einer Zeile -- alles, was die Frage "hat sich dort etwas getan?"
// braucht, und ein Bruchteil dessen, was die Zeile selbst wiegt.
nonisolated struct RemoteRowStamp: Codable, Hashable, Sendable {
    var id: UUID
    var updatedAt: Date
}

// Was ein Geraet braucht, um erreichbar zu sein. Die Umgebung reist mit, weil ein Token nur in
// der gilt, in der es entstanden ist: aus Xcode ist es die Sandbox, aus TestFlight die Produktion.
nonisolated struct RemotePushToken: Codable, Equatable, Sendable {
    var token: String
    var environment: String
    var locale: String
    var shoppingItemsEnabled: Bool
    var mentionsEnabled: Bool = true
}

nonisolated struct RemoteProfile: Codable, Equatable, Sendable {
    var userID: UUID
    // Echter Name oder ausgedachter -- er muss nicht eindeutig sein. Wer eingeladen wird, kommt
    // ueber einen Link herein, nicht ueber einen Namen; damit braucht es keine Eindeutigkeit und
    // keine Verfuegbarkeitspruefung.
    var displayName: String?
    var avatarColorSlot: Int?
    var avatarPath: String?
    // Vom Server, bei jeder Aenderung der Zeile neu: sagt, ob ein Bild noch einmal zu holen
    // ist -- der Pfad bleibt bei einem neuen Bild derselbe.
    var updatedAt: Date? = nil
}

nonisolated struct ShoppingInvite: Codable, Equatable, Sendable {
    var code: String
    var listID: UUID
    var role: RemoteShoppingRole
    var expiresAt: Date

    // Ein eigenes Schema und keine Web-Adresse: fuer einen Link, den auch ein Browser oeffnen
    // kann, braeuchte es eine hinterlegte Domain (Associated Domains). Solange es die nicht gibt,
    // waere eine https-Adresse ein Link, der ins Leere fuehrt.
    var url: URL? {
        var components = URLComponents()
        components.scheme = "yutrack"
        components.host = "invite"
        components.queryItems = [URLQueryItem(name: "code", value: code)]
        return components.url
    }
}

nonisolated struct RemoteSession: Codable, Equatable, Sendable {
    var userID: UUID
    var accessToken: String
    var refreshToken: String
    var expiresAt: Date

    // Etwas Vorlauf, damit ein Zugriff nicht genau in dem Moment losgeht, in dem das Token
    // ablaeuft -- die Antwort waere dann eine Abfuhr statt der Daten.
    func isExpired(at date: Date = Date(), leeway: TimeInterval = 60) -> Bool {
        expiresAt.addingTimeInterval(-leeway) <= date
    }
}

// Eine Registrierung endet nicht zwangslaeufig angemeldet: steht die Mailbestaetigung an, gibt es
// noch keine Sitzung. Das ist kein Fehler, sondern ein zweiter Zustand -- wer ihn als Fehler
// behandelt, meldet dem Nutzer einen Absturz, obwohl sein Konto angelegt wurde.
nonisolated enum SignUpOutcome: Equatable, Sendable {
    case signedIn(RemoteSession)
    case confirmationRequired
}

nonisolated enum BackendError: LocalizedError, Equatable {
    case notConfigured
    case notSignedIn
    case unauthorized
    case forbidden(String?)
    case rateLimited
    case server(status: Int, message: String?)
    case transport(String)
    case decoding(String)

    var errorDescription: String? {
        switch self {
        case .notConfigured:
            String(localized: "Für dieses Gerät ist kein Server hinterlegt.")
        case .notSignedIn:
            String(localized: "Dafür musst du angemeldet sein.")
        case .unauthorized:
            String(localized: "Die Anmeldung ist abgelaufen. Melde dich erneut an.")
        case let .forbidden(message):
            message ?? String(localized: "Dafür fehlt dir die Berechtigung.")
        case .rateLimited:
            String(localized: "Zu viele Versuche in kurzer Zeit. Warte ein paar Minuten und versuch es dann noch einmal.")
        case let .server(status, message):
            message ?? String(format: String(localized: "Der Server hat mit %lld geantwortet."), status)
        case let .transport(message):
            message
        case let .decoding(message):
            String(format: String(localized: "Die Antwort des Servers passte nicht: %@"), message)
        }
    }
}

// Was der Server ueber das angemeldete Konto weiss. Die Mail steht hier und nicht nur im
// Schluesselbund: bei einer Anmeldung mit Apple ist es die Weiterleitungsadresse, und welche das
// ist, weiss allein der Server. `providers` sagt, womit man sich anmeldet -- ein Konto ohne
// Passwort bekommt gar nicht erst einen Weg angeboten, eines zu aendern.
nonisolated struct RemoteAccountUser: Equatable, Sendable {
    var id: UUID
    var email: String?
    var providers: Set<String>
    // Ein Konto ohne Identitaet -- beigetreten, ohne sich anzumelden.
    var isAnonymous: Bool = false

    var hasPassword: Bool { providers.contains("email") }
}
