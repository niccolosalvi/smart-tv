import SwiftUI

/// Scheda canale preferito (livello contenuto standard) con programma in onda, barra avanzamento,
/// programma successivo e stella per gestire i preferiti.
struct FavoriteChannelCard: View {
    let number: String
    let epg: EPGFavoriteChannel?
    let isPending: Bool
    let onTune: () -> Void
    let onTogglePin: () -> Void

    private var channelName: String {
        epg?.name ?? ChannelCatalog.name(for: number)
    }

    var body: some View {
        let now = Date().timeIntervalSince1970

        ZStack(alignment: .topTrailing) {
            Button(action: onTune) {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        Text(number)
                            .font(.caption.weight(.bold).monospacedDigit())
                            .foregroundStyle(.white)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 6, style: .continuous))

                        Text(channelName)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)

                        Spacer(minLength: 24)
                    }

                    if let current = epg?.current {
                        Text(current.title)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.primary)
                            .lineLimit(1)

                        Text("\(ItalyDateFormatting.timeString(from: current.start)) – \(ItalyDateFormatting.timeString(from: current.end))")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)

                        ProgressView(value: current.progress(at: now))
                            .tint(.green)
                            .scaleEffect(x: 1, y: 0.7, anchor: .center)
                    } else if let next = epg?.next {
                        Text("Programma non disponibile")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        Text("Dalle \(ItalyDateFormatting.timeString(from: next.start))")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    } else {
                        Text("Accesso diretto al canale")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        Text("Canale \(number)")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.tertiary)
                    }

                    if let next = epg?.next {
                        Text("Poi \(ItalyDateFormatting.timeString(from: next.start)) · \(next.title)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                .padding(11)
                .frame(maxWidth: .infinity, minHeight: 96, alignment: .topLeading)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(Color(.tertiarySystemGroupedBackground))
                )
                .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(isPending)
            .opacity(isPending ? 0.55 : 1)
            .accessibilityLabel(accessibilityDescription)

            Button(action: onTogglePin) {
                Image(systemName: "star.fill")
                    .font(.caption)
                    .foregroundStyle(.yellow)
                    .frame(width: 30, height: 30)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(4)
            .accessibilityLabel("Rimuovi \(channelName) dai preferiti")
        }
    }

    private var accessibilityDescription: String {
        var parts = ["Canale \(number)", channelName]
        if let cur = epg?.current {
            parts.append("In onda: \(cur.title)")
        }
        if let nxt = epg?.next {
            parts.append("Poi \(ItalyDateFormatting.timeString(from: nxt.start)): \(nxt.title)")
        }
        return parts.joined(separator: ", ")
    }
}
