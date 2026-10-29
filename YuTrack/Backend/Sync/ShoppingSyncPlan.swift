import CryptoKit
import Foundation

// Wer gewinnt, wenn beide Seiten sich geaendert haben? Der Server. Dieselbe Regel wie beim
// CloudKit-Abgleich -- sie ist nicht die klügere, sondern die **einzige, die auf allen Geraeten
// gleich ausfaellt**. Jede Regel, die auf Zeitstempeln der Geraete beruht, haengt an deren Uhren.
nonisolated enum ShoppingSyncPlanner {
    struct Plan: Equatable, Sendable {
        var push: [UUID] = []
        var apply: [UUID] = []
        var deleteOnServer: [UUID] = []
        var deleteLocally: [UUID] = []

        var isEmpty: Bool {
            push.isEmpty && apply.isEmpty && deleteOnServer.isEmpty && deleteLocally.isEmpty
        }
    }

    // `known` ist der Stand, auf den sich beide Seiten zuletzt geeinigt haben. Ohne ihn liesse
    // sich "hier neu" nicht von "dort geloescht" unterscheiden -- SwiftData fuehrt keine
    // Grabsteine, ein verschwundener Eintrag sieht sonst aus wie einer, den es nie gab.
    static func plan(
        local: [UUID: String],
        known: [UUID: String],
        remote: [UUID: String],
        remotelyDeleted: Set<UUID> = []
    ) -> Plan {
        var plan = Plan()

        for id in Set(local.keys).union(known.keys).union(remote.keys).sorted(by: { $0.uuidString < $1.uuidString }) {
            let localPrint = local[id]
            let knownPrint = known[id]
            let remotePrint = remote[id]

            if remotelyDeleted.contains(id) {
                // Nur was zum geeinigten Stand gehoerte, ist hier wirklich geloescht worden.
                // Kennen wir den Eintrag nicht, ist er hier neu -- dann hebt der Upload den
                // Grabstein wieder auf, statt den Eintrag ein zweites Mal verschwinden zu
                // lassen. Dieselbe Abwaegung wie unten: ein Eintrag zu viel ist aergerlich,
                // ein verlorener schlimmer.
                if localPrint != nil {
                    if knownPrint != nil {
                        plan.deleteLocally.append(id)
                    } else {
                        plan.push.append(id)
                    }
                }
                continue
            }

            switch (localPrint, remotePrint) {
            case (nil, nil):
                continue

            case (nil, .some):
                // Kennen wir den Eintrag aus einem frueheren Abgleich, ist er hier geloescht
                // worden. Kennen wir ihn nicht, ist er dort neu.
                if knownPrint != nil {
                    plan.deleteOnServer.append(id)
                } else {
                    plan.apply.append(id)
                }

            case (.some, nil):
                // Auf dem Server nie angekommen -- oder dort geloescht, ohne dass wir einen
                // Grabstein gesehen haben. Im Zweifel hochladen: ein Eintrag zu viel ist
                // aergerlich, ein verlorener Einkaufszettel schlimmer.
                plan.push.append(id)

            case let (.some(localPrint), .some(remotePrint)):
                if remotePrint != knownPrint {
                    plan.apply.append(id)
                } else if localPrint != knownPrint {
                    plan.push.append(id)
                }
            }
        }

        return plan
    }

    // Eine Bremse gegen den schlimmsten Fall: wenn ein Abgleich **alles** loeschen will, was auf
    // dem Server steht, und lokal nichts mehr da ist, dann ist mit hoher Wahrscheinlichkeit der
    // lokale Bestand abhandengekommen -- nicht der Nutzer hat alles geloescht. Ein Eintrag zu
    // viel ist aergerlich, ein geleerter Server ist ein Verlust.
    static func looksLikeDataLoss(_ plan: Plan, localCount: Int, remoteCount: Int) -> Bool {
        localCount == 0 && remoteCount > 2 && plan.deleteOnServer.count == remoteCount
    }
}

// Beide Seiten muessen denselben Fingerabdruck aus denselben Werten bilden -- sonst sieht jeder
// Abgleich eine Aenderung, wo keine ist, und die Daten laufen im Kreis.
nonisolated enum ShoppingSyncFingerprint {
    static func image(_ data: Data) -> String {
        hex(SHA256.hash(data: data))
    }

    // Dieselben Zeichen wie `String(format: "%02x")`, aber ohne den Formatierer: der kostete je
    // Abdruck rund dreissigmal so viel wie das Hashen selbst, und ein Durchgang bildet tausende.
    static func hex(_ digest: SHA256Digest) -> String {
        let alphabet: [UInt8] = Array("0123456789abcdef".utf8)
        var bytes = [UInt8](repeating: 0, count: 64)
        var index = 0
        for byte in digest {
            bytes[index] = alphabet[Int(byte >> 4)]
            bytes[index + 1] = alphabet[Int(byte & 0x0F)]
            index += 2
        }
        return String(decoding: bytes, as: UTF8.self)
    }

    static func digest(_ parts: [String]) -> String {
        hex(SHA256.hash(data: Data(parts.joined(separator: "\u{1E}").utf8)))
    }

    static func list(
        name: String,
        emoji: String?,
        layoutName: String?,
        categoryNames: [String],
        financeGroupID: UUID? = nil
    ) -> String {
        var parts = [name, emoji ?? "", layoutName ?? "", categoryNames.joined(separator: "\u{1F}")]
        if let financeGroupID {
            parts.append(financeGroupID.uuidString.lowercased())
        }
        return digest(parts)
    }

    static func item(
        name: String,
        quantity: Double,
        unit: String?,
        categoryName: String,
        isCompleted: Bool,
        sortOrder: Int
    ) -> String {
        digest([
            name,
            String(format: "%.3f", quantity),
            unit ?? "",
            categoryName,
            isCompleted ? "1" : "0",
            String(sortOrder)
        ])
    }

}

// Der geeinigte Stand liegt je Konto getrennt: wer das Konto wechselt, faengt bei null an --
// sonst hielte die App die Listen des einen Kontos fuer den bekannten Stand des anderen und
// loeschte sie serverseitig weg.
nonisolated struct ShoppingSyncState: Codable, Equatable, Sendable {
    var lists: [UUID: String] = [:]
    var items: [UUID: String] = [:]
    // Der zuletzt geeinigte Stand der Bilder, als Inhaltsabdruck. Ohne ihn ist "hier kein Bild"
    // nicht von "hier geloescht" zu unterscheiden -- und ein geloeschtes Bild kaeme beim
    // naechsten Abgleich zurueck.
    var images: [UUID: String] = [:]

    static func key(for userID: UUID) -> String {
        "shoppingSyncState-\(userID.uuidString)"
    }

    static func load(for userID: UUID, defaults: UserDefaults = .standard) -> ShoppingSyncState {
        guard let data = defaults.data(forKey: key(for: userID)),
              let state = try? JSONDecoder().decode(ShoppingSyncState.self, from: data)
        else { return ShoppingSyncState() }
        return state
    }

    func save(for userID: UUID, defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(self) else { return }
        defaults.set(data, forKey: Self.key(for: userID))
    }
}

// Getrennt vom Einkauf, aber nach demselben Muster: der zuletzt geeinigte Stand je Art von
// Datensatz, abgelegt je Konto. Ohne die Trennung nach Konto hielte die App nach einem Wechsel
// die Buchungen des einen fuer den bekannten Stand des anderen.
nonisolated struct FinanceSyncState: Codable, Equatable, Sendable {
    var categories: [UUID: String] = [:]
    var transactions: [UUID: String] = [:]
    var recurring: [UUID: String] = [:]
    var budgets: [UUID: String] = [:]
    var attachments: [UUID: String] = [:]
    // Der Inhaltsabdruck der Belegdateien -- getrennt von den Zeilen, aus demselben Grund wie bei
    // den Artikelbildern: ohne ihn ist "hier keine Datei" nicht von "hier geloescht" zu trennen.
    var attachmentFiles: [UUID: String] = [:]
    var savingsPots: [UUID: String] = [:]
    var savingsPotTransfers: [UUID: String] = [:]
    var investments: [UUID: String] = [:]
    var investmentEntries: [UUID: String] = [:]
    var recurringPlans: [UUID: String] = [:]
    var accountState: String?

    init() {}

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        categories = try container.decodeIfPresent([UUID: String].self, forKey: .categories) ?? [:]
        transactions = try container.decodeIfPresent([UUID: String].self, forKey: .transactions) ?? [:]
        recurring = try container.decodeIfPresent([UUID: String].self, forKey: .recurring) ?? [:]
        budgets = try container.decodeIfPresent([UUID: String].self, forKey: .budgets) ?? [:]
        attachments = try container.decodeIfPresent([UUID: String].self, forKey: .attachments) ?? [:]
        attachmentFiles = try container.decodeIfPresent([UUID: String].self, forKey: .attachmentFiles) ?? [:]
        savingsPots = try container.decodeIfPresent([UUID: String].self, forKey: .savingsPots) ?? [:]
        savingsPotTransfers = try container.decodeIfPresent([UUID: String].self, forKey: .savingsPotTransfers) ?? [:]
        investments = try container.decodeIfPresent([UUID: String].self, forKey: .investments) ?? [:]
        investmentEntries = try container.decodeIfPresent([UUID: String].self, forKey: .investmentEntries) ?? [:]
        recurringPlans = try container.decodeIfPresent([UUID: String].self, forKey: .recurringPlans) ?? [:]
        accountState = try container.decodeIfPresent(String.self, forKey: .accountState)
    }

    static func key(for userID: UUID) -> String {
        "financeSyncState-\(userID.uuidString)"
    }

    static func load(for userID: UUID, defaults: UserDefaults = .standard) -> FinanceSyncState {
        guard let data = defaults.data(forKey: key(for: userID)),
              let state = try? JSONDecoder().decode(FinanceSyncState.self, from: data)
        else { return FinanceSyncState() }
        return state
    }

    func save(for userID: UUID, defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(self) else { return }
        defaults.set(data, forKey: Self.key(for: userID))
    }
}

nonisolated enum FinanceAccountStateSync {
    enum Decision: Equatable, Sendable {
        case push
        case apply
        case nothing
    }

    static func decide(
        local: String?,
        remote: String?,
        known: String?
    ) -> Decision {
        switch (local, remote) {
        case (nil, nil):
            return .nothing
        case (.some, nil):
            return .push
        case (nil, .some):
            return .apply
        case let (.some(local), .some(remote)):
            if local == remote { return .nothing }
            guard let known else { return .apply }
            if remote != known { return .apply }
            if local != known { return .push }
            return .nothing
        }
    }
}

// Die geteilten Finanzen -- dasselbe Muster, eigener Schluessel. `mirrored` merkt sich, welche
// Anteile schon einmal als private Buchung angelegt wurden: eine vom Nutzer geloeschte Spiegelung
// kommt nicht wieder, siehe `FinanceGroupMirror`.
nonisolated struct FinanceGroupSyncState: Codable, Equatable, Sendable {
    var groups: [UUID: String] = [:]
    var transactions: [UUID: String] = [:]
    var shares: [UUID: String] = [:]
    var categoryRules: [UUID: String] = [:]
    var categories: [UUID: String] = [:]
    var attachments: [UUID: String] = [:]
    // Der Inhaltsabdruck der Belegdatei, ueber die man sich zuletzt einig war -- derselbe dritte
    // Stand wie bei den eigenen Belegen.
    var attachmentFiles: [UUID: String] = [:]
    var mirrored: Set<UUID> = []

    static func key(for userID: UUID) -> String {
        "financeGroupSyncState-\(userID.uuidString)"
    }

    static func load(for userID: UUID, defaults: UserDefaults = .standard) -> FinanceGroupSyncState {
        guard let data = defaults.data(forKey: key(for: userID)),
              let state = try? JSONDecoder().decode(FinanceGroupSyncState.self, from: data)
        else { return FinanceGroupSyncState() }
        return state
    }

    func save(for userID: UUID, defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(self) else { return }
        defaults.set(data, forKey: Self.key(for: userID))
    }
}

// Kalorien, Gewicht und die gelernten Regeln dazu -- dasselbe Muster, eigener Schluessel.
nonisolated struct NutritionSyncState: Codable, Equatable, Sendable {
    var foodLogs: [UUID: String] = [:]
    var weightLogs: [UUID: String] = [:]
    var dayStatuses: [UUID: String] = [:]
    var calorieTargets: [UUID: String] = [:]
    var recipes: [UUID: String] = [:]
    var iconRules: [UUID: String] = [:]
    var servingRules: [UUID: String] = [:]
    // Der zuletzt geeinigte Stand des Koerperprofils. Ohne ihn liesse sich "hier geaendert" nicht
    // von "dort geaendert" unterscheiden -- und das Geraet, das zuletzt tickt, gewaenne jedes Mal.
    var profile: String?

    static func key(for userID: UUID) -> String {
        "nutritionSyncState-\(userID.uuidString)"
    }

    static func load(for userID: UUID, defaults: UserDefaults = .standard) -> NutritionSyncState {
        guard let data = defaults.data(forKey: key(for: userID)),
              let state = try? JSONDecoder().decode(NutritionSyncState.self, from: data)
        else { return NutritionSyncState() }
        return state
    }

    func save(for userID: UUID, defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(self) else { return }
        defaults.set(data, forKey: Self.key(for: userID))
    }
}
