import Foundation
import Testing
@testable import SoulLabKit

@Suite("SoulLabKit Core Tests")
struct SoulLabKitTests {
    @Test("Parse evolution level & progress from config/soul.php")
    func parseEvolutionConfig() {
        let php = """
        return [
            'evolution' => ['level' => 3, 'progress' => 50],
        ];
        """
        let res = SoulEvolutionParser.parseEvolutionConfig(phpText: php)
        #expect(res.level == 3)
        #expect(res.progress == 50)
    }

    @Test("Parse state.md, levels.md, and decisions.md")
    func parseStateLevelsAndDecisions() {
        let stateMd = """
        Cập nhật: 20/11/2026, cuối phiên.

        ## Đang ở đâu
        - Soul ở cấp 3 / 7, tiến độ 50%.
        - Docker đang chạy.

        ## Việc kế tiếp, theo thứ tự sếp chốt
        | # | Việc | Trạng thái và bằng chứng | Bước kế |
        |---|---|---|---|
        | 1 | Code lab | Chưa bắt đầu | Viết Swift |

        ## Chờ sếp quyết
        - Duyệt 25 biến thể.
        """
        let st = SoulEvolutionParser.parseStateMarkdown(stateMd)
        #expect(st.updatedAt == "20/11/2026, cuối phiên.")
        #expect(st.whereWeAre.count == 2)
        #expect(st.nextSteps.count == 1)
        #expect(st.nextSteps[0].task == "Code lab")
        #expect(st.waitingOwner == ["Duyệt 25 biến thể."])

        let levelsMd = """
        ## Soul đang ở cấp 3, tiến độ 50%
        | Cấp | Tên | Sếp dùng Soul thế nào | Trạng thái |
        |---|---|---|---|
        | 1 | Chatbot phản xạ | Hỏi, Soul trả lời | Đã qua |
        | 3 | Trợ lý thực thi | Ra lệnh từng việc | **Đang ở đây** |

        ### Cấp 3 — Trợ lý thực thi
        | Cửa phải qua | Ngưỡng | Hiện có | Điểm |
        |---|---|---|---:|
        | Độ tin cậy | ≥ 98% | Chưa đo | 5/25 |
        | Bộ 20 việc đơn | ≥ 90% | 19/20 | 23/25 |
        """
        let lv = SoulEvolutionParser.parseLevelsMarkdown(levelsMd)
        #expect(lv.levels.count == 2)
        #expect(lv.level3Gates.count == 2)
        #expect(lv.level3Gates[0].score == 5)
        #expect(lv.level3Gates[1].score == 23)

        let decisionsMd = """
        ## Nguyên tắc gốc
        | Mã | Nguyên tắc | Từ |
        |---|---|---|
        | N1 | Giữ bản chất | AGENTS.md |

        ## Quyết định đã chốt
        | Mã | Ngày | Quyết định |
        |---|---|---|
        | Q21 | 20/11 | Lab viết bằng Swift |
        """
        let decs = SoulEvolutionParser.parseDecisionsMarkdown(decisionsMd)
        #expect(decs.count == 2)
        #expect(decs[0].isPrinciple == true)
        #expect(decs[1].code == "Q21")
        #expect(decs[1].isPrinciple == false)
    }

    @Test("Database state machine, project_id isolation, and owner-only invariants")
    func databaseStateMachineAndInvariants() throws {
        let db = try LabDatabase(path: ":memory:")
        let p1 = Project(id: "soulcore", name: "SoulCore", repoPath: "/tmp/soulcore", plugins: ["evolution"])
        let p2 = Project(id: "other", name: "Other", repoPath: "/tmp/other")
        try db.upsertProject(p1)
        try db.upsertProject(p2)

        let item = try db.createItem(projectId: "soulcore", title: "Sửa cổng tra web", summary: "Chi tiết lỗi", kind: .fix)
        #expect(item.state == .draft)
        #expect(try db.listItems(projectId: "soulcore").count == 1)
        #expect(try db.listItems(projectId: "other").count == 0)

        // Engine cannot jump directly to working without owner approval
        #expect(throws: Error.self) {
            try db.transitionItem(id: item.id, to: .working, actor: "engine")
        }

        // Engine cannot approve plan
        #expect(throws: Error.self) {
            try db.transitionItem(id: item.id, to: .planApproved, actor: "engine")
        }

        // Valid lifecycle
        try db.transitionItem(id: item.id, to: .planning, actor: "owner", note: "Start")
        try db.transitionItem(id: item.id, to: .planReady, actor: "engine", note: "Ready")
        try db.transitionItem(id: item.id, to: .planApproved, actor: "owner", note: "Approved")
        try db.transitionItem(id: item.id, to: .working, actor: "engine", note: "Work")
        try db.transitionItem(id: item.id, to: .measuring, actor: "engine", note: "Measure")
        try db.transitionItem(id: item.id, to: .resultReady, actor: "engine", note: "Done")

        // Engine cannot merge
        #expect(throws: Error.self) {
            try db.transitionItem(id: item.id, to: .merged, actor: "engine")
        }

        // Owner can merge
        try db.transitionItem(id: item.id, to: .merged, actor: "owner", note: "Merge")
        let events = try db.listItemEvents(itemId: item.id)
        #expect(events.count == 8)

        // Next cycle auto-increments after merge, and sub-round increments cleanly
        #expect(db.nextCycleNumber(projectId: "soulcore") == 2)
        let item2 = try db.createItem(projectId: "soulcore", title: "Vòng 2", summary: "Test", kind: .fix)
        #expect(item2.cycleLabel == "Vòng 2")
        let sub = try db.incrementSubRound(itemId: item2.id)
        #expect(sub == 1)
        let reloaded = try db.getItem(id: item2.id)
        #expect(reloaded.cycleLabel == "Vòng 2.1")
        #expect(WorkerProvider.claude.displayName == "Claude")
        #expect(WorkerProvider.agy.displayName == "Gemini")
    }

    @Test("Memory reviews (đúng/oan) and data policy gate")
    func memoryReviewsAndPolicyEvents() throws {
        let db = try LabDatabase(path: ":memory:")
        try db.upsertProject(Project(id: "soulcore", name: "SoulCore", repoPath: "/tmp/soulcore", dataPolicy: .askFirst))

        try db.setMemoryReview(projectId: "soulcore", candidateId: 101, verdict: "oan", note: "Đủ bằng chứng")
        try db.setMemoryReview(projectId: "soulcore", candidateId: 102, verdict: "dung", note: "Model bịa số")
        let reviews = try db.listMemoryReviews(projectId: "soulcore")
        #expect(reviews[101]?.verdict == "oan")
        #expect(reviews[102]?.verdict == "dung")

        let proj = try db.listProjects()[0]
        #expect(throws: Error.self) {
            try WorkerAdapter.checkDataPolicy(project: proj, provider: .claude, model: "sonnet", db: db)
        }
        try db.recordPolicyEvent(projectId: "soulcore", provider: "claude", model: "sonnet", decision: "allow")
        try WorkerAdapter.checkDataPolicy(project: proj, provider: .claude, model: "sonnet", db: db)
    }

    @Test("SecretMasker redacts credentials and BriefBuilder blocks forbidden paths")
    func secretMaskerAndForbiddenPaths() {
        let raw = "token=abcdef1234567890 and key sk-1234567890abcdef12345"
        let masked = SecretMasker.mask(raw)
        #expect(!masked.contains("abcdef1234567890"))
        #expect(!masked.contains("sk-1234567890"))
        #expect(masked.contains("[ĐÃ CHE BÍ MẬT]"))

        let violations = BriefBuilder.violatesForbiddenPaths(["app/Services/Chat.php", "eval/base-suite-v1.json", ".env"])
        #expect(violations == ["eval/base-suite-v1.json", ".env"])
    }

    @Test("Worker CLI arguments never pass --dangerously-skip-permissions")
    func workerArgumentsNeverSkipPermissions() {
        for provider in WorkerProvider.allCases {
            for role in WorkerRole.allCases {
                let args = WorkerAdapter.buildArguments(provider: provider, role: role, model: "sonnet", effort: "medium")
                #expect(!args.contains("--dangerously-skip-permissions"))
            }
        }
        let readClaude = WorkerAdapter.buildArguments(provider: .claude, role: .propose, model: "sonnet", effort: "medium")
        #expect(readClaude.contains("--safe-mode"))
        #expect(readClaude.contains("Read,Grep,Glob"))

        let agyParsed = WorkerAdapter.parseAgyModels("gemini-4-neon-high\tGemini 4 Neon High\ngemini-pro-orchestrator-neon\tOrchestrator\n")
        #expect(agyParsed.count == 2)
        #expect(agyParsed[0].supportsEffortFlag == false)
        #expect(agyParsed[1].supportsEffortFlag == true)
    }

    @Test("Git worktree porcelain parser and percentile math")
    func worktreeParserAndPercentile() {
        let porcelain = """
        worktree /Users/test/soul-core
        HEAD abcdef1234567
        branch refs/heads/main

        worktree /Users/test/.soul-lab/worktrees/soulcore/item-1
        HEAD 1234567abcdef
        branch refs/heads/lab/item-1-fix
        """
        let list = GitInspector.parseWorktrees(porcelain, mainRepoPath: "/Users/test/soul-core")
        #expect(list.count == 2)
        #expect(list[0].isMain == true)
        #expect(list[1].branch == "lab/item-1-fix")

        #expect(SoulMySQLClient.percentile([100, 200, 300, 400, 500], 0.50) == 300)
        #expect(SoulMySQLClient.percentile([100, 200, 300, 400, 500], 0.95) == 400)
    }

    @Test("Parse recent lead-log entries in reverse chronological order")
    func parseLeadLog() {
        let md = """
        ## 19/11/2026 — Vòng 6 tự chẩn đoán
        - Điểm 9/18 ổn định.
        - Báo nhầm 0%.

        ## 20/11/2026 — Bộ nền 19/20 trên main
        - Đạt 19/20 (95%).
        - Bật xuất PDF/DOCX.
        """
        let entries = SoulEvolutionParser.parseLeadLogMarkdown(md, limit: 5)
        #expect(entries.count == 2)
        #expect(entries[0].date == "20/11/2026")
        #expect(entries[0].title == "Bộ nền 19/20 trên main")
        #expect(entries[0].bullets.count == 2)
    }

    @Test("BaseSuiteComparator detects regressions and improvements accurately")
    func baseSuiteComparatorAndVariants() throws {
        let beforeJSON = """
        { "passed": 2, "total": 3, "cases": [
            {"id": "C1", "passed": true},
            {"id": "C2", "passed": true},
            {"id": "C3", "passed": false}
        ]}
        """
        let afterJSON = """
        { "passed": 2, "total": 3, "cases": [
            {"id": "C1", "passed": true},
            {"id": "C2", "passed": false},
            {"id": "C3", "passed": true}
        ]}
        """
        let b = try #require(BaseSuiteComparator.parseResultJSON(Data(beforeJSON.utf8), phase: "before", commit: "aaa", resultPath: "/tmp/b.json"))
        let a = try #require(BaseSuiteComparator.parseResultJSON(Data(afterJSON.utf8), phase: "after", commit: "bbb", resultPath: "/tmp/a.json"))
        let cmp = BaseSuiteComparator.compare(before: b, after: a)
        #expect(cmp.hasRegression == true)
        #expect(cmp.improvedCount == 1)
        #expect(cmp.regressedCount == 1)

        let variantsJSON = """
        { "groups": [{ "id": "G1", "title": "Cổng lọc", "variants": [{
            "id": "G1-1", "seed_turns": "505", "failure": "chặn nhầm", "difficulty": "dễ", "kind": "gate_probe",
            "gate_probe": { "public": [{ "owner": "hỏi bóng đá", "query": "lịch thi đấu" }] }
        }]}]}
        """
        let vars = SoulEvolutionParser.parseVariantsJSON(Data(variantsJSON.utf8))
        #expect(vars.count == 1)
        #expect(vars[0].id == "G1-1")
        #expect(vars[0].samplePrompt.contains("lịch thi đấu"))

        let db = try LabDatabase(path: ":memory:")
        try db.upsertProject(Project(id: "soulcore", name: "SoulCore", repoPath: "/tmp/sc"))
        try db.setVariantReview(projectId: "soulcore", variantId: "G1-1", verdict: "approved")
        let reviews = try db.listVariantReviews(projectId: "soulcore")
        #expect(reviews["G1-1"]?.verdict == "approved")
    }
}
