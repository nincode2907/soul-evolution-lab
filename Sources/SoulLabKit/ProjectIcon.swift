import Foundation

/// Finds the icon a project already ships (favicon, PWA icon, app icon) so the lab shows it next to the project name.
public enum ProjectIconLocator {
    /// Checked in order; vector files first so the small sidebar icon stays sharp.
    public static let candidates: [String] = [
        "public/favicon.svg",
        "public/icon.svg",
        "public/logo.svg",
        "public/icons/icon-512.png",
        "public/icons/icon-192.png",
        "public/icons/apple-touch-icon.png",
        "public/apple-touch-icon.png",
        "public/favicon.png",
        "public/logo.png",
        "assets/icon.png",
        "icon.png",
        "logo.svg",
        "logo.png",
        "public/favicon.ico",
        "favicon.ico",
    ]

    /// Folders searched when no fixed candidate exists (monorepos, browser extensions, branding folders);
    /// `*` stands for one directory level.
    /// A brand folder's `icons/` comes before the folder itself: it holds the icon cut to size, the folder the source artwork.
    public static let searchDirs: [String] = [
        "assets/branding/icons", "assets/branding", "assets/brand/icons", "assets/brand", "assets", "branding",
        "apps/*/public", "apps/*/assets", "packages/*/public",
        "extension/icons", "extension/public", "web/public", "app/public",
    ]

    /// Absolute path of the first candidate that exists in the repo, or nil.
    public static func find(repoPath: String, fileManager: FileManager = .default) -> String? {
        guard !repoPath.isEmpty else { return nil }
        for rel in candidates {
            let path = (repoPath as NSString).appendingPathComponent(rel)
            var isDir: ObjCBool = false
            if fileManager.fileExists(atPath: path, isDirectory: &isDir), !isDir.boolValue {
                return path
            }
        }
        // Fallback: the best file named like an icon in the usual folders. SVG first, then the largest PNG.
        var best: (path: String, score: Int)?
        for dir in searchDirs.flatMap({ expand($0, repoPath: repoPath, fileManager: fileManager) }) {
            for name in ((try? fileManager.contentsOfDirectory(atPath: dir)) ?? []).sorted() {
                let lower = name.lowercased()
                guard lower.contains("icon") || lower.contains("logo") else { continue }
                let ext = (lower as NSString).pathExtension
                guard ext == "svg" || ext == "png" else { continue }
                let path = (dir as NSString).appendingPathComponent(name)
                let size = ((try? fileManager.attributesOfItem(atPath: path))?[.size] as? Int) ?? 0
                var score = ext == "svg" ? 2_000_000_000 : min(size, 1_000_000_000)
                if lower.contains("maskable") || lower.contains("monochrome") || lower.contains("background") || lower.contains("foreground") { score /= 4 }
                if best == nil || score > best!.score { best = (path, score) }
            }
            if best != nil { break }   // folders are in order of preference
        }
        return best?.path
    }

    private static func expand(_ pattern: String, repoPath: String, fileManager: FileManager) -> [String] {
        var paths = [repoPath]
        for part in pattern.split(separator: "/").map(String.init) {
            if part == "*" {
                paths = paths.flatMap { base in
                    ((try? fileManager.contentsOfDirectory(atPath: base)) ?? []).sorted()
                        .filter { !$0.hasPrefix(".") && $0 != "node_modules" }
                        .map { (base as NSString).appendingPathComponent($0) }
                }
            } else {
                paths = paths.map { ($0 as NSString).appendingPathComponent(part) }
            }
        }
        return paths.filter { var d: ObjCBool = false; return fileManager.fileExists(atPath: $0, isDirectory: &d) && d.boolValue }
    }

    /// Up to two letters shown when a project has no icon: "Chess Learn AI" -> "CL", "SoulCore" -> "SC".
    public static func initials(of name: String) -> String {
        let words = name.split(whereSeparator: { $0 == " " || $0 == "-" || $0 == "_" }).filter { !$0.isEmpty }
        if words.count >= 2 {
            return words.prefix(2).compactMap { $0.first.map(String.init) }.joined().uppercased()
        }
        guard let word = words.first else { return "?" }
        // One word: first letter plus the next capital letter if any (camel case).
        let caps = word.dropFirst().first(where: { $0.isUppercase })
        return (String(word.prefix(1)) + (caps.map(String.init) ?? "")).uppercased()
    }
}
