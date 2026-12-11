import Foundation
import Testing
@testable import SoulLabKit

/// The owner picks screens and sizes of a running web project, ui-lens packs `review-pack.zip`, the lab reveals it in Finder.
/// The lab drives the service when it runs, else the CLI; these tests hold the parts that do not need either running.
@Suite("ui-lens: config, request, CLI output and earlier captures")
struct UILensTests {
    static let config = """
    {
      "version": 1,
      "project": "Mẫu",
      "baseUrl": "http://127.0.0.1:3000",
      "viewports": {
        "mobile": { "width": 390, "height": 844 },
        "desktop": { "width": 1440, "height": 1000 },
        "tablet": { "width": 820, "height": 1180 }
      },
      "targets": [
        { "id": "home", "name": "Trang chủ", "route": "/", "viewports": ["desktop", "mobile"], "pdf": true },
        { "id": "editor", "name": "Soạn", "route": "/", "viewports": ["desktop"],
          "actions": [{ "type": "click", "selector": "button" }] }
      ],
      "presets": { "product-review": { "targets": ["home", "editor"], "viewports": ["desktop", "mobile"] } }
    }
    """

    static func repo(config: String?) throws -> String {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("uilens-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if let config { try config.write(to: dir.appendingPathComponent(".ui-review.json"), atomically: true, encoding: .utf8) }
        return dir.path
    }

    static func ready(_ state: UILens.ConfigState) -> UILens.Config? {
        if case .ready(let c) = state { return c }
        return nil
    }

    @Test("The config is read with ui-lens's defaults; sizes widest first; keys the lab does not use are ignored")
    func config() throws {
        let c = try #require(Self.ready(UILens.loadConfig(repo: Self.repo(config: Self.config))))
        #expect(c.project == "Mẫu" && c.outputDir == "artifacts/ui-review")
        #expect(c.viewportIds == ["desktop", "tablet", "mobile"])
        #expect(c.targets.map(\.pdf) == [true, false])
        #expect(c.presetIds == ["product-review"])
    }

    @Test("A project without the file is «missing»; a broken file says where")
    func missingAndInvalid() throws {
        #expect(UILens.loadConfig(repo: try Self.repo(config: nil)) == .missing)
        #expect(UILens.loadConfig(repo: try Self.repo(config: "{ nope")) == .invalid("không phải JSON hợp lệ"))
        let noTargets = #"{"project":"x","baseUrl":"http://127.0.0.1:1","viewports":{}}"#
        #expect(UILens.loadConfig(repo: try Self.repo(config: noTargets)) == .invalid("thiếu «targets»"))
    }

    @Test("Shots are counted as ui-lens plans them; a target with none of its sizes chosen is named")
    func counting() throws {
        let c = try #require(Self.ready(UILens.loadConfig(repo: Self.repo(config: Self.config))))
        #expect(c.shotCount(targets: ["home", "editor"], viewports: ["desktop", "mobile"]) == 3)
        #expect(c.shotCount(targets: ["home"], viewports: ["tablet"]) == 0)
        #expect(c.targetsWithoutSize(targets: ["home", "editor"], viewports: ["mobile"]).map(\.id) == ["editor"])
    }

    @Test("The same choice becomes CLI arguments and the service's JSON body")
    func request() throws {
        let r = UILens.Request(projectId: "noteos", targets: ["home", "editor"], viewports: ["desktop"], pdf: false)
        #expect(r.cliArguments == ["dist/cli.js", "capture", "noteos", "--targets", "home,editor", "--viewports", "desktop", "--no-pdf"])
        let body = try #require(try JSONSerialization.jsonObject(with: r.jsonBody) as? [String: Any])
        #expect(body["projectId"] as? String == "noteos")
        #expect(body["targets"] as? [String] == ["home", "editor"])
        #expect((body["artifacts"] as? [String: Bool]) == ["pdf": false])
        #expect(body["preset"] == nil)
        let preset = UILens.Request(projectId: "memoryos", preset: "product-review")
        #expect(preset.cliArguments == ["dist/cli.js", "capture", "memoryos", "--preset", "product-review"])
    }

    @Test("A project without config gets a ticket that names its port and proves the file with a real capture")
    func configTicket() {
        let t = UILens.configTicket(projectId: "chess-learn-ai", webPort: 5173, toolDir: "/x/ui-lens")
        #expect(t.summary.contains("`baseUrl: \"http://127.0.0.1:5173\"`"))
        #expect(t.summary.contains("node dist/cli.js capture chess-learn-ai --preset product-review --registry"))
        #expect(t.summary.contains("/x/ui-lens/examples/.ui-review.json"))
        #expect(UILens.configTicket(projectId: "x", webPort: nil).summary.contains("<cổng web của app trong Dev Hub>"))
    }

    @Test("CLI progress lines and the closing run JSON are read")
    func cliOutput() throws {
        #expect(UILens.progress(line: "running 2/5 Trang chủ · desktop")! == (2, 5, "Trang chủ · desktop"))
        #expect(UILens.progress(line: "completed 5/5 ")! == (5, 5, ""))
        #expect(UILens.progress(line: "{") == nil)
        #expect(UILens.progress(line: "Project chưa đăng ký: x") == nil)
        let stdout = """
        running 0/1 Đăng nhập · desktop
        running 1/1
        {
          "id": "4b83a48d",
          "projectId": "soulcore",
          "state": "completed",
          "total": 1,
          "done": 1,
          "outputPath": "/r/artifacts/ui-review/2026_4b83a48d",
          "manifest": {
            "schema_version": 1, "tool": "UI Lens", "tool_version": "0.1.0", "project": "SoulCore P0",
            "captured_at": "2026-12-10T03:30:40.924Z", "base_url": "http://127.0.0.1:18000",
            "git": { "branch": "main", "commit": "5251ee6", "dirty": true },
            "targets": [{
              "target_id": "login", "target_name": "Đăng nhập", "route": "/login", "url": "http://127.0.0.1:18000/login",
              "viewport": { "id": "desktop", "width": 1440, "height": 1000, "deviceScaleFactor": 1 },
              "screenshot": "login/desktop.png", "pdf": null, "capture_mode": "fullPage", "duration_ms": 1220,
              "captured_at": "2026-12-10T03:30:41.446Z", "console_error_count": 2, "console_warning_count": 4,
              "page_error_count": 0, "failed_request_count": 1, "http_error_count": 0, "success": true
            }],
            "summary": { "passed": 1, "failed": 0 }
          },
          "packPath": "/r/artifacts/ui-review/2026_4b83a48d/review-pack.zip"
        }
        """
        let run = try #require(UILens.runFromCLI(stdout: stdout))
        #expect(run.isFinished && !run.failed)
        #expect(run.packPath == "/r/artifacts/ui-review/2026_4b83a48d/review-pack.zip")
        #expect(run.manifest?.git?.commit == "5251ee6")
        #expect(run.manifest?.targets.first?.targetName == "Đăng nhập")
        #expect(run.manifest?.problemCount == 3)
        #expect(UILens.runFromCLI(stdout: "Project chưa đăng ký: x\n") == nil)
    }

    /// UILENS_LIVE=1 swift test --filter UILensTests: a real capture of soul-core's login screen (soul-core must be running).
    @Test("Live: the CLI path captures and reports progress", .enabled(if: ProcessInfo.processInfo.environment["UILENS_LIVE"] == "1"))
    func live() throws {
        let steps = LockedSteps()
        let run = try UILens.captureWithCLI(UILens.Request(projectId: "soulcore", viewports: ["desktop"], pdf: false),
                                            toolDir: UILens.toolDir(), update: { steps.add($0.done) })
        #expect(run.state == "completed")
        #expect(FileManager.default.fileExists(atPath: run.packPath ?? ""))
        #expect(steps.values.contains(1))
    }

    @Test("Earlier captures are read from the output folder, newest first, with or without their zip")
    func history() throws {
        let repo = try Self.repo(config: Self.config)
        let c = try #require(Self.ready(UILens.loadConfig(repo: repo)))
        let base = URL(fileURLWithPath: repo).appendingPathComponent("artifacts/ui-review")
        for name in ["2026-12-01T01-00-00-000Z_a", "2026-12-09T01-00-00-000Z_b", "2026-12-05T01-00-00-000Z_c"] {
            try FileManager.default.createDirectory(at: base.appendingPathComponent(name), withIntermediateDirectories: true)
        }
        try Data("zip".utf8).write(to: base.appendingPathComponent("2026-12-09T01-00-00-000Z_b/review-pack.zip"))
        try Data(#"{"project":"Mẫu","captured_at":"x","git":null,"targets":[],"summary":{"passed":2,"failed":1}}"#.utf8)
            .write(to: base.appendingPathComponent("2026-12-09T01-00-00-000Z_b/manifest.json"))
        try Data().write(to: base.appendingPathComponent(".DS_Store"))
        let past = UILens.history(repo: repo, config: c, limit: 2)
        #expect(past.map(\.folder.lastPathComponent) == ["2026-12-09T01-00-00-000Z_b", "2026-12-05T01-00-00-000Z_c"])
        #expect(past[0].packPath?.hasSuffix("review-pack.zip") == true && past[0].manifest?.summary.failed == 1)
        #expect(past[1].packPath == nil && past[1].manifest == nil)
    }
}

final class LockedSteps: @unchecked Sendable {
    private let lock = NSLock()
    private var list: [Int] = []
    func add(_ v: Int) { lock.lock(); list.append(v); lock.unlock() }
    var values: [Int] { lock.lock(); defer { lock.unlock() }; return list }
}
