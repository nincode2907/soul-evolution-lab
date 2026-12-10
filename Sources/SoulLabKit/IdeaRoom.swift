import Foundation

// «Phòng ý tưởng» (owner 08/12/2026): before a project is created, the owner and a lead model work the idea into a blueprint
// (idea, features, plan, open questions), with an optional advisor model commenting from the side. Once settled the blueprint
// is written into the new repo (docs/idea.md, features.md, plan.md, ban-bac.md), every milestone becomes a ticket, and the plan
// is followed as a checklist that ticks itself when a milestone's ticket is merged.

public enum IdeaStage: String, Codable, Sendable {
    case start, discuss, finalize, building
}

public enum IdeaSpeaker: String, Codable, Sendable {
    case owner, lead, advisor, system
}

public enum AdvisorMode: String, Codable, Sendable, CaseIterable, Identifiable {
    case everyTurn = "every_turn"
    case onDemand = "on_demand"
    public var id: String { rawValue }
    public var label: String { self == .everyTurn ? "Góp ý sau mỗi lượt" : "Chỉ khi tôi gọi" }
}

public enum AdvisorVerdict: String, Codable, Sendable {
    case open, accepted, asked, dismissed
}

/// How settled one line of the blueprint is.
public enum IdeaMark: String, Codable, Sendable, CaseIterable {
    case agreed, discussing, proposed
    public var label: String {
        switch self {
        case .agreed: return "Đã chốt"
        case .discussing: return "Đang bàn"
        case .proposed: return "AI đề xuất"
        }
    }
    init(loose: Any?) { self = IdeaMark(rawValue: (loose as? String ?? "").lowercased()) ?? .proposed }
}

public enum FeaturePhase: String, Codable, Sendable, CaseIterable, Identifiable {
    case first, later, never
    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .first: return "Đợt đầu"
        case .later: return "Đợt sau"
        case .never: return "Không làm"
        }
    }
    init(loose: Any?) { self = FeaturePhase(rawValue: (loose as? String ?? "").lowercased()) ?? .first }
}

public struct IdeaAI: Codable, Equatable, Sendable {
    public var provider: WorkerProvider
    public var model: String
    public var effort: String?
    public init(provider: WorkerProvider, model: String, effort: String?) { self.provider = provider; self.model = model; self.effort = effort }
    public var label: String { "\(provider.displayName) · \(model)\(effort.map { " · \($0)" } ?? "")" }
}

public struct IdeaMessage: Codable, Equatable, Identifiable, Sendable {
    public var id = UUID()
    public var speaker: IdeaSpeaker
    public var text: String
    /// Short answers the owner can click instead of typing.
    public var choices: [String] = []
    /// What an advisor comment is about (a line of the blueprint).
    public var about: String = ""
    public var verdict: AdvisorVerdict?
    /// «Chức năng (+2), Câu hỏi mở (+1)»: what this lead turn changed in the blueprint.
    public var changes: String = ""
    public var costUSD: Double = 0
    public var at = Date()

    public init(speaker: IdeaSpeaker, text: String, choices: [String] = [], about: String = "", verdict: AdvisorVerdict? = nil,
                changes: String = "", costUSD: Double = 0) {
        self.speaker = speaker; self.text = text; self.choices = choices; self.about = about; self.verdict = verdict
        self.changes = changes; self.costUSD = costUSD
    }
}

public struct IdeaFact: Codable, Equatable, Sendable, Identifiable {
    public var key: String
    public var text: String
    public var mark: IdeaMark
    public var id: String { key }
    public init(key: String, text: String, mark: IdeaMark) { self.key = key; self.text = text; self.mark = mark }
}

public struct IdeaFeature: Codable, Equatable, Sendable, Identifiable {
    public var title: String
    public var detail: String
    public var phase: FeaturePhase
    public var mark: IdeaMark
    public var id: String { title }
    public init(title: String, detail: String = "", phase: FeaturePhase = .first, mark: IdeaMark = .proposed) {
        self.title = title; self.detail = detail; self.phase = phase; self.mark = mark
    }
}

public struct PlanTask: Codable, Equatable, Sendable, Identifiable {
    public var title: String
    /// Needs a person to try it (on a phone, in a browser); never ticked by the AI.
    public var manual: Bool
    public var done: Bool = false
    /// «AI · ticket #12 đã gộp» or «Sếp tick tay».
    public var doneBy: String = ""
    /// Why the owner unticked it.
    public var note: String = ""
    public var id: String { title }
    public init(title: String, manual: Bool = false, done: Bool = false, doneBy: String = "", note: String = "") {
        self.title = title; self.manual = manual; self.done = done; self.doneBy = doneBy; self.note = note
    }
}

public struct PlanMilestone: Codable, Equatable, Sendable, Identifiable {
    public var title: String
    public var doneWhen: String
    public var tasks: [PlanTask]
    public var ticketId: Int64?
    public var id: String { title }
    public init(title: String, doneWhen: String = "", tasks: [PlanTask] = [], ticketId: Int64? = nil) {
        self.title = title; self.doneWhen = doneWhen; self.tasks = tasks; self.ticketId = ticketId
    }
    public var doneCount: Int { tasks.filter(\.done).count }
    public var isDone: Bool { !tasks.isEmpty && tasks.allSatisfy(\.done) }
}

public struct OpenQuestion: Codable, Equatable, Sendable, Identifiable {
    public var question: String
    public var note: String
    public var answer: String = ""
    public var id: String { question }
    public init(question: String, note: String = "", answer: String = "") { self.question = question; self.note = note; self.answer = answer }
}

public struct IdeaBlueprint: Codable, Equatable, Sendable {
    public var facts: [IdeaFact] = []
    public var features: [IdeaFeature] = []
    public var milestones: [PlanMilestone] = []
    public var questions: [OpenQuestion] = []

    public init(facts: [IdeaFact] = [], features: [IdeaFeature] = [], milestones: [PlanMilestone] = [], questions: [OpenQuestion] = []) {
        self.facts = facts; self.features = features; self.milestones = milestones; self.questions = questions
    }

    /// The lines of the «Ý tưởng» card, in the order they are shown.
    public static let factKeys: [(key: String, label: String)] = [
        ("one_liner", "MỘT CÂU"), ("audience", "CHO AI"), ("key", "QUAN TRỌNG NHẤT"),
        ("done_when", "XONG LÀ KHI"), ("not_doing", "KHÔNG LÀM"), ("stack", "CÔNG NGHỆ"),
    ]

    public func fact(_ key: String) -> IdeaFact? { facts.first { $0.key == key && !$0.text.isEmpty } }
    public var isEmpty: Bool { facts.allSatisfy { $0.text.isEmpty } && features.isEmpty && milestones.isEmpty }
    public var openQuestions: [OpenQuestion] { questions.filter { $0.answer.trimmingCharacters(in: .whitespaces).isEmpty } }

    /// Lines that carry a mark (facts and features): how many of them the owner has settled.
    public var settled: (done: Int, total: Int) {
        let marks = facts.filter { !$0.text.isEmpty }.map(\.mark) + features.map(\.mark)
        return (marks.filter { $0 == .agreed }.count, marks.count)
    }

    public var taskCount: Int { milestones.reduce(0) { $0 + $1.tasks.count } }
    public var doneTaskCount: Int { milestones.reduce(0) { $0 + $1.doneCount } }
}

/// One idea being worked on, saved as `~/.soul-lab/ideas/<id>.json` after every change.
public struct IdeaDraft: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var idea: String
    public var kind: ProjectKind
    public var lead: IdeaAI
    public var advisorOn: Bool
    public var advisor: IdeaAI
    public var advisorMode: AdvisorMode
    public var stage: IdeaStage
    public var messages: [IdeaMessage] = []
    public var blueprint = IdeaBlueprint()
    /// Set once the project is created from this draft.
    public var projectId: String?
    public var createdAt = Date()
    public var updatedAt = Date()

    public init(id: String = String(UUID().uuidString.prefix(8)).lowercased(), name: String = "", idea: String = "", kind: ProjectKind = .dockerWeb,
                lead: IdeaAI, advisorOn: Bool = true, advisor: IdeaAI, advisorMode: AdvisorMode = .everyTurn, stage: IdeaStage = .start) {
        self.id = id; self.name = name; self.idea = idea; self.kind = kind; self.lead = lead; self.advisorOn = advisorOn
        self.advisor = advisor; self.advisorMode = advisorMode; self.stage = stage
    }

    public var slug: String {
        name.unicodeScalars.contains(where: CharacterSet.alphanumerics.contains) ? LabPaths.slugify(name) : ""
    }
    public var costUSD: Double { messages.reduce(0) { $0 + $1.costUSD } }
    public var displayName: String { name.trimmingCharacters(in: .whitespaces).isEmpty ? "Ý tưởng chưa đặt tên" : name }
}

// MARK: - The conversation

public enum IdeaRoom {
    /// What the lead returned for one turn.
    public struct LeadTurn: Equatable, Sendable {
        public var reply: String
        public var choices: [String]
        public var blueprint: IdeaBlueprint?
    }

    public struct AdvisorNote: Equatable, Sendable {
        public var about: String
        public var text: String
    }

    // MARK: Prompts

    /// `env`: the machine's environment rules (`EnvRules.ideaSection`), empty when none.
    public static func leadPrompt(draft: IdeaDraft, instruction: String, env: String = "") -> String {
        """
        Bạn là NGƯỜI DẪN trong «Phòng ý tưởng» của My Lab: cùng chủ sở hữu (gọi là «sếp») làm rõ một ý tưởng project TRƯỚC khi bắt tay vào làm. Lúc này chưa viết code, chưa tạo hay sửa file: chỉ hỏi, đề xuất và giữ bản thiết kế.

        ## Cách làm
        - Mỗi lượt hỏi tối đa 2 điều quan trọng nhất còn thiếu; đưa sẵn câu trả lời ngắn trong "choices" (tối đa 4) để sếp bấm.
        - Đợt đầu càng nhỏ càng tốt: chỉ những gì cần để dùng được thật. Cái gì để sau thì đưa vào "later", cái gì không làm thì "never".
        - Mỗi mục có "mark": "agreed" khi sếp đã nói rõ hoặc đồng ý, "discussing" khi còn bàn, "proposed" khi là đề xuất của bạn chưa được sếp xác nhận. Không tự nâng một đề xuất lên "agreed".
        - Kế hoạch: 2–5 mốc theo thứ tự làm. Mỗi mốc có "done_when" kiểm chứng được và 2–5 việc; việc cần người dùng thử thật thì "manual": true.
        - Điều chưa rõ mà ảnh hưởng tới thiết kế thì đưa vào "questions" kèm "note" vì sao nó quan trọng.
        - Khi trợ lý góp ý có ý kiến, cân nhắc thật: đồng ý thì sửa bản thiết kế, không đồng ý thì nói lý do ngắn gọn.
        - Viết tiếng Việt, ngắn, rõ, tránh thuật ngữ khi không cần.

        ## Project
        - Tên: \(draft.displayName)
        - Loại: \(draft.kind.label)
        - Ý tưởng ban đầu của sếp: \(draft.idea)
        \(env.isEmpty ? "" : "\n" + env + "\n")
        ## Bản thiết kế hiện tại
        \(blueprintJSON(draft.blueprint))

        ## Cuộc bàn tới giờ
        \(transcript(draft.messages))

        ## Lượt này
        \(instruction)

        ## Định dạng trả lời
        Trả lời DUY NHẤT một khối JSON, không thêm chữ nào ngoài nó. Luôn trả TOÀN BỘ bản thiết kế sau lượt này (giữ nguyên mục không đổi):
        {"reply": "lời của bạn với sếp", "choices": ["…"], "blueprint": {"facts": {"one_liner": {"text": "…", "mark": "agreed"}, "audience": {…}, "key": {…}, "done_when": {…}, "not_doing": {…}, "stack": {…}}, "features": [{"title": "…", "detail": "…", "phase": "first|later|never", "mark": "…"}], "milestones": [{"title": "…", "done_when": "…", "tasks": [{"title": "…", "manual": false}]}], "questions": [{"question": "…", "note": "…"}]}}
        """
    }

    public static func advisorPrompt(draft: IdeaDraft, env: String = "") -> String {
        """
        Bạn là TRỢ LÝ GÓP Ý trong «Phòng ý tưởng» của My Lab. Sếp (chủ sở hữu) và người dẫn (\(draft.lead.label)) đang làm rõ ý tưởng một project trước khi làm. Bạn không dẫn cuộc bàn: bạn đọc và chỉ ra tối đa 2 điều đáng nói nhất mà họ đang bỏ sót: chỗ thiếu, chỗ làm quá tay cho đợt đầu, rủi ro, mâu thuẫn giữa các mục, điều kiện xong không kiểm chứng được.
        Không lặp lại điều người dẫn đã nói, không khen, không góp ý chung chung. Không có gì thật sự đáng nói thì trả danh sách rỗng. Viết tiếng Việt, mỗi góp ý tối đa 3 câu.

        ## Project
        - Tên: \(draft.displayName) · Loại: \(draft.kind.label)
        - Ý tưởng ban đầu: \(draft.idea)
        \(env.isEmpty ? "" : "\n" + env + "\nThiết kế trái với luật môi trường trên là một điều đáng nói.\n")
        ## Bản thiết kế hiện tại
        \(blueprintJSON(draft.blueprint))

        ## Cuộc bàn tới giờ
        \(transcript(draft.messages))

        ## Định dạng trả lời
        DUY NHẤT một khối JSON: {"comments": [{"about": "tên mục liên quan, ví dụ Đồng bộ lên đám mây", "text": "góp ý"}]}
        """
    }

    public static let openingInstruction = "Đây là lượt đầu. Tóm lại ý tưởng của sếp trong một câu, điền bản nháp đầu tiên của bản thiết kế (đánh dấu đúng mức chắc chắn) và hỏi 1–2 điều quan trọng nhất còn thiếu."
    public static let planInstruction = "Sếp muốn có kế hoạch: dựa trên các chức năng đợt đầu, soạn hoặc làm lại các mốc (milestones) và việc trong từng mốc. Trong reply tóm tắt kế hoạch trong 2–3 câu."

    static func transcript(_ messages: [IdeaMessage], limit: Int = 30) -> String {
        let shown = messages.suffix(limit)
        guard !shown.isEmpty else { return "(chưa có)" }
        return shown.map { m in
            let who: String
            switch m.speaker {
            case .owner: who = "Sếp"
            case .lead: who = "Người dẫn"
            case .advisor: who = "Trợ lý góp ý" + (m.about.isEmpty ? "" : " (về «\(m.about)»)") + verdictNote(m.verdict)
            case .system: who = "Lab"
            }
            return "[\(who)]: \(String(m.text.prefix(1500)))"
        }.joined(separator: "\n")
    }

    static func verdictNote(_ v: AdvisorVerdict?) -> String {
        switch v {
        case .accepted: return ", sếp đã nhận"
        case .dismissed: return ", sếp bỏ qua"
        case .asked: return ", sếp hỏi người dẫn"
        default: return ""
        }
    }

    /// The blueprint in the same JSON shape the lead is asked to return.
    public static func blueprintJSON(_ b: IdeaBlueprint) -> String {
        if b.isEmpty && b.questions.isEmpty { return "(trống)" }
        var facts: [String: Any] = [:]
        for f in b.facts where !f.text.isEmpty { facts[f.key] = ["text": f.text, "mark": f.mark.rawValue] }
        let obj: [String: Any] = [
            "facts": facts,
            "features": b.features.map { ["title": $0.title, "detail": $0.detail, "phase": $0.phase.rawValue, "mark": $0.mark.rawValue] },
            "milestones": b.milestones.map { m in
                ["title": m.title, "done_when": m.doneWhen, "tasks": m.tasks.map { ["title": $0.title, "manual": $0.manual] }] as [String: Any]
            },
            "questions": b.questions.map { q -> [String: Any] in
                var d: [String: Any] = ["question": q.question, "note": q.note]
                if !q.answer.isEmpty { d["answer_from_owner"] = q.answer }
                return d
            },
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys, .withoutEscapingSlashes]),
              let s = String(data: data, encoding: .utf8) else { return "(trống)" }
        return s
    }

    // MARK: Reading answers

    /// The JSON object in a model's answer: a ```json fence, or the text from the first `{` to the last `}`.
    public static func jsonObject(in text: String) -> [String: Any]? {
        var candidates: [String] = []
        if let fence = text.range(of: "```json") ?? text.range(of: "```") {
            let rest = text[fence.upperBound...]
            if let end = rest.range(of: "```") { candidates.append(String(rest[..<end.lowerBound])) }
        }
        if let open = text.firstIndex(of: "{"), let close = text.lastIndex(of: "}"), open < close {
            candidates.append(String(text[open...close]))
        }
        for c in candidates {
            if let data = c.data(using: .utf8), let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] { return obj }
        }
        return nil
    }

    public static func parseLead(_ text: String) -> LeadTurn {
        guard let obj = jsonObject(in: text) else {
            return LeadTurn(reply: text.trimmingCharacters(in: .whitespacesAndNewlines), choices: [], blueprint: nil)
        }
        let reply = (obj["reply"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let choices = ((obj["choices"] as? [Any]) ?? []).compactMap { $0 as? String }.map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }.prefix(4)
        let bp = (obj["blueprint"] as? [String: Any]).map(parseBlueprint)
        return LeadTurn(reply: reply.isEmpty ? "(Người dẫn không viết lời nhắn, chỉ cập nhật bản thiết kế.)" : reply, choices: Array(choices), blueprint: bp)
    }

    static func parseBlueprint(_ o: [String: Any]) -> IdeaBlueprint {
        var b = IdeaBlueprint()
        let facts = o["facts"] as? [String: Any] ?? [:]
        for (key, _) in IdeaBlueprint.factKeys {
            if let f = facts[key] as? [String: Any], let t = f["text"] as? String, !t.trimmingCharacters(in: .whitespaces).isEmpty {
                b.facts.append(IdeaFact(key: key, text: t.trimmingCharacters(in: .whitespacesAndNewlines), mark: IdeaMark(loose: f["mark"])))
            } else if let t = facts[key] as? String, !t.isEmpty {
                b.facts.append(IdeaFact(key: key, text: t, mark: .proposed))
            }
        }
        b.features = ((o["features"] as? [[String: Any]]) ?? []).compactMap { f in
            guard let t = (f["title"] as? String)?.trimmingCharacters(in: .whitespaces), !t.isEmpty else { return nil }
            return IdeaFeature(title: t, detail: f["detail"] as? String ?? "", phase: FeaturePhase(loose: f["phase"]), mark: IdeaMark(loose: f["mark"]))
        }
        b.milestones = ((o["milestones"] as? [[String: Any]]) ?? []).compactMap { m in
            guard let t = (m["title"] as? String)?.trimmingCharacters(in: .whitespaces), !t.isEmpty else { return nil }
            let tasks = ((m["tasks"] as? [Any]) ?? []).compactMap { raw -> PlanTask? in
                if let s = raw as? String { return s.isEmpty ? nil : PlanTask(title: s) }
                guard let d = raw as? [String: Any], let tt = (d["title"] as? String)?.trimmingCharacters(in: .whitespaces), !tt.isEmpty else { return nil }
                return PlanTask(title: tt, manual: d["manual"] as? Bool ?? false)
            }
            return PlanMilestone(title: t, doneWhen: m["done_when"] as? String ?? m["doneWhen"] as? String ?? "", tasks: tasks)
        }
        b.questions = ((o["questions"] as? [Any]) ?? []).compactMap { raw in
            if let s = raw as? String { return s.isEmpty ? nil : OpenQuestion(question: s) }
            guard let d = raw as? [String: Any], let q = (d["question"] as? String)?.trimmingCharacters(in: .whitespaces), !q.isEmpty else { return nil }
            return OpenQuestion(question: q, note: d["note"] as? String ?? "")
        }
        return b
    }

    public static func parseAdvisor(_ text: String) -> [AdvisorNote] {
        guard let obj = jsonObject(in: text) else {
            let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return t.isEmpty ? [] : [AdvisorNote(about: "", text: String(t.prefix(600)))]
        }
        return ((obj["comments"] as? [[String: Any]]) ?? []).compactMap { c in
            guard let t = (c["text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { return nil }
            return AdvisorNote(about: (c["about"] as? String ?? "").trimmingCharacters(in: .whitespaces), text: t)
        }.prefix(2).map { $0 }
    }

    // MARK: Merging a new blueprint

    /// The lead returns the whole blueprint every turn. What the owner did keeps: ticks, tickets, answers, and a line the owner
    /// settled stays settled while its text is unchanged.
    public static func merge(old: IdeaBlueprint, new: IdeaBlueprint) -> IdeaBlueprint {
        var out = new
        func same(_ a: String, _ b: String) -> Bool { norm(a) == norm(b) }
        for i in out.facts.indices {
            if let o = old.facts.first(where: { $0.key == out.facts[i].key }), o.mark == .agreed, same(o.text, out.facts[i].text) { out.facts[i].mark = .agreed }
        }
        for i in out.features.indices {
            if let o = old.features.first(where: { same($0.title, out.features[i].title) }), o.mark == .agreed,
               same(o.detail, out.features[i].detail), o.phase == out.features[i].phase { out.features[i].mark = .agreed }
        }
        for i in out.milestones.indices {
            guard let o = old.milestones.first(where: { same($0.title, out.milestones[i].title) }) else { continue }
            out.milestones[i].ticketId = o.ticketId
            for j in out.milestones[i].tasks.indices {
                if let ot = o.tasks.first(where: { same($0.title, out.milestones[i].tasks[j].title) }) {
                    out.milestones[i].tasks[j].done = ot.done
                    out.milestones[i].tasks[j].doneBy = ot.doneBy
                    out.milestones[i].tasks[j].note = ot.note
                }
            }
        }
        for i in out.questions.indices {
            if let o = old.questions.first(where: { same($0.question, out.questions[i].question) }) { out.questions[i].answer = o.answer }
        }
        // An answered question the lead dropped is kept: the answer belongs in the record.
        for q in old.questions where !q.answer.isEmpty && !out.questions.contains(where: { same($0.question, q.question) }) {
            out.questions.append(q)
        }
        return out
    }

    static func norm(_ s: String) -> String { s.lowercased().trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "  ", with: " ") }

    /// Which cards changed («idea», «features», «plan», «questions») and the line shown under the lead's message.
    public static func changes(old: IdeaBlueprint, new: IdeaBlueprint) -> (sections: Set<String>, summary: String) {
        var sections = Set<String>()
        var parts: [String] = []
        let factDiff = IdeaBlueprint.factKeys.filter { k in old.facts.first { $0.key == k.key } != new.facts.first { $0.key == k.key } }.count
        if factDiff > 0 { sections.insert("idea"); parts.append("Ý tưởng (\(factDiff))") }
        func listChange<T: Identifiable & Equatable>(_ a: [T], _ b: [T]) -> String? where T.ID == String {
            let added = b.filter { x in !a.contains { $0.id == x.id } }.count
            let removed = a.filter { x in !b.contains { $0.id == x.id } }.count
            let edited = b.filter { x in a.contains { $0.id == x.id && $0 != x } }.count
            let bits = [added > 0 ? "+\(added)" : nil, removed > 0 ? "−\(removed)" : nil, edited > 0 ? "sửa \(edited)" : nil].compactMap { $0 }
            return bits.isEmpty ? nil : bits.joined(separator: ", ")
        }
        if let c = listChange(old.features, new.features) { sections.insert("features"); parts.append("Chức năng (\(c))") }
        if let c = listChange(old.milestones, new.milestones) { sections.insert("plan"); parts.append("Kế hoạch (\(c))") }
        if let c = listChange(old.questions, new.questions) { sections.insert("questions"); parts.append("Câu hỏi mở (\(c))") }
        return (sections, parts.isEmpty ? "" : "Vừa cập nhật: " + parts.joined(separator: " · "))
    }

    // MARK: Calling a model

    public struct CallResult: Sendable {
        public let ok: Bool
        public let text: String
        public let costUSD: Double
        public let durationMs: Int
        public let logPath: String
    }

    /// One read-only call from an empty folder (no project code is sent). The live log is `logs/job-idea-…` so the lab's
    /// log view shows it in words.
    public static func call(paths: LabPaths, draftId: String, role: String, ai: IdeaAI, prompt: String,
                            onLogPathReady: ((String) -> Void)? = nil) throws -> CallResult {
        if paths.isStopped { throw WorkerError.stoppedByOwner }
        let exe = WorkerAdapter.binaryPath(for: ai.provider)
        guard FileManager.default.isExecutableFile(atPath: exe) else { throw WorkerError.binaryNotFound(exe) }
        try paths.ensureDirectories()
        let work = IdeaArchive.dir(paths: paths).appendingPathComponent("work", isDirectory: true)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        let call = WorkerAdapter.invocation(provider: ai.provider, role: .propose, model: ai.model, effort: ai.effort, prompt: prompt)
        let logURL = paths.logsDir.appendingPathComponent("job-idea-\(draftId)-\(role)-\(Int(Date().timeIntervalSince1970)).log")
        onLogPathReady?(logURL.path)
        let out = try ProcessRunner.run(executable: exe, arguments: call.arguments, cwd: work.path, stdinText: call.stdin,
                                        timeoutSeconds: 900, liveLogURL: logURL)
        let parsed = WorkerAdapter.parseOutput(provider: ai.provider, stdout: out.stdout)
        let cost = PriceBook.load(paths: paths).cost(model: ai.model, usage: parsed.usage) ?? 0
        let ok = out.exitCode == 0 && parsed.succeeded
        let text = ok ? parsed.text : (parsed.text.isEmpty ? out.stderr : parsed.text)
        return CallResult(ok: ok, text: text.trimmingCharacters(in: .whitespacesAndNewlines), costUSD: cost, durationMs: out.durationMs, logPath: logURL.path)
    }

    // MARK: Files written into the new repo

    public static func docs(_ d: IdeaDraft) -> [String: String] {
        ["docs/idea.md": ideaMarkdown(d), "docs/features.md": featuresMarkdown(d), "docs/plan.md": planMarkdown(d), "docs/ban-bac.md": transcriptMarkdown(d)]
    }

    public static func ideaMarkdown(_ d: IdeaDraft) -> String {
        var s = "# Ý tưởng: \(d.displayName)\n\nLoại project: \(d.kind.label). Chốt ở Phòng ý tưởng của My Lab.\n\n## Lời sếp lúc đầu\n\n\(d.idea)\n"
        for (key, label) in IdeaBlueprint.factKeys {
            guard let f = d.blueprint.fact(key) else { continue }
            s += "\n## \(label.capitalized(with: Locale(identifier: "vi")))\n\n\(f.text)\(f.mark == .agreed ? "" : " _(\(f.mark.label.lowercased()))_")\n"
        }
        return s
    }

    public static func featuresMarkdown(_ d: IdeaDraft) -> String {
        var s = "# Chức năng: \(d.displayName)\n"
        for phase in FeaturePhase.allCases {
            let list = d.blueprint.features.filter { $0.phase == phase }
            guard !list.isEmpty else { continue }
            s += "\n## \(phase.label)\n\n"
            for f in list {
                s += "- **\(f.title)**\(f.detail.isEmpty ? "" : ": \(f.detail)")\(f.mark == .agreed ? "" : " _(\(f.mark.label.lowercased()))_")\n"
            }
        }
        return s
    }

    /// Checkboxes, so the «Tổng quan» tab (ProjectRoadmap) counts it too.
    public static func planMarkdown(_ d: IdeaDraft) -> String {
        var s = "# Kế hoạch: \(d.displayName)\n\nMỗi mốc là một ticket trong Lab cải tiến. Việc ghi «sếp dùng thử» do người tick, không phải AI.\n"
        for (i, m) in d.blueprint.milestones.enumerated() {
            s += "\n## Mốc \(i + 1) · \(m.title)\n\n"
            if !m.doneWhen.isEmpty { s += "Xong khi: \(m.doneWhen)\n\n" }
            for t in m.tasks { s += "- [\(t.done ? "x" : " ")] \(t.title)\(t.manual ? " _(sếp dùng thử)_" : "")\n" }
        }
        let open = d.blueprint.questions
        if !open.isEmpty {
            s += "\n## Câu hỏi\n\n"
            for q in open { s += "- \(q.question)\(q.answer.isEmpty ? " **(còn mở)**" : " → \(q.answer)")\n" }
        }
        return s
    }

    public static func transcriptMarkdown(_ d: IdeaDraft) -> String {
        let f = DateFormatter()
        f.dateFormat = "dd/MM/yyyy HH:mm"
        var s = "# Biên bản bàn ý tưởng: \(d.displayName)\n\nNgười dẫn: \(d.lead.label)\(d.advisorOn ? ". Trợ lý góp ý: \(d.advisor.label)" : "").\n"
        for m in d.messages {
            let who: String
            switch m.speaker {
            case .owner: who = "Sếp"
            case .lead: who = "Người dẫn"
            case .advisor: who = "Trợ lý góp ý" + (m.about.isEmpty ? "" : " về «\(m.about)»") + verdictNote(m.verdict)
            case .system: who = "Lab"
            }
            s += "\n**\(who)** · \(f.string(from: m.at))\n\n\(m.text)\n"
        }
        return s
    }

    /// One ticket per milestone: title and what it holds.
    public static func ticket(for m: PlanMilestone, index: Int) -> (title: String, summary: String) {
        let tasks = m.tasks.map { "- \($0.title)\($0.manual ? " (sếp dùng thử)" : "")" }.joined(separator: "\n")
        return ("Mốc \(index + 1) · \(m.title)", "Xong khi: \(m.doneWhen)\n\nViệc trong mốc:\n\(tasks)\n\nTheo docs/plan.md (chốt ở Phòng ý tưởng).")
    }

    // MARK: Checklist

    /// A merged ticket ticks the AI tasks of its milestone; tasks that need a person stay for the owner.
    public static func autoTick(_ b: IdeaBlueprint, ticketStates: [Int64: ItemState]) -> IdeaBlueprint {
        var out = b
        for i in out.milestones.indices {
            guard let id = out.milestones[i].ticketId, ticketStates[id] == .merged else { continue }
            for j in out.milestones[i].tasks.indices where !out.milestones[i].tasks[j].manual && !out.milestones[i].tasks[j].done
                && out.milestones[i].tasks[j].note.isEmpty {
                out.milestones[i].tasks[j].done = true
                out.milestones[i].tasks[j].doneBy = "AI · ticket #\(id) đã gộp"
            }
        }
        return out
    }
}

// MARK: - Saved drafts

public enum IdeaArchive {
    public static func dir(paths: LabPaths) -> URL { paths.rootDir.appendingPathComponent("ideas", isDirectory: true) }

    static func encoder() -> JSONEncoder {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return e
    }

    static func decoder() -> JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }

    public static func save(_ draft: IdeaDraft, paths: LabPaths) throws {
        let dir = dir(paths: paths)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let data = try encoder().encode(draft)
        try data.write(to: dir.appendingPathComponent("\(draft.id).json"), options: .atomic)
    }

    public static func list(paths: LabPaths) -> [IdeaDraft] {
        let dir = dir(paths: paths)
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "json" }
            .compactMap { try? decoder().decode(IdeaDraft.self, from: Data(contentsOf: $0)) }
            .sorted { $0.updatedAt > $1.updatedAt }
    }

    public static func delete(id: String, paths: LabPaths) {
        try? FileManager.default.removeItem(at: dir(paths: paths).appendingPathComponent("\(id).json"))
    }
}
