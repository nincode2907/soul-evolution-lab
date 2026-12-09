import Foundation

public enum GitError: Error, LocalizedError {
    case binaryNotFound
    case commandFailed(String)
    case unsafeMerge(String)

    public var errorDescription: String? {
        switch self {
        case .binaryNotFound: return "Không tìm thấy lệnh git trên máy."
        case .commandFailed(let m): return "Lệnh git lỗi: \(m)"
        case .unsafeMerge(let m): return "Không thể Merge an toàn: \(m)"
        }
    }
}

public enum GitInspector {
    public static func gitBinary() -> String? {
        let candidates = ["/opt/homebrew/bin/git", "/usr/bin/git", "/usr/local/bin/git"]
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    public static func inspect(repoPath: String) -> GitStatusSnapshot {
        guard let git = gitBinary() else {
            return GitStatusSnapshot(branch: "-", headCommit: "-", aheadCount: 0, behindCount: 0, dirtyFiles: [], worktrees: [], recentCommits: [], error: "Không tìm thấy git")
        }
        guard FileManager.default.fileExists(atPath: repoPath) else {
            return GitStatusSnapshot(branch: "-", headCommit: "-", aheadCount: 0, behindCount: 0, dirtyFiles: [], worktrees: [], recentCommits: [], error: "Đường dẫn repo không tồn tại: \(repoPath)")
        }

        do {
            let statusOut = try ProcessRunner.run(executable: git, arguments: ["-C", repoPath, "status", "-sb"], timeoutSeconds: 10)
            guard statusOut.exitCode == 0 else {
                return GitStatusSnapshot(branch: "-", headCommit: "-", aheadCount: 0, behindCount: 0, dirtyFiles: [], worktrees: [], recentCommits: [], error: statusOut.stderr.trimmingCharacters(in: .whitespacesAndNewlines))
            }

            let lines = statusOut.stdout.components(separatedBy: .newlines).filter { !$0.isEmpty }
            var branch = "main"
            var ahead = 0
            var behind = 0
            var dirty: [String] = []

            if let header = lines.first, header.hasPrefix("## ") {
                let body = String(header.dropFirst(3))
                branch = body.components(separatedBy: "...").first?.components(separatedBy: " ").first ?? body
                if let range = body.range(of: #"ahead (\d+)"#, options: .regularExpression) {
                    let digits = body[range].replacingOccurrences(of: "ahead ", with: "")
                    ahead = Int(digits) ?? 0
                }
                if let range = body.range(of: #"behind (\d+)"#, options: .regularExpression) {
                    let digits = body[range].replacingOccurrences(of: "behind ", with: "")
                    behind = Int(digits) ?? 0
                }
            }
            for line in lines.dropFirst() {
                dirty.append(line)
            }

            let headOut = try ProcessRunner.run(executable: git, arguments: ["-C", repoPath, "rev-parse", "--short", "HEAD"], timeoutSeconds: 10)
            let headCommit = headOut.stdout.trimmingCharacters(in: .whitespacesAndNewlines)

            let wtOut = try ProcessRunner.run(executable: git, arguments: ["-C", repoPath, "worktree", "list", "--porcelain"], timeoutSeconds: 10)
            let worktrees = parseWorktrees(wtOut.stdout, mainRepoPath: repoPath)

            let logOut = try ProcessRunner.run(executable: git, arguments: ["-C", repoPath, "log", "-n", "8", "--format=%h%x1f%s%x1f%cr"], timeoutSeconds: 10)
            let commits: [GitCommitSummary] = logOut.stdout
                .components(separatedBy: .newlines)
                .compactMap { line in
                    let parts = line.components(separatedBy: "\u{1f}")
                    guard parts.count >= 3 else { return nil }
                    return GitCommitSummary(hash: parts[0], subject: parts[1], relativeDate: parts[2])
                }

            return GitStatusSnapshot(
                branch: branch,
                headCommit: headCommit,
                aheadCount: ahead,
                behindCount: behind,
                dirtyFiles: dirty,
                worktrees: worktrees,
                recentCommits: commits,
                error: nil
            )
        } catch {
            return GitStatusSnapshot(branch: "-", headCommit: "-", aheadCount: 0, behindCount: 0, dirtyFiles: [], worktrees: [], recentCommits: [], error: error.localizedDescription)
        }
    }

    private static let headLock = NSLock()
    private static var headCache: [String: (value: String?, at: Date)] = [:]

    /// `headCommit` remembered for a few seconds, for views that ask on every redraw. `invalidateHeadCache()` after anything that commits.
    public static func headCommitCached(repoPath: String, maxAge: TimeInterval = 3) -> String? {
        headLock.lock()
        if let hit = headCache[repoPath], Date().timeIntervalSince(hit.at) < maxAge { headLock.unlock(); return hit.value }
        headLock.unlock()
        let value = headCommit(repoPath: repoPath)
        headLock.lock(); headCache[repoPath] = (value, Date()); headLock.unlock()
        return value
    }

    public static func invalidateHeadCache() {
        headLock.lock(); headCache.removeAll(); headLock.unlock()
    }

    /// Short HEAD hash of a repo or worktree (one git call; not for a SwiftUI body: use `headCommitCached`).
    public static func headCommit(repoPath: String) -> String? {
        guard let git = gitBinary(),
              let out = try? ProcessRunner.run(executable: git, arguments: ["-C", repoPath, "rev-parse", "--short", "HEAD"], timeoutSeconds: 10),
              out.exitCode == 0 else { return nil }
        let head = out.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        return head.isEmpty ? nil : head
    }

    public static func parseWorktrees(_ porcelain: String, mainRepoPath: String) -> [WorktreeInfo] {
        var result: [WorktreeInfo] = []
        let blocks = porcelain.components(separatedBy: "\n\n").filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        let normalizedMain = URL(fileURLWithPath: mainRepoPath).standardizedFileURL.path
        for block in blocks {
            var path = ""
            var head = ""
            var branch = "(detached)"
            for line in block.components(separatedBy: .newlines) {
                if line.hasPrefix("worktree ") { path = String(line.dropFirst(9)) }
                else if line.hasPrefix("HEAD ") { head = String(line.dropFirst(5).prefix(7)) }
                else if line.hasPrefix("branch ") {
                    branch = String(line.dropFirst(7)).replacingOccurrences(of: "refs/heads/", with: "")
                }
            }
            // «Sửa My Lab» keeps its own long-lived worktree: it is not a branch for the owner to continue, merge or delete.
            if !path.isEmpty, !TweakWorkspace.isTweakWorkspace(path) {
                let isMain = URL(fileURLWithPath: path).standardizedFileURL.path == normalizedMain
                result.append(WorktreeInfo(path: path, head: head, branch: branch, isMain: isMain))
            }
        }
        return result
    }

    public static func createWorktree(repoPath: String, worktreeURL: URL, branchName: String, baseRef: String) throws {
        guard let git = gitBinary() else { throw GitError.binaryNotFound }
        try FileManager.default.createDirectory(at: worktreeURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let out = try ProcessRunner.run(
            executable: git,
            arguments: ["-C", repoPath, "worktree", "add", worktreeURL.path, "-b", branchName, baseRef],
            timeoutSeconds: 30
        )
        guard out.exitCode == 0 else {
            throw GitError.commandFailed(out.stderr.isEmpty ? out.stdout : out.stderr)
        }
    }

    public static func diffSummary(worktreePath: String, baseRef: String) throws -> (stat: String, patch: String, changedFiles: [String]) {
        guard let git = gitBinary() else { throw GitError.binaryNotFound }
        let statOut = try ProcessRunner.run(executable: git, arguments: ["-C", worktreePath, "diff", "--stat", "\(baseRef)...HEAD"], timeoutSeconds: 15)
        let patchOut = try ProcessRunner.run(executable: git, arguments: ["-C", worktreePath, "diff", "\(baseRef)...HEAD"], timeoutSeconds: 15)
        let namesOut = try ProcessRunner.run(executable: git, arguments: ["-C", worktreePath, "diff", "--name-only", "\(baseRef)...HEAD"], timeoutSeconds: 15)
        let files = namesOut.stdout.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        return (statOut.stdout.trimmingCharacters(in: .whitespacesAndNewlines), patchOut.stdout, files)
    }

    /// Safe `--no-ff` merge into default branch. Never pushes; aborts if dirty files in main overlap with branch diff.
    public static func safeMerge(repoPath: String, branchName: String, worktreePath: String?, expectedBranch: String? = nil, message: String? = nil) throws -> String {
        guard let git = gitBinary() else { throw GitError.binaryNotFound }
        let status = inspect(repoPath: repoPath)
        // `git merge` merges into whatever is checked out: refuse unless the repo is on the project's default branch.
        if let expectedBranch, status.branch != expectedBranch {
            throw GitError.unsafeMerge("Repo chính đang ở nhánh `\(status.branch)`, không phải `\(expectedBranch)`.")
        }
        let dirtyPaths = Set(status.dirtyFiles.map { line -> String in
            let trimmed = line.dropFirst(3)
            return String(trimmed).trimmingCharacters(in: .whitespaces)
        })

        let branchFilesOut = try ProcessRunner.run(executable: git, arguments: ["-C", repoPath, "diff", "--name-only", "HEAD...\(branchName)"], timeoutSeconds: 15)
        let branchFiles = Set(branchFilesOut.stdout.components(separatedBy: .newlines).filter { !$0.isEmpty })
        let conflicts = dirtyPaths.intersection(branchFiles)
        if !conflicts.isEmpty {
            throw GitError.unsafeMerge("Trùng file sếp đang sửa dở trên main: \(conflicts.sorted().joined(separator: ", "))")
        }

        let mergeOut = try ProcessRunner.run(
            executable: git,
            arguments: ["-C", repoPath, "merge", "--no-ff", branchName] + Self.mergeMessageArguments(message ?? "Merge \(branchName) via Soul Evolution Lab"),
            // ProcessRunner hides the global git config; the merge commit must carry the owner's own identity.
            extraEnv: Self.ownerGitConfigEnv(),
            timeoutSeconds: 30
        )
        guard mergeOut.exitCode == 0 else {
            _ = try? ProcessRunner.run(executable: git, arguments: ["-C", repoPath, "merge", "--abort"], timeoutSeconds: 10)
            throw GitError.commandFailed(mergeOut.stderr.isEmpty ? mergeOut.stdout : mergeOut.stderr)
        }

        let headOut = try ProcessRunner.run(executable: git, arguments: ["-C", repoPath, "rev-parse", "--short", "HEAD"], timeoutSeconds: 10)
        if let worktreePath {
            _ = try? removeWorktree(repoPath: repoPath, worktreePath: worktreePath, branchName: branchName)
        }
        return headOut.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Commits what a worker left uncommitted in its worktree (owner 02/12/2026: a headless worker may not be allowed to run git,
    /// so the lab commits for it). Files git ignores (the temporary `eval/lab-expect-*` suites) stay out. Nil when nothing was left.
    public static func commitPending(worktreePath: String, message: String) throws -> (commit: String, files: Int)? {
        guard let git = gitBinary() else { throw GitError.binaryNotFound }
        let st = try ProcessRunner.run(executable: git, arguments: ["-C", worktreePath, "status", "--porcelain"], timeoutSeconds: 15)
        let files = st.stdout.components(separatedBy: .newlines).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        guard !files.isEmpty else { return nil }
        let add = try ProcessRunner.run(executable: git, arguments: ["-C", worktreePath, "add", "-A"], timeoutSeconds: 30)
        guard add.exitCode == 0 else { throw GitError.commandFailed(add.stderr.isEmpty ? add.stdout : add.stderr) }
        let commit = try ProcessRunner.run(executable: git, arguments: ["-C", worktreePath, "commit"] + mergeMessageArguments(message),
                                           extraEnv: ownerGitConfigEnv(), timeoutSeconds: 120)
        guard commit.exitCode == 0 else { throw GitError.commandFailed((commit.stderr.isEmpty ? commit.stdout : commit.stderr).trimmingCharacters(in: .whitespacesAndNewlines)) }
        let head = try ProcessRunner.run(executable: git, arguments: ["-C", worktreePath, "rev-parse", "--short", "HEAD"], timeoutSeconds: 10)
        return (head.stdout.trimmingCharacters(in: .whitespacesAndNewlines), files.count)
    }

    static func ownerGitConfigEnv() -> [String: String] {
        let cfg = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".gitconfig").path
        return FileManager.default.fileExists(atPath: cfg) ? ["GIT_CONFIG_GLOBAL": cfg] : [:]
    }

    /// `-m subject [-m body]`: the first line is the subject, the rest the body (before → after numbers).
    static func mergeMessageArguments(_ message: String) -> [String] {
        let parts = message.components(separatedBy: "\n\n")
        var args = ["-m", parts[0]]
        let body = parts.dropFirst().joined(separator: "\n\n").trimmingCharacters(in: .whitespacesAndNewlines)
        if !body.isEmpty { args += ["-m", body] }
        return args
    }

    /// Short commit of a ref (`main`) in a repo or worktree.
    public static func refCommit(repoPath: String, ref: String) -> String? {
        guard let git = gitBinary(),
              let out = try? ProcessRunner.run(executable: git, arguments: ["-C", repoPath, "rev-parse", "--short", ref], timeoutSeconds: 10),
              out.exitCode == 0 else { return nil }
        let v = out.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        return v.isEmpty ? nil : v
    }

    /// How many commits `ref` has that `HEAD` of the worktree lacks (main moved on since the item branched).
    public static func commitsBehind(worktreePath: String, ref: String) -> Int {
        guard let git = gitBinary(),
              let out = try? ProcessRunner.run(executable: git, arguments: ["-C", worktreePath, "rev-list", "--count", "HEAD..\(ref)"], timeoutSeconds: 10),
              out.exitCode == 0 else { return 0 }
        return Int(out.stdout.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
    }

    /// Brings `ref` (main) into the worktree's branch so the item is measured against the current main again.
    /// Fast-forwards when possible; otherwise a merge commit (the repo's own history does the same: «Merge main into the … branch»).
    public static func mergeRefIntoWorktree(worktreePath: String, ref: String) throws -> String {
        guard let git = gitBinary() else { throw GitError.binaryNotFound }
        let dirty = try ProcessRunner.run(executable: git, arguments: ["-C", worktreePath, "status", "--porcelain"], timeoutSeconds: 10)
        guard dirty.stdout.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw GitError.unsafeMerge("Worktree còn thay đổi chưa commit; commit hoặc bỏ trước khi kéo main vào.")
        }
        let out = try ProcessRunner.run(executable: git, arguments: ["-C", worktreePath, "-c", "user.name=Soul Evolution Lab", "-c", "user.email=lab@localhost", "merge", "--no-edit", ref], timeoutSeconds: 60)
        guard out.exitCode == 0 else {
            _ = try? ProcessRunner.run(executable: git, arguments: ["-C", worktreePath, "merge", "--abort"], timeoutSeconds: 10)
            throw GitError.commandFailed(out.stderr.isEmpty ? out.stdout : out.stderr)
        }
        return headCommit(repoPath: worktreePath) ?? "-"
    }

    public static func removeWorktree(repoPath: String, worktreePath: String, branchName: String?) throws {
        guard let git = gitBinary() else { throw GitError.binaryNotFound }
        _ = try ProcessRunner.run(executable: git, arguments: ["-C", repoPath, "worktree", "remove", "--force", worktreePath], timeoutSeconds: 20)
        if let branchName {
            _ = try ProcessRunner.run(executable: git, arguments: ["-C", repoPath, "branch", "-D", branchName], timeoutSeconds: 15)
        }
    }

    public static func openInVSCode(path: String) {
        _ = try? ProcessRunner.run(executable: "/usr/bin/open", arguments: ["-a", "Visual Studio Code", path], timeoutSeconds: 5)
    }

    public static func openInTerminal(path: String) {
        _ = try? ProcessRunner.run(executable: "/usr/bin/open", arguments: ["-a", "Terminal", path], timeoutSeconds: 5)
    }
}
