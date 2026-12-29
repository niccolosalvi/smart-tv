import Foundation
import Observation
import SwiftUI
import UIKit

enum TVPowerIndicator: Equatable, Sendable {
    case unknown
    case on
    case standby
    case unreachable
}

enum StatusTone: Equatable, Sendable {
    case neutral
    case success
    case warning
    case error
}

struct CommandToast: Equatable, Sendable {
    let id: UUID
    let title: String
    let detail: String?
    let tone: StatusTone
    let isPending: Bool
}

/// Stato centrale reattivo dell'app nativa Salotto.
/// Coordina comandi a singolo invio (`isCommandPending`), polling adattivo al lifecycle,
/// guida EPG (6 preferiti + palinsesto completo 45 canali), telemetria Raspberry Pi e terminale comandi.
@MainActor
@Observable
final class RemoteStore {
    // MARK: - Persistence Keys

    private enum Keys {
        static let serverHost = "salotto_server_host"
        static let serverPort = "salotto_server_port"
        static let favorites = "salotto_favorites"
        static let appearance = "salotto_appearance"
        static let hapticsEnabled = "salotto_haptics_enabled"
    }

    // MARK: - Collaborators

    let client = SmartTVClient()
    let storyboard = YouTubeStoryboardLoader()

    // MARK: - Persisted Settings

    private(set) var serverHost: String
    private(set) var serverPort: Int
    private(set) var pinnedFavorites: [String]

    var appearance: AppAppearance {
        didSet {
            UserDefaults.standard.set(appearance.rawValue, forKey: Keys.appearance)
        }
    }

    var hapticsEnabled: Bool {
        didSet {
            UserDefaults.standard.set(hapticsEnabled, forKey: Keys.hapticsEnabled)
        }
    }

    // MARK: - Navigation & Modal State

    var showServerSetup: Bool = false
    var requestedTab: AppTab?

    // MARK: - Live TV & Server Status

    private(set) var status: TVStatusResponse?
    private(set) var tvPowerIndicator: TVPowerIndicator = .unknown
    private(set) var connectionSummary: String = "Verifica TV…"
    private(set) var tvHealthSummary: String = "Non verificato"
    private(set) var context: TVContext = TVContext()
    private(set) var isCommandPending: Bool = false
    private(set) var commandStatusMessage: String = "Pronto."
    private(set) var commandStatusTone: StatusTone = .neutral
    private(set) var activeToast: CommandToast?
    private(set) var hapticCounter: Int = 0
    private(set) var resolvedServerAddress: String?

    // MARK: - EPG (Preferiti + 45 Canali)

    private(set) var epgSnapshot: EPGSnapshot?
    private(set) var epgStatusFooter: String = "Caricamento guida TV…"
    private(set) var fullEPG: EPGFullSnapshot?
    private(set) var isLoadingFullEPG: Bool = false
    private(set) var fullEPGError: String?
    private(set) var epgByChannel: [String: EPGFavoriteChannel] = [:]

    // MARK: - System Health & Share Config

    private(set) var health: HealthResponse?
    private(set) var isHealthReachable: Bool = false
    private(set) var healthError: String?
    private(set) var healthNote: String = "La risposta del server conferma che il dispositivo è online. Se manca, l’app non può distinguere un Raspberry spento da un problema di rete o del servizio."
    private(set) var shareConfig: ShareConfigResponse?

    // MARK: - Command Terminal (ultime 200 righe)

    private(set) var logs: [LocalLogEntry] = []
    private(set) var logHealthMessage: String = "Connessione al log…"

    // MARK: - Private Polling State

    private var lastContextRevision: Int?
    private var toastDismissTask: Task<Void, Never>?
    private var lastHealthSession: String?
    private var logCursor: Int = 0
    private var logEpoch: String = ""
    private var isFetchingStatus: Bool = false
    private var statusGeneration: Int = 0
    private var isFetchingHealth: Bool = false
    private var isFetchingLogs: Bool = false
    private var isFetchingEPG: Bool = false
    private var logOfflineLogged: Bool = false
    private var pollingTask: Task<Void, Never>?

    var endpoint: ServerEndpoint? {
        guard !serverHost.isEmpty else { return nil }
        return ServerEndpoint(host: serverHost, port: serverPort)
    }

    var isConfigured: Bool {
        endpoint != nil
    }

    var dashboardDisplayURL: String {
        resolvedServerAddress ?? endpoint?.displayAddress ?? "Non configurato"
    }

    var sharePageURL: URL? {
        if let https = shareConfig?.httpsURL, let url = URL(string: https) {
            return url
        }
        guard let base = resolvedServerAddress ?? endpoint?.displayAddress else { return nil }
        return URL(string: base + "/share")
    }

    var preferredColorScheme: ColorScheme? {
        switch appearance {
        case .system: nil
        case .dark: .dark
        case .light: .light
        }
    }

    // MARK: - Init

    init() {
        let defaults = UserDefaults.standard
        let savedHost = defaults.string(forKey: Keys.serverHost)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let savedPort = defaults.integer(forKey: Keys.serverPort)
        self.serverHost = savedHost
        self.serverPort = savedPort > 0 ? savedPort : ServerEndpoint.defaultPort

        if let savedFavs = defaults.stringArray(forKey: Keys.favorites) {
            var seen = Set<String>()
            let deduplicated = savedFavs.filter { ChannelCatalog.byNumber[$0] != nil && seen.insert($0).inserted }
            self.pinnedFavorites = deduplicated.isEmpty ? ChannelCatalog.defaultFavorites : deduplicated
        } else {
            self.pinnedFavorites = ChannelCatalog.defaultFavorites
        }

        if let rawAppearance = defaults.string(forKey: Keys.appearance),
           let parsed = AppAppearance(rawValue: rawAppearance)
        {
            self.appearance = parsed
        } else {
            self.appearance = .system
        }

        if defaults.object(forKey: Keys.hapticsEnabled) != nil {
            self.hapticsEnabled = defaults.bool(forKey: Keys.hapticsEnabled)
        } else {
            self.hapticsEnabled = true
        }

        self.showServerSetup = savedHost.isEmpty

        if let endpoint = self.endpoint {
            appendLocalLog(sender: "App", message: "Avvio su \(endpoint.displayAddress) · nessun comando ritentato automaticamente")
            Task {
                await client.configure(endpoint: endpoint)
                self.resolvedServerAddress = await client.currentBaseAddress()
            }
        } else {
            connectionSummary = "Configura server"
            commandStatusMessage = "Inserisci l’indirizzo IP del Raspberry Pi per iniziare."
        }
    }

    // MARK: - Server Configuration

    func applyServerConfiguration(_ newEndpoint: ServerEndpoint) async {
        serverHost = newEndpoint.host
        serverPort = newEndpoint.port
        UserDefaults.standard.set(newEndpoint.host, forKey: Keys.serverHost)
        UserDefaults.standard.set(newEndpoint.port, forKey: Keys.serverPort)

        await client.configure(endpoint: newEndpoint)
        resolvedServerAddress = await client.currentBaseAddress()
        lastContextRevision = nil
        lastHealthSession = nil
        logCursor = 0
        logEpoch = ""
        logOfflineLogged = false
        storyboard.reset()

        appendLocalLog(sender: "App", message: "Server impostato: \(newEndpoint.displayAddress)")
        commandStatusMessage = "Connessione a \(newEndpoint.displayAddress)…"
        commandStatusTone = .neutral
        presentToast(title: "Connessione…", detail: newEndpoint.displayAddress, tone: .neutral, isPending: true)

        _ = try? await client.refreshControlKey()
        await refreshAllNow()
        restartPolling()

        if isHealthReachable {
            presentToast(title: "Server connesso", detail: newEndpoint.displayAddress, tone: .success, autoDismissAfter: 2.4)
        } else {
            presentToast(title: "Server salvato", detail: newEndpoint.displayAddress, tone: .warning, autoDismissAfter: 3.0)
        }
    }

    func probeEndpoint(_ candidate: ServerEndpoint) async throws -> HealthResponse {
        try await client.probe(endpoint: candidate)
    }

    // MARK: - Lifecycle Polling

    func setSceneActive(_ isActive: Bool) {
        if isActive {
            guard isConfigured else { return }
            Task {
                if let endpoint {
                    await client.configure(endpoint: endpoint)
                }
                await refreshAllNow()
            }
            restartPolling()
        } else {
            stopPolling()
        }
    }

    func stopPolling() {
        pollingTask?.cancel()
        pollingTask = nil
    }

    private func restartPolling() {
        stopPolling()
        guard isConfigured else { return }

        pollingTask = Task { [weak self] in
            var tickCount = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled, let self else { break }
                tickCount += 1

                // 1 s: tick live YouTube e lettura incrementale dei log
                self.storyboard.tickLiveTiming()
                await self.refreshLogs()

                // 3 s: stato TV e contesto condiviso (sospeso durante invio comando)
                if tickCount % 3 == 0 {
                    await self.refreshStatus()
                }

                // 10 s: stato Raspberry Pi e verifica cambio sessione
                if tickCount % 10 == 0 {
                    await self.refreshHealth()
                }

                // 60 s: guida EPG preferiti e palinsesto completo (se già aperto)
                if tickCount % 60 == 0 {
                    await self.refreshEPG()
                    if self.fullEPG != nil {
                        await self.refreshFullEPG(silent: true)
                    }
                }
            }
        }
    }

    func refreshAllNow() async {
        guard isConfigured else { return }
        if let endpoint {
            await client.configure(endpoint: endpoint)
        }
        async let shareTask: Void = refreshShareConfig()
        async let healthTask: Void = refreshHealth()
        async let statusTask: Void = refreshStatus()
        async let epgTask: Void = refreshEPG()
        async let logsTask: Void = refreshLogs()
        _ = await (shareTask, healthTask, statusTask, epgTask, logsTask)
        resolvedServerAddress = await client.currentBaseAddress()
    }

    func reloadSessionKey() async {
        guard isConfigured, !isCommandPending else { return }
        await client.invalidateSessionKey()
        presentToast(title: "Aggiornamento sessione…", tone: .neutral, isPending: true)
        do {
            _ = try await client.refreshControlKey()
            appendLocalLog(sender: "App", message: "Chiave di sessione del server aggiornata")
            commandStatusMessage = "Sessione server ricaricata."
            commandStatusTone = .success
            presentToast(title: "Sessione ricaricata", tone: .success, autoDismissAfter: 2.2)
            await refreshAllNow()
        } catch {
            commandStatusMessage = "Impossibile aggiornare la sessione: \(error.localizedDescription)"
            commandStatusTone = .error
            presentToast(
                title: "Errore sessione",
                detail: error.localizedDescription,
                tone: .error,
                autoDismissAfter: 4.5
            )
        }
    }

    // MARK: - Favorites Management

    func isFavorite(_ channelNumber: String) -> Bool {
        pinnedFavorites.contains(channelNumber)
    }

    func toggleFavorite(_ channelNumber: String) {
        if let index = pinnedFavorites.firstIndex(of: channelNumber) {
            guard pinnedFavorites.count > 1 else { return }
            pinnedFavorites.remove(at: index)
        } else {
            pinnedFavorites.append(channelNumber)
            pinnedFavorites.sort { (Int($0) ?? 9999) < (Int($1) ?? 9999) }
        }
        UserDefaults.standard.set(pinnedFavorites, forKey: Keys.favorites)
        triggerHaptic()
    }

    // MARK: - Command Dispatch (Single-Flight, No Auto-Retry)

    @discardableResult
    func send(_ payload: CommandPayload) async -> CommandResponse? {
        guard isConfigured else {
            showServerSetup = true
            return nil
        }

        let description = payload.safeLogDescription
        if isCommandPending {
            appendLocalLog(
                sender: "App",
                message: "Tocco ignorato: comando già in corso · \(description)",
                level: .warning
            )
            commandStatusMessage = "Attendi il termine del comando in corso, poi riprova."
            commandStatusTone = .warning
            presentToast(title: "Comando già in corso", tone: .warning, autoDismissAfter: 2.0)
            return nil
        }

        triggerHaptic()
        let requestId = UUID().uuidString.lowercased()
        isCommandPending = true
        // Scarta un'eventuale lettura di stato avviata prima del comando: sarebbe già superata.
        statusGeneration &+= 1
        isFetchingStatus = false
        commandStatusMessage = payload.pendingStatusMessage
        commandStatusTone = .neutral
        presentToast(title: payload.compactPendingToastTitle, tone: .neutral, isPending: true)
        appendLocalLog(sender: "App → Server", message: "\(description) · invio HTTP", requestId: requestId)

        defer {
            isCommandPending = false
        }

        do {
            let execution = try await client.sendCommand(payload, requestId: requestId)
            let data = execution.response
            await refreshLogs()

            let serverMs = data.serverElapsedMs.map { String(format: "%.0f", $0) } ?? "?"
            appendLocalLog(
                sender: "App",
                message: "Ricevuto HTTP \(execution.statusCode) · totale \(execution.roundtripMs) ms · server \(serverMs) ms",
                requestId: requestId,
                level: (200...299).contains(execution.statusCode) ? .info : .error
            )

            if let updatedContext = data.context {
                applyContext(updatedContext)
            }

            guard (200...299).contains(execution.statusCode) else {
                let errText = data.error ?? "HTTP \(execution.statusCode)"
                let fullError = data.hint.map { "\(errText) · \($0)" } ?? errText
                throw SmartTVClientError.httpError(statusCode: execution.statusCode, message: fullError, hint: nil)
            }

            applySuccessStatusMessage(for: payload, response: data, roundtripMs: execution.roundtripMs)
            refreshAfterCommand()
            return data
        } catch {
            let message = error.localizedDescription
            commandStatusMessage = "Operazione non confermata: \(message). Nessun tentativo automatico."
            commandStatusTone = .error
            presentToast(
                title: "Comando non confermato",
                detail: message,
                tone: .error,
                autoDismissAfter: 4.5
            )
            appendLocalLog(
                sender: "App",
                message: "Errore: \(message) · nessun reinvio automatico; la TV potrebbe aver già ricevuto il comando",
                requestId: requestId,
                level: .error
            )
            lastContextRevision = nil
            refreshAfterCommand()
            return nil
        }
    }

    /// Rilegge stato e log appena il comando termina. Il task parte dopo il `defer` di `send`,
    /// quindi con `isCommandPending` già azzerato e senza trattenere i pulsanti.
    private func refreshAfterCommand() {
        Task {
            await refreshStatus()
            await refreshLogs()
        }
    }

    func sendSourceAction(_ source: TVSource) async {
        switch source {
        case .tv:
            await send(.key("KEY_TV"))
        case .youtube:
            await send(.app("youtube"))
        case .netflix:
            await send(.app("netflix"))
        case .primevideo:
            await send(.app("primevideo"))
        case .pc:
            await send(.sourcePC)
        case .screen:
            await send(.screen(.open))
        case .unknown:
            await send(.context(.unknown))
        }
    }

    func selectViewOnly(_ source: TVSource) async {
        await send(.context(source))
    }

    func sendYouTubeSearchOrLink(_ input: String) async -> Bool {
        if let videoId = YouTubeInputValidator.extractVideoID(from: input) {
            storyboard.syncVideo(id: videoId, client: client)
            let result = await send(.youtubeURL(input.trimmingCharacters(in: .whitespacesAndNewlines)))
            return result != nil
        }
        guard let validQuery = YouTubeInputValidator.validateQuery(input) else {
            commandStatusMessage = "Inserisci da 1 a \(YouTubeInputValidator.maxQueryLength) caratteri, senza caratteri di controllo."
            commandStatusTone = .warning
            presentToast(title: "Testo non valido", detail: "Usa da 1 a \(YouTubeInputValidator.maxQueryLength) caratteri.", tone: .warning, autoDismissAfter: 3.0)
            return false
        }
        let result = await send(.youtubeSearch(validQuery))
        return result != nil
    }

    func sendYouTubeDirectURL(_ input: String) async -> Bool {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let videoId = YouTubeInputValidator.extractVideoID(from: trimmed) else {
            commandStatusMessage = "Inserisci un link YouTube valido (es. youtu.be/… o youtube.com/watch?v=…)."
            commandStatusTone = .warning
            presentToast(title: "Link YouTube non valido", tone: .warning, autoDismissAfter: 3.0)
            return false
        }
        storyboard.syncVideo(id: videoId, client: client)
        let result = await send(.youtubeURL(trimmed))
        return result != nil
    }

    func handleIncomingURL(_ url: URL) {
        guard url.scheme?.lowercased() == "salotto",
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        else {
            return
        }
        guard url.host?.lowercased() == "youtube" else { return }

        requestedTab = .remote
        let queryItems = components.queryItems ?? []
        let launched = queryItems.first(where: { $0.name == "launched" })?.value == "1"

        if launched, let videoId = queryItems.first(where: { $0.name == "videoId" })?.value,
           YouTubeInputValidator.isValidVideoID(videoId)
        {
            storyboard.syncVideo(id: videoId, client: client)
            presentToast(title: "YouTube avviato sulla TV", tone: .success, autoDismissAfter: 2.2)
            Task { await refreshStatus() }
            return
        }

        if let rawURL = queryItems.first(where: { $0.name == "url" })?.value, !rawURL.isEmpty {
            Task {
                _ = await sendYouTubeDirectURL(rawURL)
            }
        }
    }

    func sendYouTubeSeek(seconds: Int) async -> Bool {
        guard (0...YouTubeInputValidator.maxSeekSeconds).contains(seconds) else {
            commandStatusMessage = "Minutaggio fuori intervallo."
            commandStatusTone = .warning
            presentToast(title: "Minutaggio non valido", tone: .warning, autoDismissAfter: 2.6)
            return false
        }
        storyboard.commitSeek(to: seconds)
        let result = await send(.youtubeSeek(seconds))
        return result != nil
    }

    func sendChannelNumber(_ raw: String) async -> Bool {
        guard let valid = YouTubeInputValidator.validateChannelNumber(raw) else {
            appendLocalLog(sender: "App", message: "Numero canale non valido: invio bloccato prima della richiesta HTTP", level: .warning)
            commandStatusMessage = "Inserisci un numero di canale da 1 a 9999."
            commandStatusTone = .warning
            presentToast(title: "Canale non valido", detail: "Inserisci un numero da 1 a 9999.", tone: .warning, autoDismissAfter: 2.8)
            return false
        }
        let result = await send(.channel(valid))
        return result != nil
    }

    // MARK: - Polling Operations

    func refreshStatus() async {
        guard isConfigured, !isCommandPending, !isFetchingStatus else { return }
        isFetchingStatus = true
        statusGeneration &+= 1
        let generation = statusGeneration
        defer {
            if generation == statusGeneration { isFetchingStatus = false }
        }

        do {
            let s = try await client.fetchStatus()
            let baseAddress = await client.currentBaseAddress()
            guard generation == statusGeneration else { return }
            status = s
            resolvedServerAddress = baseAddress
            if s.tvOnline {
                tvPowerIndicator = .on
                let suffix = s.activeLabel.map { " · \($0)" } ?? ""
                connectionSummary = "TV accesa\(suffix)"
                tvHealthSummary = "TV accesa\(suffix)" + (s.connected ? " · socket attivo" : "")
            } else {
                tvPowerIndicator = .standby
                connectionSummary = "TV in standby"
                tvHealthSummary = "TV in standby / non raggiungibile"
            }

            if let progress = s.youtubeProgress {
                storyboard.syncProgress(progress, client: client)
            } else if let videoId = s.youtubeVideoId, !videoId.isEmpty {
                storyboard.syncVideo(id: videoId, client: client)
            }

            if let updatedContext = s.context {
                applyContext(updatedContext)
            }
        } catch {
            guard generation == statusGeneration else { return }
            tvPowerIndicator = .unreachable
            connectionSummary = "Server non raggiungibile"
        }
    }

    func refreshHealth() async {
        guard isConfigured, !isFetchingHealth else { return }
        isFetchingHealth = true
        defer { isFetchingHealth = false }

        do {
            let h = try await client.fetchHealth()
            guard h.status == "ok", !h.session.isEmpty else {
                throw SmartTVClientError.decodingError("Risposta inattesa")
            }
            health = h
            isHealthReachable = true
            healthError = nil
            healthNote = "Controllo automatico ogni 10 secondi mentre l’app è attiva. API disponibile; questo non verifica l’effetto dei comandi sulla TV."

            if let prev = lastHealthSession, prev != h.session, !isCommandPending {
                appendLocalLog(sender: "App", message: "Nuova sessione del server rilevata · aggiornamento chiave di controllo", level: .warning)
                await client.invalidateSessionKey()
                _ = try? await client.refreshControlKey()
            }
            lastHealthSession = h.session
        } catch {
            isHealthReachable = false
            healthError = error.localizedDescription
            tvHealthSummary = "Non verificabile"
            healthNote = "Nessuna risposta dal servizio: dispositivo spento, Wi-Fi/rete assente o server arrestato sono indistinguibili da questo iPhone. Ultima risposta conservata sopra."
        }
    }

    func refreshShareConfig() async {
        guard isConfigured else { return }
        if let share = try? await client.fetchShareConfig() {
            shareConfig = share
        }
    }

    func refreshEPG() async {
        guard isConfigured, !isFetchingEPG else { return }
        isFetchingEPG = true
        defer { isFetchingEPG = false }

        do {
            let snapshot = try await client.fetchEPG()
            epgSnapshot = snapshot
            for ch in snapshot.channels {
                epgByChannel[ch.number] = ch
            }
            epgStatusFooter = ItalyDateFormatting.formatEPGStatusFooter(
                source: snapshot.source,
                updatedAt: snapshot.updatedAt,
                downloadedAt: snapshot.downloadedAt,
                sourceUpdatedAt: snapshot.sourceUpdatedAt,
                stale: snapshot.stale,
                error: snapshot.error,
                autoRefresh: snapshot.autoRefresh,
                nextRefreshAt: snapshot.nextRefreshAt
            )
        } catch {
            epgStatusFooter = "Guida non raggiungibile · i canali restano selezionabili"
        }
    }

    func refreshFullEPG(silent: Bool = false) async {
        guard isConfigured, !isLoadingFullEPG else { return }
        isLoadingFullEPG = true
        if !silent {
            fullEPGError = nil
        }
        defer { isLoadingFullEPG = false }

        do {
            let full = try await client.fetchFullEPG()
            fullEPG = full
            fullEPGError = nil
            for ch in full.channels {
                epgByChannel[ch.number] = EPGFavoriteChannel(
                    number: ch.number,
                    name: ch.name,
                    current: ch.current,
                    next: ch.next
                )
            }
        } catch {
            if !silent || fullEPG == nil {
                fullEPGError = error.localizedDescription
            }
        }
    }

    func refreshLogs() async {
        guard isConfigured, !isFetchingLogs else { return }
        isFetchingLogs = true
        defer { isFetchingLogs = false }

        do {
            let response = try await client.fetchLogs(after: logCursor, epoch: logEpoch)
            if !logEpoch.isEmpty && response.epoch != logEpoch {
                appendLocalLog(sender: "App", message: "Nuova sessione del server rilevata", level: .warning)
            }
            logEpoch = response.epoch
            logCursor = response.cursor
            for event in response.events {
                appendLocalLog(
                    timestamp: event.timestamp,
                    sender: event.sender,
                    message: event.message,
                    requestId: event.requestId,
                    level: LocalLogEntry.Level(rawLevel: event.level)
                )
            }
            logHealthMessage = "Log collegato · orari locali · file diagnostico sul server"
            logOfflineLogged = false
        } catch {
            logHealthMessage = "Log non raggiungibile: \(error.localizedDescription)"
            if !logOfflineLogged {
                appendLocalLog(sender: "App", message: "Lettura log fallita: \(error.localizedDescription)", level: .warning)
                logOfflineLogged = true
            }
        }
    }

    func copyLogsToPasteboard() {
        let content = logs.map(\.clipboardLine).joined(separator: "\n")
        UIPasteboard.general.string = content
        logHealthMessage = "Log copiato negli appunti (\(logs.count) righe)"
        triggerHaptic()
    }

    // MARK: - Internal Helpers

    private func applyContext(_ updated: TVContext) {
        if updated.revision == lastContextRevision && updated.source == context.source {
            return
        }
        lastContextRevision = updated.revision
        context = updated
    }

    func dismissToast() {
        toastDismissTask?.cancel()
        toastDismissTask = nil
        activeToast = nil
    }

    private func presentToast(
        title: String,
        detail: String? = nil,
        tone: StatusTone,
        isPending: Bool = false,
        autoDismissAfter seconds: Double? = nil
    ) {
        toastDismissTask?.cancel()
        toastDismissTask = nil

        let toast = CommandToast(
            id: UUID(),
            title: title,
            detail: detail,
            tone: tone,
            isPending: isPending
        )
        activeToast = toast

        guard let seconds, !isPending else { return }
        let toastId = toast.id
        toastDismissTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled, let self, self.activeToast?.id == toastId else { return }
            self.activeToast = nil
            self.toastDismissTask = nil
        }
    }

    private func applySuccessStatusMessage(for payload: CommandPayload, response data: CommandResponse, roundtripMs: Int) {
        commandStatusTone = .success
        switch payload {
        case .youtubeSeek:
            commandStatusMessage = data.note ?? "Posizione video aggiornata su YouTube."
            presentToast(title: "Posizione aggiornata", tone: .success, autoDismissAfter: 2.0)
        case .youtubeURL:
            if data.profileConfirmed == false {
                commandStatusMessage = "YouTube già nel profilo attivo: video avviato direttamente sulla TV."
            } else {
                commandStatusMessage = "YouTube aperto, schermata profilo rilevata (OK inviato) e video avviato sulla TV."
            }
            presentToast(title: "Video avviato su YouTube", tone: .success, autoDismissAfter: 2.6)
        case .youtubeSearch:
            let isDemo = data.status == "demo"
            commandStatusMessage = isDemo
                ? "Demo: nessuna ricerca inviata alla TV."
                : "Ricerca inviata a YouTube sulla TV. Usa le frecce per scegliere un video."
            presentToast(
                title: isDemo ? "Demo YouTube" : "Ricerca inviata",
                tone: isDemo ? .neutral : .success,
                autoDismissAfter: 2.4
            )
        case .context:
            commandStatusMessage = "Vista aggiornata. Nessun comando inviato alla TV."
            commandStatusTone = .neutral
            presentToast(title: "Vista aggiornata", tone: .neutral, autoDismissAfter: 1.8)
        case .screen(.open):
            commandStatusMessage = "Apertura del ricevitore richiesta sulla TV. Caricamento pagina non confermato."
            presentToast(title: "Ricevitore richiesto", tone: .success, autoDismissAfter: 2.4)
        case .screen(.stop):
            commandStatusMessage = data.note ?? "Chiusura del ricevitore richiesta sulla TV."
            presentToast(title: "Ricevitore chiuso", tone: .success, autoDismissAfter: 2.2)
        case .power(.on):
            if let note = data.note, !note.isEmpty {
                commandStatusMessage = note
                presentToast(title: "Accensione TV", detail: note, tone: .success, autoDismissAfter: 3.0)
            } else if data.verified == true {
                commandStatusMessage = "TV accesa e confermata."
                presentToast(title: "TV accesa", tone: .success, autoDismissAfter: 2.4)
            } else {
                commandStatusMessage = "Risveglio via rete inviato. Attendi alcuni secondi e verifica la TV."
                presentToast(title: "Risveglio inviato", tone: .success, autoDismissAfter: 2.6)
            }
        case .power(.off):
            commandStatusMessage = "Spegnimento richiesto con pressione breve Power. Verifica la TV."
            presentToast(title: "Spegnimento inviato", tone: .success, autoDismissAfter: 2.4)
        case .app:
            let appName = data.appName ?? "App"
            commandStatusMessage = "\(appName): apertura richiesta · \(roundtripMs) ms. Vista adattata; riproduzione non verificata."
            presentToast(title: "\(appName) · \(roundtripMs) ms", tone: .success, autoDismissAfter: 2.2)
        default:
            commandStatusMessage = "Inviato · \(roundtripMs) ms complessivi. Effetto sullo schermo non confermato."
            presentToast(title: "Inviato · \(roundtripMs) ms", tone: .success, autoDismissAfter: 2.0)
            if payload.updatesSocketConnectedHint && tvPowerIndicator != .on {
                connectionSummary = "Socket connesso"
            }
        }
    }

    func appendLocalLog(
        timestamp: String? = nil,
        sender: String,
        message: String,
        requestId: String? = nil,
        level: LocalLogEntry.Level = .info
    ) {
        let entry: LocalLogEntry
        if let timestamp {
            entry = LocalLogEntry(timestamp: timestamp, sender: sender, message: message, requestId: requestId, level: level)
        } else {
            entry = LocalLogEntry(sender: sender, message: message, requestId: requestId, level: level)
        }
        logs.append(entry)
        if logs.count > 200 {
            logs.removeFirst(logs.count - 200)
        }
    }

    private func triggerHaptic() {
        if hapticsEnabled {
            hapticCounter &+= 1
        }
    }
}
