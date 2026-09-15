import Foundation

// Baut die Anfragen. Bewusst ohne Fremdbibliothek: die App braucht von Supabase genau zwei Wege
// -- Anmeldung (GoTrue) und Tabellen (PostgREST) --, und beide sind gewoehnliches REST. Kommt
// spaeter mehr dazu (Realtime, Storage), ist dieser Typ die Stelle, die durch das offizielle
// Paket ersetzt wird; die Aufrufstellen merken davon nichts.
nonisolated struct SupabaseTransport: Sendable {
    let configuration: SupabaseConfiguration
    let session: URLSession

    init(configuration: SupabaseConfiguration, session: URLSession = .shared) {
        self.configuration = configuration
        self.session = session
    }

    enum Prefer: String {
        case upsert = "resolution=merge-duplicates,return=minimal"
        case minimal = "return=minimal"
    }

    func authRequest(
        path: String,
        query: [URLQueryItem] = [],
        method: String = "POST",
        body: [String: String]? = nil
    ) throws -> URLRequest {
        var request = try baseRequest(path: "/auth/v1" + path, query: query)
        request.httpMethod = method
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        return request
    }

    func restRequest(
        table: String,
        method: String,
        query: [URLQueryItem] = [],
        accessToken: String?,
        prefer: Prefer? = nil,
        body: Data? = nil
    ) throws -> URLRequest {
        var request = try baseRequest(path: "/rest/v1/" + table, query: query)
        request.httpMethod = method
        if let accessToken {
            request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        }
        if let prefer {
            request.setValue(prefer.rawValue, forHTTPHeaderField: "Prefer")
        }
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = body
        }
        return request
    }

    // Ein Grabstein setzt eine Spalte, nicht eine Zeile: `PATCH` statt `POST`. Damit laesst sich
    // eine Loeschung sofort melden, ohne die alte Zeile vorher zu holen -- und ohne dass ein
    // Upsert die uebrigen Felder mit dem ueberschreibt, was das Geraet noch zu wissen glaubt.
    func markDeleted(_ ids: [UUID], in table: String, accessToken: String?) async throws {
        guard !ids.isEmpty else { return }

        let list = ids.map { $0.uuidString.lowercased() }.joined(separator: ",")
        let body = try SupabaseDate.encoder().encode(["deleted_at": Date()])
        let request = try restRequest(
            table: table,
            method: "PATCH",
            query: [URLQueryItem(name: "id", value: "in.(\(list))")],
            accessToken: accessToken,
            body: body
        )
        _ = try await send(request)
    }

    // Gespeicherte Funktionen laufen ueber denselben Weg wie Tabellen, nur unter `/rpc/`. Sie
    // sind der einzige Weg fuer alles, was der Aufrufer selbst noch nicht darf -- eine Einladung
    // annehmen etwa, wo er auf die Liste bis zu diesem Moment kein Recht hat.
    func rpcRequest(function: String, accessToken: String?, arguments: [String: Any]) throws -> URLRequest {
        var request = try baseRequest(path: "/rest/v1/rpc/" + function, query: [])
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let accessToken {
            request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: arguments)
        return request
    }

    // Edge Functions laufen unter `/functions/v1/<name>`; ein Pfad dahinter waehlt den Weg in der
    // Funktion. Das Zugriffstoken reist wie ueberall in `Authorization`, geprueft wird es dort
    // von der Funktion selbst.
    func functionRequest(name: String, path: String = "", accessToken: String, body: [String: Any]) throws -> URLRequest {
        var request = try baseRequest(path: "/functions/v1/" + name + path, query: [])
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return request
    }

    func storageRequest(
        bucket: String,
        objectPath: String,
        method: String,
        accessToken: String,
        contentType: String? = nil,
        body: Data? = nil
    ) throws -> URLRequest {
        var request = try baseRequest(path: "/storage/v1/object/\(bucket)/\(objectPath)", query: [])
        request.httpMethod = method
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        if let contentType {
            request.setValue(contentType, forHTTPHeaderField: "Content-Type")
        }
        // Ein zweites Hochladen desselben Pfades ersetzt das Bild, statt abgewiesen zu werden --
        // sonst bliebe nach einem neu aufgenommenen Foto das alte stehen.
        if method == "POST" {
            request.setValue("true", forHTTPHeaderField: "x-upsert")
        }
        request.httpBody = body
        return request
    }

    private func baseRequest(path: String, query: [URLQueryItem]) throws -> URLRequest {
        guard var components = URLComponents(url: configuration.url, resolvingAgainstBaseURL: false) else {
            throw BackendError.notConfigured
        }
        components.path = (components.path.hasSuffix("/") ? String(components.path.dropLast()) : components.path) + path
        components.queryItems = query.isEmpty ? nil : query

        guard let url = components.url else { throw BackendError.notConfigured }

        // Nur der `apikey`-Header traegt den Projektschluessel. In `Authorization` gehoert
        // ausschliesslich das Zugriffstoken des angemeldeten Nutzers: die neuen Schluessel
        // (`sb_publishable_…`) sind keine JWTs mehr, und PostgREST weist sie dort als ungueltig ab.
        var request = URLRequest(url: url)
        request.setValue(configuration.apiKey, forHTTPHeaderField: "apikey")
        return request
    }

    func send(_ request: URLRequest) async throws -> Data {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw BackendError.transport(error.localizedDescription)
        }

        guard let http = response as? HTTPURLResponse else {
            throw BackendError.transport(String(localized: "Unerwartete Antwort des Servers."))
        }

        switch http.statusCode {
        case 200..<300:
            return data
        // 401 heisst "nicht angemeldet", 403 heisst "angemeldet, aber nicht erlaubt". Beides auf
        // "Anmeldung abgelaufen" abzubilden schickt den Nutzer auf einen Weg, der nichts aendert.
        case 401:
            throw BackendError.unauthorized
        case 403:
            throw BackendError.forbidden(Self.message(from: data))
        // Vor allem der Mailversand: der eingebaute Absender laesst nur ein paar Nachrichten je
        // Stunde durch. Roh durchgereicht steht beim Nutzer "email rate limit exceeded".
        case 429:
            throw BackendError.rateLimited
        default:
            throw BackendError.server(status: http.statusCode, message: Self.message(from: data))
        }
    }

    func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        guard !data.isEmpty else { throw BackendError.decoding(String(localized: "Leere Antwort des Servers.")) }
        do {
            return try SupabaseDate.decoder().decode(type, from: data)
        } catch {
            throw BackendError.decoding(Self.reason(for: error))
        }
    }

    // `localizedDescription` eines `DecodingError` sagt nur "Die Daten konnten nicht gelesen
    // werden, da sie fehlen" -- welches Feld, steht allein im Fehler selbst. Das war einmal eine
    // lange Suche wert: eine auf dem Server fehlende Spalte legte den Abgleich einer ganzen
    // Datensatzart still, und im Log stand nichts, woran man es haette sehen koennen.
    static func reason(for error: Error) -> String {
        guard let error = error as? DecodingError else { return error.localizedDescription }
        switch error {
        case let .keyNotFound(key, _):
            return String(format: String(localized: "Feld „%@“ fehlt in der Antwort."), key.stringValue)
        case let .valueNotFound(_, context):
            return String(format: String(localized: "Feld „%@“ war leer."), field(in: context))
        case let .typeMismatch(_, context):
            return String(format: String(localized: "Feld „%@“ hat einen unerwarteten Typ."), field(in: context))
        case let .dataCorrupted(context):
            return context.debugDescription
        @unknown default:
            return error.localizedDescription
        }
    }

    private static func field(in context: DecodingError.Context) -> String {
        context.codingPath.last?.stringValue ?? "?"
    }

    // PostgREST und GoTrue melden Fehler unterschiedlich: mal `message`, mal `error_description`,
    // mal `msg`. Ohne diese Auswahl steht im Hinweis nur die nackte Statusnummer.
    static func message(from data: Data) -> String? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        for key in ["message", "error_description", "msg", "error", "hint"] {
            if let value = object[key] as? String, !value.isEmpty { return value }
        }
        return nil
    }
}
