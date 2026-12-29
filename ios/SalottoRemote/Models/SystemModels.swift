import Foundation

struct MemoryInfo: Codable, Equatable, Sendable {
    let totalMB: Double?
    let availableMB: Double?

    enum CodingKeys: String, CodingKey {
        case totalMB = "total_mb"
        case availableMB = "available_mb"
    }
}

struct ServiceUnitStatus: Codable, Equatable, Sendable {
    let available: Bool
    let active: String?
    let enabled: Bool?
    let nextRun: String?

    enum CodingKeys: String, CodingKey {
        case available, active, enabled
        case nextRun = "next_run"
    }
}

struct HealthResponse: Codable, Equatable, Sendable {
    let status: String
    let session: String
    let checkedAt: String
    let hostname: String
    let isRaspberry: Bool
    let model: String?
    let startedAt: String?
    let serverUptimeSeconds: Int?
    let hostUptimeSeconds: Int?
    let processMemoryMB: Double?
    let memory: MemoryInfo?
    let commandBusy: Bool
    let service: ServiceUnitStatus?
    let refreshTimer: ServiceUnitStatus?

    enum CodingKeys: String, CodingKey {
        case status, session, hostname, model, memory, service
        case checkedAt = "checked_at"
        case isRaspberry = "is_raspberry"
        case startedAt = "started_at"
        case serverUptimeSeconds = "server_uptime_seconds"
        case hostUptimeSeconds = "host_uptime_seconds"
        case processMemoryMB = "process_memory_mb"
        case commandBusy = "command_busy"
        case refreshTimer = "refresh_timer"
    }

    var deviceDisplayName: String {
        if let model, !model.isEmpty { return model }
        return hostname
    }

    var hostLabel: String {
        isRaspberry ? "Raspberry" : "Dispositivo server"
    }

    static func formatUptime(_ seconds: Int?) -> String {
        guard let seconds, seconds >= 0 else { return "Non disponibile" }
        let days = seconds / 86_400
        let hours = (seconds % 86_400) / 3600
        let minutes = (seconds % 3600) / 60
        return "\(days) g \(hours) h \(minutes) min"
    }
}

struct ShareConfigResponse: Codable, Equatable, Sendable {
    let available: Bool
    let port: Int?
    let key: String?
    let server: String?
    let receiverURL: String?
    let wsURL: String?
    let httpsURL: String?
    let receiverConnected: Bool?
    let senderConnected: Bool?
    let nativeAvailable: Bool?
    let tizenReceiverAvailable: Bool?

    enum CodingKeys: String, CodingKey {
        case available, port, key, server
        case receiverURL = "receiver_url"
        case wsURL = "ws_url"
        case httpsURL = "https_url"
        case receiverConnected = "receiver_connected"
        case senderConnected = "sender_connected"
        case nativeAvailable = "native_available"
        case tizenReceiverAvailable = "tizen_receiver_available"
    }
}

struct LogEvent: Codable, Equatable, Sendable {
    let id: Int
    let timestamp: String
    let sender: String
    let message: String
    let level: String
    let requestId: String?

    enum CodingKeys: String, CodingKey {
        case id, timestamp, sender, message, level
        case requestId = "request_id"
    }
}

struct LogsResponse: Codable, Equatable, Sendable {
    let epoch: String
    let cursor: Int
    let events: [LogEvent]
    let reset: Bool
}

struct LocalLogEntry: Identifiable, Equatable, Sendable {
    enum Level: String, Sendable {
        case info
        case warning
        case error

        init(rawLevel: String) {
            switch rawLevel.lowercased() {
            case "error": self = .error
            case "warning": self = .warning
            default: self = .info
            }
        }
    }

    let id: UUID
    let timestamp: String
    let clockDisplay: String
    let sender: String
    let message: String
    let requestId: String?
    let level: Level

    init(
        timestamp: String = ISO8601DateFormatter.fractionalSeconds.string(from: Date()),
        sender: String,
        message: String,
        requestId: String? = nil,
        level: Level = .info
    ) {
        self.id = UUID()
        self.timestamp = timestamp
        self.clockDisplay = Self.formatClock(from: timestamp)
        self.sender = sender
        self.message = message
        self.requestId = requestId
        self.level = level
    }

    var shortRequestId: String? {
        guard let requestId, !requestId.isEmpty else { return nil }
        return String(requestId.suffix(8))
    }

    var clipboardLine: String {
        let reqPart = shortRequestId.map { " #\($0)" } ?? ""
        return "\(timestamp) [\(sender)]\(reqPart) \(message)"
    }

    private static func formatClock(from iso: String) -> String {
        let date = ISO8601DateFormatter.fractionalSeconds.date(from: iso)
            ?? ISO8601DateFormatter.standard.date(from: iso)
        guard let date else { return iso }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "it_IT")
        formatter.dateFormat = "HH:mm:ss.SSS"
        return formatter.string(from: date)
    }
}

extension ISO8601DateFormatter {
    nonisolated(unsafe) static let fractionalSeconds: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    nonisolated(unsafe) static let standard: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()
}

enum AppAppearance: String, CaseIterable, Identifiable, Sendable {
    case system
    case dark
    case light

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: "Sistema"
        case .dark: "Scuro"
        case .light: "Chiaro"
        }
    }
}
