import Foundation
import Testing
@testable import SoulLabKit

@Suite("Project insight: scan, health, profile")
struct ProjectInsightTests {
    private func repo(_ files: [String: String]) throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("insight-\(UUID().uuidString)")
        for (path, text) in files {
            let url = root.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: url, atomically: true, encoding: .utf8)
        }
        return root
    }

    @Test("Scan: languages, folders, docs with titles, stack, runnable commands only when node_modules exists")
    func scan() throws {
        let files: [String: String] = [
            "package.json": #"{"scripts":{"test":"vitest run","typecheck":"tsc","dev":"vite"},"dependencies":{"react":"1"},"devDependencies":{"vitest":"1","typescript":"5"}}"#,
            "node_modules/.keep": "",
            "src/app.tsx": "export const a = 1\n",
            "src/app.test.ts": "test\n",
            "docs/architecture.md": "intro\n# Kiến trúc\nbody",
            "README.md": "no heading",
            "package-lock.json": "{}",
            "apps/web/package.json": #"{"scripts":{"lint":"eslint"}}"#,
        ]
        let root = try repo(files)
        defer { try? FileManager.default.removeItem(at: root) }
        let s = RepoScan.build(files: files.keys.filter { !$0.hasPrefix("node_modules") }.sorted(), repoPath: root.path)
        #expect(s.languages.first?.name == "JSON" || s.languages.contains { $0.name == "TypeScript" && $0.files == 2 })
        #expect(s.docs.map(\.title).sorted() == ["Kiến trúc", "README"])
        #expect(s.docs.first { $0.path == "README.md" }?.group == "Gốc repo")
        #expect(s.testFiles == 1)
        #expect(s.stack.contains("React") && s.stack.contains("Vitest"))
        #expect(s.candidates.map(\.name) == ["typecheck", "test"])        // apps/web has no node_modules: not offered
        #expect(s.candidates[1].command.hasSuffix("npm test") && s.candidates[1].command.contains("ln -s"))
        #expect(!s.folders.contains { $0.path == "node_modules" })
    }

    @Test("Health: missing verify command is bad, score counts warnings as half")
    func health() {
        let p = Project(id: "x", name: "X", repoPath: "/tmp/x")
        let checks = ProjectHealth.checks(project: p, git: nil, scan: .empty, roadmap: nil, history: [], profileCommit: nil)
        #expect(checks.first { $0.id == "verify" }?.status == .bad)
        #expect(checks.first { $0.id == "profile" }?.status == .warning)
        let three = [HealthCheck(id: "a", title: "", status: .good, detail: "", advice: ""),
                     HealthCheck(id: "b", title: "", status: .warning, detail: "", advice: ""),
                     HealthCheck(id: "c", title: "", status: .bad, detail: "", advice: "")]
        #expect(ProjectHealth.score(three) == 50)
    }

    @Test("Profile: JSON is taken out of a fenced answer; missing fields default to empty")
    func profile() {
        let answer = """
        Đây là hồ sơ:
        ```json
        {"tagline":"Học cờ bằng hiểu","summary":"App học cờ.","layers":[{"name":"Web","nodes":[{"name":"UI","tech":"React","detail":"Bàn cờ","path":"src"}]}],
         "flows":[{"name":"Chơi","steps":[{"title":"Đi nước","detail":"src/game.ts"}]}]}
        ```
        """
        let p = ProjectProfile.parse(answer)
        #expect(p?.tagline == "Học cờ bằng hiểu")
        #expect(p?.layers.first?.nodes.first?.tech == "React")
        #expect(p?.flows.first?.steps.count == 1)
        #expect(p?.risks.isEmpty == true)
        #expect(ProjectProfile.parse("không có json") == nil)
    }
}
