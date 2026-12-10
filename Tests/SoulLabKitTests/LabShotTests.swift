import Foundation
import Testing
@testable import SoulLabKit

/// Owner 09/12/2026: Lingora's coders reported round after round «no browser, only built it», and three milestones were merged
/// with Rust that never compiled because the project had no verify command.
@Suite("Screenshots of a project's preview, and the verify gate of a project without verify commands")
struct LabShotTests {
    private static func item() -> ImprovementItem {
        ImprovementItem(id: 34, projectId: "language-learn", slug: "x", title: "t", summary: "", kind: .fix, state: .resultReady,
                        createdAt: "", updatedAt: "")
    }

    private static func card(_ summary: String, verdict: String = "offer") -> ResultCard {
        ResultCard(id: 1, projectId: "language-learn", itemId: 34, diffStat: "1 file", patchPath: "/x/item-34-r2.patch",
                   verifySummary: summary, verdict: verdict, reasons: "", createdAt: "")
    }

    @Test("The preview uses the last 20 ports of the project's Dev Hub block, none without a block")
    func ports() {
        let hub = DevHubRegistry(path: "/x", projects: [
            DevHubProject(id: "language-learn", name: "Lingora", path: "/r", portBlock: 16200...16299, notes: "", services: []),
            DevHubProject(id: "tiny", name: "Tiny", path: "/t", portBlock: 15000...15009, notes: "", services: []),
        ])
        #expect(LabShot.ports(projectId: "language-learn", registry: hub) == 16280...16299)
        #expect(LabShot.ports(projectId: "tiny", registry: hub) == 15000...15009)
        #expect(LabShot.ports(projectId: "other", registry: hub) == nil)
    }

    @Test("A project is screenshot-ready when its tree has scripts/preview.sh")
    func availability() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("labshot-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("scripts"), withIntermediateDirectories: true)
        #expect(!LabShot.isAvailable(repo: dir.path))
        try "#!/bin/sh\n".write(to: dir.appendingPathComponent("scripts/preview.sh"), atomically: true, encoding: .utf8)
        #expect(LabShot.isAvailable(repo: dir.path))
    }

    @Test("The manifest the tool writes reads back with a one-line summary")
    func manifest() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("labshot-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let json = """
        {"base": "http://127.0.0.1:16280", "takenAt": "2026-12-09T10:14:00Z", "shots": [
          {"id": "home", "name": "Màn hình chính", "route": "/#/", "viewport": "mobile", "file": "/x/home-mobile.png", "ok": true, "problems": []},
          {"id": "review", "name": "Ôn tập", "route": "/#/review", "viewport": "mobile", "file": "/x/review-mobile.png", "ok": true,
           "problems": ["tràn ngang 24px (trang rộng hơn khung nhìn)", "console: boom"]},
          {"id": "quick", "name": "Lingora Quick", "route": "/#/quick", "viewport": "mobile", "file": null, "ok": false,
           "problems": ["không chụp được: timeout"]}
        ]}
        """
        try json.write(to: dir.appendingPathComponent("manifest.json"), atomically: true, encoding: .utf8)
        let m = try #require(LabShot.Manifest.load(dir))
        #expect(m.shots.count == 3 && m.shots[2].file == nil)
        #expect(m.line == "3 ảnh · 1 màn không chụp được · 3 vấn đề")
        #expect(LabShot.Manifest.load(dir.appendingPathComponent("none")) == nil)
    }

    @Test("The coder's brief carries the exact command, run from the worktree, with the project's ports")
    func brief() {
        let paths = LabPaths(rootDir: URL(fileURLWithPath: "/tmp/labroot"))
        let cmd = LabShot.command(paths: paths, ports: 16280...16299)
        #expect(cmd == "LAB_SHOT_PORTS=\"16280 16299\" sh '/tmp/labroot/tools/lab-shot/lab-shot.sh'")
        let section = LabShot.briefSection(command: cmd)
        #expect(section.contains(cmd) && section.contains("Read") && section.contains("scripts/screens.json"))
        #expect(LabShot.roundDir(paths, itemId: 34, round: 2).lastPathComponent == "item-34-r2-shots")
    }

    @Test("The embedded tool is complete: the wrapper runs the project's preview and the shot script writes a manifest")
    func embeddedScripts() {
        #expect(LabShot.wrapperScript.hasPrefix("#!/bin/sh\n") && LabShot.wrapperScript.contains("scripts/preview.sh"))
        #expect(LabShot.wrapperScript.contains("PREVIEW_PORT=$PORT PREVIEW_API_PORT=$((PORT + 1))"))
        #expect(LabShot.shotScript.contains("manifest.json") && LabShot.shotScript.contains("from 'playwright'"))
        #expect(LabShot.packageJSON.contains("\"playwright\": \"\(LabShot.playwrightVersion)\""))
    }

    @Test("No verify command: the verify gate is pending (owner can accept with a reason), never a silent pass")
    func noVerifyCommands() {
        let none = GateContext(item: Self.item(), config: .generic, card: Self.card("lab commit 3 file\n\(GateEvaluator.noVerifyCommandsLine)"),
                               comparisons: [], worktreeHead: "wt")
        let v = GateEvaluator.evaluate(none).checks.first { $0.id == "verify" }!
        #expect(v.status == .pending && v.isBlocking)
        #expect(v.detail.contains("chưa có lệnh kiểm"))

        let ok = GateContext(item: Self.item(), config: .generic, card: Self.card("rust: ĐẠT\nweb: ĐẠT"), comparisons: [], worktreeHead: "wt")
        #expect(GateEvaluator.evaluate(ok).checks.first { $0.id == "verify" }!.status == .pass)

        let failed = GateContext(item: Self.item(), config: .generic, card: Self.card("rust: TRƯỢT (exit 101)", verdict: "not_offered"),
                                 comparisons: [], worktreeHead: "wt")
        #expect(GateEvaluator.evaluate(failed).checks.first { $0.id == "verify" }!.status == .fail)
    }
}
