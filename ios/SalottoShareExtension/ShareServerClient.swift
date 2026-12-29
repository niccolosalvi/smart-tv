import Darwin
import Foundation

struct ShareServerEndpoint: Equatable, Sendable {
    static let defaultHost = "raspberrypi.local"
    static let defaultPort = 8765

    let host: String
    let port: Int

    var displayAddress: String {
        "\(host):\(port)"
    }

    static func parse(hostInput: String, portInput: String? = nil) -> ShareServerEndpoint? {
        var raw = hostInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return nil }
        if !raw.contains("://") {
            raw = "http://" + raw
        }
        guard let components = URLComponents(string: raw),
              let parsedHost = components.host?.trimmingCharacters(in: .whitespacesAndNewlines),
              !parsedHost.isEmpty
        else {
            return nil
        }

        let resolvedPort: Int?
        if let p = components.port {
            resolvedPort = p
        } else if let portInput, !portInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            resolvedPort = Int(portInput.trimmingCharacters(in: .whitespacesAndNewlines))
        } else {
            resolvedPort = defaultPort
        }

        guard let finalPort = resolvedPort, (1...65535).contains(finalPort) else {
            return nil
        }
        let normalizedHost = parsedHost.lowercased() == "localhost" ? "127.0.0.1" : parsedHost
        return ShareServerEndpoint(host: normalizedHost, port: finalPort)
    }

    func url(path: String, resolvedIPv4: String?) -> URL? {
        var components = URLComponents()
        components.scheme = "http"
        components.host = resolvedIPv4 ?? host
        components.port = port
        components.path = path.hasPrefix("/") ? path : "/" + path
        return components.url
    }

    /// Risolve un nome mDNS (es. `raspberrypi.local`) in IPv4 per compatibilità con `Handler.valid_host()`.
    func resolveIPv4() -> String {
        var addr = in_addr()
        if host.withCString({ inet_pton(AF_INET, $0, &addr) == 1 }) {
            return host
        }
        var hints = addrinfo()
        hints.ai_family = AF_INET
        hints.ai_socktype = SOCK_STREAM

        var infoPtr: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, String(port), &hints, &infoPtr) == 0, let first = infoPtr else {
            return host
        }
        defer { freeaddrinfo(first) }

        var cursor: UnsafeMutablePointer<addrinfo>? = first
        while let entry = cursor {
            if entry.pointee.ai_family == AF_INET, let addrPtr = entry.pointee.ai_addr {
                var sin = addrPtr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee }
                var buffer = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
                if inet_ntop(AF_INET, &sin.sin_addr, &buffer, socklen_t(INET_ADDRSTRLEN)) != nil {
                    let utf8Bytes = buffer.prefix(while: { $0 != 0 }).map { UInt8(bitPattern: $0) }
                    let resolved = String(decoding: utf8Bytes, as: UTF8.self)
                    if !resolved.isEmpty {
                        return resolved
                    }
                }
            }
            cursor = entry.pointee.ai_next
        }
        return host
    }
}

enum ShareServerStorage {
    private static let hostKey = "salotto_share_server_host"
    private static let portKey = "salotto_share_server_port"

    static func load() -> ShareServerEndpoint {
        let host = UserDefaults.standard.string(forKey: hostKey)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let savedPort = UserDefaults.standard.integer(forKey: portKey)
        let port = (1...65535).contains(savedPort) ? savedPort : ShareServerEndpoint.defaultPort
        if let host, !host.isEmpty {
            return ShareServerEndpoint(host: host, port: port)
        }
        return ShareServerEndpoint(host: ShareServerEndpoint.defaultHost, port: ShareServerEndpoint.defaultPort)
    }

    static func save(_ endpoint: ShareServerEndpoint) {
        UserDefaults.standard.set(endpoint.host, forKey: hostKey)
        UserDefaults.standard.set(endpoint.port, forKey: portKey)
    }
}

struct ShareSendOutcome: Sendable {
    let roundtripMs: Int
    let profileConfirmed: Bool?
}

struct ShareTVStatus: Sendable {
    let tvOnline: Bool
    let powerState: String
}

struct ShareWakeOutcome: Sendable {
    let verified: Bool
    let alreadyOnline: Bool
}

enum ShareServerClientError: LocalizedError, Sendable {
    case invalidEndpoint
    case missingControlKey
    case httpError(String)
    case networkError(String)

    var errorDescription: String? {
        switch self {
        case .invalidEndpoint:
            return "Indirizzo server non valido."
        case .missingControlKey:
            return "Impossibile ottenere la chiave di sessione dal server."
        case .httpError(let message):
            return message
        case .networkError(let message):
            return message
        }
    }
}

/// Client HTTP compatto e autonomo per inviare un link YouTube al server Smart TV (`POST /api/command`).
actor ShareServerClient {
    private struct ShareConfigPayload: Decodable {
        let key: String?
    }

    private struct CommandReply: Decodable {
        let profileConfirmed: Bool?
        let verified: Bool?
        let alreadyOnline: Bool?
        let error: String?
        let hint: String?

        enum CodingKeys: String, CodingKey {
            case error, hint, verified
            case profileConfirmed = "profile_confirmed"
            case alreadyOnline = "already_online"
        }
    }

    private struct StatusPayload: Decodable {
        let tvOnline: Bool?
        let powerState: String?

        enum CodingKeys: String, CodingKey {
            case tvOnline = "tv_online"
            case powerState = "power_state"
        }
    }

    private struct YouTubeURLRequest: Encodable {
        let youtubeURL: String

        enum CodingKeys: String, CodingKey {
            case youtubeURL = "youtube_url"
        }
    }

    private struct PowerRequest: Encodable {
        let power: String
    }

    private let session: URLSession
    private let decoder = JSONDecoder()
    private let encoder = JSONEncoder()

    init() {
        let config = URLSessionConfiguration.ephemeral
        config.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        config.urlCache = nil
        config.waitsForConnectivity = false
        config.timeoutIntervalForRequest = 10
        config.timeoutIntervalForResource = 50
        self.session = URLSession(configuration: config)
    }

    func fetchTVStatus(from endpoint: ShareServerEndpoint) async throws -> ShareTVStatus {
        let resolvedIPv4 = endpoint.resolveIPv4()
        guard let url = endpoint.url(path: "/api/status", resolvedIPv4: resolvedIPv4) else {
            throw ShareServerClientError.invalidEndpoint
        }
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: 4.5)
        req.httpMethod = "GET"
        let (data, statusCode) = try await perform(req)
        guard (200...299).contains(statusCode) else {
            throw ShareServerClientError.httpError("HTTP \(statusCode)")
        }
        let parsed = try? decoder.decode(StatusPayload.self, from: data)
        let online = parsed?.tvOnline ?? false
        let state = parsed?.powerState ?? (online ? "on" : "standby")
        return ShareTVStatus(tvOnline: online, powerState: state)
    }

    func wakeTV(at endpoint: ShareServerEndpoint) async throws -> ShareWakeOutcome {
        let resolvedIPv4 = endpoint.resolveIPv4()
        let requestId = UUID().uuidString.lowercased()
        let body = try encoder.encode(PowerRequest(power: "on"))

        var controlKey = try await fetchControlKey(endpoint: endpoint, resolvedIPv4: resolvedIPv4)
        var (data, statusCode) = try await postCommand(
            body: body,
            controlKey: controlKey,
            requestId: requestId,
            endpoint: endpoint,
            resolvedIPv4: resolvedIPv4,
            timeout: 22
        )

        if statusCode == 403 {
            controlKey = try await fetchControlKey(endpoint: endpoint, resolvedIPv4: resolvedIPv4)
            (data, statusCode) = try await postCommand(
                body: body,
                controlKey: controlKey,
                requestId: requestId,
                endpoint: endpoint,
                resolvedIPv4: resolvedIPv4,
                timeout: 22
            )
        }

        let reply = try? decoder.decode(CommandReply.self, from: data)
        guard (200...299).contains(statusCode) else {
            let err = reply?.error ?? "HTTP \(statusCode)"
            let full = reply?.hint.map { "\(err) · \($0)" } ?? err
            throw ShareServerClientError.httpError(full)
        }
        return ShareWakeOutcome(
            verified: reply?.verified ?? false,
            alreadyOnline: reply?.alreadyOnline ?? false
        )
    }

    func sendYouTubeURL(_ urlString: String, to endpoint: ShareServerEndpoint) async throws -> ShareSendOutcome {
        let resolvedIPv4 = endpoint.resolveIPv4()
        let started = ContinuousClock.now
        let requestId = UUID().uuidString.lowercased()
        let body = try encoder.encode(YouTubeURLRequest(youtubeURL: urlString))

        var controlKey = try await fetchControlKey(endpoint: endpoint, resolvedIPv4: resolvedIPv4)
        var (data, statusCode) = try await postCommand(
            body: body,
            controlKey: controlKey,
            requestId: requestId,
            endpoint: endpoint,
            resolvedIPv4: resolvedIPv4
        )

        if statusCode == 403 {
            controlKey = try await fetchControlKey(endpoint: endpoint, resolvedIPv4: resolvedIPv4)
            (data, statusCode) = try await postCommand(
                body: body,
                controlKey: controlKey,
                requestId: requestId,
                endpoint: endpoint,
                resolvedIPv4: resolvedIPv4
            )
        }

        let elapsed = started.duration(to: .now)
        let roundtripMs = Int((Double(elapsed.components.seconds) * 1000) + (Double(elapsed.components.attoseconds) / 1e15))
        let reply = try? decoder.decode(CommandReply.self, from: data)

        guard (200...299).contains(statusCode) else {
            let err = reply?.error ?? "HTTP \(statusCode)"
            let full = reply?.hint.map { "\(err) · \($0)" } ?? err
            throw ShareServerClientError.httpError(full)
        }

        return ShareSendOutcome(roundtripMs: max(0, roundtripMs), profileConfirmed: reply?.profileConfirmed)
    }

    private func fetchControlKey(endpoint: ShareServerEndpoint, resolvedIPv4: String) async throws -> String {
        if let shareURL = endpoint.url(path: "/api/share", resolvedIPv4: resolvedIPv4) {
            var req = URLRequest(url: shareURL, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: 5)
            req.httpMethod = "GET"
            if let (data, code) = try? await perform(req),
               (200...299).contains(code),
               let parsed = try? decoder.decode(ShareConfigPayload.self, from: data),
               let key = parsed.key, !key.isEmpty
            {
                return key
            }
        }

        guard let rootURL = endpoint.url(path: "/", resolvedIPv4: resolvedIPv4) else {
            throw ShareServerClientError.invalidEndpoint
        }
        var rootReq = URLRequest(url: rootURL, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: 5)
        rootReq.httpMethod = "GET"
        let (data, code) = try await perform(rootReq)
        guard (200...299).contains(code),
              let html = String(data: data, encoding: .utf8),
              let key = extractControlKey(fromHTML: html)
        else {
            throw ShareServerClientError.missingControlKey
        }
        return key
    }

    private func postCommand(
        body: Data,
        controlKey: String,
        requestId: String,
        endpoint: ShareServerEndpoint,
        resolvedIPv4: String,
        timeout: TimeInterval = 45
    ) async throws -> (Data, Int) {
        guard let url = endpoint.url(path: "/api/command", resolvedIPv4: resolvedIPv4) else {
            throw ShareServerClientError.invalidEndpoint
        }
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: timeout)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(controlKey, forHTTPHeaderField: "X-Remote-Key")
        req.setValue(requestId, forHTTPHeaderField: "X-Request-ID")
        req.httpBody = body
        return try await perform(req)
    }

    private func perform(_ request: URLRequest) async throws -> (Data, Int) {
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw ShareServerClientError.networkError("Risposta HTTP non valida.")
            }
            return (data, http.statusCode)
        } catch let error as ShareServerClientError {
            throw error
        } catch let urlError as URLError {
            switch urlError.code {
            case .timedOut:
                throw ShareServerClientError.networkError("Tempo scaduto in attesa del Raspberry Pi.")
            case .cannotConnectToHost, .cannotFindHost, .networkConnectionLost, .notConnectedToInternet:
                throw ShareServerClientError.networkError("Server non raggiungibile sulla Wi-Fi locale.")
            default:
                throw ShareServerClientError.networkError(urlError.localizedDescription)
            }
        } catch {
            throw ShareServerClientError.networkError(error.localizedDescription)
        }
    }

    private func extractControlKey(fromHTML html: String) -> String? {
        let marker = "const controlKey='"
        guard let start = html.range(of: marker) else { return nil }
        let rest = html[start.upperBound...]
        guard let end = rest.firstIndex(of: "'") else { return nil }
        let key = String(rest[..<end])
        return key.isEmpty ? nil : key
    }
}
