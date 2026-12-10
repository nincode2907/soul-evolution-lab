import Foundation
import Testing
@testable import SoulLabKit

/// Owner 10/12/2026: facts about the shared machine (codex-server, ports, Docker, Tailscale) for every project's tickets,
/// written by an AI, approved by the owner. Lingora #31 guessed codex-server's protocol because no brief said it.
@Suite("Environment rules: AI-written, owner-approved, in every project's briefs")
struct EnvRulesTests {
    @Test("The seed is active, checked, and names no tailnet machine")
    func seed() {
        let seed = EnvRules.seed
        #expect(seed.count == 7)
        #expect(Set(seed.map(\.id)).count == seed.count)
        #expect(seed.allSatisfy { $0.status == .active && $0.enabled && !$0.source.isEmpty })
        #expect(seed.allSatisfy { $0.text.contains("KHI") && $0.text.contains("LÀM") && $0.text.contains("KIỂM") && $0.text.contains("VÌ") })
        #expect(seed[0].text.contains("Host: codex-server.localhost"))
        #expect(!seed.contains { $0.text.contains("dn00392") || $0.text.contains("tail913fb3") })
        #expect(EnvRules.seed.map(\.id) == seed.map(\.id))   // stable across loads
        #expect(seed[0].heading == "Gọi codex-server")
        #expect(EnvRules.briefSection(seed, projectId: "p", role: .implement)?.contains("- Gọi codex-server: KHI project cần gọi AI") == true)
    }

    @Test("A brief gets the active rules of its project and role, and only code and review are asked for proposals")
    func briefSection() {
        let rules = [
            EnvRule(id: "a", text: "KHI mọi nơi · LÀM a", source: "s", author: "m", status: .active),
            EnvRule(id: "b", text: "KHI chỉ lingora · LÀM b", projects: ["language-learn"], source: "s", author: "m", status: .active),
            EnvRule(id: "c", text: "KHI chỉ review · LÀM c", roles: ["review"], source: "s", author: "m", status: .active),
            EnvRule(id: "d", text: "KHI chờ duyệt · LÀM d", source: "s", author: "m", status: .pending),
            EnvRule(id: "e", text: "KHI đang tắt · LÀM e", source: "s", author: "m", status: .active, enabled: false),
        ]
        let code = EnvRules.briefSection(rules, projectId: "language-learn", role: .implement) ?? ""
        #expect(code.contains("LÀM a") && code.contains("LÀM b"))
        #expect(!code.contains("LÀM c") && !code.contains("LÀM d") && !code.contains("LÀM e"))
        #expect(code.contains("\(EnvRules.proposalHeading):"))
        let review = EnvRules.briefSection(rules, projectId: "soulcore", role: .review) ?? ""
        #expect(review.contains("LÀM a") && review.contains("LÀM c") && !review.contains("LÀM b"))
        let plan = EnvRules.briefSection(rules, projectId: "soulcore", role: .propose) ?? ""
        #expect(plan.contains("LÀM a") && !plan.contains(EnvRules.proposalHeading))
        #expect(EnvRules.briefSection([], projectId: "x", role: .propose) == nil)
        #expect(EnvRules.briefSection([], projectId: "x", role: .implement)?.contains(EnvRules.proposalHeading) == true)
    }

    @Test("Proposals are read from the report's section, with their scope, at most two, never past the verdict")
    func proposals() {
        let report = """
        Đã sửa xong.

        **LUẬT MÔI TRƯỜNG ĐỀ XUẤT:**
        - [language-learn] Đọc file máy từ Docker | KHI app trong Docker cần đọc file ở máy · LÀM mount thư mục vào /data · KIỂM docker inspect · VÌ không có đường khác (compose.yaml)
        - [mọi project] KHI cần node · LÀM dùng `nvm use` trước, shell mặc định là Node 16 · KIỂM node -v · VÌ build hỏng (codex-server README)
        - [mọi project] KHI thứ ba · LÀM bị bỏ vì quá hai dòng · KIỂM x · VÌ y
        - ngắn
        PHÁN QUYẾT: accept
        """
        let p = EnvRules.parseProposals(report)
        #expect(p.count == 2)
        #expect(p[0].projects == ["language-learn"] && p[0].text.hasPrefix("KHI app trong Docker"))
        #expect(p[0].title == "Đọc file máy từ Docker")
        #expect(p[1].projects.isEmpty && p[1].title == nil)
        // Without a title the screen falls back on the situation after «KHI».
        #expect(EnvRule(text: p[1].text, source: "", author: "").heading == "Cần node")
        #expect(EnvRules.parseProposals("Không có gì.\nPHÁN QUYẾT: accept").isEmpty)
        #expect(EnvRules.parseProposals("LUẬT MÔI TRƯỜNG ĐỀ XUẤT:\n- không đúng khuôn nên bỏ qua dòng này nhé").isEmpty)
        // The section ends a review finding like the other headings, so its lines are not read as part of the last point.
        #expect(RoundHistory.isCheckHeading("**LUẬT MÔI TRƯỜNG ĐỀ XUẤT:**"))
    }

    @Test("Proposals wait for the owner, are not duplicated, and stay out of briefs until approved")
    func storeAndApproval() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("env-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = EnvRuleStore(url: dir.appendingPathComponent("env-rules.json"))
        #expect(store.load() == EnvRules.seed)                       // no file yet: the seed
        // A file saved before titles existed: its seed rules get their titles back.
        var old = EnvRules.seed
        for i in old.indices { old[i].title = nil }
        store.save(old)
        #expect(store.load().map(\.heading) == EnvRules.seed.map(\.heading))
        store.save(EnvRules.seed)
        let p = EnvRules.Proposal(text: "KHI có việc mới · LÀM làm đúng cách · KIỂM lệnh · VÌ lý do", projects: [])
        #expect(store.addProposals([p], source: "x #1", author: "m") == 1)
        #expect(store.addProposals([p], source: "x #2", author: "m") == 0)
        var rules = store.load()
        #expect(rules.count == EnvRules.seed.count + 1 && rules.last?.status == .pending)
        #expect(EnvRules.briefSection(rules, projectId: "x", role: .propose)?.contains("KHI có việc mới") == false)
        rules[rules.count - 1].status = .active
        store.save(rules)
        #expect(EnvRules.briefSection(store.load(), projectId: "x", role: .propose)?.contains("KHI có việc mới") == true)
    }

    @Test("The writer's JSON becomes pending rules; one that replaces an older rule takes its place")
    func writer() {
        let answer = """
        Đã đọc compose.yaml.
        ```json
        [{"title": "Luật đã sửa", "text": "KHI sửa luật cũ · LÀM theo cách mới · KIỂM x · VÌ y (a.md)", "projects": [], "roles": ["code", "boss"], "source": "a.md", "replaces": "seed-3"},
         {"text": "KHI thêm luật mới hẳn · LÀM điều cụ thể · KIỂM x · VÌ y (b.md)", "projects": ["memoryos"], "roles": null, "source": "b.md", "replaces": null},
         {"text": "rác", "projects": []}]
        ```
        """
        let drafts = EnvRules.parseDrafts(answer) ?? []
        #expect(drafts.count == 2)
        #expect(drafts[0].roles == ["code"])                         // an unknown role is dropped
        let merged = EnvRules.merge(drafts, into: EnvRules.seed, author: "gpt-6.2-sol")
        #expect(merged.count == EnvRules.seed.count + 1)
        #expect(merged[2].text.hasPrefix("KHI sửa luật cũ") && merged[2].status == .pending && merged[2].author == "gpt-6.2-sol")
        #expect(merged[2].heading == "Luật đã sửa")
        #expect(merged.last?.projects == ["memoryos"])
        #expect(EnvRules.parseDrafts("không có json") == nil)
        #expect(EnvRules.writerPrompt(idea: "cách gọi codex", existing: EnvRules.seed, projects: [], workspace: "/w").contains("id `seed-1`"))
    }

    @Test("The idea room and the setup of a new project know the machine; the setup writes what it uses into the repo")
    func newProjects() {
        let rules = EnvRules.seed + [
            EnvRule(id: "x", text: "KHI chỉ lingora · LÀM x", projects: ["language-learn"], source: "s", author: "m", status: .active),
            EnvRule(id: "y", text: "KHI chỉ code · LÀM y", roles: ["code"], source: "s", author: "m", status: .active),
            EnvRule(id: "z", text: "KHI dự án mới · LÀM z", projects: ["new-app"], source: "s", author: "m", status: .active),
        ]
        let idea = EnvRules.ideaSection(rules)
        #expect(idea.contains("Host: codex-server.localhost"))
        #expect(!idea.contains("LÀM x") && !idea.contains("LÀM y") && !idea.contains("LÀM z"))
        #expect(idea.contains("questions"))
        let birth = EnvRules.birthSection(rules, projectId: "new-app")
        #expect(birth.contains("LÀM y") && birth.contains("LÀM z") && !birth.contains("LÀM x"))
        #expect(birth.contains("AGENTS.md") && birth.contains(".env.example"))
        #expect(EnvRules.ideaSection([]).isEmpty && EnvRules.birthSection([], projectId: "a").isEmpty)

        let ai = IdeaAI(provider: .claude, model: "claude-opus-5-5", effort: nil)
        let d = IdeaDraft(name: "Thử", idea: "App học từ vựng", lead: ai, advisor: ai)
        #expect(IdeaRoom.leadPrompt(draft: d, instruction: "Lượt thử", env: idea).contains("## Luật môi trường của máy (project mới"))
        #expect(IdeaRoom.advisorPrompt(draft: d, env: idea).contains("Thiết kế trái với luật môi trường"))
        #expect(!IdeaRoom.leadPrompt(draft: d, instruction: "Lượt thử").contains("Luật môi trường"))
        let spec = BirthSpec(name: "New App", idea: "x", kind: .python, createGitHub: false, aiBootstrap: true)
        #expect(ProjectBirth.aiBrief(spec: spec, hub: nil, env: birth).contains("## Luật môi trường của máy"))
    }

    @Test("The packet of a ticket carries the approved rules below the invariants")
    func packet() throws {
        let w = try OwnerNoteTests.setup()
        let b = try BriefBuilder.buildAndWritePacket(paths: w.box.paths, project: w.project, item: w.item, role: .implement, evidence: [])
        #expect(b.content.contains("## Luật môi trường của máy"))
        #expect(b.content.contains("Host: codex-server.localhost"))
        let env = b.content.range(of: "## Luật môi trường của máy")!.lowerBound
        let item = b.content.range(of: "## Mô tả mục cải tiến")!.lowerBound
        #expect(env < item)
    }
}
