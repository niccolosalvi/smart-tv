import Foundation

enum SmartTVClientError: LocalizedError, Sendable {
    case notConfigured
    case invalidURL
    case missingControlKey
    case httpError(statusCode: Int, message: String, hint: String?)
    case decodingError(String)
    case networkError(String)

    var errorDescription: String? {
        switch self {
        case .notConfigured:
            return "Indirizzo del server non configurato."
        case .invalidURL:
            return "Indirizzo del server non valido."
        case .missingControlKey:
            return "Chiave di sessione del server non disponibile. Riconnetti il server."
        case .httpError(let code, let message, let hint):
            if let hint, !hint.isEmpty {
                return "\(message) · \(hint)"
            }
            return message.isEmpty ? "HTTP \(code)" : message
        case .decodingError(let detail):
            return "Risposta inattesa dal server (\(detail))."
        case .networkError(let detail):
            return detail
        }
    }
}

struct CommandExecutionResult: Sendable {
    let statusCode: Int
    let response: CommandResponse
    let roundtripMs: Int
}

/// Client HTTP asincrono verso il server Python (`server.py`) senza modificarne gli endpoint.
///
/// - Recupera automaticamente la chiave `X-Remote-Key` da `GET /api/share` (con fallback a `GET /`).
/// - Non ritenta mai automaticamente un comando TV dopo errori di rete, timeout o 5xx.
/// - Su HTTP 403 (`X-Remote-Key` scaduta dopo riavvio del server), aggiorna la chiave una sola volta
///   poiché in `server.py` il controllo 403 avviene prima dell'invio di qualsiasi comando alla TV.
actor SmartTVClient {
    private var endpoint: ServerEndpoint?
    private var resolvedIPv4: String?
    private var nextResolutionAttempt: ContinuousClock.Instant?
    private var controlKey: String?
    private let session: URLSession
    private let decoder: JSONDecoder
    private let encoder: JSONEncoder

    init() {
        let config = URLSessionConfiguration.ephemeral
        config.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        config.urlCache = nil
        config.waitsForConnectivity = false
        config.timeoutIntervalForRequest = 10
        config.timeoutIntervalForResource = 50
        self.session = URLSession(configuration: config)
        self.decoder = JSONDecoder()
        self.encoder = JSONEncoder()
    }

    func configure(endpoint: ServerEndpoint?) {
        if self.endpoint != endpoint {
            self.endpoint = endpoint
            self.resolvedIPv4 = nil
            self.nextResolutionAttempt = nil
            self.controlKey = nil
        }
    }

    func invalidateSessionKey() {
        self.controlKey = nil
    }

    func currentBaseAddress() -> String? {
        guard let endpoint else { return nil }
        let host = resolvedIPv4 ?? endpoint.host
        return "http://\(host):\(endpoint.port)"
    }

    // MARK: - Handshake & Verification

    /// Verifica la raggiungibilità di un endpoint prima di salvarlo e restituisce lo stato di salute.
    func probe(endpoint: ServerEndpoint) async throws -> HealthResponse {
        let ipv4 = endpoint.resolveIPv4()
        guard let url = endpoint.url(path: "/api/health", resolvedIPv4: ipv4) else {
            throw SmartTVClientError.invalidURL
        }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 5)
        request.httpMethod = "GET"
        let (data, statusCode) = try await perform(request)
        guard (200...299).contains(statusCode) else {
            throw parseHTTPError(statusCode: statusCode, data: data)
        }
        let health = try decode(HealthResponse.self, from: data)
        guard health.status == "ok", !health.session.isEmpty else {
            throw SmartTVClientError.decodingError("risposta /api/health non valida")
        }
        return health
    }

    /// Recupera la chiave di controllo (`CSRF`) in memoria del processo server attivo.
    @discardableResult
    func refreshControlKey() async throws -> String {
        // 1) Percorso principale JSON: GET /api/share espone `key`.
        if let share = try? await fetchShareConfig(), let key = share.key, !key.isEmpty {
            self.controlKey = key
            return key
        }
        // 2) Fallback compatibile con qualsiasi istanza: estrae `const controlKey='...'` da GET /.
        let request = try makeRequest(path: "/", method: "GET", timeout: 5)
        let (data, statusCode) = try await perform(request)
        guard (200...299).contains(statusCode), let html = String(data: data, encoding: .utf8) else {
            throw SmartTVClientError.missingControlKey
        }
        guard let key = Self.extractControlKey(fromHTML: html) else {
            throw SmartTVClientError.missingControlKey
        }
        self.controlKey = key
        return key
    }

    // MARK: - Read Endpoints

    func fetchStatus() async throws -> TVStatusResponse {
        let request = try makeRequest(path: "/api/status", method: "GET", timeout: 4.5)
        let (data, statusCode) = try await perform(request)
        guard (200...299).contains(statusCode) else {
            throw parseHTTPError(statusCode: statusCode, data: data)
        }
        return try decode(TVStatusResponse.self, from: data)
    }

    func fetchHealth() async throws -> HealthResponse {
        let request = try makeRequest(path: "/api/health", method: "GET", timeout: 7)
        let (data, statusCode) = try await perform(request)
        guard (200...299).contains(statusCode) else {
            throw parseHTTPError(statusCode: statusCode, data: data)
        }
        return try decode(HealthResponse.self, from: data)
    }

    func fetchShareConfig() async throws -> ShareConfigResponse {
        let request = try makeRequest(path: "/api/share", method: "GET", timeout: 5)
        let (data, statusCode) = try await perform(request)
        guard (200...299).contains(statusCode) else {
            throw parseHTTPError(statusCode: statusCode, data: data)
        }
        let share = try decode(ShareConfigResponse.self, from: data)
        if let key = share.key, !key.isEmpty {
            self.controlKey = key
        }
        return share
    }

    func fetchEPG() async throws -> EPGSnapshot {
        let request = try makeRequest(path: "/api/epg", method: "GET", timeout: 6)
        let (data, statusCode) = try await perform(request)
        guard (200...299).contains(statusCode) else {
            throw parseHTTPError(statusCode: statusCode, data: data)
        }
        return try decode(EPGSnapshot.self, from: data)
    }

    func fetchFullEPG(day: String? = nil) async throws -> EPGFullSnapshot {
        var items: [URLQueryItem] = []
        if let day, !day.isEmpty {
            items.append(URLQueryItem(name: "day", value: day))
        }
        let request = try makeRequest(path: "/api/epg/full", queryItems: items, method: "GET", timeout: 10)
        let (data, statusCode) = try await perform(request)
        guard (200...299).contains(statusCode) else {
            throw parseHTTPError(statusCode: statusCode, data: data)
        }
        return try decode(EPGFullSnapshot.self, from: data)
    }

    func fetchLogs(after cursor: Int, epoch: String) async throws -> LogsResponse {
        let key = try await ensureControlKey()
        let items = [
            URLQueryItem(name: "after", value: String(max(0, cursor))),
            URLQueryItem(name: "epoch", value: epoch)
        ]
        var request = try makeRequest(path: "/api/logs", queryItems: items, method: "GET", timeout: 4.5)
        request.setValue(key, forHTTPHeaderField: "X-Remote-Key")
        var (data, statusCode) = try await perform(request)

        if statusCode == 403 {
            let refreshedKey = try await refreshControlKey()
            request.setValue(refreshedKey, forHTTPHeaderField: "X-Remote-Key")
            (data, statusCode) = try await perform(request)
        }

        guard (200...299).contains(statusCode) else {
            throw parseHTTPError(statusCode: statusCode, data: data)
        }
        return try decode(LogsResponse.self, from: data)
    }

    func fetchYouTubeStoryboard(videoId: String) async throws -> YouTubeStoryboardResponse {
        let key = try await ensureControlKey()
        let items = [URLQueryItem(name: "v", value: videoId)]
        var request = try makeRequest(path: "/api/youtube/storyboard", queryItems: items, method: "GET", timeout: 7)
        request.setValue(key, forHTTPHeaderField: "X-Remote-Key")
        var (data, statusCode) = try await perform(request)

        if statusCode == 403 {
            let refreshedKey = try await refreshControlKey()
            request.setValue(refreshedKey, forHTTPHeaderField: "X-Remote-Key")
            (data, statusCode) = try await perform(request)
        }

        guard (200...299).contains(statusCode) else {
            throw parseHTTPError(statusCode: statusCode, data: data)
        }
        return try decode(YouTubeStoryboardResponse.self, from: data)
    }

    // MARK: - Command Dispatch

    /// Invia un comando singolo a `POST /api/command`.
    /// Non ritenta mai dopo timeout, errori di rete o risposte 5xx/409/400.
    func sendCommand(_ payload: CommandPayload, requestId: String) async throws -> CommandExecutionResult {
        let body = try encoder.encode(payload)
        let started = ContinuousClock.now
        let key = try await ensureControlKey()

        func buildRequest(using controlKey: String) throws -> URLRequest {
            var req = try makeRequest(path: "/api/command", method: "POST", timeout: payload.requestTimeoutSeconds)
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.setValue(controlKey, forHTTPHeaderField: "X-Remote-Key")
            req.setValue(requestId, forHTTPHeaderField: "X-Request-ID")
            req.httpBody = body
            return req
        }

        var (data, statusCode) = try await perform(buildRequest(using: key))

        // HTTP 403 in server.py viene restituito prima di qualsiasi comando TV (chiave CSRF cambiata dopo riavvio).
        if statusCode == 403 {
            let refreshedKey = try await refreshControlKey()
            (data, statusCode) = try await perform(buildRequest(using: refreshedKey))
        }

        let elapsed = started.duration(to: .now)
        let roundtripMs = Int((Double(elapsed.components.seconds) * 1000) + (Double(elapsed.components.attoseconds) / 1e15))

        let decoded = (try? decoder.decode(CommandResponse.self, from: data))
            ?? CommandResponse(
                status: nil, action: nil, elapsedMs: nil, serverElapsedMs: nil,
                requestId: requestId, appName: nil, running: nil, visible: nil,
                verified: nil, alreadyOnline: nil, profileConfirmed: nil,
                seconds: nil, note: nil, context: nil,
                error: statusCode >= 400 ? "HTTP \(statusCode)" : nil,
                hint: nil
            )

        return CommandExecutionResult(
            statusCode: statusCode,
            response: decoded,
            roundtripMs: max(0, roundtripMs)
        )
    }

    // MARK: - Internal Helpers

    private func ensureControlKey() async throws -> String {
        if let controlKey, !controlKey.isEmpty {
            return controlKey
        }
        return try await refreshControlKey()
    }

    private func makeRequest(
        path: String,
        queryItems: [URLQueryItem] = [],
        method: String,
        timeout: TimeInterval
    ) throws -> URLRequest {
        guard let endpoint else {
            throw SmartTVClientError.notConfigured
        }
        let ipv4 = try currentIPv4(for: endpoint)
        guard let url = endpoint.url(path: path, queryItems: queryItems, resolvedIPv4: ipv4) else {
            throw SmartTVClientError.invalidURL
        }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        request.httpMethod = method
        return request
    }

    /// Restituisce l'IPv4 del server, memorizzando solo le risoluzioni riuscite.
    /// `server.py` rifiuta gli header `Host` con un nome, quindi senza IPv4 la richiesta non parte.
    /// Dopo un fallimento attende qualche secondo, perché `getaddrinfo` è bloccante e il polling è frequente.
    private func currentIPv4(for endpoint: ServerEndpoint) throws -> String {
        if let resolvedIPv4 { return resolvedIPv4 }

        let unresolved = SmartTVClientError.networkError("Nome \(endpoint.host) non trovato sulla rete locale")
        if let nextResolutionAttempt, ContinuousClock.now < nextResolutionAttempt {
            throw unresolved
        }
        let candidate = endpoint.resolveIPv4()
        guard ServerEndpoint.isIPv4Address(candidate) else {
            nextResolutionAttempt = ContinuousClock.now.advanced(by: .seconds(3))
            throw unresolved
        }
        nextResolutionAttempt = nil
        resolvedIPv4 = candidate
        return candidate
    }

    private func perform(_ request: URLRequest) async throws -> (Data, Int) {
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw SmartTVClientError.networkError("Risposta HTTP non valida")
            }
            return (data, http.statusCode)
        } catch let error as SmartTVClientError {
            throw error
        } catch let urlError as URLError {
            switch urlError.code {
            case .timedOut:
                resolvedIPv4 = nil // L'IP potrebbe essere cambiato: la prossima richiesta risolve di nuovo il nome.
                throw SmartTVClientError.networkError("Tempo scaduto in attesa del server")
            case .cannotConnectToHost, .cannotFindHost, .networkConnectionLost, .notConnectedToInternet:
                resolvedIPv4 = nil
                throw SmartTVClientError.networkError("Server non raggiungibile sulla rete locale")
            default:
                throw SmartTVClientError.networkError(urlError.localizedDescription)
            }
        } catch {
            throw SmartTVClientError.networkError(error.localizedDescription)
        }
    }

    private func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        do {
            return try decoder.decode(T.self, from: data)
        } catch {
            throw SmartTVClientError.decodingError(error.localizedDescription)
        }
    }

    private func parseHTTPError(statusCode: Int, data: Data) -> SmartTVClientError {
        if let parsed = try? decoder.decode(CommandResponse.self, from: data), let err = parsed.error {
            return .httpError(statusCode: statusCode, message: err, hint: parsed.hint)
        }
        return .httpError(statusCode: statusCode, message: "HTTP \(statusCode)", hint: nil)
    }

    private static func extractControlKey(fromHTML html: String) -> String? {
        let marker = "const controlKey='"
        guard let startRange = html.range(of: marker) else { return nil }
        let rest = html[startRange.upperBound...]
        guard let endQuote = rest.firstIndex(of: "'") else { return nil }
        let key = String(rest[..<endQuote])
        return key.isEmpty ? nil : key
    }
}
