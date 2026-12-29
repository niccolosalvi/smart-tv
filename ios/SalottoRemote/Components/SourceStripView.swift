import SwiftUI

/// Griglia 3×2 delle sorgenti/app TV con pulsanti interattivi Liquid Glass
/// raggruppati in un `GlassEffectContainer` secondo le HIG di iOS 26.
struct SourceStripView: View {
    @Environment(RemoteStore.self) private var store
    @Namespace private var sourceNamespace

    private let columns = [
        GridItem(.flexible(), spacing: 8),
        GridItem(.flexible(), spacing: 8),
        GridItem(.flexible(), spacing: 8)
    ]

    var body: some View {
        GlassEffectContainer(spacing: 10) {
            LazyVGrid(columns: columns, spacing: 8) {
                ForEach(TVSource.primarySources) { source in
                    let isSelected = store.context.source == source
                    Button {
                        Task { await store.sendSourceAction(source) }
                    } label: {
                        HStack(spacing: 6) {
                            BrandBadge(source: source, size: 17)
                            Text(source.shortTitle)
                                .font(.subheadline.weight(isSelected ? .semibold : .medium))
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                        }
                        .frame(maxWidth: .infinity, minHeight: 46)
                        .padding(.horizontal, 8)
                        .foregroundStyle(isSelected ? .white : .primary)
                        .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .glassEffect(
                        isSelected
                            ? .regular.tint(.accentColor).interactive()
                            : .regular.interactive(),
                        in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                    )
                    .glassEffectID(source.rawValue, in: sourceNamespace)
                    .disabled(store.isCommandPending)
                    .opacity(store.isCommandPending ? 0.55 : 1)
                    .accessibilityLabel(source.accessibilityActionLabel)
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
        }
    }
}
