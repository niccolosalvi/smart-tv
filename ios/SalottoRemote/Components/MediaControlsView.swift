import SwiftUI

/// Controlli di riproduzione (Indietro veloce, Pausa, Riprendi, Avanti veloce) in Liquid Glass.
struct MediaControlsView: View {
    @Environment(RemoteStore.self) private var store

    var body: some View {
        GlassEffectContainer(spacing: 10) {
            HStack(spacing: 10) {
                mediaButton(key: "KEY_REWIND", symbol: "backward.fill", label: "Indietro veloce", prominent: false)
                mediaButton(key: "KEY_PAUSE", symbol: "pause.fill", label: "Pausa", prominent: true)
                mediaButton(key: "KEY_PLAY", symbol: "play.fill", label: "Riprendi", prominent: false)
                mediaButton(key: "KEY_FF", symbol: "forward.fill", label: "Avanti veloce", prominent: false)
            }
        }
        .opacity(store.isCommandPending ? 0.6 : 1)
    }

    private func mediaButton(key: String, symbol: String, label: String, prominent: Bool) -> some View {
        Button {
            Task { await store.send(.key(key)) }
        } label: {
            Image(systemName: symbol)
                .font(.body.weight(.semibold))
                .foregroundStyle(prominent ? .white : .primary)
                .frame(maxWidth: .infinity, minHeight: 48)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .glassEffect(
            prominent ? .regular.tint(.accentColor).interactive() : .regular.interactive(),
            in: Capsule()
        )
        .disabled(store.isCommandPending)
        .accessibilityLabel(label)
    }
}

/// Riga volume dedicata a passi di due (`−2`, `Muto`, `+2`) in Liquid Glass.
struct VolumeRowView: View {
    @Environment(RemoteStore.self) private var store

    var body: some View {
        GlassEffectContainer(spacing: 10) {
            HStack(spacing: 10) {
                Button {
                    Task { await store.send(.volume(-2)) }
                } label: {
                    Label("−2", systemImage: "speaker.wave.1.fill")
                        .font(.subheadline.weight(.semibold).monospacedDigit())
                        .frame(maxWidth: .infinity, minHeight: 46)
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .glassEffect(.regular.interactive(), in: Capsule())
                .disabled(store.isCommandPending)
                .accessibilityLabel("Abbassa volume di 2")

                Button {
                    Task { await store.send(.key("KEY_MUTE")) }
                } label: {
                    Image(systemName: "speaker.slash.fill")
                        .font(.body.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 46)
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .glassEffect(.regular.interactive(), in: Capsule())
                .disabled(store.isCommandPending)
                .accessibilityLabel("Muto")

                Button {
                    Task { await store.send(.volume(2)) }
                } label: {
                    Label("+2", systemImage: "speaker.wave.3.fill")
                        .font(.subheadline.weight(.semibold).monospacedDigit())
                        .frame(maxWidth: .infinity, minHeight: 46)
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .glassEffect(.regular.interactive(), in: Capsule())
                .disabled(store.isCommandPending)
                .accessibilityLabel("Alza volume di 2")
            }
        }
        .opacity(store.isCommandPending ? 0.6 : 1)
    }
}
