import Foundation

/// What the owner fills in to start a project.
public struct BirthSpec: Equatable, Sendable {
    public var name: String
    public var idea: String
    public var kind: ProjectKind
    public var root: String
    public var createGitHub: Bool
    public var aiBootstrap: Bool
    public var provider: WorkerProvider
    public var model: String
    public var effort: String?
    /// The owner's skill the AI follows when it sets the repo up (`project-ai-bootstrap`).
    public var skillPath: String
    /// Files settled in «Phòng ý tưởng» (docs/idea.md, features.md, plan.md, ban-bac.md), written by the «Tệp nền» step.
    public var docs: [String: String] = [:]
    /// One ticket per milestone of the settled plan, created once the project is registered.
    public var tickets: [BirthTicket] = []

    public init(name: String, idea: String, kind: ProjectKind, root: String = Portfolio.defaultRoot, createGitHub: Bool = true,
                aiBootstrap: Bool = true, provider: WorkerProvider = .claude, model: String = "", effort: String? = "medium",
                skillPath: String = ProjectBirth.defaultSkillPath) {
        self.name = name; self.idea = idea; self.kind = kind; self.root = root; self.createGitHub = createGitHub
        self.aiBootstrap = aiBootstrap; self.provider = provider; self.model = model; self.effort = effort; self.skillPath = skillPath
    }

    /// Empty until the name has a letter or digit (the slug helper would otherwise fall back to a placeholder).
    public var slug: String {
        name.unicodeScalars.contains(where: CharacterSet.alphanumerics.contains) ? LabPaths.slugify(name) : ""
    }
    public var repoPath: String { (root as NSString).appendingPathComponent(slug) }
}

public enum BirthStepID: String, CaseIterable, Sendable {
    case folder, git, files, ports, docker, manifest, register, tickets, ai, commit, github
}

public struct BirthTicket: Equatable, Sendable {
    public var title: String
    public var summary: String
    public init(title: String, summary: String) { self.title = title; self.summary = summary }
}

public struct BirthStep: Equatable, Sendable, Identifiable {
    public var id: BirthStepID
    public var title: String
    public var detail: String
    public var enabled: Bool = true
    public var status: StepStatus = .pending
    public var message: String = ""
}

/// A project is born through a list of steps the owner sees before pressing «Khởi tạo»; each step ticks as it is done
/// (owner 03/12/2026). Steps are safe to run again: what already exists is kept, so «Chạy tiếp» continues after a failure.
public enum ProjectBirth {
    public static let defaultSkillPath = NSHomeDirectory() + "/.claude/skills/project-ai-bootstrap/SKILL.md"

    /// The steps for this kind of project, in the order they run.
    public static func plan(spec: BirthSpec, registry: DevHubRegistry?) -> [BirthStep] {
        let block = registry?.nextFreeBlock()
        var steps: [BirthStep] = [
            BirthStep(id: .folder, title: "Tạo thư mục", detail: spec.repoPath),
            BirthStep(id: .git, title: "Khởi tạo git", detail: "git init, nhánh main"),
            BirthStep(id: .files, title: spec.docs.isEmpty ? "Tệp nền" : "Tệp nền và bản thiết kế",
                      detail: spec.docs.isEmpty ? "README.md, .gitignore, docs/idea.md (ý tưởng của sếp), AGENTS.md khung"
                          : "README.md, .gitignore, AGENTS.md khung, " + spec.docs.keys.sorted().joined(separator: ", ")),
        ]
        if spec.kind.hasServer {
            steps.append(BirthStep(id: .ports, title: "Xin khối cổng ở Dev Hub",
                                   detail: registry == nil ? "Không đọc được projects.yml của Dev Hub: bước này sẽ lỗi"
                                       : (block.map { "Khối \($0.lowerBound)–\($0.upperBound), web ở \($0.lowerBound), tên \(spec.slug).localhost" } ?? "Không còn khối trống")))
        }
        if spec.kind == .dockerWeb {
            steps.append(BirthStep(id: .docker, title: "Docker", detail: "compose.yaml (cổng chỉ mở trên 127.0.0.1) và .env.example theo khối cổng"))
        }
        if spec.kind == .chromeExtension {
            steps.append(BirthStep(id: .manifest, title: "Manifest extension", detail: "manifest.json (Manifest V3) bản 0.1.0"))
        }
        steps.append(BirthStep(id: .register, title: "Đăng ký vào My Lab", detail: "Theo dõi sức khỏe, hồ sơ, Lab cải tiến"))
        if !spec.tickets.isEmpty {
            steps.append(BirthStep(id: .tickets, title: "Tạo \(spec.tickets.count) ticket trong Lab cải tiến", detail: "Mỗi mốc của kế hoạch là một ticket: " + spec.tickets.map(\.title).joined(separator: " · ")))
        }
        steps.append(BirthStep(id: .ai, title: "AI dựng nền theo skill của sếp",
                               detail: "\(spec.provider.displayName)/\(spec.model) làm theo \((spec.skillPath as NSString).deletingLastPathComponent.components(separatedBy: "/").last ?? "skill"): AGENTS.md, quy ước, môi trường chạy",
                               enabled: spec.aiBootstrap))
        steps.append(BirthStep(id: .commit, title: "Commit đầu tiên", detail: "git add -A && git commit"))
        steps.append(BirthStep(id: .github, title: "Nối GitHub", detail: "gh repo create \(spec.slug) --private, rồi push nhánh main", enabled: spec.createGitHub))
        return steps
    }

    /// Runs the enabled steps that are not done yet, in order; stops at the first failure.
    public static func run(spec: BirthSpec, steps initial: [BirthStep], paths: LabPaths, db: LabDatabase,
                           registryPath: String = DevHubRegistry.defaultPath,
                           onUpdate: ([BirthStep]) -> Void, onLog: @escaping (String) -> Void = { _ in }) -> [BirthStep] {
        var steps = initial
        let repo = spec.repoPath
        let fm = FileManager.default

        func sh(_ command: String, timeout: Double = 120) -> CommandOutput { ProjectOps.run(command, repoPath: repo, timeoutSeconds: timeout) }
        func write(_ rel: String, _ text: String) throws {
            let url = URL(fileURLWithPath: repo).appendingPathComponent(rel)
            guard !fm.fileExists(atPath: url.path) else { return }   // never overwrite what is there
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: url, atomically: true, encoding: .utf8)
        }
        func hubEntry() -> DevHubProject? { DevHubRegistry.load(path: registryPath)?.project(forRepo: repo) }

        for i in steps.indices {
            guard steps[i].enabled else {
                if steps[i].status == .pending { steps[i].status = .skipped; onUpdate(steps) }
                continue
            }
            if steps[i].status == .done { continue }
            steps[i].status = .running
            steps[i].message = ""
            onUpdate(steps)
            do {
                switch steps[i].id {
                case .folder:
                    guard !spec.slug.isEmpty else { throw BirthError.failed("Tên project cần ít nhất một chữ hoặc số.") }
                    try fm.createDirectory(atPath: repo, withIntermediateDirectories: true)
                    steps[i].message = repo

                case .git:
                    if !fm.fileExists(atPath: (repo as NSString).appendingPathComponent(".git")) {
                        let out = sh("git init -q -b main")
                        guard out.exitCode == 0 else { throw BirthError.failed(out.stderr) }
                    }
                    steps[i].message = "nhánh main"

                case .files:
                    try write("README.md", "# \(spec.name)\n\n\(spec.idea)\n")
                    try write(".gitignore", gitignore(for: spec.kind))
                    for (rel, text) in spec.docs.sorted(by: { $0.key < $1.key }) { try write(rel, text) }
                    try write("docs/idea.md", "# Ý tưởng ban đầu\n\n\(spec.idea)\n\nLoại project: \(spec.kind.label).\n")
                    try write("AGENTS.md", "# \(spec.name)\n\n\(spec.idea)\n\n## Git workflow\n\n- Làm trên nhánh hiện tại; chỉ commit hoặc push khi chủ sở hữu yêu cầu.\n")
                    steps[i].message = spec.docs.isEmpty ? "README.md, .gitignore, docs/idea.md, AGENTS.md" : "README.md, .gitignore, AGENTS.md, \(spec.docs.count) tệp docs"

                case .ports:
                    if let existing = hubEntry(), let b = existing.portBlock {
                        steps[i].message = "đã có khối \(b.lowerBound)–\(b.upperBound)"
                    } else {
                        guard let registry = DevHubRegistry.load(path: registryPath) else { throw BirthError.failed("Không đọc được \(registryPath).") }
                        guard let block = registry.nextFreeBlock() else { throw BirthError.failed("Dev Hub không còn khối cổng trống.") }
                        try registry.reserve(name: spec.name, id: spec.slug, path: repo, block: block, notes: "Tạo từ My Lab.",
                                             services: [DevHubService(name: "web", type: "web", localPort: block.lowerBound, hostname: "\(spec.slug).localhost")])
                        steps[i].message = "khối \(block.lowerBound)–\(block.upperBound), web \(block.lowerBound)"
                    }

                case .docker:
                    guard let port = hubEntry()?.webPort else { throw BirthError.failed("Chưa có cổng từ Dev Hub (bước “Xin khối cổng” phải xong trước).") }
                    try write("compose.yaml", composeTemplate(slug: spec.slug, port: port))
                    try write(".env.example", "# Cổng web trên máy (khối cổng của project trong Dev Hub).\nAPP_PORT=\(port)\n")
                    steps[i].message = "compose.yaml, .env.example (cổng \(port))"

                case .manifest:
                    try write("manifest.json", """
                    {
                      "manifest_version": 3,
                      "name": "\(spec.name.replacingOccurrences(of: "\"", with: "'"))",
                      "version": "0.1.0",
                      "description": "\(spec.idea.replacingOccurrences(of: "\"", with: "'").replacingOccurrences(of: "\n", with: " ").prefix(120))",
                      "action": { "default_title": "\(spec.name.replacingOccurrences(of: "\"", with: "'"))" },
                      "permissions": []
                    }

                    """)
                    steps[i].message = "manifest.json 0.1.0"

                case .register:
                    let rules = SoulEvolutionParser.discoverRuleFiles(repoPath: repo)
                    let known = try db.listProjects()
                    if !known.contains(where: { $0.id == spec.slug }) {
                        try db.upsertProject(Project(id: spec.slug, name: spec.name, repoPath: repo, defaultBranch: "main", rulesFiles: rules,
                                                     priority: known.count + 1, dataPolicy: .allowAll))
                    }
                    steps[i].message = "id \(spec.slug)"

                case .tickets:
                    let existing = try db.listItems(projectId: spec.slug)
                    var made: [String] = []
                    for t in spec.tickets where !existing.contains(where: { $0.title == t.title }) {
                        let item = try db.createItem(projectId: spec.slug, title: t.title, summary: t.summary, kind: .capability)
                        made.append("#\(item.id)")
                    }
                    steps[i].message = made.isEmpty ? "đã có đủ ticket" : made.joined(separator: ", ")

                case .ai:
                    guard let project = try db.listProjects().first(where: { $0.id == spec.slug }) else { throw BirthError.failed("Project chưa được đăng ký vào lab.") }
                    let result = try WorkerAdapter.run(paths: paths, db: db, project: project, itemId: 0, role: .implement, provider: spec.provider,
                                                       model: spec.model, effort: spec.effort, brief: aiBrief(spec: spec, hub: hubEntry(),
                                                                      env: EnvRules.birthSection(EnvRuleStore(paths: paths).load(), projectId: spec.slug)), cwd: repo,
                                                       onLogPathReady: onLog)
                    guard result.ok else { throw BirthError.failed("AI dừng với exit \(result.exitCode) (log: \(result.logPath))") }
                    steps[i].message = String(result.text.trimmingCharacters(in: .whitespacesAndNewlines).suffix(200))

                case .commit:
                    if sh("git status --porcelain").stdout.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        steps[i].message = "không có gì mới để commit"
                    } else {
                        let out = sh("git add -A && git commit -q -m \(ProjectOps.shellQuote("Khởi tạo \(spec.name)"))")
                        guard out.exitCode == 0 else { throw BirthError.failed(out.stderr.isEmpty ? out.stdout : out.stderr) }
                        steps[i].message = sh("git log -1 --format=%h").stdout.trimmingCharacters(in: .whitespacesAndNewlines)
                    }

                case .github:
                    if !sh("git remote get-url origin").stdout.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        let out = sh("git push -u origin main", timeout: 180)
                        guard out.exitCode == 0 else { throw BirthError.failed(out.stderr) }
                        steps[i].message = "đã có remote, đã push"
                    } else {
                        let out = sh("gh repo create \(ProjectOps.shellQuote(spec.slug)) --private --source . --remote origin --push", timeout: 180)
                        guard out.exitCode == 0 else { throw BirthError.failed(out.stderr.isEmpty ? "Không chạy được gh (đã cài và đăng nhập chưa?)" : out.stderr) }
                        steps[i].message = sh("git remote get-url origin").stdout.trimmingCharacters(in: .whitespacesAndNewlines)
                    }
                }
                steps[i].status = .done
                onUpdate(steps)
            } catch {
                steps[i].status = .failed
                steps[i].message = String(((error as? BirthError)?.text ?? error.localizedDescription).trimmingCharacters(in: .whitespacesAndNewlines).suffix(400))
                onUpdate(steps)
                return steps
            }
        }
        return steps
    }

    static func gitignore(for kind: ProjectKind) -> String {
        var lines = [".DS_Store", ".env", ".env.*", "!.env.example"]
        switch kind {
        case .dockerWeb, .nodeWeb, .chromeExtension: lines += ["node_modules/", "dist/", "build/", "release/", "*.tsbuildinfo"]
        case .swiftMac: lines += [".build/", "dist/", "*.xcodeproj/xcuserdata/"]
        case .python: lines += ["__pycache__/", ".venv/", "*.pyc"]
        case .staticWeb, .other: break
        }
        return lines.joined(separator: "\n") + "\n"
    }

    static func composeTemplate(slug: String, port: Int) -> String {
        """
        # \(slug): khung ban đầu do My Lab tạo. Cổng lấy từ khối của project trong Dev Hub và chỉ mở trên loopback.
        # Thêm Dockerfile (hoặc đổi `build` thành `image`) theo stack của project rồi mới `docker compose up -d`.
        name: \(slug)
        services:
          web:
            build: .
            ports:
              - "127.0.0.1:${APP_PORT:-\(port)}:${APP_PORT:-\(port)}"
            environment:
              APP_PORT: "${APP_PORT:-\(port)}"
            restart: unless-stopped

        """
    }

    /// The brief for the setup run: the owner's skill word for word, then the facts the lab already fixed.
    /// `env`: the machine's environment rules for this project (`EnvRules.birthSection`), empty when none.
    public static func aiBrief(spec: BirthSpec, hub: DevHubProject?, env: String = "") -> String {
        let skill = (try? String(contentsOfFile: spec.skillPath, encoding: .utf8)) ?? ""
        var facts = ["- Tên: \(spec.name) (id `\(spec.slug)`)", "- Thư mục: \(spec.repoPath)", "- Loại: \(spec.kind.label)"]
        if let hub, let b = hub.portBlock {
            facts.append("- Dev Hub ĐÃ cấp khối cổng \(b.lowerBound)–\(b.upperBound) cho project này (web \(hub.webPort ?? b.lowerBound)); KHÔNG xin khối khác, không sửa projects.yml.")
        }
        return """
        # Khởi tạo project mới: \(spec.name)

        Đây là một project vừa được tạo (yêu cầu bootstrap, được phép sửa file trong thư mục này). Làm theo đúng skill của chủ sở hữu ở dưới để dựng nền cho AI làm việc trong repo: AGENTS.md gọn, quy ước, môi trường chạy cục bộ. Chỉ sửa file trong thư mục project; không chạy git commit/push (lab sẽ commit); không đụng project khác.

        ## Ý tưởng của chủ sở hữu
        \(spec.idea)

        ## Việc lab đã làm xong
        \(facts.joined(separator: "\n"))
        - Đã có: git (nhánh main), README.md, .gitignore, docs/idea.md, AGENTS.md khung\(spec.kind == .dockerWeb ? ", compose.yaml, .env.example" : "")\(spec.kind == .chromeExtension ? ", manifest.json" : "").
        \(spec.docs.isEmpty ? "" : "- Bản thiết kế sếp đã chốt ở Phòng ý tưởng: \(spec.docs.keys.sorted().joined(separator: ", ")). ĐỌC TRƯỚC khi dựng nền; chọn công nghệ và quy ước theo đó. Không sửa các tệp này; chưa làm chức năng nào (mỗi mốc đã là một ticket riêng).")
        \(env.isEmpty ? "" : "\n" + env + "\n")
        ## Kết thúc
        Trả lời ngắn bằng tiếng Việt: đã tạo/sửa file nào, việc nào còn cần chủ sở hữu quyết.

        ---
        # SKILL (nguyên văn): \(spec.skillPath)

        \(skill.isEmpty ? "(Không đọc được tệp skill: hãy tự dựng AGENTS.md gọn theo ý tưởng trên.)" : skill)
        """
    }
}

public enum BirthError: Error {
    case failed(String)
    var text: String { if case .failed(let t) = self { return t }; return "" }
}
