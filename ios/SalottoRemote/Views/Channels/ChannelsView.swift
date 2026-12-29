import SwiftUI

/// Tab Canali: controlli rapidi antenna, inserimento diretto 1–4 cifre, pulsanti diretti 1–9,
/// schede preferiti con programmi in onda ed elenco completo dei 45 canali filtrabili per categoria e ricerca.
struct ChannelsView: View {
    @Environment(RemoteStore.self) private var store

    let onOpenFullGuide: () -> Void

    @State private var channelInput: String = ""
    @State private var selectedCategory: ChannelCategory = .all
    @State private var searchText: String = ""
    @FocusState private var isChannelFieldFocused: Bool

    private var filteredChannels: [ChannelInfo] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return ChannelCatalog.allChannels.filter { channel in
            if selectedCategory != .all && channel.category != selectedCategory {
                return false
            }
            if !query.isEmpty {
                return channel.number.contains(query) || channel.name.lowercased().contains(query)
            }
            return true
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    // Controlli rapidi Volume + CH + inserimento diretto + 1-9
                    directTuningCard

                    // Preferiti in onda
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("PREFERITI · IN ONDA")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button("Palinsesto completo", systemImage: "calendar.day.timeline.left") {
                                onOpenFullGuide()
                            }
                            .font(.caption.weight(.semibold))
                            .buttonStyle(.glassProminent)
                        }
                        .padding(.horizontal, 4)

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

                        Text(store.epgStatusFooter)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 4)
                    }

                    // Elenco completo dei 45 canali
                    VStack(alignment: .leading, spacing: 10) {
                        Text("TUTTI I CANALI (\(filteredChannels.count))")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 4)

                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(ChannelCategory.allCases) { category in
                                    let isSelected = selectedCategory == category
                                    Button(category.title) {
                                        withAnimation(.snappy) {
                                            selectedCategory = category
                                        }
                                    }
                                    .font(.caption.weight(isSelected ? .semibold : .medium))
                                    .selectableGlassButton(isSelected: isSelected)
                                }
                            }
                            .padding(.horizontal, 2)
                        }

                        LazyVStack(spacing: 6) {
                            ForEach(filteredChannels) { channel in
                                channelDirectoryRow(channel)
                            }
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 28)
            }
            .background(Color(.systemGroupedBackground))
            .searchable(text: $searchText, prompt: "Filtra canale per nome o numero")
            .refreshable {
                await store.refreshEPG()
                if store.fullEPG != nil {
                    await store.refreshFullEPG(silent: true)
                }
            }
            .navigationTitle("Canali")
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Aggiorna guida", systemImage: "arrow.clockwise") {
                        Task { await store.refreshEPG() }
                    }
                    .disabled(!store.isConfigured)
                }
            }
        }
    }

    private var directTuningCard: some View {
        VStack(spacing: 12) {
            // Riga Volume + Canale -/+
            GlassEffectContainer(spacing: 8) {
                HStack(spacing: 8) {
                    quickButton("−2", icon: "speaker.wave.1.fill", accessibility: "Abbassa volume di 2") {
                        await store.send(.volume(-2))
                    }
                    quickIconButton("speaker.slash.fill", accessibility: "Muto") {
                        await store.send(.key("KEY_MUTE"))
                    }
                    quickButton("+2", icon: "speaker.wave.3.fill", accessibility: "Alza volume di 2") {
                        await store.send(.volume(2))
                    }
                    quickButton("CH −", icon: nil, accessibility: "Canale precedente") {
                        await store.send(.key("KEY_CHDOWN"))
                    }
                    quickButton("CH +", icon: nil, accessibility: "Canale successivo") {
                        await store.send(.key("KEY_CHUP"))
                    }
                }
            }

            // Inserimento diretto numero canale (1-4 cifre)
            HStack(spacing: 8) {
                TextField("N° canale (es. 20 o 501)", text: $channelInput)
                    .keyboardType(.numberPad)
                    .focused($isChannelFieldFocused)
                    .onChange(of: channelInput) { _, newValue in
                        let digitsOnly = String(newValue.filter { $0.isASCII && $0.isNumber }.prefix(4))
                        if digitsOnly != newValue {
                            channelInput = digitsOnly
                        }
                    }
                    .onSubmit { submitDirectChannel() }
                    .padding(.horizontal, 12)
                    .frame(height: 44)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(Color(.tertiarySystemGroupedBackground))
                    )
                    .accessibilityLabel("Numero del canale")

                Button("Vai") {
                    submitDirectChannel()
                }
                .buttonStyle(.glassProminent)
                .disabled(store.isCommandPending || channelInput.isEmpty)
            }

            // Pulsanti diretti 1–9 (selezionano direttamente il canale)
            GlassEffectContainer(spacing: 6) {
                HStack(spacing: 5) {
                    ForEach(1...9, id: \.self) { digit in
                        Button {
                            Task { await store.send(.channel(String(digit))) }
                        } label: {
                            Text("\(digit)")
                                .font(.subheadline.weight(.semibold).monospacedDigit())
                                .frame(maxWidth: .infinity, minHeight: 38)
                                .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .glassEffect(.regular.interactive(), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .disabled(store.isCommandPending)
                        .accessibilityLabel("Canale \(digit)")
                    }
                }
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
    }

    private func channelDirectoryRow(_ channel: ChannelInfo) -> some View {
        let isPinned = store.isFavorite(channel.number)
        let currentTitle = store.epgByChannel[channel.number]?.current?.title

        return HStack(spacing: 10) {
            Button {
                Task { await store.send(.channel(channel.number)) }
            } label: {
                HStack(spacing: 10) {
                    Text(channel.number)
                        .font(.caption.weight(.bold).monospacedDigit())
                        .foregroundStyle(.primary)
                        .frame(minWidth: 34, minHeight: 26)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(Color(.tertiarySystemGroupedBackground))
                        )

                    VStack(alignment: .leading, spacing: 2) {
                        Text(channel.name)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.primary)
                            .lineLimit(1)

                        if let currentTitle, !currentTitle.isEmpty {
                            Text(currentTitle)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }

                    Spacer(minLength: 4)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(store.isCommandPending)
            .accessibilityLabel("Canale \(channel.number), \(channel.name)")

            Button {
                store.toggleFavorite(channel.number)
            } label: {
                Image(systemName: isPinned ? "star.fill" : "star")
                    .font(.subheadline)
                    .foregroundStyle(isPinned ? .yellow : .secondary)
                    .frame(width: 36, height: 36)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isPinned ? "Rimuovi \(channel.name) dai preferiti" : "Aggiungi \(channel.name) ai preferiti")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
    }

    private func submitDirectChannel() {
        isChannelFieldFocused = false
        let raw = channelInput
        Task {
            let ok = await store.sendChannelNumber(raw)
            if ok {
                channelInput = ""
            }
        }
    }

    private func quickButton(
        _ title: String,
        icon: String?,
        accessibility: String,
        action: @escaping () async -> Void
    ) -> some View {
        Button {
            Task { await action() }
        } label: {
            HStack(spacing: 3) {
                if let icon {
                    Image(systemName: icon)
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

    private func quickIconButton(_ icon: String, accessibility: String, action: @escaping () async -> Void) -> some View {
        Button {
            Task { await action() }
        } label: {
            Image(systemName: icon)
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
