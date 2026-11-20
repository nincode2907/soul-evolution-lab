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
        let baseCommit = item.baseCommit ?? gitStatus.headCommit
        let branchName = item.branch ?? "lab/item-\(item.id)-\(item.slug)"
        let wtURL = paths.worktreePath(projectId: project.id, itemId: item.id)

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

        let violations = BriefBuilder.violatesForbiddenPaths(diff.changedFiles)
        var reasons: [String] = []
        if !violations.isEmpty {
            reasons.append("Chạm đường dẫn cấm: \(violations.joined(separator: ", "))")
        }
        if diff.changedFiles.isEmpty {
            reasons.append("Diff rỗng (không có commit thay đổi nào trong worktree).")
        }

        // Run project's verify commands if configured (non-Docker quick commands or owner-defined)
        var verifyLines: [String] = []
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

    /// Step 5a: Owner merges result card (only allowed when verdict == "offer").
    public func mergeItem(project: Project, item: ImprovementItem, card: ResultCard) throws -> String {
        guard card.verdict == "offer" else {
            throw LabDBError.invalidTransition("Không thể Merge vì verdict = \(card.verdict): \(card.reasons)")
        }
        guard let branch = item.branch else {
            throw LabDBError.invalidTransition("Mục không có nhánh worktree.")
        }
        let mergeCommit = try GitInspector.safeMerge(repoPath: project.repoPath, branchName: branch, worktreePath: item.worktreePath)
        try db.decideResultCard(cardId: card.id, decision: "merge", mergeCommit: mergeCommit)
        try db.transitionItem(id: item.id, to: .merged, actor: "owner", note: "Chủ sở hữu bấm Merge (\(mergeCommit))")
        return mergeCommit
    }

    /// Step 5b: Owner discards result card and cleans up worktree.
    public func discardItem(project: Project, item: ImprovementItem, card: ResultCard?) throws {
        if let wt = item.worktreePath {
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

        let violations = BriefBuilder.violatesForbiddenPaths(diff.changedFiles)
        var reasons: [String] = []
        if !violations.isEmpty {
            reasons.append("Chạm đường dẫn cấm: \(violations.joined(separator: ", "))")
        }
        if diff.changedFiles.isEmpty {
            reasons.append("Diff rỗng.")
        }

        var verifyLines: [String] = []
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

    /// Runs `scripts/eval/base-suite.sh` for an item (`phase: "before"` on main, or `"after"` on the item's worktree),
    /// parses `result.json`, stores measurement in SQLite, and streams output to `liveLogURL`.
    public func runBaseSuiteMeasurement(
        project: Project,
        item: ImprovementItem,
        phase: String,
        onLogPathReady: ((String) -> Void)? = nil
    ) throws -> BaseSuiteRun {
        if paths.isStopped { throw WorkerError.stoppedByOwner }
        let scriptPath = (project.repoPath as NSString).appendingPathComponent("scripts/eval/base-suite.sh")
        guard FileManager.default.fileExists(atPath: scriptPath) else {
            throw WorkerError.executionFailed("Không tìm thấy \(scriptPath)")
        }
        try paths.ensureDirectories()
        let logURL = paths.logsDir.appendingPathComponent("basesuite-\(project.id)-item\(item.id)-\(phase)-\(Int(Date().timeIntervalSince1970)).log")
        onLogPathReady?(logURL.path)

        var args = [scriptPath]
        let commit: String
        if phase == "after", let wt = item.worktreePath {
            args.append("--worktree=\(wt)")
            commit = GitInspector.inspect(repoPath: wt).headCommit
        } else {
            commit = GitInspector.inspect(repoPath: project.repoPath).headCommit
        }

        let out = try ProcessRunner.run(
            executable: "/usr/bin/env",
            arguments: ["bash"] + args,
            cwd: project.repoPath,
            timeoutSeconds: 720,
            liveLogURL: logURL
        )

        guard let resultPath = BaseSuiteComparator.extractResultPath(fromStdout: out.stdout),
              let data = try? Data(contentsOf: URL(fileURLWithPath: resultPath)),
              let parsed = BaseSuiteComparator.parseResultJSON(data, phase: phase, commit: commit, resultPath: resultPath) else {
            throw WorkerError.executionFailed("Không đọc được result.json sau khi chạy base-suite.sh (exit \(out.exitCode)). Xem log: \(logURL.path)")
        }

        // Copy result.json snapshot into ~/.soul-lab/artifacts/
        let copyURL = paths.artifactsDir.appendingPathComponent("basesuite-item\(item.id)-\(phase).json")
        try? data.write(to: copyURL, options: .atomic)

        try db.saveMeasurement(projectId: project.id, itemId: item.id, run: parsed)
        return parsed
    }

    /// Emergency global STOP (Q14, §7.5).
    public func emergencyStopAll() throws {
        try paths.setStopFlag(true)
        ProcessRunner.terminateAllRunning()
    }
}
