import AppKit
import SwiftUI
import SoulLabKit

/// Popup xem ảnh có slider (mục #43): ảnh lớn vừa khung, ‹ › và ← → để chuyển, dải ảnh nhỏ bên dưới, Esc để đóng,
/// «Mở ngoài» cho ai cần ảnh cỡ thật. Present with `.sheet(item:)` on an `ImageCarousel`.
struct ImageSliderSheet: View {
    @State var carousel: ImageCarousel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @State private var cache = ImageCache()

    /// Most of the screen, so a phone frame and a desktop frame both read without opening Preview.
    private static var size: CGSize {
        let screen = NSScreen.main?.visibleFrame.size ?? CGSize(width: 1440, height: 900)
        return CGSize(width: max(760, min(1500, screen.width * 0.85)), height: max(560, min(1100, screen.height * 0.88)))
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            stage
            if let problems = carousel.current?.problems, !problems.isEmpty { problemList(problems) }
            if carousel.items.count > 1 {
                Divider()
                strip
            }
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .tweakablePopup("image-slider", "Cả popup xem ảnh")
    }

    // MARK: Header

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            if let item = carousel.current {
                Text(item.title).font(.system(size: 15, weight: .semibold)).foregroundColor(LiquidPalette.textPrimary(scheme)).lineLimit(1)
                if !item.subtitle.isEmpty {
                    Text(item.subtitle).font(.system(size: 12)).foregroundColor(LiquidPalette.textMuted(scheme)).lineLimit(1).truncationMode(.middle)
                }
            }
            Spacer()
            if !carousel.position.isEmpty {
                Text(carousel.position).font(.system(size: 12.5, weight: .semibold)).monospacedDigit()
                    .foregroundColor(LiquidPalette.textSecondary(scheme))
            }
            Button("Mở ngoài") {
                if let path = carousel.current?.existingPath { NSWorkspace.shared.open(URL(fileURLWithPath: path)) }
            }
            .buttonStyle(LiquidGlassButtonStyle())
            .disabled(carousel.current?.existingPath == nil)
            .help("Mở ảnh cỡ thật bằng app xem ảnh của máy")
            Button("Đóng") { dismiss() }
                .buttonStyle(LiquidGlassButtonStyle(prominent: true))
                .keyboardShortcut(.cancelAction)
        }
        .padding(.horizontal, 18).padding(.vertical, 12)
    }

    // MARK: Big picture

    private var stage: some View {
        ZStack {
            Color.secondary.opacity(0.06)
            if let path = carousel.current?.existingPath, let image = cache.image(path) {
                Image(nsImage: image).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .shadow(color: .black.opacity(0.18), radius: 6, y: 2)
                    .padding(.horizontal, 64).padding(.vertical, 16)
                    .id(path)
            } else {
                Text(carousel.items.isEmpty ? "Không có ảnh nào." : "Không có ảnh")
                    .font(.system(size: 13)).foregroundColor(LiquidPalette.textMuted(scheme))
            }
            HStack {
                arrow("chevron.left", enabled: carousel.canGoPrevious, key: .leftArrow, help: "Ảnh trước (←)") { carousel.previous() }
                Spacer()
                arrow("chevron.right", enabled: carousel.canGoNext, key: .rightArrow, help: "Ảnh sau (→)") { carousel.next() }
            }
            .padding(.horizontal, 12)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// Visible button that also carries the arrow-key shortcut (macOS 13 has no `.onKeyPress`).
    private func arrow(_ symbol: String, enabled: Bool, key: KeyEquivalent, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 18, weight: .semibold))
                .frame(width: 40, height: 40)
                .background(Circle().fill(.regularMaterial))
        }
        .buttonStyle(.plain)
        .keyboardShortcut(key, modifiers: [])
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.25)
        .help(help)
    }

    private func problemList(_ problems: [String]) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 3) {
                ForEach(Array(problems.enumerated()), id: \.offset) { _, p in
                    Text(p).font(.system(size: 11.5)).foregroundColor(LiquidPalette.accentAmber).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(.horizontal, 18).padding(.vertical, 8)
        }
        .frame(maxHeight: 84)
    }

    // MARK: Thumbnails

    private var strip: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: true) {
                HStack(spacing: 10) {
                    ForEach(Array(carousel.items.enumerated()), id: \.element.id) { i, item in
                        thumbnail(item, selected: i == carousel.index)
                            .id(item.id)
                            .onTapGesture { carousel.select(i) }
                            .pointerCursor()
                            .help(item.subtitle.isEmpty ? item.title : "\(item.title) · \(item.subtitle)")
                    }
                }
                .padding(.horizontal, 18).padding(.vertical, 10)
            }
            .onAppear { if let id = carousel.current?.id { proxy.scrollTo(id, anchor: .center) } }
            .onChange(of: carousel.index) { _ in
                if let id = carousel.current?.id { withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(id, anchor: .center) } }
            }
        }
        .frame(height: 112)
    }

    private func thumbnail(_ item: ImageCarousel.Item, selected: Bool) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Group {
                if let path = item.existingPath, let image = cache.image(path) {
                    Image(nsImage: image).resizable().scaledToFill()
                        .frame(width: 96, height: 68, alignment: .top).clipped()
                } else {
                    Text("Không có ảnh").font(.system(size: 9.5)).foregroundColor(LiquidPalette.textMuted(scheme))
                        .frame(width: 96, height: 68)
                }
            }
            .background(Color.secondary.opacity(0.08))
            .clipShape(RoundedRectangle(cornerRadius: 5))
            .overlay(RoundedRectangle(cornerRadius: 5)
                .stroke(selected ? LiquidPalette.accentBlue : (item.problems.isEmpty ? Color.secondary.opacity(0.25) : LiquidPalette.accentAmber),
                        lineWidth: selected ? 2.5 : 1))
            Text(item.title).font(.system(size: 10.5, weight: selected ? .semibold : .regular)).lineLimit(1)
                .foregroundColor(selected ? LiquidPalette.textPrimary(scheme) : LiquidPalette.textSecondary(scheme))
        }
        .frame(width: 96)
    }
}

/// Decoded pictures for one open popup, so stepping back and forth does not read each PNG again.
final class ImageCache {
    private let cache = NSCache<NSString, NSImage>()

    func image(_ path: String) -> NSImage? {
        if let hit = cache.object(forKey: path as NSString) { return hit }
        guard let image = NSImage(contentsOfFile: path) else { return nil }
        cache.setObject(image, forKey: path as NSString)
        return image
    }
}
