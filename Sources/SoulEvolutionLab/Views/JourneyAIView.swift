import SoulLabKit
import SwiftUI

// «Nhờ AI vẽ hành trình» (t14): the owner types a request («tuần này app có gì mới?») above the timeline of «Hành trình»;
// a read-only model reads the commits and closed tickets and answers with data the lab draws: a summary, work per
// day, highlights tied to a commit or a #ticket, and plans the owner can tick and turn into tickets.

// MARK: - What the model returns

// Lenient reading: a missing field, a number written as text or a wrong type never throws the whole answer away.
struct JourneyVisual: Codable, Equatable {
    struct Day: Codable, Equatable {
        var date: String
        var commits: Int
        var tickets: Int
        var note: String

        enum CodingKeys: String, CodingKey { case date, commits, tickets, note }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            date = c.text(.date); commits = max(0, c.int(.commits)); tickets = max(0, c.int(.tickets)); note = c.text(.note)
        }
    }

    struct Highlight: Codable, Equatable {
        var text: String
        /// A short commit hash («708b51a») or a ticket («#26»); empty when the point has no single source.
        var ref: String

        enum CodingKeys: String, CodingKey { case text, ref }
        init(from decoder: Decoder) throws {
            if let s = try? decoder.singleValueContainer().decode(String.self) { text = s; ref = ""; return }
            let c = try decoder.container(keyedBy: CodingKeys.self)
            text = c.text(.text); ref = c.text(.ref)
        }
    }

    struct HighlightGroup: Codable, Equatable {
        var title: String
        var items: [Highlight]

        enum CodingKeys: String, CodingKey { case title, items }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            title = c.text(.title)
            items = (c.list(.items) as [Highlight]).filter { !$0.text.isEmpty }
        }
    }

    struct Plan: Codable, Equatable, Identifiable {
        var id: String { title }
        var title: String
        var detail: String
        /// One of `ItemKind` (fix, capability, data, eval, doc).
        var kind: String

        var itemKind: ItemKind { ItemKind(rawValue: kind.lowercased().trimmingCharacters(in: .whitespaces)) ?? .capability }

        enum CodingKeys: String, CodingKey { case title, detail, kind }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            title = c.text(.title); detail = c.text(.detail); kind = c.text(.kind)
        }
    }

    var title: String
    var summary: String
    var days: [Day]
    var groups: [HighlightGroup]
    var plans: [Plan]

    var isEmpty: Bool { summary.isEmpty && days.isEmpty && groups.isEmpty && plans.isEmpty }

    enum CodingKeys: String, CodingKey { case title, summary, days, groups, plans }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        title = c.text(.title)
        summary = c.text(.summary)
        days = (c.list(.days) as [Day]).filter { !$0.date.isEmpty }
        groups = (c.list(.groups) as [HighlightGroup]).filter { !$0.items.isEmpty }
        var seen = Set<String>()
        plans = (c.list(.plans) as [Plan]).filter { !$0.title.isEmpty && seen.insert($0.title).inserted }
    }
}

private struct LenientInt: Decodable {
    let value: Int
    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let i = try? c.decode(Int.self) { value = i }
        else if let d = try? c.decode(Double.self) { value = Int(d) }
        else if let s = try? c.decode(String.self) { value = Int(s.trimmingCharacters(in: .whitespaces)) ?? 0 }
        else { value = 0 }
    }
}

/// Decodes the elements of an array one by one and keeps the readable ones.
private struct LenientList<T: Decodable>: Decodable {
    let items: [T]
    /// Accepts any value without reading it, so an unreadable element is stepped over.
    private struct Skip: Decodable { init(from decoder: Decoder) throws {} }
    init(from decoder: Decoder) throws {
        var c = try decoder.unkeyedContainer()
        var out: [T] = []
        while !c.isAtEnd, out.count < 200 {
            if let v = try? c.decode(T.self) { out.append(v) } else if (try? c.decode(Skip.self)) == nil { break }
        }
        items = out
    }
}

private extension KeyedDecodingContainer {
    func text(_ key: Key) -> String {
        if let s = try? decodeIfPresent(String.self, forKey: key) { return s.trimmingCharacters(in: .whitespacesAndNewlines) }
        if let i = try? decodeIfPresent(Int.self, forKey: key) { return String(i) }
        return ""
    }
    func int(_ key: Key) -> Int { (try? decodeIfPresent(LenientInt.self, forKey: key))?.value ?? 0 }
    func list<T: Decodable>(_ key: Key) -> [T] { (try? decodeIfPresent(LenientList<T>.self, forKey: key))?.items ?? [] }
}

// MARK: - Prompt and parsing

enum JourneyAI {
    private static let stamp: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm"
        return f
    }()

    /// What the model reads: the owner's request, the commits and the tickets the lab closed (date, title, +/−, cost).
    static func prompt(project: Project, request: String, commits: [GitHistoryEntry],
                       tickets: [(item: ImprovementItem, closed: Date, cost: Double)], now: Date = Date()) -> String {
        let commitLines = commits.prefix(200).map {
            "- \(stamp.string(from: $0.date)) · commit \($0.hash) · +\($0.insertions) −\($0.deletions) · \($0.filesChanged) file · \($0.subject)"
        }
        let ticketLines = tickets.prefix(120).map {
            "- \(stamp.string(from: $0.closed)) · #\($0.item.id) · \($0.item.state == .merged ? "đã merge" : "đã bỏ") · \($0.item.kind.rawValue) · chi phí AI \($0.cost.usdText) · \($0.item.title)"
        }
        return """
        Bạn là trợ lý của chủ dự án «\(project.name)». Chủ dự án hỏi về hành trình của dự án và muốn xem dưới dạng hình vẽ.
        Hôm nay là \(stamp.string(from: now)). Chỉ đọc, không sửa file nào. Dữ liệu chính ở dưới; cần thì đọc thêm repo ở thư mục hiện tại.

        YÊU CẦU CỦA CHỦ DỰ ÁN:
        \(request)

        COMMIT (mới nhất trước):
        \(commitLines.isEmpty ? "(không có)" : commitLines.joined(separator: "\n"))

        TICKET LAB ĐÃ ĐÓNG (mới nhất trước):
        \(ticketLines.isEmpty ? "(không có)" : ticketLines.joined(separator: "\n"))

        Trả lời ĐÚNG MỘT khối JSON, không thêm chữ nào ngoài JSON, viết tiếng Việt, theo mẫu:
        {
          "title": "tiêu đề ngắn cho bản vẽ",
          "summary": "2–4 câu trả lời thẳng yêu cầu",
          "days": [{"date": "yyyy-MM-dd", "commits": 0, "tickets": 0, "note": "một câu ngắn"}],
          "groups": [{"title": "tên nhóm (vd Tính năng mới, Sửa lỗi, Chi phí)", "items": [{"text": "một điểm nổi bật", "ref": "mã commit hoặc #id ticket, để trống nếu không có"}]}],
          "plans": [{"title": "việc nên làm tiếp", "detail": "vì sao và làm gì, 1–3 câu", "kind": "fix|capability|data|eval|doc"}]
        }
        Quy tắc:
        - "days": chỉ những ngày trong khoảng thời gian yêu cầu nói tới (không nói thì 14 ngày gần nhất), cũ trước mới sau; đếm đúng theo dữ liệu trên.
        - "ref" phải là mã commit hoặc «#id» có trong dữ liệu trên; không bịa.
        - "groups": tối đa 5 nhóm, mỗi nhóm tối đa 8 điểm.
        - "plans": 2–6 việc cụ thể, mỗi việc đủ rõ để thành một ticket.
        """
    }

    /// The JSON block of the answer; tolerates code fences and text around it.
    static func parse(_ text: String) -> JourneyVisual? {
        guard let end = text.lastIndex(of: "}") else { return nil }
        var starts: [String.Index] = []
        var i = text.startIndex
        while i < end, starts.count < 20 {
            if text[i] == "{" { starts.append(i) }
            i = text.index(after: i)
        }
        for start in starts {
            guard let data = String(text[start...end]).data(using: .utf8),
                  let v = try? JSONDecoder().decode(JourneyVisual.self, from: data), !v.isEmpty else { continue }
            return v
        }
        return nil
    }
}

// MARK: - One request per project

@MainActor
final class JourneyAIModel: ObservableObject {
    /// One per project: switching screen or project and coming back keeps the drawing.
    private static var byProject: [String: JourneyAIModel] = [:]

    static func of(_ projectId: String) -> JourneyAIModel {
        if let m = byProject[projectId] { return m }
        let m = JourneyAIModel(projectId: projectId)
        byProject[projectId] = m
        return m
    }

    let projectId: String
    @Published var prompt = ""
    @Published private(set) var running = false
    @Published private(set) var startedAt: Date?
    @Published private(set) var logTail: [String] = []
    @Published private(set) var visual: JourneyVisual?
    @Published private(set) var askedPrompt = ""
    @Published private(set) var costUSD: Double = 0
    @Published private(set) var modelLabel = ""
    /// Plans ticked by the owner, and the ticket each created plan became.
    @Published var picked: Set<String> = []
    @Published private(set) var created: [String: Int64] = [:]
    private var pollTask: Task<Void, Never>?

    private init(projectId: String) { self.projectId = projectId }

    func run(_ request: String, store: LabStore, provider: WorkerProvider, model: String, effort: WorkerEffort?) {
        let q = request.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty, !running, let project = store.selectedProject, project.id == projectId else { return }
        if store.askApproval(project: project, models: [(provider, model)], retry: { [weak self, weak store] in
            guard let self, let store else { return }
            self.run(q, store: store, provider: provider, model: model, effort: effort)
        }) { return }

        let tickets = store.selectedProjectItems
            .filter { $0.state == .merged || $0.state == .discarded }
            .compactMap { item -> (item: ImprovementItem, closed: Date, cost: Double)? in
                guard let d = ProjectDates.parse(item.closedAt) ?? ProjectDates.parse(item.updatedAt) else { return nil }
                return (item, d, store.ticketCost(itemId: item.id))
            }
            .sorted { $0.closed > $1.closed }
        let brief = JourneyAI.prompt(project: project, request: q, commits: store.repoHistory, tickets: tickets)

        store.beginRun(["diagnose": (provider, model, effort?.rawValue)])
        store.bannerError = nil
        running = true
        startedAt = Date()
        logTail = []
        askedPrompt = q
        let label = store.models(for: provider).first(where: { $0.id == model })?.label ?? model
        modelLabel = "\(provider.displayName) · \(label)"
        let paths = store.paths, db = store.db
        Task.detached(priority: .userInitiated) {
            let result = Result {
                try WorkerAdapter.run(paths: paths, db: db, project: project, itemId: 0, role: .diagnose, provider: provider, model: model,
                                      effort: effort?.rawValue, brief: brief, cwd: project.repoPath) { log in
                    Task { @MainActor in self.follow(log) }
                }
            }
            await MainActor.run { self.finish(result, store: store) }
        }
    }

    private func finish(_ result: Result<WorkerRunResult, Error>, store: LabStore) {
        running = false
        pollTask?.cancel()
        pollTask = nil
        switch result {
        case .success(let res):
            if res.ok, let v = JourneyAI.parse(res.text) {
                visual = v
                costUSD = res.costUSD
                picked = []
                created = [:]
            } else if !res.ok {
                store.bannerError = "AI chưa vẽ được hành trình (exit \(res.exitCode)). Xem log rồi thử lại hoặc đổi model."
            } else {
                store.bannerError = "Model trả lời nhưng không có bản vẽ đọc được. Thử lại hoặc đổi model."
            }
        case .failure(let error):
            store.reportRunError(error)
        }
        store.refreshAll()
    }

    /// Live log of the call: the last readable lines, while it runs.
    private func follow(_ path: String) {
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                if let raw = try? String(contentsOfFile: path, encoding: .utf8) {
                    let lines = WorkerAdapter.readableLog(raw)
                        .split(separator: "\n")
                        .map { $0.trimmingCharacters(in: .whitespaces) }
                        .filter { !$0.isEmpty }
                    self?.logTail = Array(lines.suffix(4))
                }
                guard self?.running == true else { break }
                try? await Task.sleep(nanoseconds: 700_000_000)
            }
        }
    }

    func clear() {
        visual = nil
        picked = []
        created = [:]
    }

    /// «Tạo ticket cho mục đã chọn»: one ticket per ticked plan, in the selected project.
    func createPicked(store: LabStore) {
        guard let v = visual, store.selectedProjectId == projectId else { return }
        for plan in v.plans where picked.contains(plan.id) && created[plan.id] == nil {
            let summary = (plan.detail.isEmpty ? plan.title : plan.detail) + "\n\n(Đề xuất từ «Nhờ AI vẽ hành trình»: \(askedPrompt))"
            if let item = store.createItem(title: plan.title, summary: summary, kind: plan.itemKind) {
                created[plan.id] = item.id
            }
        }
        picked.subtract(created.keys)
    }
}

// MARK: - The drawing

struct JourneyVisualCard: View {
    @Environment(\.colorScheme) private var scheme
    @EnvironmentObject var store: LabStore
    @ObservedObject var ai: JourneyAIModel

    private static let isoDay: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    var body: some View {
        if let v = ai.visual {
            VStack(alignment: .leading, spacing: 16) {
                header(v)
                if !v.summary.isEmpty {
                    Text(v.summary)
                        .font(.system(size: 13))
                        .foregroundColor(LiquidPalette.textPrimary(scheme))
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
                if !v.days.isEmpty { dayChart(v.days) }
                if !v.groups.isEmpty { highlights(v.groups) }
                if !v.plans.isEmpty { plans(v.plans) }
            }
            .padding(16)
            .liquidGlassCard(cornerRadius: 14)
        }
    }

    private func header(_ v: JourneyVisual) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "sparkles").foregroundColor(LiquidPalette.accentBlue)
            VStack(alignment: .leading, spacing: 2) {
                Text(v.title.isEmpty ? "Hành trình theo yêu cầu" : v.title)
                    .font(.system(size: 15, weight: .bold))
                    .foregroundColor(LiquidPalette.textPrimary(scheme))
                Text("“\(ai.askedPrompt)” · \(ai.modelLabel) · \(ai.costUSD.usdText)")
                    .font(.system(size: 11))
                    .foregroundColor(LiquidPalette.textMuted(scheme))
                    .lineLimit(1)
            }
            Spacer()
            Button {
                withAnimation(.easeOut(duration: 0.2)) { ai.clear() }
            } label: {
                Image(systemName: "xmark")
            }
            .buttonStyle(LiquidGlassButtonStyle())
            .help("Đóng bản vẽ")
        }
    }

    // Work per day: commits (green) under closed tickets (blue), one stacked bar per day.

    private func dayChart(_ all: [JourneyVisual.Day]) -> some View {
        let days = Array(all.sorted { $0.date < $1.date }.suffix(31))
        let peak = max(1, days.map { $0.commits + $0.tickets }.max() ?? 1)
        let chartHeight: CGFloat = 96
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                Text("Số việc theo ngày")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(LiquidPalette.textPrimary(scheme))
                legend("Commit", LiquidPalette.accentEmerald)
                legend("Ticket đã đóng", LiquidPalette.accentBlue)
                Spacer()
            }
            HStack(alignment: .bottom, spacing: 6) {
                ForEach(Array(days.enumerated()), id: \.offset) { _, d in
                    let total = d.commits + d.tickets
                    let hc = chartHeight * CGFloat(d.commits) / CGFloat(peak)
                    let ht = chartHeight * CGFloat(d.tickets) / CGFloat(peak)
                    VStack(spacing: 4) {
                        Text(total > 0 ? "\(total)" : " ")
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundColor(LiquidPalette.textSecondary(scheme))
                            .fixedSize()
                        VStack(spacing: 1) {
                            Spacer(minLength: 0)
                            if d.tickets > 0 {
                                RoundedRectangle(cornerRadius: 3, style: .continuous)
                                    .fill(LiquidPalette.accentBlue)
                                    .frame(height: max(2, ht))
                            }
                            if d.commits > 0 {
                                RoundedRectangle(cornerRadius: 3, style: .continuous)
                                    .fill(LiquidPalette.accentEmerald)
                                    .frame(height: max(2, hc))
                            }
                        }
                        .frame(maxWidth: 26)
                        .frame(height: chartHeight + 2)
                        .contentShape(Rectangle())
                        .help("\(shortDay(d.date)): \(d.commits) commit · \(d.tickets) ticket" + (d.note.isEmpty ? "" : "\n\(d.note)"))
                        Text(shortDay(d.date))
                            .font(.system(size: 9.5))
                            .foregroundColor(LiquidPalette.textMuted(scheme))
                            .lineLimit(1)
                            .fixedSize()
                    }
                    .frame(maxWidth: .infinity)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(shortDay(d.date)): \(d.commits) commit, \(d.tickets) ticket")
                }
            }
            .overlay(alignment: .bottom) {
                Rectangle().fill(LiquidPalette.textMuted(scheme).opacity(0.3)).frame(height: 1).padding(.bottom, 17)
            }
        }
    }

    private func legend(_ text: String, _ color: Color) -> some View {
        HStack(spacing: 5) {
            RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 9, height: 9)
            Text(text).font(.system(size: 11)).foregroundColor(LiquidPalette.textSecondary(scheme))
        }
    }

    private func shortDay(_ s: String) -> String {
        guard let d = Self.isoDay.date(from: String(s.prefix(10))) else { return s }
        return ProjectDates.shortDay.string(from: d)
    }

    // Highlights: one row of chips per group; a #ticket opens the ticket.

    private func highlights(_ groups: [JourneyVisual.HighlightGroup]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(Array(groups.enumerated()), id: \.offset) { _, g in
                VStack(alignment: .leading, spacing: 6) {
                    Text(g.title.isEmpty ? "Điểm nổi bật" : g.title)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(LiquidPalette.textSecondary(scheme))
                    FlowLayout(spacing: 6) {
                        ForEach(Array(g.items.enumerated()), id: \.offset) { _, h in chip(h) }
                    }
                }
            }
        }
    }

    /// «#26» of a ticket of this lab, else nil.
    private func ticketId(_ ref: String) -> Int64? {
        let r = ref.trimmingCharacters(in: .whitespaces)
        guard r.hasPrefix("#"), let id = Int64(r.dropFirst()), store.allItems.contains(where: { $0.id == id }) else { return nil }
        return id
    }

    @ViewBuilder
    private func chip(_ h: JourneyVisual.Highlight) -> some View {
        let label = HStack(spacing: 6) {
            Text(h.text)
                .font(.system(size: 12))
                .foregroundColor(LiquidPalette.textPrimary(scheme))
                .lineLimit(2)
            if !h.ref.isEmpty {
                Text(h.ref)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(LiquidPalette.accentBlue)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .frame(maxWidth: 420, alignment: .leading)
        .background(Capsule().fill(LiquidPalette.accentBlue.opacity(0.10)))
        .overlay(Capsule().stroke(LiquidPalette.accentBlue.opacity(0.22), lineWidth: 1))

        if let id = ticketId(h.ref) {
            Button { store.openItem(id) } label: { label }
                .buttonStyle(.plain)
                .pointerCursor()
                .help("Mở ticket #\(id) trong Lab cải tiến")
        } else {
            label.textSelection(.enabled)
        }
    }

    // Proposed plans: tick, then one ticket per ticked plan.

    private func plans(_ list: [JourneyVisual.Plan]) -> some View {
        let open = list.filter { ai.created[$0.id] == nil }
        let pickedCount = open.filter { ai.picked.contains($0.id) }.count
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Kế hoạch đề xuất")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(LiquidPalette.textPrimary(scheme))
                Spacer()
                if !open.isEmpty {
                    Button(pickedCount == open.count ? "Bỏ chọn hết" : "Chọn hết") {
                        if pickedCount == open.count { ai.picked = [] } else { ai.picked = Set(open.map(\.id)) }
                    }
                    .buttonStyle(LiquidGlassButtonStyle())
                }
            }
            ForEach(list) { p in planRow(p) }
            HStack {
                Spacer()
                Button {
                    ai.createPicked(store: store)
                } label: {
                    Label(pickedCount > 0 ? "Tạo ticket cho mục đã chọn (\(pickedCount))" : "Tạo ticket cho mục đã chọn",
                          systemImage: "plus.circle.fill")
                }
                .buttonStyle(LiquidGlassButtonStyle(prominent: true, tint: LiquidPalette.accentEmerald))
                .disabled(pickedCount == 0)
                .help("Mỗi mục đã tick thành một ticket mới trong Lab cải tiến của dự án này.")
            }
        }
    }

    private func planRow(_ p: JourneyVisual.Plan) -> some View {
        let createdId = ai.created[p.id]
        let on = ai.picked.contains(p.id)
        return HStack(alignment: .top, spacing: 10) {
            if let createdId {
                Button { store.openItem(createdId) } label: {
                    Image(systemName: "checkmark.circle.fill").foregroundColor(LiquidPalette.accentEmerald)
                }
                .buttonStyle(.plain)
                .pointerCursor()
                .help("Đã tạo ticket #\(createdId). Bấm để mở.")
            } else {
                Image(systemName: on ? "checkmark.square.fill" : "square")
                    .font(.system(size: 14))
                    .foregroundColor(on ? LiquidPalette.accentBlue : LiquidPalette.textMuted(scheme))
            }
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(p.title)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundColor(LiquidPalette.textPrimary(scheme))
                    LiquidPill(text: p.itemKind.label)
                    if let createdId {
                        Text("đã tạo #\(createdId)")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundColor(LiquidPalette.accentEmerald)
                    }
                }
                if !p.detail.isEmpty {
                    Text(p.detail)
                        .font(.system(size: 12))
                        .foregroundColor(LiquidPalette.textSecondary(scheme))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(on ? LiquidPalette.accentBlue.opacity(0.10) : Color.clear)
        )
        .contentShape(Rectangle())
        .onTapGesture {
            guard createdId == nil else { return }
            if on { ai.picked.remove(p.id) } else { ai.picked.insert(p.id) }
        }
        .pointerCursor()
    }
}
