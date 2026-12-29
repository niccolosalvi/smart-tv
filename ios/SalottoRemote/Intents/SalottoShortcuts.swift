import AppIntents
import Foundation

// MARK: - Shared Intent Bridge

enum SalottoIntentError: Error, CustomLocalizedStringResourceConvertible {
    case invalidChannel
    case invalidYouTubeURL
    case commandFailed(String)

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .invalidChannel:
            return "Inserisci un numero di canale da 1 a 9999."
        case .invalidYouTubeURL:
            return "Il link fornito non è un video YouTube valido."
        case .commandFailed(let detail):
            return "Non sono riuscito a completare il comando: \(detail)"
        }
    }
}

/// Bridge leggero per eseguire comandi TV dagli App Intents (Siri / Comandi Rapidi)
/// riutilizzando `SmartTVClient` e l'indirizzo del server salvato dall'app principale.
enum SalottoIntentBridge {
    private static let hostKey = "salotto_server_host"
    private static let portKey = "salotto_server_port"
    private static let fallbackHost = "raspberrypi.local"

    static func resolveEndpoint() -> ServerEndpoint {
        let savedHost = UserDefaults.standard.string(forKey: hostKey)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let savedPort = UserDefaults.standard.integer(forKey: portKey)
        let port = (1...65535).contains(savedPort) ? savedPort : ServerEndpoint.defaultPort
        if let savedHost, !savedHost.isEmpty {
            return ServerEndpoint(host: savedHost, port: port)
        }
        return ServerEndpoint(host: fallbackHost, port: ServerEndpoint.defaultPort)
    }

    @discardableResult
    static func send(_ payload: CommandPayload) async throws -> CommandExecutionResult {
        let client = SmartTVClient()
        await client.configure(endpoint: resolveEndpoint())
        let requestId = UUID().uuidString.lowercased()
        do {
            let execution = try await client.sendCommand(payload, requestId: requestId)
            guard (200...299).contains(execution.statusCode) else {
                let err = execution.response.error ?? "HTTP \(execution.statusCode)"
                let full = execution.response.hint.map { "\(err) · \($0)" } ?? err
                throw SalottoIntentError.commandFailed(full)
            }
            return execution
        } catch let intentError as SalottoIntentError {
            throw intentError
        } catch {
            throw SalottoIntentError.commandFailed(error.localizedDescription)
        }
    }

    static func ensureTVAwakeIfNeeded() async throws -> Bool {
        let client = SmartTVClient()
        await client.configure(endpoint: resolveEndpoint())
        let status: TVStatusResponse
        do {
            status = try await client.fetchStatus()
        } catch {
            throw SalottoIntentError.commandFailed(error.localizedDescription)
        }
        guard !status.tvOnline else { return false }

        let wake: CommandExecutionResult
        do {
            wake = try await client.sendCommand(.power(.on), requestId: UUID().uuidString.lowercased())
        } catch {
            throw SalottoIntentError.commandFailed(error.localizedDescription)
        }
        guard (200...299).contains(wake.statusCode) else {
            let err = wake.response.error ?? "HTTP \(wake.statusCode)"
            throw SalottoIntentError.commandFailed(err)
        }

        if wake.response.verified != true && wake.response.alreadyOnline != true {
            var online = false
            for _ in 0..<7 {
                try? await Task.sleep(for: .seconds(1.2))
                if let polled = try? await client.fetchStatus(), polled.tvOnline {
                    online = true
                    break
                }
            }
            guard online else {
                throw SalottoIntentError.commandFailed("La TV non ha risposto al risveglio.")
            }
        }

        if wake.response.alreadyOnline != true {
            try? await Task.sleep(for: .seconds(2.2))
            return true
        }
        return false
    }
}

// MARK: - App Enums for Siri Parameters

enum TVShortcutSource: String, AppEnum {
    case tv
    case youtube
    case netflix
    case primevideo
    case pc

    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Sorgente TV")

    static let caseDisplayRepresentations: [TVShortcutSource: DisplayRepresentation] = [
        .tv: DisplayRepresentation(title: "TV", synonyms: ["Antenna", "Canali TV", "Digitale terrestre"]),
        .youtube: DisplayRepresentation(title: "YouTube"),
        .netflix: DisplayRepresentation(title: "Netflix"),
        .primevideo: DisplayRepresentation(title: "Prime Video", synonyms: ["Amazon Prime", "Prime"]),
        .pc: DisplayRepresentation(title: "PC", synonyms: ["HDMI", "HDMI 1", "Computer"])
    ]

    var payload: CommandPayload {
        switch self {
        case .tv: .key("KEY_TV")
        case .youtube: .app("youtube")
        case .netflix: .app("netflix")
        case .primevideo: .app("primevideo")
        case .pc: .sourcePC
        }
    }

    var spokenName: String {
        switch self {
        case .tv: "TV"
        case .youtube: "YouTube"
        case .netflix: "Netflix"
        case .primevideo: "Prime Video"
        case .pc: "PC su HDMI"
        }
    }
}

enum TVPresetChannel: String, AppEnum {
    case rai1 = "1"
    case rai2 = "2"
    case rai3 = "3"
    case rete4 = "4"
    case canale5 = "5"
    case italia1 = "6"
    case la7 = "7"
    case tv8 = "8"
    case nove = "9"
    case rai4 = "21"
    case iris = "22"
    case raiMovie = "24"
    case cielo = "26"
    case focus = "35"
    case skyTG24 = "50"

    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Canale TV")

    static let caseDisplayRepresentations: [TVPresetChannel: DisplayRepresentation] = [
        .rai1: DisplayRepresentation(title: "Rai 1", synonyms: ["Rai Uno", "Canale 1"]),
        .rai2: DisplayRepresentation(title: "Rai 2", synonyms: ["Rai Due", "Canale 2"]),
        .rai3: DisplayRepresentation(title: "Rai 3", synonyms: ["Rai Tre", "Canale 3"]),
        .rete4: DisplayRepresentation(title: "Rete 4", synonyms: ["Rete Quattro", "Canale 4"]),
        .canale5: DisplayRepresentation(title: "Canale 5", synonyms: ["Canale Cinque"]),
        .italia1: DisplayRepresentation(title: "Italia 1", synonyms: ["Italia Uno", "Canale 6"]),
        .la7: DisplayRepresentation(title: "La7", synonyms: ["La Sette", "Canale 7"]),
        .tv8: DisplayRepresentation(title: "TV8", synonyms: ["TV Otto", "Canale 8"]),
        .nove: DisplayRepresentation(title: "Nove", synonyms: ["Canale 9"]),
        .rai4: DisplayRepresentation(title: "Rai 4", synonyms: ["Rai Quattro", "Canale 21"]),
        .iris: DisplayRepresentation(title: "Iris", synonyms: ["Canale 22"]),
        .raiMovie: DisplayRepresentation(title: "Rai Movie", synonyms: ["Canale 24"]),
        .cielo: DisplayRepresentation(title: "Cielo", synonyms: ["Canale 26"]),
        .focus: DisplayRepresentation(title: "Focus", synonyms: ["Canale 35"]),
        .skyTG24: DisplayRepresentation(title: "Sky TG24", synonyms: ["Canale 50"])
    ]

    var displayName: String {
        switch self {
        case .rai1: "Rai 1"
        case .rai2: "Rai 2"
        case .rai3: "Rai 3"
        case .rete4: "Rete 4"
        case .canale5: "Canale 5"
        case .italia1: "Italia 1"
        case .la7: "La7"
        case .tv8: "TV8"
        case .nove: "Nove"
        case .rai4: "Rai 4"
        case .iris: "Iris"
        case .raiMovie: "Rai Movie"
        case .cielo: "Cielo"
        case .focus: "Focus"
        case .skyTG24: "Sky TG24"
        }
    }
}

enum TVVolumeDirection: String, AppEnum {
    case up
    case down

    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Direzione volume")

    static let caseDisplayRepresentations: [TVVolumeDirection: DisplayRepresentation] = [
        .up: DisplayRepresentation(title: "Alza"),
        .down: DisplayRepresentation(title: "Abbassa")
    ]
}

// MARK: - Power Intents

struct TurnOnTVIntent: AppIntent {
    static let title: LocalizedStringResource = "Accendi la TV"
    static let description = IntentDescription("Accende la TV in salotto tramite Wake-on-LAN.")
    static let openAppWhenRun: Bool = false

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let execution = try await SalottoIntentBridge.send(.power(.on))
        if execution.response.verified == true || execution.response.alreadyOnline == true {
            return .result(dialog: "TV accesa.")
        }
        return .result(dialog: "Risveglio inviato alla TV.")
    }
}

struct TurnOffTVIntent: AppIntent {
    static let title: LocalizedStringResource = "Spegni la TV"
    static let description = IntentDescription("Mette in standby la TV in salotto.")
    static let openAppWhenRun: Bool = false

    func perform() async throws -> some IntentResult & ProvidesDialog {
        try await SalottoIntentBridge.send(.power(.off))
        return .result(dialog: "Spegnimento inviato alla TV.")
    }
}

// MARK: - Volume & Mute Intents

struct ToggleMuteTVIntent: AppIntent {
    static let title: LocalizedStringResource = "Muto TV"
    static let description = IntentDescription("Attiva o disattiva il muto sulla TV.")
    static let openAppWhenRun: Bool = false

    func perform() async throws -> some IntentResult & ProvidesDialog {
        try await SalottoIntentBridge.send(.key("KEY_MUTE"))
        return .result(dialog: "Muto inviato alla TV.")
    }
}

struct VolumeUpTVIntent: AppIntent {
    static let title: LocalizedStringResource = "Alza il volume della TV"
    static let description = IntentDescription("Alza il volume della TV di 4 tacche.")
    static let openAppWhenRun: Bool = false

    func perform() async throws -> some IntentResult & ProvidesDialog {
        try await SalottoIntentBridge.send(.volume(4))
        return .result(dialog: "Volume alzato.")
    }
}

struct VolumeDownTVIntent: AppIntent {
    static let title: LocalizedStringResource = "Abbassa il volume della TV"
    static let description = IntentDescription("Abbassa il volume della TV di 4 tacche.")
    static let openAppWhenRun: Bool = false

    func perform() async throws -> some IntentResult & ProvidesDialog {
        try await SalottoIntentBridge.send(.volume(-4))
        return .result(dialog: "Volume abbassato.")
    }
}

struct AdjustVolumeTVIntent: AppIntent {
    static let title: LocalizedStringResource = "Regola il volume della TV"
    static let description = IntentDescription("Alza o abbassa il volume della TV di un numero personalizzato di tacche.")
    static let openAppWhenRun: Bool = false

    @Parameter(title: "Direzione", default: .up)
    var direction: TVVolumeDirection

    @Parameter(title: "Tacche", default: 4, inclusiveRange: (1, 15))
    var steps: Int

    static var parameterSummary: some ParameterSummary {
        Summary("\(\.$direction) il volume della TV di \(\.$steps) tacche")
    }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let clamped = min(max(steps, 1), 15)
        let delta = direction == .up ? clamped : -clamped
        try await SalottoIntentBridge.send(.volume(delta))
        let verb = direction == .up ? "alzato" : "abbassato"
        return .result(dialog: "Volume \(verb) di \(clamped).")
    }
}

// MARK: - Playback Intents

struct PauseTVIntent: AppIntent {
    static let title: LocalizedStringResource = "Metti in pausa la TV"
    static let description = IntentDescription("Invia il comando Pausa alla TV.")
    static let openAppWhenRun: Bool = false

    func perform() async throws -> some IntentResult & ProvidesDialog {
        try await SalottoIntentBridge.send(.key("KEY_PAUSE"))
        return .result(dialog: "Pausa inviata alla TV.")
    }
}

struct PlayTVIntent: AppIntent {
    static let title: LocalizedStringResource = "Riprendi la TV"
    static let description = IntentDescription("Invia il comando Play alla TV.")
    static let openAppWhenRun: Bool = false

    func perform() async throws -> some IntentResult & ProvidesDialog {
        try await SalottoIntentBridge.send(.key("KEY_PLAY"))
        return .result(dialog: "Play inviato alla TV.")
    }
}

// MARK: - Channel & Source Intents

struct SwitchPresetChannelIntent: AppIntent {
    static let title: LocalizedStringResource = "Cambia canale TV"
    static let description = IntentDescription("Sintonizza la TV su uno dei principali canali italiani.")
    static let openAppWhenRun: Bool = false

    @Parameter(title: "Canale")
    var channel: TVPresetChannel

    static var parameterSummary: some ParameterSummary {
        Summary("Metti \(\.$channel) sulla TV")
    }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let woke = try await SalottoIntentBridge.ensureTVAwakeIfNeeded()
        try await SalottoIntentBridge.send(.channel(channel.rawValue))
        return .result(dialog: woke ? "TV accesa e \(channel.displayName) sintonizzato." : "\(channel.displayName) sintonizzato.")
    }
}

struct TuneChannelNumberIntent: AppIntent {
    static let title: LocalizedStringResource = "Sintonizza numero canale"
    static let description = IntentDescription("Accende la TV se in standby e la sintonizza su un qualsiasi numero di canale da 1 a 9999.")
    static let openAppWhenRun: Bool = false

    @Parameter(title: "Numero canale", inclusiveRange: (1, 9999))
    var channelNumber: Int

    static var parameterSummary: some ParameterSummary {
        Summary("Sintonizza il canale \(\.$channelNumber)")
    }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard (1...9999).contains(channelNumber) else {
            throw SalottoIntentError.invalidChannel
        }
        let woke = try await SalottoIntentBridge.ensureTVAwakeIfNeeded()
        try await SalottoIntentBridge.send(.channel(String(channelNumber)))
        return .result(dialog: woke ? "TV accesa e canale \(channelNumber) inviato." : "Canale \(channelNumber) inviato alla TV.")
    }
}

struct OpenSourceOnTVIntent: AppIntent {
    static let title: LocalizedStringResource = "Apri app o sorgente sulla TV"
    static let description = IntentDescription("Accende la TV se in standby e apre YouTube, Netflix, Prime Video, TV antenna o PC HDMI.")
    static let openAppWhenRun: Bool = false

    @Parameter(title: "Sorgente")
    var source: TVShortcutSource

    static var parameterSummary: some ParameterSummary {
        Summary("Apri \(\.$source) sulla TV")
    }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let woke = try await SalottoIntentBridge.ensureTVAwakeIfNeeded()
        try await SalottoIntentBridge.send(source.payload)
        return .result(dialog: woke ? "TV accesa e \(source.spokenName) aperto." : "\(source.spokenName) aperto sulla TV.")
    }
}

// MARK: - YouTube Automation Intent (Shortcuts App)

struct SendYouTubeLinkTVIntent: AppIntent {
    static let title: LocalizedStringResource = "Avvia video YouTube sulla TV"
    static let description = IntentDescription("Accende la TV se in standby e avvia il link YouTube indicato.")
    static let openAppWhenRun: Bool = false

    @Parameter(title: "Link YouTube")
    var videoURL: String

    @Parameter(title: "Accendi TV se spenta", default: true)
    var wakeIfNeeded: Bool

    static var parameterSummary: some ParameterSummary {
        Summary("Avvia \(\.$videoURL) su YouTube TV") {
            \.$wakeIfNeeded
        }
    }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let trimmed = videoURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard YouTubeInputValidator.extractVideoID(from: trimmed) != nil else {
            throw SalottoIntentError.invalidYouTubeURL
        }
        var woke = false
        if wakeIfNeeded {
            woke = try await SalottoIntentBridge.ensureTVAwakeIfNeeded()
        }
        try await SalottoIntentBridge.send(.youtubeURL(trimmed))
        return .result(dialog: woke ? "TV accesa e video avviato su YouTube." : "Video avviato su YouTube.")
    }
}

// MARK: - App Shortcuts Provider (Siri Voice Phrases)

struct SalottoAppShortcuts: AppShortcutsProvider {
    static var shortcutTileColor: ShortcutTileColor { .navy }

    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: TurnOnTVIntent(),
            phrases: [
                "Accendi la TV con \(.applicationName)",
                "Accendi la TV in \(.applicationName)",
                "Accendi \(.applicationName)"
            ],
            shortTitle: "Accendi TV",
            systemImageName: "power"
        )

        AppShortcut(
            intent: TurnOffTVIntent(),
            phrases: [
                "Spegni la TV con \(.applicationName)",
                "Spegni la TV in \(.applicationName)",
                "Spegni \(.applicationName)"
            ],
            shortTitle: "Spegni TV",
            systemImageName: "power.circle"
        )

        AppShortcut(
            intent: ToggleMuteTVIntent(),
            phrases: [
                "Metti muto sulla TV con \(.applicationName)",
                "Silenzia la TV con \(.applicationName)",
                "Muto con \(.applicationName)"
            ],
            shortTitle: "Muto TV",
            systemImageName: "speaker.slash.fill"
        )

        AppShortcut(
            intent: VolumeUpTVIntent(),
            phrases: [
                "Alza il volume della TV con \(.applicationName)",
                "Alza il volume su \(.applicationName)"
            ],
            shortTitle: "Alza volume",
            systemImageName: "speaker.plus.fill"
        )

        AppShortcut(
            intent: VolumeDownTVIntent(),
            phrases: [
                "Abbassa il volume della TV con \(.applicationName)",
                "Abbassa il volume su \(.applicationName)"
            ],
            shortTitle: "Abbassa volume",
            systemImageName: "speaker.minus.fill"
        )

        AppShortcut(
            intent: PauseTVIntent(),
            phrases: [
                "Metti in pausa la TV con \(.applicationName)",
                "Pausa sulla TV con \(.applicationName)"
            ],
            shortTitle: "Pausa TV",
            systemImageName: "pause.fill"
        )

        AppShortcut(
            intent: PlayTVIntent(),
            phrases: [
                "Riprendi la TV con \(.applicationName)",
                "Play sulla TV con \(.applicationName)"
            ],
            shortTitle: "Play TV",
            systemImageName: "play.fill"
        )

        AppShortcut(
            intent: SwitchPresetChannelIntent(),
            phrases: [
                "Metti \(\.$channel) su \(.applicationName)",
                "Cambia su \(\.$channel) con \(.applicationName)"
            ],
            shortTitle: "Cambia canale",
            systemImageName: "tv.fill"
        )

        AppShortcut(
            intent: OpenSourceOnTVIntent(),
            phrases: [
                "Apri \(\.$source) sulla TV con \(.applicationName)",
                "Passa a \(\.$source) con \(.applicationName)"
            ],
            shortTitle: "Apri app TV",
            systemImageName: "play.tv.fill"
        )
    }
}
