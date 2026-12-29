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
