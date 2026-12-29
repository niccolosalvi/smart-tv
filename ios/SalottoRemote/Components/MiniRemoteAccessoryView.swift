import SwiftUI

/// Barra accessoria inferiore (`tabViewBottomAccessory`) integrata nella Tab Bar Liquid Glass di iOS 26.
/// Mantiene sempre a portata di pollice lo stato live della TV e i comandi Volume −2 / Muto / +2,
/// adattandosi automaticamente fra modalità `.expanded` (sopra la tab bar) e `.inline` (quando la tab bar si riduce allo scorrimento).
struct MiniRemoteAccessoryView: View {
    @Environment(RemoteStore.self) private var store
    @Environment(\.tabViewBottomAccessoryPlacement) private var placement

    var body: some View {
        HStack(spacing: 10) {
            HStack(spacing: 7) {
                if store.isCommandPending {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    TVStatusDot(indicator: store.tvPowerIndicator)
                }

                if placement != .inline {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(store.connectionSummary)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)

                        Text(store.commandStatusMessage)
                            .font(.caption2)
                            .foregroundStyle(statusColor)
                            .lineLimit(1)
                    }
                } else {
                    Text(compactLabel)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 6) {
                Button {
                    Task { await store.send(.volume(-2)) }
                } label: {
                    Image(systemName: "speaker.minus.fill")
                        .font(.subheadline.weight(.semibold))
                        .frame(width: 34, height: 34)
                }
                .buttonStyle(.borderless)
                .disabled(store.isCommandPending || !store.isConfigured)
                .accessibilityLabel("Abbassa volume di 2")

                Button {
                    Task { await store.send(.key("KEY_MUTE")) }
                } label: {
                    Image(systemName: "speaker.slash.fill")
                        .font(.subheadline.weight(.semibold))
                        .frame(width: 34, height: 34)
                }
                .buttonStyle(.borderless)
                .disabled(store.isCommandPending || !store.isConfigured)
                .accessibilityLabel("Muto")

                Button {
                    Task { await store.send(.volume(2)) }
                } label: {
                    Image(systemName: "speaker.plus.fill")
                        .font(.subheadline.weight(.semibold))
                        .frame(width: 34, height: 34)
                }
                .buttonStyle(.borderless)
                .disabled(store.isCommandPending || !store.isConfigured)
                .accessibilityLabel("Alza volume di 2")
            }
        }
        .padding(.horizontal, 14)
        .contentShape(Rectangle())
    }

    private var compactLabel: String {
        if store.isCommandPending { return "Invio…" }
        if !store.isConfigured { return "Configura" }
        return store.status?.activeLabel ?? store.context.source.shortTitle
    }

    private var statusColor: Color {
        switch store.commandStatusTone {
        case .neutral: .secondary
        case .success: .green
        case .warning: .orange
        case .error: .red
        }
    }
}
