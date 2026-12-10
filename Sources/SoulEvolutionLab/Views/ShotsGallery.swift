import AppKit
import SwiftUI
import SoulLabKit

/// Screens the lab captured itself after the verify commands (`LabShot`): phone frames first, each with what the page showed
/// (console errors, failed requests, horizontal overflow). A click opens the picture in the slider popup (#43), at that shot.
struct ShotsGallery: View {
    let dir: URL
    var projectId: String? = nil
    var itemId: Int64? = nil
    @Environment(\.colorScheme) private var scheme
    @Environment(\.openWindow) private var openWindow
    @State private var viewing: ImageCarousel?

    /// `artifacts/item-34-r2.patch` → `artifacts/item-34-r2-shots`.
    static func dir(forPatch patchPath: String) -> URL? {
        guard patchPath.hasSuffix(".patch") else { return nil }
        return URL(fileURLWithPath: String(patchPath.dropLast(".patch".count)) + "-shots", isDirectory: true)
    }

    var body: some View {
        if let manifest = LabShot.Manifest.load(dir), !manifest.shots.isEmpty {
            let shots = manifest.orderedShots
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Text("ẢNH LAB CHỤP").font(.system(size: 10.5, weight: .semibold)).tracking(0.8).foregroundColor(LiquidPalette.textMuted(scheme))
                    Text(manifest.line).font(.system(size: 11.5))
                        .foregroundColor(manifest.problemCount + manifest.failedCount == 0 ? LiquidPalette.textSecondary(scheme) : LiquidPalette.accentAmber)
                    Spacer()
                    if itemId != nil {
                        Button("Mở trong trình duyệt") {
                            ProjectBrowserModel.shared.open(projectId: projectId, itemId: itemId)
                            openWindow(id: ProjectBrowserModel.windowId)
                        }
                        .buttonStyle(.borderless).font(.system(size: 11.5))
                    }
                    Button("Mở thư mục") { NSWorkspace.shared.open(dir) }.buttonStyle(.borderless).font(.system(size: 11.5))
                }
                ScrollView(.horizontal, showsIndicators: true) {
                    HStack(alignment: .top, spacing: 12) {
                        ForEach(shots, id: \.key) { tile($0, in: shots) }
                    }
                    .padding(.bottom, 6)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .liquidGlassCard(cornerRadius: 14)
            .sheet(item: $viewing) { ImageSliderSheet(carousel: $0).preferredColorScheme(scheme) }
        }
    }

    private func tile(_ shot: LabShot.Shot, in shots: [LabShot.Shot]) -> some View {
        let phone = shot.viewport == "mobile"
        let size = phone ? CGSize(width: 150, height: 300) : CGSize(width: 300, height: 190)
        return VStack(alignment: .leading, spacing: 4) {
            Group {
                if let file = shot.file, let image = NSImage(contentsOfFile: file) {
                    Image(nsImage: image).resizable().scaledToFill()
                        .frame(width: size.width, height: size.height, alignment: .top).clipped()
                } else {
                    Text("Không có ảnh").font(.system(size: 11)).foregroundColor(LiquidPalette.textMuted(scheme))
                        .frame(width: size.width, height: size.height)
                }
            }
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(shot.ok && shot.problems.isEmpty ? Color.secondary.opacity(0.25) : LiquidPalette.accentAmber, lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .onTapGesture { viewing = ImageCarousel(items: shots.map(\.carouselItem), startingAtId: shot.key) }
            .pointerCursor()
            .help("\(shot.route) · bấm để xem lớn")
            Text("\(shot.name) · \(shot.viewportLabel)")
                .font(.system(size: 11.5, weight: .medium)).lineLimit(1)
            ForEach(Array(shot.problems.prefix(3).enumerated()), id: \.offset) { _, p in
                Text(p).font(.system(size: 10.5)).foregroundColor(LiquidPalette.accentAmber).lineLimit(2)
            }
            if shot.problems.count > 3 {
                Text("+\(shot.problems.count - 3) vấn đề nữa").font(.system(size: 10.5)).foregroundColor(LiquidPalette.textMuted(scheme))
            }
        }
        .frame(width: size.width, alignment: .leading)
    }
}
