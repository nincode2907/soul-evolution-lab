import AppKit
import SoulLabKit
import SwiftUI

/// Icon the project ships in its own repo (favicon, PWA icon…); falls back to its initials.
struct ProjectIconView: View {
    let project: Project
    var size: CGFloat = 26

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Group {
            if let image = ProjectIconCache.shared.image(for: project) {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
            } else {
                Text(ProjectIconLocator.initials(of: project.name))
                    .font(.system(size: size * 0.4, weight: .bold, design: .rounded))
                    .foregroundColor(.white)
                    .frame(width: size, height: size)
                    .background(
                        LinearGradient(colors: [LiquidPalette.accentBlue, LiquidPalette.accentBlue.opacity(0.6)],
                                       startPoint: .topLeading, endPoint: .bottomTrailing)
                    )
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.24, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
                .stroke(Color.white.opacity(scheme == .dark ? 0.12 : 0.5), lineWidth: 0.5)
        )
        .accessibilityHidden(true)
    }
}

/// Icons are read once per repo path; the sidebar redraws often.
@MainActor
final class ProjectIconCache {
    static let shared = ProjectIconCache()
    private var images: [String: NSImage?] = [:]

    func image(for project: Project) -> NSImage? {
        if let hit = images[project.repoPath] { return hit }
        let image = ProjectIconLocator.find(repoPath: project.repoPath).flatMap { NSImage(contentsOfFile: $0) }
        images[project.repoPath] = image
        return image
    }
}
