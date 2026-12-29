import SwiftUI

/// Banner compatto informativo per l'esito dettagliato dell'ultimo comando e dello stato di contesto.
/// Usa superfici standard del livello contenuto (non Liquid Glass) come indicato dalle HIG.
struct CommandStatusBanner: View {
    let message: String
    let tone: StatusTone
    let isPending: Bool

    var body: some View {
        HStack(spacing: 10) {
            if isPending {
                ProgressView()
                    .controlSize(.small)
            } else {
                Image(systemName: iconName)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(accentColor)
            }

            Text(message)
                .font(.footnote)
                .foregroundStyle(.primary)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(borderColor, lineWidth: 1)
                )
        )
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Stato comando: \(message)")
    }

    private var iconName: String {
        switch tone {
        case .neutral: "info.circle.fill"
        case .success: "checkmark.circle.fill"
        case .warning: "exclamationmark.triangle.fill"
        case .error: "xmark.octagon.fill"
        }
    }

    private var accentColor: Color {
        switch tone {
        case .neutral: .secondary
        case .success: .green
        case .warning: .orange
        case .error: .red
        }
    }

    private var borderColor: Color {
        switch tone {
        case .neutral: Color(.separator).opacity(0.35)
        case .success: Color.green.opacity(0.35)
        case .warning: Color.orange.opacity(0.45)
        case .error: Color.red.opacity(0.45)
        }
    }
}

/// Popup flottante temporaneo in stile Liquid Glass (iOS 26), ancorato in alto a sinistra.
/// Mostra in forma compatta l'esito dei comandi senza occupare spazio nel layout e scompare automaticamente.
struct CommandToastPill: View {
    let toast: CommandToast
    let onDismiss: () -> Void

    var body: some View {
        Button(action: onDismiss) {
            HStack(spacing: 8) {
                if toast.isPending {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    Image(systemName: iconName)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(accentColor)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(toast.title)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    if let detail = toast.detail, !detail.isEmpty {
                        Text(detail)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, toast.detail == nil ? 8 : 9)
            .glassEffect(.regular.interactive(), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .shadow(color: Color.black.opacity(0.12), radius: 10, x: 0, y: 4)
        }
        .buttonStyle(.plain)
        .frame(maxWidth: 270, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityText)
        .accessibilityHint("Tocca per chiudere")
    }

    private var accessibilityText: String {
        if let detail = toast.detail, !detail.isEmpty {
            return "\(toast.title). \(detail)"
        }
        return toast.title
    }

    private var iconName: String {
        switch toast.tone {
        case .neutral: "info.circle.fill"
        case .success: "checkmark.circle.fill"
        case .warning: "exclamationmark.triangle.fill"
        case .error: "xmark.octagon.fill"
        }
    }

    private var accentColor: Color {
        switch toast.tone {
        case .neutral: .secondary
        case .success: .green
        case .warning: .orange
        case .error: .red
        }
    }
}
