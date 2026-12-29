import Darwin
import Foundation

/// Configurazione di rete del server Smart TV sulla LAN locale.
///
/// `server.py` valida che l'header `Host` corrisponda all'indirizzo IPv4 locale
/// dell'interfaccia di rete (o `localhost` su `127.0.0.1`) e includa la porta esplicita.
/// Questa struttura normalizza gli input dell'utente e risolve eventuali nomi mDNS (`.local`)
/// nel corrispondente indirizzo IPv4 prima di inviare richieste HTTP.
struct ServerEndpoint: Equatable, Hashable, Sendable {
    static let defaultPort = 8765
    static let demoPort = 8766

    let host: String
    let port: Int

    var displayAddress: String {
        "http://\(host):\(port)"
    }

    /// Costruisce un `ServerEndpoint` a partire da IP, nome host o URL completo.
    static func parse(hostInput: String, portInput: String? = nil) -> ServerEndpoint? {
        var raw = hostInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return nil }

        // Permette di incollare direttamente un URL tipo "http://192.168.1.50:8765/"
        if !raw.contains("://") {
            raw = "http://" + raw
        }
        guard let components = URLComponents(string: raw),
              let parsedHost = components.host?.trimmingCharacters(in: .whitespacesAndNewlines),
              !parsedHost.isEmpty
        else {
            return nil
        }

        let explicitPort: Int?
        if let p = components.port {
            explicitPort = p
        } else if let portInput, !portInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            explicitPort = Int(portInput.trimmingCharacters(in: .whitespacesAndNewlines))
        } else {
            explicitPort = defaultPort
        }

        guard let finalPort = explicitPort, (1...65535).contains(finalPort) else {
            return nil
        }

        // Normalizza "localhost" in "127.0.0.1" per evitare risoluzioni IPv6 ::1 verso server IPv4.
        let normalizedHost = parsedHost.lowercased() == "localhost" ? "127.0.0.1" : parsedHost
        return ServerEndpoint(host: normalizedHost, port: finalPort)
    }

    func url(path: String, queryItems: [URLQueryItem] = [], resolvedIPv4: String? = nil) -> URL? {
        var components = URLComponents()
        components.scheme = "http"
        components.host = resolvedIPv4 ?? host
        components.port = port
        components.path = path.hasPrefix("/") ? path : "/" + path
        if !queryItems.isEmpty {
            components.queryItems = queryItems
        }
        return components.url
    }

    /// Risolve un nome host (es. `raspberrypi.local`) in IPv4 per compatibilità con `Handler.valid_host()`.
    func resolveIPv4() -> String {
        if Self.isIPv4Address(host) {
            return host
        }
        var hints = addrinfo()
        hints.ai_family = AF_INET
        hints.ai_socktype = SOCK_STREAM

        var infoPtr: UnsafeMutablePointer<addrinfo>?
        let status = getaddrinfo(host, String(port), &hints, &infoPtr)
        guard status == 0, let first = infoPtr else {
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

    static func isIPv4Address(_ value: String) -> Bool {
        var addr = in_addr()
        return value.withCString { inet_pton(AF_INET, $0, &addr) == 1 }
    }
}
