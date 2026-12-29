import SwiftUI

/// Icone vettoriali nitide per le sorgenti e app supportate dalla TV.
struct BrandBadge: View {
    let source: TVSource
    var size: CGFloat = 20

    var body: some View {
        switch source {
        case .youtube:
            ZStack {
                RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
                    .fill(Color(red: 1.0, green: 0.0, blue: 0.20))
                Image(systemName: "play.fill")
                    .font(.system(size: size * 0.45, weight: .bold))
                    .foregroundStyle(.white)
                    .offset(x: size * 0.03)
            }
            .frame(width: size * 1.15, height: size * 0.84)

        case .netflix:
            ZStack {
                RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
                    .fill(Color(red: 0.898, green: 0.035, blue: 0.078))
                Text("N")
                    .font(.system(size: size * 0.68, weight: .black, design: .rounded))
                    .foregroundStyle(.white)
            }
            .frame(width: size, height: size)

        case .primevideo:
            ZStack {
                RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
                    .fill(Color(red: 0.0, green: 0.659, blue: 0.882))
                Image(systemName: "play.tv.fill")
                    .font(.system(size: size * 0.52, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .frame(width: size, height: size)

        case .tv:
            Image(systemName: "tv")
                .font(.system(size: size * 0.82, weight: .semibold))

        case .pc:
            Image(systemName: "display")
                .font(.system(size: size * 0.82, weight: .semibold))

        case .screen:
            Image(systemName: "airplayvideo")
                .font(.system(size: size * 0.82, weight: .semibold))

        case .unknown:
            Image(systemName: "slider.horizontal.3")
                .font(.system(size: size * 0.82, weight: .semibold))
        }
    }
}

/// Indicatore semantico di stato alimentazione TV / connessione server.
struct TVStatusDot: View {
    let indicator: TVPowerIndicator

    var body: some View {
        Circle()
            .fill(dotColor)
            .frame(width: 8, height: 8)
            .overlay {
                if indicator == .on {
                    Circle()
                        .stroke(dotColor.opacity(0.35), lineWidth: 3)
                }
            }
            .accessibilityHidden(true)
    }

    private var dotColor: Color {
        switch indicator {
        case .on: .green
        case .standby: .secondary
        case .unreachable: .orange
        case .unknown: .secondary.opacity(0.6)
        }
    }
}

extension View {
    /// Applica `.glassProminent` allo stato selezionato e `.glass` a quello non selezionato,
    /// mantenendo il linguaggio Liquid Glass nativo su pillole e filtri.
    @ViewBuilder
    func selectableGlassButton(isSelected: Bool, tint: Color = .accentColor) -> some View {
        if isSelected {
            self
                .buttonStyle(.glassProminent)
                .tint(tint)
        } else {
            self
                .buttonStyle(.glass)
        }
    }
}

