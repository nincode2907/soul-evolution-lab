import Foundation

public final class ImprovementEngine: @unchecked Sendable {
    public let paths: LabPaths
    public let db: LabDatabase

    public init(paths: LabPaths, db: LabDatabase) {
        self.paths = paths
        self.db = db
    }

    /// Step 1: Prepare exact preview packet before sending anything to a model.
    public func preparePlanPacket(
        project: Project,
        item: ImprovementItem,
        provider: WorkerProvider,
        model: String
    ) throws -> (packet: PacketRecord, content: String) {
        let evidence = try db.listEvidence(itemId: item.id)
        let built = try BriefBuilder.buildAndWritePacket(
            paths: paths,
            project: project,
            item: item,
            role: .propose,
            evidence: evidence,
            extraInstruction: "Hãy lập thẻ kế hoạch cải tiến rõ ràng: (1) Mục tiêu, (2) Giả thuyết & điều kiện bác bỏ, (3) Các file dự kiến sửa, (4) Cách kiểm chứng, (5) Rủi ro & ước lượng token."
        )
        let record = try db.savePacket(
            projectId: project.id,
            itemId: item.id,
            kind: "plan",
            provider: provider.rawValue,
            model: model,
            path: built.url.path,
            sha256: built.sha256,
            bytes: built.bytes,
            hasOwnerText: built.hasOwnerText
        )
        return (record, built.content)
    }

    /// Step 2: Run planning (single model or 3-round Propose → Critique → Synthesise) ONLY after owner acknowledged packet.
    public func runPlanning(
        project: Project,
        item: ImprovementItem,
        packet: PacketRecord,
        packetContent: String,
        mode: PlanMode,
        proposerProvider: WorkerProvider,
        proposerModel: String,
        proposerEffort: String? = "medium",
        criticProvider: WorkerProvider,
        criticModel: String,
        criticEffort: String? = "high",
        tokenCap: Int = 500_000,
        onLogPathReady: ((String) -> Void)? = nil
    ) throws -> PlanRecord {
        guard packet.previewAckAt != nil else {
            throw LabDBError.invalidTransition("Phải bấm 'Đã xem gói gửi đi' trước khi chạy lập kế hoạch.")
        }
        try db.transitionItem(id: item.id, to: .planning, actor: "owner", note: "Bắt đầu lập kế hoạch (\(mode.label))", payloadHash: packet.sha256)

        do {
            // Round 1: Propose
            let r1 = try WorkerAdapter.run(
                paths: paths, db: db, project: project, item: item,
                role: .propose, provider: proposerProvider, model: proposerModel, effort: proposerEffort,
                brief: packetContent, cwd: project.repoPath, onLogPathReady: onLogPathReady
            )
            guard r1.ok else {
                try db.transitionItem(id: item.id, to: .failed, actor: "engine", note: "Vòng đề xuất lỗi (exit \(r1.exitCode))")
                throw WorkerError.executionFailed("Vòng đề xuất thất bại (xem log: \(r1.logPath))")
            }

            var finalCard = r1.text

            if mode == .threeRound {
                // Round 2: Critique
                let evidence = try db.listEvidence(itemId: item.id)
                let cPacket = try BriefBuilder.buildAndWritePacket(
                    paths: paths, project: project, item: item, role: .critique, evidence: evidence,
                    previousPlanText: r1.text,
                    extraInstruction: "Hãy phản biện kế hoạch trên: tìm ít nhất 3 điểm yếu, rủi ro vi phạm bất biến hoặc điểm thiếu bằng chứng; đưa phán quyết accept|revise|reject."
                )
                let r2 = try WorkerAdapter.run(
                    paths: paths, db: db, project: project, item: item,
                    role: .critique, provider: criticProvider, model: criticModel, effort: criticEffort,
                    brief: cPacket.content, cwd: project.repoPath
                )

                // Round 3: Synthesise
                let sPacket = try BriefBuilder.buildAndWritePacket(
                    paths: paths, project: project, item: item, role: .synthesise, evidence: evidence,
                    previousPlanText: "### Bản đề xuất vòng 1\n\(r1.text)\n\n### Phản biện vòng 2 (\(criticProvider.rawValue)/\(criticModel))\n\(r2.text)",
                    extraInstruction: "Tổng hợp thành thẻ kế hoạch cuối cùng; với từng điểm phản biện hãy ghi rõ chấp nhận hay bác kèm lý do, và liệt kê phần còn bất đồng cho chủ sở hữu."
                )
                let r3 = try WorkerAdapter.run(
                    paths: paths, db: db, project: project, item: item,
                    role: .synthesise, provider: proposerProvider, model: proposerModel, effort: proposerEffort,
                    brief: sPacket.content, cwd: project.repoPath
                )
                finalCard = r3.ok ? r3.text : "\(r1.text)\n\n---\n### Phản biện\n\(r2.text)"
            }

            let plan = try db.savePlan(projectId: project.id, itemId: item.id, mode: mode, cardText: finalCard, tokenCap: tokenCap)
            try db.transitionItem(id: item.id, to: .planReady, actor: "engine", note: "Thẻ kế hoạch v\(plan.version) sẵn sàng", payloadHash: plan.cardHash, currentPlanId: plan.id)
            return plan
        } catch WorkerError.rateLimitSuspected(let msg) {
            try? db.transitionItem(id: item.id, to: .pausedLimit, actor: "engine", note: msg)
            throw WorkerError.rateLimitSuspected(msg)
        } catch {
            if (try? db.getItem(id: item.id).state) == .planning {
                try? db.transitionItem(id: item.id, to: .failed, actor: "engine", note: error.localizedDescription)
            }
            throw error
        }
    }

    /// Step 3: Owner approves plan (only owner may call this).
    public func approvePlan(item: ImprovementItem, plan: PlanRecord) throws {
        try db.markPlanApproved(planId: plan.id)
        try db.transitionItem(id: item.id, to: .planApproved, actor: "owner", note: "Chủ sở hữu duyệt kế hoạch v\(plan.version)", payloadHash: plan.cardHash, currentPlanId: plan.id)
    }

    /// Step 4: Execute approved plan in an isolated worktree, run verify commands, check forbidden paths, produce ResultCard.
    public func executeAndMeasure(
        project: Project,
        item: ImprovementItem,
        plan: PlanRecord,
        workerProvider: WorkerProvider,
        workerModel: String,
        workerEffort: String? = "medium",
        onLogPathReady: ((String) -> Void)? = nil
    ) throws -> ResultCard {
        guard item.state == .planApproved else {
            throw LabDBError.invalidTransition("Mục chưa được chủ sở hữu duyệt kế hoạch.")
        }
        let gitStatus = GitInspector.inspect(repoPath: project.repoPath)
        let branchName = item.branch ?? "lab/item-\(item.id)-\(item.slug)"
        // A worktree the owner asked to continue («Làm tiếp») is used where it is; otherwise the lab's own.
        let wtURL = isAdoptedWorktree(item) ? URL(fileURLWithPath: item.worktreePath!) : paths.worktreePath(projectId: project.id, itemId: item.id)
        // A new worktree branches from the default branch as it is NOW (main moves while items wait for approval); the commit saved at
        // item creation would make every later «trước» run a different code from the one the worktree started on.
        let currentBase = GitInspector.refCommit(repoPath: project.repoPath, ref: project.defaultBranch) ?? gitStatus.headCommit
        let baseCommit = FileManager.default.fileExists(atPath: wtURL.path) ? (item.baseCommit ?? currentBase) : currentBase

        if !FileManager.default.fileExists(atPath: wtURL.path) {
            try GitInspector.createWorktree(repoPath: project.repoPath, worktreeURL: wtURL, branchName: branchName, baseRef: baseCommit)
        }

        try db.transitionItem(
            id: item.id, to: .working, actor: "engine",
            note: "Bắt đầu làm trong worktree \(branchName) (\(workerProvider.displayName)/\(workerModel))",
            branch: branchName, worktreePath: wtURL.path, baseCommit: baseCommit
        )

        let evidence = try db.listEvidence(itemId: item.id)
        let implPacket = try BriefBuilder.buildAndWritePacket(
            paths: paths, project: project, item: item, role: .implement, evidence: evidence,
            previousPlanText: plan.cardText,
            extraInstruction: "Thực hiện đúng kế hoạch đã được duyệt trong worktree hiện tại và commit vào nhánh `\(branchName)`. Không chạm nhánh chính, không sửa đường dẫn cấm."
        )

        let runRes = try WorkerAdapter.run(
            paths: paths, db: db, project: project, item: item,
            role: .implement, provider: workerProvider, model: workerModel, effort: workerEffort,
            brief: implPacket.content, cwd: wtURL.path, onLogPathReady: onLogPathReady
        )
        guard runRes.ok else {
            try db.transitionItem(id: item.id, to: .failed, actor: "engine", note: "Worker thực thi lỗi (exit \(runRes.exitCode))")
            throw WorkerError.executionFailed("Worker thất bại (xem log: \(runRes.logPath))")
        }

        try db.transitionItem(id: item.id, to: .measuring, actor: "engine", note: "Đang kiểm diff và chạy lệnh kiểm")
        let diff = try GitInspector.diffSummary(worktreePath: wtURL.path, baseRef: baseCommit)
        let patchURL = paths.artifactsDir.appendingPathComponent("item-\(item.id).patch")
        try diff.patch.write(to: patchURL, atomically: true, encoding: .utf8)

        let violations = BriefBuilder.violatesForbiddenPaths(diff.changedFiles, kind: item.kind)
        var reasons: [String] = []
        if !violations.isEmpty {
            reasons.append("Chạm đường dẫn cấm: \(violations.joined(separator: ", "))")
        }
        if diff.changedFiles.isEmpty {
            reasons.append("Diff rỗng (không có commit thay đổi nào trong worktree).")
        }

        // Run project's verify commands if configured (non-Docker quick commands or owner-defined)
        var verifyLines: [String] = []
        // Files that many items touch: the lead needs to know, because a merge of another item makes the measurements of this one stale.
        let hotTouched = RoundPlanner.hotFiles(in: diff.changedFiles, hot: roundConfig(for: project).hotFiles)
        if !hotTouched.isEmpty { verifyLines.append("file dùng chung đã chạm: \(hotTouched.joined(separator: ", "))") }
        var allVerifyPassed = true
        for (name, cmd) in project.verifyCommands.sorted(by: { $0.key < $1.key }) {
            let out = try? ProcessRunner.run(executable: "/bin/sh", arguments: ["-c", cmd], cwd: wtURL.path, timeoutSeconds: 600)
            let ok = (out?.exitCode ?? 1) == 0
            if !ok { allVerifyPassed = false }
            verifyLines.append("\(name): \(ok ? "ĐẠT" : "TRƯỢT (exit \(out?.exitCode ?? -1))")")
        }
        if !allVerifyPassed {
            reasons.append("Có lệnh kiểm trượt.")
        }

        let verdict = reasons.isEmpty ? "offer" : "not_offered"
        let card = try db.saveResultCard(
            projectId: project.id,
            itemId: item.id,
            diffStat: diff.stat.isEmpty ? "(không có thay đổi)" : diff.stat,
            patchPath: patchURL.path,
            verifySummary: verifyLines.isEmpty ? "Chưa cấu hình lệnh kiểm." : verifyLines.joined(separator: "\n"),
            verdict: verdict,
            reasons: reasons.joined(separator: "; ")
        )
        try db.transitionItem(id: item.id, to: .resultReady, actor: "engine", note: "Kết quả sẵn sàng (verdict: \(verdict))")
        return card
    }

    /// Step 5a: Owner merges result card. Allowed only when every gate before the merge is green or waived with a reason
    /// (`GateEvaluator`); the lead's re-measurement on `main` happens after the merge and is recorded separately.
    public func mergeItem(project: Project, item: ImprovementItem, card: ResultCard) throws -> String {
        guard card.verdict == "offer" else {
            throw LabDBError.invalidTransition("Không thể Merge vì verdict = \(card.verdict): \(card.reasons)")
        }
        guard let branch = item.branch else {
            throw LabDBError.invalidTransition("Mục không có nhánh worktree.")
        }
        let report = gateReport(project: project, item: item)
        guard report.canMerge else {
            throw LabDBError.invalidTransition("Không thể Merge: \(report.blockers.joined(separator: "; "))")
        }
        let message = RoundExports.commitMessage(roundFacts(project: project, item: item))
        let mergeCommit = try GitInspector.safeMerge(repoPath: project.repoPath, branchName: branch, worktreePath: item.worktreePath, expectedBranch: project.defaultBranch, message: message)
        try db.decideResultCard(cardId: card.id, decision: "merge", mergeCommit: mergeCommit)
        try db.transitionItem(id: item.id, to: .merged, actor: "owner", note: "Chủ sở hữu bấm Merge (\(mergeCommit))")
        return mergeCommit
    }

    /// Step 5b: Owner discards result card and cleans up worktree.
    public func discardItem(project: Project, item: ImprovementItem, card: ResultCard?) throws {
        // A worktree the lab did not create is left alone: deleting one goes through «Xoá worktree», with the owner deciding.
        if let wt = item.worktreePath, !isAdoptedWorktree(item) {
            try? GitInspector.removeWorktree(repoPath: project.repoPath, worktreePath: wt, branchName: item.branch)
        }
        if let card {
            try db.decideResultCard(cardId: card.id, decision: "discard", mergeCommit: nil)
        }
        try db.transitionItem(id: item.id, to: .discarded, actor: "owner", note: "Chủ sở hữu bấm Discard")
    }

    /// Step 5c: Owner requests rework with review feedback (Review -> Code lại as a sub-round inside the same cycle).
    public func reworkAndMeasure(
        project: Project,
        item: ImprovementItem,
        plan: PlanRecord,
        feedback: String,
        workerProvider: WorkerProvider,
        workerModel: String,
        workerEffort: String? = "medium",
        onLogPathReady: ((String) -> Void)? = nil
    ) throws -> ResultCard {
        guard item.state == .resultReady else {
            throw LabDBError.invalidTransition("Chỉ có thể yêu cầu Code lại từ trạng thái result_ready.")
        }
        guard let wtPath = item.worktreePath, let branchName = item.branch, let baseCommit = item.baseCommit else {
            throw LabDBError.invalidTransition("Mục chưa có worktree để code lại.")
        }
        let nextSub = try db.incrementSubRound(itemId: item.id)
        try db.transitionItem(id: item.id, to: .working, actor: "owner", note: "Vòng \(item.cycleNumber).\(nextSub) — Code lại theo góp ý: \(String(feedback.prefix(120)))")

        let evidence = try db.listEvidence(itemId: item.id)
        let prevDiff = (try? GitInspector.diffSummary(worktreePath: wtPath, baseRef: baseCommit).stat) ?? ""
        let reworkPacket = try BriefBuilder.buildAndWritePacket(
            paths: paths,
            project: project,
            item: item,
            role: .implement,
            evidence: evidence,
            previousPlanText: plan.cardText,
            extraInstruction: "Đây là vòng nhỏ Vòng \(item.cycleNumber).\(nextSub) (CODE LẠI sau khi chủ sở hữu review).\nDiff hiện tại:\n\(prevDiff)\n\nGóp ý cần sửa:\n\(feedback)\n\nHãy sửa tiếp trong worktree hiện tại và commit vào nhánh `\(branchName)`."
        )

        let runRes = try WorkerAdapter.run(
            paths: paths, db: db, project: project, item: item,
            role: .implement, provider: workerProvider, model: workerModel, effort: workerEffort,
            brief: reworkPacket.content, cwd: wtPath, onLogPathReady: onLogPathReady
        )
        guard runRes.ok else {
            try db.transitionItem(id: item.id, to: .failed, actor: "engine", note: "Worker code lại lỗi (exit \(runRes.exitCode))")
            throw WorkerError.executionFailed("Worker code lại thất bại (xem log: \(runRes.logPath))")
        }

        try db.transitionItem(id: item.id, to: .measuring, actor: "engine", note: "Đang đo kiểm lại sau khi code lại")
        let diff = try GitInspector.diffSummary(worktreePath: wtPath, baseRef: baseCommit)
        let patchURL = paths.artifactsDir.appendingPathComponent("item-\(item.id).patch")
        try diff.patch.write(to: patchURL, atomically: true, encoding: .utf8)

        let violations = BriefBuilder.violatesForbiddenPaths(diff.changedFiles, kind: item.kind)
        var reasons: [String] = []
        if !violations.isEmpty {
            reasons.append("Chạm đường dẫn cấm: \(violations.joined(separator: ", "))")
        }
        if diff.changedFiles.isEmpty {
            reasons.append("Diff rỗng.")
        }

        var verifyLines: [String] = []
        // Files that many items touch: the lead needs to know, because a merge of another item makes the measurements of this one stale.
        let hotTouched = RoundPlanner.hotFiles(in: diff.changedFiles, hot: roundConfig(for: project).hotFiles)
        if !hotTouched.isEmpty { verifyLines.append("file dùng chung đã chạm: \(hotTouched.joined(separator: ", "))") }
        var allVerifyPassed = true
        for (name, cmd) in project.verifyCommands.sorted(by: { $0.key < $1.key }) {
            let out = try? ProcessRunner.run(executable: "/bin/sh", arguments: ["-c", cmd], cwd: wtPath, timeoutSeconds: 600)
            let ok = (out?.exitCode ?? 1) == 0
            if !ok { allVerifyPassed = false }
            verifyLines.append("\(name): \(ok ? "ĐẠT" : "TRƯỢT (exit \(out?.exitCode ?? -1))")")
        }
        if !allVerifyPassed { reasons.append("Có lệnh kiểm trượt.") }

        let verdict = reasons.isEmpty ? "offer" : "not_offered"
        let card = try db.saveResultCard(
            projectId: project.id,
            itemId: item.id,
            diffStat: diff.stat.isEmpty ? "(không có thay đổi)" : diff.stat,
            patchPath: patchURL.path,
            verifySummary: verifyLines.isEmpty ? "Chưa cấu hình lệnh kiểm." : verifyLines.joined(separator: "\n"),
            verdict: verdict,
            reasons: reasons.joined(separator: "; ")
        )
        try db.transitionItem(id: item.id, to: .resultReady, actor: "engine", note: "Kết quả sau code lại sẵn sàng (verdict: \(verdict))")
        return card
    }

    /// Reasons Merge is locked, one line per blocking gate. Empty means Merge may proceed.
    public func mergeBlockers(item: ImprovementItem) -> [String] {
        guard let project = project(of: item) else { return [] }
        return gateReport(project: project, item: item).blockers
    }

    /// Step 4b: an independent model reviews the diff (N4, Q28, Q30). Read-only: the reviewer may read the worktree
    /// but cannot edit or run commands. The item stays in `result_ready`; the owner dispositions the findings.
    public func runIndependentReview(
        project: Project,
        item: ImprovementItem,
        plan: PlanRecord?,
        card: ResultCard,
        reviewerProvider: WorkerProvider,
        reviewerModel: String,
        reviewerEffort: String? = nil,
        onLogPathReady: ((String) -> Void)? = nil
    ) throws -> ReviewRecord {
        try runReviewRound(
            project: project, item: item, plan: plan, card: card, reviewerProvider: reviewerProvider,
            reviewerModel: reviewerModel, reviewerEffort: reviewerEffort, onLogPathReady: onLogPathReady
        ).review
    }

    static let reviewPatchLimit = 80_000

    static func reviewInstruction(card: ResultCard, patch: String, comparisons: [SuiteComparison], diffFile: String? = nil, diffBytes: Int = 0) -> String {
        var measured = comparisons.map { c -> String in
            let b = c.before.map { "\($0.score)/\($0.total) ở \($0.commit)" } ?? "chưa đo"
            let a = c.after.map { "\($0.score)/\($0.total) ở \($0.commit)" } ?? "chưa đo"
            let changed = c.rows.filter { $0.delta != .unchanged }.map { "\($0.caseId) \($0.delta.rawValue)" }.joined(separator: ", ")
            return "- Bộ `\(c.suite)`: trước \(b), sau \(a)\(changed.isEmpty ? "" : " (\(changed))")"
        }.joined(separator: "\n")
        if measured.isEmpty { measured = "- Chưa có số đo model thật nào cho mục này." }

        let cut = patch.count > reviewPatchLimit
        let shownPatch = cut ? String(patch.prefix(reviewPatchLimit)) : patch
        // Headless, the reviewer cannot run `git diff`: when the diff was saved to a file it reads that file instead of an inline copy.
        let patchBlock: String
        if let diffFile {
            patchBlock = "Bản vá đầy đủ (\(diffBytes) byte) nằm ở tệp `\(diffFile)` trong thư mục làm việc: hãy đọc tệp đó, rồi đọc các file mã liên quan."
        } else {
            patchBlock = """
            Bản vá\(cut ? " (đã cắt còn \(reviewPatchLimit) ký tự đầu; đọc phần còn lại trong worktree)" : ""):
            ```diff
            \(shownPatch)
            ```
            """
        }
        return """
        Bạn là người review độc lập, không phải người viết bản vá này. Thư mục làm việc hiện tại là worktree đã có bản vá: hãy đọc các file liên quan để kiểm, đừng chỉ dựa vào diff. Bạn không sửa file và không chạy lệnh.

        Kiểm theo thứ tự:
        1. Bản vá có làm đúng kế hoạch đã duyệt không; phần nào của kế hoạch chưa làm.
        2. Lỗi logic, ca biên, hồi quy có thể xảy ra ở chỗ khác đang dùng mã bị sửa.
        3. Vi phạm bất biến N1–N6 hoặc điều cấm ở trên.
        4. Bản vá có chỉ thêm regex hay từ khóa cứng để qua đúng một ca không (không được nhận; việc hiểu ngôn ngữ thuộc về bước hiểu yêu cầu bằng model).
        5. Test đi kèm có thật sự kiểm hành vi mới không.
        6. Số đo dưới đây có đủ để nói «tốt hơn» không (N6); nếu thiếu, nêu cần đo thêm gì.

        Kết quả lệnh kiểm:
        \(card.verifySummary)

        Số đo trước/sau:
        \(measured)

        Diff stat:
        \(card.diffStat)

        \(patchBlock)

        Trả lời bằng tiếng Việt: liệt kê từng phát hiện kèm `đường/dẫn/file:dòng`, mức độ (nặng / vừa / nhẹ) và cách sửa đề nghị; nêu rõ phần bạn không kiểm được. Dòng cuối cùng của câu trả lời phải đúng một trong ba dạng:
        PHÁN QUYẾT: accept
        PHÁN QUYẾT: revise
        PHÁN QUYẾT: reject
        """
    }

    /// Reads the fixed last-line verdict the review brief asks for. Anything else is "unknown" and left to the owner.
    public static func parseReviewVerdict(_ text: String) -> String {
        for line in text.components(separatedBy: .newlines).reversed() {
            let lowered = line.lowercased()
            guard let range = lowered.range(of: "phán quyết:") else { continue }
            let tail = lowered[range.upperBound...]
            for verdict in ["accept", "revise", "reject"] where tail.contains(verdict) {
                return verdict
            }
            return "unknown"
        }
        return "unknown"
    }

    /// Emergency global STOP (Q14, §7.5).
    public func emergencyStopAll() throws {
        try paths.setStopFlag(true)
        Self.terminateRunningWork()
    }

    /// Stops what is running now (CLI calls and the lab's own evaluation containers) without setting the STOP flag:
    /// the owner's «Tạm dừng vòng». The next step can be started again right away.
    public static func terminateRunningWork() {
        ProcessRunner.terminateAllRunning()
        // Killing the script leaves its `docker run` evaluation container spending model calls: stop it too, but only when
        // this lab started a measurement (another agent's container is not the lab's to kill).
        if MeasurementActivity.isActive, let docker = ["/usr/local/bin/docker", "/opt/homebrew/bin/docker"].first(where: { FileManager.default.isExecutableFile(atPath: $0) }),
           let ids = try? ProcessRunner.run(executable: docker, arguments: ["ps", "-q", "--filter", "label=soulcore.eval=1"], timeoutSeconds: 10),
           ids.exitCode == 0 {
            let list = ids.stdout.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }
            if !list.isEmpty { _ = try? ProcessRunner.run(executable: docker, arguments: ["kill"] + list, timeoutSeconds: 20) }
        }
    }
}
