import SwiftUI

// MARK: - iOS 26 Liquid Glass Dark Theme (inspired by docs/UI.png)

enum LiquidPalette {
    static let canvasBase = Color(red: 0.031, green: 0.047, blue: 0.122)      // #080C1F
    static let violetGlow = Color(red: 0.36, green: 0.20, blue: 0.78)        // Top-right cosmic violet
    static let tealGlow = Color(red: 0.10, green: 0.38, blue: 0.48)          // Bottom-left deep teal
    static let panelFill = Color(red: 0.095, green: 0.118, blue: 0.245)      // Translucent midnight indigo
    static let cardFill = Color(red: 0.125, green: 0.152, blue: 0.305)       // Elevated glass card
    static let accentBlue = Color(red: 0.42, green: 0.62, blue: 1.00)        // Soft electric blue
    static let accentCoral = Color(red: 0.96, green: 0.45, blue: 0.45)       // Warm coral (overdue/alert)
    static let accentEmerald = Color(red: 0.30, green: 0.85, blue: 0.62)     // Mint emerald (healthy)
    static let accentAmber = Color(red: 0.98, green: 0.74, blue: 0.30)       // Warm amber (pending)
    static let textPrimary = Color.white.opacity(0.95)
    static let textSecondary = Color(red: 0.66, green: 0.72, blue: 0.86)
    static let textMuted = Color(red: 0.48, green: 0.54, blue: 0.70)
}

struct LiquidCanvasBackground: View {
    var body: some View {
        ZStack {
            LiquidPalette.canvasBase

            // Top-right violet ambient glow
            RadialGradient(
                colors: [LiquidPalette.violetGlow.opacity(0.42), Color.clear],
                center: UnitPoint(x: 0.90, y: 0.08),
                startRadius: 20,
                endRadius: 560
            )

            // Bottom-left teal ambient glow
            RadialGradient(
                colors: [LiquidPalette.tealGlow.opacity(0.38), Color.clear],
                center: UnitPoint(x: 0.08, y: 0.90),
                startRadius: 20,
                endRadius: 480
            )

            // Subtle center-top cool sheen
            RadialGradient(
                colors: [LiquidPalette.accentBlue.opacity(0.08), Color.clear],
                center: UnitPoint(x: 0.52, y: 0.15),
                startRadius: 10,
                endRadius: 440
            )
        }
        .ignoresSafeArea()
    }
}

struct LiquidGlassPanelModifier: ViewModifier {
    var cornerRadius: CGFloat = 22
    var opacity: Double = 0.52

    func body(content: Content) -> some View {
        content
            .background(
                ZStack {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(.ultraThinMaterial)
                        .opacity(0.55)
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [
                                    LiquidPalette.panelFill.opacity(opacity + 0.12),
                                    LiquidPalette.panelFill.opacity(opacity),
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                }
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .stroke(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(0.22),
                                Color.white.opacity(0.07),
                                Color.white.opacity(0.12),
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 1
                    )
            )
            .shadow(color: Color.black.opacity(0.38), radius: 22, x: 0, y: 12)
    }
}

struct LiquidGlassCardModifier: ViewModifier {
    var cornerRadius: CGFloat = 14
    var highlighted: Bool = false

    func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [
                                LiquidPalette.cardFill.opacity(highlighted ? 0.62 : 0.36),
                                LiquidPalette.panelFill.opacity(highlighted ? 0.52 : 0.28),
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .stroke(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(highlighted ? 0.28 : 0.15),
                                Color.white.opacity(highlighted ? 0.10 : 0.05),
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 1
                    )
            )
    }
}

extension View {
    func liquidGlassPanel(cornerRadius: CGFloat = 22, opacity: Double = 0.52) -> some View {
        modifier(LiquidGlassPanelModifier(cornerRadius: cornerRadius, opacity: opacity))
    }

    func liquidGlassCard(cornerRadius: CGFloat = 14, highlighted: Bool = false) -> some View {
        modifier(LiquidGlassCardModifier(cornerRadius: cornerRadius, highlighted: highlighted))
    }
}

struct LiquidPill: View {
    let text: String
    var dotColor: Color? = nil
    var tint: Color = .white
    var filled: Bool = false

    var body: some View {
        HStack(spacing: 6) {
            if let dotColor {
                Circle().fill(dotColor).frame(width: 6, height: 6)
            }
            Text(text)
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(filled ? .white : tint.opacity(0.92))
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 5)
        .background(
            Capsule()
                .fill(filled ? tint.opacity(0.28) : Color.white.opacity(0.06))
        )
        .overlay(
            Capsule()
                .stroke(tint.opacity(filled ? 0.45 : 0.16), lineWidth: 1)
        )
    }
}

struct LiquidGlassButtonStyle: ButtonStyle {
    var prominent: Bool = false
    var tint: Color = LiquidPalette.accentBlue

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12.5, weight: .medium))
            .foregroundColor(prominent ? .white : LiquidPalette.textPrimary)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(
                Capsule()
                    .fill(
                        prominent
                            ? tint.opacity(configuration.isPressed ? 0.55 : 0.38)
                            : Color.white.opacity(configuration.isPressed ? 0.16 : 0.08)
                    )
            )
            .overlay(
                Capsule()
                    .stroke(
                        prominent ? tint.opacity(0.65) : Color.white.opacity(0.16),
                        lineWidth: 1
                    )
            )
            .scaleEffect(configuration.isPressed ? 0.98 : 1.0)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

struct LiquidSearchField: View {
    let placeholder: String
    @Binding var text: String

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12))
                .foregroundColor(LiquidPalette.textMuted)
            TextField(placeholder, text: $text)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .foregroundColor(LiquidPalette.textPrimary)
            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundColor(LiquidPalette.textMuted)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(Color.white.opacity(0.05))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .stroke(Color.white.opacity(0.14), lineWidth: 1)
        )
    }
}

struct LiquidKPICard: View {
    let label: String
    let value: String
    let subtitle: String
    var valueColor: Color = LiquidPalette.textPrimary

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label.uppercased())
                .font(.system(size: 10.5, weight: .semibold))
                .tracking(0.8)
                .foregroundColor(LiquidPalette.textSecondary)
            Text(value)
                .font(.system(size: 26, weight: .bold, design: .rounded))
                .foregroundColor(valueColor)
            Text(subtitle)
                .font(.system(size: 11.5))
                .foregroundColor(LiquidPalette.textMuted)
                .lineLimit(2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .liquidGlassCard(cornerRadius: 15)
    }
}
