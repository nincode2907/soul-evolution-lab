import AppKit
import SoulLabKit
import SwiftUI

// «Hiểu dự án» inside Tổng quan of a project without the evolution plugin. Everything is drawn first (diagram, bars,
// rings, chips); text only appears when the owner clicks a piece.

// MARK: - Store actions

extension LabStore {
    var healthChecks: [HealthCheck] {
        guard let project = selectedProject, let scan = repoScan else { return [] }
        return ProjectHealth.checks(project: project, git: gitStatus, scan: scan, roadmap: roadmap, history: repoHistory,
                                    profileCommit: projectProfile?.commit)
    }

    /// 1. Profile: a read-only model reads the repo and returns the data the diagrams are drawn from.
    func generateProfile(provider: WorkerProvider, model: String, effort: WorkerEffort?) {
        guard let project = selectedProject, !profileRunning else { return }
        if askApproval(project: project, models: [(provider, model)], retry: { [weak self] in
            self?.generateProfile(provider: provider, model: model, effort: effort)
        }) { return }
        let scan = repoScan ?? .empty
        let commit = gitStatus?.headCommit ?? ""
        profileRunning = true
        beginRun(["diagnose": (provider, model, effort?.rawValue)])
        let pathsCopy = paths, dbRef = db
        Task.detached(priority: .userInitiated) {
            let result = Result {
                try WorkerAdapter.run(paths: pathsCopy, db: dbRef, project: project, itemId: 0, role: .diagnose, provider: provider, model: model,
                                      effort: effort?.rawValue, brief: ProjectProfile.prompt(project: project, scan: scan), cwd: project.repoPath) { log in
                    Task { @MainActor in self.startLiveLogPolling(path: log) }
                }
            }
            await MainActor.run {
                self.profileRunning = false
                switch result {
                case .success(let res):
                    if res.ok, let profile = ProjectProfile.parse(res.text) {
                        let record = ProjectProfileRecord(profile: profile, commit: commit, provider: provider.rawValue, model: model,
                                                          createdAt: ISO8601DateFormatter().string(from: Date()), costUSD: res.costUSD)
                        try? record.save(db: dbRef, projectId: project.id)
                        self.bannerSuccess = "Đã có hồ sơ dự án \(project.name) (\(res.costUSD.usdText))."
                    } else {
                        self.bannerError = "Model trả lời nhưng không có hồ sơ đọc được. Thử lại hoặc đổi model."
                    }
                case .failure(let error):
                    self.reportRunError(error)
                }
                self.refreshAll()
            }
        }
    }

    /// 3. A question about the project, answered from the repo (read-only).
    func askProject(_ question: String, provider: WorkerProvider, model: String, effort: WorkerEffort?) {
        let q = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let project = selectedProject, !qaRunning, !q.isEmpty else { return }
        if askApproval(project: project, models: [(provider, model)], retry: { [weak self] in
            self?.askProject(q, provider: provider, model: model, effort: effort)
        }) { return }
        qaRunning = true
        beginRun(["diagnose": (provider, model, effort?.rawValue)])
        let pathsCopy = paths, dbRef = db, profile = projectProfile?.profile
        let basePrompt = ProjectQA.prompt(project: project, question: q, profile: profile)
        let history = TweakFlags.on("t41") ? qaHistoryBrief() : ""
        let brief = history.isEmpty ? basePrompt : """
            \(history)

            Câu hỏi bên dưới có thể nối tiếp trao đổi trên: hiểu nó theo ngữ cảnh đó, chỉ hỏi lại khi thật sự mơ hồ.

            \(basePrompt)
            """
        Task.detached(priority: .userInitiated) {
            let result = Result {
                try WorkerAdapter.run(paths: pathsCopy, db: dbRef, project: project, itemId: 0, role: .diagnose, provider: provider, model: model,
                                      effort: effort?.rawValue, brief: brief, cwd: project.repoPath) { log in
                    Task { @MainActor in self.startLiveLogPolling(path: log) }
                }
            }
            await MainActor.run {
                self.qaRunning = false
                switch result {
                case .success(let res) where res.ok && !res.text.isEmpty:
                    let qa = ProjectQA(question: q, answer: res.text, provider: provider.rawValue, model: model,
                                       createdAt: ISO8601DateFormatter().string(from: Date()), costUSD: res.costUSD)
                    try? qa.save(db: dbRef, projectId: project.id)
                case .success:
                    self.bannerError = "Model không trả lời được câu hỏi này."
                case .failure(let error):
                    self.reportRunError(error)
                }
                self.refreshAll()
            }
        }
    }

    /// Up to 3 latest Q&A of the selected project (answers cut to ~600 chars), so a follow-up question keeps its context.
    func qaHistoryBrief() -> String {
        let recent = projectQA.suffix(3)
        guard !recent.isEmpty else { return "" }
        let turns = recent.enumerated().map { i, qa -> String in
            let answer = qa.answer.count > 600 ? String(qa.answer.prefix(600)) + "…" : qa.answer
            return "\(i + 1). Hỏi: \(qa.question)\n   Đáp: \(answer)"
        }
        return "Trao đổi trước:\n" + turns.joined(separator: "\n\n")
    }

    /// 5. Runs a candidate verify command in a throwaway worktree, the way a ticket would.
    func tryVerifyCommand(_ command: String) {
        guard let project = selectedProject else { return }
        if case .some(.none) = verifyTrials[command] { return }   // already running
        verifyTrials[command] = .some(nil)
        let pathsCopy = paths
        Task.detached(priority: .userInitiated) {
            let result = VerifyTrial.run(project: project, command: command, paths: pathsCopy)
            await MainActor.run {
                guard self.selectedProjectId == project.id else { return }
                self.verifyTrials[command] = .some(result)
            }
        }
    }

    func setVerifyCommand(name: String, command: String?) {
        guard var project = selectedProject else { return }
        project.verifyCommands[name] = command
        do {
            try db.upsertProject(project)
            refreshAll()
        } catch {
            bannerError = error.localizedDescription
        }
    }
}

// MARK: - Small pieces

/// Chips that wrap onto the next line.
struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        place(subviews, width: proposal.width ?? .infinity).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let placed = place(subviews, width: bounds.width)
        for (i, origin) in placed.origins.enumerated() {
            subviews[i].place(at: CGPoint(x: bounds.minX + origin.x, y: bounds.minY + origin.y), proposal: .unspecified)
        }
    }

    private func place(_ subviews: Subviews, width: CGFloat) -> (origins: [CGPoint], size: CGSize) {
        var origins: [CGPoint] = []
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, maxX: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > 0, x + s.width > width { x = 0; y += rowHeight + spacing; rowHeight = 0 }
            origins.append(CGPoint(x: x, y: y))
            x += s.width + spacing
            rowHeight = max(rowHeight, s.height)
            maxX = max(maxX, x - spacing)
        }
        return (origins, CGSize(width: maxX, height: y + rowHeight))
    }
}

private struct Caption: View {
    let text: String
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        Text(text.uppercased())
            .font(.system(size: 11, weight: .semibold))
            .tracking(0.8)
            .foregroundColor(LiquidPalette.textMuted(scheme))
    }
}

/// Categorical series colours (validated palette, fixed order, light / dark steps). Never reused for status.
enum SeriesPalette {
    static let light: [UInt32] = [0x257de0, 0xf47230, 0x00b894, 0xf2a600, 0xee7fac, 0x008a17, 0x6a4ce2, 0xec4647]
    static let dark: [UInt32] = [0x338ced, 0xe76624, 0x00a888, 0xd28e05, 0xe24d8b, 0x0aac23, 0x9887ef, 0xeb6263]

    static func color(_ slot: Int, _ scheme: ColorScheme) -> Color {
        let hex = (scheme == .dark ? dark : light)[slot % 8]
        return Color(red: Double((hex >> 16) & 0xff) / 255, green: Double((hex >> 8) & 0xff) / 255, blue: Double(hex & 0xff) / 255)
    }
}

private func statusColor(_ s: HealthCheck.Status) -> Color {
    switch s {
    case .good: return LiquidPalette.accentEmerald
    case .warning: return LiquidPalette.accentAmber
    case .bad: return LiquidPalette.accentCoral
    }
}

private func statusIcon(_ s: HealthCheck.Status) -> String {
    switch s {
    case .good: return "checkmark.circle.fill"
    case .warning: return "exclamationmark.triangle.fill"
    case .bad: return "xmark.octagon.fill"
    }
}

// MARK: - The section

struct ProjectUnderstandingSection: View {
    @Environment(\.colorScheme) private var scheme
    @EnvironmentObject var store: LabStore
    let project: Project

    @State private var provider: WorkerProvider = .claude
    @State private var model = ""
    @State private var effort: WorkerEffort = .medium
    @State private var pickedNode: String?
    @State private var pickedStep: String?
    @State private var pickedCheck: String?
    @State private var openGroups: Set<String> = []
    @State private var showAllGroups = false
    @State private var readingDoc: RepoScan.Doc?
    @State private var question = ""
    @State private var openAnswers: Set<String> = []
    @State private var pendingQuestion: String?

    private var profile: ProjectProfile? { store.projectProfile?.profile }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            onboarding
            identityAndHealth
            if let profile, !profile.layers.isEmpty { architecture(profile) }
            if let profile, !profile.flows.isEmpty { flows(profile) }
            if let scan = store.repoScan, scan.fileCount > 0 { codeMap(scan) }
            if let scan = store.repoScan, !scan.docs.isEmpty { docsMap(scan) }
            askSection
        }
        .onAppear {
            provider = store.defaultAIProvider
            model = store.defaultAIModel
            effort = store.defaultAIEffort
        }
        .sheet(item: $readingDoc) { doc in
            DocReaderSheet(project: project, doc: doc).preferredColorScheme(store.preferredScheme)
        }
    }

    private var modelPicker: some View {
        ModelPickerRow(provider: $provider, model: $model, effort: $effort, providerWidth: 86, modelWidth: 170, effortWidth: 84, remember: "project.insight")
    }

    // 5. Onboarding ---------------------------------------------------------------------------------------------

    private struct Step: Identifiable {
        let id: Int
        let title: String
        let done: Bool
        let note: String
    }

    private var steps: [Step] {
        let scan = store.repoScan
        return [
            Step(id: 1, title: "Đăng ký", done: true, note: project.defaultBranch),
            Step(id: 2, title: "Quét repo", done: (scan?.fileCount ?? 0) > 0, note: scan.map { "\($0.fileCount) file" } ?? "đang quét…"),
            Step(id: 3, title: "Hồ sơ AI", done: profile != nil, note: profile == nil ? "chưa có" : "đã có"),
            Step(id: 4, title: "Lệnh kiểm", done: !project.verifyCommands.isEmpty, note: project.verifyCommands.isEmpty ? "chưa có" : "\(project.verifyCommands.count) lệnh"),
            Step(id: 5, title: "Ticket đầu tiên", done: !store.selectedProjectItems.isEmpty, note: store.selectedProjectItems.isEmpty ? "chưa có" : "\(store.selectedProjectItems.count) ticket"),
        ]
    }

    @ViewBuilder
    private var onboarding: some View {
        let all = steps
        if all.contains(where: { !$0.done }) {
            let next = all.first { !$0.done }?.id ?? 0
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Caption(text: "Khởi động dự án · \(all.filter(\.done).count)/5")
                    Spacer()
                }
                HStack(spacing: 0) {
                    ForEach(all) { step in
                        HStack(spacing: 8) {
                            ZStack {
                                Circle().fill(step.done ? LiquidPalette.accentEmerald : (step.id == next ? LiquidPalette.accentBlue : Color.gray.opacity(0.25)))
                                    .frame(width: 24, height: 24)
                                if step.done {
                                    Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundColor(.white)
                                } else {
                                    Text("\(step.id)").font(.system(size: 11.5, weight: .bold)).foregroundColor(step.id == next ? .white : LiquidPalette.textMuted(scheme))
                                }
                            }
                            VStack(alignment: .leading, spacing: 1) {
                                Text(step.title).font(.system(size: 12.5, weight: .semibold)).foregroundColor(LiquidPalette.textPrimary(scheme))
                                Text(step.note).font(.system(size: 10.5)).foregroundColor(LiquidPalette.textMuted(scheme)).lineLimit(1)
                            }
                        }
                        if step.id < 5 {
                            Rectangle().fill(step.done ? LiquidPalette.accentEmerald.opacity(0.6) : Color.gray.opacity(0.25))
                                .frame(height: 2).frame(maxWidth: .infinity).padding(.horizontal, 8)
                        }
                    }
                }

                // What the next open step needs, nothing else.
                if next == 3 {
                    HStack(spacing: 10) {
                        modelPicker
                        profileButton(title: "AI soạn hồ sơ")
                        Text("AI đọc repo (chỉ đọc) rồi vẽ sơ đồ kiến trúc, luồng chính, đề xuất lệnh kiểm và ticket.")
                            .font(.system(size: 11.5)).foregroundColor(LiquidPalette.textMuted(scheme))
                    }
                } else if next == 4 {
                    VerifyCommandsPanel(project: project)
                } else if next == 5 {
                    ticketIdeas
                }
            }
            .padding(14)
            .liquidGlassCard(cornerRadius: 14, highlighted: true)
        }
    }

    private func profileButton(title: String) -> some View {
        Button {
            store.generateProfile(provider: provider, model: model, effort: effort)
        } label: {
            if store.profileRunning {
                HStack(spacing: 6) { ProgressView().controlSize(.small); Text("Đang đọc repo…") }
            } else {
                Label(title, systemImage: "sparkles")
            }
        }
        .fixedSize()
        .buttonStyle(LiquidGlassButtonStyle(prominent: true))
        .disabled(store.profileRunning || model.isEmpty || store.isRunningSomething)
    }

    @ViewBuilder
    private var ticketIdeas: some View {
        let ideas = profile?.firstTickets ?? []
        if ideas.isEmpty {
            Text("Mở tab “Lab cải tiến” và bấm “Tạo mục” để giao việc đầu tiên.")
                .font(.system(size: 12)).foregroundColor(LiquidPalette.textSecondary(scheme))
        } else {
            VStack(alignment: .leading, spacing: 6) {
                Text("AI gợi ý việc đầu tiên: bấm để tạo ticket nháp.")
                    .font(.system(size: 11.5)).foregroundColor(LiquidPalette.textMuted(scheme))
                ForEach(ideas) { idea in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        LiquidPill(text: (ItemKind(rawValue: idea.kind) ?? .capability).label)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(idea.title).font(.system(size: 12.5, weight: .semibold)).foregroundColor(LiquidPalette.textPrimary(scheme))
                            Text(idea.summary).font(.system(size: 11.5)).foregroundColor(LiquidPalette.textSecondary(scheme)).lineLimit(2)
                        }
                        Spacer()
                        Button("Tạo ticket") {
                            if let item = store.createItem(title: idea.title, summary: idea.summary, kind: ItemKind(rawValue: idea.kind) ?? .capability) {
                                store.openItem(item.id)
                            }
                        }
                        .buttonStyle(LiquidGlassButtonStyle())
                    }
                }
            }
        }
    }

    // 1 + 4. Identity and health ---------------------------------------------------------------------------------

    private var identityAndHealth: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Caption(text: "Dự án này là gì")
                    Spacer()
                    if let rec = store.projectProfile {
                        Text("\(rec.model) · \(StateTimelineView.timeText(rec.createdAt))")
                            .font(.system(size: 10.5)).foregroundColor(LiquidPalette.textMuted(scheme))
                    }
                }
                if let profile {
                    Text(profile.tagline.isEmpty ? project.name : profile.tagline)
                        .font(.system(size: 19, weight: .bold))
                        .foregroundColor(LiquidPalette.textPrimary(scheme))
                        .fixedSize(horizontal: false, vertical: true)
                    FlowLayout(spacing: 6) {
                        if !profile.stage.isEmpty { LiquidPill(text: profile.stage, dotColor: LiquidPalette.accentEmerald, tint: LiquidPalette.accentEmerald, filled: true) }
                        if !profile.users.isEmpty { LiquidPill(text: profile.users, dotColor: LiquidPalette.accentBlue) }
                        ForEach(profile.stack.prefix(8), id: \.self) { LiquidPill(text: $0) }
                    }
                    Text(profile.summary)
                        .font(.system(size: 12.5))
                        .foregroundColor(LiquidPalette.textSecondary(scheme))
                        .fixedSize(horizontal: false, vertical: true)
                    if !profile.risks.isEmpty {
                        DisclosureGroup {
                            VStack(alignment: .leading, spacing: 4) {
                                ForEach(profile.risks, id: \.self) { risk in
                                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                                        Image(systemName: "exclamationmark.triangle").font(.system(size: 10)).foregroundColor(LiquidPalette.accentAmber)
                                        Text(risk).font(.system(size: 12)).foregroundColor(LiquidPalette.textSecondary(scheme)).fixedSize(horizontal: false, vertical: true)
                                    }
                                }
                            }
                            .padding(.top, 4)
                        } label: {
                            Text("\(profile.risks.count) điểm yếu AI thấy").font(.system(size: 12, weight: .semibold)).foregroundColor(LiquidPalette.textSecondary(scheme))
                        }
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        modelPicker
                        profileButton(title: "Cập nhật hồ sơ")
                    }
                    .padding(.top, 2)
                } else {
                    // No profile yet: what the scan alone knows.
                    FlowLayout(spacing: 6) {
                        ForEach(store.repoScan?.stack ?? [], id: \.self) { LiquidPill(text: $0) }
                    }
                    Text("Chưa có hồ sơ. AI sẽ đọc repo và vẽ sơ đồ kiến trúc, các luồng chính ở ngay dưới.")
                        .font(.system(size: 12.5)).foregroundColor(LiquidPalette.textSecondary(scheme))
                    HStack(spacing: 8) {
                        modelPicker
                        profileButton(title: "AI soạn hồ sơ")
                    }
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .liquidGlassCard(cornerRadius: 14)

            healthCard
                .frame(width: 300)
        }
    }

    private var healthCard: some View {
        let checks = store.healthChecks
        let score = ProjectHealth.score(checks)
        let tone: HealthCheck.Status = score >= 80 ? .good : (score >= 55 ? .warning : .bad)
        return VStack(alignment: .leading, spacing: 10) {
            Caption(text: "Sức khỏe dự án")
            HStack(spacing: 14) {
                ZStack {
                    Circle().stroke(Color.gray.opacity(0.2), lineWidth: 7)
                    Circle().trim(from: 0, to: CGFloat(score) / 100)
                        .stroke(statusColor(tone), style: StrokeStyle(lineWidth: 7, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    Text("\(score)").font(.system(size: 20, weight: .bold, design: .rounded)).foregroundColor(LiquidPalette.textPrimary(scheme))
                }
                .frame(width: 62, height: 62)
                .accessibilityLabel("Điểm sức khỏe \(score) trên 100")
                VStack(alignment: .leading, spacing: 3) {
                    Text(tone == .good ? "Ổn" : (tone == .warning ? "Cần để ý" : "Cần xử lý"))
                        .font(.system(size: 14, weight: .semibold)).foregroundColor(LiquidPalette.textPrimary(scheme))
                    let bad = checks.filter { $0.status == .bad }.count, warn = checks.filter { $0.status == .warning }.count
                    Text("\(bad) lỗi · \(warn) cảnh báo · \(checks.count - bad - warn) tốt")
                        .font(.system(size: 11.5)).foregroundColor(LiquidPalette.textMuted(scheme))
                }
            }
            VStack(alignment: .leading, spacing: 2) {
                ForEach(checks) { check in
                    Button {
                        pickedCheck = pickedCheck == check.id ? nil : check.id
                    } label: {
                        HStack(spacing: 7) {
                            Image(systemName: statusIcon(check.status)).font(.system(size: 11)).foregroundColor(statusColor(check.status)).frame(width: 14)
                            Text(check.title).font(.system(size: 12)).foregroundColor(LiquidPalette.textPrimary(scheme))
                            Spacer()
                        }
                        .padding(.vertical, 3)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .pointerCursor()
                    .popover(isPresented: Binding(get: { pickedCheck == check.id }, set: { if !$0 { pickedCheck = nil } }), arrowEdge: .leading) {
                        VStack(alignment: .leading, spacing: 6) {
                            Label(check.title, systemImage: statusIcon(check.status)).font(.system(size: 13, weight: .semibold))
                            Text(check.detail).font(.system(size: 12.5))
                            if !check.advice.isEmpty { Text(check.advice).font(.system(size: 12)).foregroundColor(.secondary) }
                        }
                        .padding(14)
                        .frame(width: 300, alignment: .leading)
                    }
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .liquidGlassCard(cornerRadius: 14)
    }

    // 1. Architecture --------------------------------------------------------------------------------------------

    private func architecture(_ profile: ProjectProfile) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Caption(text: "Kiến trúc · dữ liệu đi từ trái sang phải")
                Spacer()
                Text("Bấm một khối để xem chi tiết").font(.system(size: 11)).foregroundColor(LiquidPalette.textMuted(scheme))
            }
            HStack(alignment: .top, spacing: 6) {
                ForEach(Array(profile.layers.prefix(5).enumerated()), id: \.offset) { index, layer in
                    VStack(spacing: 8) {
                        Text(layer.name)
                            .font(.system(size: 11.5, weight: .bold))
                            .foregroundColor(SeriesPalette.color(index, scheme))
                            .lineLimit(1)
                        ForEach(layer.nodes.prefix(5)) { node in
                            nodeBox(node, key: "\(layer.name)/\(node.name)", color: SeriesPalette.color(index, scheme))
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .top)
                    if index < min(profile.layers.count, 5) - 1 {
                        Image(systemName: "arrow.right")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(LiquidPalette.textMuted(scheme))
                            .padding(.top, 44)
                    }
                }
            }
            .padding(14)
            .liquidGlassCard(cornerRadius: 14)
        }
    }

    private func nodeBox(_ node: ProjectProfile.Node, key: String, color: Color) -> some View {
        Button {
            pickedNode = pickedNode == key ? nil : key
        } label: {
            VStack(spacing: 3) {
                Text(node.name)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundColor(LiquidPalette.textPrimary(scheme))
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                if !node.tech.isEmpty {
                    Text(node.tech)
                        .font(.system(size: 10.5))
                        .foregroundColor(LiquidPalette.textSecondary(scheme))
                        .lineLimit(1)
                }
            }
            .padding(.vertical, 9)
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(color.opacity(scheme == .dark ? 0.18 : 0.10)))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(color.opacity(pickedNode == key ? 0.9 : 0.35), lineWidth: pickedNode == key ? 1.5 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .pointerCursor()
        .popover(isPresented: Binding(get: { pickedNode == key }, set: { if !$0 { pickedNode = nil } }), arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 6) {
                Text(node.name).font(.system(size: 13.5, weight: .semibold))
                if !node.tech.isEmpty { Text(node.tech).font(.system(size: 11.5)).foregroundColor(.secondary) }
                Text(node.detail).font(.system(size: 12.5)).fixedSize(horizontal: false, vertical: true)
                if !node.path.isEmpty {
                    Text(node.path).font(.system(size: 11.5, design: .monospaced)).foregroundColor(.secondary).textSelection(.enabled)
                }
            }
            .padding(14)
            .frame(width: 320, alignment: .leading)
        }
    }

    // 1. Flows ---------------------------------------------------------------------------------------------------

    private func flows(_ profile: ProjectProfile) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Caption(text: "Luồng chính")
                Spacer()
                Text("Bấm một bước để xem file xử lý").font(.system(size: 11)).foregroundColor(LiquidPalette.textMuted(scheme))
            }
            VStack(alignment: .leading, spacing: 12) {
                ForEach(profile.flows.prefix(4)) { flow in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(flow.name).font(.system(size: 12.5, weight: .semibold)).foregroundColor(LiquidPalette.textPrimary(scheme))
                        FlowLayout(spacing: 4) {
                            ForEach(Array(flow.steps.prefix(7).enumerated()), id: \.offset) { index, step in
                                stepChip(step, number: index + 1, key: "\(flow.name)#\(index)", last: index == min(flow.steps.count, 7) - 1)
                            }
                        }
                    }
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .liquidGlassCard(cornerRadius: 14)
        }
    }

    private func stepChip(_ step: ProjectProfile.FlowStep, number: Int, key: String, last: Bool) -> some View {
        HStack(spacing: 4) {
            Button {
                pickedStep = pickedStep == key ? nil : key
            } label: {
                HStack(spacing: 6) {
                    Text("\(number)")
                        .font(.system(size: 10, weight: .bold, design: .rounded))
                        .foregroundColor(.white)
                        .frame(width: 16, height: 16)
                        .background(Circle().fill(LiquidPalette.accentBlue))
                    Text(step.title).font(.system(size: 12)).foregroundColor(LiquidPalette.textPrimary(scheme)).lineLimit(1)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .background(Capsule().fill(Color.white.opacity(scheme == .dark ? 0.07 : 0.6)))
                .overlay(Capsule().stroke(LiquidPalette.accentBlue.opacity(pickedStep == key ? 0.8 : 0.2), lineWidth: 1))
            }
            .buttonStyle(.plain)
            .pointerCursor()
            .popover(isPresented: Binding(get: { pickedStep == key }, set: { if !$0 { pickedStep = nil } }), arrowEdge: .bottom) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Bước \(number): \(step.title)").font(.system(size: 13, weight: .semibold))
                    Text(step.detail).font(.system(size: 12.5)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                }
                .padding(14)
                .frame(width: 320, alignment: .leading)
            }
            if !last {
                Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)).foregroundColor(LiquidPalette.textMuted(scheme))
            }
        }
    }

    // Code map ---------------------------------------------------------------------------------------------------

    private static let notCode: Set<String> = ["Markdown", "JSON", "YAML"]

    private func codeMap(_ scan: RepoScan) -> some View {
        let code = scan.languages.filter { !Self.notCode.contains($0.name) }
        let top = Array(code.prefix(6))
        let other = code.dropFirst(6).reduce(0) { $0 + $1.bytes }
        let total = max(1, code.reduce(0) { $0 + $1.bytes })
        let folders = Array(scan.folders.filter { $0.path != "(gốc)" }.prefix(7))
        let maxFiles = max(1, folders.map(\.files).max() ?? 1)
        let purposes = Dictionary((profile?.modules ?? []).map { ($0.path.trimmingCharacters(in: CharacterSet(charactersIn: "/")), $0.purpose) }, uniquingKeysWith: { a, _ in a })

        return VStack(alignment: .leading, spacing: 10) {
            Caption(text: "Bản đồ mã nguồn · \(scan.fileCount) file · \(scan.testFiles) file test")
            HStack(alignment: .top, spacing: 12) {
                // Languages: share of code size, legend carries the names (colour is never the only cue).
                VStack(alignment: .leading, spacing: 10) {
                    Text("Ngôn ngữ").font(.system(size: 12.5, weight: .semibold)).foregroundColor(LiquidPalette.textPrimary(scheme))
                    GeometryReader { geo in
                        HStack(spacing: 2) {
                            ForEach(Array(top.enumerated()), id: \.offset) { index, lang in
                                RoundedRectangle(cornerRadius: 3)
                                    .fill(SeriesPalette.color(index, scheme))
                                    .frame(width: max(3, (geo.size.width - CGFloat(top.count) * 2) * CGFloat(lang.bytes) / CGFloat(total)))
                                    .help("\(lang.name): \(lang.files) file · \(Int((Double(lang.bytes) / Double(total) * 100).rounded()))%")
                            }
                            if other > 0 {
                                RoundedRectangle(cornerRadius: 3).fill(Color.gray.opacity(0.4))
                                    .help("Khác: \(Int((Double(other) / Double(total) * 100).rounded()))%")
                            }
                        }
                    }
                    .frame(height: 14)
                    FlowLayout(spacing: 10) {
                        ForEach(Array(top.enumerated()), id: \.offset) { index, lang in
                            HStack(spacing: 5) {
                                RoundedRectangle(cornerRadius: 2).fill(SeriesPalette.color(index, scheme)).frame(width: 9, height: 9)
                                Text("\(lang.name) \(Int((Double(lang.bytes) / Double(total) * 100).rounded()))%")
                                    .font(.system(size: 11.5)).foregroundColor(LiquidPalette.textSecondary(scheme))
                            }
                        }
                    }
                    weeklyActivity
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .liquidGlassCard(cornerRadius: 14)

                // Folders: one measure (files), one hue; the purpose from the profile sits beside the name.
                VStack(alignment: .leading, spacing: 7) {
                    Text("Thư mục lớn nhất").font(.system(size: 12.5, weight: .semibold)).foregroundColor(LiquidPalette.textPrimary(scheme))
                    ForEach(folders) { folder in
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Text(folder.path).font(.system(size: 12, weight: .medium, design: .monospaced)).foregroundColor(LiquidPalette.textPrimary(scheme))
                                if let why = purposes[folder.path] {
                                    Text(why).font(.system(size: 11)).foregroundColor(LiquidPalette.textMuted(scheme)).lineLimit(1)
                                }
                                Spacer()
                                Text("\(folder.files)").font(.system(size: 11, design: .monospaced)).foregroundColor(LiquidPalette.textSecondary(scheme))
                            }
                            GeometryReader { geo in
                                RoundedRectangle(cornerRadius: 2).fill(LiquidPalette.accentBlue)
                                    .frame(width: max(3, geo.size.width * CGFloat(folder.files) / CGFloat(maxFiles)))
                            }
                            .frame(height: 5)
                        }
                        .help("\(folder.path): \(folder.files) file" + (purposes[folder.path].map { " · \($0)" } ?? ""))
                    }
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .liquidGlassCard(cornerRadius: 14)
            }
        }
    }

    /// Commits per week, last 12 weeks: one series, one hue, value on hover.
    private var weeklyActivity: some View {
        let cal = Calendar.current
        let now = Date()
        var counts = Array(repeating: 0, count: 12)
        for c in store.repoHistory {
            let weeks = Int(now.timeIntervalSince(c.date) / (7 * 86_400))
            if weeks >= 0 && weeks < 12 { counts[11 - weeks] += 1 }
        }
        let peak = max(1, counts.max() ?? 1)
        return VStack(alignment: .leading, spacing: 5) {
            Text("Commit mỗi tuần (12 tuần) · \(counts.reduce(0, +)) commit")
                .font(.system(size: 11.5)).foregroundColor(LiquidPalette.textSecondary(scheme))
            HStack(alignment: .bottom, spacing: 3) {
                ForEach(0..<12, id: \.self) { i in
                    let weekStart = cal.date(byAdding: .day, value: -7 * (11 - i), to: now) ?? now
                    ZStack(alignment: .bottom) {
                        Color.clear.frame(height: 34)
                        RoundedRectangle(cornerRadius: 2)
                            .fill(counts[i] == 0 ? Color.gray.opacity(0.25) : LiquidPalette.accentBlue)
                            .frame(height: counts[i] == 0 ? 2 : max(3, 34 * CGFloat(counts[i]) / CGFloat(peak)))
                    }
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                    .help("Tuần tới \(ProjectDates.shortDay.string(from: weekStart)): \(counts[i]) commit")
                }
            }
        }
        .padding(.top, 4)
    }

    // 2. Docs map ------------------------------------------------------------------------------------------------

    private func docsMap(_ scan: RepoScan) -> some View {
        let groups = Dictionary(grouping: scan.docs, by: \.group).sorted { $0.value.count > $1.value.count }
        let shown = showAllGroups ? groups : Array(groups.prefix(6))
        let peak = max(1, groups.first?.value.count ?? 1)
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Caption(text: "Bản đồ tài liệu · \(scan.docs.count) file .md trong \(groups.count) thư mục")
                Spacer()
                Text("Bấm thư mục để mở, bấm tài liệu để đọc").font(.system(size: 11)).foregroundColor(LiquidPalette.textMuted(scheme))
            }
            VStack(alignment: .leading, spacing: 4) {
                ForEach(shown, id: \.key) { group, docs in
                    let open = openGroups.contains(group)
                    Button {
                        if open { openGroups.remove(group) } else { openGroups.insert(group) }
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: open ? "chevron.down" : "chevron.right").font(.system(size: 9, weight: .bold))
                                .foregroundColor(LiquidPalette.textMuted(scheme)).frame(width: 10)
                            Image(systemName: "folder").font(.system(size: 11)).foregroundColor(LiquidPalette.accentBlue)
                            Text(group).font(.system(size: 12.5, weight: .medium, design: .monospaced)).foregroundColor(LiquidPalette.textPrimary(scheme)).lineLimit(1)
                            GeometryReader { geo in
                                RoundedRectangle(cornerRadius: 2).fill(LiquidPalette.accentBlue.opacity(0.55))
                                    .frame(width: max(3, geo.size.width * CGFloat(docs.count) / CGFloat(peak)), height: 5)
                                    .frame(maxHeight: .infinity, alignment: .center)
                            }
                            .frame(height: 14)
                            Text("\(docs.count)").font(.system(size: 11.5, design: .monospaced)).foregroundColor(LiquidPalette.textSecondary(scheme)).frame(width: 28, alignment: .trailing)
                        }
                        .padding(.vertical, 4)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .pointerCursor()
                    if open {
                        FlowLayout(spacing: 6) {
                            ForEach(docs) { doc in
                                Button { readingDoc = doc } label: {
                                    HStack(spacing: 5) {
                                        Image(systemName: "doc.text").font(.system(size: 10)).foregroundColor(LiquidPalette.textMuted(scheme))
                                        Text(doc.title).font(.system(size: 12)).foregroundColor(LiquidPalette.textPrimary(scheme)).lineLimit(1)
                                    }
                                    .padding(.horizontal, 9).padding(.vertical, 5)
                                    .frame(maxWidth: 300)
                                    .background(Capsule().fill(Color.white.opacity(scheme == .dark ? 0.07 : 0.6)))
                                }
                                .buttonStyle(.plain)
                                .pointerCursor()
                                .help(doc.path)
                            }
                        }
                        .padding(.leading, 28).padding(.bottom, 6)
                    }
                }
                if groups.count > 6 {
                    Button(showAllGroups ? "Thu gọn" : "Xem cả \(groups.count) thư mục") { showAllGroups.toggle() }
                        .buttonStyle(.plain).font(.system(size: 12, weight: .semibold)).foregroundColor(LiquidPalette.accentBlue).pointerCursor()
                        .padding(.top, 4)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .liquidGlassCard(cornerRadius: 14)
        }
    }

    // 3. Ask -----------------------------------------------------------------------------------------------------

    private static let starters = ["Dự án chạy lên thế nào?", "Dữ liệu lưu ở đâu?", "Luồng chính đi qua những file nào?", "Phần nào rủi ro nhất khi sửa?"]

    private var askSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Caption(text: "Hỏi về dự án")
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    TextField("Hỏi bất cứ điều gì về dự án (AI chỉ đọc repo, không sửa)…", text: $question)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit(ask)
                    Button(action: ask) {
                        if store.qaRunning {
                            HStack(spacing: 6) { ProgressView().controlSize(.small); Text("Đang tìm…") }
                        } else {
                            Label("Hỏi", systemImage: "paperplane.fill")
                        }
                    }
                    .buttonStyle(LiquidGlassButtonStyle(prominent: true))
                    .disabled(store.qaRunning || question.trimmingCharacters(in: .whitespaces).isEmpty || model.isEmpty || store.isRunningSomething)
                }
                if TweakFlags.on("t41"), !store.projectQA.isEmpty {
                    Label("AI nhớ \(min(3, store.projectQA.count)) câu gần nhất", systemImage: "brain")
                        .font(.system(size: 10.5))
                        .foregroundColor(LiquidPalette.textMuted(scheme))
                        .padding(.top, -4)
                }
                if TweakFlags.on("t41"), store.qaRunning, let pending = pendingQuestion {
                    pendingCard(pending)
                        .id("qa.pending")
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
                if store.projectQA.isEmpty {
                    FlowLayout(spacing: 6) {
                        ForEach(Self.starters, id: \.self) { s in
                            Button { question = s } label: { LiquidPill(text: s) }.buttonStyle(.plain).pointerCursor()
                        }
                    }
                }
                ForEach(Array(store.projectQA.reversed().prefix(8).enumerated()), id: \.element.id) { index, qa in
                    let open = index == 0 || openAnswers.contains(qa.id)
                    VStack(alignment: .leading, spacing: 6) {
                        Button {
                            if openAnswers.contains(qa.id) { openAnswers.remove(qa.id) } else { openAnswers.insert(qa.id) }
                        } label: {
                            HStack(spacing: 7) {
                                Image(systemName: "questionmark.circle.fill").foregroundColor(LiquidPalette.accentBlue)
                                Text(qa.question).font(.system(size: 12.5, weight: .semibold)).foregroundColor(LiquidPalette.textPrimary(scheme)).lineLimit(open ? nil : 1)
                                Spacer()
                                Text("\(StateTimelineView.timeText(qa.createdAt)) · \(qa.costUSD.usdText)")
                                    .font(.system(size: 10.5)).foregroundColor(LiquidPalette.textMuted(scheme))
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .pointerCursor()
                        if open {
                            MarkdownDocument(qa.answer, baseSize: 12.5).textSelection(.enabled)
                        }
                    }
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(scheme == .dark ? 0.04 : 0.45)))
                    .transition(TweakFlags.on("t41") ? .move(edge: .top).combined(with: .opacity) : .identity)
                }
            }
            .animation(TweakFlags.on("t41") ? .spring(response: 0.45, dampingFraction: 0.85) : nil, value: store.projectQA.count)
            .animation(TweakFlags.on("t41") ? .spring(response: 0.45, dampingFraction: 0.85) : nil, value: store.qaRunning)
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .liquidGlassCard(cornerRadius: 14)
        }
        .onChange(of: store.qaRunning) { running in
            if !running { pendingQuestion = nil }
        }
    }

    /// Card shown at the top of the list while the AI is answering `text`.
    private func pendingCard(_ text: String) -> some View {
        HStack(spacing: 7) {
            Image(systemName: "questionmark.circle.fill").foregroundColor(LiquidPalette.accentBlue)
            Text(text).font(.system(size: 12.5, weight: .semibold)).foregroundColor(LiquidPalette.textPrimary(scheme)).lineLimit(2)
            Spacer()
            TypingDots(color: LiquidPalette.accentBlue)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(scheme == .dark ? 0.04 : 0.45)))
    }

    private func ask() {
        let q = question
        guard !q.trimmingCharacters(in: .whitespaces).isEmpty, !store.qaRunning else { return }
        store.askProject(q, provider: provider, model: model, effort: effort)
        if TweakFlags.on("t41") {
            pendingQuestion = q.trimmingCharacters(in: .whitespacesAndNewlines)
        } else {
            question = ""
        }
    }
}

// MARK: - Verify commands (onboarding step 4, also reachable from the report)

struct VerifyCommandsPanel: View {
    @Environment(\.colorScheme) private var scheme
    @EnvironmentObject var store: LabStore
    let project: Project
    @State private var customName = ""
    @State private var customCommand = ""

    private struct Row: Identifiable {
        var id: String { command }
        let name: String
        let command: String
        let source: String
    }

    private var rows: [Row] {
        var seen = Set<String>()
        var out: [Row] = []
        for (name, command) in project.verifyCommands.sorted(by: { $0.key < $1.key }) where seen.insert(command).inserted {
            out.append(Row(name: name, command: command, source: "đang dùng"))
        }
        for c in store.repoScan?.candidates ?? [] where seen.insert(c.command).inserted {
            out.append(Row(name: c.name, command: c.command, source: "dò từ \(c.source)"))
        }
        for c in store.projectProfile?.profile.verifyCommands ?? [] where !c.command.isEmpty && seen.insert(c.command).inserted {
            out.append(Row(name: c.name.isEmpty ? "ai" : c.name, command: c.command, source: "AI đề xuất" + (c.why.isEmpty ? "" : ": \(c.why)")))
        }
        return out
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Lệnh kiểm chạy trong worktree riêng của từng ticket. “Chạy thử” tạo một worktree tạm của nhánh \(project.defaultBranch), chạy lệnh rồi xoá: đạt thì mới nên dùng.")
                .font(.system(size: 11.5)).foregroundColor(LiquidPalette.textMuted(scheme)).fixedSize(horizontal: false, vertical: true)
            if rows.isEmpty {
                Text("Chưa dò được lệnh nào chạy được trong worktree (dependency của dự án có thể nằm trong container). Bấm “AI soạn hồ sơ” để AI đề xuất, hoặc tự nhập bên dưới.")
                    .font(.system(size: 12)).foregroundColor(LiquidPalette.accentAmber).fixedSize(horizontal: false, vertical: true)
            }
            ForEach(rows) { row in
                let active = project.verifyCommands[row.name] == row.command
                let trial = store.verifyTrials[row.command]
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        LiquidPill(text: row.name, dotColor: active ? LiquidPalette.accentEmerald : LiquidPalette.accentBlue,
                                   tint: active ? LiquidPalette.accentEmerald : nil, filled: active)
                        Text(row.source).font(.system(size: 11)).foregroundColor(LiquidPalette.textMuted(scheme)).lineLimit(1)
                        Spacer()
                        if let trial {
                            if let result = trial {
                                Label(result.ok ? "Đạt · \(result.seconds)s" : "Trượt (exit \(result.exitCode))",
                                      systemImage: result.ok ? "checkmark.circle.fill" : "xmark.octagon.fill")
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .foregroundColor(result.ok ? LiquidPalette.accentEmerald : LiquidPalette.accentCoral)
                                    .help(result.tail)
                            } else {
                                HStack(spacing: 5) { ProgressView().controlSize(.small); Text("đang chạy thử…").font(.system(size: 11.5)) }
                            }
                        }
                        Button("Chạy thử") { store.tryVerifyCommand(row.command) }
                            .buttonStyle(LiquidGlassButtonStyle())
                            .disabled(trial != nil && trial! == nil)
                        if active {
                            Button("Bỏ") { store.setVerifyCommand(name: row.name, command: nil) }.buttonStyle(LiquidGlassButtonStyle())
                        } else {
                            Button("Dùng") { store.setVerifyCommand(name: row.name, command: row.command) }
                                .buttonStyle(LiquidGlassButtonStyle(prominent: true))
                        }
                    }
                    Text(row.command)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundColor(LiquidPalette.textSecondary(scheme))
                        .lineLimit(2).truncationMode(.middle).textSelection(.enabled)
                    if let trial, let result = trial, !result.ok, !result.tail.isEmpty {
                        Text(result.tail)
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundColor(LiquidPalette.accentCoral)
                            .lineLimit(6).textSelection(.enabled)
                    }
                }
                .padding(9)
                .background(RoundedRectangle(cornerRadius: 9).fill(Color.white.opacity(scheme == .dark ? 0.04 : 0.45)))
            }
            HStack(spacing: 6) {
                TextField("tên", text: $customName).textFieldStyle(.roundedBorder).frame(width: 110)
                TextField("lệnh shell tự nhập (chạy với thư mục làm việc là worktree)", text: $customCommand).textFieldStyle(.roundedBorder)
                Button("Chạy thử") { store.tryVerifyCommand(customCommand) }
                    .buttonStyle(LiquidGlassButtonStyle()).disabled(customCommand.trimmingCharacters(in: .whitespaces).isEmpty)
                Button("Dùng") {
                    store.setVerifyCommand(name: customName.trimmingCharacters(in: .whitespaces), command: customCommand)
                    customName = ""; customCommand = ""
                }
                .buttonStyle(LiquidGlassButtonStyle(prominent: true))
                .disabled(customName.trimmingCharacters(in: .whitespaces).isEmpty || customCommand.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            if let trial = store.verifyTrials[customCommand], let result = trial, !customCommand.isEmpty {
                Text((result.ok ? "Đạt · \(result.seconds)s" : "Trượt (exit \(result.exitCode))\n") + (result.ok ? "" : result.tail))
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(result.ok ? LiquidPalette.accentEmerald : LiquidPalette.accentCoral).lineLimit(6)
            }
        }
    }
}

// MARK: - Reading one document

struct DocReaderSheet: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dismiss) private var dismiss
    let project: Project
    let doc: RepoScan.Doc

    private var text: String {
        let path = (project.repoPath as NSString).appendingPathComponent(doc.path)
        guard let data = FileManager.default.contents(atPath: path) else { return "Không đọc được file." }
        let all = String(decoding: data, as: UTF8.self)
        return all.count > 120_000 ? String(all.prefix(120_000)) + "\n\n… (đã cắt, file dài)" : all
    }

    var body: some View { sheetBody.tweakablePopup("doc-reader", "Cả hộp đọc tài liệu") }


    @ViewBuilder private var sheetBody: some View {
        ZStack {
            LiquidCanvasBackground()
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(doc.title).font(.system(size: 17, weight: .bold)).foregroundColor(LiquidPalette.textPrimary(scheme)).lineLimit(1)
                        Text(doc.path).font(.system(size: 11.5, design: .monospaced)).foregroundColor(LiquidPalette.textMuted(scheme)).textSelection(.enabled)
                    }
                    Spacer()
                    Button("Mở bằng app mặc định") {
                        NSWorkspace.shared.open(URL(fileURLWithPath: (project.repoPath as NSString).appendingPathComponent(doc.path)))
                    }
                    .buttonStyle(LiquidGlassButtonStyle())
                    Button("Đóng") { dismiss() }.buttonStyle(LiquidGlassButtonStyle(prominent: true)).keyboardShortcut(.cancelAction)
                }
                ScrollView {
                    MarkdownDocument(text, baseSize: 13)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(14)
                }
                .liquidGlassCard(cornerRadius: 12)
            }
            .padding(18)
        }
        .frame(width: 820, height: 640)
    }
}
