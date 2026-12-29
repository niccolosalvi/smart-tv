import SwiftUI

/// Tab Palinsesto completo: tutti i 45 canali del digitale terrestre con modalità
/// In onda, Prima serata (20:30–23:00 Italia) e Giornata, ricerca testuale e filtri per giorno/preferiti/categoria.
struct PalinsestoView: View {
    @Environment(RemoteStore.self) private var store

    enum ViewMode: String, CaseIterable, Identifiable {
        case now
        case prime
        case day

        var id: String { rawValue }

        var title: String {
            switch self {
            case .now: "In onda"
            case .prime: "Prima serata"
            case .day: "Giornata"
            }
        }
    }

    @State private var mode: ViewMode = .now
    @State private var selectedDay: String?
    @State private var selectedCategory: ChannelCategory = .all
    @State private var favoritesOnly: Bool = false
    @State private var searchQuery: String = ""
    @State private var focusedChannelNumber: String?
    @State private var selectedProgram: SelectedProgramContext?

    var body: some View {
        NavigationStack {
            TimelineView(.periodic(from: .now, by: 30)) { timeline in
                let nowSec = timeline.date.timeIntervalSince1970
                contentBody(nowSec: nowSec)
            }
            .background(Color(.systemGroupedBackground))
            .searchable(text: $searchQuery, prompt: "Cerca canale, titolo o parola chiave")
            .navigationTitle("Palinsesto")
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Aggiorna", systemImage: "arrow.clockwise") {
                        Task { await loadGuide() }
                    }
                    .disabled(store.isLoadingFullEPG || !store.isConfigured)
                }
            }
            .task {
                if store.fullEPG == nil, store.isConfigured {
                    await loadGuide()
                } else {
                    syncDefaultDayIfNeeded()
                }
            }
            .sheet(item: $selectedProgram) { selection in
                ProgramDetailSheet(selection: selection) { channelNum in
                    focusedChannelNumber = channelNum
                    mode = .day
                }
            }
        }
    }

    @ViewBuilder
    private func contentBody(nowSec: TimeInterval) -> some View {
        if !store.isConfigured {
            ContentUnavailableView(
                "Server non configurato",
                systemImage: "wifi.slash",
                description: Text("Configura l’indirizzo del Raspberry Pi per consultare il palinsesto TV.")
            )
        } else if let guide = store.fullEPG {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    controlsHeader(guide: guide, nowSec: nowSec)

                    if let err = store.fullEPGError {
                        CommandStatusBanner(message: "Errore aggiornamento: \(err)", tone: .error, isPending: false)
                    }

                    let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                    let matchingChannels = filteredChannels(from: guide)

                    if mode == .now && q.isEmpty && focusedChannelNumber == nil {
                        nowSection(channels: matchingChannels, nowSec: nowSec)
                    } else {
                        let bounds = effectiveBounds(nowSec: nowSec)
                        scheduleSection(channels: matchingChannels, nowSec: nowSec, query: q, bounds: bounds)
                    }

                    // Footer stato guida
                    Text(
                        ItalyDateFormatting.formatEPGStatusFooter(
                            source: guide.source,
                            updatedAt: guide.updatedAt,
                            downloadedAt: guide.downloadedAt,
                            sourceUpdatedAt: guide.sourceUpdatedAt,
                            stale: guide.stale,
                            error: guide.error,
                            autoRefresh: guide.autoRefresh,
                            nextRefreshAt: guide.nextRefreshAt
                        )
                    )
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .padding(.top, 8)
                }
                .padding(.horizontal, 16)
                .padding(.top, 6)
                .padding(.bottom, 28)
            }
            .refreshable {
                await loadGuide()
            }
        } else if store.isLoadingFullEPG {
            VStack(spacing: 12) {
                ProgressView()
                Text("Caricamento del palinsesto TV…")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ContentUnavailableView {
                Label("Palinsesto non disponibile", systemImage: "tv.slash")
            } description: {
                Text(store.fullEPGError ?? "Impossibile caricare il palinsesto completo dal server.")
            } actions: {
                Button("Riprova") {
                    Task { await loadGuide() }
                }
                .buttonStyle(.glassProminent)
            }
        }
    }

    private func controlsHeader(guide: EPGFullSnapshot, nowSec: TimeInterval) -> some View {
        let totalPrograms = guide.channels.reduce(0) { $0 + $1.programs.count }
        let todayKey = ItalyDateFormatting.dayKey(from: guide.serverTime > 0 ? guide.serverTime : nowSec)
        let showDays = !guide.days.isEmpty && (mode != .now || !searchQuery.trimmingCharacters(in: .whitespaces).isEmpty || focusedChannelNumber != nil)

        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Picker("Modalità", selection: $mode) {
                    ForEach(ViewMode.allCases) { item in
                        Text(item.title).tag(item)
                    }
                }
                .pickerStyle(.segmented)
                .onChange(of: mode) { _, newMode in
                    if newMode == .now {
                        focusedChannelNumber = nil
                    }
                }
            }

            HStack {
                Text("\(guide.channels.count) canali · \(totalPrograms.formatted()) programmi")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                Spacer()
                if let focused = focusedChannelNumber {
                    Button {
                        withAnimation(.snappy) {
                            focusedChannelNumber = nil
                        }
                    } label: {
                        Label("Tutti i canali", systemImage: "chevron.left")
                            .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.glass)
                    .accessibilityLabel("Torna a tutti i canali da canale \(focused)")
                }
            }

            // Pillole giorni (Europe/Rome)
            if showDays {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(guide.days, id: \.self) { dayKey in
                            let isSelected = (dayKey == selectedDay)
                            Button(ItalyDateFormatting.dayLabel(for: dayKey, relativeTo: todayKey)) {
                                withAnimation(.snappy) {
                                    selectedDay = dayKey
                                    if mode == .now {
                                        mode = .day
                                    }
                                }
                            }
                            .font(.caption.weight(isSelected ? .semibold : .medium))
                            .selectableGlassButton(isSelected: isSelected)
                        }
                    }
                    .padding(.horizontal, 2)
                }
            }

            // Solo preferiti + categorie
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    Button {
                        withAnimation(.snappy) {
                            favoritesOnly.toggle()
                        }
                    } label: {
                        Label("Preferiti", systemImage: favoritesOnly ? "star.fill" : "star")
                    }
                    .font(.caption.weight(favoritesOnly ? .semibold : .medium))
                    .selectableGlassButton(isSelected: favoritesOnly, tint: .orange)

                    Divider()
                        .frame(height: 18)

                    ForEach(ChannelCategory.allCases) { category in
                        let isSelected = (selectedCategory == category)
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
        }
    }

    @ViewBuilder
    private func nowSection(channels: [EPGFullChannel], nowSec: TimeInterval) -> some View {
        if channels.isEmpty {
            emptyFilterView
        } else {
            LazyVStack(spacing: 12) {
                ForEach(channels) { channel in
                    nowChannelCard(channel: channel, nowSec: nowSec)
                }
            }
        }
    }

    private func nowChannelCard(channel: EPGFullChannel, nowSec: TimeInterval) -> some View {
        let current = channel.liveProgram(at: nowSec)
        let next = channel.nextProgram(at: nowSec)
        let isFav = store.isFavorite(channel.number)

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text(channel.number)
                    .font(.caption.weight(.bold).monospacedDigit())
                    .foregroundStyle(.white)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 6, style: .continuous))

                Text(channel.name)
                    .font(.headline)
                    .lineLimit(1)

                if isFav {
                    Image(systemName: "star.fill")
                        .font(.caption2)
                        .foregroundStyle(.yellow)
                        .accessibilityLabel("Preferito")
                }

                Spacer(minLength: 6)

                Button("Guarda") {
                    Task { await store.send(.channel(channel.number)) }
                }
                .font(.caption.weight(.semibold))
                .buttonStyle(.glassProminent)
                .disabled(store.isCommandPending)
                .accessibilityLabel("Sintonizza canale \(channel.number) \(channel.name) sulla TV")
            }

            if let current {
                Button {
                    selectedProgram = SelectedProgramContext(
                        channelNumber: channel.number,
                        channelName: channel.name,
                        category: channel.channelCategory,
                        program: current
                    )
                } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            HStack(spacing: 5) {
                                Circle()
                                    .fill(.green)
                                    .frame(width: 6, height: 6)
                                Text("IN ONDA")
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(.green)
                            }
                            Spacer()
                            Text("\(ItalyDateFormatting.timeString(from: current.start)) – \(ItalyDateFormatting.timeString(from: current.end))")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }

                        Text(current.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .multilineTextAlignment(.leading)

                        if let desc = current.desc, !desc.isEmpty {
                            Text(desc)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                        }

                        ProgressView(value: current.progress(at: nowSec))
                            .tint(.green)
                    }
                    .padding(11)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(Color.green.opacity(0.08))
                            .overlay(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .strokeBorder(Color.green.opacity(0.28), lineWidth: 1)
                            )
                    )
                }
                .buttonStyle(.plain)
            } else {
                Text("Nessun programma in onda indicato.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            if let next {
                HStack(spacing: 6) {
                    Text(ItalyDateFormatting.timeString(from: next.start))
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.primary)
                    Text(next.title)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            HStack {
                Text(channel.channelCategory.badgeTitle.uppercased())
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.tertiary)
                Spacer()
                Button("Tutta la giornata →") {
                    withAnimation(.snappy) {
                        focusedChannelNumber = channel.number
                        mode = .day
                    }
                }
                .font(.caption.weight(.medium))
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
    }

    @ViewBuilder
    private func scheduleSection(
        channels: [EPGFullChannel],
        nowSec: TimeInterval,
        query: String,
        bounds: (start: TimeInterval, end: TimeInterval)
    ) -> some View {
        let sections: [(channel: EPGFullChannel, items: [EPGProgram])] = channels.compactMap { ch in
            let chMatch = query.isEmpty
                || ch.number.contains(query)
                || ch.name.lowercased().contains(query)
            let items = ch.programs.filter { p in
                guard p.end > bounds.start && p.start < bounds.end else { return false }
                if query.isEmpty || chMatch { return true }
                return p.title.lowercased().contains(query)
                    || (p.desc?.lowercased().contains(query) ?? false)
            }
            return items.isEmpty ? nil : (ch, items)
        }

        if sections.isEmpty {
            emptyFilterView
        } else {
            LazyVStack(spacing: 14) {
                ForEach(sections, id: \.channel.id) { section in
                    VStack(alignment: .leading, spacing: 0) {
                        // Intestazione canale
                        HStack(spacing: 8) {
                            Text(section.channel.number)
                                .font(.caption.weight(.bold).monospacedDigit())
                                .foregroundStyle(.white)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 6, style: .continuous))

                            Text(section.channel.name)
                                .font(.subheadline.weight(.semibold))
                                .lineLimit(1)

                            Text("\(section.items.count) prog.")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)

                            Spacer(minLength: 6)

                            Button("Guarda") {
                                Task { await store.send(.channel(section.channel.number)) }
                            }
                            .font(.caption.weight(.semibold))
                            .buttonStyle(.glass)
                            .disabled(store.isCommandPending)
                        }
                        .padding(12)
                        .background(Color(.tertiarySystemGroupedBackground))

                        // Righe programmi
                        ForEach(Array(section.items.enumerated()), id: \.element.id) { index, program in
                            let isLive = program.isLive(at: nowSec)
                            let isPast = program.isPast(at: nowSec)

                            Button {
                                selectedProgram = SelectedProgramContext(
                                    channelNumber: section.channel.number,
                                    channelName: section.channel.name,
                                    category: section.channel.channelCategory,
                                    program: program
                                )
                            } label: {
                                HStack(alignment: .top, spacing: 10) {
                                    Text("\(ItalyDateFormatting.timeString(from: program.start))–\(ItalyDateFormatting.timeString(from: program.end))")
                                        .font(.caption.weight(.semibold).monospacedDigit())
                                        .foregroundStyle(.secondary)
                                        .frame(width: 82, alignment: .leading)

                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(program.title)
                                            .font(.subheadline.weight(.medium))
                                            .foregroundStyle(.primary)
                                            .multilineTextAlignment(.leading)

                                        if let desc = program.desc, !desc.isEmpty {
                                            Text(desc)
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                                .lineLimit(2)
                                                .multilineTextAlignment(.leading)
                                        }
                                    }

                                    Spacer(minLength: 4)

                                    if isLive {
                                        Text("IN ONDA")
                                            .font(.caption2.weight(.bold))
                                            .foregroundStyle(.green)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 3)
                                            .background(.green.opacity(0.14), in: Capsule())
                                    } else {
                                        Text(program.formattedDuration)
                                            .font(.caption2.monospacedDigit())
                                            .foregroundStyle(.tertiary)
                                    }
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 10)
                                .background(isLive ? Color.green.opacity(0.06) : Color.clear)
                                .opacity(isPast ? 0.55 : 1)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)

                            if index < section.items.count - 1 {
                                Divider()
                                    .padding(.leading, 12)
                            }
                        }
                    }
                    .background(Color(.secondarySystemGroupedBackground))
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
            }
        }
    }

    private var emptyFilterView: some View {
        ContentUnavailableView(
            "Nessun programma trovato",
            systemImage: "magnifyingglass",
            description: Text("Prova a cambiare giorno, categoria o parola chiave.")
        )
        .padding(.vertical, 24)
    }

    private func filteredChannels(from guide: EPGFullSnapshot) -> [EPGFullChannel] {
        guide.channels.filter { ch in
            if let focused = focusedChannelNumber, ch.number != focused {
                return false
            }
            if favoritesOnly && !store.isFavorite(ch.number) {
                return false
            }
            if selectedCategory != .all && ch.channelCategory != selectedCategory {
                return false
            }
            return true
        }
    }

    private func effectiveBounds(nowSec: TimeInterval) -> (start: TimeInterval, end: TimeInterval) {
        if mode == .prime {
            if let day = selectedDay, let b = ItalyDateFormatting.primeTimeBounds(for: day) {
                return b
            }
            return (nowSec, nowSec + 86_400)
        }
        if let day = selectedDay, let b = ItalyDateFormatting.dayBounds(for: day) {
            return b
        }
        return (0, 4_102_444_800)
    }

    private func loadGuide() async {
        await store.refreshFullEPG()
        syncDefaultDayIfNeeded()
    }

    private func syncDefaultDayIfNeeded() {
        guard let guide = store.fullEPG, !guide.days.isEmpty else { return }
        if let current = selectedDay, guide.days.contains(current) { return }
        let todayKey = ItalyDateFormatting.dayKey(from: guide.serverTime > 0 ? guide.serverTime : Date().timeIntervalSince1970)
        selectedDay = guide.days.contains(todayKey) ? todayKey : guide.days.first
    }
}
