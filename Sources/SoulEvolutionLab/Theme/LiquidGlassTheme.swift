import AppKit
import SwiftUI

// MARK: - Pointer Cursor Modifier (macOS)

/// Hand cursor over something clickable. macOS 15+ lets the system own the pointer (it can never be left stuck on «hand»);
/// older systems get push/pop, popped again when the view goes away while hovered (a closed sheet, a reordered list).
struct PointerCursorModifier: ViewModifier {
    @State private var pushed = false

    func body(content: Content) -> some View {
        if #available(macOS 15.0, *) {
            content.pointerStyle(.link)
        } else {
            content
                .onHover { inside in
                    if inside, !pushed { NSCursor.pointingHand.push(); pushed = true }
                    else if !inside, pushed { NSCursor.pop(); pushed = false }
                }
                .onDisappear { if pushed { NSCursor.pop(); pushed = false } }
        }
    }
}

extension View {
    func pointerCursor() -> some View {
        modifier(PointerCursorModifier())
    }
}

// MARK: - iOS 26 Liquid Glass Adaptive Theme (Dark + Light)

enum LiquidPalette {
    static let darkCanvas = Color(red: 0.031, green: 0.047, blue: 0.122)      // #080C1F
    static let lightCanvas = Color(red: 0.93, green: 0.95, blue: 0.99)        // #EDF2FC

    static let violetGlow = Color(red: 0.36, green: 0.20, blue: 0.78)
    static let tealGlow = Color(red: 0.10, green: 0.38, blue: 0.48)

    static let darkPanelFill = Color(red: 0.095, green: 0.118, blue: 0.245)
    static let darkCardFill = Color(red: 0.125, green: 0.152, blue: 0.305)

    static let accentBlue = Color(red: 0.38, green: 0.58, blue: 1.00)
    static let accentCoral = Color(red: 0.95, green: 0.42, blue: 0.42)
    static let accentEmerald = Color(red: 0.18, green: 0.78, blue: 0.54)
    static let accentAmber = Color(red: 0.95, green: 0.68, blue: 0.22)

    static func textPrimary(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.95) : Color(red: 0.08, green: 0.11, blue: 0.22)
    }

    static func textSecondary(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(red: 0.68, green: 0.74, blue: 0.88) : Color(red: 0.26, green: 0.31, blue: 0.46)
    }

    static func textMuted(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(red: 0.50, green: 0.56, blue: 0.72) : Color(red: 0.44, green: 0.49, blue: 0.62)
    }
}

struct LiquidCanvasBackground: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ZStack {
            (scheme == .dark ? LiquidPalette.darkCanvas : LiquidPalette.lightCanvas)

            RadialGradient(
                colors: [LiquidPalette.violetGlow.opacity(scheme == .dark ? 0.42 : 0.14), Color.clear],
                center: UnitPoint(x: 0.90, y: 0.08),
                startRadius: 20,
                endRadius: 560
            )

            RadialGradient(
                colors: [LiquidPalette.tealGlow.opacity(scheme == .dark ? 0.38 : 0.14), Color.clear],
                center: UnitPoint(x: 0.08, y: 0.90),
                startRadius: 20,
                endRadius: 480
            )

            RadialGradient(
                colors: [LiquidPalette.accentBlue.opacity(scheme == .dark ? 0.08 : 0.10), Color.clear],
                center: UnitPoint(x: 0.52, y: 0.15),
                startRadius: 10,
                endRadius: 440
            )
        }
        .ignoresSafeArea()
    }
}

struct LiquidGlassPanelModifier: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    var cornerRadius: CGFloat = 22
    var opacity: Double = 0.52

    func body(content: Content) -> some View {
        content
            .background(
                ZStack {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(.ultraThinMaterial)
                        .opacity(scheme == .dark ? 0.55 : 0.85)
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(
                            scheme == .dark
                                ? LinearGradient(
                                    colors: [LiquidPalette.darkPanelFill.opacity(opacity + 0.12), LiquidPalette.darkPanelFill.opacity(opacity)],
                                    startPoint: .topLeading, endPoint: .bottomTrailing
                                )
                                : LinearGradient(
                                    colors: [Color.white.opacity(0.72), Color.white.opacity(0.55)],
                                    startPoint: .topLeading, endPoint: .bottomTrailing
                                )
                        )
                }
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .stroke(
                        LinearGradient(
                            colors: scheme == .dark
                                ? [Color.white.opacity(0.22), Color.white.opacity(0.07), Color.white.opacity(0.12)]
                                : [Color.white.opacity(0.95), Color.black.opacity(0.08), Color.white.opacity(0.70)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 1
                    )
            )
            .shadow(color: Color.black.opacity(scheme == .dark ? 0.38 : 0.10), radius: 22, x: 0, y: 10)
    }
}

struct LiquidGlassCardModifier: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    var cornerRadius: CGFloat = 14
    var highlighted: Bool = false

    func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(
                        scheme == .dark
                            ? LinearGradient(
                                colors: [
                                    LiquidPalette.darkCardFill.opacity(highlighted ? 0.65 : 0.36),
                                    LiquidPalette.darkPanelFill.opacity(highlighted ? 0.55 : 0.28),
                                ],
                                startPoint: .topLeading, endPoint: .bottomTrailing
                            )
                            : LinearGradient(
                                colors: [
                                    Color.white.opacity(highlighted ? 0.92 : 0.65),
                                    Color.white.opacity(highlighted ? 0.78 : 0.48),
                                ],
                                startPoint: .topLeading, endPoint: .bottomTrailing
                            )
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .stroke(
                        highlighted
                            ? LiquidPalette.accentBlue.opacity(0.55)
                            : (scheme == .dark ? Color.white.opacity(0.14) : Color.black.opacity(0.08)),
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
    @Environment(\.colorScheme) private var scheme
    let text: String
    var dotColor: Color? = nil
    var tint: Color? = nil
    var filled: Bool = false

    var body: some View {
        let resolvedTint = tint ?? LiquidPalette.textPrimary(scheme)
        HStack(spacing: 6) {
            if let dotColor {
                Circle().fill(dotColor).frame(width: 6, height: 6)
            }
            Text(text)
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(filled ? .white : resolvedTint.opacity(0.92))
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 5)
        .background(
            Capsule()
                .fill(
                    filled
                        ? (tint ?? LiquidPalette.accentBlue).opacity(scheme == .dark ? 0.34 : 0.85)
                        : (scheme == .dark ? Color.white.opacity(0.06) : Color.black.opacity(0.05))
                )
        )
        .overlay(
            Capsule()
                .stroke(
                    filled
                        ? (tint ?? LiquidPalette.accentBlue).opacity(0.55)
                        : (scheme == .dark ? Color.white.opacity(0.15) : Color.black.opacity(0.10)),
                    lineWidth: 1
                )
        )
    }
}

struct LiquidGlassButtonStyle: ButtonStyle {
    @Environment(\.colorScheme) private var scheme
    var prominent: Bool = false
    var tint: Color = LiquidPalette.accentBlue

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12.5, weight: .medium))
            .foregroundColor(prominent ? .white : LiquidPalette.textPrimary(scheme))
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(
                Capsule()
                    .fill(
                        prominent
                            ? tint.opacity(configuration.isPressed ? 0.65 : (scheme == .dark ? 0.42 : 0.88))
                            : (scheme == .dark ? Color.white.opacity(configuration.isPressed ? 0.18 : 0.08) : Color.black.opacity(configuration.isPressed ? 0.12 : 0.05))
                    )
            )
            .overlay(
                Capsule()
                    .stroke(
                        prominent ? tint.opacity(0.65) : (scheme == .dark ? Color.white.opacity(0.16) : Color.black.opacity(0.12)),
                        lineWidth: 1
                    )
            )
            .scaleEffect(configuration.isPressed ? 0.98 : 1.0)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
            .pointerCursor()
    }
}

struct LiquidSearchField: View {
    @Environment(\.colorScheme) private var scheme
    let placeholder: String
    @Binding var text: String

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12))
                .foregroundColor(LiquidPalette.textMuted(scheme))
            TextField(placeholder, text: $text)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .foregroundColor(LiquidPalette.textPrimary(scheme))
            if !text.isEmpty {
                Button { text = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundColor(LiquidPalette.textMuted(scheme))
                }
                .buttonStyle(.plain)
                .pointerCursor()
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(scheme == .dark ? Color.white.opacity(0.05) : Color.black.opacity(0.04))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .stroke(scheme == .dark ? Color.white.opacity(0.14) : Color.black.opacity(0.10), lineWidth: 1)
        )
    }
}

struct LiquidKPICard: View {
    @Environment(\.colorScheme) private var scheme
    let label: String
    let value: String
    let subtitle: String
    var valueColor: Color? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label.uppercased())
                .font(.system(size: 10.5, weight: .semibold))
                .tracking(0.8)
                .foregroundColor(LiquidPalette.textSecondary(scheme))
            Text(value)
                .font(.system(size: 26, weight: .bold, design: .rounded))
                .foregroundColor(valueColor ?? LiquidPalette.textPrimary(scheme))
            Text(subtitle)
                .font(.system(size: 11.5))
                .foregroundColor(LiquidPalette.textMuted(scheme))
                .lineLimit(2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .liquidGlassCard(cornerRadius: 15)
    }
}

/// Renders inline Markdown (`**bold**`, `` `code` ``, `*italic*`) cleanly without showing raw markdown symbols.
struct MarkdownText: View {
    let raw: String

    init(_ raw: String) {
        self.raw = raw
    }

    var body: some View {
        if let attr = try? AttributedString(
            markdown: raw,
            options: AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        ) {
            Text(attr)
        } else {
            Text(raw)
        }
    }
}

