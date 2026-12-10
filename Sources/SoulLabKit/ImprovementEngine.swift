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
        model: String,
        ownerNote: String = ""
    ) throws -> (packet: PacketRecord, content: String) {
        let evidence = try db.listEvidence(itemId: item.id)
        // Planning again: the current plan goes with the owner's note, so the model adjusts that plan instead of starting over.
        let previous = try db.latestPlan(itemId: item.id)
        let adjusting = previous != nil && !ownerNote.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let built = try BriefBuilder.buildAndWritePacket(
            paths: paths,
            project: project,
            item: item,
            role: .propose,
            evidence: evidence,
            previousPlanText: adjusting ? previous?.cardText : nil,
            extraInstruction: (adjusting ? "Sếp đã xem kế hoạch hiện tại và muốn chỉnh: sửa kế hoạch đó theo lời sếp (giữ phần sếp không nhắc tới), không viết lại từ đầu. " : "")
                + "Hãy lập thẻ kế hoạch cải tiến rõ ràng: (1) Mục tiêu, (2) Giả thuyết & điều kiện bác bỏ, (3) Các file dự kiến sửa, (4) Cách kiểm chứng, (5) Rủi ro & ước lượng token.",
            ownerNote: ownerNote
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
        ownerNote: String = "",
        onLogPathReady: ((String) -> Void)? = nil,
        onStep: ((String) -> Void)? = nil
    ) throws -> PlanRecord {
        guard packet.previewAckAt != nil else {
            throw LabDBError.invalidTransition("Phải bấm 'Đã xem gói gửi đi' trước khi chạy lập kế hoạch.")
        }
        try db.transitionItem(id: item.id, to: .planning, actor: "owner", note: "Bắt đầu lập kế hoạch (\(mode.label))", payloadHash: packet.sha256)
        recordOwnerNote(project: project, item: item, state: .planning, ownerNote, context: "khi \(((try? db.latestPlan(itemId: item.id)) ?? nil) != nil ? "chỉnh" : "lập") kế hoạch")

        // Every step is reported (status bar + ticket timeline): a round's log ends with «xong» while the next round, or the packet
        // and plan card in between, are still being made (owner 02/12/2026).
        let total = mode == .threeRound ? 3 : 1
        func step(_ text: String, event: Bool = true) {
            onStep?(text)
            if event {
                try? db.addEvent(projectId: project.id, itemId: item.id, from: ItemState.planning.rawValue,
                                 to: ItemState.planning.rawValue, actor: "engine", note: text)
            }
        }
        func who(_ provider: WorkerProvider, _ model: String) -> String { "\(provider.displayName)/\(model)" }

        do {
            // Round 1: Propose
            step("Vòng 1/\(total) · Đề xuất · \(who(proposerProvider, proposerModel))", event: false)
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
                step("Xong vòng 1 (đề xuất) · đang soạn gói phản biện")
                let evidence = try db.listEvidence(itemId: item.id)
                let cPacket = try BriefBuilder.buildAndWritePacket(
                    paths: paths, project: project, item: item, role: .critique, evidence: evidence,
                    previousPlanText: r1.text,
                    extraInstruction: "Hãy phản biện kế hoạch trên: tìm ít nhất 3 điểm yếu, rủi ro vi phạm bất biến hoặc điểm thiếu bằng chứng; đưa phán quyết accept|revise|reject."
                        + (ownerNote.isEmpty ? "" : " Kiểm cả việc kế hoạch có làm đúng phần “Sếp dặn thêm” không."),
                    ownerNote: ownerNote
                )
                step("Vòng 2/3 · Phản biện · \(who(criticProvider, criticModel))", event: false)
                let r2 = try WorkerAdapter.run(
                    paths: paths, db: db, project: project, item: item,
                    role: .critique, provider: criticProvider, model: criticModel, effort: criticEffort,
                    brief: cPacket.content, cwd: project.repoPath, onLogPathReady: onLogPathReady
                )

                // Round 3: Synthesise
                step(r2.ok ? "Xong vòng 2 (phản biện) · đang soạn gói tổng hợp"
                           : "Vòng 2 (phản biện) lỗi (exit \(r2.exitCode)) · vẫn tổng hợp với phần phản biện có được")
                let sPacket = try BriefBuilder.buildAndWritePacket(
                    paths: paths, project: project, item: item, role: .synthesise, evidence: evidence,
                    previousPlanText: "### Bản đề xuất vòng 1\n\(r1.text)\n\n### Phản biện vòng 2 (\(criticProvider.rawValue)/\(criticModel))\n\(r2.text)",
                    extraInstruction: "Tổng hợp thành thẻ kế hoạch cuối cùng; với từng điểm phản biện hãy ghi rõ chấp nhận hay bác kèm lý do, và liệt kê phần còn bất đồng cho chủ sở hữu.",
                    ownerNote: ownerNote
                )
                step("Vòng 3/3 · Tổng hợp · \(who(proposerProvider, proposerModel))", event: false)
                let r3 = try WorkerAdapter.run(
                    paths: paths, db: db, project: project, item: item,
                    role: .synthesise, provider: proposerProvider, model: proposerModel, effort: proposerEffort,
                    brief: sPacket.content, cwd: project.repoPath, onLogPathReady: onLogPathReady
                )
                finalCard = r3.ok ? r3.text : "\(r1.text)\n\n---\n### Phản biện\n\(r2.text)"
                step(r3.ok ? "Xong vòng 3 (tổng hợp) · đang lưu thẻ kế hoạch"
                           : "Vòng 3 (tổng hợp) lỗi (exit \(r3.exitCode)) · lưu thẻ từ đề xuất + phản biện")
            } else {
                step("Xong vòng đề xuất · đang lưu thẻ kế hoạch")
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

    /// A code run the CLI ended for a model limit leaves the ticket «Tạm dừng (hạn mức)», with its buttons, instead of «Đang làm»
    /// with none (#33, 09/12/2026: the limit error went past the code step and the ticket stayed «working» until a restart).
    func pausingOnLimit<T>(_ item: ImprovementItem, _ body: () throws -> T) throws -> T {
        do {
            return try body()
        } catch WorkerError.rateLimitSuspected(let msg) {
            try? db.transitionItem(id: item.id, to: .pausedLimit, actor: "engine", note: "Nghi chạm hạn mức: " + String(msg.prefix(300)))
            throw WorkerError.rateLimitSuspected(msg)
        }
    }

    /// «AI chạy quá 60 phút nên lab dừng…» for a run the lab stopped; «… (exit 2)» for one that failed by itself.
    static func failNote(_ r: WorkerRunResult, _ what: String) -> String {
        guard r.timedOut else { return "\(what) (exit \(r.exitCode))" }
        return "AI chạy quá \(WorkerAdapter.timeoutSeconds(for: .implement) / 60) phút nên lab dừng. Phần đã làm còn trong worktree: bấm «Code tiếp» để làm nốt."
    }

    /// At launch nothing runs yet, so a ticket still «Đang lập kế hoạch / Đang làm / Đang đo» was cut off when the lab quit
    /// (or hung and was force-quit): it goes to «Lỗi» with a note, so its buttons come back instead of waiting forever.
    @discardableResult
    public func recoverInterruptedItems() -> [ImprovementItem] {
        let stuck = ((try? db.listItems()) ?? []).filter { $0.state.isActive }
        var recovered: [ImprovementItem] = []
        for item in stuck {
            let note = "My Lab đã tắt khi ticket đang “\(item.state.label)”: bước dở dang không xong, cần chạy lại."
            if (try? db.transitionItem(id: item.id, to: .failed, actor: "engine", note: note)) != nil { recovered.append(item) }
        }
        return recovered
    }

    /// The owner's words are part of the ticket history, word for word (up to 1,500 characters), next to the step they were given for.
    func recordOwnerNote(project: Project, item: ImprovementItem, state: ItemState, _ note: String, context: String) {
        let text = note.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        try? db.addEvent(projectId: project.id, itemId: item.id, from: state.rawValue, to: state.rawValue, actor: "owner",
                         note: "Sếp dặn thêm \(context): \(String(text.prefix(1500)))")
    }

    /// Step 3: Owner approves plan (only owner may call this). A note written with the approval is kept in the history and
    /// goes to the coder with the next «Ra lệnh code» (the app carries it there).
    public func approvePlan(item: ImprovementItem, plan: PlanRecord, ownerNote: String = "") throws {
        try db.markPlanApproved(planId: plan.id)
        try db.transitionItem(id: item.id, to: .planApproved, actor: "owner", note: "Chủ sở hữu duyệt kế hoạch v\(plan.version)", payloadHash: plan.cardHash, currentPlanId: plan.id)
        if let project = ((try? db.listProjects()) ?? []).first(where: { $0.id == item.projectId }) {
            recordOwnerNote(project: project, item: item, state: .planApproved, ownerNote, context: "khi duyệt kế hoạch v\(plan.version)")
        }
    }

    /// Step 4: Execute approved plan in an isolated worktree, run verify commands, check forbidden paths, produce ResultCard.
    public func executeAndMeasure(
        project: Project,
        item: ImprovementItem,
        plan: PlanRecord,
        workerProvider: WorkerProvider,
        workerModel: String,
        workerEffort: String? = "medium",
        ownerNote: String = "",
        onLogPathReady: ((String) -> Void)? = nil,
        onStep: ((String) -> Void)? = nil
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

        recordOwnerNote(project: project, item: item, state: .working, ownerNote, context: "khi ra lệnh code vòng 1")
        let evidence = try db.listEvidence(itemId: item.id)
        let uiNotes = UINotes.pending(db: db, itemId: item.id)
        let implPacket = try BriefBuilder.buildAndWritePacket(
            paths: paths, project: project, item: item, role: .implement, evidence: evidence,
            previousPlanText: plan.cardText,
            extraInstruction: "Thực hiện đúng kế hoạch đã được duyệt trong worktree hiện tại và commit vào nhánh `\(branchName)` (không chạy được git thì cứ để file đã sửa, lab sẽ commit thay; đừng dừng lại để hỏi). Không chạm nhánh chính, không sửa đường dẫn cấm."
                + (uiNotes.isEmpty ? "" : "\n\n" + UINotes.brief(uiNotes)),
            ownerNote: ownerNote
        )

        let runRes = try pausingOnLimit(item) {
            try WorkerAdapter.run(
                paths: paths, db: db, project: project, item: item,
                role: .implement, provider: workerProvider, model: workerModel, effort: workerEffort,
                brief: implPacket.content, cwd: wtURL.path, onLogPathReady: onLogPathReady
            )
        }
        guard runRes.ok else {
            try db.transitionItem(id: item.id, to: .failed, actor: "engine", note: Self.failNote(runRes, "Worker thực thi lỗi"))
            throw WorkerError.executionFailed(Self.failNote(runRes, "Worker thất bại") + " (xem log: \(runRes.logPath))")
        }
        UINotes.markUsed(db: db, uiNotes, round: 1)

        return try finishCode(project: project, item: item, worktreePath: wtURL.path, baseCommit: baseCommit,
                              note: "Đang kiểm diff và chạy lệnh kiểm", doneNote: "Code vòng 1 xong",
                              workerReport: runRes.text, by: "\(workerProvider.displayName) · \(workerModel)", onStep: onStep)
    }

    /// After a worker run, or «Kiểm lại kết quả»: what the worker left uncommitted is committed by the lab, then the diff is
    /// checked (forbidden paths, empty), the project's verify commands run, and the result card is made.
    func finishCode(project: Project, item: ImprovementItem, worktreePath: String, baseCommit: String, note: String, doneNote: String,
                    workerReport: String? = nil, by: String = "", onStep: ((String) -> Void)? = nil) throws -> ResultCard {
        try db.transitionItem(id: item.id, to: .measuring, actor: "engine", note: note)
        onStep?("Worker xong · đang commit phần còn lại và kiểm diff")
        let sub = (try? db.getItem(id: item.id).subRound) ?? item.subRound

        var reasons: [String] = []
        var verifyLines: [String] = []
        do {
            let subject = RoundHistory.commitSubject(itemId: item.id, sub: sub, title: item.title,
                                                     planCard: (try? db.latestPlan(itemId: item.id))?.cardText,
                                                     fixed: roundPointIds(itemId: item.id, sub: sub))
            if let c = try GitInspector.commitPending(worktreePath: worktreePath,
                                                     message: "\(subject)\n\nMy Lab commit thay người code (người code không được chạy git).") {
                verifyLines.append("lab commit \(c.files) file của vòng \(sub + 1) → \(c.commit)")
                try? db.addEvent(projectId: project.id, itemId: item.id, from: ItemState.measuring.rawValue, to: ItemState.measuring.rawValue,
                                 actor: "engine", note: "Lab commit \(c.files) file của vòng \(sub + 1) (\(c.commit))")
            }
        } catch {
            reasons.append("Lab không commit được phần worker để lại: \(error.localizedDescription)")
        }

        if let workerReport, !workerReport.isEmpty {
            var r = WorkerReport(subRound: sub, by: by, text: workerReport)
            r.commit = GitInspector.headCommit(repoPath: worktreePath) ?? ""
            WorkerReports.save(db: db, projectId: project.id, itemId: item.id, r)
            EnvRuleStore(paths: paths).addProposals(EnvRules.parseProposals(workerReport),
                                                    source: "\(project.id) #\(item.id) vòng \(sub + 1) · người code", author: by)
        }
        let diff = try GitInspector.diffSummary(worktreePath: worktreePath, baseRef: baseCommit)
        // One file per round (`item-26-r2.patch`): each result card keeps the patch it was made from.
        let patchURL = paths.artifactsDir.appendingPathComponent("item-\(item.id)-r\(sub + 1).patch")
        try diff.patch.write(to: patchURL, atomically: true, encoding: .utf8)

        let violations = BriefBuilder.violatesForbiddenPaths(diff.changedFiles, kind: item.kind, evolution: project.hasEvolutionPlugin)
        if !violations.isEmpty {
            reasons.append("Chạm đường dẫn cấm: \(violations.joined(separator: ", "))")
        }
        if diff.changedFiles.isEmpty {
            reasons.append("Diff rỗng (worker không sửa file nào).")
        }

        // Files that many items touch: the lead needs to know, because a merge of another item makes the measurements of this one stale.
        let hotTouched = RoundPlanner.hotFiles(in: diff.changedFiles, hot: roundConfig(for: project).hotFiles)
        if !hotTouched.isEmpty { verifyLines.append("file dùng chung đã chạm: \(hotTouched.joined(separator: ", "))") }
        var allVerifyPassed = true
        var checkWords: [String] = []
        let verifyCommands = project.verifyCommands.sorted(by: { $0.key < $1.key })
        for (i, (name, cmd)) in verifyCommands.enumerated() {
            onStep?("Đang chạy lệnh kiểm \(i + 1)/\(verifyCommands.count): \(name)")
            let out = try? ProcessRunner.run(executable: "/bin/sh", arguments: ["-c", cmd], cwd: worktreePath, timeoutSeconds: 600)
            let ok = (out?.exitCode ?? 1) == 0
            if ok {
                verifyLines.append("\(name): ĐẠT")
            } else {
                allVerifyPassed = false
                // The whole output goes to a file next to the round's patch; the card (read by the reviewer, the next coder and
                // the owner) carries the part that says what broke.
                let printed = [out?.stdout ?? "", out?.stderr ?? ""].filter { !$0.isEmpty }.joined(separator: "\n")
                let safeName = name.replacingOccurrences(of: #"[^A-Za-z0-9_-]"#, with: "-", options: .regularExpression)
                let logURL = paths.artifactsDir.appendingPathComponent("item-\(item.id)-r\(sub + 1)-verify-\(safeName).log")
                let saved = (try? ("$ \(cmd)\n\n" + printed).write(to: logURL, atomically: true, encoding: .utf8)) != nil
                verifyLines.append(Self.failedVerifyLines(name: name, output: out, logPath: saved ? logURL.path : nil))
            }
            checkWords.append("\(name) \(ok ? "ĐẠT" : "TRƯỢT")")
        }
        if !allVerifyPassed { reasons.append("Có lệnh kiểm trượt.") }
        if verifyCommands.isEmpty { verifyLines.append(GateEvaluator.noVerifyCommandsLine) }
        if let shots = captureShots(project: project, item: item, worktreePath: worktreePath, round: sub + 1, onStep: onStep) {
            verifyLines.append(shots)
        }

        let verdict = reasons.isEmpty ? "offer" : "not_offered"
        onStep?("Đang lập thẻ kết quả")
        let card = try db.saveResultCard(
            projectId: project.id,
            itemId: item.id,
            diffStat: diff.stat.isEmpty ? "(không có thay đổi)" : diff.stat,
            patchPath: patchURL.path,
            verifySummary: verifyLines.isEmpty ? "Chưa cấu hình lệnh kiểm." : verifyLines.joined(separator: "\n"),
            verdict: verdict,
            reasons: reasons.joined(separator: "; ")
        )
        // «Code vòng 3 xong · build ĐẠT, test ĐẠT · chờ review»: no internal word («offer»), and nothing the review may contradict next.
        let checks = checkWords.isEmpty ? "chưa cấu hình lệnh kiểm" : checkWords.joined(separator: ", ")
        let outcome = reasons.isEmpty ? "chờ review" : "chưa đưa ra duyệt được: \(reasons.joined(separator: "; "))"
        try db.transitionItem(id: item.id, to: .resultReady, actor: "engine", note: "\(doneNote) · \(checks) · \(outcome)")
        return card
    }

    /// «Kiểm lại kết quả»: no worker call. Commits what is left in the worktree and makes the result card again.
    public func recheckResult(project: Project, item: ImprovementItem) throws -> ResultCard {
        guard item.state == .resultReady || item.state == .failed else {
            throw LabDBError.invalidTransition("Chỉ kiểm lại khi ticket đang chờ duyệt kết quả hoặc bị lỗi.")
        }
        guard let wt = item.worktreePath, let base = item.baseCommit, FileManager.default.fileExists(atPath: wt) else {
            throw LabDBError.invalidTransition("Ticket chưa có worktree.")
        }
        return try finishCode(project: project, item: item, worktreePath: wt, baseCommit: base,
                              note: "Sếp bấm “Kiểm lại kết quả”", doneNote: "Kiểm lại xong")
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

    /// After a merge (owner 09/12/2026: Mốc 1 of Lingora merged and «Lộ trình» still said 0/5): the milestone the ticket was
    /// born from is ticked in the repo's plan and committed on the default branch, that file only. Owner tasks («sếp dùng thử»)
    /// stay open. Nothing is done when no plan has a heading with the ticket's title, or when the owner has uncommitted edits
    /// in that file. Returns the plan's path and how many tasks were ticked.
    public func tickPlanAfterMerge(project: Project, item: ImprovementItem) -> (file: String, ticked: Int)? {
        guard let git = GitInspector.gitBinary() else { return nil }
        for candidate in ProjectRoadmap.candidates {
            guard let rel = Self.existingPath(repoPath: project.repoPath, relative: candidate) else { continue }
            let path = (project.repoPath as NSString).appendingPathComponent(rel)
            guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { continue }
            let result = ProjectRoadmap.tickMilestone(text, milestone: item.title)
            guard result.ticked > 0 else { return nil }
            let st = try? ProcessRunner.run(executable: git, arguments: ["-C", project.repoPath, "status", "--porcelain", "--", rel], timeoutSeconds: 10)
            guard let st, st.exitCode == 0, st.stdout.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            guard (try? result.text.write(toFile: path, atomically: true, encoding: .utf8)) != nil else { return nil }
            let commit = try? ProcessRunner.run(executable: git, arguments: ["-C", project.repoPath, "commit", "-m",
                                                                            "Tick \(item.title) trong \(rel) (#\(item.id) đã gộp)", "--", rel],
                                                extraEnv: GitInspector.ownerGitConfigEnv(), timeoutSeconds: 60)
            guard commit?.exitCode == 0 else {
                // Leave the file as it was rather than an uncommitted edit on the default branch.
                try? text.write(toFile: path, atomically: true, encoding: .utf8)
                return nil
            }
            return (rel, result.ticked)
        }
        return nil
    }

    /// `relative` as the file system spells it (`docs/PLAN.md` finds `docs/plan.md` on macOS; git needs the real name).
    static func existingPath(repoPath: String, relative: String) -> String? {
        var dir = repoPath
        var parts: [String] = []
        for comp in relative.split(separator: "/").map(String.init) {
            guard let names = try? FileManager.default.contentsOfDirectory(atPath: dir),
                  let real = names.first(where: { $0.lowercased() == comp.lowercased() }) else { return nil }
            parts.append(real)
            dir = (dir as NSString).appendingPathComponent(real)
        }
        return parts.joined(separator: "/")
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

    /// How a coder answers review points (owner 09/12/2026): fix what the reviewer's scenario shows, no more; a point that
    /// would need a new mechanism for a rare case, a new package or an owner's decision is answered «không sửa» with the reason,
    /// so the owner can skip it instead of paying for another round of patches.
    static let reworkRules = """
    Sửa vừa đủ:
    - Mỗi ý sửa bằng thay đổi nhỏ nhất làm hết lỗi trong tình huống người review nêu. Ưu tiên bỏ bớt hoặc làm đơn giản lại hơn là thêm một lớp mới.
    - Không dựng cơ chế mới (lớp kiểm, định dạng tệp, bước nâng cấp) để bịt một ca hiếm, và không làm tương thích với dữ liệu do các vòng trước của chính ticket này tạo ra (chưa merge nên chưa ai dùng).
    - Ý nào chỉ sửa được bằng cách như vậy, hoặc cần gói mới, hoặc cần sếp quyết, thì KHÔNG sửa: ghi ở mục BÁO CÁO TỪNG Ý «không sửa — <lý do>; <cách đơn giản hơn nếu có>» để sếp chọn Bỏ qua. Từ chối có lý do là câu trả lời đúng, không phải thiếu sót.
    """

    /// A failed verify command on the result card: the status line, where the whole log is, and what it printed about the failure.
    static func failedVerifyLines(name: String, output: CommandOutput?, logPath: String?) -> String {
        guard let output else { return "\(name): TRƯỢT (lab không chạy được lệnh)" }
        let why = output.timedOut ? "hết 600 giây, lab dừng lệnh" : "exit \(output.exitCode)"
        let printed = [output.stdout, output.stderr].filter { !$0.isEmpty }.joined(separator: "\n")
        return """
        \(name): TRƯỢT (\(why))\(logPath.map { " · log đủ: \($0)" } ?? "")
        ```
        \(TestOutput.failureExcerpt(printed))
        ```
        """
    }

    /// For the next code round: the verify commands the last round failed, with what they printed. Empty when all passed.
    /// Lingora #34: the rework brief never said Rust failed, and the coder (no Rust on its machine) could not find out.
    static func failedChecksBrief(_ verifySummary: String) -> String {
        guard verifySummary.contains(": TRƯỢT") else { return "" }
        return """
        Lệnh kiểm của lab TRƯỢT ở vòng trước. Sửa cho lệnh kiểm qua trước tiên, kể cả khi máy bạn không chạy được công cụ đó: đọc phần lệnh in ra dưới đây.
        \(verifySummary)
        """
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
        onLogPathReady: ((String) -> Void)? = nil,
        onStep: ((String) -> Void)? = nil
    ) throws -> ResultCard {
        guard item.state == .resultReady else {
            throw LabDBError.invalidTransition("Chỉ có thể yêu cầu Code lại từ trạng thái result_ready.")
        }
        guard let wtPath = item.worktreePath, let branchName = item.branch, let baseCommit = item.baseCommit else {
            throw LabDBError.invalidTransition("Mục chưa có worktree để code lại.")
        }
        let nextSub = try db.incrementSubRound(itemId: item.id)
        try db.transitionItem(id: item.id, to: .working, actor: "owner", note: reworkNote(itemId: item.id, round: nextSub, feedback: feedback))

        let evidence = try db.listEvidence(itemId: item.id)
        let prevDiff = (try? GitInspector.diffSummary(worktreePath: wtPath, baseRef: baseCommit).stat) ?? ""
        // Points the owner picked on the preview since the last round go with the review's points.
        let uiNotes = UINotes.pending(db: db, itemId: item.id)
        let feedback = uiNotes.isEmpty ? feedback : feedback + "\n\n" + UINotes.brief(uiNotes)
        let failedChecks = (try? db.latestResultCard(itemId: item.id)).map { Self.failedChecksBrief($0.verifySummary) } ?? ""
        let reworkPacket = try BriefBuilder.buildAndWritePacket(
            paths: paths,
            project: project,
            item: item,
            role: .implement,
            evidence: evidence,
            previousPlanText: plan.cardText,
            extraInstruction: "Đây là vòng code thứ \(nextSub + 1) của ticket (CODE LẠI sau review, sếp đã duyệt).\nDiff hiện tại:\n\(prevDiff)\n\n\(failedChecks.isEmpty ? "" : failedChecks + "\n\n")Góp ý cần sửa:\n\(feedback)\n\n\(Self.reworkRules)\n\nHãy sửa tiếp trong worktree hiện tại và commit vào nhánh `\(branchName)` (không chạy được git thì cứ để file đã sửa, lab sẽ commit thay)."
        )

        let runRes = try pausingOnLimit(item) {
            try WorkerAdapter.run(
                paths: paths, db: db, project: project, item: item,
                role: .implement, provider: workerProvider, model: workerModel, effort: workerEffort,
                brief: reworkPacket.content, cwd: wtPath, onLogPathReady: onLogPathReady
            )
        }
        guard runRes.ok else {
            try db.transitionItem(id: item.id, to: .failed, actor: "engine", note: Self.failNote(runRes, "Worker code lại lỗi"))
            throw WorkerError.executionFailed(Self.failNote(runRes, "Worker code lại thất bại") + " (xem log: \(runRes.logPath))")
        }
        UINotes.markUsed(db: db, uiNotes, round: nextSub + 1)

        return try finishCode(project: project, item: item, worktreePath: wtPath, baseCommit: baseCommit,
                              note: "Đang kiểm lại sau khi code lại", doneNote: "Code vòng \(nextSub + 1) xong",
                              workerReport: runRes.text, by: "\(workerProvider.displayName) · \(workerModel)", onStep: onStep)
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
    /// Reason a «PHẠM VI: ngoài» finding starts as left aside with (the owner can still bring it back with «Sửa»).
    public static let outOfScopeReason = "Ngoài phạm vi ticket: nên tách ticket riêng."

    static let soulReviewChecks = """
    1. Bản vá có làm đúng kế hoạch đã duyệt không; phần nào của kế hoạch chưa làm.
    2. Lỗi logic, ca biên, hồi quy do chính các dòng bản vá thêm hoặc sửa gây ra, kể cả ở chỗ khác đang dùng mã đó.
    3. Vi phạm bất biến N1–N6 hoặc điều cấm ở trên.
    4. Bản vá có chỉ thêm regex hay từ khóa cứng để qua đúng một ca không (không được nhận; việc hiểu ngôn ngữ thuộc về bước hiểu yêu cầu bằng model).
    5. Test đi kèm có thật sự kiểm hành vi mới không.
    6. Số đo dưới đây có đủ để nói “tốt hơn” không (N6). Thiếu số đo thì ghi vào mục CẦN SẾP HOẶC LAB, không thành phát hiện: người code không chạy được model thật. Chênh vài ca có nhãn flaky, hay khi phần mới nằm sau công tắc đang tắt, là dao động của model, không phải hồi quy của bản vá.
    7. \(overbuiltCheck)
    """

    static let genericReviewChecks = """
    1. Bản vá có làm đúng kế hoạch đã duyệt không; phần nào của kế hoạch chưa làm.
    2. Lỗi logic, ca biên, hồi quy do chính các dòng bản vá thêm hoặc sửa gây ra, kể cả ở chỗ khác đang dùng mã đó.
    3. Vi phạm điều cấm ở trên hoặc quy tắc riêng của dự án (AGENTS.md…).
    4. Có mã cứng chỉ để qua một ca test, test bị tắt hay điều kiện kiểm bị nới không.
    5. Test đi kèm có thật sự kiểm hành vi mới không.
    6. Lệnh kiểm đã chạy có đủ cho thấy bản vá đúng không. Thiếu thì nêu cần kiểm thêm gì; việc người code không tự làm được (thiết bị thật, mạng, dữ liệu thật) ghi vào mục CẦN SẾP HOẶC LAB.
    7. \(overbuiltCheck)
    """

    /// Owner 09/12/2026: the review asks for less, not more, when the patch is heavier than its plan needs.
    static let overbuiltCheck = "Bản vá có nặng hơn mức kế hoạch cần không: tự viết lại thứ thư viện hay công cụ sẵn có đã làm, lớp phòng thủ cho ca gần như không xảy ra, tương thích với dữ liệu chưa từng phát hành. Nêu ở mức nhẹ, đề nghị bỏ bớt. Đừng đề nghị thêm một lớp mới để bịt một ca hiếm."

    /// `soul`: SoulCore's review (N1–N6, Q29 regex rule, measured suites). Any other project gets the same review without them.
    static func reviewInstruction(card: ResultCard, patch: String, comparisons: [SuiteComparison], diffFile: String? = nil, diffBytes: Int = 0,
                                  testEvidence: String = "", soul: Bool = true) -> String {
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
        Bạn là người review độc lập, không phải người viết bản vá này. Thư mục làm việc hiện tại là worktree đã có bản vá: hãy đọc các file liên quan để kiểm, đừng chỉ dựa vào diff. Bạn không sửa file và không chạy lệnh ghi. Được dùng lệnh hoặc công cụ CHỈ ĐỌC để đọc mã (cat, sed -n, rg, grep, ls, git diff, git show, git log): phiên đã khoá chỉ đọc nên không cần xin phép. Đây là phiên tự động, không có ai trả lời câu hỏi: đừng hỏi lại, cứ đọc rồi kết luận.

        Kiểm theo thứ tự:
        \(soul ? Self.soulReviewChecks : Self.genericReviewChecks)

        Kết quả lệnh kiểm:
        \(card.verifySummary)
        \(testEvidence.isEmpty ? "" : "\nKết quả test của lab trên worktree\(soul ? " (PHPUnit, kỳ vọng trên tin nhắn thật)" : ""):\n\(testEvidence)\n")
        \(soul || !comparisons.isEmpty ? "\nSố đo trước/sau:\n\(measured)\n" : "")
        Diff stat:
        \(card.diffStat)

        \(patchBlock)

        Phạm vi review là ticket này, không phải cả tính năng xung quanh:
        - TRONG phạm vi: lỗi do chính bản vá gây ra, hoặc phần kế hoạch đã duyệt chưa làm hay làm sai.
        - NGOÀI phạm vi: lỗi đã có trước bản vá, hoặc đòi làm thêm điều kế hoạch không hứa (mở rộng tính năng, ca hiếm của tính năng khác). Vẫn được nêu để sếp tách ticket riêng, nhưng không được dùng để bắt code lại.
        - Cũng NGOÀI phạm vi: đòi tương thích với dữ liệu, kho, cấu hình mà các vòng TRƯỚC của chính ticket này tạo ra. Ticket chưa merge nên chưa ai dùng chúng; chỉ dữ liệu đã có trên nhánh chính mới phải giữ.

        Mức độ (đừng xếp mọi ý là «vừa»):
        - nặng: hỏng luồng chính của kế hoạch, mất hay hỏng dữ liệu, build hoặc test vỡ.
        - vừa: sai ở một ca người dùng gặp thường xuyên.
        - nhẹ: ca hiếm, thẩm mỹ, câu chữ, dọn mã.
        - Ca chỉ xảy ra khi có từ hai điều bất thường cùng lúc (mất mạng đúng giữa lúc tải, tệp bị xoá tay, lệnh hệ thống lỗi giữa chừng, dữ liệu do vòng trước tạo) là nhẹ, dù hậu quả nghe nặng.
        - Ý nặng hoặc vừa phải có dòng KỊCH BẢN: người dùng làm gì thì gặp lỗi và thấy gì. Không viết được kịch bản như vậy thì ý đó là nhẹ.

        Việc người code không làm được không phải phát hiện: đo bằng model thật, thử trên điện thoại hay thiết bị thật, cấp ngân sách, một quyết định còn chờ sếp (chốt ngưỡng, chọn quy tắc). Ghi chúng một lần trong mục `\(RoundHistory.ownerHeading):` (gạch đầu dòng, không đánh số) đặt trước dòng phán quyết. Mục này không tính vào phán quyết và không được dùng để bắt code lại.

        Trả lời bằng tiếng Việt, viết cho sếp đọc: dùng tên màn và nút người dùng thấy, hạn chế tên biến hay thuật ngữ nội bộ. Mỗi phát hiện là một mục đánh số, đúng khung sau (sếp quyết từ dòng Ý CHÍNH, nên dòng đó phải tự đủ nghĩa):
        1. [nặng|vừa|nhẹ] Ý CHÍNH: <một câu dưới 25 chữ: lỗi gì và nên làm gì; không ghi tên file>
           PHẠM VI: trong | ngoài
           NÊN: sửa | có thể bỏ qua
           KỊCH BẢN: <chỉ với ý nặng hoặc vừa: các bước người dùng làm và điều sai họ thấy>
           Chi tiết: <`đường/dẫn/file:dòng`, lập luận, cách sửa đề nghị>
        Sau các phát hiện, nêu tối đa 3 dòng về phần bạn không kiểm được; không liệt kê các lệnh đã dùng để đọc mã.

        Lệnh kiểm TRƯỢT (mục «Kết quả lệnh kiểm» ở trên có phần lệnh in ra): nêu thành một ý nặng TRONG phạm vi, trích dòng lỗi và chỉ chỗ sửa; KỊCH BẢN là lệnh kiểm đó trượt. Còn lệnh kiểm trượt thì không accept. Riêng khi phần in ra cho thấy lỗi nằm ở máy của lab (docker không chạy, mất mạng lúc tải gói, hết chỗ đĩa), ghi ở mục \(RoundHistory.ownerHeading) và phán quyết theo các ý còn lại.

        Phán quyết: revise chỉ khi còn ít nhất một phát hiện TRONG phạm vi ở mức nặng hoặc vừa, có KỊCH BẢN. Chỉ còn ý nhẹ, ý ngoài phạm vi, hay việc ở mục \(RoundHistory.ownerHeading) thì accept (các ý đó vẫn ghi ở trên). reject khi bản vá đi sai hướng so với kế hoạch.
        Dòng cuối cùng của câu trả lời phải đúng một trong ba dạng:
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

/// What the coder said at the end of a code round (what it did, what is left): shown in the ticket as its report to the owner.
public struct WorkerReport: Codable, Equatable, Sendable {
    public let subRound: Int
    public let by: String
    public let text: String
    public var at: String = ISO8601DateFormatter().string(from: Date())
    /// The worktree's commit at the end of the round (the code the round's tests and review are about).
    public var commit: String = ""

    public init(subRound: Int, by: String, text: String) {
        self.subRound = subRound; self.by = by; self.text = text
    }

    enum CodingKeys: String, CodingKey { case subRound, by, text, at, commit }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        subRound = try c.decode(Int.self, forKey: .subRound)
        by = (try? c.decode(String.self, forKey: .by)) ?? ""
        text = (try? c.decode(String.self, forKey: .text)) ?? ""
        at = (try? c.decode(String.self, forKey: .at)) ?? ""
        commit = (try? c.decode(String.self, forKey: .commit)) ?? ""
    }
}

public enum WorkerReports {
    public static let recordKind = "worker_report"

    public static func save(db: LabDatabase, projectId: String, itemId: Int64, _ r: WorkerReport) {
        guard let data = try? JSONEncoder().encode(r) else { return }
        _ = try? db.appendRecord(projectId: projectId, itemId: itemId, kind: recordKind, payloadJSON: String(decoding: data, as: UTF8.self))
    }

    public static func all(db: LabDatabase, itemId: Int64) -> [WorkerReport] {
        ((try? db.records(kind: recordKind, itemId: itemId)) ?? []).compactMap { try? JSONDecoder().decode(WorkerReport.self, from: Data($0.payloadJSON.utf8)) }
    }
}
