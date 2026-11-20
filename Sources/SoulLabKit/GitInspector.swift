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
            if !path.isEmpty {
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
    public static func safeMerge(repoPath: String, branchName: String, worktreePath: String?) throws -> String {
        guard let git = gitBinary() else { throw GitError.binaryNotFound }
        let status = inspect(repoPath: repoPath)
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
            arguments: ["-C", repoPath, "merge", "--no-ff", branchName, "-m", "Merge \(branchName) via Soul Evolution Lab"],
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
