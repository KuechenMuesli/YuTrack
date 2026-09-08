import Foundation

// Apple gibt Namen und Mail **nur bei der allerersten Anmeldung** heraus. Wer sie dort nicht
// wegschreibt, bekommt sie nie wieder -- auch nicht bei einer erneuten Anmeldung mit derselben
// Apple-ID. Deshalb landen sie sofort im Schluesselbund und nicht nur im Speicher.
nonisolated struct AppleAccount: Codable, Equatable, Sendable {
    let userIdentifier: String
    var fullName: String?
    var email: String?

    var displayName: String {
        if let fullName, !fullName.isEmpty { return fullName }
        if let email, !email.isEmpty { return email }
        return String(localized: "Angemeldet")
    }
}

nonisolated enum AppleAccountName {
    // `PersonNameComponentsFormatter` liefert fuer leere Bestandteile einen leeren String, nicht
    // `nil` -- ungeprueft stuende dann ein leerer Name in der Anzeige.
    static func display(from components: PersonNameComponents?) -> String? {
        guard let components else { return nil }
        let formatter = PersonNameComponentsFormatter()
        formatter.style = .default
        let name = formatter.string(from: components).trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? nil : name
    }

    // Apple schickt Namen und Mail nur beim ersten Mal. Ein spaeterer Anmeldevorgang ohne diese
    // Angaben darf den gemerkten Stand deshalb nicht loeschen.
    static func merged(existing: AppleAccount?, userIdentifier: String, fullName: String?, email: String?) -> AppleAccount {
        guard let existing, existing.userIdentifier == userIdentifier else {
            return AppleAccount(userIdentifier: userIdentifier, fullName: fullName, email: email)
        }
        return AppleAccount(
            userIdentifier: userIdentifier,
            fullName: fullName ?? existing.fullName,
            email: email ?? existing.email
        )
    }
}

// Im Schluesselbund und nicht in SwiftData: das Konto gehoert zum Geraet, nicht zu den Daten --
// ueber CloudKit gespiegelt haette es auf einem zweiten Geraet eine Anmeldung vorgetaeuscht, die
// dort nie stattgefunden hat.
nonisolated enum AppleAccountStore {
    private static let service = "de.paul-simon.YuTrack.appleAccount"
    private static let account = "current"

    static func load() -> AppleAccount? {
        var query = baseQuery()
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data
        else { return nil }

        return try? JSONDecoder().decode(AppleAccount.self, from: data)
    }

    static func save(_ value: AppleAccount) {
        guard let data = try? JSONEncoder().encode(value) else { return }

        let query = baseQuery()
        let attributes: [String: Any] = [kSecValueData as String: data]

        if SecItemUpdate(query as CFDictionary, attributes as CFDictionary) == errSecItemNotFound {
            var insert = query
            insert[kSecValueData as String] = data
            insert[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            SecItemAdd(insert as CFDictionary, nil)
        }
    }

    static func clear() {
        SecItemDelete(baseQuery() as CFDictionary)
    }

    private static func baseQuery() -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
    }
}
