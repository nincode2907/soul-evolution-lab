import Foundation
import Testing
@testable import SoulLabKit

@Suite("Project icon lookup")
struct ProjectIconTests {
    private func tempRepo(_ files: [String]) throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("icon-\(UUID().uuidString)", isDirectory: true)
        for f in files {
            let url = root.appendingPathComponent(f)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("x".utf8).write(to: url)
        }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    @Test("SVG favicon wins over PNG icons; nothing found -> nil")
    func lookupOrder() throws {
        let repo = try tempRepo(["public/icons/icon-192.png", "public/favicon.svg", "public/favicon.ico"])
        defer { try? FileManager.default.removeItem(at: repo) }
        #expect(ProjectIconLocator.find(repoPath: repo.path) == repo.appendingPathComponent("public/favicon.svg").path)

        let png = try tempRepo(["public/icons/icon-192.png", "public/favicon.ico"])
        defer { try? FileManager.default.removeItem(at: png) }
        #expect(ProjectIconLocator.find(repoPath: png.path) == png.appendingPathComponent("public/icons/icon-192.png").path)

        let empty = try tempRepo([])
        defer { try? FileManager.default.removeItem(at: empty) }
        #expect(ProjectIconLocator.find(repoPath: empty.path) == nil)
        #expect(ProjectIconLocator.find(repoPath: "") == nil)
    }

    @Test("Monorepo / branding folders: icon found by name, SVG before PNG")
    func fallbackSearch() throws {
        let mono = try tempRepo(["apps/extension/public/icon-16.png", "apps/extension/public/icon.svg", "apps/web/src/x.ts"])
        defer { try? FileManager.default.removeItem(at: mono) }
        #expect(ProjectIconLocator.find(repoPath: mono.path) == mono.appendingPathComponent("apps/extension/public/icon.svg").path)

        let brand = try tempRepo(["assets/branding/app-icon-maskable.svg", "assets/branding/app-icon-master.png", "extension/icons/icon-128.png"])
        defer { try? FileManager.default.removeItem(at: brand) }
        #expect(ProjectIconLocator.find(repoPath: brand.path) == brand.appendingPathComponent("assets/branding/app-icon-maskable.svg").path)
    }

    @Test("Initials fallback")
    func initials() {
        #expect(ProjectIconLocator.initials(of: "Chess Learn AI") == "CL")
        #expect(ProjectIconLocator.initials(of: "SoulCore") == "SC")
        #expect(ProjectIconLocator.initials(of: "chess-learn-AI") == "CL")
        #expect(ProjectIconLocator.initials(of: "lab") == "L")
        #expect(ProjectIconLocator.initials(of: "  ") == "?")
    }
}
