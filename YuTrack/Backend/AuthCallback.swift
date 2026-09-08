import Foundation

// Der Bestaetigungslink aus der Mail fuehrt ueber Supabase zurueck in die App und traegt die
// fertige Sitzung **im Fragment** -- also hinter dem `#`. Das ist Absicht: ein Fragment wird vom
// Browser nie an einen Server geschickt, die Token bleiben auf dem Geraet.
nonisolated enum AuthCallback {
    static let scheme = "yutrack"
    static let host = "auth-callback"

    static var redirectURL: String { "\(scheme)://\(host)" }

    enum Kind: String {
        case signup
        case recovery
        case magiclink
        case invite
        case other

        init(rawValue: String) {
            switch rawValue {
            case "signup": self = .signup
            case "recovery": self = .recovery
            case "magiclink": self = .magiclink
            case "invite": self = .invite
            default: self = .other
            }
        }
    }

    struct Result: Equatable {
        var session: RemoteSession?
        var kind: Kind
        var errorDescription: String?
    }

    static func parse(_ url: URL, now: Date = Date()) -> Result? {
        guard url.scheme == scheme, url.host == host else { return nil }

        // Ein abgelaufener Link kommt ebenfalls hier an, nur mit `error_description` statt Token.
        let values = fragmentValues(of: url).merging(queryValues(of: url)) { fragment, _ in fragment }
        let kind = Kind(rawValue: values["type"] ?? "")

        if let error = values["error_description"] ?? values["error"] {
            return Result(session: nil, kind: kind, errorDescription: error)
        }

        guard let accessToken = values["access_token"],
              let refreshToken = values["refresh_token"],
              let userID = subject(ofJWT: accessToken)
        else {
            return Result(session: nil, kind: kind, errorDescription: nil)
        }

        let lifetime = Double(values["expires_in"] ?? "") ?? 3600
        return Result(
            session: RemoteSession(
                userID: userID,
                accessToken: accessToken,
                refreshToken: refreshToken,
                expiresAt: now.addingTimeInterval(lifetime)
            ),
            kind: kind,
            errorDescription: nil
        )
    }

    // Die Nutzerkennung steht nur im Token selbst. Gelesen wird sie, **nicht** geprueft -- die
    // Pruefung macht der Server bei jedem Zugriff; hier waere sie Theater ohne Schluessel.
    static func subject(ofJWT token: String) -> UUID? {
        let parts = token.split(separator: ".")
        guard parts.count == 3, let payload = base64URLDecode(String(parts[1])) else { return nil }
        guard let object = try? JSONSerialization.jsonObject(with: payload) as? [String: Any],
              let subject = object["sub"] as? String
        else { return nil }
        return UUID(uuidString: subject)
    }

    private static func base64URLDecode(_ text: String) -> Data? {
        var value = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while value.count % 4 != 0 { value.append("=") }
        return Data(base64Encoded: value)
    }

    private static func fragmentValues(of url: URL) -> [String: String] {
        guard let fragment = URLComponents(url: url, resolvingAgainstBaseURL: false)?.fragment else { return [:] }
        var components = URLComponents()
        components.query = fragment
        return Dictionary(
            (components.queryItems ?? []).compactMap { item in item.value.map { (item.name, $0) } },
            uniquingKeysWith: { first, _ in first }
        )
    }

    private static func queryValues(of url: URL) -> [String: String] {
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        return Dictionary(
            items.compactMap { item in item.value.map { (item.name, $0) } },
            uniquingKeysWith: { first, _ in first }
        )
    }
}
