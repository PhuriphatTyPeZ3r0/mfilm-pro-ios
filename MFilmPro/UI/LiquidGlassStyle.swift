import SwiftUI

/// iOS 26/27 Liquid Glass design tokens & reusable frosted specular surfaces.
/// Delivers refractive obsidian glass capsules, directional top-left specular rims,
/// concentric geometry, and tactile press morphing across iOS 16 through iOS 27.
enum MFilmTheme {
    static let amber = Color(red: 0.92, green: 0.67, blue: 0.22)
    static let amberGlow = Color(red: 0.96, green: 0.74, blue: 0.30)
    static let halationRed = Color(red: 0.95, green: 0.34, blue: 0.18)

    static let specularRimGradient = LinearGradient(
        colors: [
            Color.white.opacity(0.46),
            Color.white.opacity(0.14),
            Color.white.opacity(0.06),
            Color.white.opacity(0.24),
        ],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    static let amberRimGradient = LinearGradient(
        colors: [
            Color.white.opacity(0.65),
            Color(red: 0.98, green: 0.80, blue: 0.38).opacity(0.45),
            Color(red: 0.80, green: 0.50, blue: 0.10).opacity(0.45),
        ],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    static let glassSheen = LinearGradient(
        colors: [
            Color.white.opacity(0.13),
            Color.white.opacity(0.02),
            Color.clear,
        ],
        startPoint: .top,
        endPoint: .bottom
    )
}

struct LiquidGlassCapsuleModifier: ViewModifier {
    var tintedAmber: Bool = false
    var shadowRadius: CGFloat = 10

    func body(content: Content) -> some View {
        content
            .background {
                ZStack {
                    if tintedAmber {
                        Capsule(style: .continuous)
                            .fill(MFilmTheme.amber.opacity(0.92))
                    } else {
                        Capsule(style: .continuous)
                            .fill(.ultraThinMaterial)
                        Capsule(style: .continuous)
                            .fill(Color.black.opacity(0.28))
                    }
                    Capsule(style: .continuous)
                        .fill(MFilmTheme.glassSheen)
                }
            }
            .overlay {
                Capsule(style: .continuous)
                    .strokeBorder(
                        tintedAmber ? MFilmTheme.amberRimGradient : MFilmTheme.specularRimGradient,
                        lineWidth: 0.8
                    )
            }
            .shadow(color: Color.black.opacity(0.36), radius: shadowRadius, x: 0, y: 4)
    }
}

struct LiquidGlassRoundedModifier: ViewModifier {
    var cornerRadius: CGFloat = 20
    var shadowRadius: CGFloat = 12

    func body(content: Content) -> some View {
        content
            .background {
                ZStack {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(.ultraThinMaterial)
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(Color.black.opacity(0.34))
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(MFilmTheme.glassSheen)
                }
            }
            .overlay {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(MFilmTheme.specularRimGradient, lineWidth: 0.8)
            }
            .shadow(color: Color.black.opacity(0.42), radius: shadowRadius, x: 0, y: 6)
    }
}

struct LiquidGlassPressStyle: ButtonStyle {
    var scale: CGFloat = 0.94

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? scale : 1.0)
            .brightness(configuration.isPressed ? 0.06 : 0.0)
            .animation(.spring(response: 0.24, dampingFraction: 0.72), value: configuration.isPressed)
    }
}

extension View {
    func liquidGlassCapsule(tintedAmber: Bool = false, shadowRadius: CGFloat = 8) -> some View {
        modifier(LiquidGlassCapsuleModifier(tintedAmber: tintedAmber, shadowRadius: shadowRadius))
    }

    func liquidGlassPanel(cornerRadius: CGFloat = 20, shadowRadius: CGFloat = 12) -> some View {
        modifier(LiquidGlassRoundedModifier(cornerRadius: cornerRadius, shadowRadius: shadowRadius))
    }

    @ViewBuilder
    func liquidGlassSheetChrome() -> some View {
        if #available(iOS 16.4, *) {
            self
                .presentationCornerRadius(28)
                .presentationBackground(.ultraThinMaterial)
        } else {
            self
        }
    }
}
