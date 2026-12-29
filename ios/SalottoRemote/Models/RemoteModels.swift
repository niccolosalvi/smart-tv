import Foundation

/// Sorgenti e viste del telecomando, allineate a `view_state.py` (`SOURCES`).
enum TVSource: String, CaseIterable, Codable, Identifiable, Hashable, Sendable {
    case tv
    case youtube
    case netflix
    case primevideo
    case pc
    case screen
    case unknown

    var id: String { rawValue }

    /// Ordine dei 6 pulsanti sorgente principali nella barra superiore.
    static let primarySources: [TVSource] = [
        .tv, .youtube, .netflix, .primevideo, .pc, .screen
    ]

    /// Etichetta compatta per i pulsanti sorgente.
    var shortTitle: String {
        switch self {
        case .tv: "TV"
        case .youtube: "YouTube"
        case .netflix: "Netflix"
        case .primevideo: "Prime Video"
        case .pc: "PC · HDMI"
        case .screen: "Condividi"
        case .unknown: "Tutti"
        }
    }

    /// Nome esteso mostrato nel selettore vista manuale e nei titoli di sezione.
    var menuTitle: String {
        switch self {
        case .tv: "TV · canali"
        case .youtube: "YouTube"
        case .netflix: "Netflix"
        case .primevideo: "Prime Video"
        case .pc: "PC · HDMI 1"
        case .screen: "Schermo PC · rete"
        case .unknown: "Tutti i comandi"
        }
    }

    var sectionHeading: String {
        switch self {
        case .unknown: "Tutti i comandi"
        case .tv: "Comandi · TV"
        case .youtube: "Comandi · YouTube"
        case .netflix: "Comandi · Netflix"
        case .primevideo: "Comandi · Prime Video"
        case .pc: "Comandi · PC · HDMI 1"
        case .screen: "Comandi · Schermo PC · rete"
        }
    }

    var accessibilityActionLabel: String {
        switch self {
        case .tv: "Apri TV antenna"
        case .youtube: "Apri YouTube"
        case .netflix: "Apri Netflix"
        case .primevideo: "Apri Prime Video"
        case .pc: "Apri PC su HDMI 1"
        case .screen: "Apri schermo sulla TV"
        case .unknown: "Mostra tutti i comandi"
        }
    }

    var showsYouTubeControls: Bool {
        self == .youtube || self == .unknown
    }

    var showsAppSearchUnavailableNotice: Bool {
        self == .netflix || self == .primevideo
    }

    var showsNavigationAndMedia: Bool {
        self == .youtube || self == .netflix || self == .primevideo || self == .unknown
    }

    var showsChannelsShortcut: Bool {
        self == .tv || self == .unknown
    }

    var showsDedicatedVolumeSection: Bool {
        self != .tv && self != .unknown
    }

    var showsScreenShareSection: Bool {
        self == .screen || self == .unknown
    }
}

/// Origine dello stato della vista restituito dal server (`view_state.py`).
enum ViewBasis: String, Codable, Hashable, Sendable {
    case tvVerified = "tv_verified"
    case unknown
    case manual
    case lastRequest = "last_request"
    case restored
    case unconfirmed
    case powerRequest = "power_request"
    case powerOnDefault = "power_on_default"

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = (try? container.decode(String.self)) ?? "unknown"
        self = ViewBasis(rawValue: raw) ?? .unknown
    }

    func description(for source: TVSource) -> String {
        if source == .primevideo && (self == .lastRequest || self == .restored) {
            return "Da ultimo comando · stato app non esposto dalla TV"
        }
        switch self {
        case .tvVerified:
            return "Stato reale verificato dalla TV"
        case .unknown:
            return "Sorgente non rilevata · scegli una vista"
        case .manual:
            return "Vista manuale · sorgente non verificata"
        case .lastRequest:
            return "Da ultimo comando · verifica in corso"
        case .restored:
            return "Vista salvata · verifica in corso"
        case .unconfirmed:
            return "Sorgente incerta · tutti i comandi"
        case .powerRequest:
            return "Sorgente non rilevata dopo Power"
        case .powerOnDefault:
            return "Accensione richiesta · vista antenna predefinita"
        }
    }
}

struct TVContext: Codable, Equatable, Sendable {
    let source: TVSource
    let basis: ViewBasis
    let channelRequested: String?
    let updatedAt: String?
    let revision: Int
    let persisted: Bool?

    enum CodingKeys: String, CodingKey {
        case source
        case basis
        case channelRequested = "channel_requested"
        case updatedAt = "updated_at"
        case revision
        case persisted
    }

    init(
        source: TVSource = .unknown,
        basis: ViewBasis = .unknown,
        channelRequested: String? = nil,
        updatedAt: String? = nil,
        revision: Int = 0,
        persisted: Bool? = nil
    ) {
        self.source = source
        self.basis = basis
        self.channelRequested = channelRequested
        self.updatedAt = updatedAt
        self.revision = revision
        self.persisted = persisted
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let rawSource = (try? c.decode(String.self, forKey: .source)) ?? "unknown"
        self.source = TVSource(rawValue: rawSource) ?? .unknown
        self.basis = (try? c.decode(ViewBasis.self, forKey: .basis)) ?? .unknown
        self.channelRequested = try? c.decodeIfPresent(String.self, forKey: .channelRequested)
        self.updatedAt = try? c.decodeIfPresent(String.self, forKey: .updatedAt)
        self.revision = (try? c.decode(Int.self, forKey: .revision)) ?? 0
        self.persisted = try? c.decodeIfPresent(Bool.self, forKey: .persisted)
    }

    var formattedNote: String {
        var note = basis.description(for: source)
        if let channelRequested, !channelRequested.isEmpty {
            note += " · canale richiesto \(channelRequested)"
        }
        if persisted == false && revision > 0 {
            note += " · memoria temporanea"
        }
        return note
    }
}

struct YouTubeProgress: Codable, Equatable, Sendable {
    let videoId: String?
    let currentTime: Double?
    let duration: Double?
    let state: Int?

    enum CodingKeys: String, CodingKey {
        case videoId = "video_id"
        case currentTime = "current_time"
        case duration
        case state
    }
}

struct TVStatusResponse: Codable, Equatable, Sendable {
    let host: String?
    let port: Int?
    let connected: Bool
    let tvOnline: Bool
    let powerState: String
    let activeApp: String?
    let activeAppName: String?
    let youtubeVideoId: String?
    let youtubeProgress: YouTubeProgress?
    let screenActive: Bool
    let context: TVContext?
    let note: String?

    enum CodingKeys: String, CodingKey {
        case host, port, connected
        case tvOnline = "tv_online"
        case powerState = "power_state"
        case activeApp = "active_app"
        case activeAppName = "active_app_name"
        case youtubeVideoId = "youtube_video_id"
        case youtubeProgress = "youtube_progress"
        case screenActive = "screen_active"
        case context, note
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.host = try? c.decodeIfPresent(String.self, forKey: .host)
        self.port = try? c.decodeIfPresent(Int.self, forKey: .port)
        self.connected = (try? c.decode(Bool.self, forKey: .connected)) ?? false
        self.tvOnline = (try? c.decode(Bool.self, forKey: .tvOnline)) ?? false
        self.powerState = (try? c.decode(String.self, forKey: .powerState)) ?? "standby"
        self.activeApp = try? c.decodeIfPresent(String.self, forKey: .activeApp)
        self.activeAppName = try? c.decodeIfPresent(String.self, forKey: .activeAppName)
        self.youtubeVideoId = try? c.decodeIfPresent(String.self, forKey: .youtubeVideoId)
        self.youtubeProgress = try? c.decodeIfPresent(YouTubeProgress.self, forKey: .youtubeProgress)
        self.screenActive = (try? c.decode(Bool.self, forKey: .screenActive)) ?? false
        self.context = try? c.decodeIfPresent(TVContext.self, forKey: .context)
        self.note = try? c.decodeIfPresent(String.self, forKey: .note)
    }

    var activeLabel: String? {
        if let activeAppName, !activeAppName.isEmpty { return activeAppName }
        if screenActive { return "Schermo PC" }
        return nil
    }
}

struct StoryboardSpec: Codable, Equatable, Sendable {
    let level: Int
    let width: Int
    let height: Int
    let count: Int
    let cols: Int
    let rows: Int
    let intervalMs: Int
    let sheetURLTemplate: String

    enum CodingKeys: String, CodingKey {
        case level, width, height, count, cols, rows
        case intervalMs = "interval_ms"
        case sheetURLTemplate = "sheet_url_template"
    }

    var framesPerSheet: Int {
        max(1, cols * rows)
    }

    var totalSheets: Int {
        max(1, Int(ceil(Double(count) / Double(framesPerSheet))))
    }

    func sheetURL(index: Int) -> URL? {
        URL(string: sheetURLTemplate.replacingOccurrences(of: "{M}", with: String(index)))
    }
}

struct YouTubeStoryboardResponse: Codable, Equatable, Sendable {
    let videoId: String
    let title: String
    let duration: Int
    let posterURL: String
    let storyboard: StoryboardSpec?

    enum CodingKeys: String, CodingKey {
        case videoId = "video_id"
        case title
        case duration
        case posterURL = "poster_url"
        case storyboard
    }
}

/// Payload per `POST /api/command`. Ogni caso serializza esattamente UNA chiave JSON,
/// rispettando il vincolo `len(data) == 1` di `server.py`.
enum CommandPayload: Encodable, Equatable, Sendable {
    case key(String)
    case channel(String)
    case app(String)
    case power(PowerAction)
    case volume(Int)
    case volumeLevel(Int)
    case sourcePC
    case screen(ScreenAction)
    case context(TVSource)
    case youtubeSearch(String)
    case youtubeURL(String)
    case youtubeSeek(Int)

    enum PowerAction: String, Sendable {
        case on
        case off
    }

    enum ScreenAction: String, Sendable {
        case open
        case stop
    }

    private enum CodingKeys: String, CodingKey {
        case key, channel, app, power, volume, source, screen, context
        case volumeLevel = "volume_level"
        case youtubeSearch = "youtube_search"
        case youtubeURL = "youtube_url"
        case youtubeSeek = "youtube_seek"
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .key(let code):
            try c.encode(code, forKey: .key)
        case .channel(let number):
            try c.encode(number, forKey: .channel)
        case .app(let appId):
            try c.encode(appId, forKey: .app)
        case .power(let action):
            try c.encode(action.rawValue, forKey: .power)
        case .volume(let delta):
            try c.encode(delta, forKey: .volume)
        case .volumeLevel(let level):
            try c.encode(level, forKey: .volumeLevel)
        case .sourcePC:
            try c.encode("pc", forKey: .source)
        case .screen(let action):
            try c.encode(action.rawValue, forKey: .screen)
        case .context(let source):
            try c.encode(source.rawValue, forKey: .context)
        case .youtubeSearch(let query):
            try c.encode(query, forKey: .youtubeSearch)
        case .youtubeURL(let url):
            try c.encode(url, forKey: .youtubeURL)
        case .youtubeSeek(let seconds):
            try c.encode(seconds, forKey: .youtubeSeek)
        }
    }

    /// Descrizione sicura per il log locale: esclude sempre query e URL YouTube.
    var safeLogDescription: String {
        switch self {
        case .youtubeSeek(let sec):
            return "Salto YouTube a \(YouTubeInputValidator.formatTime(sec))"
        case .youtubeURL:
            return "Avvio link YouTube · URL escluso dai log"
        case .youtubeSearch:
            return "Ricerca YouTube · query esclusa dai log"
        case .screen(.open):
            return "Apri schermo PC nel browser TV"
        case .screen(.stop):
            return "Chiudi schermo PC sulla TV"
        case .sourcePC:
            return "Apri PC · HDMI 1"
        case .volume(let step):
            return "Volume \(step > 0 ? "+" : "")\(step)"
        case .volumeLevel(let level):
            return "Volume a \(level)"
        case .key(let code):
            return code
        case .channel(let num):
            return "Canale \(num)"
        case .app(let appId):
            let name = TVSource(rawValue: appId)?.shortTitle ?? appId
            return "Apri \(name)"
        case .power(.on):
            return "Accendi (Wake-on-LAN)"
        case .power(.off):
            return "Spegni (Power breve)"
        case .context(let src):
            return "Vista \(src.menuTitle)"
        }
    }

    var pendingStatusMessage: String {
        switch self {
        case .context:
            return "Cambio vista…"
        case .youtubeURL:
            return "Avvio video su YouTube…"
        case .youtubeSeek:
            return "Salto al minuto richiesto su YouTube…"
        case .power(.on):
            return "Accensione TV e verifica risposta…"
        case .power(.off):
            return "Invio richiesta di standby…"
        default:
            return "Invio alla TV…"
        }
    }

    var compactPendingToastTitle: String {
        switch self {
        case .context:
            return "Cambio vista…"
        case .youtubeURL:
            return "Avvio YouTube…"
        case .youtubeSeek:
            return "Salto video…"
        case .youtubeSearch:
            return "Ricerca YouTube…"
        case .power(.on):
            return "Accensione TV…"
        case .power(.off):
            return "Spegnimento…"
        default:
            return "Invio…"
        }
    }

    var requestTimeoutSeconds: TimeInterval {
        switch self {
        case .youtubeURL:
            return 45
        default:
            return 25
        }
    }

    var updatesSocketConnectedHint: Bool {
        switch self {
        case .key, .channel, .volume, .sourcePC:
            return true
        default:
            return false
        }
    }
}

struct CommandResponse: Codable, Sendable {
    let status: String?
    let action: String?
    let elapsedMs: Double?
    let serverElapsedMs: Double?
    let requestId: String?
    let appName: String?
    let running: Bool?
    let visible: Bool?
    let verified: Bool?
    let alreadyOnline: Bool?
    let profileConfirmed: Bool?
    let seconds: Int?
    let note: String?
    let context: TVContext?
    let error: String?
    let hint: String?

    enum CodingKeys: String, CodingKey {
        case status, action, running, visible, verified, seconds, note, context, error, hint
        case elapsedMs = "elapsed_ms"
        case serverElapsedMs = "server_elapsed_ms"
        case requestId = "request_id"
        case appName = "app_name"
        case alreadyOnline = "already_online"
        case profileConfirmed = "profile_confirmed"
    }
}

/// Validazione locale per ricerca YouTube, link video e minutaggi (`text_input.py` / `web/keyboard.js`).
enum YouTubeInputValidator {
    static let maxQueryLength = 128
    static let maxURLLength = 512
    static let maxSeekSeconds = 86_400

    private static let allowedHosts: Set<String> = [
        "youtube.com", "www.youtube.com", "m.youtube.com",
        "music.youtube.com", "youtu.be", "www.youtu.be"
    ]

    static func containsDisallowedControlCharacters(_ text: String) -> Bool {
        text.unicodeScalars.contains { scalar in
            if scalar.value == 0x2028 || scalar.value == 0x2029 { return true }
            return scalar.properties.generalCategory == .control
                || scalar.properties.generalCategory == .format
                || scalar.properties.generalCategory == .surrogate
                || scalar.properties.generalCategory == .privateUse
                || scalar.properties.generalCategory == .unassigned
        }
    }

    static func validateQuery(_ value: String) -> String? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, value.count <= maxQueryLength else { return nil }
        guard !containsDisallowedControlCharacters(value) else { return nil }
        return value
    }

    static func extractVideoID(from value: String) -> String? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= maxURLLength else { return nil }
        guard !containsDisallowedControlCharacters(trimmed) else { return nil }

        let lowered = trimmed.lowercased()
        let normalized: String
        if lowered.hasPrefix("http://") || lowered.hasPrefix("https://") {
            normalized = trimmed
        } else if lowered.hasPrefix("youtube.com/")
            || lowered.hasPrefix("www.youtube.com/")
            || lowered.hasPrefix("m.youtube.com/")
            || lowered.hasPrefix("music.youtube.com/")
            || lowered.hasPrefix("youtu.be/")
            || lowered.hasPrefix("www.youtu.be/")
        {
            normalized = "https://" + trimmed
        } else {
            return nil
        }

        guard let components = URLComponents(string: normalized),
              let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = components.host?.lowercased(),
              allowedHosts.contains(host),
              components.user == nil,
              components.password == nil
        else {
            return nil
        }

        var candidate = ""
        let pathParts = components.path.split(separator: "/").map(String.init)
        if host == "youtu.be" || host == "www.youtu.be" {
            candidate = pathParts.first ?? ""
        } else if let queryV = components.queryItems?.first(where: { $0.name == "v" })?.value {
            candidate = queryV
        } else if pathParts.count >= 2, ["shorts", "live", "embed", "v"].contains(pathParts[0]) {
            candidate = pathParts[1]
        }

        return isValidVideoID(candidate) ? candidate : nil
    }

    static func isValidVideoID(_ id: String) -> Bool {
        guard id.count == 11 else { return false }
        return id.unicodeScalars.allSatisfy { scalar in
            (scalar.value >= 48 && scalar.value <= 57) // 0-9
                || (scalar.value >= 65 && scalar.value <= 90) // A-Z
                || (scalar.value >= 97 && scalar.value <= 122) // a-z
                || scalar.value == 95 // _
                || scalar.value == 45 // -
        }
    }

    static func formatTime(_ totalSeconds: Int) -> String {
        let clamped = max(0, totalSeconds)
        let hours = clamped / 3600
        let minutes = (clamped % 3600) / 60
        let seconds = clamped % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, seconds)
        }
        return String(format: "%02d:%02d", minutes, seconds)
    }

    static func parseSeekTime(_ text: String) -> Int? {
        let raw = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return nil }
        if raw.allSatisfy(\.isASCII), raw.allSatisfy(\.isNumber), let value = Int(raw) {
            return (0...maxSeekSeconds).contains(value) ? value : nil
        }
        let parts = raw.split(separator: ":").map { $0.trimmingCharacters(in: .whitespaces) }
        guard parts.count == 2 || parts.count == 3 else { return nil }
        guard parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy(\.isASCII) && $0.allSatisfy(\.isNumber) }) else {
            return nil
        }
        let nums = parts.compactMap(Int.init)
        guard nums.count == parts.count else { return nil }

        let total: Int
        if nums.count == 2 {
            guard nums[1] < 60 else { return nil }
            total = nums[0] * 60 + nums[1]
        } else {
            guard nums[1] < 60, nums[2] < 60 else { return nil }
            total = nums[0] * 3600 + nums[1] * 60 + nums[2]
        }
        return (0...maxSeekSeconds).contains(total) ? total : nil
    }

    static func validateChannelNumber(_ value: String) -> String? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...4).contains(trimmed.count),
              trimmed.allSatisfy(\.isASCII),
              trimmed.allSatisfy(\.isNumber),
              let numeric = Int(trimmed),
              numeric > 0
        else {
            return nil
        }
        return trimmed
    }
}
