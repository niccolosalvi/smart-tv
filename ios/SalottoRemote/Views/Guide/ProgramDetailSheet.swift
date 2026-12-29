import SwiftUI

struct SelectedProgramContext: Identifiable, Hashable {
    let channelNumber: String
    let channelName: String
    let category: ChannelCategory
    let program: EPGProgram

    var id: String { "\(channelNumber)-\(program.id)" }
}

/// Foglio nativo di dettaglio programma dal Palinsesto completo.
struct ProgramDetailSheet: View {
    @Environment(RemoteStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    let selection: SelectedProgramContext
    let onOpenChannelDay: (String) -> Void

    var body: some View {
        let now = Date().timeIntervalSince1970
        let isLive = selection.program.isLive(at: now)
        let todayKey = ItalyDateFormatting.dayKey(from: now)
        let programDayKey = ItalyDateFormatting.dayKey(from: selection.program.start)

        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    // Identità canale
                    HStack(spacing: 8) {
                        Text(selection.channelNumber)
                            .font(.caption.weight(.bold).monospacedDigit())
                            .foregroundStyle(.white)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 6, style: .continuous))

                        Text("\(selection.channelName) · \(selection.category.badgeTitle)")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.secondary)
                    }

                    // Titolo programma
                    Text(selection.program.title)
                        .font(.title3.weight(.bold))
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)

                    // Fascia oraria + durata + badge In onda
                    HStack(spacing: 8) {
                        if isLive {
                            HStack(spacing: 5) {
                                Circle()
                                    .fill(.green)
                                    .frame(width: 7, height: 7)
                                Text("IN ONDA")
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(.green)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(.green.opacity(0.14), in: Capsule())
                        }

                        Text("\(ItalyDateFormatting.timeString(from: selection.program.start)) – \(ItalyDateFormatting.timeString(from: selection.program.end)) (\(selection.program.formattedDuration))")
                            .font(.subheadline.weight(.medium).monospacedDigit())
                            .foregroundStyle(.primary)

                        Text("· \(ItalyDateFormatting.dayLabel(for: programDayKey, relativeTo: todayKey))")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }

                    if isLive {
                        ProgressView(value: selection.program.progress(at: now))
                            .tint(.green)
                    }

                    Divider()

                    Text(selection.program.desc ?? "Nessuna descrizione disponibile per questo programma.")
                        .font(.body)
                        .foregroundStyle(selection.program.desc == nil ? .secondary : .primary)
                        .fixedSize(horizontal: false, vertical: true)

                    // Azioni principali
                    VStack(spacing: 10) {
                        Button {
                            Task {
                                _ = await store.send(.channel(selection.channelNumber))
                                dismiss()
                            }
                        } label: {
                            Label("Guarda canale \(selection.channelNumber) sulla TV", systemImage: "tv.fill")
                                .font(.headline)
                                .frame(maxWidth: .infinity, minHeight: 36)
                        }
                        .buttonStyle(.glassProminent)
                        .disabled(store.isCommandPending)

                        Button {
                            dismiss()
                            onOpenChannelDay(selection.channelNumber)
                        } label: {
                            Label("Vedi giornata canale", systemImage: "calendar")
                                .font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity, minHeight: 34)
                        }
                        .buttonStyle(.glass)
                    }
                    .padding(.top, 8)
                }
                .padding(20)
            }
            .navigationTitle("Dettaglio programma")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Chiudi", systemImage: "xmark") {
                        dismiss()
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}
