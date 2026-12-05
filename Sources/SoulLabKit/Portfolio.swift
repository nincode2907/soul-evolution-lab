import Foundation

/// What a project is made of: decides which birth steps, run commands and release recipe the lab proposes.
public enum ProjectKind: String, Codable, CaseIterable, Sendable, Identifiable {
    case dockerWeb = "docker_web"
    case nodeWeb = "node_web"
    case chromeExtension = "chrome_extension"
    case swiftMac = "swift_mac"
    case python
    case staticWeb = "static_web"
    case other

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .dockerWeb: return "Web chạy Docker"
        case .nodeWeb: return "Web Node"
        case .chromeExtension: return "Extension Chrome"
        case .swiftMac: return "App macOS (Swift)"
        case .python: return "Python"
        case .staticWeb: return "Web tĩnh"
        case .other: return "Khác"
        }
    }

    public var icon: String {
        switch self {
        case .dockerWeb: return "shippingbox"
        case .nodeWeb: return "globe"
        case .chromeExtension: return "puzzlepiece.extension"
        case .swiftMac: return "macwindow"
        case .python: return "chevron.left.forwardslash.chevron.right"
        case .staticWeb: return "doc.richtext"
        case .other: return "folder"
        }
    }

    /// Listens on a port: gets a Dev Hub block.
    public var hasServer: Bool { self == .dockerWeb || self == .nodeWeb || self == .python }

    public static func detect(repoPath: String, fileManager fm: FileManager = .default) -> ProjectKind {
        func has(_ rel: String) -> Bool { fm.fileExists(atPath: (repoPath as NSString).appendingPathComponent(rel)) }
        if composeFile(repoPath: repoPath, fileManager: fm) != nil { return .dockerWeb }
        if has("Package.swift") { return .swiftMac }
        // A browser extension: a manifest that declares `manifest_version` (a PWA manifest does not).
        for rel in ["manifest.json", "src/manifest.json", "public/manifest.json", "extension/manifest.json"] where has(rel) {
            let text = (try? String(contentsOfFile: (repoPath as NSString).appendingPathComponent(rel), encoding: .utf8)) ?? ""
            if text.contains("\"manifest_version\"") { return .chromeExtension }
        }
        if has("package.json") { return .nodeWeb }
        if has("pyproject.toml") || has("requirements.txt") { return .python }
        if has("index.html") { return .staticWeb }
        return .other
    }

    public static func composeFile(repoPath: String, fileManager fm: FileManager = .default) -> String? {
        ["docker-compose.yml", "compose.yaml", "compose.yml", "docker-compose.yaml"].first {
            fm.fileExists(atPath: (repoPath as NSString).appendingPathComponent($0))
        }
    }
}

/// Where a project is in its life. Derived from git activity; «archived» is the owner's own mark.
public enum LifecycleStage: String, Codable, Sendable {
    case newborn, building, dormant, archived

    public var label: String {
        switch self {
        case .newborn: return "Mới sinh"
        case .building: return "Đang phát triển"
        case .dormant: return "Ngủ đông"
        case .archived: return "Lưu trữ"
        }
    }

    public static let dormantAfterDays = 30

    public static func derive(lastCommit: Date?, commitCount: Int, archived: Bool, now: Date = Date()) -> LifecycleStage {
        if archived { return .archived }
        guard let lastCommit else { return .newborn }
        if now.timeIntervalSince(lastCommit) > Double(dormantAfterDays) * 86_400 { return .dormant }
        return commitCount <= 3 ? .newborn : .building
    }
}

/// One folder of the owner's workspace as the «Nhà» screen shows it.
public struct PortfolioEntry: Equatable, Sendable, Identifiable {
    public var path: String
    public var name: String
    public var kind: ProjectKind
    public var hasGit: Bool
    public var branch: String
    public var lastCommit: Date?
    public var commitCount: Int
    public var dirtyFiles: Int
    public var unpushed: Int
    public var remote: String
    public var devHub: DevHubProject?
    /// Id of the lab project that follows this repo, if any.
    public var labProjectId: String?
    public var stage: LifecycleStage

    public var id: String { path }
    public var folderName: String { (path as NSString).lastPathComponent }
}

public enum Portfolio {
    public static let defaultRoot = NSHomeDirectory() + "/Desktop/workspace/personal"
    /// Folders that are other people's code or not projects.
    public static let defaultIgnored: Set<String> = ["JARVIS", "node_modules"]

    static let manifests = ["package.json", "composer.json", "Package.swift", "pyproject.toml", "requirements.txt", "manifest.json",
                            "docker-compose.yml", "compose.yaml", "compose.yml", "index.html", "AGENTS.md"]

    /// Project folders under `root`: a folder with `.git` or a manifest; a plain folder of projects is opened one level
    /// (`tdtu-gpa/tdtu-admin`). Git worktrees of another repo (`.git` is a file) are not projects of their own.
    public static func findRepos(root: String, ignored: Set<String> = defaultIgnored, fileManager fm: FileManager = .default) -> [String] {
        func children(_ dir: String) -> [String] {
            ((try? fm.contentsOfDirectory(atPath: dir)) ?? []).sorted { $0.lowercased() < $1.lowercased() }
                .filter { !$0.hasPrefix(".") && !ignored.contains($0) }
                .map { (dir as NSString).appendingPathComponent($0) }
                .filter { var d: ObjCBool = false; return fm.fileExists(atPath: $0, isDirectory: &d) && d.boolValue }
        }
        func gitKind(_ dir: String) -> (repo: Bool, worktree: Bool) {
            var d: ObjCBool = false
            let exists = fm.fileExists(atPath: (dir as NSString).appendingPathComponent(".git"), isDirectory: &d)
            return (exists && d.boolValue, exists && !d.boolValue)
        }
        func isProject(_ dir: String) -> Bool {
            gitKind(dir).repo || manifests.contains { fm.fileExists(atPath: (dir as NSString).appendingPathComponent($0)) }
        }
        var out: [String] = []
        for dir in children(root) {
            if gitKind(dir).worktree { continue }
            if gitKind(dir).repo { out.append(dir); continue }
            if isProject(dir) { out.append(dir); continue }
            // A plain folder that groups projects (`tdtu-gpa/`, `tools-local/`): its project folders, with or without git.
            out.append(contentsOf: children(dir).filter { !gitKind($0).worktree && isProject($0) })
        }
        return out
    }

    /// Reads git and the registries for every repo. Runs `git` a few times per repo: call it off the main thread.
    public static func scan(root: String = defaultRoot, registry: DevHubRegistry?, labProjects: [Project], archived: Set<String> = [],
                            ignored: Set<String> = defaultIgnored, now: Date = Date()) -> [PortfolioEntry] {
        findRepos(root: root, ignored: ignored).map {
            entry(path: $0, registry: registry, labProjects: labProjects, archived: archived, now: now)
        }
    }

    /// One repo of the portfolio: the «Nhà» screen reads them one by one and shows each as soon as it is known.
    public static func entry(path: String, registry: DevHubRegistry?, labProjects: [Project], archived: Set<String> = [], now: Date = Date()) -> PortfolioEntry {
        let git = gitFacts(repoPath: path)
        let hub = registry?.project(forRepo: path)
        let lab = labProjects.first { ($0.repoPath as NSString).standardizingPath == (path as NSString).standardizingPath }
        return PortfolioEntry(
            path: path, name: lab?.name ?? hub?.name ?? (path as NSString).lastPathComponent,
            kind: ProjectKind.detect(repoPath: path), hasGit: git.hasGit, branch: git.branch, lastCommit: git.lastCommit,
            commitCount: git.commitCount, dirtyFiles: git.dirty, unpushed: git.unpushed, remote: git.remote, devHub: hub,
            labProjectId: lab?.id,
            stage: LifecycleStage.derive(lastCommit: git.lastCommit, commitCount: git.commitCount, archived: archived.contains(path), now: now)
        )
    }

    struct GitFacts { var hasGit = false; var branch = ""; var lastCommit: Date?; var commitCount = 0; var dirty = 0; var unpushed = 0; var remote = "" }

    static func gitFacts(repoPath: String) -> GitFacts {
        var f = GitFacts()
        guard FileManager.default.fileExists(atPath: (repoPath as NSString).appendingPathComponent(".git")), let git = GitInspector.gitBinary() else { return f }
        f.hasGit = true
        func run(_ args: [String]) -> String {
            ((try? ProcessRunner.run(executable: git, arguments: args, cwd: repoPath, timeoutSeconds: 15))?.stdout ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        }
        f.branch = run(["branch", "--show-current"])
        if let ts = Double(run(["log", "-1", "--format=%ct"])) { f.lastCommit = Date(timeIntervalSince1970: ts) }
        f.commitCount = Int(run(["rev-list", "--count", "HEAD"])) ?? 0
        f.dirty = run(["status", "--porcelain"]).split(separator: "\n").count
        f.remote = run(["remote", "get-url", "origin"])
        if !f.remote.isEmpty { f.unpushed = Int(run(["rev-list", "--count", "@{upstream}..HEAD"])) ?? 0 }
        return f
    }
}

/// One thing worth the owner's attention today, from facts only (no model call).
public struct TodaySuggestion: Equatable, Sendable, Identifiable {
    public enum Level: Int, Sendable { case act = 0, tidy = 1, info = 2 }
    public var id: String
    public var level: Level
    public var title: String
    public var detail: String
    /// Repo the suggestion is about.
    public var path: String
    public var labProjectId: String?
}

public enum TodayAdvisor {
    /// Ordered: decisions waiting for the owner, then risks (work not saved or not pushed), then housekeeping.
    public static func suggestions(entries: [PortfolioEntry], waitingByProject: [String: Int], running: [String: Bool], now: Date = Date()) -> [TodaySuggestion] {
        var out: [TodaySuggestion] = []
        for e in entries where e.stage != .archived {
            func add(_ key: String, _ level: TodaySuggestion.Level, _ title: String, _ detail: String) {
                out.append(TodaySuggestion(id: "\(key):\(e.path)", level: level, title: title, detail: detail, path: e.path, labProjectId: e.labProjectId))
            }
            if let id = e.labProjectId, let n = waitingByProject[id], n > 0 {
                add("waiting", .act, "\(e.name): \(n) ticket chờ sếp quyết", "Kế hoạch hoặc kết quả đang chờ duyệt trong Lab cải tiến.")
            }
            if !e.hasGit {
                add("nogit", .tidy, "\(e.name): chưa có git", "Mã chưa được lưu lịch sử; khởi tạo git để không mất việc.")
                continue
            }
            if e.dirtyFiles >= 10 {
                add("dirty", .act, "\(e.name): \(e.dirtyFiles) file chưa commit", "Nhiều thay đổi chưa lưu vào git trên nhánh \(e.branch).")
            }
            if e.remote.isEmpty {
                add("noremote", .tidy, "\(e.name): chưa nối remote", "Repo chỉ nằm trên máy này; nối GitHub để có bản sao.")
            } else if e.unpushed >= 5 {
                add("unpushed", .tidy, "\(e.name): \(e.unpushed) commit chưa push", "Bản trên GitHub đang cũ hơn máy này.")
            }
            if e.kind.hasServer, e.devHub == nil, e.stage != .dormant {
                add("noport", .tidy, "\(e.name): chưa có khối cổng trong Dev Hub", "Project có server nhưng chưa đăng ký cổng; dễ đụng cổng project khác.")
            }
            if e.stage == .dormant, running[e.path] == true {
                let days = e.lastCommit.map { Int(now.timeIntervalSince($0) / 86_400) } ?? 0
                add("idle", .tidy, "\(e.name): im \(days) ngày nhưng vẫn đang chạy", "Cho ngủ đông (tắt service) để nhẹ máy; dữ liệu giữ nguyên.")
            }
            if e.labProjectId == nil, e.stage == .building {
                add("untracked", .info, "\(e.name): đang phát triển nhưng lab chưa theo dõi", "Bấm “Theo dõi” để có sức khỏe, hồ sơ và Lab cải tiến.")
            }
        }
        return out.sorted { ($0.level.rawValue, $0.title) < ($1.level.rawValue, $1.title) }
    }
}
