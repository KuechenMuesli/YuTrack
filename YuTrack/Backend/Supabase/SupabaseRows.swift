import Foundation

// Die Spaltennamen des Servers bleiben in diesem Ordner. Die App kennt nur `RemoteShoppingList`
// und Konsorten -- wer den Dienst wechselt, schreibt diese Umsetzung neu und sonst nichts.
nonisolated struct SupabaseShoppingListRow: Codable, Equatable, Sendable {
    var id: UUID
    var owner_id: UUID
    var name: String
    var emoji: String?
    var layout_name: String?
    var category_names: [String]
    var finance_group_id: UUID?
    var updated_at: Date?
    // Berechnete Spalte, nur beim Lesen dabei -- deshalb optional und beim Senden nicht kodiert.
    var owner_is_pro: Bool?
    var deleted_at: Date?

    init(_ list: RemoteShoppingList) {
        id = list.id
        owner_id = list.ownerID
        name = list.name
        emoji = list.emoji
        layout_name = list.layoutName
        category_names = list.categoryNames
        finance_group_id = list.financeGroupID
        // Beim Senden bewusst weggelassen: den Zeitstempel setzt der Server, sonst entscheidet
        // eine falsch gestellte Geraeteuhr, wessen Aenderung gewinnt.
        updated_at = nil
        owner_is_pro = nil
        deleted_at = list.deletedAt
    }

    // Von Hand kodiert, und zwar mit `encode` statt `encodeIfPresent`: Swift laesst `nil`-Felder
    // sonst weg, und ein Upsert aendert keine Spalte, die er nicht bekommt -- ein einmal gesetzter
    // Wert liesse sich nie wieder leeren. `updated_at` fehlt dagegen absichtlich: das setzt der
    // Server, und `null` verstiesse gegen die Bedingung der Spalte.
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(owner_id, forKey: .owner_id)
        try container.encode(name, forKey: .name)
        try container.encode(emoji, forKey: .emoji)
        try container.encode(layout_name, forKey: .layout_name)
        try container.encode(category_names, forKey: .category_names)
        try container.encode(finance_group_id, forKey: .finance_group_id)
        try container.encode(deleted_at, forKey: .deleted_at)
    }

    var remote: RemoteShoppingList {
        RemoteShoppingList(
            id: id,
            ownerID: owner_id,
            name: name,
            emoji: emoji,
            layoutName: layout_name,
            categoryNames: category_names,
            financeGroupID: finance_group_id,
            updatedAt: updated_at ?? Date.distantPast,
            ownerIsPro: owner_is_pro ?? true,
            deletedAt: deleted_at
        )
    }
}

nonisolated struct SupabaseShoppingItemRow: Codable, Equatable, Sendable {
    var id: UUID
    var list_id: UUID
    var name: String
    var quantity: Double
    var unit: String?
    var category_name: String
    var is_completed: Bool
    var sort_order: Int
    var created_by: UUID?
    var image_path: String?
    var created_at: Date?
    var updated_at: Date?
    var deleted_at: Date?

    init(_ item: RemoteShoppingItem) {
        id = item.id
        list_id = item.listID
        name = item.name
        quantity = item.quantity
        unit = item.unit
        category_name = item.categoryName
        is_completed = item.isCompleted
        sort_order = item.sortOrder
        created_by = item.createdByUserID
        image_path = item.imagePath
        created_at = item.createdAt
        updated_at = nil
        deleted_at = item.deletedAt
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(list_id, forKey: .list_id)
        try container.encode(name, forKey: .name)
        try container.encode(quantity, forKey: .quantity)
        try container.encode(unit, forKey: .unit)
        try container.encode(category_name, forKey: .category_name)
        try container.encode(is_completed, forKey: .is_completed)
        try container.encode(sort_order, forKey: .sort_order)
        try container.encode(created_by, forKey: .created_by)
        try container.encode(image_path, forKey: .image_path)
        try container.encode(created_at, forKey: .created_at)
        try container.encode(deleted_at, forKey: .deleted_at)
    }

    var remote: RemoteShoppingItem {
        RemoteShoppingItem(
            id: id,
            listID: list_id,
            name: name,
            quantity: quantity,
            unit: unit,
            categoryName: category_name,
            isCompleted: is_completed,
            sortOrder: sort_order,
            createdByUserID: created_by,
            imagePath: image_path,
            createdAt: created_at ?? Date.distantPast,
            updatedAt: updated_at ?? Date.distantPast,
            deletedAt: deleted_at
        )
    }
}

nonisolated struct SupabaseMemberRow: Codable, Equatable, Sendable {
    var list_id: UUID
    var user_id: UUID
    var role: String
    // Aeltere Zeilen kennen die Spalte nicht -- optional gelesen, und ohne Angabe gilt "an".
    var notify_new_items: Bool?

    init(_ member: RemoteShoppingMember) {
        list_id = member.listID
        user_id = member.userID
        role = member.role.rawValue
        notify_new_items = nil
    }

    // Die Spalte gehoert der eigenen Zeile und wird ueber `set_shopping_list_notifications`
    // geaendert -- ein Upsert der ganzen Zeile schriebe sie hier mit, und ein Admin setzte damit
    // beim Aendern einer Rolle nebenbei fremde Mitteilungen zurueck.
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(list_id, forKey: .list_id)
        try container.encode(user_id, forKey: .user_id)
        try container.encode(role, forKey: .role)
    }

    var remote: RemoteShoppingMember {
        RemoteShoppingMember(
            listID: list_id,
            userID: user_id,
            role: RemoteShoppingRole(rawValue: role) ?? .viewer,
            displayName: nil,
            notifiesNewItems: notify_new_items ?? true
        )
    }
}

nonisolated struct SupabaseProfileRow: Codable, Equatable, Sendable {
    var id: UUID
    var display_name: String?
    var avatar_color_slot: Int?
    var avatar_path: String?
    var updated_at: Date?

    init(_ profile: RemoteProfile) {
        id = profile.userID
        display_name = profile.displayName
        avatar_color_slot = profile.avatarColorSlot
        avatar_path = profile.avatarPath
        updated_at = nil
    }

    // Leere Felder ausdruecklich als `null`, sonst laesst sich ein einmal gesetzter Wert nie
    // wieder leeren -- ein Upsert aendert keine Spalte, die er nicht bekommt.
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(display_name, forKey: .display_name)
        try container.encode(avatar_color_slot, forKey: .avatar_color_slot)
        try container.encode(avatar_path, forKey: .avatar_path)
    }

    var remote: RemoteProfile {
        RemoteProfile(
            userID: id,
            displayName: display_name,
            avatarColorSlot: avatar_color_slot,
            avatarPath: avatar_path,
            updatedAt: updated_at
        )
    }
}

nonisolated struct SupabaseInviteRow: Codable, Equatable, Sendable {
    var code: String
    var list_id: UUID
    var role: String
    var expires_at: Date

    var remote: ShoppingInvite {
        ShoppingInvite(
            code: code,
            listID: list_id,
            role: RemoteShoppingRole(rawValue: role) ?? .viewer,
            expiresAt: expires_at
        )
    }
}

// Zwei Antwortformen an einem Endpunkt: mit abgeschalteter Mailbestaetigung kommt die Sitzung
// zurueck, mit eingeschalteter nur der angelegte Nutzer. Deshalb ist hier alles optional und die
// Entscheidung faellt am Zugriffstoken.
nonisolated struct SupabaseSignUpRow: Codable, Sendable {
    var access_token: String?
    var refresh_token: String?
    var expires_in: Double?
    var user: SupabaseSessionRow.User?
    var id: UUID?

    func outcome(now: Date = Date()) -> SignUpOutcome {
        guard let access_token,
              let refresh_token,
              let expires_in,
              let userID = user?.id ?? id
        else { return .confirmationRequired }

        return .signedIn(
            RemoteSession(
                userID: userID,
                accessToken: access_token,
                refreshToken: refresh_token,
                expiresAt: now.addingTimeInterval(expires_in)
            )
        )
    }
}

nonisolated struct SupabaseSessionRow: Codable, Sendable {
    struct User: Codable, Sendable {
        var id: UUID
    }

    var access_token: String
    var refresh_token: String
    var expires_in: Double
    var user: User

    func session(now: Date = Date()) -> RemoteSession {
        RemoteSession(
            userID: user.id,
            accessToken: access_token,
            refreshToken: refresh_token,
            expiresAt: now.addingTimeInterval(expires_in)
        )
    }
}

// Die Antwort von `/auth/v1/user`. Woher die Anmeldung stammt, steht dort an drei Stellen --
// gelesen werden alle drei, weil GoTrue je nach Anmeldeweg nicht jede fuellt.
nonisolated struct SupabaseUserRow: Decodable, Sendable {
    struct AppMetadata: Decodable, Sendable {
        var provider: String?
        var providers: [String]?
    }

    struct Identity: Decodable, Sendable {
        var provider: String?
    }

    var id: UUID
    var email: String?
    var app_metadata: AppMetadata?
    var identities: [Identity]?
    var is_anonymous: Bool?

    var user: RemoteAccountUser {
        var providers = Set<String>()
        if let provider = app_metadata?.provider { providers.insert(provider) }
        for provider in app_metadata?.providers ?? [] { providers.insert(provider) }
        for identity in identities ?? [] {
            guard let provider = identity.provider else { continue }
            providers.insert(provider)
        }
        let trimmed = email?.trimmingCharacters(in: .whitespacesAndNewlines)
        // `is_anonymous` meldet GoTrue selbst; die leere Anbieterliste ist der Rueckfall fuer
        // einen Server, der das Feld noch nicht schickt.
        return RemoteAccountUser(
            id: id,
            email: (trimmed?.isEmpty ?? true) ? nil : trimmed,
            providers: providers,
            isAnonymous: is_anonymous ?? (providers.isEmpty && (trimmed?.isEmpty ?? true))
        )
    }
}

nonisolated struct SupabaseRowStampRow: Codable, Sendable {
    var id: UUID
    var updated_at: Date

    var remote: RemoteRowStamp {
        RemoteRowStamp(id: id, updatedAt: updated_at)
    }
}
