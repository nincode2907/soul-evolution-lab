import Foundation

// «Hiểu dự án» of the Tổng quan tab (projects without the evolution plugin):
// 1. profile written by an AI as structured data (drawn, not read), 2. map of the repo's documents,
// 3. questions about the project, 4. health checks, 5. onboarding (verify commands tried in a throwaway worktree, first tickets).

// MARK: - Repo scan (no model)

public struct RepoScan: Equatable, Sendable {
    public struct Language: Equatable, Sendable, Identifiable {
        public var id: String { name }
        public let name: String
        public let files: Int
        public let bytes: Int
    }

    public struct Folder: Equatable, Sendable, Identifiable {
        public var id: String { path }
        public let path: String
        public let files: Int
        public let bytes: Int
    }

    public struct Doc: Equatable, Sendable, Identifiable {
        public var id: String { path }
        public let path: String
        public let title: String
        public let bytes: Int
        public var group: String {
            let dir = (path as NSString).deletingLastPathComponent
            return dir.isEmpty ? "Gốc repo" : dir
        }
    }

    /// A command the lab can offer as a verify command: it runs with the ticket's worktree as working directory.
    public struct CommandCandidate: Equatable, Sendable, Identifiable {
        public var id: String { name }
        public let name: String
        public let command: String
        public let source: String
    }

    public let fileCount: Int
    public let totalBytes: Int
    public let languages: [Language]
    public let folders: [Folder]
    public let docs: [Doc]
    public let stack: [String]
    public let testFiles: Int
    public let candidates: [CommandCandidate]

    public static let empty = RepoScan(fileCount: 0, totalBytes: 0, languages: [], folders: [], docs: [], stack: [], testFiles: 0, candidates: [])

    static let languageByExt: [String: String] = [
        "swift": "Swift", "ts": "TypeScript", "tsx": "TypeScript", "js": "JavaScript", "jsx": "JavaScript", "mjs": "JavaScript",
        "php": "PHP", "py": "Python", "go": "Go", "rs": "Rust", "java": "Java", "kt": "Kotlin", "rb": "Ruby",
        "css": "CSS", "scss": "CSS", "html": "HTML", "vue": "Vue", "svelte": "Svelte", "sql": "SQL", "sh": "Shell",
        "md": "Markdown", "json": "JSON", "yml": "YAML", "yaml": "YAML",
    ]
    /// Not counted as code: lock files, generated bundles, binaries.
    static let ignoredNames: Set<String> = ["package-lock.json", "pnpm-lock.yaml", "yarn.lock", "composer.lock", "Package.resolved"]
    static let ignoredDirs: Set<String> = ["node_modules", "vendor", "dist", "build", ".build", "artifacts"]

    public static func scan(repoPath: String) -> RepoScan {
        guard let git = GitInspector.gitBinary(), FileManager.default.fileExists(atPath: repoPath),
              let out = try? ProcessRunner.run(executable: git, arguments: ["-C", repoPath, "ls-files"], timeoutSeconds: 20), out.exitCode == 0 else { return .empty }
        let files = out.stdout.components(separatedBy: .newlines).filter { !$0.isEmpty }
        return build(files: files, repoPath: repoPath)
    }

    static func build(files: [String], repoPath: String, fileManager: FileManager = .default) -> RepoScan {
        var langs: [String: (Int, Int)] = [:]
        var dirs: [String: (Int, Int)] = [:]
        var docs: [Doc] = []
        var total = 0, count = 0, tests = 0
        for rel in files {
            let parts = rel.split(separator: "/").map(String.init)
            if parts.contains(where: { ignoredDirs.contains($0) }) || ignoredNames.contains(parts.last ?? "") { continue }
            let full = (repoPath as NSString).appendingPathComponent(rel)
            let size = ((try? fileManager.attributesOfItem(atPath: full))?[.size] as? Int) ?? 0
            let ext = (rel as NSString).pathExtension.lowercased()
            count += 1
            total += size
            let top = parts.count > 1 ? parts[0] : "(gốc)"
            dirs[top] = ((dirs[top]?.0 ?? 0) + 1, (dirs[top]?.1 ?? 0) + size)
            if let lang = languageByExt[ext] {
                langs[lang] = ((langs[lang]?.0 ?? 0) + 1, (langs[lang]?.1 ?? 0) + size)
            }
            let lower = rel.lowercased()
            if lower.contains(".test.") || lower.contains(".spec.") || lower.contains("/tests/") || lower.hasPrefix("tests/") || lower.hasSuffix("test.php") || lower.hasSuffix("tests.swift") {
                tests += 1
            }
            if ext == "md" {
                docs.append(Doc(path: rel, title: docTitle(path: full) ?? ((rel as NSString).lastPathComponent as NSString).deletingPathExtension, bytes: size))
            }
        }
        let languages = langs.map { Language(name: $0.key, files: $0.value.0, bytes: $0.value.1) }.sorted { $0.bytes > $1.bytes }
        let folders = dirs.map { Folder(path: $0.key, files: $0.value.0, bytes: $0.value.1) }.sorted { $0.files > $1.files }
        return RepoScan(fileCount: count, totalBytes: total, languages: languages, folders: folders,
                        docs: docs.sorted { $0.path < $1.path }, stack: detectStack(files: files, repoPath: repoPath),
                        testFiles: tests, candidates: commandCandidates(files: files, repoPath: repoPath))
    }

    static func docTitle(path: String) -> String? {
        guard let handle = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? handle.close() }
        let head = String(decoding: handle.readData(ofLength: 2048), as: UTF8.self)
        for line in head.components(separatedBy: .newlines) {
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("# ") { return String(t.dropFirst(2)).trimmingCharacters(in: .whitespaces) }
        }
        return nil
    }

    private static func json(_ path: String) -> [String: Any]? {
        guard let data = FileManager.default.contents(atPath: path) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    static func detectStack(files: [String], repoPath: String) -> [String] {
        var found: [String] = []
        func add(_ s: String) { if !found.contains(s) { found.append(s) } }
        let names = Set(files.map { ($0 as NSString).lastPathComponent })
        for rel in files where (rel as NSString).lastPathComponent == "package.json" && !rel.contains("node_modules/") {
            guard let pkg = json((repoPath as NSString).appendingPathComponent(rel)) else { continue }
            let deps = ((pkg["dependencies"] as? [String: Any]) ?? [:]).merging((pkg["devDependencies"] as? [String: Any]) ?? [:]) { a, _ in a }
            for (key, label) in [("next", "Next.js"), ("react", "React"), ("vue", "Vue"), ("svelte", "Svelte"), ("vite", "Vite"), ("express", "Express"),
                                 ("typescript", "TypeScript"), ("vitest", "Vitest"), ("jest", "Jest"), ("@playwright/test", "Playwright"), ("tailwindcss", "Tailwind")] where deps[key] != nil {
                add(label)
            }
        }
        for rel in files where (rel as NSString).lastPathComponent == "composer.json" {
            guard let c = json((repoPath as NSString).appendingPathComponent(rel)) else { continue }
            let req = ((c["require"] as? [String: Any]) ?? [:]).merging((c["require-dev"] as? [String: Any]) ?? [:]) { a, _ in a }
            add("PHP")
            if req["laravel/framework"] != nil { add("Laravel") }
            if req["phpunit/phpunit"] != nil { add("PHPUnit") }
        }
        if names.contains("Package.swift") { add("Swift Package") }
        if names.contains("go.mod") { add("Go") }
        if names.contains("pyproject.toml") || names.contains("requirements.txt") { add("Python") }
        if names.contains("Cargo.toml") { add("Rust") }
        if names.contains(where: { $0.hasPrefix("docker-compose") || $0 == "compose.yaml" || $0 == "compose.yml" }) { add("Docker Compose") }
        if names.contains("manifest.json"), files.contains(where: { $0.contains("extension/") }) { add("Browser extension") }
        return found
    }

    /// Commands found in the repo that can run inside a ticket's worktree. Node packages get a link to the main
    /// checkout's `node_modules` first (a new worktree has none). Commands that need a running container are not offered.
    static func commandCandidates(files: [String], repoPath: String) -> [CommandCandidate] {
        var result: [CommandCandidate] = []
        let packages = files.filter { ($0 as NSString).lastPathComponent == "package.json" && !$0.contains("node_modules/") }
            .sorted { $0.count < $1.count }.prefix(4)
        for rel in packages {
            guard let pkg = json((repoPath as NSString).appendingPathComponent(rel)), let scripts = pkg["scripts"] as? [String: Any] else { continue }
            let dir = (rel as NSString).deletingLastPathComponent
            let modules = ((repoPath as NSString).appendingPathComponent(dir) as NSString).appendingPathComponent("node_modules")
            guard FileManager.default.fileExists(atPath: modules) else { continue }   // deps live in a container: not runnable in a worktree
            let enter = dir.isEmpty ? "" : "cd '\(dir)' && "
            let link = "{ [ -e node_modules ] || ln -s '\(modules)' node_modules; } && "
            for script in ["typecheck", "check", "lint", "test"] where scripts[script] != nil {
                let name = dir.isEmpty ? script : "\((dir as NSString).lastPathComponent)-\(script)"
                let run = script == "test" ? "npm test" : "npm run \(script)"
                result.append(CommandCandidate(name: name, command: enter + link + run, source: rel))
            }
        }
        if files.contains("Package.swift") {
            result.append(CommandCandidate(name: "swift-test", command: "swift test", source: "Package.swift"))
        }
        if files.contains("go.mod") {
            result.append(CommandCandidate(name: "go-test", command: "go test ./...", source: "go.mod"))
        }
        return result
    }
}

// MARK: - Health

public struct HealthCheck: Equatable, Sendable, Identifiable {
    public enum Status: String, Sendable { case good, warning, bad }
    public let id: String
    public let title: String
    public let status: Status
    public let detail: String
    /// What to do about it; empty when the check is good.
    public let advice: String
}

public enum ProjectHealth {
    public static func checks(project: Project, git: GitStatusSnapshot?, scan: RepoScan, roadmap: ProjectRoadmap?,
                              history: [GitHistoryEntry], profileCommit: String?, now: Date = Date()) -> [HealthCheck] {
        var out: [HealthCheck] = []
        func add(_ id: String, _ title: String, _ status: HealthCheck.Status, _ detail: String, _ advice: String = "") {
            out.append(HealthCheck(id: id, title: title, status: status, detail: detail, advice: advice))
        }

        if project.verifyCommands.isEmpty {
            add("verify", "Lệnh kiểm", .bad, "Chưa có lệnh kiểm nào", "Ticket sẽ không tự kiểm được. Chọn lệnh ở phần Khởi động dự án.")
        } else {
            add("verify", "Lệnh kiểm", .good, "\(project.verifyCommands.count) lệnh: \(project.verifyCommands.keys.sorted().joined(separator: ", "))")
        }

        if scan.fileCount > 0 {
            let ratio = Double(scan.testFiles) / Double(max(1, scan.fileCount))
            if scan.testFiles == 0 {
                add("tests", "Test", .bad, "Không thấy file test nào", "Thêm test trước khi giao AI sửa code, để biết nó có làm hỏng gì không.")
            } else {
                add("tests", "Test", ratio < 0.03 ? .warning : .good, "\(scan.testFiles) file test trên \(scan.fileCount) file",
                    ratio < 0.03 ? "Test còn mỏng so với lượng code." : "")
            }
        }

        add("rules", "File quy tắc cho AI", project.rulesFiles.isEmpty ? .warning : .good,
            project.rulesFiles.isEmpty ? "Chưa có AGENTS.md / CLAUDE.md" : project.rulesFiles.joined(separator: ", "),
            project.rulesFiles.isEmpty ? "Thêm AGENTS.md để AI biết quy ước của dự án." : "")

        if let roadmap {
            add("roadmap", "Lộ trình", .good, roadmap.checkCount > 0 ? "\(roadmap.doneCount)/\(roadmap.checkCount) việc xong (\(roadmap.file))" : roadmap.file)
        } else {
            add("roadmap", "Lộ trình", .warning, "Chưa có file plan", "Thêm ROADMAP.md hoặc docs/PLAN.md.")
        }

        if let git, git.error == nil {
            if git.dirtyFiles.isEmpty {
                add("dirty", "Thay đổi chưa commit", .good, "Thư mục làm việc sạch")
            } else {
                add("dirty", "Thay đổi chưa commit", git.dirtyFiles.count > 20 ? .bad : .warning, "\(git.dirtyFiles.count) file",
                    "Ticket lấy code từ commit, không thấy các thay đổi này.")
            }
            if git.aheadCount > 0 {
                add("push", "Commit chưa push", git.aheadCount > 10 ? .warning : .good, "\(git.aheadCount) commit chỉ có trên máy",
                    git.aheadCount > 10 ? "Push để có bản sao lưu." : "")
            }
            if git.branch != project.defaultBranch {
                add("branch", "Nhánh đang mở", .warning, "Đang ở `\(git.branch)`, nhánh gốc của lab là `\(project.defaultBranch)`",
                    "Ticket vẫn tách từ nhánh gốc đã đăng ký.")
            }
        }

        if let last = history.first {
            let days = Int(now.timeIntervalSince(last.date) / 86_400)
            add("activity", "Hoạt động", days > 30 ? .warning : .good, days == 0 ? "Commit gần nhất hôm nay" : "Commit gần nhất \(days) ngày trước",
                days > 30 ? "Dự án đã lâu không đổi; hồ sơ và lệnh kiểm có thể đã cũ." : "")
        }

        if let profileCommit, !profileCommit.isEmpty {
            let behind = history.firstIndex { $0.hash.hasPrefix(profileCommit) || profileCommit.hasPrefix($0.hash) }
            switch behind {
            case .some(0): add("profile", "Hồ sơ dự án", .good, "Khớp với commit mới nhất")
            case .some(let n): add("profile", "Hồ sơ dự án", n > 15 ? .warning : .good, "Cũ hơn code \(n) commit", n > 15 ? "Bấm “Cập nhật hồ sơ”." : "")
            case .none: add("profile", "Hồ sơ dự án", .warning, "Viết từ một commit không còn trong lịch sử gần đây", "Bấm “Cập nhật hồ sơ”.")
            }
        } else {
            add("profile", "Hồ sơ dự án", .warning, "Chưa có", "Bấm “AI soạn hồ sơ” để có sơ đồ kiến trúc và luồng chính.")
        }
        return out
    }

    /// 0…100: a good check counts 1, a warning half, a bad one 0.
    public static func score(_ checks: [HealthCheck]) -> Int {
        guard !checks.isEmpty else { return 0 }
        let points = checks.reduce(0.0) { $0 + ($1.status == .good ? 1 : ($1.status == .warning ? 0.5 : 0)) }
        return Int((points / Double(checks.count) * 100).rounded())
    }
}

// MARK: - Profile (written by a model as data, drawn by the lab)

public struct ProjectProfile: Codable, Equatable, Sendable {
    public struct Node: Codable, Equatable, Sendable, Identifiable {
        public var id: String { name }
        public var name: String
        public var tech: String
        public var detail: String
        public var path: String

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            name = (try? c.decode(String.self, forKey: .name)) ?? ""
            tech = (try? c.decode(String.self, forKey: .tech)) ?? ""
            detail = (try? c.decode(String.self, forKey: .detail)) ?? ""
            path = (try? c.decode(String.self, forKey: .path)) ?? ""
        }
    }

    public struct Layer: Codable, Equatable, Sendable, Identifiable {
        public var id: String { name }
        public var name: String
        public var nodes: [Node]

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            name = (try? c.decode(String.self, forKey: .name)) ?? ""
            nodes = (try? c.decode([Node].self, forKey: .nodes)) ?? []
        }
    }

    public struct FlowStep: Codable, Equatable, Sendable {
        public var title: String
        public var detail: String

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            title = (try? c.decode(String.self, forKey: .title)) ?? ""
            detail = (try? c.decode(String.self, forKey: .detail)) ?? ""
        }
    }

    public struct Flow: Codable, Equatable, Sendable, Identifiable {
        public var id: String { name }
        public var name: String
        public var steps: [FlowStep]

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            name = (try? c.decode(String.self, forKey: .name)) ?? ""
            steps = (try? c.decode([FlowStep].self, forKey: .steps)) ?? []
        }
    }

    public struct Module: Codable, Equatable, Sendable, Identifiable {
        public var id: String { path }
        public var path: String
        public var purpose: String

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            path = (try? c.decode(String.self, forKey: .path)) ?? ""
            purpose = (try? c.decode(String.self, forKey: .purpose)) ?? ""
        }
    }

    public struct Command: Codable, Equatable, Sendable, Identifiable {
        public var id: String { name }
        public var name: String
        public var command: String
        public var why: String

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            name = (try? c.decode(String.self, forKey: .name)) ?? ""
            command = (try? c.decode(String.self, forKey: .command)) ?? ""
            why = (try? c.decode(String.self, forKey: .why)) ?? ""
        }
    }

    public struct TicketIdea: Codable, Equatable, Sendable, Identifiable {
        public var id: String { title }
        public var title: String
        public var summary: String
        public var kind: String

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            title = (try? c.decode(String.self, forKey: .title)) ?? ""
            summary = (try? c.decode(String.self, forKey: .summary)) ?? ""
            kind = (try? c.decode(String.self, forKey: .kind)) ?? ""
        }
    }

    public var tagline: String
    public var summary: String
    public var stage: String
    public var users: String
    public var stack: [String]
    /// Left to right: who uses it → interface → logic → data / outside services.
    public var layers: [Layer]
    public var flows: [Flow]
    public var modules: [Module]
    public var verifyCommands: [Command]
    public var risks: [String]
    public var firstTickets: [TicketIdea]

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func text(_ k: CodingKeys) -> String { (try? c.decode(String.self, forKey: k)) ?? "" }
        func list<T: Decodable>(_ k: CodingKeys) -> [T] { (try? c.decode([T].self, forKey: k)) ?? [] }
        tagline = text(.tagline); summary = text(.summary); stage = text(.stage); users = text(.users)
        stack = list(.stack); layers = list(.layers); flows = list(.flows); modules = list(.modules)
        verifyCommands = list(.verifyCommands); risks = list(.risks); firstTickets = list(.firstTickets)
    }

    /// The first JSON object of a model's answer (inside a ```json fence or bare).
    public static func parse(_ answer: String) -> ProjectProfile? {
        guard let start = answer.firstIndex(of: "{"), let end = answer.lastIndex(of: "}"), start < end else { return nil }
        let data = Data(answer[start...end].utf8)
        guard let profile = try? JSONDecoder().decode(ProjectProfile.self, from: data), !profile.summary.isEmpty || !profile.layers.isEmpty else { return nil }
        return profile
    }

    public static func prompt(project: Project, scan: RepoScan) -> String {
        let folders = scan.folders.prefix(14).map { "\($0.path) (\($0.files) file)" }.joined(separator: ", ")
        let docs = scan.docs.prefix(60).map(\.path).joined(separator: "\n")
        let known = scan.candidates.map { "\($0.name): \($0.command)" }.joined(separator: "\n")
        return """
        Bạn đang đọc repo của dự án “\(project.name)” (chỉ đọc, không sửa gì). Mục tiêu: chủ dự án muốn HIỂU dự án bằng hình, không đọc chữ dài.
        Đọc README, file quy tắc (\(project.rulesFiles.joined(separator: ", "))), các tài liệu kiến trúc và mã nguồn chính, rồi trả về DUY NHẤT một khối ```json theo đúng khuôn dưới. Tiếng Việt, mỗi câu ngắn.

        Đã biết từ quét repo: \(scan.fileCount) file; thư mục: \(folders); công nghệ dò được: \(scan.stack.joined(separator: ", ")).
        Tài liệu .md trong repo:
        \(docs)
        Lệnh lab đã dò được (chạy được trong worktree):
        \(known.isEmpty ? "(chưa có)" : known)

        Khuôn JSON:
        {
          "tagline": "một câu ≤ 12 từ: dự án là gì",
          "summary": "2–3 câu: làm gì, cho ai, điểm khác biệt",
          "stage": "giai đoạn hiện tại, ≤ 6 từ (vd “MVP đã xong”, “Đang thử kiến trúc”)",
          "users": "ai dùng, ≤ 8 từ",
          "stack": ["tối đa 8 công nghệ chính"],
          "layers": [
            {"name": "tên tầng ≤ 3 từ", "nodes": [{"name": "tên khối ≤ 4 từ", "tech": "công nghệ", "detail": "1–2 câu khối này làm gì", "path": "thư mục hoặc file chính"}]}
          ],
          "flows": [
            {"name": "tên luồng người dùng ≤ 6 từ", "steps": [{"title": "bước ≤ 5 từ", "detail": "1 câu + file xử lý"}]}
          ],
          "modules": [{"path": "thư mục cấp cao", "purpose": "≤ 12 từ"}],
          "verifyCommands": [{"name": "tên-ngắn", "command": "lệnh shell", "why": "kiểm cái gì"}],
          "risks": ["tối đa 5 điểm yếu / nợ kỹ thuật thấy được, mỗi điểm 1 câu"],
          "firstTickets": [{"title": "≤ 10 từ", "summary": "2 câu: làm gì, xong khi nào", "kind": "fix|capability|data|eval|doc"}]
        }

        Quy tắc:
        - "layers": 3–5 tầng theo thứ tự dữ liệu đi từ trái sang phải (người dùng / giao diện → xử lý → lưu trữ / dịch vụ ngoài), mỗi tầng 1–4 khối. Chỉ ghi khối CÓ THẬT trong repo.
        - "flows": 2–4 luồng quan trọng nhất, mỗi luồng 3–6 bước.
        - "verifyCommands": lệnh chạy với thư mục làm việc là một git worktree MỚI của repo (chưa cài dependency, không có container nào trỏ vào nó). KHÔNG dùng `docker compose exec` (nó chạy code của nhánh chính, không phải worktree). Nếu cần Docker thì dùng `docker run --rm -v "$PWD/…:/app/…:ro" <image đã có>`. Nếu lệnh lab đã dò được là đủ thì chép lại. Không chắc chạy được thì để mảng rỗng.
        - "firstTickets": 3–5 việc nhỏ, rõ, làm được trong một ticket.
        - Không bịa: cái gì không thấy trong repo thì bỏ qua.
        """
    }
}

/// A stored profile: what the model wrote, from which commit, at what cost.
public struct ProjectProfileRecord: Codable, Equatable, Sendable {
    public var profile: ProjectProfile
    public var commit: String
    public var provider: String
    public var model: String
    public var createdAt: String
    public var costUSD: Double

    public static let kind = "project.profile"

    public init(profile: ProjectProfile, commit: String, provider: String, model: String, createdAt: String, costUSD: Double) {
        self.profile = profile; self.commit = commit; self.provider = provider; self.model = model; self.createdAt = createdAt; self.costUSD = costUSD
    }

    public static func latest(db: LabDatabase, projectId: String) -> ProjectProfileRecord? {
        guard let last = ((try? db.records(kind: kind, projectId: projectId)) ?? []).last else { return nil }
        return try? JSONDecoder().decode(ProjectProfileRecord.self, from: Data(last.payloadJSON.utf8))
    }

    public func save(db: LabDatabase, projectId: String) throws {
        let json = String(decoding: try JSONEncoder().encode(self), as: UTF8.self)
        _ = try db.appendRecord(projectId: projectId, kind: Self.kind, payloadJSON: json)
    }
}

// MARK: - Questions about the project

public struct ProjectQA: Codable, Equatable, Sendable, Identifiable {
    public var id: String { createdAt + question }
    public var question: String
    public var answer: String
    public var provider: String
    public var model: String
    public var createdAt: String
    public var costUSD: Double

    public static let kind = "project.qa"

    public init(question: String, answer: String, provider: String, model: String, createdAt: String, costUSD: Double) {
        self.question = question; self.answer = answer; self.provider = provider; self.model = model; self.createdAt = createdAt; self.costUSD = costUSD
    }

    public static func all(db: LabDatabase, projectId: String) -> [ProjectQA] {
        ((try? db.records(kind: kind, projectId: projectId)) ?? []).compactMap { try? JSONDecoder().decode(ProjectQA.self, from: Data($0.payloadJSON.utf8)) }
    }

    public func save(db: LabDatabase, projectId: String) throws {
        _ = try db.appendRecord(projectId: projectId, kind: Self.kind, payloadJSON: String(decoding: try JSONEncoder().encode(self), as: UTF8.self))
    }

    public static func prompt(project: Project, question: String, profile: ProjectProfile?) -> String {
        """
        Bạn trả lời câu hỏi của chủ dự án về repo “\(project.name)” (chỉ đọc, không sửa gì). Tìm câu trả lời trong mã nguồn và tài liệu, đừng đoán.
        \(profile.map { "Bối cảnh: \($0.summary)" } ?? "")

        Câu hỏi: \(question)

        Cách trả lời (tiếng Việt, Markdown):
        - Dòng đầu: câu trả lời trực tiếp trong 1–2 câu.
        - Nếu là một quá trình: danh sách đánh số, mỗi bước ≤ 1 câu, kèm `đường/dẫn/file:dòng`.
        - Cuối: mục “Đọc thêm” liệt kê tối đa 4 file liên quan nhất.
        - Tổng cộng không quá 180 từ. Không tìm thấy thì nói rõ là không thấy trong repo.
        """
    }
}

// MARK: - Trying a verify command before it is saved

public struct VerifyTrialResult: Equatable, Sendable {
    public let ok: Bool
    public let exitCode: Int32
    public let seconds: Int
    /// Last lines of the output.
    public let tail: String
}

public enum VerifyTrial {
    /// Runs `command` the way a ticket would: in a NEW worktree of the default branch, then removes the worktree.
    public static func run(project: Project, command: String, paths: LabPaths, timeoutSeconds: Double = 600) -> VerifyTrialResult {
        guard let git = GitInspector.gitBinary() else { return VerifyTrialResult(ok: false, exitCode: -1, seconds: 0, tail: "Không tìm thấy git") }
        let dir = paths.worktreesDir.appendingPathComponent("trial-\(project.id)-\(Int(Date().timeIntervalSince1970))")
        defer {
            _ = try? ProcessRunner.run(executable: git, arguments: ["-C", project.repoPath, "worktree", "remove", "--force", dir.path], timeoutSeconds: 30)
            _ = try? ProcessRunner.run(executable: git, arguments: ["-C", project.repoPath, "worktree", "prune"], timeoutSeconds: 15)
        }
        do {
            try FileManager.default.createDirectory(at: dir.deletingLastPathComponent(), withIntermediateDirectories: true)
            let add = try ProcessRunner.run(executable: git, arguments: ["-C", project.repoPath, "worktree", "add", "--detach", dir.path, project.defaultBranch], timeoutSeconds: 60)
            guard add.exitCode == 0 else { return VerifyTrialResult(ok: false, exitCode: add.exitCode, seconds: 0, tail: "Không tạo được worktree thử: " + add.stderr) }
            let out = try ProcessRunner.run(executable: "/bin/sh", arguments: ["-c", command], cwd: dir.path, timeoutSeconds: timeoutSeconds)
            let text = (out.stdout + "\n" + out.stderr).trimmingCharacters(in: .whitespacesAndNewlines)
            let tail = text.components(separatedBy: .newlines).suffix(12).joined(separator: "\n")
            return VerifyTrialResult(ok: out.exitCode == 0, exitCode: out.exitCode, seconds: out.durationMs / 1000, tail: tail)
        } catch {
            return VerifyTrialResult(ok: false, exitCode: -1, seconds: 0, tail: error.localizedDescription)
        }
    }
}
