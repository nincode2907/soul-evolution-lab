import Foundation

/// The long-lived worktree of the lab repo where every quick change is made. It is reused from one request to the next,
/// so its `.build` stays warm and a build after a small change takes seconds, not minutes.
public struct TweakWorkspace: Sendable {
    public let repo: String
    public let path: String
    public let store: TweakStore
    public let paths: LabPaths

    public init(repo: String, paths: LabPaths) {
        self.repo = repo
        self.paths = paths
        self.store = TweakStore(paths: paths)
        self.path = paths.worktreesDir.appendingPathComponent("my-lab", isDirectory: true)
            .appendingPathComponent("tweak-workspace", isDirectory: true).path
    }

    /// True for the path of this worktree, whatever the lab root (sandbox or real).
    public static func isTweakWorkspace(_ path: String) -> Bool {
        URL(fileURLWithPath: path).standardizedFileURL.path.hasSuffix("/worktrees/my-lab/tweak-workspace")
    }

    public var previewBinary: String { (path as NSString).appendingPathComponent(".build/debug/SoulEvolutionLab") }
}

public enum TweakRunner {
    @discardableResult
    public static func git(_ args: [String], cwd: String, timeout: Double = 120, env: [String: String] = [:]) -> CommandOutput {
        guard let git = GitInspector.gitBinary() else { return CommandOutput(exitCode: 127, stdout: "", stderr: "Không tìm thấy git", durationMs: 0) }
        return (try? ProcessRunner.run(executable: git, arguments: ["-C", cwd] + args,
                                       extraEnv: GitInspector.ownerGitConfigEnv().merging(env) { $1 }, timeoutSeconds: timeout))
            ?? CommandOutput(exitCode: 1, stdout: "", stderr: "git không chạy được", durationMs: 0)
    }

    static func trimmed(_ out: CommandOutput) -> String { out.stdout.trimmingCharacters(in: .whitespacesAndNewlines) }

    public static func headCommit(repo: String) -> String { trimmed(git(["rev-parse", "HEAD"], cwd: repo)) }

    public enum Failure: Error, LocalizedError {
        case step(String)
        public var errorDescription: String? { if case .step(let m) = self { return m }; return nil }
    }

    /// Puts the workspace on a fresh branch from the repo's HEAD, or back on the request's branch for another round.
    public static func prepare(_ ws: TweakWorkspace, request: TweakRequest) throws -> (branch: String, base: String) {
        let fm = FileManager.default
        if !fm.fileExists(atPath: (ws.path as NSString).appendingPathComponent(".git")) {
            try? fm.createDirectory(atPath: (ws.path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            git(["worktree", "prune"], cwd: ws.repo)
            let add = git(["worktree", "add", "--detach", ws.path, "HEAD"], cwd: ws.repo)
            guard add.exitCode == 0 else { throw Failure.step("Không tạo được bản tách của repo lab: \(add.stderr)") }
        }
        if !request.branch.isEmpty, !request.baseCommit.isEmpty,
           git(["rev-parse", "--verify", "-q", request.branch], cwd: ws.repo).exitCode == 0 {
            git(["reset", "-q", "--hard"], cwd: ws.path)
            let co = git(["checkout", "-q", request.branch], cwd: ws.path)
            guard co.exitCode == 0 else { throw Failure.step("Không mở lại được nhánh \(request.branch): \(co.stderr)") }
            return (request.branch, request.baseCommit)
        }
        let head = headCommit(repo: ws.repo)
        guard !head.isEmpty else { throw Failure.step("Repo lab chưa có commit.") }
        // The change starts from the code the owner is running: the last commit plus whatever is not committed yet.
        let base = uncommittedSources(repo: ws.repo).isEmpty ? head : try snapshot(repo: ws.repo)
        let branch = "tweak/t\(request.id)"   // per request: a refinement shares its flag, not its branch
        git(["reset", "-q", "--hard"], cwd: ws.path)
        let co = git(["checkout", "-q", "-B", branch, base], cwd: ws.path)
        guard co.exitCode == 0 else { throw Failure.step("Không tạo được nhánh \(branch): \(co.stderr)") }
        // Untracked leftovers of the previous request go; ignored files (`.build`) stay: that is the warm build.
        git(["clean", "-fdq"], cwd: ws.path)
        return (branch, base)
    }

    /// The repo's working tree as a commit on top of HEAD, made with a separate index: the repo's index, files and branch
    /// are not touched. Ignored files (`.build`, `dist`) are left out as `git add` leaves them out.
    public static func snapshot(repo: String) throws -> String {
        let index = FileManager.default.temporaryDirectory.appendingPathComponent("my-lab-snapshot-\(UUID().uuidString).index").path
        defer { try? FileManager.default.removeItem(atPath: index) }
        let env = ["GIT_INDEX_FILE": index]
        guard git(["read-tree", "HEAD"], cwd: repo, env: env).exitCode == 0,
              git(["add", "-A"], cwd: repo, timeout: 300, env: env).exitCode == 0 else {
            throw Failure.step("Không chụp được mã chưa commit của repo lab.")
        }
        let tree = trimmed(git(["write-tree"], cwd: repo, env: env))
        let commit = trimmed(git(["-c", "user.name=My Lab", "-c", "user.email=lab@localhost", "commit-tree", tree, "-p", "HEAD",
                                  "-m", "My Lab: mã đang chạy (chưa commit)"], cwd: repo))
        guard !tree.isEmpty, !commit.isEmpty else { throw Failure.step("Không chụp được mã chưa commit của repo lab.") }
        return commit
    }

    /// True when `base` is in the history of the repo's HEAD: the branch can be merged. A snapshot of uncommitted code is not,
    /// and merging it would bring that snapshot in as a commit; such a change goes in as a patch on the files instead.
    public static func isInHistory(repo: String, base: String) -> Bool {
        git(["merge-base", "--is-ancestor", base, "HEAD"], cwd: repo).exitCode == 0
    }

    /// Uncommitted files that are part of the app: sources, tests, the package.
    public static func uncommittedSources(repo: String) -> [String] {
        trimmed(git(["status", "--porcelain"], cwd: repo)).split(separator: "\n").map { String($0.dropFirst(3)) }
            .map { $0.components(separatedBy: " -> ").last ?? $0 }
            .filter { $0.hasPrefix("Sources/") || $0.hasPrefix("Tests/") || $0 == "Package.swift" }
    }

    /// Commits whatever the model changed. False when it changed nothing.
    public static func commitAll(_ ws: TweakWorkspace, message: String) -> Bool {
        git(["add", "-A"], cwd: ws.path)
        if git(["diff", "--cached", "--quiet"], cwd: ws.path).exitCode == 0 { return false }
        return git(["-c", "user.name=My Lab", "-c", "user.email=lab@localhost", "commit", "-q", "-m", message], cwd: ws.path).exitCode == 0
    }

    public static func changedFiles(_ ws: TweakWorkspace, base: String) -> [String] {
        trimmed(git(["diff", "--name-only", base, "HEAD"], cwd: ws.path)).split(separator: "\n").map(String.init)
    }

    public static func diff(_ ws: TweakWorkspace, base: String) -> String {
        git(["diff", "--stat", "-p", base, "HEAD"], cwd: ws.path).stdout
    }

    public static func swift(_ args: [String], cwd: String, log: URL, timeout: Double) -> CommandOutput {
        (try? ProcessRunner.run(executable: "/usr/bin/swift", arguments: args, cwd: cwd, timeoutSeconds: timeout, liveLogURL: log))
            ?? CommandOutput(exitCode: 127, stdout: "", stderr: "Không chạy được swift", durationMs: 0)
    }

    public static func build(_ ws: TweakWorkspace, log: URL) -> CommandOutput {
        swift(["build", "--product", "SoulEvolutionLab"], cwd: ws.path, log: log, timeout: 1200)
    }

    public static func test(_ ws: TweakWorkspace, filter: [String] = [], log: URL) -> CommandOutput {
        var args = ["test"]
        if !filter.isEmpty { args += ["--filter", filter.map { NSRegularExpression.escapedPattern(for: $0) }.joined(separator: "|")] }
        return swift(args, cwd: ws.path, log: log, timeout: 1500)
    }

    /// The kit has tests; the app target has none. Tests run when the change touches the kit or the tests.
    public static func needsTests(_ changed: [String]) -> Bool {
        changed.contains { $0.hasPrefix("Sources/SoulLabKit/") || $0.hasPrefix("Tests/") }
    }

    /// Names of the `@Test` functions a diff adds.
    public static func addedTests(diff: String) -> [String] {
        var names: [String] = []
        var sawTest = false
        for line in diff.components(separatedBy: "\n") where line.hasPrefix("+") && !line.hasPrefix("+++") {
            let body = line.dropFirst().trimmingCharacters(in: .whitespaces)
            if body.hasPrefix("@Test") {
                sawTest = true
                if let r = body.range(of: #"func\s+([A-Za-z_][A-Za-z0-9_]*)"#, options: .regularExpression) {
                    names.append(String(body[r]).replacingOccurrences(of: "func", with: "").trimmingCharacters(in: .whitespaces))
                    sawTest = false
                }
                continue
            }
            if sawTest, let r = body.range(of: #"func\s+([A-Za-z_][A-Za-z0-9_]*)"#, options: .regularExpression) {
                names.append(String(body[r]).replacingOccurrences(of: "func", with: "").trimmingCharacters(in: .whitespaces))
            }
            sawTest = false
        }
        return names
    }

    /// The new tests on the OLD source must fail (they show the bug); on the new source they already passed.
    public static func proveRepro(_ ws: TweakWorkspace, base: String, tests: [String], log: URL) -> (proved: Bool, detail: String) {
        guard !tests.isEmpty else { return (false, "Không có test mới.") }
        let back = git(["checkout", base, "--", "Sources"], cwd: ws.path)
        guard back.exitCode == 0 else { return (false, "Không lấy được mã cũ: \(back.stderr)") }
        let old = test(ws, filter: tests, log: log)
        git(["checkout", "HEAD", "--", "Sources"], cwd: ws.path)
        git(["reset", "-q"], cwd: ws.path)
        if old.exitCode != 0 {
            return (true, "Trên mã cũ: hỏng (đúng là lỗi). Trên mã mới: qua.")
        }
        return (false, "Test mới vẫn qua trên mã cũ: chưa chứng minh được nó bắt đúng lỗi.")
    }

    // MARK: Preview on a copy of the lab data

    /// A copy of the lab's data for the preview app: the database (consistent copy through sqlite), prices and flags.
    public static func makeSandbox(paths: LabPaths, folder: URL) -> URL {
        let root = folder.appendingPathComponent("root", isDirectory: true)
        let fm = FileManager.default
        try? fm.removeItem(at: root)
        try? fm.createDirectory(at: root.appendingPathComponent("tweaks"), withIntermediateDirectories: true)
        _ = try? ProcessRunner.run(executable: "/usr/bin/sqlite3", arguments: [paths.databaseURL.path, ".backup '\(root.appendingPathComponent("lab.sqlite").path)'"],
                                   timeoutSeconds: 60)
        for name in ["models.json", "config.json"] {
            try? fm.copyItem(at: paths.rootDir.appendingPathComponent(name), to: root.appendingPathComponent(name))
        }
        let store = TweakStore(paths: paths)
        try? fm.copyItem(at: store.flagsURL, to: root.appendingPathComponent("tweaks/flags.json"))
        return root
    }

    public struct PreviewTarget: Sendable {
        public var screen: String
        public var projectId: String
        public var anchors: [String]
        public init(screen: String, projectId: String, anchors: [String]) {
            self.screen = screen; self.projectId = projectId; self.anchors = anchors
        }
    }

    static func previewEnvironment(sandbox: URL, target: PreviewTarget, windowSize: String) -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        env["SOUL_LAB_ROOT"] = sandbox.path
        env["SOUL_LAB_PREVIEW"] = "1"
        env["SOUL_LAB_START"] = target.screen
        env["SOUL_LAB_PROJECT"] = target.projectId
        env["SOUL_LAB_WINDOW"] = windowSize
        return env
    }

    /// Starts the new build on the sandbox, opens the screen, lets it photograph each region and quit.
    /// Returns region id → picture path for the regions it found.
    /// Every region of a request, one launch per screen; regions still missing get a second launch with more time.
    public static func captureAll(binary: String, sandbox: URL, projectId: String, anchors: [EditAnchor], windowSize: String,
                                  folder: URL) -> (shots: [String: String], note: String) {
        var shots: [String: String] = [:]
        var unfinished = false
        for attempt in 0..<2 {
            let missing = anchors.filter { shots[$0.captureKey] == nil }
            if missing.isEmpty { break }
            for (screen, list) in Dictionary(grouping: missing, by: \.screen) {
                let target = PreviewTarget(screen: screen, projectId: projectId, anchors: list.map(\.captureKey))
                let r = capture(binary: binary, sandbox: sandbox, target: target, windowSize: windowSize,
                                outDir: folder.appendingPathComponent("after-\(screen)", isDirectory: true), timeout: attempt == 0 ? 90 : 150)
                shots.merge(r.shots) { a, _ in a }
                if !r.finished { unfinished = true }
            }
        }
        let missing = anchors.filter { shots[$0.captureKey] == nil }
        if missing.isEmpty { return (shots, "\(shots.count)/\(anchors.count) vùng") }
        let names = missing.map(\.title).joined(separator: ", ")
        if unfinished { return (shots, "bản mới không mở xong để chụp (đã thử 2 lần): \(names)") }
        return (shots, "bản mới không thấy vùng \(names) trên màn (nằm trong cửa sổ phụ hoặc bị cuộn khuất)")
    }

    public static func capture(binary: String, sandbox: URL, target: PreviewTarget, windowSize: String, outDir: URL,
                               timeout: Double = 90) -> (shots: [String: String], finished: Bool) {
        let fm = FileManager.default
        try? fm.createDirectory(at: outDir, withIntermediateDirectories: true)
        let done = outDir.appendingPathComponent("done")
        try? fm.removeItem(at: done)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: binary)
        var env = previewEnvironment(sandbox: sandbox, target: target, windowSize: windowSize)
        env["SOUL_LAB_CAPTURE"] = target.anchors.joined(separator: ",")
        env["SOUL_LAB_CAPTURE_OUT"] = outDir.path
        p.environment = env
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return ([:], false) }
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline, !fm.fileExists(atPath: done.path), p.isRunning { Thread.sleep(forTimeInterval: 0.4) }
        if p.isRunning { p.terminate() }
        let finished = fm.fileExists(atPath: done.path)
        var out: [String: String] = [:]
        for id in target.anchors {
            let file = outDir.appendingPathComponent(captureFileName(id)).path
            if fm.fileExists(atPath: file) { out[id] = file }
        }
        return (out, finished)
    }

    public static func captureFileName(_ captureKey: String) -> String {
        captureKey.replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "#", with: "-") + ".png"
    }

    /// The new build, opened for the owner to click around (on the data copy, nothing written to real repos).
    public static func openPreview(binary: String, sandbox: URL, target: PreviewTarget, windowSize: String) -> Process? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: binary)
        p.environment = previewEnvironment(sandbox: sandbox, target: target, windowSize: windowSize)
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        return (try? p.run()) != nil ? p : nil
    }

    // MARK: Apply, go back, drop

    /// Merges the request's branch into the repo's current branch. Refused when the repo has unsaved edits to the same files.
    public static func apply(repo: String, branch: String, changed: [String], message: String) -> (ok: Bool, mergeCommit: String, error: String) {
        let current = trimmed(git(["branch", "--show-current"], cwd: repo))
        guard !current.isEmpty else { return (false, "", "Repo lab không ở trên nhánh nào.") }
        let dirty = trimmed(git(["status", "--porcelain"], cwd: repo)).split(separator: "\n").map { String($0.dropFirst(3)) }
        let clash = dirty.filter { changed.contains($0) }
        if !clash.isEmpty {
            return (false, "", "Repo lab đang có sửa dở chưa commit ở: \(clash.joined(separator: ", ")). Commit hoặc cất đi rồi áp dụng lại.")
        }
        let merge = git(["-c", "user.name=My Lab", "-c", "user.email=lab@localhost", "merge", "--no-ff", "-q", branch, "-m", message], cwd: repo)
        if merge.exitCode != 0 {
            git(["merge", "--abort"], cwd: repo)
            return (false, "", "Gộp vào \(current) không được: \(String((merge.stderr.isEmpty ? merge.stdout : merge.stderr).suffix(400)))")
        }
        return (true, headCommit(repo: repo), "")
    }

    /// Marks a change that went in as a patch: `mergeCommit` = this prefix + the patch file.
    public static let patchPrefix = "patch:"

    /// Puts the change on the repo's files without committing: what «Áp dụng» does when the change was built on uncommitted code.
    /// Refused when those files moved on since and the patch no longer fits.
    public static func applyPatch(repo: String, base: String, branch: String, patchFile: URL) -> (ok: Bool, mergeCommit: String, error: String) {
        // Full blob ids: the three-way fallback below finds the files the request was built on by them.
        let patch = git(["diff", "--binary", "--full-index", base, branch], cwd: repo)
        guard patch.exitCode == 0, !patch.stdout.isEmpty else { return (false, "", "Nhánh \(branch) không có thay đổi để áp dụng.") }
        do { try patch.stdout.write(to: patchFile, atomically: true, encoding: .utf8) } catch {
            return (false, "", "Không ghi được bản vá: \(error.localizedDescription)")
        }
        let check = git(["apply", "--check", patchFile.path], cwd: repo)
        if check.exitCode != 0 {
            // The lab's code moved on since the request was built (other edits to the same files): merge three ways —
            // the code it was built on, what it changed, the code as it is now — and apply the result when nothing collides.
            let merged = threeWayPatch(repo: repo, base: base, branch: branch, patchFile: patchFile)
            guard let mergedPatch = merged.patch else {
                return (false, "", "Mã trong repo lab đã đổi từ lúc sửa và \(merged.error) Bấm “Làm lại trên mã mới” để AI sửa lại trên mã hiện tại.")
            }
            do { try mergedPatch.write(to: patchFile, atomically: true, encoding: .utf8) } catch {
                return (false, "", "Không ghi được bản vá: \(error.localizedDescription)")
            }
        }
        let out = git(["apply", patchFile.path], cwd: repo)
        guard out.exitCode == 0 else { return (false, "", String(out.stderr.suffix(400))) }
        return (true, patchPrefix + patchFile.path, "")
    }

    /// The request's patch merged onto the repo's files as they are now, as a patch from those files (so «Quay lại» can take it
    /// back with `git apply -R`). Works on a throw-away index: the repo's index, files and branches are not touched.
    /// Nil with a reason when the same lines were changed on both sides.
    static func threeWayPatch(repo: String, base: String, branch: String, patchFile: URL) -> (patch: String?, error: String) {
        let index = FileManager.default.temporaryDirectory.appendingPathComponent("my-lab-apply-\(UUID().uuidString).index").path
        defer { try? FileManager.default.removeItem(atPath: index) }
        let env = ["GIT_INDEX_FILE": index]
        let files = trimmed(git(["diff", "--name-only", base, branch], cwd: repo)).split(separator: "\n").map(String.init)
        guard !files.isEmpty, git(["read-tree", "HEAD"], cwd: repo, env: env).exitCode == 0 else { return (nil, "lab không dựng được index tạm.") }
        // The files as they are on disk now (uncommitted edits included), deleted ones removed.
        let onDisk = files.filter { FileManager.default.fileExists(atPath: (repo as NSString).appendingPathComponent($0)) }
        let gone = files.filter { !onDisk.contains($0) }
        if !onDisk.isEmpty, git(["add", "-f", "--"] + onDisk, cwd: repo, env: env).exitCode != 0 { return (nil, "lab không đọc được file hiện tại.") }
        if !gone.isEmpty { git(["rm", "-q", "--cached", "--ignore-unmatch", "--"] + gone, cwd: repo, env: env) }
        let before = trimmed(git(["write-tree"], cwd: repo, env: env))
        guard !before.isEmpty else { return (nil, "lab không dựng được index tạm.") }
        let applied = git(["apply", "--3way", "--cached", patchFile.path], cwd: repo, env: env)
        let after = applied.exitCode == 0 ? trimmed(git(["write-tree"], cwd: repo, env: env)) : ""
        guard !after.isEmpty else {
            let conflicts = trimmed(git(["diff", "--name-only", "--diff-filter=U"], cwd: repo, env: env))
                .split(separator: "\n").map { ($0 as NSString).lastPathComponent }
            let detail = conflicts.isEmpty ? String(applied.stderr.suffix(240)) : conflicts.joined(separator: ", ")
            return (nil, "trùng đúng chỗ yêu cầu này sửa (\(detail)).")
        }
        let diff = git(["diff", "--binary", "--full-index", before, after], cwd: repo)
        guard diff.exitCode == 0, !diff.stdout.isEmpty else { return (nil, "sau khi gộp không còn thay đổi nào (có thể đã áp dụng rồi).") }
        return (diff.stdout, "")
    }

    public static func revertPatch(repo: String, patchFile: String) -> (ok: Bool, error: String) {
        let check = git(["apply", "-R", "--check", patchFile], cwd: repo)
        guard check.exitCode == 0 else { return (false, "Mã đã đổi sau khi áp dụng, không gỡ bản vá được: \(String(check.stderr.suffix(300)))") }
        let out = git(["apply", "-R", patchFile], cwd: repo)
        return (out.exitCode == 0, String(out.stderr.suffix(400)))
    }

    public static func revert(repo: String, mergeCommit: String, message: String) -> (ok: Bool, error: String) {
        if mergeCommit.hasPrefix(patchPrefix) { return revertPatch(repo: repo, patchFile: String(mergeCommit.dropFirst(patchPrefix.count))) }
        // A merge (the usual «Áp dụng») is reverted against its first parent; a plain commit (the owner's «Chốt») has no -m.
        let parents = trimmed(git(["rev-list", "--parents", "-n", "1", mergeCommit], cwd: repo)).split(separator: " ").count - 1
        let out = git(["-c", "user.name=My Lab", "-c", "user.email=lab@localhost", "revert", "--no-edit"]
                      + (parents > 1 ? ["-m", "1"] : []) + [mergeCommit], cwd: repo)
        if out.exitCode != 0 {
            git(["revert", "--abort"], cwd: repo)
            return (false, String((out.stderr.isEmpty ? out.stdout : out.stderr).suffix(400)))
        }
        _ = message
        return (true, "")
    }

    /// The branch holds commits of its own after `base`.
    public static func hasCommits(_ ws: TweakWorkspace, base: String, branch: String) -> Bool {
        guard !base.isEmpty, !branch.isEmpty else { return false }
        return (Int(trimmed(git(["rev-list", "--count", "\(base)..\(branch)"], cwd: ws.repo))) ?? 0) > 0
    }

    /// A second name for a branch (the old code of «Làm lại trên mã mới», kept while the request's own branch starts again).
    public static func keepBranch(_ ws: TweakWorkspace, branch: String, as name: String) -> Bool {
        git(["branch", "-f", name, branch], cwd: ws.repo).exitCode == 0
    }

    public enum CarryResult: Equatable, Sendable {
        /// The old change went onto the new code by itself.
        case clean
        /// It went on with clashes in these files (conflict markers in them).
        case conflicts([String])
        /// It could not be put on at all (the workspace is back as it was).
        case failed(String)
    }

    /// Puts the change `base..branch` onto the code the workspace is on now (`git apply --3way`): what was edited in other lines
    /// merges by itself, the same lines edited on both sides come out as conflict markers.
    public static func carry(_ ws: TweakWorkspace, from base: String, branch: String) -> CarryResult {
        let d = git(["diff", "--binary", base, branch], cwd: ws.repo)
        guard d.exitCode == 0 else { return .failed(trimmed(d).isEmpty ? d.stderr : trimmed(d)) }
        guard !d.stdout.isEmpty else { return .failed("thay đổi cũ trống") }
        let patch = FileManager.default.temporaryDirectory.appendingPathComponent("my-lab-carry-\(UUID().uuidString).patch")
        defer { try? FileManager.default.removeItem(at: patch) }
        do { try d.stdout.write(to: patch, atomically: true, encoding: .utf8) } catch { return .failed(error.localizedDescription) }
        let r = git(["apply", "--3way", patch.path], cwd: ws.path)
        if r.exitCode == 0 { return .clean }
        let unmerged = trimmed(git(["diff", "--name-only", "--diff-filter=U"], cwd: ws.path)).split(separator: "\n").map(String.init)
        if !unmerged.isEmpty { return .conflicts(unmerged) }
        discard(ws)
        return .failed(String(r.stderr.trimmingCharacters(in: .whitespacesAndNewlines).prefix(300)))
    }

    /// A read-only checkout of a request's branch for its review, apart from the workspace (which moves on to the next request).
    public static func reviewCheckout(_ ws: TweakWorkspace, branch: String, id: Int) -> String? {
        let dir = ((ws.path as NSString).deletingLastPathComponent as NSString).appendingPathComponent("tweak-review-\(id)")
        removeCheckout(ws, dir)
        return git(["worktree", "add", "--detach", dir, branch], cwd: ws.repo).exitCode == 0 ? dir : nil
    }

    public static func removeCheckout(_ ws: TweakWorkspace, _ dir: String) {
        git(["worktree", "remove", "--force", dir], cwd: ws.repo)
        try? FileManager.default.removeItem(atPath: dir)
        git(["worktree", "prune"], cwd: ws.repo)
    }

    /// The change of a checkout since `base` (what the reviewer reads).
    public static func diff(at dir: String, base: String) -> String {
        git(["diff", "--stat", "-p", base, "HEAD"], cwd: dir).stdout
    }

    /// Throws away what is not committed in the workspace (a carry that could not be finished).
    public static func discard(_ ws: TweakWorkspace) {
        git(["reset", "-q", "--hard"], cwd: ws.path)
        git(["clean", "-fdq"], cwd: ws.path)
    }

    /// Files that still hold conflict markers.
    public static func conflictMarkers(_ ws: TweakWorkspace, files: [String]) -> [String] {
        files.filter { f in
            let text = (try? String(contentsOfFile: (ws.path as NSString).appendingPathComponent(f), encoding: .utf8)) ?? ""
            return text.components(separatedBy: "\n").contains { $0.hasPrefix("<<<<<<< ") || $0.hasPrefix(">>>>>>> ") }
        }
    }

    /// Detaches the workspace and deletes the branch of a dropped or applied request.
    /// Another request may be working in the workspace: it is only moved off the branch when it sits on it.
    public static func dropBranch(_ ws: TweakWorkspace, branch: String) {
        guard !branch.isEmpty else { return }
        if trimmed(git(["branch", "--show-current"], cwd: ws.path)) == branch {
            git(["checkout", "-q", "--detach"], cwd: ws.path)
        }
        git(["branch", "-D", branch], cwd: ws.repo)
    }

    /// The build of one request, kept in its folder: the workspace moves on to the next request, the preview must not.
    public static func keepPreviewBinary(_ ws: TweakWorkspace, folder: URL) -> String? {
        let dest = folder.appendingPathComponent("SoulEvolutionLab-preview")
        try? FileManager.default.removeItem(at: dest)
        do { try FileManager.default.copyItem(atPath: ws.previewBinary, toPath: dest.path) } catch { return nil }
        return dest.path
    }

    /// `scripts/build-app.sh`: the release app in `dist/My Lab.app`.
    /// «máy đang thiếu RAM (swap 22.7 GB)» when the machine swaps hard: a Swift build then crawls (#26 took over half an hour).
    public static func memoryNote(minSwapGB: Double = 4) -> String? {
        var usage = xsw_usage()
        var size = MemoryLayout<xsw_usage>.size
        guard sysctlbyname("vm.swapusage", &usage, &size, nil, 0) == 0 else { return nil }
        let used = Double(usage.xsu_used) / 1_073_741_824
        return used >= minSwapGB ? String(format: "máy đang thiếu RAM (swap %.1f GB): build sẽ chậm, đóng bớt app nặng (Docker, Chrome…)", used) : nil
    }

    public static func buildApp(repo: String, log: URL) -> CommandOutput {
        (try? ProcessRunner.run(executable: "/bin/sh", arguments: ["scripts/build-app.sh"], cwd: repo, timeoutSeconds: 1800, liveLogURL: log))
            ?? CommandOutput(exitCode: 127, stdout: "", stderr: "Không chạy được build-app.sh", durationMs: 0)
    }

    /// Lines of the compiler output that matter: errors first.
    public static func buildErrors(_ out: CommandOutput) -> String {
        let all = (out.stdout + "\n" + out.stderr).components(separatedBy: "\n")
        let errors = all.filter { $0.contains("error:") }
        return (errors.isEmpty ? all.suffix(60) : errors.prefix(40)).joined(separator: "\n")
    }

    /// Lines of a test run that matter: failed expectations and the summary.
    public static func testFailures(_ out: CommandOutput) -> String {
        let all = (out.stdout + "\n" + out.stderr).components(separatedBy: "\n")
        let bad = all.filter { $0.contains("failed") || $0.contains("Expectation") || $0.contains("error:") }
        return (bad.isEmpty ? all.suffix(60) : bad.suffix(60)).joined(separator: "\n")
    }
}
