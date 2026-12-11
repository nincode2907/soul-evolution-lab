import SoulLabKit
import SwiftUI

// Screens of a project WITHOUT the evolution plugin (every project but SoulCore): «Tổng quan» (report + roadmap
// when the repo has a plan file) and «Hành trình» (commits, merged tickets, AI cost). The improvement lab reuses
// ImprovementHubView without its data-review stage.

extension LabStore {
    /// Opens a ticket in «Lab cải tiến»: the one way every «Xem» / «Mở ticket» button leads to a ticket (#44).
    /// A ticket of another project selects that project first (its items are read synchronously by `refreshAll`, so
    /// the ticket is in `selectedProjectItems` before the improvement screen looks for it); `tab` nil = the ticket's step.
    func openItem(_ id: Int64, tab: TicketTab? = nil) {
        let route = TicketNavigation.route(to: id, tab: tab, items: allItems, selectedProjectId: selectedProjectId)
        if let other = route.switchProject { selectProject(other) }
        destination = .improvement
        focusTab = route.tab
        focusItemId = route.itemId
    }

    /// Newest result card (verify summary) of the selected project's tickets.
    func latestProjectResult() -> (item: ImprovementItem, card: ResultCard)? {
        for item in selectedProjectItems.sorted(by: { $0.updatedAt > $1.updatedAt }) {
            if let card = try? db.latestResultCard(itemId: item.id) { return (item, card) }
        }
        return nil
    }
}

enum ProjectDates {
    private static let iso: ISO8601DateFormatter = ISO8601DateFormatter()
    private static let isoFrac: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    static func parse(_ s: String?) -> Date? {
        guard let s, !s.isEmpty else { return nil }
        return iso.date(from: s) ?? isoFrac.date(from: s)
    }

    static let day: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "vi_VN")
        f.dateFormat = "EEEE, dd/MM/yyyy"
        return f
    }()

    static let shortDay: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "dd/MM"
        return f
    }()

    static let time: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f
    }()
}

/// Small section caption used by both screens.
private struct SectionCaption: View {
    let text: String
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        Text(text.uppercased())
            .font(.system(size: 11, weight: .semibold))
            .tracking(0.8)
            .foregroundColor(LiquidPalette.textMuted(scheme))
    }
}

private struct StatTile: View {
    let title: String
    let value: String
    var note: String = ""
    var tint: Color = LiquidPalette.accentBlue
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Circle().fill(tint).frame(width: 6, height: 6)
                Text(title)
                    .font(.system(size: 11.5))
                    .foregroundColor(LiquidPalette.textSecondary(scheme))
            }
            Text(value)
                .font(.system(size: 22, weight: .bold, design: .rounded))
                .foregroundColor(LiquidPalette.textPrimary(scheme))
            // Always one note line so every tile in a row has the same height.
            Text(note.isEmpty ? " " : note)
                .font(.system(size: 11))
                .foregroundColor(LiquidPalette.textMuted(scheme))
                .lineLimit(1)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .liquidGlassCard(cornerRadius: 12)
    }
}

private struct ProjectHeader: View {
    let project: Project
    let subtitle: String
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            ProjectIconView(project: project, size: 46)
            VStack(alignment: .leading, spacing: 4) {
                Text(project.name)
                    .font(.system(size: 30, weight: .bold))
                    .foregroundColor(LiquidPalette.textPrimary(scheme))
                Text(subtitle)
                    .font(.system(size: 13))
                    .foregroundColor(LiquidPalette.textSecondary(scheme))
            }
            Spacer()
        }
    }
}

// MARK: - Tổng quan

struct ProjectOverviewView: View {
    @Environment(\.colorScheme) private var scheme
    @EnvironmentObject var store: LabStore
    @State private var showCommands = false

    var body: some View {
        ScrollViewReader { proxy in
        ScrollView(showsIndicators: false) {
            if let project = store.selectedProject {
                VStack(alignment: .leading, spacing: 20) {
                    ProjectHeader(project: project, subtitle: "Hiểu dự án bằng hình · báo cáo · lộ trình")
                        .editable("project.header", "Đầu trang project")
                        .id("top")
                    ProjectUnderstandingSection(project: project)
                        .editable("project.understanding", "Hiểu dự án (sơ đồ, sức khỏe)")
                    if store.projectLoading, store.repoScan == nil {
                        SkeletonSection(lines: 4, height: 150)
                        SkeletonSection(lines: 3)
                    } else {
                        reportSection(project).editable("project.report", "Báo cáo project")
                        roadmapSection.editable("project.roadmap", "Lộ trình project")
                        gitSection.editable("project.git", "Git của project")
                    }
                    ProjectSlotsSection(place: .overview)
                }
                .animation(.easeOut(duration: 0.25), value: store.projectLoading)
                .padding(.horizontal, 24)
                .padding(.bottom, 24)
            }
        }
        // A text field further down (the question box) can take the focus and pull the page to it: start at the top.
        .onAppear { DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { proxy.scrollTo("top", anchor: .top) } }
        .onChange(of: store.selectedProjectId) { _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { proxy.scrollTo("top", anchor: .top) }
        }
        }
    }

    // Báo cáo

    private func reportSection(_ project: Project) -> some View {
        let items = store.selectedProjectItems
        let open = items.filter { !$0.state.isTerminal }
        let merged = items.filter { $0.state == .merged }
        let discarded = items.filter { $0.state == .discarded }
        let waiting = items.filter { $0.state.needsOwnerAttention }
        let jobs = store.projectJobs
        let weekAgo = Date().addingTimeInterval(-7 * 86_400)
        let weekCost = jobs.filter { (ProjectDates.parse($0.startedAt) ?? .distantPast) >= weekAgo }.reduce(0) { $0 + $1.costUSD }
        let totalCost = jobs.reduce(0) { $0 + $1.costUSD }

        return VStack(alignment: .leading, spacing: 10) {
            SectionCaption(text: "Báo cáo")
            HStack(spacing: 10) {
                StatTile(title: "Ticket đang mở", value: "\(open.count)",
                         note: waiting.isEmpty ? "không có gì chờ duyệt" : "\(waiting.count) chờ bạn duyệt",
                         tint: waiting.isEmpty ? LiquidPalette.accentBlue : LiquidPalette.accentCoral)
                StatTile(title: "Đã merge", value: "\(merged.count)",
                         note: discarded.isEmpty ? "" : "\(discarded.count) ticket đã bỏ", tint: LiquidPalette.accentEmerald)
                StatTile(title: "Chi phí AI 7 ngày", value: weekCost.usdText, note: "tổng \(totalCost.usdText)", tint: LiquidPalette.accentAmber)
                StatTile(title: "Lượt chạy AI", value: "\(jobs.count)",
                         note: jobs.first.flatMap { ProjectDates.parse($0.startedAt) }.map { "gần nhất \(ProjectDates.shortDay.string(from: $0))" } ?? "chưa chạy",
                         tint: LiquidPalette.accentBlue)
            }
            verifyCard(project)
            EnvFilePanel(project: project).editable("project.env", "Biến môi trường")
            UILensPanel(project: project).editable("project.uiLens", "Chụp màn · ui-lens")
        }
    }

    private func verifyCard(_ project: Project) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Lệnh kiểm của dự án")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(LiquidPalette.textPrimary(scheme))
                Spacer()
                Text("chạy trong worktree của từng ticket")
                    .font(.system(size: 11))
                    .foregroundColor(LiquidPalette.textMuted(scheme))
            }
            if project.verifyCommands.isEmpty {
                Text("Chưa cấu hình lệnh kiểm: ticket sẽ không có bước tự kiểm.")
                    .font(.system(size: 12))
                    .foregroundColor(LiquidPalette.accentAmber)
            } else {
                HStack(spacing: 8) {
                    ForEach(project.verifyCommands.keys.sorted(), id: \.self) { name in
                        LiquidPill(text: name, dotColor: LiquidPalette.accentBlue)
                            .help(project.verifyCommands[name] ?? "")
                    }
                    Spacer()
                }
            }
            if let last = store.latestProjectResult() {
                Divider().overlay(Color.white.opacity(0.08))
                HStack(alignment: .top, spacing: 8) {
                    let ok = last.card.verdict == "offer"
                    Image(systemName: ok ? "checkmark.circle.fill" : "xmark.circle.fill")
                        .foregroundColor(ok ? LiquidPalette.accentEmerald : LiquidPalette.accentCoral)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Lần kiểm gần nhất · #\(last.item.id) \(last.item.title)")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(LiquidPalette.textPrimary(scheme))
                            .lineLimit(1)
                        Text(last.card.verifySummary)
                            .font(.system(size: 11.5, design: .monospaced))
                            .foregroundColor(LiquidPalette.textSecondary(scheme))
                            .textSelection(.enabled)
                    }
                    Spacer()
                    Button("Xem ticket") { store.openItem(last.item.id) }
                        .buttonStyle(LiquidGlassButtonStyle())
                }
            } else {
                Text("Chưa ticket nào chạy lệnh kiểm.")
                    .font(.system(size: 12))
                    .foregroundColor(LiquidPalette.textMuted(scheme))
            }
            DisclosureGroup("Thêm, thử hoặc bỏ lệnh kiểm", isExpanded: $showCommands) {
                VerifyCommandsPanel(project: project).padding(.top, 6)
            }
            .font(.system(size: 12, weight: .semibold))
            .foregroundColor(LiquidPalette.textSecondary(scheme))
        }
        .padding(14)
        .liquidGlassCard(cornerRadius: 14)
    }

    // Lộ trình

    @ViewBuilder
    private var roadmapSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionCaption(text: "Lộ trình")
            if let plan = store.roadmap {
                roadmapCard(plan)
            } else {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "map").foregroundColor(LiquidPalette.textMuted(scheme))
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Chưa có lộ trình")
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundColor(LiquidPalette.textPrimary(scheme))
                        Text(verbatim: "Dự án chưa có file plan. Thêm ROADMAP.md, PLAN.md, docs/ROADMAP.md hoặc docs/PLAN.md vào repo: mỗi giai đoạn là một tiêu đề “## Tên giai đoạn”, mỗi việc là “- [ ] việc cần làm” (xong thì “- [x]”). Lab sẽ hiện lộ trình và tiến độ ở đây.")
                            .font(.system(size: 12.5))
                            .foregroundColor(LiquidPalette.textSecondary(scheme))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                }
                .padding(14)
                .liquidGlassCard(cornerRadius: 14)
            }
        }
    }

    private func roadmapCard(_ plan: ProjectRoadmap) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(plan.title.isEmpty ? "Lộ trình" : plan.title)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(LiquidPalette.textPrimary(scheme))
                    Text(plan.file + (plan.modifiedAt.map { " · sửa \(ProjectDates.shortDay.string(from: $0))" } ?? ""))
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundColor(LiquidPalette.textMuted(scheme))
                }
                Spacer()
                if plan.checkCount > 0 {
                    Text("\(plan.doneCount)/\(plan.checkCount) việc · \(Int((plan.progress * 100).rounded()))%")
                        .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                        .foregroundColor(LiquidPalette.textPrimary(scheme))
                }
            }
            if plan.checkCount > 0 { progressBar(plan.progress) }

            ForEach(plan.sections) { section in
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(section.title.isEmpty ? "Chung" : section.title)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(LiquidPalette.textPrimary(scheme))
                        Spacer()
                        if section.checkCount > 0 {
                            Text("\(section.doneCount)/\(section.checkCount)")
                                .font(.system(size: 11.5, design: .monospaced))
                                .foregroundColor(LiquidPalette.textSecondary(scheme))
                        }
                    }
                    ForEach(section.items) { item in
                        HStack(alignment: .firstTextBaseline, spacing: 7) {
                            Image(systemName: item.done == true ? "checkmark.circle.fill" : (item.done == false ? "circle" : "smallcircle.filled.circle"))
                                .font(.system(size: item.done == nil ? 7 : 11.5))
                                .foregroundColor(item.done == true ? LiquidPalette.accentEmerald : LiquidPalette.textMuted(scheme))
                            Text(item.text)
                                .font(.system(size: 12.5))
                                .foregroundColor(item.done == true ? LiquidPalette.textSecondary(scheme) : LiquidPalette.textPrimary(scheme))
                                .strikethrough(item.done == true, color: LiquidPalette.textMuted(scheme))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(.leading, CGFloat(item.depth) * 18)
                    }
                }
                .padding(.top, 2)
            }
        }
        .padding(14)
        .liquidGlassCard(cornerRadius: 14)
    }

    private func progressBar(_ value: Double) -> some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(scheme == .dark ? 0.08 : 0.5))
                Capsule().fill(LiquidPalette.accentEmerald)
                    .frame(width: max(value > 0 ? 6 : 0, geo.size.width * value))
            }
        }
        .frame(height: 6)
        .accessibilityLabel("Tiến độ \(Int((value * 100).rounded())) phần trăm")
    }

    // Git

    @ViewBuilder
    private var gitSection: some View {
        if let git = store.gitStatus {
            VStack(alignment: .leading, spacing: 10) {
                SectionCaption(text: "Git & Worktrees")
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 10) {
                        LiquidPill(text: "nhánh \(git.branch)", dotColor: LiquidPalette.accentBlue)
                        LiquidPill(text: "HEAD \(git.headCommit)")
                        if git.aheadCount > 0 {
                            LiquidPill(text: "↑ \(git.aheadCount) chưa push", dotColor: LiquidPalette.accentAmber, tint: LiquidPalette.accentAmber)
                        }
                        if !git.dirtyFiles.isEmpty {
                            LiquidPill(text: "\(git.dirtyFiles.count) file chưa commit", dotColor: LiquidPalette.accentCoral, tint: LiquidPalette.accentCoral)
                        }
                        Spacer()
                    }
                    if !git.recentCommits.isEmpty {
                        VStack(alignment: .leading, spacing: 5) {
                            ForEach(git.recentCommits.prefix(5), id: \.hash) { c in
                                HStack(spacing: 8) {
                                    Text(c.hash)
                                        .font(.system(size: 11.5, design: .monospaced))
                                        .foregroundColor(LiquidPalette.accentBlue)
                                    Text(c.subject)
                                        .font(.system(size: 12.5))
                                        .foregroundColor(LiquidPalette.textPrimary(scheme))
                                        .lineLimit(1)
                                    Spacer()
                                    Text(c.relativeDate)
                                        .font(.system(size: 11))
                                        .foregroundColor(LiquidPalette.textMuted(scheme))
                                }
                            }
                        }
                    }
                    if let project = store.selectedProject {
                        Divider().overlay(Color.white.opacity(0.08))
                        GitCommitPanel(project: project)
                            .id(project.id)
                    }
                    Divider().overlay(Color.white.opacity(0.08))
                    WorktreesPanel()
                }
                .padding(14)
                .liquidGlassCard(cornerRadius: 14)
            }
        }
    }
}

// MARK: - Hành trình

struct ProjectJourneyView: View {
    @Environment(\.colorScheme) private var scheme
    @EnvironmentObject var store: LabStore
    @State private var subTab = 0

    /// One row of the timeline: a commit of the repo or a ticket the lab closed.
    private struct Event: Identifiable {
        enum Kind { case commit(GitHistoryEntry), ticket(ImprovementItem) }
        let id: String
        let date: Date
        let kind: Kind
    }

    var body: some View {
        ScrollView(showsIndicators: false) {
            if let project = store.selectedProject {
                VStack(alignment: .leading, spacing: 16) {
                    ProjectHeader(project: project, subtitle: "Dự án đã đi qua những gì: commit, ticket Lab đã xong, chi phí AI.")
                    HStack(spacing: 8) {
                        pill(0, "Dòng thời gian (\(events.count))", LiquidPalette.accentEmerald)
                        pill(1, "Chi phí & lượt AI (\(store.projectJobs.count))", LiquidPalette.accentBlue)
                        Spacer()
                    }
                    .padding(8)
                    .liquidGlassCard(cornerRadius: 13)
                    .editable("journey.tabs", "Thanh tab hành trình")

                    if subTab == 0 {
                        // Ask the AI to draw the journey (summary, work per day, highlights, proposed plans).
                        JourneyAIBox(ai: JourneyAIModel.of(project.id))
                        timeline.editable("journey.timeline", "Dòng thời gian")
                    } else { costSection.editable("journey.cost", "Chi phí & lượt AI") }
                }
                .padding(.horizontal, 24)
                .padding(.bottom, 24)
            }
        }
    }

    private func pill(_ idx: Int, _ title: String, _ dot: Color) -> some View {
        Button { subTab = idx } label: {
            LiquidPill(text: title, dotColor: dot, tint: subTab == idx ? LiquidPalette.accentBlue : nil, filled: subTab == idx)
        }
        .buttonStyle(.plain)
        .pointerCursor()
    }

    // Dòng thời gian

    private var events: [Event] {
        let commits = store.repoHistory.map { Event(id: "c-\($0.hash)", date: $0.date, kind: .commit($0)) }
        let tickets = store.selectedProjectItems
            .filter { $0.state == .merged || $0.state == .discarded }
            .compactMap { item -> Event? in
                guard let d = ProjectDates.parse(item.closedAt) ?? ProjectDates.parse(item.updatedAt) else { return nil }
                return Event(id: "t-\(item.id)", date: d, kind: .ticket(item))
            }
        return (commits + tickets).sorted { $0.date > $1.date }
    }

    @ViewBuilder
    private var timeline: some View {
        let all = events
        if all.isEmpty {
            Text("Chưa có commit hay ticket nào.")
                .font(.system(size: 12.5))
                .foregroundColor(LiquidPalette.textMuted(scheme))
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .liquidGlassCard(cornerRadius: 14)
        } else {
            let days = Dictionary(grouping: all) { Calendar.current.startOfDay(for: $0.date) }
            VStack(alignment: .leading, spacing: 14) {
                ForEach(days.keys.sorted(by: >), id: \.self) { day in
                    VStack(alignment: .leading, spacing: 8) {
                        Text(ProjectDates.day.string(from: day).capitalized)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(LiquidPalette.textSecondary(scheme))
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(days[day] ?? []) { e in eventRow(e) }
                        }
                        .padding(12)
                        .liquidGlassCard(cornerRadius: 12)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func eventRow(_ e: Event) -> some View {
        switch e.kind {
        case .commit(let c):
            HStack(alignment: .firstTextBaseline, spacing: 9) {
                Image(systemName: "arrow.triangle.branch")
                    .font(.system(size: 11))
                    .foregroundColor(LiquidPalette.accentEmerald)
                    .frame(width: 16)
                Text(ProjectDates.time.string(from: c.date))
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(LiquidPalette.textMuted(scheme))
                Text(c.subject)
                    .font(.system(size: 12.5))
                    .foregroundColor(LiquidPalette.textPrimary(scheme))
                    .lineLimit(2)
                Spacer()
                (Text("+\(c.insertions)").foregroundColor(LiquidPalette.accentEmerald)
                    + Text(" −\(c.deletions)").foregroundColor(LiquidPalette.accentBlue))
                    .font(.system(size: 11, design: .monospaced))
                    .help("\(c.filesChanged) file · \(c.author)")
                Text(c.hash)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(LiquidPalette.accentBlue)
                    .textSelection(.enabled)
            }
        case .ticket(let item):
            let merged = item.state == .merged
            Button { store.openItem(item.id) } label: {
                HStack(alignment: .firstTextBaseline, spacing: 9) {
                    Image(systemName: "flask.fill")
                        .font(.system(size: 11))
                        .foregroundColor(merged ? LiquidPalette.accentEmerald : LiquidPalette.textMuted(scheme))
                        .frame(width: 16)
                    Text(ProjectDates.time.string(from: e.date))
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundColor(LiquidPalette.textMuted(scheme))
                    Text("Lab #\(item.id) · \(item.title)")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundColor(LiquidPalette.textPrimary(scheme))
                        .lineLimit(2)
                    Spacer()
                    LiquidPill(text: merged ? "đã merge" : "đã bỏ",
                               dotColor: merged ? LiquidPalette.accentEmerald : LiquidPalette.textMuted(scheme))
                    Text(store.ticketCost(itemId: item.id).usdText)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundColor(LiquidPalette.textSecondary(scheme))
                }
            }
            .buttonStyle(.plain)
            .pointerCursor()
            .help("Mở ticket trong Lab cải tiến")
        }
    }

    // Chi phí & lượt AI

    private struct DayCost: Identifiable {
        var id: Date { day }
        let day: Date
        let cost: Double
        let runs: Int
    }

    /// Last 14 days, oldest first, days without a run included so gaps show.
    private var dailyCosts: [DayCost] {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        var byDay: [Date: (Double, Int)] = [:]
        for j in store.projectJobs {
            guard let d = ProjectDates.parse(j.startedAt) else { continue }
            let k = cal.startOfDay(for: d)
            let cur = byDay[k] ?? (0, 0)
            byDay[k] = (cur.0 + j.costUSD, cur.1 + 1)
        }
        return (0..<14).reversed().compactMap { back in
            guard let d = cal.date(byAdding: .day, value: -back, to: today) else { return nil }
            let v = byDay[d] ?? (0, 0)
            return DayCost(day: d, cost: v.0, runs: v.1)
        }
    }

    @ViewBuilder
    private var costSection: some View {
        let jobs = store.projectJobs
        let days = dailyCosts
        let total = jobs.reduce(0) { $0 + $1.costUSD }
        let tokens = jobs.reduce(0) { $0 + $1.tokensIn + $1.tokensOut }
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                StatTile(title: "Tổng chi phí AI", value: total.usdText, tint: LiquidPalette.accentAmber)
                StatTile(title: "14 ngày qua", value: days.reduce(0) { $0 + $1.cost }.usdText,
                         note: "\(days.reduce(0) { $0 + $1.runs }) lượt", tint: LiquidPalette.accentBlue)
                StatTile(title: "Token đã dùng", value: formatTokens(tokens), note: "\(jobs.count) lượt chạy", tint: LiquidPalette.accentBlue)
            }

            VStack(alignment: .leading, spacing: 10) {
                Text("Chi phí AI mỗi ngày (14 ngày)")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(LiquidPalette.textPrimary(scheme))
                dailyChart(days)
            }
            .padding(14)
            .liquidGlassCard(cornerRadius: 14)

            VStack(alignment: .leading, spacing: 8) {
                Text("Lượt chạy gần đây")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(LiquidPalette.textPrimary(scheme))
                if jobs.isEmpty {
                    Text("Chưa có lượt chạy AI nào cho dự án này.")
                        .font(.system(size: 12))
                        .foregroundColor(LiquidPalette.textMuted(scheme))
                } else {
                    ForEach(jobs.prefix(40)) { j in jobRow(j) }
                }
            }
            .padding(14)
            .liquidGlassCard(cornerRadius: 14)
        }
    }

    /// Single series (cost per day): one hue, no legend, value on hover, the peak day labelled.
    private func dailyChart(_ days: [DayCost]) -> some View {
        let peak = days.map(\.cost).max() ?? 0
        let chartHeight: CGFloat = 120
        return VStack(alignment: .leading, spacing: 6) {
            if peak == 0 {
                Text("Chưa có chi phí trong 14 ngày qua.")
                    .font(.system(size: 12))
                    .foregroundColor(LiquidPalette.textMuted(scheme))
            }
            HStack(alignment: .bottom, spacing: 6) {
                ForEach(days) { d in
                    VStack(spacing: 4) {
                        Text(d.cost > 0 && d.cost == peak ? d.cost.usdText : " ")
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundColor(LiquidPalette.textSecondary(scheme))
                            .lineLimit(1)
                            .fixedSize()
                        ZStack(alignment: .bottom) {
                            Rectangle().fill(Color.clear).frame(height: chartHeight)
                            // Rounded top, square foot on the baseline (macOS 13 has no UnevenRoundedRectangle).
                            let h = peak > 0 && d.cost > 0 ? max(2, chartHeight * d.cost / peak) : 0
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .fill(LiquidPalette.accentBlue)
                                .frame(height: h + (h > 0 ? 4 : 0))
                                .offset(y: h > 0 ? 4 : 0)
                                .frame(height: h, alignment: .top)
                                .clipped()
                        }
                        .frame(maxWidth: 22)
                        .contentShape(Rectangle())
                        .help("\(ProjectDates.shortDay.string(from: d.day)): \(d.cost.usdText) · \(d.runs) lượt")
                        Text(ProjectDates.shortDay.string(from: d.day))
                            .font(.system(size: 9.5))
                            .foregroundColor(LiquidPalette.textMuted(scheme))
                    }
                    .frame(maxWidth: .infinity)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(ProjectDates.shortDay.string(from: d.day)): \(d.cost.usdText), \(d.runs) lượt")
                }
            }
            .overlay(alignment: .bottom) {
                Rectangle().fill(LiquidPalette.textMuted(scheme).opacity(0.3)).frame(height: 1).padding(.bottom, 18)
            }
        }
    }

    private func jobRow(_ j: JobRecord) -> some View {
        let failed = j.state == "failed" || (j.exitCode ?? 0) != 0
        let ok = !failed && j.state == "succeeded"
        return HStack(spacing: 8) {
            Circle()
                .fill(failed ? LiquidPalette.accentCoral : (ok ? LiquidPalette.accentEmerald : LiquidPalette.accentBlue))
                .frame(width: 6, height: 6)
            Text(ProjectDates.parse(j.startedAt).map { "\(ProjectDates.shortDay.string(from: $0)) \(ProjectDates.time.string(from: $0))" } ?? j.startedAt)
                .font(.system(size: 11, design: .monospaced))
                .foregroundColor(LiquidPalette.textMuted(scheme))
            Text(j.kind)
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(LiquidPalette.textPrimary(scheme))
            if j.itemId > 0 {
                Button("#\(j.itemId)") { store.openItem(j.itemId) }
                    .buttonStyle(.plain)
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundColor(LiquidPalette.accentBlue)
                    .pointerCursor()
            }
            Text("\(j.provider) · \(j.model)")
                .font(.system(size: 11.5))
                .foregroundColor(LiquidPalette.textSecondary(scheme))
                .lineLimit(1)
            Spacer()
            Text(j.state + (failed && j.state != "failed" ? " (exit \(j.exitCode ?? -1))" : ""))
                .font(.system(size: 11))
                .foregroundColor(failed ? LiquidPalette.accentCoral : LiquidPalette.textMuted(scheme))
            Text("\(j.durationMs / 1000)s")
                .font(.system(size: 11, design: .monospaced))
                .foregroundColor(LiquidPalette.textMuted(scheme))
            Text(j.costUSD.usdText)
                .font(.system(size: 11, design: .monospaced))
                .foregroundColor(LiquidPalette.textSecondary(scheme))
                .frame(width: 64, alignment: .trailing)
        }
    }
}

// MARK: - Nhờ AI vẽ hành trình (t14)

/// Above the timeline: the owner types what to see («tuần này app có gì mới?»), picks a model and gets a drawing
/// (`JourneyVisualCard`) right below. One `JourneyAIModel` per project keeps the drawing across screens.
private struct JourneyAIBox: View {
    @Environment(\.colorScheme) private var scheme
    @EnvironmentObject var store: LabStore
    @ObservedObject var ai: JourneyAIModel

    @State private var provider: WorkerProvider = .claude
    @State private var model = ""
    @State private var effort: WorkerEffort = .medium

    private let quickAsks = ["Tuần này app có gì mới?", "Tháng này tốn bao nhiêu AI?"]

    private var canDraw: Bool { !ai.running && !ai.prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: "sparkles").foregroundColor(LiquidPalette.accentBlue)
                    Text("Nhờ AI vẽ hành trình")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(LiquidPalette.textPrimary(scheme))
                    Text("AI đọc commit và ticket đã đóng, vẽ tóm tắt và đề xuất kế hoạch.")
                        .font(.system(size: 11.5))
                        .foregroundColor(LiquidPalette.textMuted(scheme))
                        .lineLimit(1)
                    Spacer()
                }
                HStack(spacing: 8) {
                    TextField("Ví dụ: tuần này app có gì mới?", text: $ai.prompt)
                        .textFieldStyle(.roundedBorder)
                        .disabled(ai.running)
                        .onSubmit { draw() }
                    Button {
                        draw()
                    } label: {
                        HStack(spacing: 5) {
                            if ai.running {
                                ProgressView().controlSize(.small).scaleEffect(0.7).frame(width: 14, height: 14)
                                Text("Đang vẽ…")
                            } else {
                                Image(systemName: "wand.and.stars")
                                Text("Vẽ")
                            }
                        }
                    }
                    .buttonStyle(LiquidGlassButtonStyle(prominent: true))
                    .disabled(!canDraw)
                    .help("Gửi yêu cầu cho model đã chọn: chỉ đọc repo, không sửa gì.")
                }
                HStack(alignment: .top, spacing: 6) {
                    ForEach(quickAsks, id: \.self) { q in
                        Button {
                            ai.prompt = q
                            draw()
                        } label: {
                            LiquidPill(text: q, dotColor: LiquidPalette.accentEmerald)
                        }
                        .buttonStyle(.plain)
                        .pointerCursor()
                        .disabled(ai.running)
                    }
                    Spacer()
                    ModelPickerRow(provider: $provider, model: $model, effort: $effort, providerWidth: 86, modelWidth: 170, effortWidth: 84,
                                   remember: "journey.ai")
                }
                if ai.running {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            TypingDots(color: LiquidPalette.accentBlue)
                            Text("\(ai.modelLabel) đang đọc hành trình ·")
                            ElapsedText(since: ai.startedAt)
                        }
                        .font(.system(size: 11.5))
                        .foregroundColor(LiquidPalette.textSecondary(scheme))
                        ForEach(Array(ai.logTail.enumerated()), id: \.offset) { _, line in
                            Text(line)
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundColor(LiquidPalette.textMuted(scheme))
                                .lineLimit(1)
                                .truncationMode(.tail)
                        }
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(LiquidPalette.accentBlue.opacity(0.08)))
                }
            }
            .padding(14)
            .liquidGlassCard(cornerRadius: 14)
            .editable("journey.ai", "Nhờ AI vẽ hành trình")

            if ai.visual != nil {
                JourneyVisualCard(ai: ai)
                    .editable("journey.ai", "Nhờ AI vẽ hành trình")
                    .transition(.opacity.combined(with: .offset(y: 8)))
            }
        }
        .animation(.easeOut(duration: 0.22), value: ai.visual)
        .onAppear {
            provider = store.defaultAIProvider
            model = store.defaultAIModel
            effort = store.defaultAIEffort
        }
    }

    private func draw() {
        guard canDraw else { return }
        ai.run(ai.prompt, store: store, provider: provider, model: model, effort: effort)
    }
}
