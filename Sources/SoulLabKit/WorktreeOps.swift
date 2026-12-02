import Foundation

// MARK: - Worktrees of a project: what each one holds and what is left to decide

/// One worktree read from git: merged or not, commits of its own, uncommitted files, last commit.
public struct WorktreeState: Identifiable, Equatable, Sendable {
    public let path: String
    public let branch: String
    public let head: String
    public let isMain: Bool
    /// Every commit of the branch is in the default branch.
    public let merged: Bool
    /// Commits of the branch not in the default branch / commits of the default branch not in the branch.
    public let ahead: Int
    public let behind: Int
    public let dirtyFiles: [String]
    public let lastCommitDate: Date?
    public let lastCommitSubject: String
    /// The lab item that works in this worktree, if any.
    public var itemId: Int64?

    public var id: String { path }

    public enum Verdict: Equatable, Sendable {
        case main, doneClean, doneDirty, open
    }

    public var verdict: Verdict {
        if isMain { return .main }
        if merged { return dirtyFiles.isEmpty ? .doneClean : .doneDirty }
        return .open
    }

    /// One Vietnamese sentence: is it finished, and what the owner has to decide.
    public var advice: String {
        let age = lastCommitDate.map { Self.ageText($0) } ?? "?"
        switch verdict {
        case .main: return "Nhánh chính."
        case .doneClean: return "Xong: mọi commit đã vào main, không còn file dở. Xoá được."
        case .doneDirty: return "Đã gộp vào main nhưng còn \(dirtyFiles.count) file sửa chưa commit: cần quyết giữ (commit) hay bỏ."
        case .open:
            var s = "Chưa xong: \(ahead) commit chưa vào main, sau main \(behind) commit, sửa lần cuối \(age)."
            if !dirtyFiles.isEmpty { s += " Còn \(dirtyFiles.count) file chưa commit." }
            s += " Cần quyết: làm tiếp hay bỏ."
            return s
        }
    }

    public static func ageText(_ d: Date, now: Date = Date()) -> String {
        let s = Int(now.timeIntervalSince(d))
        if s < 3600 { return "\(max(1, s / 60)) phút trước" }
        if s < 86_400 { return "\(s / 3600) giờ trước" }
        return "\(s / 86_400) ngày trước"
    }
}

public enum WorktreeOps {
    static func git(_ args: [String], timeout: Double = 15) -> CommandOutput? {
        guard let git = GitInspector.gitBinary() else { return nil }
        return try? ProcessRunner.run(executable: git, arguments: args, timeoutSeconds: timeout)
    }

    /// Reads every worktree of the repo (a few git calls each; off the main thread).
    public static func states(repoPath: String, defaultBranch: String) -> [WorktreeState] {
        guard let list = git(["-C", repoPath, "worktree", "list", "--porcelain"]), list.exitCode == 0 else { return [] }
        let merged = Set((git(["-C", repoPath, "branch", "--merged", defaultBranch, "--format=%(refname:short)"])?.stdout ?? "")
            .split(whereSeparator: \.isNewline).map(String.init))
        return GitInspector.parseWorktrees(list.stdout, mainRepoPath: repoPath).map { wt in
            let counts = (git(["-C", repoPath, "rev-list", "--left-right", "--count", "\(defaultBranch)...\(wt.branch)"])?.stdout ?? "")
                .split(whereSeparator: { $0 == "\t" || $0 == " " || $0.isNewline }).compactMap { Int($0) }
            let dirty = (git(["-C", wt.path, "status", "--porcelain"])?.stdout ?? "").split(whereSeparator: \.isNewline).map { String($0.dropFirst(3)) }
            let last = (git(["-C", repoPath, "log", "-1", "--format=%cI%x09%s", wt.branch])?.stdout ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let parts = last.split(separator: "\t", maxSplits: 1).map(String.init)
            return WorktreeState(
                path: wt.path, branch: wt.branch, head: wt.head, isMain: wt.isMain,
                merged: wt.isMain || merged.contains(wt.branch),
                ahead: counts.count == 2 ? counts[1] : 0, behind: counts.count == 2 ? counts[0] : 0,
                dirtyFiles: dirty, lastCommitDate: parts.first.flatMap { ISO8601DateFormatter().date(from: $0) },
                lastCommitSubject: parts.count > 1 ? parts[1] : ""
            )
        }
    }

    /// What a model reads about one worktree: the git facts, the commits of its own and the shape of its diff. No file contents.
    public static func facts(repoPath: String, defaultBranch: String, state: WorktreeState) -> String {
        let log = git(["-C", repoPath, "log", "--format=- %h %cs %s", "\(defaultBranch)..\(state.branch)", "-n", "40"])?.stdout ?? ""
        let base = (git(["-C", repoPath, "merge-base", defaultBranch, state.branch])?.stdout ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let stat = base.isEmpty ? "" : (git(["-C", repoPath, "diff", "--stat", base, state.branch])?.stdout ?? "")
        return """
        Nhánh: \(state.branch) · thư mục: \(state.path)
        Đã gộp vào \(defaultBranch): \(state.merged ? "có" : "chưa") · commit riêng: \(state.ahead) · sau \(defaultBranch): \(state.behind)
        Commit cuối: \(state.lastCommitDate.map { ISO8601DateFormatter().string(from: $0) } ?? "?") — \(state.lastCommitSubject)
        File sửa chưa commit (\(state.dirtyFiles.count)): \(state.dirtyFiles.prefix(40).joined(separator: ", "))

        Commit chưa vào \(defaultBranch):
        \(log.isEmpty ? "(không có)" : log)
        Thay đổi so với điểm tách (\(base.prefix(8))):
        \(String(stat.suffix(6000)))
        """
    }

    public enum ReviewPurpose: Sendable { case status, delete }

    public static func reviewPrompt(facts: String, purpose: ReviewPurpose) -> String {
        let task: String
        switch purpose {
        case .status:
            task = "Cho sếp biết: nhánh này đang làm việc gì, đã xong chưa, còn gì dở, và còn gì cần sếp quyết."
        case .delete:
            task = """
            Sếp đang định XOÁ worktree này. Cho sếp biết trước khi quyết: xoá thì mất gì (commit chưa gộp, file chưa commit — nêu cụ thể
            file nào quan trọng nếu đọc được), có nên giữ lại phần nào không, có nên xoá cả nhánh không. Kết thúc bằng đúng một dòng:
            KHUYÊN: xoá | xoá worktree, giữ nhánh | giữ lại
            """
        }
        return """
        Em là trợ lý quản lý mã cho sếp. Chỉ đọc, không sửa, không chạy lệnh ghi. Được đọc file trong thư mục worktree này nếu cần.
        \(task)
        Trả lời ngắn gọn bằng tiếng Việt, có tiêu đề nhỏ và gạch đầu dòng.

        \(facts)
        """
    }

    /// The model's last «KHUYÊN: …» line.
    public static func advice(from text: String) -> String? {
        text.components(separatedBy: .newlines).reversed()
            .first { $0.trimmingCharacters(in: .whitespaces).uppercased().hasPrefix("KHUYÊN") }?
            .trimmingCharacters(in: .whitespaces)
    }

    /// Removes a worktree the owner chose to delete. Never the main one. Uncommitted files need `discardChanges`;
    /// the branch is deleted only when asked, with `-d` (merged only) unless `forceBranch`.
    public static func remove(repoPath: String, state: WorktreeState, discardChanges: Bool, deleteBranch: Bool, forceBranch: Bool) throws {
        guard !state.isMain else { throw LabDBError.invalidTransition("Không xoá nhánh chính.") }
        if !state.dirtyFiles.isEmpty && !discardChanges {
            throw LabDBError.invalidTransition("Worktree còn \(state.dirtyFiles.count) file chưa commit: phải chọn «Bỏ các file này» mới xoá được.")
        }
        guard let out = git(["-C", repoPath, "worktree", "remove"] + (discardChanges ? ["--force"] : []) + [state.path], timeout: 30) else {
            throw LabDBError.execFailed("Không chạy được git.")
        }
        guard out.exitCode == 0 else { throw LabDBError.execFailed(out.stderr.trimmingCharacters(in: .whitespacesAndNewlines)) }
        if deleteBranch {
            let b = git(["-C", repoPath, "branch", forceBranch ? "-D" : "-d", state.branch])
            if b?.exitCode != 0 { throw LabDBError.execFailed("Đã xoá worktree, nhưng giữ nhánh: \(b?.stderr.trimmingCharacters(in: .whitespacesAndNewlines) ?? "")") }
        }
    }

    /// The point the branch left the default branch: what «before» means for a worktree the lab did not create.
    public static func mergeBase(repoPath: String, defaultBranch: String, branch: String) -> String? {
        let s = (git(["-C", repoPath, "merge-base", defaultBranch, branch])?.stdout ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return s.isEmpty ? nil : String(s.prefix(12))
    }
}

public extension ImprovementEngine {
    /// «Làm tiếp» a worktree the lab did not create: a ticket bound to that worktree and branch, the owner's instruction as its
    /// approved plan, then the usual Code → result card → review → Merge with gates. The worktree is never deleted by Discard.
    func adoptWorktree(project: Project, state: WorktreeState, instruction: String, existing: ImprovementItem?) throws -> (ImprovementItem, PlanRecord) {
        let base = WorktreeOps.mergeBase(repoPath: project.repoPath, defaultBranch: project.defaultBranch, branch: state.branch)
        var item = try existing ?? db.createItem(
            projectId: project.id, title: "Worktree \(state.branch)",
            summary: "Làm tiếp worktree có sẵn `\(state.path)` (nhánh `\(state.branch)`).", kind: .fix, baseCommit: base
        )
        let facts = WorktreeOps.facts(repoPath: project.repoPath, defaultBranch: project.defaultBranch, state: state)
        let card = """
        # Làm tiếp nhánh \(state.branch)

        ## Lệnh của sếp
        \(instruction)

        ## Hiện trạng worktree
        \(facts)
        """
        if item.state != .planning {
            try db.transitionItem(id: item.id, to: .planning, actor: "owner", note: "Làm tiếp worktree \(state.branch)",
                                  branch: state.branch, worktreePath: state.path, baseCommit: base)
        }
        let plan = try db.savePlan(projectId: project.id, itemId: item.id, mode: .single, cardText: card)
        try db.transitionItem(id: item.id, to: .planReady, actor: "engine", note: "Lệnh của sếp làm kế hoạch", currentPlanId: plan.id)
        item = try db.getItem(id: item.id)
        try approvePlan(item: item, plan: plan)
        return (try db.getItem(id: item.id), plan)
    }

    /// True when the item works in a worktree the lab did not create (outside `~/.soul-lab/worktrees`).
    func isAdoptedWorktree(_ item: ImprovementItem) -> Bool {
        guard let wt = item.worktreePath else { return false }
        return !URL(fileURLWithPath: wt).standardizedFileURL.path.hasPrefix(paths.worktreesDir.standardizedFileURL.path)
    }
}
