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

    @Test("assets/brand: the cut icon in icons/ wins over the larger source artwork beside it")
    func brandFolder() throws {
        let repo = try tempRepo([])
        defer { try? FileManager.default.removeItem(at: repo) }
        let sizes = ["assets/brand/lingora-icon.png": 800, "assets/brand/icons/icon-512.png": 200,
                     "assets/brand/icons/icon-192.png": 40, "assets/brand/icons/favicon-32.png": 3]
        for (path, kb) in sizes {
            let url = repo.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(count: kb * 1024).write(to: url)
        }
        #expect(ProjectIconLocator.find(repoPath: repo.path) == repo.appendingPathComponent("assets/brand/icons/icon-512.png").path)

        try FileManager.default.removeItem(at: repo.appendingPathComponent("assets/brand/icons"))
        #expect(ProjectIconLocator.find(repoPath: repo.path) == repo.appendingPathComponent("assets/brand/lingora-icon.png").path)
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
