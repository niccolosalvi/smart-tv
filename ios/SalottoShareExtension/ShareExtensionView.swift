import SwiftUI

enum ShareSendPhase: Equatable {
    case extracting
    case invalidLink
    case wakingTV(ExtractedYouTubeLink)
    case sending(ExtractedYouTubeLink, wokeTV: Bool)
    case sent(ExtractedYouTubeLink, roundtripMs: Int, profileConfirmed: Bool?, wokeTV: Bool)
    case failed(ExtractedYouTubeLink, message: String)
}

/// Foglio compatto Liquid Glass per inviare subito un video YouTube condiviso alla TV Salotto.
struct ShareExtensionView: View {
    let extensionItems: [NSExtensionItem]
    let onClose: () -> Void
    let onOpenMainApp: (URL) -> Void

    @State private var phase: ShareSendPhase = .extracting
    @State private var endpoint: ShareServerEndpoint = ShareServerStorage.load()
    @State private var isEditingServer: Bool = false
    @State private var hostDraft: String = ""
    @State private var portDraft: String = ""
    @State private var serverInputError: String?
    @State private var showSlowHint: Bool = false
    @State private var autoCloseTask: Task<Void, Never>?

    private let client = ShareServerClient()

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            headerBar

            contentCard

            if isEditingServer {
                serverEditorCard
            } else {
                serverFooterRow
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Color(.systemGroupedBackground))
        .task {
            await startExtractionAndSend()
        }
        .onDisappear {
            autoCloseTask?.cancel()
        }
    }

    // MARK: - Header

    private var headerBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "play.tv.fill")
                .font(.title3.weight(.semibold))
                .foregroundStyle(.red)
                .frame(width: 34, height: 34)
                .background(Color.red.opacity(0.14), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

            VStack(alignment: .leading, spacing: 1) {
                Text("Invia a Salotto")
                    .font(.headline)
                Text("Avvio diretto su YouTube TV")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.subheadline.weight(.semibold))
                    .frame(width: 32, height: 32)
            }
            .buttonStyle(.plain)
            .glassEffect(.regular.interactive(), in: Circle())
            .accessibilityLabel("Chiudi")
        }
    }

    // MARK: - Main Content Card

    @ViewBuilder
    private var contentCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            switch phase {
            case .extracting:
                HStack(spacing: 12) {
                    ProgressView()
                    Text("Lettura link YouTube…")
                        .font(.subheadline.weight(.medium))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 12)

            case .invalidLink:
                VStack(alignment: .leading, spacing: 10) {
                    Label("Nessun link YouTube trovato", systemImage: "exclamationmark.triangle.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.orange)
                    Text("Condividi un video da YouTube, YouTube Music o Safari (youtube.com / youtu.be).")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

            case .wakingTV(let link):
                videoHeader(for: link)

                HStack(spacing: 10) {
                    ProgressView()
                        .controlSize(.small)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Accensione TV in corso…")
                            .font(.subheadline.weight(.semibold))
                        Text("TV in standby: invio Wake-on-LAN prima di avviare YouTube")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

            case .sending(let link, let wokeTV):
                videoHeader(for: link)

                HStack(spacing: 10) {
                    ProgressView()
                        .controlSize(.small)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(wokeTV ? "TV accesa · avvio video…" : "Invio del video sulla TV…")
                            .font(.subheadline.weight(.semibold))
                        if showSlowHint {
                            Text("Apertura YouTube e controllo profilo in corso…")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }

            case .sent(let link, let roundtripMs, let profileConfirmed, let wokeTV):
                videoHeader(for: link)

                HStack(spacing: 10) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.title3)
                        .foregroundStyle(.green)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(wokeTV ? "TV accesa e video avviato" : "Video avviato sulla TV")
                            .font(.subheadline.weight(.semibold))
                        Text(successDetail(roundtripMs: roundtripMs, profileConfirmed: profileConfirmed))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                HStack(spacing: 10) {
                    Button {
                        autoCloseTask?.cancel()
                        if let appURL = makeOpenAppURL(videoId: link.videoId) {
                            onOpenMainApp(appURL)
                        }
                        onClose()
                    } label: {
                        Label("Apri Telecomando", systemImage: "av.remote.fill")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                    }
                    .buttonStyle(.plain)
                    .glassEffect(.regular.tint(.accentColor).interactive(), in: Capsule())

                    Button {
                        autoCloseTask?.cancel()
                        onClose()
                    } label: {
                        Text("Fatto")
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 18)
                            .padding(.vertical, 10)
                    }
                    .buttonStyle(.plain)
                    .glassEffect(.regular.interactive(), in: Capsule())
                }

            case .failed(let link, let message):
                videoHeader(for: link)

                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "xmark.octagon.fill")
                        .font(.title3)
                        .foregroundStyle(.red)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Invio non riuscito")
                            .font(.subheadline.weight(.semibold))
                        Text(message)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                HStack(spacing: 10) {
                    Button {
                        Task { await send(link: link) }
                    } label: {
                        Label("Riprova", systemImage: "arrow.clockwise")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                    }
                    .buttonStyle(.plain)
                    .glassEffect(.regular.tint(.accentColor).interactive(), in: Capsule())

                    Button {
                        beginEditingServer()
                    } label: {
                        Label("Server", systemImage: "gearshape")
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                    }
                    .buttonStyle(.plain)
                    .glassEffect(.regular.interactive(), in: Capsule())
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
    }

    private func videoHeader(for link: ExtractedYouTubeLink) -> some View {
        HStack(spacing: 12) {
            AsyncImage(url: link.thumbnailURL) { imagePhase in
                switch imagePhase {
                case .success(let image):
                    image
                        .resizable()
                        .scaledToFill()
                default:
                    ZStack {
                        Color(.tertiarySystemFill)
                        Image(systemName: "play.rectangle.fill")
                            .font(.title3)
                            .foregroundStyle(.red.opacity(0.85))
                    }
                }
            }
            .frame(width: 96, height: 54)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

            VStack(alignment: .leading, spacing: 3) {
                Text("Video YouTube")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Text(link.videoId)
                    .font(.subheadline.monospaced().weight(.semibold))
                    .lineLimit(1)
                Text(link.urlString)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: - Server Footer & Inline Editor

    private var serverFooterRow: some View {
        HStack(spacing: 8) {
            Image(systemName: "server.rack")
                .font(.caption)
                .foregroundStyle(.secondary)
            Text("Server: \(endpoint.displayAddress)")
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)
                .lineLimit(1)

            Spacer()

            Button("Cambia") {
                beginEditingServer()
            }
            .font(.caption.weight(.semibold))
        }
        .padding(.horizontal, 4)
    }

    private var serverEditorCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Indirizzo server Salotto")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            HStack(spacing: 8) {
                TextField("raspberrypi.local o IP server", text: $hostDraft)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .textFieldStyle(.roundedBorder)

                TextField("8765", text: $portDraft)
                    .keyboardType(.numberPad)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 72)
            }

            if let serverInputError {
                Text(serverInputError)
                    .font(.caption2)
                    .foregroundStyle(.red)
            }

            HStack(spacing: 10) {
                Button("Salva e riprova") {
                    saveServerAndRetry()
                }
                .font(.caption.weight(.semibold))
                .buttonStyle(.borderedProminent)

                Button("Annulla") {
                    isEditingServer = false
                    serverInputError = nil
                }
                .font(.caption.weight(.semibold))
                .buttonStyle(.bordered)
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
    }

    // MARK: - Actions

    private func startExtractionAndSend() async {
        guard let link = await ShareYouTubeExtractor.extract(from: extensionItems) else {
            phase = .invalidLink
            return
        }
        await send(link: link)
    }

    private func send(link: ExtractedYouTubeLink) async {
        autoCloseTask?.cancel()
        showSlowHint = false
        phase = .sending(link, wokeTV: false)

        var wokeTV = false
        do {
            // 1) Controlla se la TV è in standby; se spenta, la accende via Wake-on-LAN.
            let status = try await client.fetchTVStatus(from: endpoint)
            if !status.tvOnline {
                phase = .wakingTV(link)
                let wakeOutcome = try await client.wakeTV(at: endpoint)
                wokeTV = !wakeOutcome.alreadyOnline

                if !wakeOutcome.verified && !wakeOutcome.alreadyOnline {
                    var online = false
                    for _ in 0..<7 {
                        try? await Task.sleep(for: .seconds(1.2))
                        if Task.isCancelled { return }
                        if let polled = try? await client.fetchTVStatus(from: endpoint), polled.tvOnline {
                            online = true
                            break
                        }
                    }
                    guard online else {
                        phase = .failed(
                            link,
                            message: "La TV non ha ancora risposto al risveglio. Attendi qualche secondo e tocca Riprova."
                        )
                        return
                    }
                }

                // Breve attesa tecnica dopo il risveglio per consentire l'avvio di DIAL/YouTube sulla TV.
                if wokeTV {
                    try? await Task.sleep(for: .seconds(2.2))
                    if Task.isCancelled { return }
                }
            }

            // 2) Invia il video YouTube alla TV ora accesa.
            phase = .sending(link, wokeTV: wokeTV)
            let slowHintTask = Task {
                try? await Task.sleep(for: .seconds(2.5))
                if !Task.isCancelled {
                    showSlowHint = true
                }
            }
            defer { slowHintTask.cancel() }

            let outcome = try await client.sendYouTubeURL(link.urlString, to: endpoint)
            phase = .sent(
                link,
                roundtripMs: outcome.roundtripMs,
                profileConfirmed: outcome.profileConfirmed,
                wokeTV: wokeTV
            )
            scheduleAutoClose()
        } catch {
            if !Task.isCancelled {
                phase = .failed(link, message: error.localizedDescription)
            }
        }
    }

    private func scheduleAutoClose() {
        autoCloseTask?.cancel()
        autoCloseTask = Task {
            try? await Task.sleep(for: .seconds(2.4))
            guard !Task.isCancelled, !isEditingServer else { return }
            onClose()
        }
    }

    private func beginEditingServer() {
        autoCloseTask?.cancel()
        hostDraft = endpoint.host
        portDraft = String(endpoint.port)
        serverInputError = nil
        isEditingServer = true
    }

    private func saveServerAndRetry() {
        guard let parsed = ShareServerEndpoint.parse(hostInput: hostDraft, portInput: portDraft) else {
            serverInputError = "Inserisci un host/IP valido e una porta da 1 a 65535."
            return
        }
        endpoint = parsed
        ShareServerStorage.save(parsed)
        isEditingServer = false
        serverInputError = nil

        switch phase {
        case .failed(let link, _), .sent(let link, _, _, _), .sending(let link, _), .wakingTV(let link):
            Task { await send(link: link) }
        default:
            break
        }
    }

    private func successDetail(roundtripMs: Int, profileConfirmed: Bool?) -> String {
        if profileConfirmed == false {
            return "YouTube già attivo · \(roundtripMs) ms"
        }
        return "Inviato al salotto · \(roundtripMs) ms"
    }

    private func makeOpenAppURL(videoId: String) -> URL? {
        var components = URLComponents()
        components.scheme = "salotto"
        components.host = "youtube"
        components.queryItems = [
            URLQueryItem(name: "videoId", value: videoId),
            URLQueryItem(name: "launched", value: "1")
        ]
        return components.url
    }
}
