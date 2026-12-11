import Foundation

/// «Chụp màn · ui-lens» (owner 10/12/2026): the owner picks screens and sizes of a running web project, ui-lens captures them
/// (PNG, PDF, manifest, diagnostics) and packs `review-pack.zip`, and the lab shows the zip in Finder. The lab only drives
/// ui-lens: its service on 127.0.0.1:15900 when it runs, else its CLI. The screens come from the project's `.ui-review.json`.
/// This is separate from LabShot, which builds a preview of a ticket's tree after each round; ui-lens shoots the app that runs now.
public enum UILens {
    public static let configFile = ".ui-review.json"
    public static let defaultOutputDir = "artifacts/ui-review"
    public static let serviceURL = URL(string: "http://127.0.0.1:15900")!
    public static let devHubId = "ui-lens"
    static let fallbackToolDir = NSHomeDirectory() + "/Desktop/workspace/personal/ui-lens"
    /// ui-lens needs Node 22+; a GUI app has no nvm on its PATH, so the lab looks in the usual fixed places.
    public static let nodeCandidates = ["/opt/homebrew/bin/node", "/usr/local/bin/node"]

    public static func toolDir(registry: DevHubRegistry? = DevHubRegistry.load()) -> String {
        registry?.projects.first { $0.id == devHubId }?.path ?? fallbackToolDir
    }

    public static func node(candidates: [String] = nodeCandidates) -> String? {
        candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    // MARK: Config

    /// What the lab needs from `.ui-review.json`; ui-lens itself validates the whole file when it captures.
    public struct Config: Decodable, Equatable, Sendable {
        public struct Viewport: Decodable, Equatable, Sendable {
            public var width: Int
            public var height: Int
        }

        public struct Target: Decodable, Equatable, Sendable, Identifiable {
            public var id: String
            public var name: String
            public var route: String
            public var viewports: [String]
            public var pdf: Bool

            enum CodingKeys: String, CodingKey { case id, name, route, viewports, pdf }

            public init(from decoder: Decoder) throws {
                let c = try decoder.container(keyedBy: CodingKeys.self)
                id = try c.decode(String.self, forKey: .id)
                name = try c.decode(String.self, forKey: .name)
                route = try c.decode(String.self, forKey: .route)
                viewports = try c.decode([String].self, forKey: .viewports)
                pdf = try c.decodeIfPresent(Bool.self, forKey: .pdf) ?? false
            }
        }

        public struct Preset: Decodable, Equatable, Sendable {
            public var targets: [String]
            public var viewports: [String]
        }

        public var project: String
        public var baseUrl: String
        public var outputDir: String
        public var viewports: [String: Viewport]
        public var targets: [Target]
        public var presets: [String: Preset]

        enum CodingKeys: String, CodingKey { case project, baseUrl, outputDir, viewports, targets, presets }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            project = try c.decode(String.self, forKey: .project)
            baseUrl = try c.decode(String.self, forKey: .baseUrl)
            outputDir = try c.decodeIfPresent(String.self, forKey: .outputDir) ?? UILens.defaultOutputDir
            viewports = try c.decode([String: Viewport].self, forKey: .viewports)
            targets = try c.decode([Target].self, forKey: .targets)
            presets = try c.decodeIfPresent([String: Preset].self, forKey: .presets) ?? [:]
        }

        /// Widest first (desktop, tablet, mobile); JSON objects carry no order.
        public var viewportIds: [String] {
            viewports.keys.sorted { (viewports[$0]?.width ?? 0, $1) > (viewports[$1]?.width ?? 0, $0) }
        }

        public var presetIds: [String] { presets.keys.sorted() }

        /// One image per (target, size) the target allows, as ui-lens plans it.
        public func shotCount(targets chosen: Set<String>, viewports sizes: Set<String>) -> Int {
            targets.filter { chosen.contains($0.id) }.reduce(0) { $0 + $1.viewports.filter(sizes.contains).count }
        }

        /// Chosen targets none of whose sizes is chosen: ui-lens refuses the whole run for them.
        public func targetsWithoutSize(targets chosen: Set<String>, viewports sizes: Set<String>) -> [Target] {
            targets.filter { chosen.contains($0.id) && !$0.viewports.contains(where: sizes.contains) }
        }
    }

    public enum ConfigState: Equatable, Sendable {
        case missing
        case invalid(String)
        case ready(Config)
    }

    public static func loadConfig(repo: String) -> ConfigState {
        let url = URL(fileURLWithPath: repo).appendingPathComponent(configFile)
        guard let data = try? Data(contentsOf: url) else { return .missing }
        do {
            return .ready(try JSONDecoder().decode(Config.self, from: data))
        } catch {
            return .invalid(describe(error))
        }
    }

    static func describe(_ error: Error) -> String {
        switch error {
        case DecodingError.keyNotFound(let key, let ctx):
            return "thiếu «\(path(ctx.codingPath + [key]))»"
        case DecodingError.typeMismatch(_, let ctx), DecodingError.valueNotFound(_, let ctx):
            return "sai kiểu ở «\(path(ctx.codingPath))»"
        case DecodingError.dataCorrupted(let ctx):
            return ctx.codingPath.isEmpty ? "không phải JSON hợp lệ" : "hỏng ở «\(path(ctx.codingPath))»"
        default:
            return error.localizedDescription
        }
    }

    private static func path(_ keys: [CodingKey]) -> String {
        keys.map { $0.intValue.map(String.init) ?? $0.stringValue }.joined(separator: ".")
    }

    /// The ticket a project without `.ui-review.json` gets: its coder writes the file and proves it with a real capture of its
    /// worktree (a throwaway registry points ui-lens at the worktree instead of the main checkout).
    public static func configTicket(projectId: String, webPort: Int?, toolDir: String = UILens.toolDir()) -> (title: String, summary: String) {
        let base = webPort.map { "http://127.0.0.1:\($0)" } ?? "http://127.0.0.1:<cổng web của app trong Dev Hub>"
        let summary = """
        Viết `.ui-review.json` ở gốc repo để chủ sở hữu chụp các màn chính của app bằng ui-lens (thẻ «Chụp màn · ui-lens» trên màn project của My Lab) và lấy `review-pack.zip` gửi đi review.

        Định dạng (ui-lens kiểm chặt, khoá lạ là lỗi): xem `\(toolDir)/examples/.ui-review.json` và `\(toolDir)/packages/contracts/src/index.ts` (configSchema).
        - `version: 1`, `project` (tên hiển thị), `baseUrl: "\(base)"` (chỉ origin, không path).
        - `outputDir`: để mặc định `artifacts/ui-review` và thêm `/artifacts/ui-review/` vào .gitignore.
        - `viewports`: ít nhất `desktop` 1440×1000 và `mobile` 390×844.
        - `targets`: mỗi màn chính một mục `{id, name (tiếng Việt, người đọc hiểu), route, viewports}`; trạng thái cần thao tác (mở hộp thoại, đã nhập dữ liệu…) dùng `actions` (click, fill, waitFor, wait…) với selector ổn định, ưu tiên `data-testid`. `pdf: true` cho 1–2 màn quan trọng nhất.
        - `presets.product-review`: các màn nên xem khi review sản phẩm, cỡ desktop và mobile.
        Không đưa dữ liệu thật hay khoá bí mật vào `fill`.

        Bằng chứng: dựng app từ worktree ở cổng của `baseUrl` (hoặc cổng khác rồi tạm sửa baseUrl khi chụp), tạo một `projects.json` tạm ngoài repo `{"version":1,"projects":[{"id":"\(projectId)","path":"<đường dẫn worktree>"}]}`, rồi chạy trong `\(toolDir)`: `node dist/cli.js capture \(projectId) --preset product-review --registry <projects.json tạm>`. Mọi màn phải `success: true`; báo đường dẫn review-pack.zip và số lỗi console/request của từng màn.
        """
        return ("Cấu hình chụp màn ui-lens (.ui-review.json)", summary)
    }

    // MARK: Request

    public struct Request: Equatable, Sendable {
        public var projectId: String
        public var preset: String?
        public var targets: [String]?
        public var viewports: [String]?
        public var pdf: Bool

        public init(projectId: String, preset: String? = nil, targets: [String]? = nil, viewports: [String]? = nil, pdf: Bool = true) {
            self.projectId = projectId; self.preset = preset; self.targets = targets; self.viewports = viewports; self.pdf = pdf
        }

        /// `node <these>` run inside the ui-lens folder (its `projects.json` is read from there).
        public var cliArguments: [String] {
            var args = ["dist/cli.js", "capture", projectId]
            if let preset { args += ["--preset", preset] }
            if let targets, !targets.isEmpty { args += ["--targets", targets.joined(separator: ",")] }
            if let viewports, !viewports.isEmpty { args += ["--viewports", viewports.joined(separator: ",")] }
            if !pdf { args.append("--no-pdf") }
            return args
        }

        /// The body of `POST /api/captures`; the service rejects unknown keys.
        public var jsonBody: Data {
            var body: [String: Any] = ["projectId": projectId, "artifacts": ["pdf": pdf]]
            if let preset { body["preset"] = preset }
            if let targets, !targets.isEmpty { body["targets"] = targets }
            if let viewports, !viewports.isEmpty { body["viewports"] = viewports }
            return (try? JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])) ?? Data()
        }
    }

    // MARK: Run (mirror of ui-lens's Run and Manifest)

    public struct Run: Codable, Equatable, Sendable {
        public var id: String
        public var projectId: String
        public var state: String
        public var total: Int
        public var done: Int
        public var current: String?
        public var outputPath: String?
        public var packPath: String?
        public var manifest: Manifest?
        public var error: String?

        public var isFinished: Bool { state != "queued" && state != "running" }
        public var failed: Bool { state == "failed" }
    }

    public struct Manifest: Codable, Equatable, Sendable {
        public struct Git: Codable, Equatable, Sendable {
            public var branch: String
            public var commit: String
            public var dirty: Bool
        }

        public struct Viewport: Codable, Equatable, Sendable {
            public var id: String
            public var width: Int
            public var height: Int
        }

        public struct Shot: Codable, Equatable, Sendable, Identifiable {
            public var targetId: String
            public var targetName: String
            public var route: String
            public var viewport: Viewport
            public var screenshot: String?
            public var pdf: String?
            public var consoleErrorCount: Int
            public var pageErrorCount: Int
            public var failedRequestCount: Int
            public var httpErrorCount: Int
            public var success: Bool
            public var error: String?

            public var id: String { targetId + "·" + viewport.id }
            /// Things that went wrong in the page even when the picture was taken.
            public var problemCount: Int { consoleErrorCount + pageErrorCount + failedRequestCount + httpErrorCount }
        }

        public struct Summary: Codable, Equatable, Sendable {
            public var passed: Int
            public var failed: Int
        }

        public var project: String
        public var capturedAt: String
        public var git: Git?
        public var targets: [Shot]
        public var summary: Summary

        public var problemCount: Int { targets.reduce(0) { $0 + $1.problemCount } }
    }

    static func decoder() -> JSONDecoder {
        let d = JSONDecoder()
        d.keyDecodingStrategy = .convertFromSnakeCase
        return d
    }

    /// The CLI prints «state done/total current» after every shot, then the run as indented JSON.
    public static func progress(line: String) -> (done: Int, total: Int, current: String)? {
        let parts = line.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: false)
        guard parts.count >= 2, ["queued", "running", "completed", "completed_with_errors", "failed"].contains(String(parts[0])) else { return nil }
        let counts = parts[1].split(separator: "/")
        guard counts.count == 2, let done = Int(counts[0]), let total = Int(counts[1]) else { return nil }
        return (done, total, parts.count > 2 ? String(parts[2]).trimmingCharacters(in: .whitespaces) : "")
    }

    public static func runFromCLI(stdout: String) -> Run? {
        let lines = stdout.components(separatedBy: "\n")
        guard let start = lines.firstIndex(where: { $0 == "{" }) else { return nil }
        let json = lines[start...].joined(separator: "\n")
        return try? decoder().decode(Run.self, from: Data(json.utf8))
    }

    // MARK: History

    /// One earlier capture, read from the project's output folder: files outlive the service's in-memory list.
    public struct PastRun: Equatable, Sendable, Identifiable {
        public var id: String { folder.path }
        public var folder: URL
        public var packPath: String?
        public var manifest: Manifest?
    }

    /// Newest first: ui-lens names each run «<UTC timestamp>_<uuid>».
    public static func history(repo: String, config: Config, limit: Int = 5) -> [PastRun] {
        let base = URL(fileURLWithPath: repo).appendingPathComponent(config.outputDir, isDirectory: true)
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: base.path) else { return [] }
        return names.filter { $0.contains("_") && !$0.hasPrefix(".") }.sorted(by: >).prefix(limit).map { name in
            let folder = base.appendingPathComponent(name, isDirectory: true)
            let pack = folder.appendingPathComponent("review-pack.zip")
            let manifest = (try? Data(contentsOf: folder.appendingPathComponent("manifest.json")))
                .flatMap { try? decoder().decode(Manifest.self, from: $0) }
            return PastRun(folder: folder, packPath: fm.fileExists(atPath: pack.path) ? pack.path : nil, manifest: manifest)
        }
    }

    // MARK: Driving ui-lens

    public enum Via: String, Sendable { case service, cli }

    public static func reportURL(runId: String) -> URL {
        serviceURL.appendingPathComponent("api/runs/\(runId)/report")
    }

    static func captureURLRequest(_ request: Request) -> URLRequest {
        var r = URLRequest(url: serviceURL.appendingPathComponent("api/captures"), timeoutInterval: 10)
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.setValue("1", forHTTPHeaderField: "X-UI-Lens")
        r.httpBody = request.jsonBody
        return r
    }

    struct RunEnvelope: Decodable { var run: Run }
    struct ErrorEnvelope: Decodable { var error: String }

    /// Is the service up? A short wait: when it is off the lab falls back to the CLI at once.
    public static func serviceIsUp(session: URLSession = .shared) async -> Bool {
        var r = URLRequest(url: serviceURL.appendingPathComponent("api/health"), timeoutInterval: 1.5)
        r.httpMethod = "GET"
        guard let (_, response) = try? await session.data(for: r) else { return false }
        return (response as? HTTPURLResponse)?.statusCode == 200
    }

    /// Does anything answer at the app's address? Captures of an app that is off fail one by one, slowly.
    public static func appIsUp(baseUrl: String, session: URLSession = .shared) async -> Bool {
        guard let url = URL(string: baseUrl) else { return false }
        var r = URLRequest(url: url, timeoutInterval: 3)
        r.httpMethod = "GET"
        return (try? await session.data(for: r)) != nil
    }

    /// Captures through the service when it is up, else through the CLI. `update` gets every progress step.
    public static func capture(_ request: Request, toolDir: String = UILens.toolDir(),
                               update: @escaping @Sendable (Run, Via) -> Void) async throws -> (Run, Via) {
        if await serviceIsUp() {
            return (try await captureWithService(request, update: { update($0, .service) }), .service)
        }
        let run = try await Task.detached(priority: .userInitiated) {
            try captureWithCLI(request, toolDir: toolDir, update: { update($0, .cli) })
        }.value
        return (run, .cli)
    }

    static func captureWithService(_ request: Request, session: URLSession = .shared,
                                   update: @escaping (Run) -> Void) async throws -> Run {
        let (data, response) = try await session.data(for: captureURLRequest(request))
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 202, var run = try? decoder().decode(RunEnvelope.self, from: data).run else {
            throw UILensError.service((try? JSONDecoder().decode(ErrorEnvelope.self, from: data).error) ?? "HTTP \(status)")
        }
        update(run)
        let deadline = Date().addingTimeInterval(15 * 60)
        while !run.isFinished {
            guard Date() < deadline else { throw UILensError.timeout }
            try await Task.sleep(nanoseconds: 800_000_000)
            let r = URLRequest(url: serviceURL.appendingPathComponent("api/runs/\(run.id)"), timeoutInterval: 10)
            let (body, resp) = try await session.data(for: r)
            guard (resp as? HTTPURLResponse)?.statusCode == 200, let next = try? decoder().decode(RunEnvelope.self, from: body).run else {
                throw UILensError.service((try? JSONDecoder().decode(ErrorEnvelope.self, from: body).error) ?? "mất dấu lần chụp")
            }
            if next != run { run = next; update(run) }
        }
        return run
    }

    static func captureWithCLI(_ request: Request, toolDir: String, update: @escaping (Run) -> Void) throws -> Run {
        guard let node = node() else { throw UILensError.noNode }
        guard FileManager.default.fileExists(atPath: toolDir + "/dist/cli.js") else { throw UILensError.noTool(toolDir) }
        var shown = Run(id: "", projectId: request.projectId, state: "running", total: 0, done: 0)
        let out = try ProcessRunner.run(
            executable: node, arguments: request.cliArguments, cwd: toolDir, timeoutSeconds: 15 * 60,
            onStdoutLine: { line, channel in
                channel.closeInput()
                guard let p = progress(line: line) else { return }
                shown.done = p.done; shown.total = p.total; shown.current = p.current.isEmpty ? nil : p.current
                update(shown)
            })
        if let run = runFromCLI(stdout: out.stdout) { return run }
        let why = (out.stderr + "\n" + out.stdout).trimmingCharacters(in: .whitespacesAndNewlines)
        throw UILensError.cli(String(why.suffix(600)))
    }
}

public enum UILensError: LocalizedError, Equatable {
    case noNode
    case noTool(String)
    case cli(String)
    case service(String)
    case timeout

    public var errorDescription: String? {
        switch self {
        case .noNode: return "Không tìm thấy Node trong /opt/homebrew/bin hoặc /usr/local/bin (ui-lens cần Node 22+)."
        case .noTool(let dir): return "Chưa có ui-lens đã build ở \(dir) (cần dist/cli.js: chạy npm run build trong ui-lens)."
        case .cli(let why): return "ui-lens báo lỗi: \(why.isEmpty ? "không rõ" : why)"
        case .service(let why): return "Service ui-lens báo lỗi: \(why)"
        case .timeout: return "Quá 15 phút chưa chụp xong."
        }
    }
}
