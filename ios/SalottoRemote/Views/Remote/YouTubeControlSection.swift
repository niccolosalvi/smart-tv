import SwiftUI

/// Controlli YouTube nativi: riproduzione diretta da link, ricerca con tastiera iOS
/// e cursore temporale interattivo con anteprima fotogramma da storyboard live.
struct YouTubeControlSection: View {
    @Environment(RemoteStore.self) private var store

    @State private var videoURLText: String = ""
    @State private var searchQueryText: String = ""
    @State private var validationMessage: String?

    @FocusState private var focusedField: Field?

    private enum Field: Hashable {
        case url
        case search
        case manualTime
    }

    var body: some View {
        @Bindable var storyboard = store.storyboard

        VStack(alignment: .leading, spacing: 14) {
            // Link diretto video YouTube
            VStack(alignment: .leading, spacing: 6) {
                Text("LINK VIDEO YOUTUBE")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                HStack(spacing: 8) {
                    HStack(spacing: 6) {
                        Image(systemName: "link")
                            .foregroundStyle(.secondary)
                        TextField("Incolla link YouTube (es. youtu.be/…)", text: $videoURLText)
                            .keyboardType(.URL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .submitLabel(.go)
                            .focused($focusedField, equals: .url)
                            .onSubmit { submitDirectURL() }
                            .onChange(of: videoURLText) { _, newValue in
                                validationMessage = nil
                                if let videoId = YouTubeInputValidator.extractVideoID(from: newValue) {
                                    store.storyboard.syncVideo(id: videoId, client: store.client)
                                }
                            }
                        if !videoURLText.isEmpty {
                            Button {
                                videoURLText = ""
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Cancella link")
                        }
                    }
                    .padding(.horizontal, 12)
                    .frame(minHeight: 44)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(Color(.tertiarySystemGroupedBackground))
                    )

                    Button("Riproduci") {
                        submitDirectURL()
                    }
                    .buttonStyle(.glassProminent)
                    .disabled(store.isCommandPending || videoURLText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }

            // Ricerca su YouTube dalla tastiera del dispositivo
            VStack(alignment: .leading, spacing: 6) {
                Text("CERCA SU YOUTUBE")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                HStack(spacing: 8) {
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass")
                            .foregroundStyle(.secondary)
                        TextField("Cerca un video sulla TV", text: $searchQueryText)
                            .submitLabel(.search)
                            .focused($focusedField, equals: .search)
                            .onSubmit { submitSearch() }
                            .onChange(of: searchQueryText) { _, newValue in
                                validationMessage = nil
                                if newValue.count > YouTubeInputValidator.maxQueryLength {
                                    searchQueryText = String(newValue.prefix(YouTubeInputValidator.maxQueryLength))
                                }
                            }
                        if !searchQueryText.isEmpty {
                            Button {
                                searchQueryText = ""
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Cancella ricerca")
                        }
                    }
                    .padding(.horizontal, 12)
                    .frame(minHeight: 44)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(Color(.tertiarySystemGroupedBackground))
                    )

                    Button("Cerca") {
                        submitSearch()
                    }
                    .buttonStyle(.glass)
                    .disabled(store.isCommandPending || searchQueryText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

                Text("Con un link il video si avvia direttamente su YouTube sulla TV. Con Cerca apre i risultati nell’app. Query e link sono esclusi dai log.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if let validationMessage {
                Label(validationMessage, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }

            Divider()

            // Salta al minuto con anteprima fotogramma storyboard
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("SALTA AL MINUTO")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)

                    Spacer()

                    Text(storyboard.formattedReadout)
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(
                            Capsule().fill(Color(.tertiarySystemGroupedBackground))
                        )

                    Button {
                        withAnimation(.snappy) {
                            storyboard.togglePreviewVisibility()
                        }
                    } label: {
                        Image(systemName: storyboard.isPreviewVisible ? "eye.slash" : "eye")
                            .font(.subheadline)
                            .frame(width: 32, height: 32)
                    }
                    .buttonStyle(.glass)
                    .accessibilityLabel(storyboard.isPreviewVisible ? "Nascondi anteprima" : "Mostra anteprima")
                }

                if storyboard.isPreviewVisible {
                    previewCard
                }

                Slider(
                    value: Binding(
                        get: { Double(storyboard.seekSeconds) },
                        set: { newVal in
                            storyboard.scrub(to: Int(newVal.rounded()), updateTextField: true)
                        }
                    ),
                    in: 0...storyboard.sliderUpperBound,
                    step: 1
                )
                .disabled(store.isCommandPending)
                .accessibilityLabel("Cursore minutaggio video YouTube")

                // Pulsanti rapidi -1m / -10s / +10s / +1m
                GlassEffectContainer(spacing: 8) {
                    HStack(spacing: 8) {
                        stepButton(label: "−1m", delta: -60)
                        stepButton(label: "−10s", delta: -10)
                        stepButton(label: "+10s", delta: 10)
                        stepButton(label: "+1m", delta: 60)
                    }
                }

                // Minutaggio esatto MM:SS + conferma invio sulla TV
                HStack(spacing: 8) {
                    TextField("MM:SS", text: Binding(
                        get: { storyboard.seekTimeText },
                        set: { storyboard.handleManualTimeInput($0) }
                    ))
                    .keyboardType(.numbersAndPunctuation)
                    .multilineTextAlignment(.center)
                    .font(.subheadline.weight(.semibold).monospacedDigit())
                    .focused($focusedField, equals: .manualTime)
                    .onChange(of: focusedField) { _, field in
                        let editing = (field == .manualTime)
                        storyboard.isEditingManualTime = editing
                        if !editing {
                            storyboard.normalizeManualTimeInput()
                        }
                    }
                    .onSubmit { submitSeek() }
                    .frame(width: 96, height: 44)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(Color(.tertiarySystemGroupedBackground))
                    )
                    .accessibilityLabel("Minutaggio esatto in formato minuti e secondi")

                    Button {
                        submitSeek()
                    } label: {
                        Text("Vai a \(storyboard.formattedCurrentTime) sulla TV")
                            .font(.subheadline.weight(.semibold).monospacedDigit())
                            .frame(maxWidth: .infinity, minHeight: 32)
                    }
                    .buttonStyle(.glassProminent)
                    .disabled(store.isCommandPending)
                }
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
    }

    private var previewCard: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.black)

            if let image = store.storyboard.previewImage {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
            } else {
                VStack(spacing: 6) {
                    if store.storyboard.isLoadingStoryboard {
                        ProgressView()
                            .tint(.white)
                    } else {
                        Image(systemName: "play.rectangle.fill")
                            .font(.title2)
                            .foregroundStyle(.white.opacity(0.45))
                    }
                    Text("Incolla o avvia un link YouTube (oppure attendi il rilevamento dalla TV) per l’anteprima del fotogramma mentre muovi lo slider.")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.7))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 16)
                }
            }

            VStack {
                if !store.storyboard.videoTitle.isEmpty {
                    HStack {
                        Text(store.storyboard.videoTitle)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(.black.opacity(0.68), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        Spacer()
                    }
                }
                Spacer()
                if store.storyboard.currentVideoId != nil {
                    HStack {
                        Spacer()
                        Text(store.storyboard.formattedCurrentTime)
                            .font(.caption.weight(.bold).monospacedDigit())
                            .foregroundStyle(.white)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(.black.opacity(0.78), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }
                }
            }
            .padding(8)
        }
        .aspectRatio(16 / 9, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color(.separator).opacity(0.35), lineWidth: 1)
        )
    }

    private func stepButton(label: String, delta: Int) -> some View {
        Button {
            store.storyboard.step(by: delta)
        } label: {
            Text(label)
                .font(.caption.weight(.semibold).monospacedDigit())
                .frame(maxWidth: .infinity, minHeight: 36)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: Capsule())
        .disabled(store.isCommandPending)
    }

    private func submitDirectURL() {
        focusedField = nil
        let raw = videoURLText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard YouTubeInputValidator.extractVideoID(from: raw) != nil else {
            validationMessage = "Inserisci un link YouTube valido (es. https://youtu.be/… o youtube.com/watch?v=…)."
            return
        }
        validationMessage = nil
        Task {
            let ok = await store.sendYouTubeDirectURL(raw)
            if ok {
                videoURLText = ""
            }
        }
    }

    private func submitSearch() {
        focusedField = nil
        let raw = searchQueryText
        guard !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            validationMessage = "Scrivi cosa vuoi cercare."
            return
        }
        validationMessage = nil
        Task {
            let isLink = YouTubeInputValidator.extractVideoID(from: raw) != nil
            let ok = await store.sendYouTubeSearchOrLink(raw)
            if ok && isLink {
                searchQueryText = ""
            }
        }
    }

    private func submitSeek() {
        focusedField = nil
        let target: Int
        if let parsed = YouTubeInputValidator.parseSeekTime(store.storyboard.seekTimeText) {
            target = parsed
        } else {
            validationMessage = "Inserisci un orario valido in formato MM:SS o HH:MM:SS."
            return
        }
        validationMessage = nil
        Task {
            _ = await store.sendYouTubeSeek(seconds: target)
        }
    }
}
