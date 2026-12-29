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

    /// Legge il palinsesto dal server; non invia comandi e funziona anche con la TV spenta.
    static func fetchGuideChannel(_ number: String) async throws -> EPGFullChannel? {
        let client = SmartTVClient()
        await client.configure(endpoint: resolveEndpoint())
        do {
            return try await client.fetchFullEPG().channels.first { $0.number == number }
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

/// Tutti i canali di `ChannelCatalog`. App Intents richiede casi e nomi letterali per riconoscerli nelle frasi di Siri.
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
    case canale20Mediaset = "20"
    case rai4 = "21"
    case iris = "22"
    case rai5 = "23"
    case raiMovie = "24"
    case raiPremium = "25"
    case cielo = "26"
    case twentyseven = "27"
    case tv2000 = "28"
    case la7d = "29"
    case la5 = "30"
    case realTime = "31"
    case foodNetwork = "33"
    case cine34 = "34"
    case focus = "35"
    case rtl1025 = "36"
    case warnerTV = "37"
    case giallo = "38"
    case topCrime = "39"
    case boing = "40"
    case k2 = "41"
    case raiGulp = "42"
    case raiYoyo = "43"
    case frisbee = "44"
    case cartoonito = "46"
    case superTV = "47"
    case raiNews24 = "48"
    case mediasetItalia2 = "49"
    case skyTG24 = "50"
    case tgcom24 = "51"
    case dmax = "52"
    case raiStoria = "54"
    case hgtv = "56"
    case raiSport = "58"
    case sportitalia = "60"
    case r101TV = "67"

    // Gli stessi canali per numero. Xcode addestra Siri solo sui titoli, non sui sinonimi:
    // senza questi casi "Canale 8 in TV" finisce in una ricerca web. Il titolo è il solo numero,
    // la parola "Canale" sta nella frase: con 45 titoli "Canale N" Siri chiedeva quale canale.
    case number1 = "n1"
    case number2 = "n2"
    case number3 = "n3"
    case number4 = "n4"
    case number5 = "n5"
    case number6 = "n6"
    case number7 = "n7"
    case number8 = "n8"
    case number9 = "n9"
    case number20 = "n20"
    case number21 = "n21"
    case number22 = "n22"
    case number23 = "n23"
    case number24 = "n24"
    case number25 = "n25"
    case number26 = "n26"
    case number27 = "n27"
    case number28 = "n28"
    case number29 = "n29"
    case number30 = "n30"
    case number31 = "n31"
    case number33 = "n33"
    case number34 = "n34"
    case number35 = "n35"
    case number36 = "n36"
    case number37 = "n37"
    case number38 = "n38"
    case number39 = "n39"
    case number40 = "n40"
    case number41 = "n41"
    case number42 = "n42"
    case number43 = "n43"
    case number44 = "n44"
    case number46 = "n46"
    case number47 = "n47"
    case number48 = "n48"
    case number49 = "n49"
    case number50 = "n50"
    case number51 = "n51"
    case number52 = "n52"
    case number54 = "n54"
    case number56 = "n56"
    case number58 = "n58"
    case number60 = "n60"
    case number67 = "n67"

    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Canale TV")

    static let caseDisplayRepresentations: [TVPresetChannel: DisplayRepresentation] = [
        .rai1: DisplayRepresentation(title: "Rai 1", synonyms: ["Rai Uno"]),
        .rai2: DisplayRepresentation(title: "Rai 2", synonyms: ["Rai Due"]),
        .rai3: DisplayRepresentation(title: "Rai 3", synonyms: ["Rai Tre"]),
        .rete4: DisplayRepresentation(title: "Rete 4", synonyms: ["Rete Quattro"]),
        .canale5: DisplayRepresentation(title: "Canale 5", synonyms: ["Canale Cinque"]),
        .italia1: DisplayRepresentation(title: "Italia 1", synonyms: ["Italia Uno"]),
        .la7: DisplayRepresentation(title: "La7", synonyms: ["La Sette"]),
        .tv8: DisplayRepresentation(title: "TV8", synonyms: ["TV Otto"]),
        .nove: DisplayRepresentation(title: "Nove"),
        .canale20Mediaset: DisplayRepresentation(title: "20 Mediaset", synonyms: ["Venti Mediaset", "Venti"]),
        .rai4: DisplayRepresentation(title: "Rai 4", synonyms: ["Rai Quattro"]),
        .iris: DisplayRepresentation(title: "Iris"),
        .rai5: DisplayRepresentation(title: "Rai 5", synonyms: ["Rai Cinque"]),
        .raiMovie: DisplayRepresentation(title: "Rai Movie"),
        .raiPremium: DisplayRepresentation(title: "Rai Premium"),
        .cielo: DisplayRepresentation(title: "Cielo"),
        .twentyseven: DisplayRepresentation(title: "Twentyseven", synonyms: ["Ventisette"]),
        .tv2000: DisplayRepresentation(title: "TV2000", synonyms: ["TV Duemila"]),
        .la7d: DisplayRepresentation(title: "La7d", synonyms: ["La Sette D"]),
        .la5: DisplayRepresentation(title: "La5", synonyms: ["La Cinque"]),
        .realTime: DisplayRepresentation(title: "Real Time"),
        .foodNetwork: DisplayRepresentation(title: "Food Network"),
        .cine34: DisplayRepresentation(title: "Cine34", synonyms: ["Cine Trentaquattro"]),
        .focus: DisplayRepresentation(title: "Focus"),
        .rtl1025: DisplayRepresentation(title: "RTL 102.5", synonyms: ["RTL"]),
        .warnerTV: DisplayRepresentation(title: "Warner TV"),
        .giallo: DisplayRepresentation(title: "Giallo"),
        .topCrime: DisplayRepresentation(title: "Top Crime"),
        .boing: DisplayRepresentation(title: "Boing"),
        .k2: DisplayRepresentation(title: "K2", synonyms: ["K Due"]),
        .raiGulp: DisplayRepresentation(title: "Rai Gulp"),
        .raiYoyo: DisplayRepresentation(title: "Rai Yoyo", synonyms: ["Rai Yo Yo"]),
        .frisbee: DisplayRepresentation(title: "Frisbee"),
        .cartoonito: DisplayRepresentation(title: "Cartoonito"),
        .superTV: DisplayRepresentation(title: "Super!"),
        .raiNews24: DisplayRepresentation(title: "Rai News 24", synonyms: ["Rai News"]),
        .mediasetItalia2: DisplayRepresentation(title: "Mediaset Italia 2", synonyms: ["Italia 2", "Italia Due"]),
        .skyTG24: DisplayRepresentation(title: "Sky TG24", synonyms: ["Sky TG 24", "Sky TG Ventiquattro"]),
        .tgcom24: DisplayRepresentation(title: "TGCOM24", synonyms: ["TG Com 24", "TG Com Ventiquattro"]),
        .dmax: DisplayRepresentation(title: "DMAX", synonyms: ["D Max"]),
        .raiStoria: DisplayRepresentation(title: "Rai Storia"),
        .hgtv: DisplayRepresentation(title: "HGTV"),
        .raiSport: DisplayRepresentation(title: "Rai Sport"),
        .sportitalia: DisplayRepresentation(title: "Sportitalia", synonyms: ["Sport Italia"]),
        .r101TV: DisplayRepresentation(title: "R101 TV", synonyms: ["R101"]),
        .number1: DisplayRepresentation(title: "1", subtitle: "Rai 1", synonyms: ["uno"]),
        .number2: DisplayRepresentation(title: "2", subtitle: "Rai 2", synonyms: ["due"]),
        .number3: DisplayRepresentation(title: "3", subtitle: "Rai 3", synonyms: ["tre"]),
        .number4: DisplayRepresentation(title: "4", subtitle: "Rete 4", synonyms: ["quattro"]),
        .number5: DisplayRepresentation(title: "5", subtitle: "Canale 5", synonyms: ["cinque"]),
        .number6: DisplayRepresentation(title: "6", subtitle: "Italia 1", synonyms: ["sei"]),
        .number7: DisplayRepresentation(title: "7", subtitle: "La7", synonyms: ["sette"]),
        .number8: DisplayRepresentation(title: "8", subtitle: "TV8", synonyms: ["otto"]),
        .number9: DisplayRepresentation(title: "9", subtitle: "Nove"),
        .number20: DisplayRepresentation(title: "20", subtitle: "20 Mediaset"),
        .number21: DisplayRepresentation(title: "21", subtitle: "Rai 4", synonyms: ["ventuno"]),
        .number22: DisplayRepresentation(title: "22", subtitle: "Iris", synonyms: ["ventidue"]),
        .number23: DisplayRepresentation(title: "23", subtitle: "Rai 5", synonyms: ["ventitré"]),
        .number24: DisplayRepresentation(title: "24", subtitle: "Rai Movie", synonyms: ["ventiquattro"]),
        .number25: DisplayRepresentation(title: "25", subtitle: "Rai Premium", synonyms: ["venticinque"]),
        .number26: DisplayRepresentation(title: "26", subtitle: "Cielo", synonyms: ["ventisei"]),
        .number27: DisplayRepresentation(title: "27", subtitle: "Twentyseven"),
        .number28: DisplayRepresentation(title: "28", subtitle: "TV2000", synonyms: ["ventotto"]),
        .number29: DisplayRepresentation(title: "29", subtitle: "La7d", synonyms: ["ventinove"]),
        .number30: DisplayRepresentation(title: "30", subtitle: "La5", synonyms: ["trenta"]),
        .number31: DisplayRepresentation(title: "31", subtitle: "Real Time", synonyms: ["trentuno"]),
        .number33: DisplayRepresentation(title: "33", subtitle: "Food Network", synonyms: ["trentatré"]),
        .number34: DisplayRepresentation(title: "34", subtitle: "Cine34", synonyms: ["trentaquattro"]),
        .number35: DisplayRepresentation(title: "35", subtitle: "Focus", synonyms: ["trentacinque"]),
        .number36: DisplayRepresentation(title: "36", subtitle: "RTL 102.5", synonyms: ["trentasei"]),
        .number37: DisplayRepresentation(title: "37", subtitle: "Warner TV", synonyms: ["trentasette"]),
        .number38: DisplayRepresentation(title: "38", subtitle: "Giallo", synonyms: ["trentotto"]),
        .number39: DisplayRepresentation(title: "39", subtitle: "Top Crime", synonyms: ["trentanove"]),
        .number40: DisplayRepresentation(title: "40", subtitle: "Boing", synonyms: ["quaranta"]),
        .number41: DisplayRepresentation(title: "41", subtitle: "K2", synonyms: ["quarantuno"]),
        .number42: DisplayRepresentation(title: "42", subtitle: "Rai Gulp", synonyms: ["quarantadue"]),
        .number43: DisplayRepresentation(title: "43", subtitle: "Rai Yoyo", synonyms: ["quarantatré"]),
        .number44: DisplayRepresentation(title: "44", subtitle: "Frisbee", synonyms: ["quarantaquattro"]),
        .number46: DisplayRepresentation(title: "46", subtitle: "Cartoonito", synonyms: ["quarantasei"]),
        .number47: DisplayRepresentation(title: "47", subtitle: "Super!", synonyms: ["quarantasette"]),
        .number48: DisplayRepresentation(title: "48", subtitle: "Rai News 24", synonyms: ["quarantotto"]),
        .number49: DisplayRepresentation(title: "49", subtitle: "Mediaset Italia 2", synonyms: ["quarantanove"]),
        .number50: DisplayRepresentation(title: "50", subtitle: "Sky TG24", synonyms: ["cinquanta"]),
        .number51: DisplayRepresentation(title: "51", subtitle: "TGCOM24", synonyms: ["cinquantuno"]),
        .number52: DisplayRepresentation(title: "52", subtitle: "DMAX", synonyms: ["cinquantadue"]),
        .number54: DisplayRepresentation(title: "54", subtitle: "Rai Storia", synonyms: ["cinquantaquattro"]),
        .number56: DisplayRepresentation(title: "56", subtitle: "HGTV", synonyms: ["cinquantasei"]),
        .number58: DisplayRepresentation(title: "58", subtitle: "Rai Sport", synonyms: ["cinquantotto"]),
        .number60: DisplayRepresentation(title: "60", subtitle: "Sportitalia", synonyms: ["sessanta"]),
        .number67: DisplayRepresentation(title: "67", subtitle: "R101 TV", synonyms: ["sessantasette"])
    ]

    /// Numero da inviare al server, uguale per il nome e per il numero del canale.
    var number: String {
        rawValue.hasPrefix("n") ? String(rawValue.dropFirst()) : rawValue
    }

    var displayName: String {
        number == "9" ? "Nove" : ChannelCatalog.name(for: number)
    }
}

enum TVVolumeLevel: String, AppEnum {
    case level0 = "0"
    case level1 = "1"
    case level2 = "2"
    case level3 = "3"
    case level4 = "4"
    case level5 = "5"
    case level6 = "6"
    case level7 = "7"
    case level8 = "8"
    case level9 = "9"
    case level10 = "10"
    case level11 = "11"
    case level12 = "12"
    case level13 = "13"
    case level14 = "14"
    case level15 = "15"
    case level16 = "16"
    case level17 = "17"
    case level18 = "18"
    case level19 = "19"
    case level20 = "20"
    case level21 = "21"
    case level22 = "22"
    case level23 = "23"
    case level24 = "24"
    case level25 = "25"
    case level26 = "26"
    case level27 = "27"
    case level28 = "28"
    case level29 = "29"
    case level30 = "30"
    case level31 = "31"
    case level32 = "32"
    case level33 = "33"
    case level34 = "34"
    case level35 = "35"
    case level36 = "36"
    case level37 = "37"
    case level38 = "38"
    case level39 = "39"
    case level40 = "40"
    case level41 = "41"
    case level42 = "42"
    case level43 = "43"
    case level44 = "44"
    case level45 = "45"
    case level46 = "46"
    case level47 = "47"
    case level48 = "48"
    case level49 = "49"
    case level50 = "50"

    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Livello volume")

    static let caseDisplayRepresentations: [TVVolumeLevel: DisplayRepresentation] = [
        .level0: DisplayRepresentation(title: "0", synonyms: ["zero"]),
        .level1: DisplayRepresentation(title: "1", synonyms: ["uno"]),
        .level2: DisplayRepresentation(title: "2", synonyms: ["due"]),
        .level3: DisplayRepresentation(title: "3", synonyms: ["tre"]),
        .level4: DisplayRepresentation(title: "4", synonyms: ["quattro"]),
        .level5: DisplayRepresentation(title: "5", synonyms: ["cinque"]),
        .level6: DisplayRepresentation(title: "6", synonyms: ["sei"]),
        .level7: DisplayRepresentation(title: "7", synonyms: ["sette"]),
        .level8: DisplayRepresentation(title: "8", synonyms: ["otto"]),
        .level9: DisplayRepresentation(title: "9", synonyms: ["nove"]),
        .level10: DisplayRepresentation(title: "10", synonyms: ["dieci"]),
        .level11: DisplayRepresentation(title: "11", synonyms: ["undici"]),
        .level12: DisplayRepresentation(title: "12", synonyms: ["dodici"]),
        .level13: DisplayRepresentation(title: "13", synonyms: ["tredici"]),
        .level14: DisplayRepresentation(title: "14", synonyms: ["quattordici"]),
        .level15: DisplayRepresentation(title: "15", synonyms: ["quindici"]),
        .level16: DisplayRepresentation(title: "16", synonyms: ["sedici"]),
        .level17: DisplayRepresentation(title: "17", synonyms: ["diciassette"]),
        .level18: DisplayRepresentation(title: "18", synonyms: ["diciotto"]),
        .level19: DisplayRepresentation(title: "19", synonyms: ["diciannove"]),
        .level20: DisplayRepresentation(title: "20", synonyms: ["venti"]),
        .level21: DisplayRepresentation(title: "21", synonyms: ["ventuno"]),
        .level22: DisplayRepresentation(title: "22", synonyms: ["ventidue"]),
        .level23: DisplayRepresentation(title: "23", synonyms: ["ventitré"]),
        .level24: DisplayRepresentation(title: "24", synonyms: ["ventiquattro"]),
        .level25: DisplayRepresentation(title: "25", synonyms: ["venticinque"]),
        .level26: DisplayRepresentation(title: "26", synonyms: ["ventisei"]),
        .level27: DisplayRepresentation(title: "27", synonyms: ["ventisette"]),
        .level28: DisplayRepresentation(title: "28", synonyms: ["ventotto"]),
        .level29: DisplayRepresentation(title: "29", synonyms: ["ventinove"]),
        .level30: DisplayRepresentation(title: "30", synonyms: ["trenta"]),
        .level31: DisplayRepresentation(title: "31", synonyms: ["trentuno"]),
        .level32: DisplayRepresentation(title: "32", synonyms: ["trentadue"]),
        .level33: DisplayRepresentation(title: "33", synonyms: ["trentatré"]),
        .level34: DisplayRepresentation(title: "34", synonyms: ["trentaquattro"]),
        .level35: DisplayRepresentation(title: "35", synonyms: ["trentacinque"]),
        .level36: DisplayRepresentation(title: "36", synonyms: ["trentasei"]),
        .level37: DisplayRepresentation(title: "37", synonyms: ["trentasette"]),
        .level38: DisplayRepresentation(title: "38", synonyms: ["trentotto"]),
        .level39: DisplayRepresentation(title: "39", synonyms: ["trentanove"]),
        .level40: DisplayRepresentation(title: "40", synonyms: ["quaranta"]),
        .level41: DisplayRepresentation(title: "41", synonyms: ["quarantuno"]),
        .level42: DisplayRepresentation(title: "42", synonyms: ["quarantadue"]),
        .level43: DisplayRepresentation(title: "43", synonyms: ["quarantatré"]),
        .level44: DisplayRepresentation(title: "44", synonyms: ["quarantaquattro"]),
        .level45: DisplayRepresentation(title: "45", synonyms: ["quarantacinque"]),
        .level46: DisplayRepresentation(title: "46", synonyms: ["quarantasei"]),
        .level47: DisplayRepresentation(title: "47", synonyms: ["quarantasette"]),
        .level48: DisplayRepresentation(title: "48", synonyms: ["quarantotto"]),
        .level49: DisplayRepresentation(title: "49", synonyms: ["quarantanove"]),
        .level50: DisplayRepresentation(title: "50", synonyms: ["cinquanta"])
    ]

    var value: Int { Int(rawValue) ?? 0 }
}

enum TVPlaybackAction: String, AppEnum {
    case pause
    case play

    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Riproduzione")

    static let caseDisplayRepresentations: [TVPlaybackAction: DisplayRepresentation] = [
        .pause: DisplayRepresentation(title: "Metti in pausa", synonyms: ["Pausa"]),
        .play: DisplayRepresentation(title: "Riprendi", synonyms: ["Play"])
    ]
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

struct SetVolumeTVIntent: AppIntent {
    static let title: LocalizedStringResource = "Imposta il volume della TV"
    static let description = IntentDescription("Porta il volume della TV a un livello preciso, da 0 a 50.")
    static let openAppWhenRun: Bool = false

    @Parameter(title: "Livello")
    var level: TVVolumeLevel

    static var parameterSummary: some ParameterSummary {
        Summary("Imposta il volume della TV a \(\.$level)")
    }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let execution = try await SalottoIntentBridge.send(.volumeLevel(level.value))
        if execution.response.verified == true {
            return .result(dialog: "Volume a \(level.value).")
        }
        return .result(dialog: "Volume \(level.value) inviato alla TV.")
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

/// Riunisce Pausa e Play in un solo App Shortcut: iOS ne ammette al massimo 10 per app.
struct PlaybackTVIntent: AppIntent {
    static let title: LocalizedStringResource = "Pausa o Play sulla TV"
    static let description = IntentDescription("Mette in pausa o riprende la riproduzione sulla TV.")
    static let openAppWhenRun: Bool = false

    @Parameter(title: "Azione")
    var action: TVPlaybackAction

    static var parameterSummary: some ParameterSummary {
        Summary("\(\.$action) sulla TV")
    }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        switch action {
        case .pause:
            try await SalottoIntentBridge.send(.key("KEY_PAUSE"))
            return .result(dialog: "Pausa inviata alla TV.")
        case .play:
            try await SalottoIntentBridge.send(.key("KEY_PLAY"))
            return .result(dialog: "Play inviato alla TV.")
        }
    }
}

// MARK: - Guide Intent

struct WhatsOnTVIntent: AppIntent {
    static let title: LocalizedStringResource = "Cosa c'è in TV"
    static let description = IntentDescription("Dice il programma in onda e il successivo su un canale, senza accendere la TV.")
    static let openAppWhenRun: Bool = false

    @Parameter(title: "Canale")
    var channel: TVPresetChannel

    static var parameterSummary: some ParameterSummary {
        Summary("Cosa c'è su \(\.$channel)")
    }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let guide = try await SalottoIntentBridge.fetchGuideChannel(channel.number)
        let now = Date().timeIntervalSince1970
        var sentences: [String] = []
        if let live = guide?.liveProgram(at: now), live.isLive(at: now) {
            sentences.append("Su \(channel.displayName) c'è \(live.title), fino alle \(ItalyDateFormatting.timeString(from: live.end)).")
        } else {
            sentences.append("Non so cosa c'è adesso su \(channel.displayName).")
        }
        if let next = guide?.nextProgram(at: now) {
            sentences.append("Alle \(ItalyDateFormatting.timeString(from: next.start)): \(next.title).")
        }
        return .result(dialog: "\(sentences.joined(separator: " "))")
    }
}

// MARK: - Channel & Source Intents

struct SwitchPresetChannelIntent: AppIntent {
    static let title: LocalizedStringResource = "Cambia canale TV"
    static let description = IntentDescription("Accende la TV se in standby e la sintonizza su un canale del digitale terrestre.")
    static let openAppWhenRun: Bool = false

    @Parameter(title: "Canale")
    var channel: TVPresetChannel

    static var parameterSummary: some ParameterSummary {
        Summary("Metti \(\.$channel) sulla TV")
    }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let woke = try await SalottoIntentBridge.ensureTVAwakeIfNeeded()
        try await SalottoIntentBridge.send(.channel(channel.number))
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
                "Muta \(.applicationName)",
                "Metti muto sulla TV con \(.applicationName)",
                "Silenzia la TV con \(.applicationName)",
                "Muto con \(.applicationName)"
            ],
            shortTitle: "Muto TV",
            systemImageName: "speaker.slash.fill"
        )

        AppShortcut(
            intent: SetVolumeTVIntent(),
            phrases: [
                "Volume \(.applicationName) \(\.$level)",
                "Volume \(\.$level) in \(.applicationName)",
                "Metti il volume a \(\.$level) in \(.applicationName)"
            ],
            shortTitle: "Imposta volume",
            systemImageName: "speaker.wave.2.fill"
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
            intent: PlaybackTVIntent(),
            phrases: [
                "\(\.$action) la TV con \(.applicationName)",
                "\(\.$action) sulla TV con \(.applicationName)"
            ],
            shortTitle: "Pausa o Play",
            systemImageName: "playpause.fill"
        )

        AppShortcut(
            intent: SwitchPresetChannelIntent(),
            phrases: [
                "\(\.$channel) in \(.applicationName)",
                "Canale \(\.$channel) in \(.applicationName)",
                "Metti \(\.$channel) su \(.applicationName)",
                "Cambia su \(\.$channel) con \(.applicationName)"
            ],
            shortTitle: "Cambia canale",
            systemImageName: "tv.fill"
        )

        AppShortcut(
            intent: OpenSourceOnTVIntent(),
            phrases: [
                "\(\.$source) in \(.applicationName)",
                "Apri \(\.$source) sulla TV con \(.applicationName)",
                "Passa a \(\.$source) con \(.applicationName)"
            ],
            shortTitle: "Apri app TV",
            systemImageName: "play.tv.fill"
        )

        AppShortcut(
            intent: WhatsOnTVIntent(),
            phrases: [
                "Cosa c'è su \(\.$channel) in \(.applicationName)",
                "Cosa c'è su Canale \(\.$channel) in \(.applicationName)",
                "Cosa danno su \(\.$channel) in \(.applicationName)"
            ],
            shortTitle: "Cosa c'è in TV",
            systemImageName: "calendar.day.timeline.left"
        )
    }
}
