import Foundation

// Ein veroeffentlichtes Ladenlayout ist eine Kopiervorlage, kein geteilter Datensatz: wer es
// speichert, bekommt eine eigene Kopie und ist danach unabhaengig vom Original. Deshalb liegt
// hier nichts lokal und es gibt keinen Abgleich -- die Liste wird beim Hinschauen geholt.
nonisolated struct RemoteCommunityLayout: Codable, Equatable, Sendable, Identifiable {
    var id: UUID
    var authorID: UUID
    var authorName: String?
    var name: String
    var categoryNames: [String]
    var likeCount: Int
    var isLiked: Bool
    var createdAt: Date
}

nonisolated enum CommunityLayoutSort: String, CaseIterable, Identifiable, Sendable {
    case popular
    case newest
    case oldest

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .popular: String(localized: "Beliebt")
        case .newest: String(localized: "Neu")
        case .oldest: String(localized: "Älteste")
        }
    }
}

nonisolated protocol CommunityLayoutService: Sendable {
    func layouts(
        sort: CommunityLayoutSort,
        search: String,
        limit: Int,
        offset: Int
    ) async throws -> [RemoteCommunityLayout]

    // Beantwortet fuer ein lokales Layout, ob es schon veroeffentlicht ist: die Kennung ist auf
    // beiden Seiten dieselbe, ein zusaetzliches Feld im lokalen Modell braucht es dafuer nicht.
    func layout(id: UUID) async throws -> RemoteCommunityLayout?
    // Veroeffentlichen und Aendern sind getrennt, weil sie es auf dem Server auch sind: das
    // Recht, die eigene Zeile zu aendern, gilt nur fuer Name und Kategorien -- die Zahl der Likes
    // gehoert dem Server. Ein Upsert muesste `author_id` mitschreiben und scheiterte daran.
    func publish(id: UUID, name: String, categoryNames: [String]) async throws
    func update(id: UUID, name: String, categoryNames: [String]) async throws
    func withdraw(id: UUID) async throws
    func setLiked(_ isLiked: Bool, layoutID: UUID) async throws
    // Melden und Blockieren. Beides wirkt sofort, weil die Lese-Richtlinie auf dem Server danach
    // filtert -- die App muss nur neu laden.
    func report(layoutID: UUID, reason: String) async throws
    func block(authorID: UUID) async throws
}

nonisolated struct UnconfiguredCommunityLayoutService: CommunityLayoutService {
    func layouts(sort: CommunityLayoutSort, search: String, limit: Int, offset: Int) async throws -> [RemoteCommunityLayout] {
        throw BackendError.notConfigured
    }

    func layout(id: UUID) async throws -> RemoteCommunityLayout? { throw BackendError.notConfigured }
    func publish(id: UUID, name: String, categoryNames: [String]) async throws { throw BackendError.notConfigured }
    func update(id: UUID, name: String, categoryNames: [String]) async throws { throw BackendError.notConfigured }
    func withdraw(id: UUID) async throws { throw BackendError.notConfigured }
    func setLiked(_ isLiked: Bool, layoutID: UUID) async throws { throw BackendError.notConfigured }
    func report(layoutID: UUID, reason: String) async throws { throw BackendError.notConfigured }
    func block(authorID: UUID) async throws { throw BackendError.notConfigured }
}
