import SoulLabKit
import SwiftUI

// MARK: - «AI chuẩn bị commit» in «Git của project» (flag t5)
// The model reads what is not committed yet, splits it into commits and writes the text of each. The owner edits the text,
// moves files between commits (menu or drag), reads the diff of a file in place, then confirms: nothing is committed before that.
// Push and «Hoàn tác commit» are explicit owner actions, each behind a confirmation. «Kiểm tra push» reads git only.

struct GitChange: Identifiable, Equatable {
    let path: String
    let orig: String?
    let code: String
    var id: String { path }
    /// Paths git needs to see for this change (a rename touches the old path too).
    var pathspec: [String] { orig.map { [path, $0] } ?? [path] }
    var badge: String {
        if code == "??" { return "mới" }
        let x = code.first ?? " ", y = code.last ?? " "
        let c = y != " " ? y : x
        switch c {
        case "M": return "sửa"
        case "A": return "mới"
        case "D": return "xoá"
        case "R": return "đổi tên"
        default: return String(c)
        }
    }
    var isNew: Bool { badge == "mới" }
}

enum GitPushCheck: Equatable {
    case pushed, notPushed, noUpstream
    case unknown(String)
}

struct CommitGroup: Identifiable, Equatable {
    let id = UUID()
    var subject: String
    var body: String
    var files: [String]
    var hash: String?
    var push: GitPushCheck?
    var error: String?

    init(message: String, files: [String]) {
        let m = CommitMessage(raw: message)
        subject = m.subject
        body = m.body
        self.files = files
    }

    var message: String { CommitMessage(subject: subject, body: body).raw }
    var messageIsEmpty: Bool { CommitMessage(subject: subject, body: body).isEmpty }
}

/// git work for the commit panel: plain functions, run off the main thread.
enum GitCommitOps {
    private static let readOnlyCommands: Set<String> = ["status", "diff", "rev-parse", "merge-base", "log"]

    /// Read-only commands skip git's optional index refresh, so they never hold index.lock while a commit runs.
    static func git(_ args: [String], repo: String, env: [String: String] = [:], timeout: Double = 20) -> CommandOutput? {
        guard let bin = GitInspector.gitBinary() else { return nil }
        var env = env
        if TweakFlags.on("t26"), let sub = args.first, readOnlyCommands.contains(sub) { env["GIT_OPTIONAL_LOCKS"] = "0" }
        return try? ProcessRunner.run(executable: bin, arguments: ["-C", repo] + args, extraEnv: env, timeoutSeconds: timeout)
    }

    private static func isLockError(_ out: CommandOutput) -> Bool {
        out.exitCode != 0 && (out.stderr + out.stdout).contains("index.lock")
    }

    /// A write command; with t26 it waits a little and retries (up to 3 times) when another git process holds index.lock.
    private static func gitWrite(_ args: [String], repo: String, env: [String: String], timeout: Double) -> CommandOutput? {
        var out = git(args, repo: repo, env: env, timeout: timeout)
        guard TweakFlags.on("t26") else { return out }
        var retries = 0
        while retries < 3, let o = out, isLockError(o) {
            retries += 1
            Thread.sleep(forTimeInterval: 0.4 * Double(retries))
            out = git(args, repo: repo, env: env, timeout: timeout)
        }
        return out
    }

    private static func failureText(_ out: CommandOutput) -> String {
        let text = (out.stderr.isEmpty ? out.stdout : out.stderr).trimmingCharacters(in: .whitespacesAndNewlines)
        guard TweakFlags.on("t26"), isLockError(out) else { return text }
        return text + "\nGit đang bận hoặc còn sót file khoá index.lock (đã thử lại 3 lần). Đợi tiến trình git khác xong, hoặc xoá file khoá nếu không có git nào đang chạy, rồi bấm Commit lại."
    }

    /// ProcessRunner hides the global git config; a commit must carry the owner's own identity.
    static func ownerEnv() -> [String: String] {
        let cfg = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".gitconfig").path
        return FileManager.default.fileExists(atPath: cfg) ? ["GIT_CONFIG_GLOBAL": cfg] : [:]
    }

    /// Files not committed yet (one entry per file, untracked folders opened). Nil when git failed.
    static func changes(repo: String) -> [GitChange]? {
        guard let out = git(["status", "--porcelain=v1", "-z", "-uall"], repo: repo), out.exitCode == 0 else { return nil }
        let entries = out.stdout.components(separatedBy: "\u{0}")
        var result: [GitChange] = []
        var i = 0
        while i < entries.count {
            let e = entries[i]
            i += 1
            guard e.count >= 4 else { continue }
            let code = String(e.prefix(2))
            let path = String(e.dropFirst(3))
            var orig: String?
            if code.contains("R") || code.contains("C"), i < entries.count {
                orig = entries[i]
                i += 1
            }
            result.append(GitChange(path: path, orig: orig, code: code))
        }
        return result
    }

    /// Lines added / removed per file against HEAD; a new (untracked) file counts all its lines.
    static func stats(repo: String, changes: [GitChange]) -> [String: CommitPlanning.Stat] {
        var result = CommitPlanning.parseNumstat(git(["diff", "HEAD", "--numstat", "--no-renames"], repo: repo, timeout: 30)?.stdout ?? "")
        for c in changes where result[c.path] == nil {
            let url = URL(fileURLWithPath: repo).appendingPathComponent(c.path)
            let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
            if size > 0, size < 2_000_000, let text = try? String(contentsOf: url, encoding: .utf8) {
                result[c.path] = .init(added: CommitPlanning.lineCount(of: text), removed: 0)
            } else {
                result[c.path] = .init(added: 0, removed: 0)
            }
        }
        return result
    }

    /// The diff of one file for reading in the card, from the first hunk on.
    static func fileDiff(repo: String, change: GitChange) -> [String] {
        let out: CommandOutput?
        if change.code == "??" {
            out = git(["diff", "--no-index", "--no-color", "--", "/dev/null", change.path], repo: repo, timeout: 30)
        } else {
            out = git(["diff", "HEAD", "--no-color", "--no-renames", "--", change.path], repo: repo, timeout: 30)
        }
        let lines = (out?.stdout ?? "").components(separatedBy: .newlines)
        let body = lines.drop { !$0.hasPrefix("@@") }
        let shown = body.isEmpty ? lines.filter { !$0.isEmpty } : Array(body)
        return shown.isEmpty ? ["(không có thay đổi để hiện)"] : Array(shown.prefix(600))
    }

    static func prompt(project: Project, changes: [GitChange], repo: String, version: ProjectVersion?) -> String {
        let stat = String((git(["diff", "HEAD", "--stat"], repo: repo)?.stdout ?? "").prefix(6000))
        let diff = String((git(["diff", "HEAD"], repo: repo)?.stdout ?? "").prefix(30000))
        let recent = (git(["log", "-n", "8", "--format=%s"], repo: repo)?.stdout ?? "")
            .components(separatedBy: .newlines).filter { !$0.isEmpty }
        let list = changes.map { "\($0.code) \($0.path)" }.joined(separator: "\n")
        let shape = #"{"commits":[{"message":"subject\n\nbody","files":["path/one","path/two"]}],"version":{"bump":"none|patch|minor|major","reason":"một câu ngắn"}}"#
        return """
        You are preparing git commits for the project "\(project.name)". Do NOT run commands and do NOT edit anything: you may only read files.

        Files not committed yet (git status code, then path; "??" = new file):
        \(list)

        Diff stat against HEAD:
        \(stat.isEmpty ? "(none)" : stat)

        Diff against HEAD (cut at 30000 characters; read the files yourself for anything cut or untracked):
        \(diff.isEmpty ? "(none)" : diff)

        Recent commit subjects of this repo (match their language and style):
        \(recent.isEmpty ? "(none)" : recent.joined(separator: "\n"))

        Task: split the files above into logical commits (one purpose per commit, at most 6 commits). Every listed file goes into exactly one commit; use the paths exactly as listed (for a rename use the new path). Each commit must build on its own: a file that uses a type declared in a NEW file goes in the same commit as that new file, or in a later one. Write the commit message of each: a subject line of at most 72 characters, optionally a blank line and a short body saying why.

        Do not put a version prefix in the subjects: the owner decides that. \(CommitProposal.versionPrompt(version)) The version answer is about ALL the commits together.

        Answer with ONLY this JSON, nothing before or after it:
        \(shape)
        """
    }

    /// `[(message, files)]` from the model's answer; unknown paths dropped, a path used once.
    static func parse(_ text: String, known: [GitChange]) -> [(message: String, files: [String])] {
        guard let s = text.firstIndex(of: "{"), let e = text.lastIndex(of: "}"), s < e,
              let data = String(text[s...e]).data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let arr = obj["commits"] as? [[String: Any]] else { return [] }
        let valid = Set(known.map(\.path))
        var seen = Set<String>()
        var out: [(message: String, files: [String])] = []
        for c in arr {
            let message = (c["message"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let files = (c["files"] as? [String] ?? []).filter { valid.contains($0) && seen.insert($0).inserted }
            if !files.isEmpty { out.append((message: message, files: files)) }
        }
        return out
    }

    /// Stages and commits only the given paths. Returns the short hash, or the reason it failed.
    static func commit(repo: String, message: String, pathspec: [String]) -> (hash: String?, error: String?) {
        let env = ownerEnv()
        guard let add = gitWrite(["add", "-A", "--"] + pathspec, repo: repo, env: env, timeout: 30) else { return (nil, "Không tìm thấy lệnh git trên máy.") }
        guard add.exitCode == 0 else { return (nil, failureText(add)) }
        let m = CommitMessage(raw: message)
        var args = ["commit", "-m", m.subject]
        if !m.body.isEmpty { args += ["-m", m.body] }
        args += ["--"] + pathspec
        guard let out = gitWrite(args, repo: repo, env: env, timeout: 120) else { return (nil, "Không tìm thấy lệnh git trên máy.") }
        guard out.exitCode == 0 else { return (nil, failureText(out)) }
        let head = git(["rev-parse", "--short", "HEAD"], repo: repo)?.stdout.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return (head.isEmpty ? nil : head, head.isEmpty ? "Đã commit nhưng không đọc được mã commit." : nil)
    }

    struct VersionedCommit {
        var hash: String?
        /// The subject as committed (with the version prefix when it was added).
        var subject: String
        var versionText: String?
        var tag: String?
        var error: String?
    }

    /// One commit that may also raise the version, the way the repo states it: the subject gets «v1.9: », a version file is edited
    /// inside the commit, or a tag goes on the new commit. A file edit is put back when the commit fails.
    static func commitApplying(repo: String, subject: String, body: String, pathspec: [String],
                               version: ProjectVersion?, bump: ProjectVersion.Bump) -> VersionedCommit {
        var subject = subject
        var specs = pathspec
        var restore: (path: String, content: String)?
        let next = bump == .none ? nil : version?.next(bump)
        if let version, let next {
            switch version.source {
            case .commitSubject:
                subject = ProjectVersion.subject(subject, with: next.text)
            case .file(let name):
                let path = (repo as NSString).appendingPathComponent(name)
                guard let old = try? String(contentsOfFile: path, encoding: .utf8),
                      let updated = ProjectVersion.replacing(old: version.text, with: next.text, inFile: name, content: old),
                      (try? updated.write(toFile: path, atomically: true, encoding: .utf8)) != nil else {
                    return VersionedCommit(hash: nil, subject: subject, versionText: nil, tag: nil,
                                           error: "Không sửa được số phiên bản trong \(name) (không thấy \(version.text)). Chưa commit gì.")
                }
                restore = (path, old)
                if !specs.contains(name) { specs.append(name) }
            case .tag:
                break
            }
        }
        let r = commit(repo: repo, message: CommitMessage(subject: subject, body: body).raw, pathspec: specs)
        guard let hash = r.hash else {
            if let restore { try? restore.content.write(toFile: restore.path, atomically: true, encoding: .utf8) }
            return VersionedCommit(hash: nil, subject: subject, versionText: nil, tag: nil, error: r.error)
        }
        var tag: String?
        var error: String?
        if let version, let next, case .tag = version.source {
            let t = CommitGit.createTag(repo: repo, name: next.text, message: subject)
            if t.ok { tag = next.text } else { error = "Đã commit, nhưng không gắn được tag \(next.text): \(t.message)" }
        }
        return VersionedCommit(hash: hash, subject: subject, versionText: next?.text, tag: tag, error: error)
    }

    /// Is the commit in the upstream branch? Read from the local remote-tracking branch (no network).
    static func pushCheck(repo: String, hash: String) -> GitPushCheck {
        guard let up = git(["rev-parse", "--abbrev-ref", "--symbolic-full-name", "@{u}"], repo: repo), up.exitCode == 0 else { return .noUpstream }
        guard let out = git(["merge-base", "--is-ancestor", hash, "@{u}"], repo: repo) else { return .unknown("không chạy được git") }
        switch out.exitCode {
        case 0: return .pushed
        case 1: return .notPushed
        default: return .unknown(out.stderr.trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }

    /// A source file small enough to scan for the types it uses.
    static func readSmall(repo: String, path: String) -> String? {
        let url = URL(fileURLWithPath: repo).appendingPathComponent(path)
        let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
        guard size > 0, size < 400_000 else { return nil }
        return try? String(contentsOf: url, encoding: .utf8)
    }
}

@MainActor
final class GitCommitModel: ObservableObject {
    @Published var changes: [GitChange] = []
    @Published var groups: [CommitGroup] = []
    @Published var loaded = false
    @Published var preparing = false
    @Published var busyGroup: UUID?
    @Published var error: String?
    @Published var note: String?
    @Published var stats: [String: CommitPlanning.Stat] = [:]
    /// Commits the branch has that its upstream does not; nil without an upstream.
    @Published var ahead: Int?
    @Published var upstream: String?
    @Published var headShort = ""
    /// Per waiting commit: what it leans on that another waiting commit adds («dùng `X` khai báo ở commit 2»).
    @Published var warnings: [UUID: [String]] = [:]
    @Published var expanded: Set<UUID> = []
    /// Waiting commits the owner took out of «Commit đã chọn».
    @Published var unchecked: Set<UUID> = []
    @Published var openDiffs: Set<String> = []
    @Published var diffLines: [String: [String]] = [:]
    /// The owner edited a text or moved a file since the last split: splitting again would lose that.
    @Published var touched = false
    @Published var pushing = false
    @Published var undoing: UUID?
    /// The project's version as its repo states it, the AI's advice on raising it, and the owner's choice.
    @Published var version: ProjectVersion?
    @Published var writeMode: ProjectVersion.WriteMode = .commitSubject
    @Published var bump: ProjectVersion.Bump = .none
    @Published var aiBump: ProjectVersion.Bump?
    @Published var bumpReason = ""
    /// Version tags that are only on this machine (asked from the remote when the owner looks at push).
    @Published var unpushedTags: [String] = []
    /// «Kiểm tra push» in progress, and what the last check found.
    @Published var checkingPush = false
    @Published var pushCheckText: String?
    @Published var pushCheckGood = true
    private var repo: String?

    /// Files not in any commit that is still waiting.
    var unassigned: [GitChange] {
        let used = Set(groups.filter { $0.hash == nil }.flatMap(\.files))
        return changes.filter { !used.contains($0.path) }
    }
    var pending: [CommitGroup] { groups.filter { $0.hash == nil && !$0.files.isEmpty } }
    var committedCount: Int { groups.filter { $0.hash != nil }.count }
    var selected: [CommitGroup] { pending.filter { !unchecked.contains($0.id) } }
    /// The commit that carries the new version: the last one waiting.
    var bumpTargetId: UUID? { pending.last?.id }

    func stat(of g: CommitGroup) -> CommitPlanning.Stat {
        g.files.reduce(.init(added: 0, removed: 0)) { acc, f in
            let s = stats[f] ?? .init(added: 0, removed: 0)
            return .init(added: acc.added + s.added, removed: acc.removed + s.removed)
        }
    }

    func reload(repo: String) {
        self.repo = repo
        Task.detached(priority: .userInitiated) {
            let list = GitCommitOps.changes(repo: repo)
            await MainActor.run {
                if let list {
                    self.changes = list
                    let valid = Set(list.map(\.path))
                    for i in self.groups.indices where self.groups[i].hash == nil {
                        self.groups[i].files = self.groups[i].files.filter { valid.contains($0) }
                    }
                    self.groups.removeAll { $0.hash == nil && $0.files.isEmpty }
                }
                self.loaded = true
                self.refreshDerived()
            }
        }
    }

    /// Sizes, push state and the «commit này dùng thứ nằm ở commit khác» warnings, read off the main thread.
    func refreshDerived() {
        guard let repo else { return }
        let changes = self.changes
        let waiting = pending.map { (id: $0.id.uuidString, files: $0.files) }
        Task.detached(priority: .utility) {
            let stats = GitCommitOps.stats(repo: repo, changes: changes)
            let ahead = CommitGit.ahead(repo: repo)
            let upstream = CommitGit.upstreamDescription(repo: repo)
            let head = GitCommitOps.git(["rev-parse", "--short", "HEAD"], repo: repo)?.stdout.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let version = ProjectVersion.detect(repo: repo)
            let deps = CommitPlanning.dependencies(groups: waiting, newFiles: Set(changes.filter(\.isNew).map(\.path))) {
                GitCommitOps.readSmall(repo: repo, path: $0)
            }
            await MainActor.run {
                self.stats = stats
                self.ahead = ahead
                self.upstream = upstream
                self.headShort = head
                // The first time a version is seen the repo's own way is the default; after that the owner's choice stands.
                if self.version == nil, let version { self.writeMode = version.nativeMode }
                self.version = version
                if version == nil { self.bump = .none; self.aiBump = nil }
                self.warnings = Dictionary(uniqueKeysWithValues: deps.compactMap { key, notes in UUID(uuidString: key).map { ($0, notes) } })
            }
        }
    }

    func prepare(store: LabStore, project: Project, provider: WorkerProvider, model: String, effort: WorkerEffort) {
        guard !preparing else { return }
        if store.askApproval(project: project, models: [(provider, model)], retry: { [weak self, weak store] in
            Task { @MainActor in
                if let self, let store { self.prepare(store: store, project: project, provider: provider, model: model, effort: effort) }
            }
        }) { return }
        preparing = true
        error = nil
        note = nil
        repo = project.repoPath
        let paths = store.paths, db = store.db, repo = project.repoPath
        Task.detached(priority: .userInitiated) {
            guard let list = GitCommitOps.changes(repo: repo) else {
                await MainActor.run { self.preparing = false; self.error = "Không đọc được trạng thái git của repo." }
                return
            }
            guard !list.isEmpty else {
                await MainActor.run { self.preparing = false; self.changes = []; self.loaded = true; self.note = "Không có file nào chưa commit." }
                return
            }
            let version = ProjectVersion.detect(repo: repo)
            let result = Result {
                try WorkerAdapter.run(paths: paths, db: db, project: project, itemId: 0, role: .diagnose, provider: provider, model: model,
                                      effort: effort.rawValue, brief: GitCommitOps.prompt(project: project, changes: list, repo: repo, version: version), cwd: repo)
            }
            await MainActor.run {
                self.preparing = false
                self.changes = list
                self.loaded = true
                switch result {
                case .success(let res):
                    let parsed = GitCommitOps.parse(res.text, known: list)
                    guard res.ok, !parsed.isEmpty else {
                        self.error = "Model trả lời nhưng không có cách chia commit đọc được. Thử lại hoặc đổi model."
                        return
                    }
                    let kept = self.groups.filter { $0.hash != nil }
                    self.groups = kept + parsed.map { CommitGroup(message: $0.message, files: $0.files) }
                    self.expanded = []
                    self.unchecked = []
                    self.openDiffs = []
                    self.touched = false
                    self.version = version
                    let advice = CommitProposal.version(from: res.text)
                    self.aiBump = version == nil ? nil : advice.bump
                    self.bump = version == nil ? .none : advice.bump
                    self.bumpReason = advice.reason
                    self.note = "AI đã chia \(parsed.count) commit (\(res.costUSD.usdText)). Bấm vào một commit để sửa nội dung, rồi Commit."
                    self.refreshDerived()
                case .failure(let err):
                    self.error = err.localizedDescription
                }
            }
        }
    }

    func setSubject(_ id: UUID, _ text: String) {
        guard let i = groups.firstIndex(where: { $0.id == id }), groups[i].subject != text else { return }
        groups[i].subject = text.replacingOccurrences(of: "\n", with: " ")
        touched = true
    }

    func setBody(_ id: UUID, _ text: String) {
        guard let i = groups.firstIndex(where: { $0.id == id }), groups[i].body != text else { return }
        groups[i].body = text
        touched = true
    }

    func toggleExpanded(_ id: UUID) {
        if expanded.contains(id) { expanded.remove(id) } else { expanded.insert(id) }
    }

    func setChecked(_ id: UUID, _ on: Bool) {
        if on { unchecked.remove(id) } else { unchecked.insert(id) }
    }

    /// Opens or closes the diff of a file inside its card; reads it the first time.
    func toggleDiff(_ path: String) {
        if openDiffs.contains(path) { openDiffs.remove(path); return }
        openDiffs.insert(path)
        guard diffLines[path] == nil, let repo, let change = changes.first(where: { $0.path == path }) else { return }
        Task.detached(priority: .userInitiated) {
            let lines = GitCommitOps.fileDiff(repo: repo, change: change)
            await MainActor.run { self.diffLines[path] = lines }
        }
    }

    /// Moves a file to a waiting commit, to a new commit (`newGroup`), or out of every commit (`to` nil).
    func move(_ path: String, to target: UUID?, newGroup: Bool = false) {
        if let target, let g = groups.first(where: { $0.id == target }), g.files.contains(path), g.hash == nil { return }
        for i in groups.indices where groups[i].hash == nil { groups[i].files.removeAll { $0 == path } }
        if newGroup {
            let fresh = CommitGroup(message: "", files: [path])
            groups.append(fresh)
            expanded.insert(fresh.id)
        } else if let target, let i = groups.firstIndex(where: { $0.id == target }) {
            groups[i].files.append(path)
        }
        groups.removeAll { $0.hash == nil && $0.files.isEmpty }
        touched = true
        refreshDerived()
    }

    func commit(_ id: UUID, store: LabStore, repo: String, applyBump: Bool = false, refresh: Bool = true) async {
        guard busyGroup == nil, let g = groups.first(where: { $0.id == id }), g.hash == nil,
              !g.files.isEmpty, !g.messageIsEmpty else { return }
        busyGroup = id
        error = nil
        let specs = g.files.flatMap { path in changes.first { $0.path == path }?.pathspec ?? [path] }
        let useBump = applyBump && bump != .none && id == bumpTargetId && version != nil
        let ver = version?.writing(as: writeMode), chosen = useBump ? bump : ProjectVersion.Bump.none
        let subject = g.subject, body = g.body
        let result = await Task.detached(priority: .userInitiated) { () -> (GitCommitOps.VersionedCommit, GitPushCheck?) in
            let r = GitCommitOps.commitApplying(repo: repo, subject: subject, body: body, pathspec: specs, version: ver, bump: chosen)
            guard let hash = r.hash else { return (r, nil) }
            return (r, GitCommitOps.pushCheck(repo: repo, hash: hash))
        }.value
        busyGroup = nil
        let (r, check) = result
        if let i = groups.firstIndex(where: { $0.id == id }) {
            groups[i].hash = r.hash
            groups[i].push = check
            groups[i].error = r.error
            if r.hash != nil {
                groups[i].subject = r.subject
                expanded.remove(id)
            }
        }
        if r.hash == nil, let failure = r.error { error = "Commit lỗi: \(failure)" }
        if r.hash != nil, useBump, let text = r.versionText {
            bump = .none
            aiBump = nil
            note = "Đã nâng phiên bản lên \(text)" + (r.tag != nil ? " (tag \(text) chỉ nằm trên máy cho tới khi Push)." : ".")
            if r.tag != nil { refreshTags() }
        }
        if refresh || !TweakFlags.on("t26") {
            reload(repo: repo)
            store.refreshAll()
        }
    }

    /// The waiting commits the owner left ticked, in order; stops at the first failure.
    /// With t26 the page reloads once, after the last commit or when it stops on an error.
    func commitSelected(store: LabStore, repo: String, applyBump: Bool = false) {
        let ids = selected.filter { !$0.messageIsEmpty }.map(\.id)
        Task { @MainActor in
            for (n, id) in ids.enumerated() {
                let isLast = n == ids.count - 1
                await commit(id, store: store, repo: repo, applyBump: applyBump, refresh: TweakFlags.on("t26") ? isLast : true)
                if error != nil {
                    if TweakFlags.on("t26"), !isLast {
                        reload(repo: repo)
                        store.refreshAll()
                    }
                    break
                }
            }
        }
    }

    /// Committed? pushed? Asks git again (also after the owner pushed from a terminal).
    func recheck(store: LabStore, repo: String) {
        let hashes = groups.compactMap { g in g.hash.map { (g.id, $0) } }
        Task.detached(priority: .userInitiated) {
            let checks = hashes.map { ($0.0, GitCommitOps.pushCheck(repo: repo, hash: $0.1)) }
            await MainActor.run {
                for (id, check) in checks {
                    if let i = self.groups.firstIndex(where: { $0.id == id }) { self.groups[i].push = check }
                }
            }
        }
        reload(repo: repo)
        refreshTags()
        store.refreshAll()
    }

    /// «Kiểm tra push» with feedback: `checkingPush` drives the spinner, `pushCheckText` says what was found.
    /// Reads git only (the tag list asks the remote). Stays visible for a moment so a fast check is still seen.
    func checkPush(store: LabStore, repo: String) {
        guard !checkingPush else { return }
        checkingPush = true
        pushCheckText = nil
        let hashes = groups.compactMap { g in g.hash.map { (g.id, $0) } }
        Task.detached(priority: .userInitiated) {
            let started = Date()
            let checks = hashes.map { ($0.0, GitCommitOps.pushCheck(repo: repo, hash: $0.1)) }
            let ahead = CommitGit.ahead(repo: repo)
            let upstream = CommitGit.upstreamDescription(repo: repo)
            let tags = CommitGit.unpushedVersionTags(repo: repo)
            let wait = 0.7 - Date().timeIntervalSince(started)
            if wait > 0 { try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000)) }
            await MainActor.run {
                for (id, check) in checks {
                    if let i = self.groups.firstIndex(where: { $0.id == id }) { self.groups[i].push = check }
                }
                self.ahead = ahead
                self.upstream = upstream
                self.unpushedTags = tags
                let time = Date().formatted(date: .omitted, time: .standard)
                var good = true
                var text: String
                if let ahead, let upstream {
                    if ahead > 0 {
                        good = false
                        text = "Còn \(ahead) commit chưa push lên \(upstream)."
                    } else {
                        text = "Đã push hết: \(upstream) khớp với remote."
                    }
                } else {
                    good = false
                    text = "Nhánh này chưa có remote để so sánh."
                }
                if !tags.isEmpty {
                    good = false
                    text += " Tag chưa lên remote: \(tags.joined(separator: ", "))."
                }
                if !hashes.isEmpty {
                    let notPushed = checks.filter { $0.1 != .pushed }.count
                    if notPushed > 0 { good = false }
                    text += notPushed == 0 ? " \(hashes.count) commit vừa làm ở đây đều đã push." : " \(notPushed)/\(hashes.count) commit vừa làm ở đây chưa push."
                }
                self.pushCheckGood = good
                self.pushCheckText = "\(text) (kiểm lúc \(time))"
                self.checkingPush = false
            }
        }
        reload(repo: repo)
        store.refreshAll()
    }

    /// Version tags missing on the remote. Asks the remote, so only when the owner opens the panel or checks push.
    func refreshTags() {
        guard let repo else { return }
        Task.detached(priority: .utility) {
            let tags = CommitGit.unpushedVersionTags(repo: repo)
            await MainActor.run { self.unpushedTags = tags }
        }
    }

    /// `git push` of the current branch, after the owner confirmed.
    func push(store: LabStore, repo: String) {
        guard !pushing else { return }
        pushing = true
        error = nil
        note = nil
        if TweakFlags.on("t26") { pushCheckText = nil }
        let tags = unpushedTags
        Task.detached(priority: .userInitiated) {
            let r = CommitGit.push(repo: repo, tags: tags)
            await MainActor.run {
                self.pushing = false
                if r.ok { self.note = "Đã push \(self.upstream ?? "nhánh hiện tại")" + (tags.isEmpty ? "." : " và tag \(tags.joined(separator: ", ")).") } else { self.error = "Push lỗi: \(r.message)" }
                if r.ok, TweakFlags.on("t26") { self.checkPush(store: store, repo: repo) } else { self.recheck(store: store, repo: repo) }
            }
        }
    }

    /// Takes a commit made here back (the latest one, not on the remote); its files return to the waiting commit.
    func undo(_ id: UUID, store: LabStore, repo: String) {
        guard undoing == nil, let g = groups.first(where: { $0.id == id }), let hash = g.hash else { return }
        undoing = id
        error = nil
        Task.detached(priority: .userInitiated) {
            let r = CommitGit.undoLast(repo: repo, expectedShort: hash)
            await MainActor.run {
                self.undoing = nil
                if r.ok, let i = self.groups.firstIndex(where: { $0.id == id }) {
                    self.groups[i].hash = nil
                    self.groups[i].push = nil
                    self.groups[i].error = nil
                    self.expanded.insert(id)
                    self.note = "Đã hoàn tác commit \(hash): file về lại danh sách chưa commit."
                } else if !r.ok {
                    self.error = "Hoàn tác lỗi: \(r.message)"
                }
                self.reload(repo: repo)
                store.refreshAll()
            }
        }
    }
}

// MARK: - View

/// Tick / warning icon of the push check: pops up in place with a spring when it appears.
private struct PushCheckIcon: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let name: String
    let color: Color
    @State private var shown = false

    var body: some View {
        Image(systemName: name)
            .foregroundColor(color)
            .scaleEffect(shown || reduceMotion ? 1 : 0.2)
            .opacity(shown || reduceMotion ? 1 : 0)
            .onAppear { withAnimation(.spring(response: 0.38, dampingFraction: 0.5)) { shown = true } }
    }
}

struct GitCommitPanel: View {
    @Environment(\.colorScheme) private var scheme
    @EnvironmentObject var store: LabStore
    let project: Project
    @StateObject private var model = GitCommitModel()
    @State private var provider: WorkerProvider = .claude
    @State private var aiModel = "claude-sonnet-5-5"
    @State private var effort: WorkerEffort = .medium
    @State private var confirmPush = false
    @State private var confirmRegroup = false
    @State private var undoTarget: UUID?
    @State private var pendingCommit: PendingCommit?

    private enum PendingCommit: Equatable {
        case all
        case one(UUID)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            if let note = model.note {
                Text(note).font(.system(size: 11.5)).foregroundColor(LiquidPalette.textMuted(scheme))
            }
            if let error = model.error {
                Text(error).font(.system(size: 12)).foregroundColor(LiquidPalette.accentCoral)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let version = model.version, !model.pending.isEmpty {
                VersionBumpRow(version: version, bump: $model.bump, aiBump: model.aiBump, reason: model.bumpReason, mode: $model.writeMode,
                               effect: version.writing(as: model.writeMode).effect(of: model.bump, subject: model.pending.last?.subject ?? ""))
            }
            if !model.groups.isEmpty {
                // The list scrolls by itself, so the action bar below stays in sight however many commits there are.
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(Array(model.groups.enumerated()), id: \.element.id) { index, group in
                            if group.hash != nil { committedRow(group) } else { groupCard(group, number: index + 1) }
                        }
                        if !model.unassigned.isEmpty { unassignedBox }
                    }
                    .padding(.vertical, 2)
                }
                .frame(maxHeight: 540)
            }
            actionBar
        }
        .onAppear {
            provider = store.defaultAIProvider
            aiModel = store.defaultAIModel
            effort = store.defaultAIEffort
            model.reload(repo: project.repoPath)
            model.refreshTags()
        }
        .alert("AI chia lại các commit?", isPresented: $confirmRegroup) {
            Button("Chia lại") { startPrepare() }
            Button("Huỷ", role: .cancel) {}
        } message: {
            Text("Nội dung đã sửa và các file đã chuyển ở những commit đang chờ sẽ mất. Commit đã làm xong vẫn giữ.")
        }
        .alert("Push lên remote?", isPresented: $confirmPush) {
            Button("Push") { model.push(store: store, repo: project.repoPath) }
            Button("Huỷ", role: .cancel) {}
        } message: {
            Text("\(model.upstream ?? "Nhánh hiện tại") · \(model.ahead ?? 0) commit sẽ lên remote"
                 + (model.unpushedTags.isEmpty ? "" : ", cùng tag \(model.unpushedTags.joined(separator: ", "))") + ". Không ép (force).")
        }
        .alert("Nâng phiên bản \(model.version?.text ?? "") → \(model.version?.nextText(model.bump) ?? "")?", isPresented: Binding(get: { pendingCommit != nil }, set: { if !$0 { pendingCommit = nil } })) {
            Button("Commit và nâng phiên bản") { runPending(applyBump: true) }
            Button("Commit, giữ phiên bản") { runPending(applyBump: false) }
            Button("Huỷ", role: .cancel) { pendingCommit = nil }
        } message: {
            Text(model.version.map { $0.writing(as: model.writeMode).effect(of: model.bump, subject: model.pending.last?.subject ?? "") } ?? "")
        }
        .alert("Hoàn tác commit \(undoHash)?", isPresented: Binding(get: { undoTarget != nil }, set: { if !$0 { undoTarget = nil } })) {
            Button("Hoàn tác") { if let id = undoTarget { model.undo(id, store: store, repo: project.repoPath) }; undoTarget = nil }
            Button("Huỷ", role: .cancel) { undoTarget = nil }
        } message: {
            Text("Commit được gỡ, file giữ nguyên và trở lại danh sách chưa commit. Commit chưa lên remote nên không mất gì.")
        }
    }

    private var undoHash: String { model.groups.first { $0.id == undoTarget }?.hash ?? "" }

    /// Commit buttons go through here: a commit that carries the new version asks first.
    private func requestCommit(_ what: PendingCommit) {
        let carriesBump: Bool
        switch what {
        case .all: carriesBump = model.selected.contains { $0.id == model.bumpTargetId }
        case .one(let id): carriesBump = id == model.bumpTargetId
        }
        if model.bump != .none, model.version != nil, carriesBump { pendingCommit = what } else { run(what, applyBump: false) }
    }

    private func runPending(applyBump: Bool) {
        guard let what = pendingCommit else { return }
        pendingCommit = nil
        run(what, applyBump: applyBump)
    }

    private func run(_ what: PendingCommit, applyBump: Bool) {
        switch what {
        case .all: model.commitSelected(store: store, repo: project.repoPath, applyBump: applyBump)
        case .one(let id): Task { await model.commit(id, store: store, repo: project.repoPath, applyBump: applyBump) }
        }
    }

    private func startPrepare() {
        model.prepare(store: store, project: project, provider: provider, model: aiModel, effort: effort)
    }

    // MARK: Header and action bar

    private var header: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 2) {
                Text("COMMIT")
                    .font(.system(size: 10.5, weight: .semibold)).tracking(0.8).foregroundColor(LiquidPalette.textMuted(scheme))
                Text(summary).font(.system(size: 12)).foregroundColor(LiquidPalette.textSecondary(scheme))
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 4) {
                Text("Model chuẩn bị commit").font(.system(size: 10.5)).foregroundColor(LiquidPalette.textMuted(scheme))
                ModelPickerRow(provider: $provider, model: $aiModel, effort: $effort, providerWidth: 92, modelWidth: 170, effortWidth: 92, remember: "gitcommit")
            }
        }
    }

    private var summary: String {
        if !model.loaded { return "Đang đọc trạng thái git…" }
        if model.changes.isEmpty { return "Không còn file nào chưa commit." }
        return "\(model.changes.count) file chưa commit. AI chia thành các commit và viết sẵn nội dung; sếp sửa được trước khi commit."
    }

    private var actionBar: some View {
        let waiting = model.pending.count
        let selected = model.selected.count
        let busy = model.preparing || model.busyGroup != nil || model.undoing != nil
        let total = model.groups.count
        return HStack(spacing: 8) {
            if model.committedCount > 0, total > 0 {
                VStack(alignment: .leading, spacing: 3) {
                    Text("\(model.committedCount)/\(total) đã commit")
                        .font(.system(size: 11, weight: .medium)).foregroundColor(LiquidPalette.textSecondary(scheme))
                    ProgressView(value: Double(model.committedCount), total: Double(total))
                        .progressViewStyle(.linear).tint(LiquidPalette.accentEmerald).frame(width: 110)
                }
            }
            pushCheckResult
            Spacer(minLength: 8)
            Button {
                model.checkPush(store: store, repo: project.repoPath)
            } label: {
                HStack(spacing: 6) {
                    if model.checkingPush { ProgressView().controlSize(.small) } else { Image(systemName: "arrow.clockwise") }
                    Text(model.checkingPush ? "Đang kiểm tra…" : "Kiểm tra push")
                }
            }
            .buttonStyle(LiquidGlassButtonStyle())
            .disabled(model.checkingPush)
            .help("Hỏi lại git: các commit đã commit và đã push chưa. Không đổi gì.")
            if (model.ahead ?? 0) > 0 || !model.unpushedTags.isEmpty {
                let ahead = model.ahead ?? 0
                Button { confirmPush = true } label: {
                    HStack(spacing: 6) {
                        if model.pushing { ProgressView().controlSize(.small) } else { Image(systemName: "arrow.up.circle") }
                        Text(model.pushing ? "Đang push…" : (ahead > 0 ? "Push (\(ahead))" : "Push tag"))
                    }
                }
                .buttonStyle(LiquidGlassButtonStyle(tint: LiquidPalette.accentAmber))
                .disabled(model.pushing || busy)
                .help("Đẩy \(ahead) commit của \(model.upstream ?? "nhánh này") lên remote"
                      + (model.unpushedTags.isEmpty ? "" : ", cùng tag \(model.unpushedTags.joined(separator: ", "))") + " (hỏi xác nhận trước).")
            }
            Button {
                if model.touched, waiting > 0 { confirmRegroup = true } else { startPrepare() }
            } label: {
                HStack(spacing: 6) {
                    if model.preparing { ProgressView().controlSize(.small) } else { Image(systemName: "sparkles") }
                    Text(model.preparing ? "AI đang đọc thay đổi…" : (model.groups.contains { $0.hash == nil } ? "AI chia lại" : "AI chuẩn bị commit"))
                }
            }
            .buttonStyle(LiquidGlassButtonStyle(prominent: waiting == 0))
            .disabled(busy || model.pushing || (model.loaded && model.changes.isEmpty))
            if waiting > 1 {
                Button { requestCommit(.all) } label: {
                    Text(selected == waiting ? "Commit tất cả (\(waiting))" : "Commit đã chọn (\(selected)/\(waiting))")
                }
                .buttonStyle(LiquidGlassButtonStyle(prominent: true, tint: LiquidPalette.accentEmerald))
                .disabled(busy || selected == 0 || model.selected.allSatisfy(\.messageIsEmpty))
            }
        }
        .padding(8)
        .liquidGlassCard(cornerRadius: 10)
    }

    /// What the last «Kiểm tra push» found: green tick when everything is on the remote, amber otherwise.
    @ViewBuilder private var pushCheckResult: some View {
        if TweakFlags.on("t26") { pushCheckResultInPlace } else { pushCheckResultSliding }
    }

    /// Loading and result share one spot: they fade and scale in place, and the icon pops with a spring.
    private var pushCheckResultInPlace: some View {
        ZStack(alignment: .leading) {
            if model.checkingPush {
                HStack(spacing: 4) {
                    PulsingDot(color: LiquidPalette.accentBlue, size: 6)
                    Text("Đang hỏi git và remote…")
                        .font(.system(size: 11.5)).foregroundColor(LiquidPalette.textMuted(scheme))
                        .shimmer()
                }
                .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .leading)))
            } else if let text = model.pushCheckText {
                let color = model.pushCheckGood ? LiquidPalette.accentEmerald : LiquidPalette.accentAmber
                HStack(alignment: .top, spacing: 6) {
                    PushCheckIcon(name: model.pushCheckGood ? "checkmark.circle.fill" : "exclamationmark.triangle.fill", color: color)
                    Text(text)
                        .font(.system(size: 11.5, weight: .medium)).foregroundColor(LiquidPalette.textSecondary(scheme))
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
                .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .leading)))
            }
        }
        .animation(.easeOut(duration: 0.25), value: model.checkingPush)
        .animation(.easeOut(duration: 0.25), value: model.pushCheckText)
    }

    @ViewBuilder private var pushCheckResultSliding: some View {
        Group {
            if model.checkingPush {
                Text("Đang hỏi git và remote…")
                    .font(.system(size: 11.5)).foregroundColor(LiquidPalette.textMuted(scheme))
            } else if let text = model.pushCheckText {
                let color = model.pushCheckGood ? LiquidPalette.accentEmerald : LiquidPalette.accentAmber
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: model.pushCheckGood ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .foregroundColor(color)
                    Text(text)
                        .font(.system(size: 11.5, weight: .medium)).foregroundColor(LiquidPalette.textSecondary(scheme))
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
            }
        }
        .transition(.opacity.combined(with: .move(edge: .leading)))
        .animation(.easeOut(duration: 0.25), value: model.checkingPush)
        .animation(.easeOut(duration: 0.25), value: model.pushCheckText)
    }

    // MARK: Commit cards

    private func pill(_ text: String, _ color: Color, help: String? = nil) -> some View {
        Text(text)
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundColor(color)
            .padding(.horizontal, 7).padding(.vertical, 2)
            .background(Capsule().fill(color.opacity(0.14)))
            .help(help ?? "")
    }

    private func committedRow(_ g: CommitGroup) -> some View {
        let canUndo = g.hash == model.headShort && g.push != .pushed
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Image(systemName: "checkmark.circle.fill").foregroundColor(LiquidPalette.accentEmerald)
                Text(g.subject.isEmpty ? "(không có tiêu đề)" : g.subject)
                    .font(.system(size: 12)).foregroundColor(LiquidPalette.textSecondary(scheme)).lineLimit(1)
                if let hash = g.hash { pill(hash, LiquidPalette.accentEmerald) }
                pushPill(g.push)
                Spacer()
                if canUndo {
                    Button("Hoàn tác") { undoTarget = g.id }
                        .buttonStyle(.plain)
                        .font(.system(size: 11, weight: .medium)).foregroundColor(LiquidPalette.textMuted(scheme))
                        .disabled(model.undoing != nil || model.busyGroup != nil)
                        .pointerCursor()
                        .help("Gỡ commit này, giữ nguyên file (chỉ commit mới nhất, chưa lên remote).")
                }
            }
            if let err = g.error {
                Text(err).font(.system(size: 11.5)).foregroundColor(LiquidPalette.accentCoral).textSelection(.enabled)
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .liquidGlassCard(cornerRadius: 10)
    }

    private func groupCard(_ g: CommitGroup, number: Int) -> some View {
        let open = model.expanded.contains(g.id)
        let busy = model.busyGroup == g.id
        let stat = model.stat(of: g)
        let notes = model.warnings[g.id] ?? []
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Toggle("", isOn: Binding(get: { !model.unchecked.contains(g.id) }, set: { model.setChecked(g.id, $0) }))
                    .toggleStyle(.checkbox).labelsHidden()
                    .help("Bỏ tick thì “Commit tất cả” bỏ qua commit này.")
                HStack(spacing: 8) {
                    Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold))
                        .foregroundColor(LiquidPalette.textMuted(scheme))
                        .rotationEffect(.degrees(open ? 90 : 0))
                    Text(g.subject.isEmpty ? "(chưa có tiêu đề)" : g.subject)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundColor(g.subject.isEmpty ? LiquidPalette.textMuted(scheme) : LiquidPalette.textPrimary(scheme))
                        .lineLimit(1)
                    pill("\(g.files.count) file", LiquidPalette.textMuted(scheme))
                    if stat.added + stat.removed > 0 {
                        Text("+\(stat.added) −\(stat.removed)")
                            .font(.system(size: 10.5, weight: .semibold, design: .monospaced)).foregroundColor(LiquidPalette.textMuted(scheme))
                    }
                    if model.bump != .none, g.id == model.bumpTargetId, let next = model.version?.nextText(model.bump) {
                        pill("→ \(next)", LiquidPalette.accentBlue, help: "Commit này mang phiên bản mới nếu sếp xác nhận khi commit.")
                    }
                    if g.files.count > 8 { pill("commit lớn", LiquidPalette.accentAmber, help: "Hơn 8 file: cân nhắc tách bớt cho dễ review.") }
                    if !notes.isEmpty {
                        Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 11)).foregroundColor(LiquidPalette.accentAmber)
                            .help("Commit này có thể không build riêng được: " + notes.joined(separator: "; "))
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
                .onTapGesture { withAnimation(.easeInOut(duration: 0.15)) { model.toggleExpanded(g.id) } }
                .pointerCursor()
                Button {
                    requestCommit(.one(g.id))
                } label: {
                    HStack(spacing: 6) {
                        if busy { ProgressView().controlSize(.small) }
                        Text(busy ? "Đang commit…" : "Commit")
                    }
                }
                .buttonStyle(LiquidGlassButtonStyle(prominent: model.pending.count == 1, tint: LiquidPalette.accentEmerald))
                .disabled(g.messageIsEmpty || model.busyGroup != nil || model.preparing)
                .help(g.messageIsEmpty ? "Cần có tiêu đề commit" : "Commit \(g.files.count) file của nhóm này")
            }
            if open {
                cardBody(g, number: number, notes: notes, busy: busy)
                    .transition(.opacity)
            }
            if let err = g.error {
                Text(err).font(.system(size: 11.5)).foregroundColor(LiquidPalette.accentCoral).textSelection(.enabled)
            }
        }
        .padding(12)
        .liquidGlassCard(cornerRadius: 12)
        .dropDestination(for: String.self) { paths, _ in
            for p in paths { model.move(p, to: g.id) }
            return !paths.isEmpty
        }
    }

    private func cardBody(_ g: CommitGroup, number: Int, notes: [String], busy: Bool) -> some View {
        let tooLong = g.subject.count > CommitMessage.subjectLimit
        let bodyLines = g.body.components(separatedBy: "\n").reduce(0) { $0 + 1 + $1.count / 100 }
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                TextField("Tiêu đề commit (một dòng)", text: Binding(get: { g.subject }, set: { model.setSubject(g.id, $0) }))
                    .textFieldStyle(.plain)
                    .font(.system(size: 13, weight: .semibold))
                    .padding(.horizontal, 8).padding(.vertical, 6)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(scheme == .dark ? Color.white.opacity(0.05) : Color.black.opacity(0.04)))
                    .disabled(busy)
                Text("\(g.subject.count)/\(CommitMessage.subjectLimit)")
                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                    .foregroundColor(tooLong ? LiquidPalette.accentAmber : LiquidPalette.textMuted(scheme))
                    .help(tooLong ? "Tiêu đề dài hơn 72 ký tự sẽ bị cắt ở nhiều công cụ git." : "Giới hạn gợi ý: 72 ký tự.")
            }
            TextEditor(text: Binding(get: { g.body }, set: { model.setBody(g.id, $0) }))
                .font(.system(size: 12.5))
                .foregroundColor(LiquidPalette.textPrimary(scheme))
                .scrollContentBackground(.hidden)
                .padding(6)
                .frame(height: min(280, max(62, CGFloat(bodyLines) * 17 + 18)))
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(scheme == .dark ? Color.white.opacity(0.05) : Color.black.opacity(0.04)))
                .overlay(alignment: .topLeading) {
                    if g.body.isEmpty {
                        Text("Mô tả (không bắt buộc): vì sao đổi").font(.system(size: 12.5)).foregroundColor(LiquidPalette.textMuted(scheme))
                            .padding(.horizontal, 11).padding(.vertical, 6).allowsHitTesting(false)
                    }
                }
                .disabled(busy)
            ForEach(notes, id: \.self) { n in
                Label("Có thể không build riêng: \(n)", systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 11.5)).foregroundColor(LiquidPalette.accentAmber)
            }
            VStack(alignment: .leading, spacing: 2) {
                ForEach(g.files, id: \.self) { path in fileRow(path, in: g) }
            }
        }
    }

    // MARK: Files

    private func badgeColor(_ badge: String) -> Color {
        switch badge {
        case "mới": return LiquidPalette.accentEmerald
        case "sửa": return LiquidPalette.accentAmber
        case "xoá": return LiquidPalette.accentCoral
        default: return LiquidPalette.accentBlue
        }
    }

    private func fileLabel(_ path: String, _ change: GitChange?) -> some View {
        let name = (path as NSString).lastPathComponent
        let dir = (path as NSString).deletingLastPathComponent
        let stat = model.stats[path]
        return HStack(spacing: 8) {
            let badge = change?.badge ?? ""
            Text(badge)
                .font(.system(size: 10, weight: .semibold))
                .foregroundColor(badgeColor(badge))
                .frame(width: 50)
                .padding(.vertical, 2)
                .background(Capsule().fill(badgeColor(badge).opacity(0.14)))
            Text(name).font(.system(size: 12, weight: .semibold, design: .monospaced)).foregroundColor(LiquidPalette.textPrimary(scheme)).lineLimit(1)
            Text(dir).font(.system(size: 11, design: .monospaced)).foregroundColor(LiquidPalette.textMuted(scheme))
                .lineLimit(1).truncationMode(.head)
            Spacer(minLength: 8)
            if let stat, stat.added + stat.removed > 0 {
                Text("+\(stat.added)").font(.system(size: 10.5, weight: .bold, design: .monospaced)).foregroundColor(LiquidPalette.accentEmerald)
                Text("−\(stat.removed)").font(.system(size: 10.5, weight: .bold, design: .monospaced)).foregroundColor(LiquidPalette.accentCoral)
            }
        }
    }

    private func fileRow(_ path: String, in g: CommitGroup) -> some View {
        let change = model.changes.first { $0.path == path }
        let open = model.openDiffs.contains(path)
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                fileLabel(path, change)
                    .padding(.vertical, 3)
                    .contentShape(Rectangle())
                    .onTapGesture { withAnimation(.easeInOut(duration: 0.15)) { model.toggleDiff(path) } }
                    .draggable(path)
                    .pointerCursor()
                    .help("Bấm để xem thay đổi của file. Kéo sang thẻ commit khác để chuyển.")
                moveMenu(path)
            }
            .padding(.horizontal, 6)
            .background(RoundedRectangle(cornerRadius: 6).fill(open ? LiquidPalette.accentBlue.opacity(0.07) : Color.clear))
            if open { diffBox(path) }
        }
    }

    private func diffBox(_ path: String) -> some View {
        Group {
            if let lines = model.diffLines[path] {
                // Long lines wrap: a card is narrow, and a sideways scroll bar inside a vertical one is awkward to read.
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 1) {
                        ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                            Text(line.isEmpty ? " " : line)
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundColor(PatchDiffView.lineColor(line, scheme))
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 6)
                                .background(PatchDiffView.lineBackground(line))
                                .textSelection(.enabled)
                        }
                    }
                }
                .frame(maxHeight: 260)
                .padding(4)
                .background(RoundedRectangle(cornerRadius: 8).fill(scheme == .dark ? Color.white.opacity(0.04) : Color.black.opacity(0.03)))
            } else {
                HStack(spacing: 6) { ProgressView().controlSize(.small); Text("Đang đọc thay đổi…").font(.system(size: 11)).foregroundColor(LiquidPalette.textMuted(scheme)) }
                    .padding(6)
            }
        }
        .padding(.leading, 6)
    }

    private func moveMenu(_ path: String) -> some View {
        Menu {
            ForEach(Array(model.groups.enumerated()).filter { $0.element.hash == nil }, id: \.element.id) { index, other in
                Button("Chuyển sang commit \(index + 1)") { model.move(path, to: other.id) }
            }
            Button("Tách thành commit mới") { model.move(path, to: nil, newGroup: true) }
            Button("Bỏ khỏi commit (không commit file này)") { model.move(path, to: nil) }
        } label: {
            HStack(spacing: 3) {
                Text("Chuyển").font(.system(size: 11, weight: .medium))
                Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold))
            }
            .foregroundColor(LiquidPalette.textSecondary(scheme))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .pointerCursor()
    }

    @ViewBuilder
    private func pushPill(_ check: GitPushCheck?) -> some View {
        switch check {
        case .pushed:
            LiquidPill(text: "đã push", dotColor: LiquidPalette.accentEmerald, tint: LiquidPalette.accentEmerald)
        case .notPushed:
            LiquidPill(text: "↑ chưa push", dotColor: LiquidPalette.accentAmber, tint: LiquidPalette.accentAmber)
        case .noUpstream:
            LiquidPill(text: "nhánh chưa có remote", dotColor: LiquidPalette.accentAmber, tint: LiquidPalette.accentAmber)
        case .unknown(let why):
            LiquidPill(text: "chưa kiểm được push", dotColor: LiquidPalette.accentCoral, tint: LiquidPalette.accentCoral).help(why)
        case nil:
            EmptyView()
        }
    }

    private var unassignedBox: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("CHƯA THUỘC COMMIT NÀO (\(model.unassigned.count)) · sẽ không được commit")
                .font(.system(size: 10.5, weight: .semibold)).tracking(0.6).foregroundColor(LiquidPalette.textMuted(scheme))
            ForEach(model.unassigned) { change in
                HStack(spacing: 8) {
                    fileLabel(change.path, change)
                        .draggable(change.path)
                    Menu {
                        ForEach(Array(model.groups.enumerated()).filter { $0.element.hash == nil }, id: \.element.id) { index, other in
                            Button("Xếp vào commit \(index + 1)") { model.move(change.path, to: other.id) }
                        }
                        Button("Tạo commit mới") { model.move(change.path, to: nil, newGroup: true) }
                    } label: {
                        HStack(spacing: 3) {
                            Text("Xếp vào").font(.system(size: 11, weight: .medium))
                            Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold))
                        }
                        .foregroundColor(LiquidPalette.textSecondary(scheme))
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .pointerCursor()
                }
            }
        }
        .padding(.horizontal, 12)
    }
}
