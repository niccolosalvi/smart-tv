import SwiftUI

/// Tab principale del telecomando: sorgenti, selettore vista manuale, matrice contestuale dei comandi,
/// YouTube, navigazione D-Pad, riproduzione, volume, condivisione schermo e Altri comandi.
struct RemoteView: View {
    @Environment(RemoteStore.self) private var store

    let onOpenChannels: () -> Void
    let onOpenGuide: () -> Void

    @State private var isOtherControlsExpanded: Bool = false

    private let extraCommands: [(title: String, key: String)] = [
        ("Menu", "KEY_MENU"),
        ("Sorgenti", "KEY_SOURCE"),
        ("Guida", "KEY_GUIDE"),
        ("Info", "KEY_INFO"),
        ("Lista canali", "KEY_CH_LIST"),
        ("Stop", "KEY_STOP"),
        ("Canale −", "KEY_CHDOWN"),
        ("Canale +", "KEY_CHUP"),
        ("Home", "KEY_HOME")
    ]

    var body: some View {
        NavigationStack {
            Group {
                if !store.isConfigured {
                    unconfiguredView
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 18) {
                            // 6 pulsanti sorgente/app
                            SourceStripView()

                            // Contesto + selettore manuale vista (non invia comandi alla TV)
                            contextCard

                            // Esito comando con distinzione tra richiesta inviata e conferma TV
                            CommandStatusBanner(
                                message: store.commandStatusMessage,
                                tone: store.commandStatusTone,
                                isPending: store.isCommandPending
                            )

                            // Sezioni adattive secondo la matrice di visibilità
                            let currentSource = store.context.source

                            if currentSource.showsYouTubeControls {
                                YouTubeControlSection()
                            }

                            if currentSource.showsAppSearchUnavailableNotice {
                                appSearchUnavailableCard
                            }

                            if currentSource.showsNavigationAndMedia {
                                sectionBlock(title: "Navigazione") {
                                    DPadView()
                                        .frame(maxWidth: .infinity)
                                }

                                sectionBlock(title: "Riproduzione") {
                                    MediaControlsView()
                                }
                            }

                            if currentSource.showsDedicatedVolumeSection {
                                sectionBlock(title: "Volume") {
                                    VolumeRowView()
                                }
                            }

                            if currentSource.showsChannelsShortcut {
                                antennaQuickCard
                            }

                            if currentSource.showsScreenShareSection {
                                screenShareCard
                            }

                            // Altri comandi espandibili (sempre disponibili in tutte le viste)
                            otherControlsCard

                            footerBar
                        }
                        .padding(.horizontal, 16)
                        .padding(.top, 8)
                        .padding(.bottom, 28)
                    }
                    .background(Color(.systemGroupedBackground))
                    .refreshable {
                        await store.refreshAllNow()
                    }
                }
            }
            .navigationTitle("Salotto")
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    HStack(spacing: 6) {
                        TVStatusDot(indicator: store.tvPowerIndicator)
                        Text(store.connectionSummary)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }

                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button {
                        Task { await store.send(.power(.on)) }
                    } label: {
                        Label("Accendi", systemImage: "power")
                    }
                    .tint(.green)
                    .disabled(store.isCommandPending || !store.isConfigured)
                    .accessibilityLabel("Accendi TV")
                    .accessibilityHint("Invia Wake-on-LAN multi-onda")

                    Button {
                        Task { await store.send(.power(.off)) }
                    } label: {
                        Label("Spegni", systemImage: "moon.zzz.fill")
                    }
                    .tint(.red)
                    .disabled(store.isCommandPending || !store.isConfigured)
                    .accessibilityLabel("Spegni TV")
                    .accessibilityHint("Richiede lo standby con pressione breve Power")
                }

                ToolbarSpacer(.fixed, placement: .topBarTrailing)

                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        store.showServerSetup = true
                    } label: {
                        Label("Server", systemImage: "wifi")
                    }
                    .accessibilityLabel("Configura server Raspberry Pi")
                }
            }
        }
    }

    private var unconfiguredView: some View {
        ContentUnavailableView {
            Label("Collega il server Salotto", systemImage: "av.remote.fill")
        } description: {
            Text("Inserisci l’indirizzo IP locale del Raspberry Pi (porta 8765) per controllare la TV Samsung dalla rete Wi-Fi.")
        } actions: {
            Button("Configura server") {
                store.showServerSetup = true
            }
            .buttonStyle(.glassProminent)
        }
        .background(Color(.systemGroupedBackground))
    }

    private var contextCard: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(store.context.source.sectionHeading)
                    .font(.subheadline.weight(.semibold))
                Text(store.context.formattedNote)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 8)

            Menu {
                Section("Adatta solo l’interfaccia (non cambia la TV)") {
                    ForEach(TVSource.allCases) { option in
                        Button {
                            Task { await store.selectViewOnly(option) }
                        } label: {
                            if option == store.context.source {
                                Label(option.menuTitle, systemImage: "checkmark")
                            } else {
                                Text(option.menuTitle)
                            }
                        }
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Text("Vista")
                        .font(.caption.weight(.semibold))
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.caption2.weight(.semibold))
                }
            }
            .buttonStyle(.glass)
            .disabled(store.isCommandPending)
            .accessibilityLabel("Selettore vista telecomando")
            .accessibilityHint("Adatta solo l’interfaccia senza inviare comandi alla TV")
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
    }

    private var appSearchUnavailableCard: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "info.circle.fill")
                .foregroundStyle(.secondary)
                .padding(.top, 2)
            Text("Su questa TV la ricerca da smartphone è disponibile solo per YouTube. Per \(store.context.source.shortTitle) usa la ricerca direttamente sulla TV.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
    }

    private var antennaQuickCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("CANALI PREFERITI · IN ONDA")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Palinsesto", systemImage: "calendar.day.timeline.left") {
                    onOpenGuide()
                }
                .font(.caption.weight(.semibold))
                .buttonStyle(.glass)
            }

            // Controlli rapidi Volume + CH in una sola riga
            GlassEffectContainer(spacing: 8) {
                HStack(spacing: 8) {
                    compactGlassButton("−2", systemImage: "speaker.wave.1.fill", accessibility: "Abbassa volume di 2") {
                        await store.send(.volume(-2))
                    }
                    compactGlassIconButton("speaker.slash.fill", accessibility: "Muto") {
                        await store.send(.key("KEY_MUTE"))
                    }
                    compactGlassButton("+2", systemImage: "speaker.wave.3.fill", accessibility: "Alza volume di 2") {
                        await store.send(.volume(2))
                    }
                    compactGlassButton("CH −", systemImage: nil, accessibility: "Canale precedente") {
                        await store.send(.key("KEY_CHDOWN"))
                    }
                    compactGlassButton("CH +", systemImage: nil, accessibility: "Canale successivo") {
                        await store.send(.key("KEY_CHUP"))
                    }
                }
            }

            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                ForEach(store.pinnedFavorites, id: \.self) { number in
                    FavoriteChannelCard(
                        number: number,
                        epg: store.epgByChannel[number],
                        isPending: store.isCommandPending,
                        onTune: { Task { await store.send(.channel(number)) } },
                        onTogglePin: { store.toggleFavorite(number) }
                    )
                }
            }

            HStack {
                Text(store.epgStatusFooter)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                Spacer(minLength: 8)
                Button("Tutti i 45 canali →") {
                    onOpenChannels()
                }
                .font(.caption.weight(.semibold))
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
    }

    private var screenShareCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Condivisione schermo PC", systemImage: "airplayvideo")
                .font(.headline)

            Text("Da iPhone puoi aprire o chiudere il ricevitore sulla TV e usare i controlli. La cattura schermo richiede un browser desktop su PC.")
                .font(.footnote)
                .foregroundStyle(.secondary)

            HStack(spacing: 10) {
                Button("Apri sulla TV", systemImage: "tv") {
                    Task { await store.send(.screen(.open)) }
                }
                .buttonStyle(.glassProminent)
                .disabled(store.isCommandPending)

                Button("Chiudi ricevitore", systemImage: "xmark.circle") {
                    Task { await store.send(.screen(.stop)) }
                }
                .buttonStyle(.glass)
                .tint(.red)
                .disabled(store.isCommandPending)
            }

            if let shareURL = store.sharePageURL {
                Link(destination: shareURL) {
                    Label("Apri pagina /share nel browser", systemImage: "safari")
                        .font(.footnote.weight(.medium))
                }
                .padding(.top, 2)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
    }

    private var otherControlsCard: some View {
        DisclosureGroup(isExpanded: $isOtherControlsExpanded) {
            VStack(alignment: .leading, spacing: 10) {
                LazyVGrid(
                    columns: [
                        GridItem(.flexible(), spacing: 8),
                        GridItem(.flexible(), spacing: 8),
                        GridItem(.flexible(), spacing: 8)
                    ],
                    spacing: 8
                ) {
                    ForEach(extraCommands, id: \.title) { item in
                        Button {
                            Task { await store.send(.key(item.key)) }
                        } label: {
                            Text(item.title)
                                .font(.footnote.weight(.medium))
                                .lineLimit(1)
                                .minimumScaleFactor(0.85)
                                .frame(maxWidth: .infinity, minHeight: 40)
                        }
                        .buttonStyle(.glass)
                        .disabled(store.isCommandPending)
                    }
                }
                .padding(.top, 8)

                Text("Per navigare nei menu mentre guardi i canali antenna, scegli «Tutti i comandi» dal selettore Vista.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        } label: {
            Label("Altri comandi", systemImage: "ellipsis.circle")
                .font(.subheadline.weight(.semibold))
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
    }

    private var footerBar: some View {
        HStack {
            Text("Solo rete locale")
            Spacer()
            Text("Samsung KS7000")
        }
        .font(.caption2)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 4)
    }

    private func sectionBlock<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title.uppercased())
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 4)
            content()
        }
    }

    private func compactGlassButton(
        _ title: String,
        systemImage: String?,
        accessibility: String,
        action: @escaping () async -> Void
    ) -> some View {
        Button {
            Task { await action() }
        } label: {
            HStack(spacing: 3) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(.caption.weight(.semibold))
                }
                Text(title)
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            .frame(maxWidth: .infinity, minHeight: 42)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: Capsule())
        .disabled(store.isCommandPending)
        .accessibilityLabel(accessibility)
    }

    private func compactGlassIconButton(
        _ systemImage: String,
        accessibility: String,
        action: @escaping () async -> Void
    ) -> some View {
        Button {
            Task { await action() }
        } label: {
            Image(systemName: systemImage)
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: 42)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: Capsule())
        .disabled(store.isCommandPending)
        .accessibilityLabel(accessibility)
    }
}
