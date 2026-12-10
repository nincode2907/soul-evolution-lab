import Foundation
import SoulLabKit
import SwiftUI

/// Runs «Phòng ý tưởng»: one open draft at a time, model calls off the main thread, the live log of the call in progress,
/// and, once the project exists, the plan checklist kept in step with its tickets. Every change is saved at once.
@MainActor
final class IdeaRoomStore: ObservableObject {
    let db: LabDatabase
    let paths: LabPaths
    weak var eco: EcosystemStore?

    @Published private(set) var drafts: [IdeaDraft] = []
    @Published var draft: IdeaDraft?
    /// Who is answering now (lead or advisor); nil when nobody is.
    @Published private(set) var thinking: IdeaSpeaker?
    @Published private(set) var thinkingSince: Date?
    /// The call in progress (or the last one), in words.
    @Published private(set) var logText = ""
    @Published private(set) var logPath: String?
    /// Cards the last lead turn changed: they glow for a moment.
    @Published private(set) var flash: Set<String> = []
    @Published var error: String?
    /// Tickets of the open draft's milestones, by id.
    @Published private(set) var tickets: [Int64: ImprovementItem] = [:]

    private var logTask: Task<Void, Never>?

    init(db: LabDatabase, paths: LabPaths) {
        self.db = db
        self.paths = paths
        reload()
    }

    var busy: Bool { thinking != nil }

    func reload() { drafts = IdeaArchive.list(paths: paths) }

    /// Drafts still being talked over (not yet a project).
    var openDrafts: [IdeaDraft] { drafts.filter { $0.projectId == nil } }

    func plan(forProject id: String) -> IdeaDraft? { drafts.first { $0.projectId == id } }

    // MARK: - Opening

    func newDraft(lead: IdeaAI, advisor: IdeaAI) {
        draft = IdeaDraft(lead: lead, advisor: advisor)
        logText = ""
        logPath = nil
        error = nil
        flash = []
        tickets = [:]
    }

    func open(_ id: String) {
        reload()
        guard let d = drafts.first(where: { $0.id == id }) else { return }
        draft = d
        logText = ""
        error = nil
        flash = []
        if d.stage == .building { refreshBuild() }
    }

    func close() {
        if let d = draft, d.stage == .start, d.messages.isEmpty, d.idea.isEmpty { IdeaArchive.delete(id: d.id, paths: paths) }
        draft = nil
        reload()
    }

    func delete(_ id: String) {
        IdeaArchive.delete(id: id, paths: paths)
        if draft?.id == id { draft = nil }
        reload()
    }

    /// Edits from the view; saved straight away.
    func update(_ change: (inout IdeaDraft) -> Void) {
        guard var d = draft else { return }
        change(&d)
        d.updatedAt = Date()
        draft = d
        save()
    }

    private func save() {
        guard let d = draft else { return }
        do { try IdeaArchive.save(d, paths: paths) } catch { self.error = "Không lưu được nháp: \(error.localizedDescription)" }
        if let i = drafts.firstIndex(where: { $0.id == d.id }) { drafts[i] = d } else { drafts.insert(d, at: 0) }
    }

    // MARK: - Talking

    /// «Bắt đầu bàn»: the lead reads the idea and opens.
    func start() {
        update { $0.stage = .discuss }
        leadTurn(instruction: IdeaRoom.openingInstruction)
    }

    func send(_ text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, !busy else { return }
        update { $0.messages.append(IdeaMessage(speaker: .owner, text: t)) }
        leadTurn(instruction: "Trả lời tin nhắn mới nhất của sếp và cập nhật bản thiết kế theo đó.")
    }

    /// Quick actions under the composer.
    func quick(_ kind: QuickAction) {
        guard !busy else { return }
        switch kind {
        case .askMore:
            update { $0.messages.append(IdeaMessage(speaker: .owner, text: "Hỏi tôi tiếp điều quan trọng nhất còn thiếu.")) }
            leadTurn(instruction: "Hỏi sếp điều quan trọng nhất còn thiếu.")
        case .narrow:
            update { $0.messages.append(IdeaMessage(speaker: .owner, text: "Thu hẹp đợt đầu: chỉ giữ những gì cần để dùng được thật.")) }
            leadTurn(instruction: "Thu hẹp đợt đầu: dời sang «later» những chức năng chưa cần ngay, nói ngắn vì sao.")
        case .challenge:
            update { $0.messages.append(IdeaMessage(speaker: .owner, text: "Phản biện ý tưởng này giúp tôi.")) }
            leadTurn(instruction: "Phản biện thẳng thắn: chỉ ra 2–3 điểm yếu hoặc rủi ro lớn nhất của ý tưởng hiện tại và cách giảm chúng.")
        case .plan:
            update { $0.messages.append(IdeaMessage(speaker: .owner, text: "Soạn kế hoạch theo các chức năng đợt đầu.")) }
            leadTurn(instruction: IdeaRoom.planInstruction)
        case .advisor:
            advisorTurn()
        }
    }

    enum QuickAction { case askMore, narrow, challenge, plan, advisor }

    func accept(_ messageId: UUID) {
        guard let m = draft?.messages.first(where: { $0.id == messageId }), !busy else { return }
        setVerdict(messageId, .accepted)
        update { $0.messages.append(IdeaMessage(speaker: .owner, text: "Tôi nhận góp ý của trợ lý\(m.about.isEmpty ? "" : " về «\(m.about)»"). Sửa bản thiết kế theo góp ý đó.")) }
        leadTurn(instruction: "Sếp nhận góp ý của trợ lý: «\(m.text)». Sửa bản thiết kế theo góp ý đó và nói ngắn đã sửa gì.")
    }

    func askLead(_ messageId: UUID) {
        guard let m = draft?.messages.first(where: { $0.id == messageId }), !busy else { return }
        setVerdict(messageId, .asked)
        update { $0.messages.append(IdeaMessage(speaker: .owner, text: "Người dẫn nghĩ sao về góp ý này?")) }
        leadTurn(instruction: "Sếp hỏi bạn nghĩ sao về góp ý của trợ lý: «\(m.text)». Nêu ý kiến của bạn; chỉ sửa bản thiết kế nếu bạn đồng ý, và đánh dấu mục đó «discussing» để sếp quyết.", advisorAfter: false)
    }

    func dismiss(_ messageId: UUID) { setVerdict(messageId, .dismissed) }

    private func setVerdict(_ id: UUID, _ v: AdvisorVerdict) {
        update { d in if let i = d.messages.firstIndex(where: { $0.id == id }) { d.messages[i].verdict = v } }
    }

    private func leadTurn(instruction: String, advisorAfter: Bool = true) {
        guard let d = draft else { return }
        let prompt = IdeaRoom.leadPrompt(draft: d, instruction: instruction, env: EnvRules.ideaSection(EnvRuleStore(paths: paths).load()))
        run(.lead, ai: d.lead, prompt: prompt, draftId: d.id) { [weak self] result in
            guard let self else { return }
            let turn = IdeaRoom.parseLead(result.text)
            var sections = Set<String>()
            self.update { d in
                var changes = ""
                if let bp = turn.blueprint {
                    let merged = IdeaRoom.merge(old: d.blueprint, new: bp)
                    let diff = IdeaRoom.changes(old: d.blueprint, new: merged)
                    sections = diff.sections
                    changes = diff.summary
                    d.blueprint = merged
                }
                d.messages.append(IdeaMessage(speaker: .lead, text: turn.reply, choices: turn.choices, changes: changes, costUSD: result.costUSD))
            }
            self.pulse(sections)
            if advisorAfter, let d = self.draft, d.advisorOn, d.advisorMode == .everyTurn { self.advisorTurn() }
        }
    }

    private func advisorTurn() {
        guard let d = draft, d.advisorOn else { return }
        run(.advisor, ai: d.advisor, prompt: IdeaRoom.advisorPrompt(draft: d, env: EnvRules.ideaSection(EnvRuleStore(paths: paths).load())), draftId: d.id) { [weak self] result in
            guard let self else { return }
            let notes = IdeaRoom.parseAdvisor(result.text)
            self.update { d in
                if notes.isEmpty {
                    d.messages.append(IdeaMessage(speaker: .advisor, text: "Không có gì đáng góp thêm ở lượt này.", verdict: .dismissed, costUSD: result.costUSD))
                }
                for (i, n) in notes.enumerated() {
                    d.messages.append(IdeaMessage(speaker: .advisor, text: n.text, about: n.about, verdict: .open, costUSD: i == 0 ? result.costUSD : 0))
                }
            }
        }
    }

    private func run(_ who: IdeaSpeaker, ai: IdeaAI, prompt: String, draftId: String, done: @escaping (IdeaRoom.CallResult) -> Void) {
        guard thinking == nil else {
            error = "Một lượt khác đang chạy (có thể ở nháp khác). Đợi xong rồi gửi lại."
            update { $0.messages.append(IdeaMessage(speaker: .system, text: "Lượt này chưa chạy vì đang có một lượt khác. Gửi lại khi xong.")) }
            return
        }
        guard !ai.model.isEmpty else { error = "Chưa chọn model cho \(who == .lead ? "người dẫn" : "trợ lý góp ý")."; return }
        withAnimation(.easeOut(duration: 0.25)) { thinking = who; thinkingSince = Date() }
        error = nil
        let paths = paths
        let role = who == .lead ? "lead" : "advisor"
        Task.detached(priority: .userInitiated) {
            let outcome: Result<IdeaRoom.CallResult, Error>
            do {
                outcome = .success(try IdeaRoom.call(paths: paths, draftId: draftId, role: role, ai: ai, prompt: prompt,
                                                     onLogPathReady: { path in Task { @MainActor in self.follow(path) } }))
            } catch {
                outcome = .failure(error)
            }
            await MainActor.run {
                withAnimation(.easeOut(duration: 0.25)) { self.thinking = nil; self.thinkingSince = nil }
                self.readLogOnce()
                // The owner may have switched to another draft meanwhile: the answer still belongs to its own draft.
                let current = self.draft?.id
                if current != draftId { self.open(draftId) }
                switch outcome {
                case .success(let r) where r.ok:
                    withAnimation(.spring(response: 0.42, dampingFraction: 0.82)) { done(r) }
                case .success(let r):
                    self.error = "\(ai.label) không trả lời được: \(String(r.text.prefix(300)))"
                    self.update { $0.messages.append(IdeaMessage(speaker: .system, text: "Lượt của \(ai.label) lỗi. Xem log bên dưới rồi thử lại.")) }
                case .failure(let e):
                    self.error = e.localizedDescription
                    self.update { $0.messages.append(IdeaMessage(speaker: .system, text: "Không gọi được \(ai.label): \(e.localizedDescription)")) }
                }
                if current != draftId {
                    if let current { self.open(current) } else { self.draft = nil; self.reload() }
                }
            }
        }
    }

    /// Tails the live log while a call runs.
    private func follow(_ path: String) {
        logPath = path
        logText = ""
        logTask?.cancel()
        logTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                self.readLogOnce()
                if self.thinking == nil { break }
                try? await Task.sleep(nanoseconds: 500_000_000)
            }
        }
    }

    private func readLogOnce() {
        guard let path = logPath, let raw = try? String(contentsOfFile: path, encoding: .utf8) else { return }
        var shown = WorkerAdapter.readableLog(raw)
        if shown.count > 12_000 { shown = String(shown.suffix(12_000)) }
        if shown != logText { logText = shown }
    }

    private func pulse(_ sections: Set<String>) {
        guard !sections.isEmpty else { return }
        flash = sections
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_600_000_000)
            withAnimation(.easeOut(duration: 0.6)) { self?.flash = [] }
        }
    }

    // MARK: - Blueprint edits by the owner

    func toggleFact(_ key: String) {
        update { d in
            if let i = d.blueprint.facts.firstIndex(where: { $0.key == key }) { d.blueprint.facts[i].mark = d.blueprint.facts[i].mark == .agreed ? .discussing : .agreed }
        }
    }

    func toggleFeature(_ title: String) {
        update { d in
            if let i = d.blueprint.features.firstIndex(where: { $0.title == title }) { d.blueprint.features[i].mark = d.blueprint.features[i].mark == .agreed ? .discussing : .agreed }
        }
    }

    func setPhase(_ title: String, _ phase: FeaturePhase) {
        update { d in if let i = d.blueprint.features.firstIndex(where: { $0.title == title }) { d.blueprint.features[i].phase = phase } }
    }

    /// Settles every line the lead proposed or left open.
    func agreeAll() {
        update { d in
            for i in d.blueprint.facts.indices { d.blueprint.facts[i].mark = .agreed }
            for i in d.blueprint.features.indices { d.blueprint.features[i].mark = .agreed }
        }
    }

    func answer(_ question: String, _ text: String) {
        update { d in if let i = d.blueprint.questions.firstIndex(where: { $0.question == question }) { d.blueprint.questions[i].answer = text } }
    }

    // MARK: - Birth

    func spec(createGitHub: Bool, aiBootstrap: Bool, skillPath: String) -> BirthSpec? {
        guard let d = draft, !d.slug.isEmpty else { return nil }
        var s = BirthSpec(name: d.name.trimmingCharacters(in: .whitespaces), idea: d.idea.trimmingCharacters(in: .whitespacesAndNewlines), kind: d.kind,
                          createGitHub: createGitHub, aiBootstrap: aiBootstrap, provider: d.lead.provider, model: d.lead.model,
                          effort: d.lead.effort, skillPath: skillPath)
        s.docs = IdeaRoom.docs(d)
        s.tickets = d.blueprint.milestones.enumerated().map { i, m in
            let t = IdeaRoom.ticket(for: m, index: i)
            return BirthTicket(title: t.title, summary: t.summary)
        }
        return s
    }

    /// After «Khởi tạo»: the draft becomes the project's plan, its milestones point at the tickets just created.
    func born(steps: [BirthStep]) {
        guard let d = draft, steps.allSatisfy({ $0.status == .done || $0.status == .skipped }) else { return }
        let items = (try? db.listItems(projectId: d.slug)) ?? []
        update { d in
            d.projectId = d.slug
            d.stage = .building
            for (i, m) in d.blueprint.milestones.enumerated() where m.ticketId == nil {
                let title = IdeaRoom.ticket(for: m, index: i).title
                d.blueprint.milestones[i].ticketId = items.first { $0.title == title }?.id
            }
            d.messages.append(IdeaMessage(speaker: .system, text: "Đã khởi tạo project \(d.slug) và chuyển sang xây dựng."))
        }
        refreshBuild()
    }

    // MARK: - Building

    /// Reads the milestones' tickets and ticks the AI tasks of merged ones.
    func refreshBuild() {
        guard let d = draft, d.projectId != nil else { return }
        var found: [Int64: ImprovementItem] = [:]
        for id in d.blueprint.milestones.compactMap(\.ticketId) {
            if let item = try? db.getItem(id: id) { found[id] = item }
        }
        if found != tickets { tickets = found }
        let ticked = IdeaRoom.autoTick(d.blueprint, ticketStates: found.mapValues(\.state))
        if ticked != d.blueprint {
            withAnimation(.spring(response: 0.45, dampingFraction: 0.7)) { update { $0.blueprint = ticked } }
        }
    }

    func setTask(milestone: String, task: String, done: Bool, note: String = "") {
        withAnimation(.spring(response: 0.38, dampingFraction: 0.65)) {
            update { d in
                guard let i = d.blueprint.milestones.firstIndex(where: { $0.title == milestone }),
                      let j = d.blueprint.milestones[i].tasks.firstIndex(where: { $0.title == task }) else { return }
                d.blueprint.milestones[i].tasks[j].done = done
                d.blueprint.milestones[i].tasks[j].doneBy = done ? "Sếp tick tay" : ""
                d.blueprint.milestones[i].tasks[j].note = done ? "" : note
            }
        }
    }

    /// A milestone without a ticket (the step was switched off, or the plan grew after birth).
    func createTicket(milestone: String) {
        guard let d = draft, let pid = d.projectId, let i = d.blueprint.milestones.firstIndex(where: { $0.title == milestone }) else { return }
        let t = IdeaRoom.ticket(for: d.blueprint.milestones[i], index: i)
        do {
            let item = try db.createItem(projectId: pid, title: t.title, summary: t.summary, kind: .capability)
            update { $0.blueprint.milestones[i].ticketId = item.id }
            refreshBuild()
            eco?.labChanged()
        } catch {
            self.error = error.localizedDescription
        }
    }
}
