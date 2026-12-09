import Foundation
import Testing
@testable import SoulLabKit

@Suite("Phòng ý tưởng")
struct IdeaRoomTests {
    private let lead = IdeaAI(provider: .claude, model: "claude-fable-5-2", effort: "high")
    private let advisor = IdeaAI(provider: .codex, model: "gpt-6.2-sol", effort: "medium")

    private let leadAnswer = """
    Đây là bản nháp đầu.
    ```json
    {"reply": "Tôi hiểu là sổ thu chi cho một quán.", "choices": ["Một quán", "Nhiều chi nhánh", ""],
     "blueprint": {"facts": {"one_liner": {"text": "Sổ thu chi quán cà phê", "mark": "agreed"}, "audience": {"text": "Nhân viên và chủ quán", "mark": "PROPOSED"}},
      "features": [{"title": "Ghi đơn", "detail": "Ba lần chạm", "phase": "first", "mark": "agreed"}, {"title": "Đồng bộ đám mây", "phase": "later"}],
      "milestones": [{"title": "Ghi đơn", "done_when": "Ghi được một đơn", "tasks": [{"title": "Màn ghi đơn", "manual": false}, {"title": "Dùng thử trên điện thoại", "manual": true}]}],
      "questions": [{"question": "Chi phí nhập tay hay theo danh mục?", "note": "Ảnh hưởng tổng kết"}, "Có cần in hoá đơn?"]}}
    ```
    """

    @Test func parseLeadReadsFencedJSONAndLooseValues() {
        let turn = IdeaRoom.parseLead(leadAnswer)
        #expect(turn.reply == "Tôi hiểu là sổ thu chi cho một quán.")
        #expect(turn.choices == ["Một quán", "Nhiều chi nhánh"])
        guard let b = turn.blueprint else { Issue.record("no blueprint"); return }
        #expect(b.fact("one_liner")?.mark == .agreed)
        #expect(b.fact("audience")?.mark == .proposed)
        #expect(b.features.map(\.phase) == [.first, .later])
        #expect(b.features[1].mark == .proposed)
        #expect(b.milestones.first?.tasks.map(\.manual) == [false, true])
        #expect(b.questions.map(\.question) == ["Chi phí nhập tay hay theo danh mục?", "Có cần in hoá đơn?"])
    }

    @Test func parseLeadWithoutJSONKeepsTheText() {
        let turn = IdeaRoom.parseLead("Xin lỗi, tôi chưa hiểu ý sếp.")
        #expect(turn.reply == "Xin lỗi, tôi chưa hiểu ý sếp.")
        #expect(turn.blueprint == nil)
    }

    @Test func parseAdvisorKeepsAtMostTwoComments() {
        let notes = IdeaRoom.parseAdvisor(#"{"comments": [{"about": "Đồng bộ", "text": "Dời sang đợt sau."}, {"text": "  "}, {"about": "", "text": "Thiếu sao lưu."}, {"text": "Thứ ba"}]}"#)
        #expect(notes.map(\.text) == ["Dời sang đợt sau.", "Thiếu sao lưu."])
        #expect(IdeaRoom.parseAdvisor(#"{"comments": []}"#).isEmpty)
    }

    @Test func mergeKeepsWhatTheOwnerDid() {
        var old = IdeaRoom.parseLead(leadAnswer).blueprint!
        old.facts[1].mark = .agreed                     // the owner settled «Cho ai»
        old.milestones[0].ticketId = 42
        old.milestones[0].tasks[1].done = true
        old.milestones[0].tasks[1].doneBy = "Sếp tick tay"
        old.questions[0].answer = "Nhập tay"

        var new = IdeaRoom.parseLead(leadAnswer).blueprint!
        new.questions.removeFirst()                     // the lead dropped an answered question
        new.features[0].detail = "Hai lần chạm"         // and changed a settled feature

        let merged = IdeaRoom.merge(old: old, new: new)
        #expect(merged.fact("audience")?.mark == .agreed)
        #expect(merged.features[0].mark == .agreed, "the lead's own mark stays when it says agreed")
        #expect(merged.milestones[0].ticketId == 42)
        #expect(merged.milestones[0].tasks[1].done)
        #expect(merged.milestones[0].tasks[1].doneBy == "Sếp tick tay")
        #expect(merged.questions.contains { $0.question.hasPrefix("Chi phí") && $0.answer == "Nhập tay" })

        new.features[0].mark = .discussing
        #expect(IdeaRoom.merge(old: old, new: new).features[0].mark == .discussing, "a changed line is open again")
    }

    @Test func changesNameTheCardsThatMoved() {
        let a = IdeaBlueprint()
        let b = IdeaRoom.parseLead(leadAnswer).blueprint!
        let diff = IdeaRoom.changes(old: a, new: b)
        #expect(diff.sections == ["idea", "features", "plan", "questions"])
        #expect(diff.summary.contains("Chức năng (+2)"))
        #expect(IdeaRoom.changes(old: b, new: b).summary.isEmpty)
    }

    @Test func autoTickOnlyTicksAITasksOfMergedTickets() {
        var b = IdeaRoom.parseLead(leadAnswer).blueprint!
        b.milestones[0].ticketId = 7
        #expect(IdeaRoom.autoTick(b, ticketStates: [7: .working]) == b)
        let ticked = IdeaRoom.autoTick(b, ticketStates: [7: .merged])
        #expect(ticked.milestones[0].tasks[0].done)
        #expect(ticked.milestones[0].tasks[0].doneBy == "AI · ticket #7 đã gộp")
        #expect(!(ticked.milestones[0].tasks[1].done), "a task that needs a person waits for the owner")

        b.milestones[0].tasks[0].note = "Sếp thấy chưa đạt"
        #expect(!(IdeaRoom.autoTick(b, ticketStates: [7: .merged]).milestones[0].tasks[0].done), "an untick by the owner is not undone")
    }

    @Test func docsAndTickets() {
        var d = IdeaDraft(name: "Sổ Quán Cà Phê", idea: "Ghi đơn, xem lãi lỗ", lead: lead, advisor: advisor)
        d.blueprint = IdeaRoom.parseLead(leadAnswer).blueprint!
        d.messages = [IdeaMessage(speaker: .owner, text: "Một quán"), IdeaMessage(speaker: .advisor, text: "Dời đồng bộ", about: "Đồng bộ", verdict: .accepted)]
        let docs = IdeaRoom.docs(d)
        #expect(Set(docs.keys) == ["docs/idea.md", "docs/features.md", "docs/plan.md", "docs/ban-bac.md"])
        #expect(docs["docs/plan.md"]!.contains("- [ ] Màn ghi đơn"))
        #expect(docs["docs/plan.md"]!.contains("(còn mở)"))
        #expect(docs["docs/ban-bac.md"]!.contains("sếp đã nhận"))
        #expect(docs["docs/features.md"]!.contains("## Đợt sau"))

        let plan = ProjectRoadmap.parse(docs["docs/plan.md"]!, file: "docs/plan.md")
        #expect(plan.checkCount == 2, "the Overview tab counts the plan's tasks")

        let t = IdeaRoom.ticket(for: d.blueprint.milestones[0], index: 0)
        #expect(t.title == "Mốc 1 · Ghi đơn")
        #expect(t.summary.contains("Xong khi: Ghi được một đơn"))
    }

    @Test func leadPromptCarriesBlueprintAndTranscript() {
        var d = IdeaDraft(name: "Sổ", idea: "Ý gốc", lead: lead, advisor: advisor)
        d.messages = [IdeaMessage(speaker: .owner, text: "Một quán thôi")]
        d.blueprint.questions = [OpenQuestion(question: "In hoá đơn?", answer: "Không")]
        let p = IdeaRoom.leadPrompt(draft: d, instruction: "Lượt thử")
        #expect(p.contains("[Sếp]: Một quán thôi"))
        #expect(p.contains("\"answer_from_owner\":\"Không\""))
        #expect(p.contains("Lượt thử"))
        #expect(IdeaRoom.advisorPrompt(draft: d).contains("claude-fable-5-2"))
    }

    @Test func archiveRoundTrip() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("idea-room-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let paths = LabPaths(rootDir: root)
        var d = IdeaDraft(name: "A", idea: "x", lead: lead, advisor: advisor)
        d.messages.append(IdeaMessage(speaker: .lead, text: "Chào", choices: ["Có"]))
        try IdeaArchive.save(d, paths: paths)
        let back = IdeaArchive.list(paths: paths)
        #expect(back.count == 1)
        #expect(back[0].messages.first?.choices == ["Có"])
        #expect(back[0].lead == lead)
        IdeaArchive.delete(id: d.id, paths: paths)
        #expect(IdeaArchive.list(paths: paths).isEmpty)
    }

    @Test func birthPlanAddsTicketStepAndBlueprintFiles() throws {
        var spec = BirthSpec(name: "Sổ Quán", idea: "x", kind: .python, createGitHub: false, aiBootstrap: false)
        #expect(!(ProjectBirth.plan(spec: spec, registry: nil).contains { $0.id == .tickets }))
        spec.docs = ["docs/plan.md": "# Kế hoạch"]
        spec.tickets = [BirthTicket(title: "Mốc 1 · A", summary: "s")]
        let steps = ProjectBirth.plan(spec: spec, registry: nil)
        let ids = steps.map(\.id)
        #expect(ids.firstIndex(of: .tickets) == ids.firstIndex(of: .register).map { $0 + 1 })
        #expect(steps.first { $0.id == .files }?.title == "Tệp nền và bản thiết kế")
        #expect(ProjectBirth.aiBrief(spec: spec, hub: nil).contains("Bản thiết kế sếp đã chốt"))
    }
}

/// One real lead turn and one advisor turn. Runs only with SOUL_LAB_LIVE_IDEA=provider:model (e.g. claude:claude-haiku-5-5).
@Suite("Phòng ý tưởng: gọi model thật")
struct IdeaRoomLiveTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["SOUL_LAB_LIVE_IDEA"] != nil))
    func liveLeadAndAdvisorTurn() throws {
        let raw = ProcessInfo.processInfo.environment["SOUL_LAB_LIVE_IDEA"] ?? ""
        let parts = raw.split(separator: ":", maxSplits: 1).map(String.init)
        let ai = IdeaAI(provider: WorkerProvider(rawValue: parts[0]) ?? .claude, model: parts.count > 1 ? parts[1] : "claude-haiku-5-5", effort: "low")
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("idea-live-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let paths = LabPaths(rootDir: root)
        var d = IdeaDraft(name: "Sổ Quán Cà Phê", idea: "Sổ thu chi cho quán cà phê nhỏ: nhân viên ghi đơn trên điện thoại, cuối ngày chủ quán xem lãi lỗ.",
                          lead: ai, advisor: ai)
        let r = try IdeaRoom.call(paths: paths, draftId: d.id, role: "lead", ai: ai, prompt: IdeaRoom.leadPrompt(draft: d, instruction: IdeaRoom.openingInstruction))
        print("LEAD ok=\(r.ok) \(r.durationMs) ms cost=\(r.costUSD)\n\(r.text.prefix(1500))")
        #expect(r.ok)
        let turn = IdeaRoom.parseLead(r.text)
        #expect(turn.blueprint != nil)
        #expect(!(turn.blueprint?.facts.isEmpty ?? true))
        d.blueprint = turn.blueprint ?? IdeaBlueprint()
        d.messages = [IdeaMessage(speaker: .lead, text: turn.reply, choices: turn.choices)]
        let a = try IdeaRoom.call(paths: paths, draftId: d.id, role: "advisor", ai: ai, prompt: IdeaRoom.advisorPrompt(draft: d))
        print("ADVISOR ok=\(a.ok)\n\(a.text.prefix(800))")
        #expect(a.ok)
        #expect(IdeaRoom.jsonObject(in: a.text) != nil)
        let log = try String(contentsOfFile: r.logPath, encoding: .utf8)
        print("READABLE LOG:\n\(WorkerAdapter.readableLog(log).prefix(600))")
    }
}
