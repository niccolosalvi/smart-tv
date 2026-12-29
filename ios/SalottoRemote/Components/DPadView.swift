import SwiftUI

/// Pad direzionale tattile (Su, Giù, Sinistra, Destra, OK) e scorciatoie Indietro/Home/Esci
/// realizzati nello strato controlli Liquid Glass (`GlassEffectContainer`).
struct DPadView: View {
    @Environment(RemoteStore.self) private var store

    private let buttonSize: CGFloat = 68

    var body: some View {
        VStack(spacing: 16) {
            GlassEffectContainer(spacing: 12) {
                VStack(spacing: 10) {
                    directionButton(key: "KEY_UP", symbol: "chevron.up", label: "Su")

                    HStack(spacing: 10) {
                        directionButton(key: "KEY_LEFT", symbol: "chevron.left", label: "Sinistra")

                        Button {
                            Task { await store.send(.key("KEY_ENTER")) }
                        } label: {
                            Text("OK")
                                .font(.headline.weight(.bold))
                                .foregroundStyle(.white)
                                .frame(width: buttonSize, height: buttonSize)
                                .contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .glassEffect(.regular.tint(.accentColor).interactive(), in: Circle())
                        .disabled(store.isCommandPending)
                        .accessibilityLabel("OK")
                        .accessibilityHint("Conferma la selezione sulla TV")

                        directionButton(key: "KEY_RIGHT", symbol: "chevron.right", label: "Destra")
                    }

                    directionButton(key: "KEY_DOWN", symbol: "chevron.down", label: "Giù")
                }
                .padding(14)
                .background(
                    RoundedRectangle(cornerRadius: 32, style: .continuous)
                        .fill(Color(.secondarySystemGroupedBackground))
                )
            }

            GlassEffectContainer(spacing: 10) {
                HStack(spacing: 10) {
                    shortcutButton(key: "KEY_RETURN", symbol: "arrow.uturn.backward", title: "Indietro")
                    shortcutButton(key: "KEY_HOME", symbol: "house.fill", title: "Home")
                    shortcutButton(key: "KEY_EXIT", symbol: "rectangle.portrait.and.arrow.right", title: "Esci")
                }
            }
        }
        .opacity(store.isCommandPending ? 0.6 : 1)
    }

    private func directionButton(key: String, symbol: String, label: String) -> some View {
        Button {
            Task { await store.send(.key(key)) }
        } label: {
            Image(systemName: symbol)
                .font(.title3.weight(.semibold))
                .foregroundStyle(.primary)
                .frame(width: buttonSize, height: buttonSize)
                .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .disabled(store.isCommandPending)
        .accessibilityLabel(label)
    }

    private func shortcutButton(key: String, symbol: String, title: String) -> some View {
        Button {
            Task { await store.send(.key(key)) }
        } label: {
            Label(title, systemImage: symbol)
                .font(.subheadline.weight(.medium))
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .frame(maxWidth: .infinity, minHeight: 44)
                .padding(.horizontal, 8)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: Capsule())
        .disabled(store.isCommandPending)
        .accessibilityLabel(title)
    }
}
