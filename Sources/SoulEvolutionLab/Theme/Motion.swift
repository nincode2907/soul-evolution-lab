import SwiftUI

/// Motion used across the app. Everything respects «Reduce Motion»: the animated parts then show their final state.

/// A light band that sweeps over a placeholder while data loads.
struct ShimmerModifier: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme
    @State private var phase: CGFloat = -1

    func body(content: Content) -> some View {
        content
            .overlay {
                if !reduceMotion {
                    GeometryReader { geo in
                        LinearGradient(colors: [.clear, Color.white.opacity(scheme == .dark ? 0.16 : 0.55), .clear], startPoint: .leading, endPoint: .trailing)
                            .frame(width: geo.size.width * 0.55)
                            .offset(x: phase * geo.size.width * 1.55)
                    }
                    .allowsHitTesting(false)
                    .mask(content)
                }
            }
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.linear(duration: 1.25).repeatForever(autoreverses: false)) { phase = 1 }
            }
    }
}

/// Fades and lifts a view in once, `index` places down the list, so a grid arrives as a wave instead of all at once.
struct AppearModifier: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var index: Int = 0
    @State private var shown = false

    func body(content: Content) -> some View {
        content
            .opacity(shown || reduceMotion ? 1 : 0)
            .offset(y: shown || reduceMotion ? 0 : 10)
            .onAppear {
                guard !shown else { return }
                withAnimation(.easeOut(duration: 0.32).delay(min(Double(index) * 0.035, 0.45))) { shown = true }
            }
    }
}

extension View {
    func shimmer() -> some View { modifier(ShimmerModifier()) }
    func appearAnimation(index: Int = 0) -> some View { modifier(AppearModifier(index: index)) }
}

/// A dot that breathes while something is running.
struct PulsingDot: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var color: Color
    var size: CGFloat = 7
    var active: Bool = true
    @State private var pulse = false

    var body: some View {
        ZStack {
            if active && !reduceMotion {
                Circle().fill(color.opacity(0.45)).frame(width: size, height: size)
                    .scaleEffect(pulse ? 2.3 : 1).opacity(pulse ? 0 : 0.8)
            }
            Circle().fill(color).frame(width: size, height: size).shadow(color: color.opacity(0.75), radius: 4)
        }
        .frame(width: size * 2.3, height: size * 2.3)
        .onAppear {
            guard active, !reduceMotion else { return }
            withAnimation(.easeOut(duration: 1.3).repeatForever(autoreverses: false)) { pulse = true }
        }
    }
}

/// Placeholder for a project card while the workspace is scanned.
struct SkeletonCard: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let fill = scheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.07)
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                RoundedRectangle(cornerRadius: 9, style: .continuous).fill(fill).frame(width: 36, height: 36)
                VStack(alignment: .leading, spacing: 6) {
                    RoundedRectangle(cornerRadius: 4).fill(fill).frame(width: 130, height: 12)
                    RoundedRectangle(cornerRadius: 4).fill(fill).frame(width: 90, height: 9)
                }
                Spacer()
                Capsule().fill(fill).frame(width: 70, height: 20)
            }
            RoundedRectangle(cornerRadius: 4).fill(fill).frame(height: 9)
            RoundedRectangle(cornerRadius: 4).fill(fill).frame(width: 190, height: 9)
            HStack(spacing: 8) {
                Capsule().fill(fill).frame(width: 74, height: 26)
                Capsule().fill(fill).frame(width: 92, height: 26)
            }
        }
        .padding(13)
        .frame(maxWidth: .infinity, alignment: .leading)
        .liquidGlassCard(cornerRadius: 14)
        .shimmer()
    }
}

/// Placeholder lines for a section of a page that is still loading.
struct SkeletonSection: View {
    @Environment(\.colorScheme) private var scheme
    var lines: Int = 4
    var height: CGFloat? = nil

    var body: some View {
        let fill = scheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.07)
        VStack(alignment: .leading, spacing: 11) {
            RoundedRectangle(cornerRadius: 4).fill(fill).frame(width: 180, height: 11)
            ForEach(0..<lines, id: \.self) { i in
                RoundedRectangle(cornerRadius: 4).fill(fill).frame(height: 10).padding(.trailing, CGFloat((i * 53) % 190))
            }
            if height != nil { Spacer(minLength: 0) }
        }
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: height, alignment: .topLeading)
        .liquidGlassCard(cornerRadius: 14)
        .shimmer()
    }
}
