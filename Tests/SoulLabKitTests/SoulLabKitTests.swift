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
        // Owner 02/12/2026: the lab's batch is “Đợt”, a code → review round of a ticket is “Vòng 1, 2, 3”.
        #expect(item2.cycleLabel == "Đợt 2" && item2.codeRoundLabel == "Vòng 1")
        let sub = try db.incrementSubRound(itemId: item2.id)
        #expect(sub == 1)
        let reloaded = try db.getItem(id: item2.id)
        #expect(reloaded.cycleLabel == "Đợt 2" && reloaded.codeRoundLabel == "Vòng 2")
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

        // Q33: items of kind `eval` may change the suites and their scripts, never the always-forbidden paths.
        let evalItem = BriefBuilder.violatesForbiddenPaths(
            ["eval/base-suite-v1.json", "scripts/eval/base-suite.php", ".env", ".claude/agents/soul-evaluator.md", "storage/app/private/x"],
            kind: .eval
        )
        #expect(evalItem == [".env", ".claude/agents/soul-evaluator.md", "storage/app/private/x"])
        #expect(BriefBuilder.violatesForbiddenPaths(["scripts/eval/base-suite.php"], kind: .fix) == ["scripts/eval/base-suite.php"])
    }

    @Test("Codex: exec reads the prompt from stdin, sandbox follows the role, JSONL answer and usage are read")
    func codexInvocationAndParsing() {
        #expect(WorkerProvider.codex.displayName == "Codex")
        let read = WorkerAdapter.invocation(provider: .codex, role: .review, model: "gpt-6-luna", effort: nil, prompt: "BRIEF")
        #expect(read.arguments.first == "exec")
        #expect(read.arguments.last == "-")
        #expect(read.stdin == "BRIEF")
        #expect(!read.arguments.contains("BRIEF"))
        #expect(read.arguments.contains("read-only"))
        #expect(read.arguments.contains("--ignore-user-config"))
        // The session must reach ~/.codex/sessions: codex-server and Ledge read Codex usage from it.
        #expect(!read.arguments.contains("--ephemeral"))
        #expect(!WorkerAdapter.buildArguments(provider: .claude, role: .review, model: "m", effort: nil).contains("--no-session-persistence"))
        #expect(!read.arguments.contains { $0.hasPrefix("--dangerously") })
        let write = WorkerAdapter.buildArguments(provider: .codex, role: .implement, model: "gpt-6-luna", effort: "max")
        #expect(write.contains("workspace-write"))
        #expect(write.contains("model_reasoning_effort=\"max\""))

        // Real `codex exec --json` output from 01/12/2026.
        let ok = WorkerAdapter.parseOutput(provider: .codex, stdout: """
        {"type":"thread.started","thread_id":"t"}
        {"type":"turn.started"}
        {"type":"item.completed","item":{"id":"item_0","type":"agent_message","text":"OK"}}
        {"type":"turn.completed","usage":{"input_tokens":18516,"cached_input_tokens":11520,"output_tokens":5,"reasoning_output_tokens":2}}
        """)
        #expect(ok.succeeded)
        #expect(ok.text == "OK")
        #expect(ok.tokensIn == 18516)
        #expect(ok.usage.cached == 11520)
        #expect(ok.tokensOut == 5)
        let failed = WorkerAdapter.parseOutput(provider: .codex, stdout: """
        {"type":"item.completed","item":{"id":"item_0","type":"agent_message","text":"partial"}}
        {"type":"turn.failed","error":{"message":"usage limit"}}
        """)
        #expect(!failed.succeeded)

        let cache = #"{"models":[{"slug":"gpt-6.1-terra","display_name":"GPT-6.1 Terra","visibility":"list","priority":3},{"slug":"gpt-reserve","display_name":"GPT-Reserve","visibility":"hide","priority":4},{"slug":"gpt-6.2-sol","display_name":"GPT-6.2-Sol","visibility":"list","priority":1}]}"#
        let models = WorkerAdapter.parseCodexModelsCache(Data(cache.utf8))
        #expect(models.map(\.id) == ["gpt-6.2-sol", "gpt-6.1-terra"])
        #expect(models.first?.label == "GPT-6.2-Sol")
    }

    @Test("Claude stream-json: answer from the result line, cache tokens counted, a cut-off stream still reports its tokens")
    func claudeStreamParsing() {
        let args = WorkerAdapter.buildArguments(provider: .claude, role: .propose, model: "claude-haiku-5-5", effort: nil)
        #expect(args.contains("stream-json"))
        #expect(args.contains("--verbose"))
        // Real stream of 01/12/2026 (trimmed).
        let msg = #"{"type":"assistant","message":{"id":"msg_1","content":[{"type":"text","text":"OK"}],"usage":{"input_tokens":2,"cache_creation_input_tokens":2821,"cache_read_input_tokens":1670,"output_tokens":4}}}"#
        let result = #"{"type":"result","is_error":false,"result":"OK","total_cost_usd":0.0007,"usage":{"input_tokens":2,"cache_creation_input_tokens":2821,"cache_read_input_tokens":1670,"output_tokens":4}}"#
        let full = WorkerAdapter.parseCLIJSON(#"{"type":"system","subtype":"init"}"# + "\n" + msg + "\n" + result)
        #expect(full.succeeded)
        #expect(full.text == "OK")
        #expect(full.usage == TokenUsage(input: 4493, cached: 1670, output: 4))
        let cut = WorkerAdapter.parseCLIJSON(msg + "\n" + msg)
        #expect(!cut.succeeded)
        #expect(cut.usage.input == 4493)   // the same message twice counts once
        #expect(WorkerAdapter.liveUsage(provider: .claude, logText: msg).output == 4)
        let readable = WorkerAdapter.readableLog(msg + "\nplain stderr\n" + result)
        #expect(readable.contains("Claude: OK"))
        #expect(readable.contains("plain stderr"))
    }

    @Test("Prices from codex-server models.json: aliases and agy effort suffixes find their model, cached input is cheaper")
    func priceBook() {
        let json = #"{"checked_on":"2026-10-02","models":[{"id":"claude-sonnet-5-5","specs":{"api_price":{"input_per_million":2,"cached_input_per_million":0.1,"output_per_million":10}}},{"id":"gemini-4-hydrogen","specs":{"api_price":{"input_per_million":1.5,"cached_input_per_million":0.075,"output_per_million":7.5}}},{"id":"grok-4.7","specs":{}}]}"#
        let book = PriceBook.parse(Data(json.utf8))
        #expect(book.prices.count == 2)
        #expect(book.checkedOn == "2026-10-02")
        #expect(book.price(for: "sonnet") != nil)
        #expect(book.price(for: "gemini-4-hydrogen-high")?.input == 1.5)
        #expect(book.price(for: "claude-sonnet-5-5-medium") != nil)
        #expect(book.price(for: "grok-4.7") == nil)
        let cost = book.cost(model: "claude-sonnet-5-5", usage: TokenUsage(input: 1_000_000, cached: 500_000, output: 100_000)) ?? -1
        #expect(abs(cost - (1.0 + 0.05 + 1.0)) < 0.000001)
        #expect(0.00071.usdText == "$0.0007")
        #expect(1.234.usdText == "$1.23")
    }

    @Test("So sánh: answers of single and multi-turn tasks, level of the day, one per level")
    func answerHistory() throws {
        let json = #"{"suite":"base-suite-v1","model":"gpt-6-luna","run_started":"2026-12-01T05:28:45+00:00","runs":[{"rows":[{"id":"GUESS","ability":"đoán","input":"Đố em sếp đang làm gì?","answer":"Em đoán sếp đang làm việc ạ","pass":true},{"id":"MULTI","turns":[{"input":"a","answer":"b"},{"input":"c","answer":"d"}],"pass":false},{"id":"NEVER-RAN","input":"x","answer":""}]}]}"#
        let rows = AnswerHistory.parse(Data(json.utf8), resultPath: "/tmp/r/result.json")
        #expect(rows.map(\.task) == ["GUESS", "MULTI"])
        #expect(rows[0].sample.turns.first?.answer == "Em đoán sếp đang làm việc ạ")
        #expect(rows[1].sample.turns.count == 2)
        #expect(rows[1].sample.pass == false)

        #expect(LevelTimeline.parseHeading("## Soul đang ở cấp 3, tiến độ 71%")! == (3, 71))
        let d = { (s: String) in ISO8601DateFormatter().date(from: s)! }
        let tl = LevelTimeline(entries: [.init(date: d("2026-11-20T00:00:00Z"), level: 3, progress: 50), .init(date: d("2026-11-28T00:00:00Z"), level: 3, progress: 71)])
        #expect(tl.label(at: d("2026-11-25T00:00:00Z")) == "Cấp 3 · 50%")
        #expect(tl.label(at: d("2026-11-01T00:00:00Z")) == nil)

        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("answers-\(UUID().uuidString)")
        for (i, started) in ["2026-11-21T00:00:00Z", "2026-11-29T00:00:00Z", "2026-11-30T00:00:00Z"].enumerated() {
            let sub = dir.appendingPathComponent("run\(i)")
            try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
            let body = json.replacingOccurrences(of: "2026-12-01T05:28:45+00:00", with: started)
            try Data(body.utf8).write(to: sub.appendingPathComponent("result.json"))
        }
        let tasks = AnswerHistory.scan(roots: [dir], timeline: tl)
        let guess = try #require(tasks.first { $0.id == "GUESS" })
        #expect(guess.samples.count == 3)
        #expect(guess.samples.first?.levelLabel == "Cấp 3 · 71%")
        #expect(AnswerHistory.latestPerLevel(guess.samples).map(\.levelLabel) == ["Cấp 3 · 71%", "Cấp 3 · 50%"])
    }

    @Test("Codex errors read as a sentence; the account's Codex model comes first")
    func codexErrorsAndDefaultModel() {
        // Real output of 01/12/2026 for a model the ChatGPT account cannot use.
        let out = WorkerAdapter.parseCodexJSONL(#"""
        {"type":"thread.started","thread_id":"t"}
        {"type":"item.completed","item":{"id":"item_0","type":"error","message":"Model metadata for `gpt-6.2-sol` not found."}}
        {"type":"turn.started"}
        {"type":"turn.failed","error":{"message":"{\"type\":\"error\",\"status\":400,\"error\":{\"type\":\"invalid_request_error\",\"message\":\"The 'gpt-6.2-sol' model is not supported when using Codex with a ChatGPT account.\"}}"}}
        """#)
        #expect(!out.succeeded)
        #expect(out.text == "HTTP 400: The 'gpt-6.2-sol' model is not supported when using Codex with a ChatGPT account.")
        #expect(WorkerAdapter.codexDefaultModel(fromConfig: "model = \"gpt-6.1-terra\"\nmodel_reasoning_effort = \"medium\"\n[projects.\"x\"]\nmodel = \"no\"") == "gpt-6.1-terra")
        #expect(WorkerAdapter.codexDefaultModel(fromConfig: "[a]\nmodel = \"x\"") == nil)
    }

    @Test("The newest Codex CLI of the Codex app comes before the older copy inside ChatGPT.app")
    func codexNewestBinary() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("codexhome-\(UUID().uuidString)").path
        for v in ["0.99.0-aarch64-apple-darwin", "0.172.0-aarch64-apple-darwin", "0.171.0-aarch64-apple-darwin"] {
            try FileManager.default.createDirectory(atPath: "\(home)/.codex/packages/app-server-daemon/releases/\(v)/bin", withIntermediateDirectories: true)
        }
        let c = WorkerAdapter.codexCandidates(home: home)
        #expect(c.first?.contains("0.172.0") == true)
        #expect(c[1].contains("0.171.0") && c[2].contains("0.99.0"))
        #expect(c.last == "/Applications/ChatGPT.app/Contents/Resources/codex-cli/bin/codex")
    }

    @Test("Claude models carry real names and old aliases map to full IDs")
    func claudeModelNames() {
        #expect(WorkerAdapter.listModels(for: .claude).map(\.label) == ["Fable 5.2", "Opus 5.5", "Sonnet 5.5", "Haiku 5.5"])
        #expect(WorkerAdapter.normalizedModelID("sonnet", provider: .claude) == "claude-sonnet-5-5")
        #expect(WorkerAdapter.normalizedModelID("fable", provider: .claude) == "claude-fable-5-2")
        #expect(WorkerAdapter.normalizedModelID("gemini-4-neon-high", provider: .agy) == "gemini-4-neon-high")
    }

    @Test("Worker CLI arguments never pass --dangerously-skip-permissions")
    func workerArgumentsNeverSkipPermissions() {
        for provider in WorkerProvider.allCases {
            for role in WorkerRole.allCases {
                for mode in WorkerPermissionMode.allCases {
                    let args = WorkerAdapter.buildArguments(provider: provider, role: role, model: "sonnet", effort: "medium", permission: mode)
                    #expect(!args.contains("--dangerously-skip-permissions"))
                    #expect(!args.contains("--dangerously-bypass-approvals-and-sandbox"))
                }
            }
        }
        let readClaude = WorkerAdapter.buildArguments(provider: .claude, role: .propose, model: "sonnet", effort: "medium")
        #expect(readClaude.contains("--safe-mode"))
        #expect(readClaude.contains("Read,Grep,Glob"))

        // agy takes the argument right after -p as the prompt; claude reads the prompt from stdin.
        let agyCall = WorkerAdapter.invocation(provider: .agy, role: .review, model: "gemini-4-neon-medium", effort: nil, prompt: "BRIEF")
        #expect(Array(agyCall.arguments.prefix(2)) == ["-p", "BRIEF"])
        #expect(agyCall.arguments.filter { $0 == "-p" }.count == 1)
        #expect(agyCall.arguments.contains("plan"))
        #expect(agyCall.stdin == nil)
        let claudeCall = WorkerAdapter.invocation(provider: .claude, role: .review, model: "sonnet", effort: "medium", prompt: "BRIEF")
        #expect(claudeCall.arguments.first == "-p")
        #expect(!claudeCall.arguments.contains("BRIEF"))
        #expect(claudeCall.stdin == "BRIEF")

        // Real output shapes of both CLIs; an error printed with exit 0 is not a success.
        let agyOut = WorkerAdapter.parseCLIJSON(#"{"conversation_id":"c","status":"SUCCESS","response":"OK\nPHÁN QUYẾT: accept\n","usage":{"input_tokens":11565,"output_tokens":415}}"#)
        #expect(agyOut.succeeded)
        #expect(agyOut.text.contains("PHÁN QUYẾT: accept"))
        #expect(agyOut.tokensIn == 11565)
        let claudeOut = WorkerAdapter.parseCLIJSON(#"{"type":"result","is_error":false,"result":"OK","usage":{"input_tokens":2,"output_tokens":19}}"#)
        #expect(claudeOut.succeeded)
        #expect(claudeOut.tokensOut == 19)
        #expect(!WorkerAdapter.parseCLIJSON(#"Error: -p took "--model" as its prompt"#).succeeded)
        #expect(!WorkerAdapter.parseCLIJSON(#"{"type":"result","is_error":true,"result":"boom"}"#).succeeded)
        #expect(!WorkerAdapter.parseCLIJSON(#"{"status":"FAILED","response":"x"}"#).succeeded)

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

    /// Shape copied from a real `storage/app/private/eval/base-suite/<run>/result.json` (fields trimmed).
    static func realResultJSON(runs: [[(String, Bool)]], finished: Bool = true) -> Data {
        let runObjects: [[String: Any]] = runs.enumerated().map { index, rows in
            [
                "n": index + 1,
                "rows": rows.map { ["id": $0.0, "ability": "x", "kind": "chat", "status": "completed", "pass": $0.1, "fail": $0.1 ? [] : ["thiếu nút"]] as [String: Any] },
                "calls": 9,
                "summary": ["pass": rows.filter { $0.1 }.count, "total": rows.count],
            ]
        }
        var root: [String: Any] = ["suite": "base-suite-v1", "model": "claude-haiku-5-5", "cap": 60, "repeat": runs.count, "runs": runObjects]
        if finished {
            root["completed"] = true
            root["run_finished"] = "2026-11-20T09:55:00+00:00"
        }
        return try! JSONSerialization.data(withJSONObject: root)
    }

    @Test("Real result.json shape (runs/rows/pass) is parsed, and a regression is found in it")
    func realResultShape() throws {
        let before = try #require(BaseSuiteComparator.parseResultJSON(
            Self.realResultJSON(runs: [[("CHAT-1", true), ("TOOL-1", true), ("MEM-1", false)]]),
            phase: "before", commit: "aaa1111", resultPath: "/tmp/b.json"
        ))
        #expect(before.score == 2)
        #expect(before.total == 3)
        #expect(before.perCase == ["CHAT-1": true, "TOOL-1": true, "MEM-1": false])
        #expect(before.suite == "base")

        // --repeat=2: a case passes only when it passes in both runs.
        let after = try #require(BaseSuiteComparator.parseResultJSON(
            Self.realResultJSON(runs: [[("CHAT-1", true), ("TOOL-1", true), ("MEM-1", true)], [("CHAT-1", true), ("TOOL-1", false), ("MEM-1", true)]]),
            phase: "after", commit: "bbb2222", resultPath: "/tmp/a.json"
        ))
        #expect(after.score == 2)
        #expect(after.perCase["TOOL-1"] == false)

        let cmp = BaseSuiteComparator.compare(before: before, after: after)
        #expect(cmp.hasRegression)
        #expect(cmp.regressedCount == 1)
        #expect(cmp.improvedCount == 1)

        #expect(BaseSuiteComparator.isFinished(Self.realResultJSON(runs: [[("CHAT-1", true)]])))
        #expect(!BaseSuiteComparator.isFinished(Self.realResultJSON(runs: [[("CHAT-1", true)]], finished: false)))

        // Optional check against a real file: SOUL_LAB_REAL_RESULT=/path/to/result.json swift test
        if let path = ProcessInfo.processInfo.environment["SOUL_LAB_REAL_RESULT"] {
            let data = try Data(contentsOf: URL(fileURLWithPath: path))
            let real = try #require(BaseSuiteComparator.parseResultJSON(data, phase: "before", commit: "x", resultPath: path))
            #expect(real.total > 0)
            print("REAL \(path): \(real.score)/\(real.total) finished=\(BaseSuiteComparator.isFinished(data))")
        }
    }

    @Test("Merge is blocked by a regression in any suite and by a stale after-run; missing cases are reported")
    func mergeBlockersAcrossSuites() throws {
        func run(_ phase: String, _ suite: String, _ commit: String, _ cases: [String: Bool]) -> BaseSuiteRun {
            BaseSuiteRun(phase: phase, commit: commit, score: cases.values.filter { $0 }.count, total: cases.count, perCase: cases, resultPath: "/tmp/r.json", recordedAt: "t", suite: suite)
        }
        let db = try LabDatabase(path: ":memory:")
        try db.upsertProject(Project(id: "soulcore", name: "SoulCore", repoPath: "/tmp/sc"))
        let item = try db.createItem(projectId: "soulcore", title: "Sửa X", summary: "", kind: .fix)
        try db.saveMeasurement(projectId: "soulcore", itemId: item.id, run: run("before", "base", "main111", ["A": true, "B": true, "C": false]))
        try db.saveMeasurement(projectId: "soulcore", itemId: item.id, run: run("after", "base", "wt22222", ["A": true, "C": true]))
        try db.saveMeasurement(projectId: "soulcore", itemId: item.id, run: run("before", "intent", "main111", ["I1": true]))
        try db.saveMeasurement(projectId: "soulcore", itemId: item.id, run: run("after", "intent", "wt22222", ["I1": false]))

        let comparisons = BaseSuiteComparator.compareBySuite(try db.listMeasurements(itemId: item.id))
        #expect(comparisons.map(\.suite) == ["base", "intent"])
        #expect(comparisons[0].regressedCount == 0)
        #expect(comparisons[0].improvedCount == 1)
        #expect(comparisons[0].missingCount == 1)
        #expect(comparisons[1].regressedCount == 1)

        let fresh = BaseSuiteComparator.mergeBlockers(comparisons, worktreeHead: "wt22222")
        #expect(fresh.count == 1)
        #expect(fresh[0].contains("intent"))
        #expect(fresh[0].contains("I1"))

        // The worker committed again after the after-run: both suites must be measured again.
        let stale = BaseSuiteComparator.mergeBlockers(comparisons, worktreeHead: "wt33333")
        #expect(stale.count == 3)

        #expect(BaseSuiteComparator.mergeBlockers([], worktreeHead: "wt22222").isEmpty)
    }

    @Test("Independent review: verdict line, storage, reviewer must differ from implementer, old verify defaults replaced")
    func reviewAndVerifyDefaults() throws {
        #expect(ImprovementEngine.parseReviewVerdict("Phát hiện 1…\nPHÁN QUYẾT: revise") == "revise")
        #expect(ImprovementEngine.parseReviewVerdict("ổn\n**Phán quyết: ACCEPT**\n") == "accept")
        #expect(ImprovementEngine.parseReviewVerdict("Không có dòng cuối theo mẫu") == "unknown")
        #expect(ImprovementEngine.parseReviewVerdict("PHÁN QUYẾT: chưa rõ") == "unknown")

        let db = try LabDatabase(path: ":memory:")
        var legacy = Project(id: "soulcore", name: "SoulCore", repoPath: "/tmp/sc", plugins: ["evolution"])
        legacy.verifyCommands = LabDatabase.legacySoulCoreVerifyCommands
        try db.upsertProject(legacy)
        var custom = Project(id: "other", name: "Other", repoPath: "/tmp/o")
        custom.verifyCommands = ["test": "swift test"]
        try db.upsertProject(custom)
        try db.seedDefaultSoulCoreIfNeeded(soulCorePath: "/tmp/sc")
        let projects = try db.listProjects()
        #expect(projects.first { $0.id == "soulcore" }?.verifyCommands == LabDatabase.defaultSoulCoreVerifyCommands)
        #expect(projects.first { $0.id == "other" }?.verifyCommands == ["test": "swift test"])
        for command in LabDatabase.defaultSoulCoreVerifyCommands.values {
            #expect(!command.contains("compose exec"))
            #expect(!command.contains("base-suite"))
        }

        let item = try db.createItem(projectId: "soulcore", title: "Sửa Y", summary: "", kind: .fix)
        #expect(try db.lastImplementer(itemId: item.id) == nil)
        try db.recordJob(projectId: "soulcore", itemId: item.id, kind: "implement", state: "succeeded", provider: "claude", model: "sonnet", effort: "medium", cwd: "/tmp", logPath: "/tmp/l", exitCode: 0, tokensIn: 1, tokensOut: 1, durationMs: 1)
        let impl = try #require(try db.lastImplementer(itemId: item.id))
        #expect(impl.provider == "claude")
        #expect(impl.model == "sonnet")

        let saved = try db.saveReview(projectId: "soulcore", itemId: item.id, subRound: 0, provider: "agy", model: "gemini-4-neon-medium", commit: "abc1234", verdict: "revise", text: "…")
        let listed = try db.listReviews(itemId: item.id)
        #expect(listed == [saved])

        // The review brief carries the patch, the measurements and the fixed verdict line.
        let card = try db.saveResultCard(projectId: "soulcore", itemId: item.id, diffStat: "1 file changed", patchPath: "/tmp/p", verifySummary: "php-lint: ĐẠT", verdict: "offer", reasons: "")
        let brief = ImprovementEngine.reviewInstruction(card: card, patch: "+++ b/app/X.php\n+echo 1;", comparisons: [])
        #expect(brief.contains("+echo 1;"))
        #expect(brief.contains("PHÁN QUYẾT: revise"))
        #expect(brief.contains("Chưa có số đo model thật"))
        let long = ImprovementEngine.reviewInstruction(card: card, patch: String(repeating: "x", count: ImprovementEngine.reviewPatchLimit + 50), comparisons: [])
        #expect(long.contains("đã cắt"))
    }

    /// Calls the real reviewer CLI once through the engine, on a throwaway repo and lab folder.
    /// Off by default: SOUL_LAB_LIVE_REVIEW=agy:gemini-4-neon-medium swift test --filter liveIndependentReview
    @Test("Live: an independent review runs end to end through the engine", .enabled(if: ProcessInfo.processInfo.environment["SOUL_LAB_LIVE_REVIEW"] != nil))
    func liveIndependentReview() throws {
        let spec = (ProcessInfo.processInfo.environment["SOUL_LAB_LIVE_REVIEW"] ?? "").components(separatedBy: ":")
        let provider = try #require(WorkerProvider(rawValue: spec.first ?? ""))
        let model = try #require(spec.count > 1 ? spec[1] : nil)

        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("soul-lab-live-\(UUID().uuidString.prefix(8))", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmp) }
        let repo = tmp.appendingPathComponent("repo", isDirectory: true)
        try FileManager.default.createDirectory(at: repo.appendingPathComponent("app"), withIntermediateDirectories: true)
        let git = try #require(GitInspector.gitBinary())
        func runGit(_ args: [String]) throws {
            let out = try ProcessRunner.run(executable: git, arguments: ["-C", repo.path, "-c", "user.name=lab", "-c", "user.email=lab@example.invalid"] + args, timeoutSeconds: 20)
            #expect(out.exitCode == 0, "git \(args.joined(separator: " ")): \(out.stderr)")
        }
        try runGit(["init", "-q", "-b", "main"])
        try "<?php\nfunction average(array $xs): float {\n    return array_sum($xs) / max(count($xs), 1);\n}\n".write(to: repo.appendingPathComponent("app/Stats.php"), atomically: true, encoding: .utf8)
        try runGit(["add", "."]); try runGit(["commit", "-q", "-m", "base"])
        let base = try #require(GitInspector.headCommit(repoPath: repo.path))
        // The "patch" removes the empty-array guard: a reviewer should catch the division by zero.
        try "<?php\nfunction average(array $xs): float {\n    return array_sum($xs) / count($xs);\n}\n".write(to: repo.appendingPathComponent("app/Stats.php"), atomically: true, encoding: .utf8)
        try runGit(["commit", "-q", "-am", "simplify average"])

        let paths = LabPaths(rootDir: tmp.appendingPathComponent("lab", isDirectory: true))
        try paths.ensureDirectories()
        let db = try LabDatabase(path: paths.databaseURL.path)
        let project = Project(id: "demo", name: "Demo", repoPath: repo.path, dataPolicy: .allowAll)
        try db.upsertProject(project)
        var item = try db.createItem(projectId: "demo", title: "Gọn hàm average", summary: "Bỏ max() thừa trong average().", kind: .fix)
        for (state, actor) in [(ItemState.planning, "owner"), (.planReady, "engine"), (.planApproved, "owner"), (.working, "engine"), (.measuring, "engine"), (.resultReady, "engine")] {
            try db.transitionItem(id: item.id, to: state, actor: actor, branch: "main", worktreePath: repo.path, baseCommit: base)
        }
        item = try db.getItem(id: item.id)
        let diff = try GitInspector.diffSummary(worktreePath: repo.path, baseRef: base)
        let patchURL = paths.artifactsDir.appendingPathComponent("item-\(item.id).patch")
        try diff.patch.write(to: patchURL, atomically: true, encoding: .utf8)
        let card = try db.saveResultCard(projectId: "demo", itemId: item.id, diffStat: diff.stat, patchPath: patchURL.path, verifySummary: "php-lint: ĐẠT", verdict: "offer", reasons: "")

        let engine = ImprovementEngine(paths: paths, db: db)
        let review = try engine.runIndependentReview(project: project, item: item, plan: nil, card: card, reviewerProvider: provider, reviewerModel: model)
        print("LIVE REVIEW verdict=\(review.verdict) commit=\(review.commit)\n\(review.text)")
        #expect(!review.text.isEmpty)
        #expect(["accept", "revise", "reject"].contains(review.verdict))
        #expect(try db.listReviews(itemId: item.id).count == 1)
    }

    /// Fills a throwaway data folder with one item waiting for the owner, so the result card can be looked at:
    /// SOUL_LAB_DEMO_ROOT=/tmp/x SOUL_LAB_DEMO_REPO=/path/to/soul-core swift test --filter seedDemoRoot
    /// then SOUL_LAB_ROOT=/tmp/x SOUL_LAB_START=improvement .build/debug/SoulEvolutionLab
    @Test("Demo data folder for looking at the result card", .enabled(if: ProcessInfo.processInfo.environment["SOUL_LAB_DEMO_ROOT"] != nil))
    func seedDemoRoot() throws {
        let env = ProcessInfo.processInfo.environment
        let root = URL(fileURLWithPath: try #require(env["SOUL_LAB_DEMO_ROOT"]), isDirectory: true)
        let repo = try #require(env["SOUL_LAB_DEMO_REPO"])
        let paths = LabPaths(rootDir: root)
        try paths.ensureDirectories()
        let db = try LabDatabase(path: paths.databaseURL.path)
        try db.seedDefaultSoulCoreIfNeeded(soulCorePath: repo)
        var item = try db.createItem(projectId: "soulcore", title: "Hỏi lịch sử theo cửa sổ ngày", summary: "“Tuần qua em làm được gì” chỉ lấy 5 lượt mới nhất.", kind: .fix)
        let fakeWorktree = root.appendingPathComponent("worktrees/soulcore/item-\(item.id)").path
        try FileManager.default.createDirectory(atPath: fakeWorktree, withIntermediateDirectories: true)
        for (state, actor) in [(ItemState.planning, "owner"), (.planReady, "engine"), (.planApproved, "owner"), (.working, "engine"), (.measuring, "engine"), (.resultReady, "engine")] {
            try db.transitionItem(id: item.id, to: state, actor: actor, branch: "lab/item-\(item.id)-demo", worktreePath: fakeWorktree, baseCommit: "a6a9c00")
        }
        item = try db.getItem(id: item.id)
        let patchURL = paths.artifactsDir.appendingPathComponent("item-\(item.id).patch")
        try "--- a/app/Modules/Context/ContextEngine.php\n+++ b/app/Modules/Context/ContextEngine.php\n@@ -90,3 +90,4 @@\n-        $turns = $this->latest(5);\n+        $turns = $this->within($window);\n+        $digest = $this->digest($window);\n".write(to: patchURL, atomically: true, encoding: .utf8)
        _ = try db.saveResultCard(projectId: "soulcore", itemId: item.id, diffStat: " app/Modules/Context/ContextEngine.php | 3 ++-\n 1 file changed, 2 insertions(+), 1 deletion(-)", patchPath: patchURL.path, verifySummary: "php-lint: ĐẠT", verdict: "offer", reasons: "")
        func run(_ phase: String, _ suite: String, _ commit: String, _ cases: [String: Bool]) -> BaseSuiteRun {
            BaseSuiteRun(phase: phase, commit: commit, score: cases.values.filter { $0 }.count, total: cases.count, perCase: cases, resultPath: "/tmp/r.json", recordedAt: "t", suite: suite)
        }
        try db.saveMeasurement(projectId: "soulcore", itemId: item.id, run: run("before", "base", "a6a9c00", ["CHAT-HISTORY": false, "TOOL-PDF": true, "MEM-RECALL": true, "WEB-REAL-PUBLIC": true]))
        try db.saveMeasurement(projectId: "soulcore", itemId: item.id, run: run("after", "base", "b71c2d4", ["CHAT-HISTORY": true, "TOOL-PDF": true, "MEM-RECALL": false, "WEB-REAL-PUBLIC": true]))
        try db.saveMeasurement(projectId: "soulcore", itemId: item.id, run: run("before", "intent", "a6a9c00", ["HIS-WEEK": false, "HIS-YESTERDAY": true]))
        _ = try db.saveReview(projectId: "soulcore", itemId: item.id, subRound: 0, provider: "agy", model: "gemini-4-neon-medium", commit: "b71c2d4", verdict: "revise", text: "1. `app/Modules/Context/ContextEngine.php:92` — mức vừa — `digest()` được gọi cả khi cửa sổ rỗng.\n2. Thiếu test cho cửa sổ vắt qua hai tuần.\n\nPHÁN QUYẾT: revise")
    }
}
