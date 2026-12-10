import SoulLabKit
import SwiftUI

/// Tab 3: Cải tiến & Duyệt — Quy trình khép kín 4 chặng:
/// 1. Xét dữ liệu (Bằng chứng) → 2. Phân tích & Đề xuất (Phòng kế hoạch) → 3. Code (Worktree) → 4. Review & Code lại / Merge
struct ImprovementHubView: View {
    @Environment(\.colorScheme) private var scheme
    @EnvironmentObject var store: LabStore
    /// Project of the live log, set by `ContentView` (t36).
    @Environment(\.liveLogProjectId) private var liveLogProjectId
    /// The running ticket's log has not started yet: the log on hand is an older run's (t36).
    @Environment(\.liveLogWaiting) private var liveLogWaiting

    enum PipelineStage: Int, CaseIterable, Identifiable {
        case evidence = 0
        case plan = 1
        case code = 2
        case review = 3
        case all = 4

        var id: Int { rawValue }
        var title: String {
            switch self {
            case .evidence: return "1. Xét dữ liệu"
            case .plan: return "2. Phân tích & Đề xuất"
            case .code: return "3. Code (Worktree)"
            case .review: return "4. Review & Code lại"
            case .all: return "Tất cả mục"
            }
        }
    }

    @State private var stage: PipelineStage = .all

    private var isSoulProject: Bool { store.selectedProject?.hasEvolutionPlugin == true }
    @State private var selectedItemId: Int64?
    @State private var searchText = ""
    @State private var selectedTurnIds: Set<Int64> = []
    @State private var evidenceSubTab = 0

    @State private var showCreateSheet = false
    @State private var showPlanRoom = false
    @State private var showReworkSheet = false
    @State private var showLiveLog = false
    @State private var showFullPatch = false
    @State private var reworkFeedback = ""

    @State private var newTitle = ""
    @State private var newSummary = ""
    @State private var newKind: ItemKind = .fix

    // Inline model & effort picker for "Ra lệnh Code" / "Code lại"
    @State private var codeProvider: WorkerProvider = .claude
    @State private var codeModel: String = "claude-sonnet-5-5"
    @State private var codeEffort: WorkerEffort = .medium

    // The independent reviewer (Q30: agy / gemini-4-neon-medium). Measurements are chosen in MeasurePanel (suite registry of the project).
    @State private var reviewProvider: WorkerProvider = .agy
    @State private var reviewModel: String = "gemini-4-neon-medium"
    @State private var reviewEffort: WorkerEffort = .medium
    @State private var autoReview = true
    @State private var showUsageScan = false
    @State private var deletingItem: ImprovementItem?
    @State private var showFullReview = false
    @State private var mergeMode = false
    @State private var showResolved = false
    @State private var nextRoundNotes = ""
    @State private var showOldReports = false
    @State private var ticketTabs: [Int64: TicketTab] = [:]
    @State private var openRounds: Set<Int> = []
    @State private var showPlanCard: Set<Int64> = []
    @State private var diffFile: [Int64: String] = [:]
    /// Which diff the Diff tab shows: nil = the whole ticket against main, N = round N+1 against the round before.
    @State private var diffRound: [Int64: Int] = [:]
    @State private var skippingFinding: ReviewFinding?
    @State private var skipReason = ""
    @State private var testSuitesPick: [Int64: Set<String>] = [:]
    @State private var testExpectPick: [Int64: Bool] = [:]
    @State private var testSoulModel = ""
    @State private var testJudgeModel = "claude-sonnet-5-5"
    @State private var mergePicked: Set<Int64> = []
    // t11: «Chi tiết từng ý →» scrolls the Code & Review tab to the findings box and flashes it.
    @State private var t11ScrollTick = 0
    @State private var t11FindingsFlash = false
    // t15: sizes the owner drags, remembered; the log can be folded while a run goes on.
    @AppStorage("t15.liveLogHeight") private var liveLogHeight: Double = 110
    @AppStorage("t15.decisionHeight") private var decisionHeight: Double = 320
    @AppStorage("t15.ticketListWidth") private var ticketListWidth: Double = 270
    @State private var liveLogFolded = false
    @State private var decisionShown: CGFloat = 0

    private var stageFilteredItems: [ImprovementItem] {
        let base = store.selectedProjectItems
        let byStage: [ImprovementItem]
        switch stage {
        case .evidence, .all:
            byStage = base
        case .plan, .code, .review:
            byStage = base.filter { Self.stage(holding: $0.state) == stage }
        }
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if q.isEmpty { return byStage }
        return byStage.filter { $0.title.lowercased().contains(q) || "#\($0.id)".contains(q) }
    }

    /// «Xem» on a message: show every ticket and select that one.
    private func focusRequestedItem() {
        guard let id = store.focusItemId else { return }
        stage = .all
        searchText = ""
        selectedItemId = id
        // The tab the button asked for; none = the tab of the ticket's step (not a tab left open earlier).
        ticketTabs[id] = store.focusTab
        store.focusTab = nil
        // For screenshots: SOUL_LAB_DIFF_ROUND=<round, 1-based> opens that round's diff.
        if let r = ProcessInfo.processInfo.environment["SOUL_LAB_DIFF_ROUND"].flatMap(Int.init), r > 0 { diffRound[id] = r - 1 }
        if store.selectedProjectItems.first(where: { $0.id == id })?.state.isTerminal == true { showResolved = true }
        store.focusItemId = nil
    }

    private var selectedItem: ImprovementItem? {
        stageFilteredItems.first { $0.id == selectedItemId } ?? stageFilteredItems.first
    }

    /// The step list that holds a ticket in this state (`.all` for a stopped one).
    static func stage(holding state: ItemState) -> PipelineStage {
        switch TicketStep.of(state) {
        case .plan: return .plan
        case .code: return .code
        case .review: return .review
        case nil: return .all
        }
    }

    /// State of the ticket the owner picked; it changes when a button of the decision box moves the ticket on.
    private var selectedItemState: ItemState? {
        store.selectedProjectItems.first { $0.id == selectedItemId }?.state
    }

    /// «Duyệt kế hoạch v1», «Duyệt làm vòng 2»… move the ticket to another step: the screen follows it to that step
    /// instead of showing the first ticket left in the old one (#44). After approving a plan, the ticket stays in front
    /// with «Ra lệnh code vòng 1» in its decision box.
    private func followSelectedTicket() {
        guard let id = selectedItemId, stage != .all, stage != .evidence,
              let state = selectedItemState, !stageFilteredItems.contains(where: { $0.id == id }) else { return }
        stage = Self.stage(holding: state)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if TweakFlags.on("t15") {
                // No big title: round, plan and «Tạo mục» sit beside the steps (below them on a narrow window).
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) {
                        pipelineBar.editable("improve.pipeline", "Thanh các bước ticket")
                        headerActions.editable("improve.header", "Đầu trang cải tiến")
                    }
                    VStack(alignment: .trailing, spacing: 8) {
                        headerActions.editable("improve.header", "Đầu trang cải tiến")
                        pipelineBar.editable("improve.pipeline", "Thanh các bước ticket")
                    }
                }
            } else {
            // Header
            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 10) {
                        Text(isSoulProject ? "Cải tiến & Duyệt" : "Lab cải tiến")
                            .font(.system(size: 30, weight: .bold))
                            .foregroundColor(LiquidPalette.textPrimary(scheme))
                        LiquidPill(
                            text: "Đang ở Đợt \(store.currentCycleNumber)",
                            dotColor: LiquidPalette.accentBlue,
                            tint: LiquidPalette.accentBlue,
                            filled: true
                        )
                    }
                }
                Spacer()
                let batchable = store.selectedProjectItems.filter { $0.state == .planReady || $0.state == .planApproved }
                if batchable.count > 1, let project = store.selectedProject {
                    Button {
                        store.round.buildBatch(project: project, items: batchable)
                    } label: {
                        Label("Kế hoạch \(batchable.count) mục", systemImage: "list.bullet.rectangle")
                    }
                    .buttonStyle(LiquidGlassButtonStyle())
                }
                Button {
                    showCreateSheet = true
                } label: {
                    Label("Tạo mục Đợt \(store.currentCycleNumber)", systemImage: "plus")
                }
                .buttonStyle(LiquidGlassButtonStyle(prominent: true))
            }
            .editable("improve.header", "Đầu trang cải tiến")

            // Pipeline 5-step interactive bar
            pipelineBar.editable("improve.pipeline", "Thanh các bước ticket")
            }

            // Live Streaming Log Drawer (auto-visible when activeLogPath exists & toggled)
            // t36: the log of another project's run stays on that project.
            if (store.activeLogPath != nil || store.isBusy),
               !(TweakFlags.on("t36") && liveLogProjectId != nil && liveLogProjectId != store.selectedProjectId) {
                liveLogDrawer.editable("improve.liveLog", "Log đang chạy")
            }

            // Main body: Evidence view for Stage 1, or Split Items+Inspector for Stages 2–4 & All
            if stage == .evidence && isSoulProject {
                evidenceStageView.editable("improve.evidence", "Bằng chứng (xét dữ liệu)")
            } else {
                itemsPipelineWorkspace
            }
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 10)
        .onChange(of: store.focusItemId) { _ in focusRequestedItem() }
        .onChange(of: selectedItemState) { _ in followSelectedTicket() }
        // Like the step pills: the ticket the search leaves in front is the one followed, so a ticket hidden by the
        // search that changes state in the background does not pull the screen away (#44). An empty query (cleared by
        // the owner or by «Xem») keeps the selection as it is.
        .onChange(of: searchText) { q in
            if !q.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { selectedItemId = selectedItem?.id }
        }
        .onChange(of: store.selectedProjectId) { _ in
            if stage == .evidence && !isSoulProject { stage = .all }
        }
        .alert("Bỏ qua ý này?", isPresented: Binding(get: { skippingFinding != nil }, set: { if !$0 { skippingFinding = nil } })) {
            TextField("Lý do (ngắn)", text: $skipReason)
            Button("Bỏ qua") {
                if let f = skippingFinding, let item = store.selectedProjectItems.first(where: { $0.id == selectedItemId }) ?? selectedItem {
                    store.setFindingChoice(item: item, finding: f, fix: false, reason: skipReason.trimmingCharacters(in: .whitespaces))
                }
                skippingFinding = nil
            }
            Button("Huỷ", role: .cancel) { skippingFinding = nil }
        } message: {
            Text(skippingFinding?.headline ?? "")
        }
        .alert(
            "Xoá ticket này?",
            isPresented: Binding(get: { deletingItem != nil }, set: { if !$0 { deletingItem = nil } }),
            presenting: deletingItem
        ) { item in
            Button("Xoá #\(item.id)", role: .destructive) { store.deleteItem(item); deletingItem = nil }
            Button("Giữ lại", role: .cancel) { deletingItem = nil }
        } message: { item in
            Text("“\(item.title)” cùng kế hoạch, lượt gọi model, số đo và lịch sử của nó sẽ bị xoá khỏi lab. \(item.worktreePath != nil && !store.engine.isAdoptedWorktree(item) ? "Worktree lab tạo cho ticket này cũng bị xoá." : "")")
        }
        .onAppear {
            focusRequestedItem()
            codeProvider = store.defaultWorkerProvider
            codeModel = store.defaultWorkerModel
            codeEffort = store.defaultWorkerEffort
            if TweakFlags.on("t19") {
                reviewProvider = store.defaultCriticProvider
                reviewModel = store.defaultCriticModel
                reviewEffort = store.defaultCriticEffort
                autoReview = store.autoReviewOn
            }
        }
        .sheet(isPresented: $showCreateSheet) {
            createItemSheet.tweakablePopup("create-item", "Cả hộp tạo ticket").preferredColorScheme(store.preferredScheme)
        }
        .sheet(isPresented: $showPlanRoom) {
            if let item = selectedItem {
                PlanRoomSheet(item: item)
                    .environmentObject(store)
                    .preferredColorScheme(store.preferredScheme)
            }
        }
        .sheet(isPresented: $showReworkSheet) {
            if let item = selectedItem {
                reworkFeedbackSheet(item: item)
                    .tweakablePopup("rework", "Cả hộp góp ý sửa")
                    .preferredColorScheme(store.preferredScheme)
            }
        }
        .sheet(item: Binding(get: { store.round.batchPlan.map { BatchBox(plan: $0) } }, set: { if $0 == nil { store.round.batchPlan = nil } })) { box in
            BatchSheet(round: store.round, plan: box.plan)
                .environmentObject(store)
                .preferredColorScheme(store.preferredScheme)
        }
        .sheet(item: Binding(get: { store.round.exportBundle.map { ExportBox(bundle: $0) } }, set: { if $0 == nil { store.round.exportBundle = nil } })) { box in
            ExportSheet(round: store.round, bundle: box.bundle, title: store.round.exportItemTitle)
                .preferredColorScheme(store.preferredScheme)
        }
    }

    /// «Đang ở Đợt N», «Kế hoạch N mục» and «Tạo mục Đợt N» (t15: beside the steps bar).
    private var headerActions: some View {
        let batchable = store.selectedProjectItems.filter { $0.state == .planReady || $0.state == .planApproved }
        return HStack(spacing: 8) {
            LiquidPill(
                text: "Đang ở Đợt \(store.currentCycleNumber)",
                dotColor: LiquidPalette.accentBlue,
                tint: LiquidPalette.accentBlue,
                filled: true
            )
            if batchable.count > 1, let project = store.selectedProject {
                Button {
                    store.round.buildBatch(project: project, items: batchable)
                } label: {
                    Label("Kế hoạch \(batchable.count) mục", systemImage: "list.bullet.rectangle")
                }
                .buttonStyle(LiquidGlassButtonStyle())
            }
            Button {
                showCreateSheet = true
            } label: {
                Label("Tạo mục Đợt \(store.currentCycleNumber)", systemImage: "plus")
            }
            .buttonStyle(LiquidGlassButtonStyle(prominent: true))
        }
        .fixedSize()
    }

    private var pipelineBar: some View {
        let items = store.selectedProjectItems
        let planCount = items.filter { $0.state == .draft || $0.state == .planning || $0.state == .planReady }.count
        let codeCount = items.filter { $0.state == .planApproved || $0.state == .working || $0.state == .measuring }.count
        let reviewCount = items.filter { $0.state == .resultReady }.count
        let evCount = (store.dbBundle?.failedTurns.count ?? 0) + (store.dbBundle?.rejectedMemories.count ?? 0) + store.variants.count

        return HStack(spacing: 8) {
            // Data review reads Soul's own DB and Q11 variants: only SoulCore has it.
            if isSoulProject {
                stagePill(.evidence, count: evCount, dot: LiquidPalette.accentCoral)
                Image(systemName: "chevron.right").font(.system(size: 10)).foregroundColor(LiquidPalette.textMuted(scheme))
            }
            stagePill(.plan, count: planCount, dot: LiquidPalette.accentAmber)
            Image(systemName: "chevron.right").font(.system(size: 10)).foregroundColor(LiquidPalette.textMuted(scheme))
            stagePill(.code, count: codeCount, dot: LiquidPalette.accentBlue)
            Image(systemName: "chevron.right").font(.system(size: 10)).foregroundColor(LiquidPalette.textMuted(scheme))
            stagePill(.review, count: reviewCount, dot: LiquidPalette.accentEmerald)
            Spacer()
            stagePill(.all, count: items.count, dot: nil)
        }
        .padding(8)
        .liquidGlassCard(cornerRadius: 14)
    }

    private func stagePill(_ s: PipelineStage, count: Int, dot: Color?) -> some View {
        let active = stage == s
        // Without the data-review stage the steps are numbered from 1 again: «1. Phân tích & Đề xuất».
        let title = isSoulProject || s == .all ? s.title : "\(s.rawValue). " + s.title.drop(while: { $0 != " " }).dropFirst()
        return Button {
            stage = s
            // The ticket now in front is the one followed: a ticket left in the old step that changes state in the
            // background must not pull the screen away from this one (#44).
            selectedItemId = selectedItem?.id
        } label: {
            LiquidPill(
                text: "\(title) (\(count))",
                dotColor: dot,
                tint: active ? LiquidPalette.accentBlue : nil,
                filled: active
            )
        }
        .buttonStyle(.plain)
        .pointerCursor()
    }

    // MARK: - Live Streaming Log Drawer

    /// Step of the call running now (t33): sets the dot colour, label and backdrop of the live log. nil when nothing runs.
    private func liveLogPhase() -> ProjectPhase? {
        if store.isBusy {
            let roles = store.activeRunModels.keys
            if roles.contains("implement") {
                if let active = store.activeItemId, store.busyMessage.hasPrefix("#\(active) vòng ") { return .measuring }
                return .coding
            }
            if roles.contains("review") { return .reviewing }
            if roles.contains(where: { ["propose", "critique", "synthesise"].contains($0) }) { return .planning }
        }
        if store.round.running || !store.pipelineStep.isEmpty { return .measuring }
        return nil
    }

    private var liveLogDrawer: some View {
        let phase = TweakFlags.on("t33") ? liveLogPhase() : nil
        let oldDotColor = store.isBusy ? LiquidPalette.accentEmerald : LiquidPalette.accentBlue
        let logText = TweakFlags.on("t36") && liveLogWaiting ? "Đang chờ log của lượt mới…" : store.liveLogText
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                HStack(spacing: 6) {
                    PulsingDot(color: TweakFlags.pick("t33", phase?.color ?? oldDotColor, oldDotColor), size: 7, active: store.isBusy)
                    Text(store.isBusy ? "LIVE LOG (ĐANG CHẠY)" : "LOG LƯỢT CHẠY GẦN NHẤT")
                        .font(.system(size: 10.5, weight: .semibold)).tracking(0.8).foregroundColor(LiquidPalette.textMuted(scheme))
                    if TweakFlags.on("t33"), let phase {
                        Text(phase.label)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(phase.color)
                            .id(phase)
                            .transition(.opacity)
                    }
                    if let p = store.activeLogPath, !(TweakFlags.on("t36") && liveLogWaiting) {
                        Text(URL(fileURLWithPath: p).lastPathComponent)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundColor(LiquidPalette.textSecondary(scheme))
                    }
                }
                Spacer()
                if !store.liveRunLabel.isEmpty {
                    LiquidPill(text: store.liveRunLabel, dotColor: LiquidPalette.accentBlue, tint: LiquidPalette.accentBlue, filled: store.isRunningSomething)
                        .help("Model và effort của lượt đang chạy")
                }
                if store.isRunningSomething, store.liveRunCost > 0 {
                    LiquidPill(text: store.liveRunCost.usdText, dotColor: LiquidPalette.accentAmber, tint: LiquidPalette.accentAmber)
                        .help("Chi phí của lượt đang chạy (token × giá model)")
                }
                if TweakFlags.on("t15") {
                    let open = showLiveLog || (store.isBusy && !liveLogFolded)
                    Button(open ? "Thu gọn" : "Mở xem log") {
                        withAnimation(.easeInOut(duration: 0.15)) {
                            showLiveLog = !open
                            liveLogFolded = open
                        }
                    }
                    .buttonStyle(LiquidGlassButtonStyle())
                } else {
                Button(showLiveLog ? "Thu gọn" : "Mở xem log") {
                    withAnimation(.easeInOut(duration: 0.15)) { showLiveLog.toggle() }
                }
                .buttonStyle(LiquidGlassButtonStyle())
                }
            }

            if TweakFlags.on("t15") {
                if showLiveLog || (store.isBusy && !liveLogFolded) {
                    VStack(spacing: 2) {
                        AutoScrollLog(text: logText, height: CGFloat(liveLogHeight), running: store.isBusy, aiTab: TweakFlags.on("t28"))
                            .background { liveLogBackdrop(phase) }
                        ResizeHandle(axis: .vertical, value: $liveLogHeight, range: 60...400)
                            .help("Kéo để đổi chiều cao log")
                    }
                }
            } else {
            if showLiveLog || store.isBusy {
                AutoScrollLog(text: logText, height: 150, running: store.isBusy, aiTab: TweakFlags.on("t28"))
                    .background { liveLogBackdrop(phase) }
            }
            }

            if store.isBusy, !store.busyMessage.isEmpty {
                liveStepLine
            }
        }
        .padding(10)
        .liquidGlassCard(cornerRadius: 13)
        .animation(.easeInOut(duration: 0.35), value: phase)
    }

    /// Phase backdrop behind the log text (t33): under the lines, clear of the filter bar, clipped to the text area.
    @ViewBuilder
    private func liveLogBackdrop(_ phase: ProjectPhase?) -> some View {
        if TweakFlags.on("t33"), let phase {
            // AutoScrollLog: padding 10 all round, filter bar 24 high + spacing 6 above the text.
            LiveLogPhaseBackdrop(phase: phase, cornerRadius: 6)
                .padding(EdgeInsets(top: 40, leading: 10, bottom: 10, trailing: 10))
                .id(phase)
                .transition(.opacity)
        }
    }

    /// The step the lab is on, under the log: the log of one round can end with «xong» while the next round, a packet or the
    /// plan card is still being made, so the drawer always says what is running until the action ends.
    private var liveStepLine: some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            let stepSecs = max(0, Int(ctx.date.timeIntervalSince(store.busyMessageSince)))
            let quietSecs = store.activeLogPath == nil ? 0 : max(0, Int(ctx.date.timeIntervalSince(store.liveLogChangedAt)))
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.mini)
                    Text("Đang: \(store.busyMessage)")
                        .font(.system(size: 11.5, weight: .medium)).foregroundColor(LiquidPalette.textPrimary(scheme))
                        .lineLimit(2)
                    Spacer(minLength: 6)
                    Text(Self.clock(stepSecs))
                        .font(.system(size: 11, design: .monospaced)).foregroundColor(LiquidPalette.textMuted(scheme))
                        .help("Thời gian của bước này")
                }
                if quietSecs >= 120 {
                    Text("Log chưa có dòng mới \(quietSecs / 60) phút; lab vẫn chờ tiến trình (hết giờ của vòng thì tự dừng), hoặc bấm Dừng.")
                        .font(.system(size: 11)).foregroundColor(LiquidPalette.accentAmber)
                }
            }
        }
    }

    private static func clock(_ secs: Int) -> String {
        secs >= 3600 ? String(format: "%d:%02d:%02d", secs / 3600, secs / 60 % 60, secs % 60) : String(format: "%d:%02d", secs / 60, secs % 60)
    }

    // MARK: - Stage 1: Xét dữ liệu (Bằng chứng + 25 Biến thể Q11)

    private var evidenceStageView: some View {
        let failedCount = store.dbBundle?.failedTurns.count ?? 0
        let memCount = store.dbBundle?.rejectedMemories.count ?? 0

        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Button { evidenceSubTab = 0 } label: {
                    LiquidPill(text: "Biến thể Q11 (\(store.variants.count))", dotColor: LiquidPalette.accentBlue, tint: evidenceSubTab == 0 ? LiquidPalette.accentBlue : nil, filled: evidenceSubTab == 0)
                }.buttonStyle(.plain).pointerCursor()

                Button { evidenceSubTab = 1 } label: {
                    LiquidPill(text: "Lượt chat lỗi (\(failedCount))", dotColor: LiquidPalette.accentCoral, tint: evidenceSubTab == 1 ? LiquidPalette.accentBlue : nil, filled: evidenceSubTab == 1)
                }.buttonStyle(.plain).pointerCursor()

                Button { evidenceSubTab = 2 } label: {
                    LiquidPill(text: "Từ chối ký ức (\(memCount))", dotColor: LiquidPalette.accentAmber, tint: evidenceSubTab == 2 ? LiquidPalette.accentBlue : nil, filled: evidenceSubTab == 2)
                }.buttonStyle(.plain).pointerCursor()

                Spacer()
                Button {
                    showUsageScan = true
                } label: {
                    Label("Quét dữ liệu sử dụng", systemImage: "dot.radiowaves.left.and.right")
                }
                .buttonStyle(LiquidGlassButtonStyle(prominent: true))
                .help("Quét lượt chat thật của sếp với Soul theo khoảng thời gian; đủ dữ liệu thì chạy vòng nhận xét cải tiến")
                if evidenceSubTab == 0 {
                    let approvedCount = store.variantReviews.values.filter { $0.verdict == "approved" }.count
                    if approvedCount > 0 {
                        Button {
                            store.createApprovedVariantsItem()
                            stage = .plan
                        } label: {
                            Label("Tạo mục nạp \(approvedCount) biến thể đã duyệt", systemImage: "arrow.right.circle.fill")
                        }
                        .buttonStyle(LiquidGlassButtonStyle(prominent: true, tint: LiquidPalette.accentEmerald))
                    }
                } else if evidenceSubTab == 1 && !selectedTurnIds.isEmpty {
                    Button {
                        createItemFromSelectedTurns()
                    } label: {
                        Label("Đưa sang Phân tích (\(selectedTurnIds.count) lượt)", systemImage: "arrow.right.circle.fill")
                    }
                    .buttonStyle(LiquidGlassButtonStyle(prominent: true))
                }
            }

            if evidenceSubTab == 0 {
                variantsInboxView
            } else if let bundle = store.dbBundle, bundle.connected {
                if evidenceSubTab == 1 {
                    ScrollView(showsIndicators: false) {
                        LazyVStack(spacing: 8) {
                            ForEach(bundle.failedTurns) { t in
                                let picked = selectedTurnIds.contains(t.id)
                                VStack(alignment: .leading, spacing: 6) {
                                    HStack {
                                        Toggle(isOn: Binding(
                                            get: { picked },
                                            set: { on in if on { selectedTurnIds.insert(t.id) } else { selectedTurnIds.remove(t.id) } }
                                        )) {
                                            Text("TURN-\(t.id) · \(t.createdAt) · \(t.status) (\(t.model))")
                                                .font(.system(size: 12.5, weight: .semibold, design: .monospaced))
                                                .foregroundColor(LiquidPalette.accentBlue)
                                        }
                                        .pointerCursor()
                                        Spacer()
                                        if !t.error.isEmpty {
                                            LiquidPill(text: String(t.error.prefix(38)), dotColor: LiquidPalette.accentCoral, tint: LiquidPalette.accentCoral)
                                        }
                                    }
                                    Text("Sếp: \(t.input)").font(.system(size: 13)).foregroundColor(LiquidPalette.textPrimary(scheme)).textSelection(.enabled)
                                    if !t.output.isEmpty {
                                        Text("Soul: \(t.output)").font(.system(size: 12)).foregroundColor(LiquidPalette.textSecondary(scheme)).textSelection(.enabled)
                                    }
                                }
                                .padding(13)
                                .liquidGlassCard(cornerRadius: 13, highlighted: picked)
                            }
                        }
                    }
                } else {
                    let oan = store.memoryReviews.values.filter { $0.verdict == "oan" }.count
                    let dung = store.memoryReviews.values.filter { $0.verdict == "dung" }.count
                    HStack(spacing: 10) {
                        LiquidPill(text: "Đã phân loại \(store.memoryReviews.count)/\(bundle.rejectedMemories.count)")
                        LiquidPill(text: "Đúng: \(dung)", dotColor: LiquidPalette.accentEmerald, tint: LiquidPalette.accentEmerald)
                        LiquidPill(text: "Oan: \(oan)", dotColor: LiquidPalette.accentCoral, tint: LiquidPalette.accentCoral)
                        Spacer()
                    }
                    ScrollView(showsIndicators: false) {
                        LazyVStack(spacing: 8) {
                            ForEach(bundle.rejectedMemories) { row in
                                let current = store.memoryReviews[row.id]?.verdict
                                HStack(alignment: .top) {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text("MEM-\(row.id) · \(row.topic.isEmpty ? "(không chủ đề)" : row.topic)")
                                            .font(.system(size: 13.5, weight: .semibold))
                                            .foregroundColor(LiquidPalette.textPrimary(scheme))
                                        Text("Lý do: \(row.rejectionReason.isEmpty ? "—" : row.rejectionReason)")
                                            .font(.system(size: 12))
                                            .foregroundColor(LiquidPalette.textSecondary(scheme))
                                    }
                                    Spacer()
                                    Button("Đúng") { store.setMemoryReview(candidateId: row.id, verdict: "dung") }
                                        .buttonStyle(LiquidGlassButtonStyle(prominent: current == "dung", tint: LiquidPalette.accentEmerald))
                                    Button("Oan") { store.setMemoryReview(candidateId: row.id, verdict: "oan") }
                                        .buttonStyle(LiquidGlassButtonStyle(prominent: current == "oan", tint: LiquidPalette.accentCoral))
                                }
                                .padding(13)
                                .liquidGlassCard(cornerRadius: 13)
                            }
                        }
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Chưa kết nối MySQL chỉ đọc soullab_ro")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundColor(LiquidPalette.textPrimary(scheme))
                    Text("Mở icon Cài đặt (bánh răng góc phải trên) để sao chép SQL và cấu hình ~/.soul-lab/secrets/mysql-ro.cnf. Riêng hòm Biến thể Q11 hoạt động ngay không cần DB.")
                        .font(.system(size: 13))
                        .foregroundColor(LiquidPalette.textSecondary(scheme))
                    Button("Mở Cài đặt DB chỉ đọc") { store.destination = .settings }
                        .buttonStyle(LiquidGlassButtonStyle(prominent: true))
                }
                .padding(18)
                .frame(maxWidth: .infinity, alignment: .leading)
                .liquidGlassCard(cornerRadius: 15)
                Spacer()
            }
        }
        .sheet(isPresented: $showUsageScan) {
            UsageScanSheet()
                .environmentObject(store)
                .preferredColorScheme(store.preferredScheme)
        }
    }

    private var variantsInboxView: some View {
        let approved = store.variantReviews.values.filter { $0.verdict == "approved" }.count
        let rejected = store.variantReviews.values.filter { $0.verdict == "rejected" }.count

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                LiquidPill(text: "Tổng: \(store.variants.count) biến thể (eval/base-suite-v1-variants.json)")
                LiquidPill(text: "Đã duyệt: \(approved)", dotColor: LiquidPalette.accentEmerald, tint: LiquidPalette.accentEmerald)
                LiquidPill(text: "Từ chối: \(rejected)", dotColor: LiquidPalette.accentCoral, tint: LiquidPalette.accentCoral)
                Spacer()
            }

            if store.variants.isEmpty {
                Text("Không tìm thấy file eval/base-suite-v1-variants.json trong dự án này.")
                    .foregroundColor(LiquidPalette.textMuted(scheme))
                    .padding()
                Spacer()
            } else {
                ScrollView(showsIndicators: false) {
                    LazyVStack(spacing: 8) {
                        ForEach(store.variants) { v in
                            let verdict = store.variantReviews[v.id]?.verdict
                            HStack(alignment: .top, spacing: 12) {
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack(spacing: 8) {
                                        Text(v.id)
                                            .font(.system(size: 12, weight: .bold, design: .monospaced))
                                            .foregroundColor(LiquidPalette.accentBlue)
                                        Text(v.groupTitle)
                                            .font(.system(size: 13, weight: .semibold))
                                            .foregroundColor(LiquidPalette.textPrimary(scheme))
                                        LiquidPill(text: v.kind)
                                    }
                                    if !v.samplePrompt.isEmpty {
                                        Text(v.samplePrompt)
                                            .font(.system(size: 12.5))
                                            .foregroundColor(LiquidPalette.textPrimary(scheme))
                                            .textSelection(.enabled)
                                    }
                                    Text("Độ khó: \(v.difficulty) · Hạt giống: \(v.seedTurns)")
                                        .font(.system(size: 11.5))
                                        .foregroundColor(LiquidPalette.textMuted(scheme))
                                }
                                Spacer()
                                HStack(spacing: 6) {
                                    Button("Duyệt") { store.setVariantReview(variantId: v.id, verdict: "approved") }
                                        .buttonStyle(LiquidGlassButtonStyle(prominent: verdict == "approved", tint: LiquidPalette.accentEmerald))
                                    Button("Từ chối") { store.setVariantReview(variantId: v.id, verdict: "rejected") }
                                        .buttonStyle(LiquidGlassButtonStyle(prominent: verdict == "rejected", tint: LiquidPalette.accentCoral))
                                }
                            }
                            .padding(13)
                            .liquidGlassCard(cornerRadius: 13, highlighted: verdict == "approved")
                        }
                    }
                }
            }
        }
    }

    // MARK: - Stages 2–4 & All: Split Workspace

    private var itemsPipelineWorkspace: some View {
        HStack(spacing: TweakFlags.pick("t15", CGFloat(3), 14)) {
            // Left list
            VStack(alignment: .leading, spacing: 10) {
                LiquidSearchField(placeholder: "Tìm mục cải tiến...", text: $searchText)
                mergeBar
                if stageFilteredItems.isEmpty {
                    VStack(spacing: 6) {
                        Text("Chưa có mục nào ở chặng này").font(.system(size: 13.5, weight: .semibold)).foregroundColor(LiquidPalette.textPrimary(scheme))
                        Text(isSoulProject ? "Tạo mục mới hoặc chọn lượt lỗi từ chặng 1. Xét dữ liệu." : "Bấm “Tạo mục” để giao việc cải tiến đầu tiên cho dự án.").font(.system(size: 12)).foregroundColor(LiquidPalette.textMuted(scheme)).multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView(showsIndicators: false) {
                        VStack(spacing: 8) {
                            ForEach(stageFilteredItems.filter { !$0.state.isTerminal }) { item in itemRow(item).editable("improve.ticketRow", "Dòng ticket") }
                            let resolved = stageFilteredItems.filter { $0.state.isTerminal }
                                .sorted { ($0.closedAt ?? $0.updatedAt) > ($1.closedAt ?? $1.updatedAt) }
                            if !resolved.isEmpty {
                                Button {
                                    withAnimation(.easeInOut(duration: 0.15)) { showResolved.toggle() }
                                } label: {
                                    HStack(spacing: 6) {
                                        Image(systemName: showResolved ? "chevron.down" : "chevron.right").font(.system(size: 10, weight: .bold))
                                        Text("ĐÃ GIẢI QUYẾT (\(resolved.filter { $0.state == .merged }.count))")
                                            .font(.system(size: 10.5, weight: .semibold)).tracking(0.8)
                                        if resolved.count > resolved.filter({ $0.state == .merged }).count {
                                            Text("· đã bỏ / gộp \(resolved.count - resolved.filter { $0.state == .merged }.count)")
                                                .font(.system(size: 10.5))
                                        }
                                        Spacer()
                                    }
                                    .foregroundColor(LiquidPalette.textMuted(scheme))
                                    .padding(.top, 8)
                                }
                                .buttonStyle(.plain)
                                .pointerCursor()
                                if showResolved {
                                    ForEach(resolved) { item in itemRow(item).editable("improve.ticketRow", "Dòng ticket") }
                                }
                            }
                        }
                    }
                }
            }
            .frame(width: TweakFlags.pick("t15", CGFloat(ticketListWidth), 270))

            if TweakFlags.on("t15") {
                ResizeHandle(axis: .horizontal, value: $ticketListWidth, range: 200...420)
                    .help("Kéo để đổi độ rộng danh sách ticket")
            }

            // Right detail inspector
            if let item = selectedItem {
                itemDetailInspector(item).editable("improve.ticket", "Chi tiết ticket")
            } else {
                Text("Chọn một mục để xem chi tiết quy trình.")
                    .foregroundColor(LiquidPalette.textMuted(scheme))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    /// One ticket in the list. Resolved ones (merged, dropped, merged into another) say when and why.
    @ViewBuilder
    private func itemRow(_ item: ImprovementItem) -> some View {
        let active = item.id == selectedItem?.id
        let mergeable = mergeMode && store.canMergeDraft(item)
        let issueCount = store.expectationSpec(itemId: item.id)?.issues.filter(\.active).count ?? 0
        Button {
            if mergeMode {
                guard mergeable else { return }
                if mergePicked.contains(item.id) { mergePicked.remove(item.id) } else { mergePicked.insert(item.id) }
            } else {
                selectedItemId = item.id
            }
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                if TweakFlags.on("t25") {
                    HStack(spacing: 6) {
                        if mergeMode {
                            Image(systemName: mergePicked.contains(item.id) ? "checkmark.square.fill" : "square")
                                .foregroundColor(mergeable ? LiquidPalette.accentBlue : LiquidPalette.textMuted(scheme))
                        }
                        Text("\(item.cycleLabel.uppercased()) · #\(item.id)")
                            .font(.system(size: 11, weight: .bold, design: .monospaced))
                            .foregroundColor(LiquidPalette.accentBlue)
                            .lineLimit(1).fixedSize()
                        if issueCount > 1 {
                            Text("\(issueCount) vấn đề").font(.system(size: 9.5, weight: .bold))
                                .lineLimit(1).fixedSize()
                                .foregroundColor(.white).padding(.horizontal, 5).padding(.vertical, 1)
                                .background(Capsule().fill(LiquidPalette.accentEmerald))
                        }
                        Spacer(minLength: 0)
                    }
                    Text(item.title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(LiquidPalette.textPrimary(scheme))
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 8) {
                            compactStatePill(item.state, item: item)
                            Spacer(minLength: 0)
                            ticketCostLine(item)
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            compactStatePill(item.state, item: item)
                            ticketCostLine(item)
                        }
                    }
                } else {
                    HStack {
                        if mergeMode {
                            Image(systemName: mergePicked.contains(item.id) ? "checkmark.square.fill" : "square")
                                .foregroundColor(mergeable ? LiquidPalette.accentBlue : LiquidPalette.textMuted(scheme))
                        }
                        Text("\(item.cycleLabel.uppercased()) · #\(item.id)")
                            .font(.system(size: 11, weight: .bold, design: .monospaced))
                            .foregroundColor(LiquidPalette.accentBlue)
                        if issueCount > 1 {
                            Text("\(issueCount) vấn đề").font(.system(size: 10, weight: .bold))
                                .foregroundColor(.white).padding(.horizontal, 6).padding(.vertical, 1)
                                .background(Capsule().fill(LiquidPalette.accentEmerald))
                        }
                        Spacer()
                        statePill(item.state, item: item)
                    }
                    Text(item.title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(LiquidPalette.textPrimary(scheme))
                        .lineLimit(2)
                    let cost = store.ticketCost(itemId: item.id)
                    if item.state.isTerminal {
                        Text(resolvedLine(item) + (cost > 0 ? " · \(cost.usdText)" : ""))
                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                            .foregroundColor(item.state == .merged ? LiquidPalette.accentEmerald : LiquidPalette.textMuted(scheme))
                    } else if cost > 0 {
                        Text(cost.usdText)
                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                            .foregroundColor(LiquidPalette.accentAmber)
                    }
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .liquidGlassCard(cornerRadius: 13, highlighted: mergeMode ? mergePicked.contains(item.id) : active)
            .opacity(mergeMode && !mergeable ? 0.4 : 1)
        }
        .buttonStyle(.plain)
        .pointerCursor()
        .help(mergeMode && !mergeable ? "Chỉ gộp được ticket nháp chưa có worktree và chưa đo" : "")
    }

    /// «Giải quyết 02/12 · 3 vòng» / «Đã bỏ 02/12» / «Gộp vào #9».
    private func resolvedLine(_ item: ImprovementItem) -> String {
        let f = DateFormatter()
        f.dateFormat = "dd/MM"
        let day = ISO8601DateFormatter().date(from: item.closedAt ?? item.updatedAt).map { f.string(from: $0) } ?? ""
        switch item.state {
        case .merged: return "Giải quyết \(day) · \(item.subRound + 1) vòng code"
        case .discarded: return "Đã bỏ \(day)"
        default:
            let note = ((try? store.db.listItemEvents(itemId: item.id)) ?? []).last?.note ?? ""
            return note.hasPrefix("Đã gộp vào") ? note.replacingOccurrences(of: "Đã gộp vào ticket", with: "Gộp vào") : "Đã dừng \(day)"
        }
    }

    /// «Gộp các ticket nháp»: pick drafts without a worktree, they become one ticket (the old ones are closed, not deleted).
    private var mergeBar: some View {
        let candidates = store.selectedProjectItems.filter { store.canMergeDraft($0) }
        return Group {
            if mergeMode {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Chọn các ticket nháp chưa có worktree để gộp thành một ticket nhiều vấn đề. Ticket cũ được đóng với ghi chú “đã gộp vào #…”, không xoá.")
                        .font(.system(size: 11)).foregroundColor(LiquidPalette.textMuted(scheme))
                    HStack(spacing: 8) {
                        Button {
                            store.mergeDraftItems(Array(mergePicked))
                            mergePicked = []
                            mergeMode = false
                        } label: { Label("Gộp \(mergePicked.count) ticket", systemImage: "arrow.triangle.merge") }
                            .buttonStyle(LiquidGlassButtonStyle(prominent: true, tint: LiquidPalette.accentEmerald))
                            .disabled(mergePicked.count < 2)
                        Button("Huỷ") { mergePicked = []; mergeMode = false }
                            .buttonStyle(LiquidGlassButtonStyle())
                        Spacer()
                    }
                }
                .padding(10)
                .liquidGlassCard(cornerRadius: 11, highlighted: true)
            } else if candidates.count >= 2 {
                Button {
                    stage = .all
                    mergeMode = true
                } label: { Label("Gộp các ticket nháp (\(candidates.count))", systemImage: "arrow.triangle.merge") }
                    .buttonStyle(LiquidGlassButtonStyle())
            }
        }
    }

    private func itemDetailInspector(_ item: ImprovementItem) -> some View {
        let plan = try? store.db.latestPlan(itemId: item.id)
        let card = try? store.db.latestResultCard(itemId: item.id)
        let measurements = (try? store.db.listMeasurements(itemId: item.id)) ?? []
        let gateReport = item.state == .resultReady ? store.round.gates[item.id] : nil
        let mergeBlockers = gateReport?.blockers ?? []
        let reviews = (try? store.db.listReviews(itemId: item.id)) ?? []
        let gateTest = item.title.hasPrefix(LabStore.gateTestPrefix)
        let tab = Binding<TicketTab>(get: { ticketTabs[item.id] ?? TicketTab.natural(for: item) }, set: { ticketTabs[item.id] = $0 })

        return VStack(alignment: .leading, spacing: 12) {
            ticketHeader(item)
            if gateTest {
                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 14) {
                        MeasurementResultsPanel(item: item, measurements: measurements)
                        if !measurements.isEmpty || store.reportRunning.contains(item.id) {
                            MeasurementReportSection(item: item, measurements: measurements)
                        }
                        ItemHistoryView(events: (try? store.db.listItemEvents(itemId: item.id)) ?? [], jobs: store.jobsByItem[item.id] ?? [],
                                        measurements: measurements, gateTest: true)
                    }
                }
            } else {
                // A long decision (test plan + review findings) must not push the page out of the window: it scrolls
                // inside a box of at most ~45% of the inspector; a short one keeps its own height.
                // A long decision (test plan + review findings) must stay flexible: when it is taller than its cap it
                // scrolls inside the box, otherwise the page's minimum height exceeds the window and AppKit pushes the
                // whole window content up. A short one keeps its own height. (No GeometryReader here: it loops with
                // the window's layout and crashes.)
                if TweakFlags.on("t15") {
                    // One cap the owner drags: a shorter box keeps its own height, a taller one scrolls at the cap.
                    CappedHeight(maxHeight: CGFloat(decisionHeight)) {
                        ViewThatFits(in: .vertical) {
                            decisionPanel(item: item, plan: plan, card: card, reviews: reviews, mergeBlockers: mergeBlockers)
                            ScrollView(showsIndicators: true) {
                                decisionPanel(item: item, plan: plan, card: card, reviews: reviews, mergeBlockers: mergeBlockers)
                            }
                        }
                    }
                    .layoutPriority(1)
                    .background(GeometryReader { geo in
                        Color.clear
                            .onAppear { decisionShown = geo.size.height }
                            .onChange(of: geo.size.height) { decisionShown = $0 }
                    })
                    ResizeHandle(axis: .vertical, value: $decisionHeight, range: 100...600, shown: decisionShown)
                        .help("Kéo để đổi chiều cao ô “Sếp cần quyết”")
                } else {
                ViewThatFits(in: .vertical) {
                    decisionPanel(item: item, plan: plan, card: card, reviews: reviews, mergeBlockers: mergeBlockers)
                    // Smaller boxes on smaller windows.
                    decisionScroll(item: item, plan: plan, card: card, reviews: reviews, mergeBlockers: mergeBlockers, height: 380)
                    decisionScroll(item: item, plan: plan, card: card, reviews: reviews, mergeBlockers: mergeBlockers, height: 240)
                    decisionScroll(item: item, plan: plan, card: card, reviews: reviews, mergeBlockers: mergeBlockers, height: 150)
                }
                }
                TicketTabBar(selection: tab, badges: tabBadges(item: item, card: card, reviews: reviews, mergeBlockers: mergeBlockers))
                ScrollViewReader { proxy in
                    ScrollView(showsIndicators: false) {
                        VStack(alignment: .leading, spacing: 14) {
                            switch tab.wrappedValue {
                            case .overview: overviewTab(item: item, plan: plan)
                            case .codeReview: codeReviewTab(item: item, plan: plan, card: card, reviews: reviews)
                            case .diff: diffTab(item: item, card: card)
                            case .measure: measureTab(item: item, card: card, measurements: measurements)
                            case .history:
                                ItemHistoryView(events: (try? store.db.listItemEvents(itemId: item.id)) ?? [], jobs: store.jobsByItem[item.id] ?? [],
                                                measurements: measurements, gateTest: false)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .onChange(of: t11ScrollTick) { _ in
                        // One beat later so the tab (and a just-opened round) is built before scrolling.
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                            withAnimation(.easeInOut(duration: 0.3)) { proxy.scrollTo("t11-findings", anchor: .top) }
                        }
                    }
                }
            }
        }
    }

    private func ticketHeader(_ item: ImprovementItem) -> some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 6) {
                if TweakFlags.on("t25") {
                    HStack(spacing: 6) {
                        compactBadge("\(item.cycleLabel) · #\(item.id)", tint: LiquidPalette.accentBlue, filled: true)
                        compactStatePill(item.state, item: item)
                        if item.worktreePath != nil {
                            compactBadge(item.codeRoundLabel, tint: LiquidPalette.accentBlue)
                                .help("Mỗi lần code → review là một vòng của ticket")
                        }
                        if let branch = item.branch {
                            Text(branch).font(.system(size: 10.5, design: .monospaced)).foregroundColor(LiquidPalette.textMuted(scheme)).lineLimit(1)
                        }
                    }
                } else {
                    HStack(spacing: 8) {
                        LiquidPill(text: "\(item.cycleLabel) · #\(item.id)", tint: LiquidPalette.accentBlue, filled: true)
                        statePill(item.state, item: item)
                        if item.worktreePath != nil {
                            LiquidPill(text: item.codeRoundLabel, tint: LiquidPalette.accentBlue)
                                .help("Mỗi lần code → review là một vòng của ticket")
                        }
                        if let branch = item.branch {
                            Text(branch).font(.system(size: 11, design: .monospaced)).foregroundColor(LiquidPalette.textMuted(scheme)).lineLimit(1)
                        }
                    }
                }
                Text(item.title)
                    .font(.system(size: TweakFlags.pick("t15", 16, 21), weight: .bold))
                    .foregroundColor(LiquidPalette.textPrimary(scheme))
                    .lineLimit(TweakFlags.on("t15") ? 1 : nil)
                    .help(TweakFlags.pick("t15", item.title, ""))
            }
            Spacer()
            HStack(spacing: 6) {
                let cost = store.ticketCost(itemId: item.id)
                if cost > 0 {
                    LiquidPill(text: "Chi phí \(cost.usdText)", dotColor: LiquidPalette.accentAmber, tint: LiquidPalette.accentAmber)
                        .help("Gọi AI và đo trên model thật của riêng ticket này (chi tiết: tab Lịch sử → Model & chi phí)")
                }
                if let wt = item.worktreePath {
                    Button("VS Code") { GitInspector.openInVSCode(path: wt) }.buttonStyle(LiquidGlassButtonStyle())
                    Button("Terminal") { GitInspector.openInTerminal(path: wt) }.buttonStyle(LiquidGlassButtonStyle())
                }
                Button {
                    deletingItem = item
                } label: {
                    Image(systemName: "trash")
                }
                .buttonStyle(LiquidGlassButtonStyle(tint: LiquidPalette.accentCoral))
                .help("Xoá ticket (hỏi lại trước khi xoá)")
                .disabled(item.state.isActive && store.isRunningSomething)
            }
        }
    }

    private func decisionScroll(item: ImprovementItem, plan: PlanRecord?, card: ResultCard?, reviews: [ReviewRecord], mergeBlockers: [String], height: CGFloat) -> some View {
        ScrollView(showsIndicators: true) {
            decisionPanel(item: item, plan: plan, card: card, reviews: reviews, mergeBlockers: mergeBlockers)
        }
        .frame(height: height)
    }

    private func ownerNoteBinding(_ itemId: Int64) -> Binding<String> {
        Binding(get: { store.ownerNote(itemId) }, set: { store.setOwnerNote(itemId, $0) })
    }

    /// Always on top: only what waits for the owner now.
    private func decisionPanel(item: ImprovementItem, plan: PlanRecord?, card: ResultCard?, reviews: [ReviewRecord], mergeBlockers: [String]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("SẾP CẦN QUYẾT").font(.system(size: 10.5, weight: .semibold)).tracking(0.8).foregroundColor(LiquidPalette.textMuted(scheme))
                Spacer()
                if item.state.isActive {
                    ProgressView().controlSize(.small)
                    Text(item.state.label).font(.system(size: 11.5)).foregroundColor(LiquidPalette.textMuted(scheme))
                }
            }

            if item.state == .planReady {
                OwnerNoteBox(
                    title: "SẾP DẶN THÊM",
                    placeholder: "Ghi điều sếp muốn: chỉnh kế hoạch (bỏ phần X, thêm kiểm Y…) hoặc lệnh cho worker khi code. “Chỉnh kế hoạch” → AI sửa kế hoạch theo lời sếp (có xem gói gửi đi). “Duyệt” → lời sếp đi cùng lệnh code.",
                    text: ownerNoteBinding(item.id), height: 78
                )
            }

            if item.state == .draft || item.state == .failed || item.state == .planReady {
                HStack(spacing: 10) {
                    Button {
                        showPlanRoom = true
                    } label: {
                        Label(plan == nil ? "Phân tích & lập kế hoạch"
                              : (item.state == .planReady && !store.ownerNote(item.id).isEmpty ? "Chỉnh kế hoạch theo lời sếp" : "Lập lại kế hoạch"),
                              systemImage: "sparkles")
                    }
                    .buttonStyle(LiquidGlassButtonStyle(prominent: item.state != .planReady))
                    .disabled(store.isBusy || store.isStopped)

                    if item.state == .planReady, let plan {
                        Button {
                            selectedItemId = item.id   // stays in front when it moves to step 3
                            store.approvePlan(item: item, plan: plan)
                        } label: {
                            Label(store.ownerNote(item.id).isEmpty ? "Duyệt kế hoạch v\(plan.version)" : "Duyệt v\(plan.version) kèm lời sếp", systemImage: "checkmark.seal.fill")
                        }
                        .buttonStyle(LiquidGlassButtonStyle(prominent: true, tint: LiquidPalette.accentEmerald))
                        Text("Kế hoạch ở tab Tổng quan.").font(.system(size: 11.5)).foregroundColor(LiquidPalette.textMuted(scheme))
                    }
                    Spacer()
                }
            }

            if item.state == .planApproved, let plan {
                OwnerNoteBox(
                    title: "LỆNH THÊM CHO WORKER (ĐI CÙNG KẾ HOẠCH ĐÃ DUYỆT)",
                    placeholder: "Không bắt buộc. Vd: làm phần A trước, chưa đụng B; giữ nguyên tên hàm cũ; chạy thêm test C. Worker làm đúng kế hoạch và theo lời sếp (không vượt đường dẫn cấm).",
                    text: ownerNoteBinding(item.id), height: 78
                )
                // The button keeps its label on one line; when the row is too narrow it drops under the pickers.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) {
                        inlineCodeModelPickers
                        runCodeRound1Button(item: item, plan: plan)
                        Spacer(minLength: 0)
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        inlineCodeModelPickers
                        runCodeRound1Button(item: item, plan: plan)
                    }
                }
            }

            if let step = store.pipelineStep[item.id] {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(step).font(.system(size: 12.5, weight: .semibold)).foregroundColor(LiquidPalette.accentBlue)
                    if store.round.running, store.round.runningItemId == item.id, !store.round.progressText.isEmpty {
                        Text(store.round.progressText).font(.system(size: 11.5)).foregroundColor(LiquidPalette.textMuted(scheme)).lineLimit(1)
                    }
                    Spacer()
                }
            }

            // Real-model testing is a Soul thing. Another project only sees a plan approved earlier, at any open step (also while
            // its plan waits for approval again), so it can still be withdrawn; once withdrawn the section is gone.
            if !item.state.isTerminal, plan != nil,
               isSoulProject ? [.planApproved, .working, .measuring, .resultReady, .failed].contains(item.state)
                             : store.testPlan(itemId: item.id) != nil {
                testPlanSection(item: item)
            }

            if item.state == .resultReady, let card {
                codeReviewLoop(item: item, card: card, reviews: reviews, mergeBlockers: mergeBlockers)
            }

            if item.state == .failed, item.worktreePath != nil {
                HStack(spacing: 8) {
                    Button { store.recheckResult(item: item) } label: { Label("Kiểm lại kết quả", systemImage: "arrow.clockwise") }
                        .buttonStyle(LiquidGlassButtonStyle(prominent: true))
                        .disabled(store.isBusy)
                        .help("Không gọi AI: commit phần worker đã sửa trong worktree, kiểm diff và lập lại thẻ kết quả")
                    Text("Worker dừng giữa chừng nhưng có thể đã sửa file.").font(.system(size: 12)).foregroundColor(LiquidPalette.textMuted(scheme))
                    Spacer()
                }
            }

            if item.state.isActive {
                Text(item.state == .planning ? "AI đang lập kế hoạch." : "\(item.codeRoundLabel) đang chạy: xong thì review tự chạy, kết quả ở tab Code & Review.")
                    .font(.system(size: 12.5)).foregroundColor(LiquidPalette.textSecondary(scheme))
            }

            if item.state.isTerminal {
                Text(resolvedLine(item)).font(.system(size: 12.5, weight: .semibold))
                    .foregroundColor(item.state == .merged ? LiquidPalette.accentEmerald : LiquidPalette.textMuted(scheme))
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .liquidGlassCard(cornerRadius: 14, highlighted: item.state.needsOwnerAttention)
    }

    /// Where something waits: findings to fix, files changed, gates not green.
    private func tabBadges(item: ImprovementItem, card: ResultCard?, reviews: [ReviewRecord], mergeBlockers: [String]) -> [TicketTab: (text: String, alert: Bool)] {
        var out: [TicketTab: (text: String, alert: Bool)] = [:]
        let issues = store.expectationSpec(itemId: item.id)?.issues.filter(\.active).count ?? 0
        if issues > 1 { out[.overview] = ("\(issues) vấn đề", false) }
        if let r = reviews.last, r.subRound == item.subRound {
            let open = RoundLedger(db: store.db).findings(itemId: item.id).filter { $0.reviewId == r.id && $0.disposition == .open }.count
            if open > 0 { out[.codeReview] = ("\(open) ý", r.verdict != "accept") }
        } else if item.state == .resultReady {
            out[.codeReview] = ("chưa review", true)
        }
        if let card, card.diffStat != "(không có thay đổi)" {
            let files = PatchFile.split((try? String(contentsOfFile: card.patchPath, encoding: .utf8)) ?? "").count
            if files > 0 { out[.diff] = ("\(files) file", false) }
        }
        if !mergeBlockers.isEmpty { out[.measure] = ("\(mergeBlockers.count) chưa xanh", true) }
        return out
    }

    // MARK: Tabs

    @ViewBuilder
    private func overviewTab(item: ImprovementItem, plan: PlanRecord?) -> some View {
        let spec = store.expectationSpec(itemId: item.id)
        if !item.summary.isEmpty, (spec?.issues.count ?? 0) < 2 {
            VStack(alignment: .leading, spacing: 5) {
                Text("MÔ TẢ").font(.system(size: 10.5, weight: .semibold)).tracking(0.8).foregroundColor(LiquidPalette.textMuted(scheme))
                MarkdownDocument(item.summary)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .liquidGlassCard(cornerRadius: 14)
        }
        if let spec, spec.issues.count > 1 {
            ExpectationPanel(item: item, spec: spec, measurements: (try? store.db.listMeasurements(itemId: item.id)) ?? [], part: .issues)
        }
        if let plan {
            let open = item.state == .planReady || showPlanCard.contains(item.id)
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("THẺ KẾ HOẠCH v\(plan.version) (\(plan.mode.label.uppercased()))")
                        .font(.system(size: 10.5, weight: .semibold)).tracking(0.8).foregroundColor(LiquidPalette.textMuted(scheme))
                    Spacer()
                    if item.state != .planReady {
                        Button(open ? "Thu gọn" : "Xem kế hoạch") {
                            if open { showPlanCard.remove(item.id) } else { showPlanCard.insert(item.id) }
                        }
                        .buttonStyle(LiquidGlassButtonStyle())
                    }
                }
                if open { MarkdownDocument(plan.cardText) }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .liquidGlassCard(cornerRadius: 14)
        }
        let evidence = (try? store.db.listEvidence(itemId: item.id)) ?? []
        if !evidence.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text("BẰNG CHỨNG ĐÍNH KÈM (\(evidence.count))")
                    .font(.system(size: 10.5, weight: .semibold)).tracking(0.8).foregroundColor(LiquidPalette.textMuted(scheme))
                ForEach(evidence) { ev in
                    Text("[\(ev.ref)] \(ev.snapshotText)").font(.system(size: 12)).foregroundColor(LiquidPalette.textSecondary(scheme)).textSelection(.enabled)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .liquidGlassCard(cornerRadius: 14)
        }
    }

    /// One block per round, newest first and open: what the coder reported, then what the reviewer said and how each point was handled.
    @ViewBuilder
    private func codeReviewTab(item: ImprovementItem, plan: PlanRecord?, card: ResultCard?, reviews: [ReviewRecord]) -> some View {
        let reports = WorkerReports.all(db: store.db, itemId: item.id)
        if let card, item.state == .resultReady {
            VStack(alignment: .leading, spacing: 8) {
                reviewSection(item: item, plan: plan, card: card, latestReview: nil, reviewIsStale: false, reviewCount: reviews.count)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .liquidGlassCard(cornerRadius: 12)
        }
        if reports.isEmpty && reviews.isEmpty {
            Text(item.worktreePath == nil ? "Chưa code: duyệt kế hoạch rồi ra lệnh code vòng 1." : "Chưa có báo cáo của vòng nào.")
                .font(.system(size: 12.5)).foregroundColor(LiquidPalette.textMuted(scheme))
        }
        let rounds = Array(Set(reports.map(\.subRound) + reviews.map(\.subRound) + (item.worktreePath != nil ? [item.subRound] : []))).sorted(by: >)
        let trail = RoundTrailCache.shared.trail(item: item, project: store.selectedProject, db: store.db)
        if trail.loading {
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text("Đang đọc diff từng vòng từ git…").font(.system(size: 12)).foregroundColor(LiquidPalette.textMuted(scheme))
            }
        }
        ForEach(rounds, id: \.self) { sub in
            let open = sub == rounds.first || openRounds.contains(sub)
            let roundReviews = reviews.filter { $0.subRound == sub }
            let report = reports.last { $0.subRound == sub }
            let tr = trail.round(sub)
            VStack(alignment: .leading, spacing: 10) {
                Button {
                    if sub != rounds.first { if openRounds.contains(sub) { openRounds.remove(sub) } else { openRounds.insert(sub) } }
                } label: {
                    HStack(spacing: 8) {
                        if sub != rounds.first { Image(systemName: open ? "chevron.down" : "chevron.right").font(.system(size: 10, weight: .bold)) }
                        Text("VÒNG \(sub + 1)").font(.system(size: 12, weight: .heavy, design: .rounded)).foregroundColor(LiquidPalette.accentBlue)
                        if let report { Text("code: \(report.by)").font(.system(size: 11.5)).foregroundColor(LiquidPalette.textMuted(scheme)) }
                        if let r = roundReviews.last {
                            Text("review: \(verdictText(r.verdict))").font(.system(size: 11.5, weight: .semibold)).foregroundColor(reviewVerdictColor(r.verdict))
                        }
                        if let summary = tr?.pointsSummary {
                            Text("· \(summary)").font(.system(size: 11.5, weight: .semibold)).foregroundColor(LiquidPalette.textSecondary(scheme))
                        }
                        Spacer()
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                if open, let tr {
                    roundChanges(item: item, tr)
                }
                if open {
                    // What the lab checked comes first: the coder cannot build or commit, and its report opening with
                    // «chưa build, chưa commit» read as an alarm right above a green build.
                    let tests = store.roundTestLines(item: item, commit: report?.commit)
                    if !tests.isEmpty {
                        Text("TEST VÒNG \(sub + 1) · \(report?.commit ?? "")").font(.system(size: 10, weight: .semibold)).tracking(0.6).foregroundColor(LiquidPalette.textMuted(scheme))
                        ForEach(Array(tests.enumerated()), id: \.offset) { _, l in
                            HStack(spacing: 5) {
                                Image(systemName: l.ok == true ? "checkmark.circle.fill" : (l.ok == false ? "xmark.circle.fill" : "minus.circle"))
                                    .font(.system(size: 11))
                                    .foregroundColor(l.ok == true ? LiquidPalette.accentEmerald : (l.ok == false ? LiquidPalette.accentCoral : LiquidPalette.textMuted(scheme)))
                                Text(l.text).font(.system(size: 12))
                            }
                        }
                    }
                    if let report {
                        if !tests.isEmpty { Divider().overlay(Color.white.opacity(0.08)) }
                        Text("BÁO CÁO CỦA NGƯỜI CODE · \(StateTimelineView.timeText(report.at))").font(.system(size: 10, weight: .semibold)).tracking(0.6).foregroundColor(LiquidPalette.textMuted(scheme))
                        MarkdownDocument(report.text, baseSize: 12.5)
                    }
                    ForEach(roundReviews) { r in
                        Divider().overlay(Color.white.opacity(0.08))
                        HStack(spacing: 8) {
                            Text("REVIEW · \(r.provider)/\(r.model) · \(r.commit)").font(.system(size: 10, weight: .semibold)).tracking(0.6).foregroundColor(LiquidPalette.textMuted(scheme))
                            LiquidPill(text: verdictText(r.verdict), tint: reviewVerdictColor(r.verdict), filled: true)
                            Spacer()
                        }
                        if let summary = tr?.findingsSummary, r.id == tr?.review?.id {
                            Text("Review vòng \(sub + 1): \(summary)").font(.system(size: 12, weight: .semibold)).foregroundColor(LiquidPalette.textSecondary(scheme))
                        }
                        if r.id == reviews.last?.id {
                            FindingsPanel(round: store.round, item: item, latestReviewId: r.id, reviews: reviews)
                                .id("t11-findings")
                                .overlay(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .stroke(LiquidPalette.accentBlue, lineWidth: 2)
                                        .opacity(t11FindingsFlash ? 1 : 0)
                                        .animation(.easeInOut(duration: 0.25), value: t11FindingsFlash)
                                        .allowsHitTesting(false)
                                )
                        } else if r.id == tr?.review?.id, let tr {
                            olderFindings(item: item, tr, next: trail.round(sub + 1), reviews: reviews)
                        }
                        DisclosureGroup("Toàn văn review") {
                            MarkdownDocument(r.text, baseSize: 12.5).padding(.top, 6)
                        }
                        .font(.system(size: 12, weight: .semibold))
                    }
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .liquidGlassCard(cornerRadius: 14, highlighted: sub == rounds.first)
        }
    }

    /// Top of a round card: what the round changed against the round before, and the earlier points it was fixing.
    private func roundChanges(item: ImprovementItem, _ r: RoundTrailRound) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(r.sub == 0 ? "THAY ĐỔI VÒNG 1" : "VÒNG \(r.sub + 1) ĐỔI THÊM SO VỚI VÒNG \(r.sub)")
                    .font(.system(size: 10, weight: .semibold)).tracking(0.6).foregroundColor(LiquidPalette.textMuted(scheme))
                if let files = r.files {
                    Text("\(files.count) file").font(.system(size: 11.5, weight: .semibold))
                    Text("+\(r.added)").font(.system(size: 11, weight: .bold, design: .monospaced)).foregroundColor(LiquidPalette.accentEmerald)
                    Text("−\(r.removed)").font(.system(size: 11, weight: .bold, design: .monospaced)).foregroundColor(LiquidPalette.accentCoral)
                    Button("Xem diff vòng này →") { openRoundDiff(item: item, sub: r.sub, file: nil) }
                        .buttonStyle(.plain).font(.system(size: 11.5, weight: .semibold)).foregroundColor(LiquidPalette.accentBlue).pointerCursor()
                } else {
                    Text("lab không đọc được commit của vòng này").font(.system(size: 11.5)).foregroundColor(LiquidPalette.textMuted(scheme))
                }
                Spacer()
            }
            if !r.points.isEmpty {
                let guessOnly = r.points.allSatisfy { $0.outcome?.source == .guess || $0.outcome == nil }
                Text("SỬA THEO REVIEW VÒNG \(r.sub)\(guessOnly ? " · đoán theo file (vòng này chưa có người chấm)" : "")")
                    .font(.system(size: 10, weight: .semibold)).tracking(0.6).foregroundColor(LiquidPalette.textMuted(scheme))
                ForEach(r.points) { p in pointRow(item: item, round: r, p) }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(LiquidPalette.accentBlue.opacity(0.05)))
    }

    /// An earlier round's review, one line per point: new or carried over, and what the next round did with it.
    private func olderFindings(item: ImprovementItem, _ r: RoundTrailRound, next: RoundTrailRound?, reviews: [ReviewRecord]) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            ForEach(r.findings) { f in
                let fate = next?.points.first { $0.finding.id == f.id }
                HStack(alignment: .top, spacing: 8) {
                    Text("ý \(f.index)").font(.system(size: 11, weight: .bold, design: .monospaced)).foregroundColor(LiquidPalette.textMuted(scheme))
                    VStack(alignment: .leading, spacing: 2) {
                        MarkdownText(f.headline).font(.system(size: 12.5)).foregroundColor(LiquidPalette.textPrimary(scheme))
                            .strikethrough(f.disposition == .rejected).fixedSize(horizontal: false, vertical: true)
                        if let cont = continuationText(f, reviews: reviews) {
                            Text(cont).font(.system(size: 11)).foregroundColor(LiquidPalette.accentAmber)
                        }
                    }
                    Spacer(minLength: 6)
                    if f.disposition == .rejected {
                        Text("bỏ qua").font(.system(size: 11.5, weight: .semibold)).foregroundColor(LiquidPalette.textMuted(scheme)).help(f.reason)
                    } else if let fate, let next {
                        Button { openRoundDiff(item: item, sub: next.sub, file: RoundHistory.matchFile(f.location, in: next.files?.map(\.path) ?? [])) } label: {
                            FollowUpBadge(outcome: fate.outcome)
                        }
                        .buttonStyle(.plain).pointerCursor()
                        .help("Vòng \(next.sub + 1): \(fate.outcome?.source.label ?? "chưa rõ") — bấm để mở diff")
                    }
                }
            }
        }
    }

    /// «nối tiếp ý 3 vòng 1» for a point the reviewer marked as what is left of an earlier one.
    private func continuationText(_ f: ReviewFinding, reviews: [ReviewRecord]) -> String? {
        guard !f.continues.isEmpty else { return nil }
        let parts = f.continues.split(separator: "#")
        guard parts.count == 2, let rid = Int64(parts[0]) else { return "nối tiếp ý cũ \(f.continues)" }
        let sub = reviews.first { $0.id == rid }?.subRound
        return "nối tiếp ý \(parts[1])\(sub.map { " vòng \($0 + 1)" } ?? "")"
    }

    private func verdictText(_ v: String) -> String {
        switch v {
        case "accept": return "ưng"
        case "reject": return "bác"
        case "revise": return "chưa ưng"
        default: return "không rõ"
        }
    }

    /// Files changed, one at a time; the checks the lab ran on them.
    @ViewBuilder
    private func diffTab(item: ImprovementItem, card: ResultCard?) -> some View {
        if let card {
            let files = PatchFile.split((try? String(contentsOfFile: card.patchPath, encoding: .utf8)) ?? "")
            VStack(alignment: .leading, spacing: 8) {
                Text("KIỂM TRA CỦA LAB").font(.system(size: 10.5, weight: .semibold)).tracking(0.8).foregroundColor(LiquidPalette.textMuted(scheme))
                if !card.reasons.isEmpty {
                    Text(card.reasons).font(.system(size: 12.5, weight: .semibold)).foregroundColor(LiquidPalette.accentCoral)
                }
                Text(card.verifySummary).font(.system(size: 12, design: .monospaced)).foregroundColor(LiquidPalette.textSecondary(scheme)).textSelection(.enabled)
                if item.kind == .eval {
                    Text("Mục loại Đánh giá: bản vá được sửa eval/ và scripts/eval (Q33), nên bộ đo “sau” có thể khác bộ đo “trước”. Đọc kỹ diff của bộ đo trước khi Merge.")
                        .font(.system(size: 12)).foregroundColor(LiquidPalette.accentAmber)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .liquidGlassCard(cornerRadius: 14)

            if let shotsDir = ShotsGallery.dir(forPatch: card.patchPath) {
                ShotsGallery(dir: shotsDir, projectId: item.projectId, itemId: item.id)
            }

            let trail = RoundTrailCache.shared.trail(item: item, project: store.selectedProject, db: store.db)
            let picked = diffRound[item.id].flatMap { trail.round($0) }
            if trail.rounds.count > 1 {
                roundPicker(item: item, trail: trail, totalFiles: files, picked: picked?.sub)
            }
            if let r = picked {
                roundDiffHeader(item: item, r)
                if let rf = r.files, !rf.isEmpty {
                    PatchDiffView(files: rf, selection: Binding(get: { diffFile[item.id] }, set: { diffFile[item.id] = $0 }),
                                  tags: Dictionary(uniqueKeysWithValues: rf.compactMap { f in r.tag(for: f.path).map { (f.path, $0) } }),
                                  robust: TweakFlags.on("t18"))
                } else {
                    Text(r.files == nil ? "Lab không đọc được commit cuối của vòng này (nhánh đã xoá, hoặc vòng cũ chưa ghi commit)." : "Vòng này không đổi file nào.")
                        .font(.system(size: 12.5)).foregroundColor(LiquidPalette.textMuted(scheme))
                }
            } else if files.isEmpty {
                Text("Chưa có thay đổi nào so với điểm tách nhánh.").font(.system(size: 12.5)).foregroundColor(LiquidPalette.textMuted(scheme))
            } else {
                PatchDiffView(files: files, selection: Binding(get: { diffFile[item.id] }, set: { diffFile[item.id] = $0 }),
                              robust: TweakFlags.on("t18"))
            }
        } else {
            Text("Chưa có thay đổi: ticket chưa code.").font(.system(size: 12.5)).foregroundColor(LiquidPalette.textMuted(scheme))
        }
    }

    /// «Tổng (so với main)» | «Vòng 1» | «Vòng 2 · so với vòng 1»…, each with its +/− counts.
    private func roundPicker(item: ImprovementItem, trail: RoundTrail, totalFiles: [PatchFile], picked: Int?) -> some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: TweakFlags.on("t22")) {
                HStack(spacing: 6) {
                    roundChip("Tổng (so với \(store.selectedProject?.defaultBranch ?? "main"))",
                              added: totalFiles.reduce(0) { $0 + $1.added }, removed: totalFiles.reduce(0) { $0 + $1.removed }, on: picked == nil) {
                        diffRound[item.id] = nil
                        centerRoundChip(proxy, -1)
                    }
                    .id(-1)
                    ForEach(trail.rounds) { r in
                        roundChip(r.sub == 0 ? "Vòng 1" : "Vòng \(r.sub + 1) · so với vòng \(r.sub)", added: r.added, removed: r.removed, on: picked == r.sub,
                                  missing: r.files == nil) {
                            diffRound[item.id] = r.sub
                            centerRoundChip(proxy, r.sub)
                        }
                        .id(r.sub)
                    }
                }
            }
        }
    }

    /// Scrolls the round strip so the clicked chip sits in the middle (the first chips stay put: the strip can't scroll past its start).
    private func centerRoundChip(_ proxy: ScrollViewProxy, _ id: Int) {
        guard TweakFlags.on("t22") else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            withAnimation(.easeInOut(duration: 0.25)) { proxy.scrollTo(id, anchor: .center) }
        }
    }

    private func roundChip(_ title: String, added: Int, removed: Int, on: Bool, missing: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Text(title).font(.system(size: 12, weight: on ? .bold : .medium))
                if !missing {
                    Text("+\(added)").font(.system(size: 10.5, weight: .bold, design: .monospaced)).foregroundColor(on ? .white : LiquidPalette.accentEmerald)
                    Text("−\(removed)").font(.system(size: 10.5, weight: .bold, design: .monospaced)).foregroundColor(on ? .white : LiquidPalette.accentCoral)
                }
            }
            .padding(.horizontal, 11).padding(.vertical, 5)
            .foregroundColor(on ? .white : LiquidPalette.textSecondary(scheme))
            .background(Capsule().fill(on ? LiquidPalette.accentBlue : LiquidPalette.textMuted(scheme).opacity(0.12)))
        }
        .buttonStyle(.plain)
        .pointerCursor()
    }

    /// What the chosen round changed, between which commits, and which review points it was fixing.
    private func roundDiffHeader(item: ImprovementItem, _ r: RoundTrailRound) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(r.sub == 0 ? "VÒNG 1 SO VỚI ĐIỂM TÁCH NHÁNH" : "VÒNG \(r.sub + 1) ĐỔI THÊM SO VỚI VÒNG \(r.sub)")
                    .font(.system(size: 10.5, weight: .semibold)).tracking(0.8).foregroundColor(LiquidPalette.textMuted(scheme))
                Text("\(r.files?.count ?? 0) file · \(String(r.span.from.prefix(8))) → \(String((r.span.to ?? "?").prefix(8)))")
                    .font(.system(size: 11, design: .monospaced)).foregroundColor(LiquidPalette.textMuted(scheme))
                Spacer()
            }
            if r.sub > 0, let files = r.files, !files.isEmpty {
                let cont = files.filter { r.earlierFiles.contains($0.path) }.count
                Text("\(cont) file sửa tiếp (vòng trước đã đụng) · \(files.count - cont) file mới đụng")
                    .font(.system(size: 12)).foregroundColor(LiquidPalette.textSecondary(scheme))
            }
            if let summary = r.pointsSummary {
                Text("Sửa theo review vòng \(r.sub): \(summary)").font(.system(size: 12, weight: .semibold)).foregroundColor(LiquidPalette.textPrimary(scheme))
                ForEach(r.points) { p in pointRow(item: item, round: r, p) }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .liquidGlassCard(cornerRadius: 12)
    }

    /// One earlier review point and what became of it; the file link opens that round's diff at that file.
    private func pointRow(item: ImprovementItem, round r: RoundTrailRound, _ p: RoundTrailRound.Point) -> some View {
        let file = p.outcome?.status == .touched ? p.outcome?.note : RoundHistory.matchFile(p.finding.location, in: r.files?.map(\.path) ?? [])
        return HStack(alignment: .top, spacing: 8) {
            FollowUpBadge(outcome: p.outcome).frame(width: 118, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text("ý \(p.finding.index)").font(.system(size: 11, weight: .bold, design: .monospaced)).foregroundColor(LiquidPalette.textMuted(scheme))
                    MarkdownText(p.finding.headline).font(.system(size: 12.5, weight: .medium))
                        .foregroundColor(LiquidPalette.textPrimary(scheme)).fixedSize(horizontal: false, vertical: true)
                }
                if let o = p.outcome, o.source != .guess {
                    let note = o.source == .guess ? "" : o.note
                    Text("\(o.source.label)\(note.isEmpty ? "" : ": \(note)")")
                        .font(.system(size: 11.5)).foregroundColor(LiquidPalette.textSecondary(scheme)).fixedSize(horizontal: false, vertical: true)
                    if let c = o.claim {
                        Text("người code tự báo: \(c.status.label)\(c.note.isEmpty ? "" : " — \(c.note)")")
                            .font(.system(size: 11)).foregroundColor(LiquidPalette.textMuted(scheme)).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            Spacer(minLength: 6)
            if let file {
                Button { openRoundDiff(item: item, sub: r.sub, file: file) } label: {
                    Text((file as NSString).lastPathComponent).font(.system(size: 11, design: .monospaced)).underline()
                }
                .buttonStyle(.plain).foregroundColor(LiquidPalette.accentBlue).pointerCursor()
                .help("Mở diff vòng \(r.sub + 1) ở file này")
            }
        }
    }

    private func openRoundDiff(item: ImprovementItem, sub: Int, file: String?) {
        diffRound[item.id] = sub
        if let file { diffFile[item.id] = file }
        ticketTabs[item.id] = .diff
    }

    /// Measurements before / after, the expectation re-test, the report, and every Merge gate.
    @ViewBuilder
    private func measureTab(item: ImprovementItem, card: ResultCard?, measurements: [BaseSuiteRun]) -> some View {
        if item.state == .resultReady {
            GatePanel(round: store.round, item: item)
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .liquidGlassCard(cornerRadius: 14)
        }
        if card != nil, store.selectedProject?.hasEvolutionPlugin == true {
            VStack(alignment: .leading, spacing: 10) {
                MeasurePanel(round: store.round, item: item)
                ForEach(BaseSuiteComparator.compareBySuite(measurements)) { cmp in
                    suiteComparisonTable(cmp)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .liquidGlassCard(cornerRadius: 14)
        }
        if let spec = store.expectationSpec(itemId: item.id), !spec.activeTests.isEmpty {
            ExpectationPanel(item: item, spec: spec, measurements: measurements, part: .tests)
        }
        if !measurements.isEmpty {
            MeasurementReportSection(item: item, measurements: measurements)
        }
        if card == nil, measurements.isEmpty {
            Text("Chưa đo: đo trước / sau và các cửa Merge hiện ở đây sau khi code.").font(.system(size: 12.5)).foregroundColor(LiquidPalette.textMuted(scheme))
        }
    }

    @ViewBuilder
    private func suiteComparisonTable(_ cmp: SuiteComparison) -> some View {
        Divider().overlay(Color.white.opacity(0.08))
        Text("\(cmp.suite.uppercased()) · TRƯỚC → SAU (N6)")
            .font(.system(size: 10.5, weight: .semibold)).tracking(0.7).foregroundColor(LiquidPalette.textMuted(scheme))
        HStack(spacing: 10) {
            LiquidPill(text: cmp.before.map { "Trước: \($0.score)/\($0.total) · \($0.commit)" } ?? "Trước: chưa đo")
                .fixedSize()
            LiquidPill(
                text: cmp.after.map { "Sau: \($0.score)/\($0.total) · \($0.commit)" } ?? "Sau: chưa đo",
                dotColor: cmp.after == nil ? nil : (cmp.regressedCount > 0 ? LiquidPalette.accentCoral : LiquidPalette.accentEmerald)
            )
            if cmp.improvedCount > 0 {
                LiquidPill(text: "▲ +\(cmp.improvedCount)", tint: LiquidPalette.accentEmerald, filled: true)
            }
            if cmp.regressedCount > 0 {
                LiquidPill(text: "▼ -\(cmp.regressedCount) TỤT", tint: LiquidPalette.accentCoral, filled: true)
            }
            if cmp.missingCount > 0 {
                LiquidPill(text: "\(cmp.missingCount) ca không còn ở lượt sau", tint: LiquidPalette.accentAmber, filled: true)
            }
            if cmp.flakyRegressedCount > 0 {
                LiquidPill(text: "\(cmp.flakyRegressedCount) ca dao động tụt (chưa kết luận)", tint: LiquidPalette.accentAmber, filled: true)
            }
            if cmp.unmeasuredCount > 0 {
                LiquidPill(text: "\(cmp.unmeasuredCount) ca chưa đo được", tint: LiquidPalette.accentAmber)
            }
            Spacer()
        }
        VStack(spacing: 4) {
            ForEach(cmp.rows) { r in
                HStack {
                    Text(r.caseId).font(.system(size: 11.5, weight: .semibold, design: .monospaced)).foregroundColor(LiquidPalette.textPrimary(scheme))
                    if let note = r.flakyNote { Text("dao động: \(note)").font(.system(size: 10.5)).foregroundColor(LiquidPalette.accentAmber).lineLimit(1) }
                    Spacer()
                    if let bt = r.beforeTrials { Text(bt).font(.system(size: 10.5, design: .monospaced)).foregroundColor(LiquidPalette.textMuted(scheme)) }
                    Text(r.beforePassed.map { $0 ? "Đạt" : "Trượt" } ?? "—")
                        .font(.system(size: 11.5))
                        .foregroundColor(r.beforePassed == true ? LiquidPalette.accentEmerald : LiquidPalette.textMuted(scheme))
                        .frame(width: 54)
                    Text("→").foregroundColor(LiquidPalette.textMuted(scheme))
                    if let at = r.afterTrials { Text(at).font(.system(size: 10.5, design: .monospaced)).foregroundColor(LiquidPalette.textMuted(scheme)) }
                    Text(r.afterPassed.map { $0 ? "Đạt" : "Trượt" } ?? "—")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundColor(r.afterPassed == true ? LiquidPalette.accentEmerald : (r.afterPassed == false ? LiquidPalette.accentCoral : LiquidPalette.textMuted(scheme)))
                        .frame(width: 54)
                    Text(r.delta == .improved ? "▲" : (r.delta == .regressed ? "▼" : (r.delta == .flakyRegressed ? "~▼" : (r.delta == .missing || r.delta == .unmeasured ? "?" : "·"))))
                        .font(.system(size: 12, weight: .bold))
                        .foregroundColor(r.delta == .improved ? LiquidPalette.accentEmerald : (r.delta == .regressed ? LiquidPalette.accentCoral : (r.delta == .missing || r.delta == .flakyRegressed || r.delta == .unmeasured ? LiquidPalette.accentAmber : LiquidPalette.textMuted(scheme))))
                        .frame(width: 20)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
            }
        }
        .padding(8)
        .liquidGlassCard(cornerRadius: 10)
    }

    /// Reviewer picker and «Review độc lập / Review lại» for the current code (the review also runs by itself after each code round).
    @ViewBuilder
    private func reviewSection(item: ImprovementItem, plan: PlanRecord?, card: ResultCard, latestReview: ReviewRecord?, reviewIsStale: Bool, reviewCount: Int) -> some View {
        Text("NGƯỜI REVIEW ĐỘC LẬP (khác model code)")
            .font(.system(size: 10.5, weight: .semibold)).tracking(0.7).foregroundColor(LiquidPalette.textMuted(scheme))
        HStack(spacing: 8) {
            ModelPickerRow(provider: $reviewProvider, model: $reviewModel, effort: $reviewEffort, providerWidth: 96, modelWidth: 185, effortWidth: 100, remember: "ticket.review")
            Button {
                store.runReviewAsync(item: item, plan: plan, card: card, provider: reviewProvider, model: reviewModel, effort: reviewProvider == .agy ? nil : reviewEffort)
            } label: {
                Label(reviewCount == 0 ? "Review độc lập" : "Review lại bản hiện tại", systemImage: "eye.fill")
            }
            .buttonStyle(LiquidGlassButtonStyle(prominent: reviewCount == 0, tint: LiquidPalette.accentBlue))
            .disabled(store.isBusy || store.isStopped || reviewModel.trimmingCharacters(in: .whitespaces).isEmpty)
            Spacer()
        }
    }

    /// Owner 02/12/2026: a ticket goes round code → review until it is solved. Each round in one line; then what the owner can
    /// decide now: another round (the reviewer is not satisfied, or the owner wants more) or «Duyệt xong» (Merge, gates apply).
    @ViewBuilder
    private func codeReviewLoop(item: ImprovementItem, card: ResultCard, reviews: [ReviewRecord], mergeBlockers: [String]) -> some View {
        let reports = WorkerReports.all(db: store.db, itemId: item.id)
        let current = reviews.last.flatMap { $0.subRound == item.subRound ? $0 : nil }
        let ledger = RoundLedger(db: store.db)
        let openFindings = current.map { r in ledger.findings(itemId: item.id).filter { $0.reviewId == r.id && $0.disposition == .open } } ?? []
        let mergeReview = OwnerMergeReview.evaluate(review: current, findings: current.map { ledger.findings(itemId: item.id, reviewId: $0.id) } ?? [])
        let accepted = mergeReview.allowed
        let reviewing = store.isBusy && store.activeItemId == item.id
        let nextLabel = "\(item.subRound + 2)"
        VStack(alignment: .leading, spacing: 10) {
            // One line per round: who coded, what the reviewer said.
            VStack(alignment: .leading, spacing: 4) {
                let trail = RoundTrailCache.shared.trail(item: item, project: store.selectedProject, db: store.db)
                ForEach(0...item.subRound, id: \.self) { sub in
                    let by = reports.last { $0.subRound == sub }?.by
                    let r = reviews.last { $0.subRound == sub }
                    let n = r.map { rv in ledger.findings(itemId: item.id).filter { $0.reviewId == rv.id }.count } ?? 0
                    let tr = trail.round(sub)
                    Button {
                        openRounds.insert(sub)
                        ticketTabs[item.id] = .codeReview
                    } label: {
                    HStack(spacing: 8) {
                        Text("Vòng \(sub + 1)").font(.system(size: 11.5, weight: .bold, design: .monospaced))
                            .foregroundColor(sub == item.subRound ? LiquidPalette.accentBlue : LiquidPalette.textMuted(scheme))
                        Text("code\(by.map { " (\($0))" } ?? "")").font(.system(size: 12)).foregroundColor(LiquidPalette.textSecondary(scheme))
                        Image(systemName: "arrow.right").font(.system(size: 9)).foregroundColor(LiquidPalette.textMuted(scheme))
                        if let r {
                            Text("review \(r.verdict == "accept" ? "ưng" : (r.verdict == "reject" ? "bác" : "chưa ưng"))\(n > 0 ? " · \(n) ý" : "")")
                                .font(.system(size: 12, weight: .semibold)).foregroundColor(reviewVerdictColor(r.verdict))
                        } else if sub == item.subRound {
                            Text(reviewing ? "đang review…" : "chưa review").font(.system(size: 12)).foregroundColor(LiquidPalette.accentAmber)
                        } else {
                            Text("không review").font(.system(size: 12)).foregroundColor(LiquidPalette.textMuted(scheme))
                        }
                        if let summary = tr?.pointsSummary {
                            Text("· \(summary)").font(.system(size: 12)).foregroundColor(LiquidPalette.textSecondary(scheme))
                        }
                        if let tr, tr.files != nil {
                            Text("· \(tr.files?.count ?? 0) file +\(tr.added) −\(tr.removed)").font(.system(size: 11.5, design: .monospaced)).foregroundColor(LiquidPalette.textMuted(scheme))
                        }
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .pointerCursor()
                    .help("Mở vòng \(sub + 1) ở tab Code & Review")
                }
            }

            roundTestSummary(item: item)

            if card.verdict != "offer" {
                HStack(spacing: 8) {
                    Text(card.reasons.isEmpty ? "Thẻ kết quả chưa đạt." : card.reasons).font(.system(size: 12, weight: .semibold)).foregroundColor(LiquidPalette.accentCoral)
                    Button { store.recheckResult(item: item) } label: { Label("Kiểm lại kết quả", systemImage: "arrow.clockwise") }
                        .buttonStyle(LiquidGlassButtonStyle())
                        .disabled(store.isBusy)
                        .help("Không gọi AI: commit phần worker để lại trong worktree, kiểm diff và lập lại thẻ kết quả")
                    Spacer()
                }
            }

            if let r = current, r.verdict == "accept" {
                Text("Người review (\(r.provider)/\(r.model)) đã ưng bản hiện tại\(openFindings.isEmpty ? "." : ", còn \(openFindings.count) ý nhỏ: “Duyệt xong” sẽ ghi là sếp không sửa thêm.")")
                    .font(.system(size: 12.5)).foregroundColor(LiquidPalette.accentEmerald)
            } else if let r = current, mergeReview == .ownerDecidedAll {
                Text("Người review (\(r.provider)/\(r.model)) chưa ưng, nhưng sếp đã bỏ qua mọi ý: “Duyệt xong” merge được bản này, hoặc duyệt vòng \(nextLabel) nếu muốn sửa thêm.")
                    .font(.system(size: 12.5)).foregroundColor(LiquidPalette.accentEmerald)
            } else if let r = current {
                Text("Người review (\(r.provider)/\(r.model)) \(r.verdict == "reject" ? "bác bản này" : "chưa ưng")\(openFindings.isEmpty ? "" : ": \(openFindings.count) phát hiện chưa xử lý"). Sếp duyệt thì vòng \(nextLabel) sửa theo các ý đó rồi review lại.")
                    .font(.system(size: 12.5)).foregroundColor(LiquidPalette.accentAmber)
            } else if card.verdict == "offer" {
                Text(reviewing ? "Đang review độc lập bản hiện tại…" : "Bản hiện tại chưa có review: bấm “Review độc lập” bên dưới.")
                    .font(.system(size: 12.5)).foregroundColor(LiquidPalette.accentAmber)
            }

            let allFindings = ledger.findings(itemId: item.id)
            let shown = current.map { r in allFindings.filter { $0.reviewId == r.id && $0.disposition != .fixed } } ?? []
            if !shown.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(shown) { f in findingDecisionRow(item: item, f, reviews: reviews, all: allFindings) }
                    Button("Chi tiết từng ý (file, lập luận, cách sửa) →") {
                        ticketTabs[item.id] = .codeReview
                        // The round holding the newest review may be collapsed: open it so the findings box is built.
                        if let sub = reviews.last?.subRound { openRounds.insert(sub) }
                        t11ScrollTick += 1
                        t11FindingsFlash = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { t11FindingsFlash = false }
                    }
                        .buttonStyle(.plain).font(.system(size: 11.5, weight: .semibold)).foregroundColor(LiquidPalette.accentBlue).pointerCursor()
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .liquidGlassCard(cornerRadius: 10)
            }

            TextField("Ý của sếp cho vòng tiếp (không bắt buộc)", text: $nextRoundNotes, axis: .vertical)
                .textFieldStyle(.roundedBorder).lineLimit(1...4)
            if TweakFlags.on("t19") {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        modelRowLabel("Model code")
                        inlineCodeModelPickers
                        Spacer()
                    }
                    HStack(spacing: 8) {
                        modelRowLabel("Model review")
                        inlineReviewModelPickers
                            .opacity(autoReview ? 1 : 0.45)
                        Toggle("Tự review sau mỗi vòng code", isOn: Binding(
                            get: { autoReview },
                            set: { autoReview = $0; store.autoReviewOn = $0 }
                        ))
                        .toggleStyle(.checkbox)
                        .font(.system(size: 12))
                        .fixedSize()
                        Spacer()
                    }
                    if !autoReview {
                        Text("Đang tắt tự review: review thủ công ở tab Code & Review (nút «Review độc lập» dùng đúng model này).")
                            .font(.system(size: 11.5)).foregroundColor(LiquidPalette.textMuted(scheme))
                    } else if codeProvider == reviewProvider && codeModel == reviewModel {
                        Text("Review trùng model code, sẽ không tự chạy")
                            .font(.system(size: 11.5)).foregroundColor(LiquidPalette.accentAmber)
                    }
                }
            } else {
            HStack(spacing: 8) {
                inlineCodeModelPickers
                Spacer()
            }
            }
            HStack(spacing: 10) {
                Button {
                    selectedItemId = item.id   // stays in front when it moves back to step 3
                    store.approveNextRound(item: item, notes: nextRoundNotes, provider: codeProvider, model: codeModel, effort: codeEffort)
                    nextRoundNotes = ""
                } label: {
                    Label("Duyệt làm vòng \(nextLabel)", systemImage: "arrow.triangle.2.circlepath")
                }
                .buttonStyle(LiquidGlassButtonStyle(prominent: !accepted, tint: LiquidPalette.accentAmber))
                .disabled(store.isBusy || store.isStopped || (current == nil && nextRoundNotes.trimmingCharacters(in: .whitespaces).isEmpty && card.verdict == "offer"))
                .help("Code lại theo các ý của người review (và ý của sếp), xong thì review lại tự chạy")

                Button {
                    store.approveDone(item: item, card: card)
                } label: {
                    Label("Duyệt xong (Merge)", systemImage: "checkmark.seal.fill")
                }
                .buttonStyle(LiquidGlassButtonStyle(prominent: accepted, tint: LiquidPalette.accentEmerald))
                .disabled(store.isBusy || card.verdict != "offer" || !accepted)
                .help({ if case .blocked(let why) = mergeReview { return why }; return "Merge vào main; các cửa Merge vẫn áp dụng" }())

                Button {
                    store.discardItem(item: item, card: card)
                } label: {
                    Label("Bỏ ticket", systemImage: "trash")
                }
                .buttonStyle(LiquidGlassButtonStyle(tint: LiquidPalette.accentCoral))
                Spacer()
            }
            let others = mergeBlockers.filter { !$0.lowercased().contains("review") }
            if accepted, !others.isEmpty {
                Text("Merge còn chờ \(others.count) cửa: \(others.prefix(3).joined(separator: "; "))\(others.count > 3 ? "…" : "") (xem “Cửa Merge”).")
                    .font(.system(size: 11.5)).foregroundColor(LiquidPalette.accentAmber)
            }
        }
    }

    /// One review point in «Sếp cần quyết»: its gist in full, the reviewer's advice, and the owner's choice (fix it / leave it).
    /// `all`: the ticket's findings, to warn when this point has been raised round after round (owner 09/12/2026).
    private func findingDecisionRow(item: ImprovementItem, _ f: ReviewFinding, reviews: [ReviewRecord], all: [ReviewFinding]) -> some View {
        let skipped = f.disposition == .rejected
        return HStack(alignment: .top, spacing: 8) {
            Text(f.severity.rawValue.uppercased()).font(.system(size: 9.5, weight: .heavy))
                .foregroundColor(.white).padding(.horizontal, 5).padding(.vertical, 2)
                .background(RoundedRectangle(cornerRadius: 4).fill(f.severity == .major ? LiquidPalette.accentCoral : (f.severity == .medium ? LiquidPalette.accentAmber : LiquidPalette.textMuted(scheme))))
            VStack(alignment: .leading, spacing: 2) {
                MarkdownText(f.headline).font(.system(size: 12.5, weight: .medium))
                    .foregroundColor(skipped ? LiquidPalette.textMuted(scheme) : LiquidPalette.textPrimary(scheme))
                    .strikethrough(skipped)
                    .fixedSize(horizontal: false, vertical: true)
                if let cont = continuationText(f, reviews: reviews) {
                    Text(cont).font(.system(size: 11)).foregroundColor(LiquidPalette.accentAmber)
                } else if RoundHistory.judgments(db: store.db, itemId: item.id).values.contains(where: { $0.reviewId == f.reviewId }) {
                    // Only a review that was asked to judge the earlier points says which ones are new.
                    Text("ý mới").font(.system(size: 11)).foregroundColor(LiquidPalette.textMuted(scheme))
                }
                if !skipped, let warn = RoundHistory.chainWarning(f, all: all) {
                    Label(warn, systemImage: "exclamationmark.arrow.circlepath")
                        .font(.system(size: 11, weight: .semibold)).foregroundColor(LiquidPalette.accentCoral)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if f.outOfScope && !skipped {
                    Text("Ngoài phạm vi ticket: sếp đã giữ lại để sửa").font(.system(size: 11)).foregroundColor(LiquidPalette.accentAmber)
                }
                if f.skippable || skipped {
                    Text(skipped ? "Bỏ qua: \(f.reason)" : "Người review: có thể bỏ qua")
                        .font(.system(size: 11)).foregroundColor(LiquidPalette.textMuted(scheme))
                }
            }
            Spacer(minLength: 8)
            HStack(spacing: 0) {
                choiceButton("Sửa", on: !skipped, tint: LiquidPalette.accentAmber) {
                    if skipped { store.setFindingChoice(item: item, finding: f, fix: true) }
                }
                choiceButton("Bỏ qua", on: skipped, tint: LiquidPalette.textMuted(scheme)) {
                    if !skipped { skippingFinding = f; skipReason = "" }
                }
            }
            .background(Capsule().stroke(LiquidPalette.textMuted(scheme).opacity(0.3)))
        }
    }

    private func choiceButton(_ title: String, on: Bool, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 11.5, weight: on ? .bold : .medium))
                .padding(.horizontal, 10).padding(.vertical, 4)
                .foregroundColor(on ? .white : LiquidPalette.textSecondary(scheme))
                .background(Capsule().fill(on ? tint : Color.clear))
        }
        .buttonStyle(.plain)
        .pointerCursor()
    }

    /// The ticket's real-model test plan: approved once, then every code round runs it (owner 02/12/2026).
    @ViewBuilder
    private func testPlanSection(item: ImprovementItem) -> some View {
        if let p = store.testPlan(itemId: item.id) {
            HStack(spacing: 8) {
                Image(systemName: "checkmark.seal.fill").foregroundColor(LiquidPalette.accentEmerald)
                Text("Kế hoạch test: \(p.line)").font(.system(size: 12)).foregroundColor(LiquidPalette.textSecondary(scheme)).lineLimit(2)
                Spacer()
                Button(isSoulProject ? "Đổi" : "Bỏ") { store.withdrawTestPlan(item: item) }
                    .buttonStyle(LiquidGlassButtonStyle())
                    .disabled(store.round.running)
                    .help(isSoulProject ? "Bỏ kế hoạch này rồi duyệt kế hoạch mới"
                          : "Project này không test bằng model thật: bỏ kế hoạch cũ để các vòng code sau không chạy nó nữa")
            }
        } else {
            let spec = store.expectationSpec(itemId: item.id)
            let expectCount = spec?.activeTests.count ?? 0
            let suites = store.round.suites.filter { !$0.id.hasPrefix("lab-expect") }
            let picked = testSuitesPick[item.id] ?? Set(store.defaultTestSuites(item: item))
            let expect = testExpectPick[item.id] ?? (expectCount > 0)
            VStack(alignment: .leading, spacing: 8) {
                Text("KẾ HOẠCH TEST BẰNG MODEL THẬT · duyệt 1 lần, mỗi vòng code tự chạy (sau PHPUnit, trước review)")
                    .font(.system(size: 10.5, weight: .semibold)).tracking(0.5).foregroundColor(LiquidPalette.accentAmber)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 250), alignment: .leading)], alignment: .leading, spacing: 4) {
                    ForEach(suites, id: \.id) { su in
                        Toggle(isOn: Binding(get: { picked.contains(su.id) }, set: { on in
                            var x = picked
                            if on { x.insert(su.id) } else { x.remove(su.id) }
                            testSuitesPick[item.id] = x
                        })) {
                            VStack(alignment: .leading, spacing: 0) {
                                Text(su.id).font(.system(size: 12, weight: .semibold))
                                Text("\(su.taskIds.count) ca · \(store.round.costLines[su.id] ?? "")").font(.system(size: 10.5)).foregroundColor(LiquidPalette.textMuted(scheme))
                            }
                        }
                        .toggleStyle(.checkbox)
                    }
                }
                if expectCount > 0 {
                    Toggle(isOn: Binding(get: { expect }, set: { testExpectPick[item.id] = $0 })) {
                        Text("Kỳ vọng trên tin nhắn thật (\(expectCount) tin, có người chấm)").font(.system(size: 12, weight: .semibold))
                    }
                    .toggleStyle(.checkbox)
                }
                HStack(spacing: 8) {
                    Text("Soul trả lời bằng").font(.system(size: 12)).foregroundColor(LiquidPalette.textSecondary(scheme))
                    Picker("", selection: $testSoulModel) { ForEach(store.soulModelOptions, id: \.id) { Text($0.label).tag($0.id) } }
                        .labelsHidden().frame(width: 180)
                    if expect {
                        Text("người chấm").font(.system(size: 12)).foregroundColor(LiquidPalette.textSecondary(scheme))
                        Picker("", selection: $testJudgeModel) { ForEach(store.soulModelOptions, id: \.id) { Text($0.label).tag($0.id) } }
                            .labelsHidden().frame(width: 180)
                    }
                    Spacer()
                    Button {
                        store.approveTestPlan(item: item, plan: TicketTestPlan(suites: suites.map(\.id).filter { picked.contains($0) }, expectations: expect,
                                                                               soulModel: testSoulModel, judgeModel: testJudgeModel))
                    } label: { Label("Duyệt kế hoạch test", systemImage: "checkmark.seal") }
                        .buttonStyle(LiquidGlassButtonStyle(prominent: true, tint: LiquidPalette.accentEmerald))
                        .disabled(testSoulModel.isEmpty || (picked.isEmpty && !expect) || (expect && testJudgeModel == testSoulModel) || store.round.running)
                }
                Text("Duyệt xong: lab đo bản trước sửa trên main một lần; mỗi vòng code sau đó tự đo bản sau sửa rồi mới review. Chi phí hiện ở ticket.")
                    .font(.system(size: 11)).foregroundColor(LiquidPalette.textMuted(scheme))
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .liquidGlassCard(cornerRadius: 10, highlighted: true)
            .onAppear {
                let ids = Set(store.soulModelOptions.map(\.id))
                if testSoulModel.isEmpty || !ids.contains(testSoulModel) {
                    testSoulModel = store.rememberedModel("test.soul").flatMap { ids.contains($0) ? $0 : nil } ?? store.soulModelOptions.first?.id ?? ""
                }
                if let j = store.rememberedModel("test.judge"), ids.contains(j) { testJudgeModel = j }
                if testJudgeModel == testSoulModel { testJudgeModel = store.soulModelOptions.first { $0.id != testSoulModel }?.id ?? testJudgeModel }
            }
            .onChange(of: testSoulModel) { store.rememberModel("test.soul", $0) }
            .onChange(of: testJudgeModel) { store.rememberModel("test.judge", $0) }
        }
    }

    /// «Test vòng 2: PHPUnit 472/472 · base-suite-v1 18/20 (trước 17/20) · kỳ vọng 3/3» for the code of the current round.
    @ViewBuilder
    private func roundTestSummary(item: ImprovementItem) -> some View {
        let commit = WorkerReports.all(db: store.db, itemId: item.id).last { $0.subRound == item.subRound }?.commit
            ?? item.worktreePath.flatMap { GitInspector.headCommitCached(repoPath: $0) }
        let lines = store.roundTestLines(item: item, commit: commit)
        let hasPlan = store.testPlan(itemId: item.id) != nil
        // Other projects have no real-model test to ask for: the row shows only when there is a result to report.
        if isSoulProject || !lines.isEmpty {
            HStack(alignment: .top, spacing: 8) {
                Text("TEST \(item.codeRoundLabel.uppercased())").font(.system(size: 10.5, weight: .heavy)).foregroundColor(LiquidPalette.textMuted(scheme))
                    .padding(.top, 2)
                if lines.isEmpty {
                    Text(hasPlan ? "Chưa có kết quả test cho bản này." : "Chưa test bằng model thật: duyệt kế hoạch test bên dưới.")
                        .font(.system(size: 12)).foregroundColor(LiquidPalette.accentAmber)
                } else {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(Array(lines.enumerated()), id: \.offset) { _, l in
                            HStack(spacing: 5) {
                                Image(systemName: l.ok == true ? "checkmark.circle.fill" : (l.ok == false ? "xmark.circle.fill" : "minus.circle"))
                                    .font(.system(size: 11))
                                    .foregroundColor(l.ok == true ? LiquidPalette.accentEmerald : (l.ok == false ? LiquidPalette.accentCoral : LiquidPalette.textMuted(scheme)))
                                Text(l.text).font(.system(size: 12)).foregroundColor(LiquidPalette.textPrimary(scheme))
                            }
                        }
                    }
                }
                Spacer()
            }
        }
    }

    private func reviewVerdictColor(_ verdict: String) -> Color {
        switch verdict {
        case "accept": return LiquidPalette.accentEmerald
        case "reject": return LiquidPalette.accentCoral
        default: return LiquidPalette.accentAmber
        }
    }

    private func runCodeRound1Button(item: ImprovementItem, plan: PlanRecord) -> some View {
        Button {
            store.executeItemAsync(item: item, plan: plan, provider: codeProvider, model: codeModel, effort: codeEffort)
        } label: {
            Label(store.ownerNote(item.id).isEmpty ? "Ra lệnh code vòng 1" : "Ra lệnh code vòng 1 kèm lời sếp", systemImage: "play.fill")
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
        }
        .buttonStyle(LiquidGlassButtonStyle(prominent: true))
        .disabled(store.isBusy || store.isStopped)
    }

    private var inlineCodeModelPickers: some View {
        ModelPickerRow(provider: $codeProvider, model: $codeModel, effort: $codeEffort, providerWidth: 96, modelWidth: 185, effortWidth: 100, remember: "ticket.code")
    }

    private var inlineReviewModelPickers: some View {
        ModelPickerRow(provider: $reviewProvider, model: $reviewModel, effort: $reviewEffort, providerWidth: 96, modelWidth: 185, effortWidth: 100, remember: "ticket.review")
    }

    private func modelRowLabel(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold))
            .foregroundColor(LiquidPalette.textMuted(scheme))
            .frame(width: 74, alignment: .leading)
    }

    private func reworkFeedbackSheet(item: ImprovementItem) -> some View {
        ZStack {
            LiquidCanvasBackground()
            VStack(alignment: .leading, spacing: 14) {
                Text("Review → Vòng \(item.subRound + 2) (code lại)")
                    .font(.system(size: 20, weight: .bold))
                    .foregroundColor(LiquidPalette.textPrimary(scheme))
                Text("Nhập góp ý review cụ thể và chọn model nếu muốn đổi. Worker sẽ sửa tiếp trong đúng worktree hiện tại rồi đo kiểm lại.")
                    .font(.system(size: 12.5))
                    .foregroundColor(LiquidPalette.textSecondary(scheme))

                HStack(spacing: 8) {
                    inlineCodeModelPickers
                    Spacer()
                }

                TextEditor(text: $reworkFeedback)
                    .frame(minHeight: 130)
                    .scrollContentBackground(.hidden)
                    .padding(8)
                    .liquidGlassCard(cornerRadius: 10)
                let uiPending = UINotes.pending(db: store.db, itemId: item.id).count
                if uiPending > 0 {
                    Text("Kèm \(uiPending) ý giao diện sếp ghi trong trình duyệt project (có ảnh và file:dòng của phần tử).")
                        .font(.system(size: 12)).foregroundColor(LiquidPalette.accentEmerald)
                }
                HStack {
                    Spacer()
                    Button("Huỷ") { showReworkSheet = false }.buttonStyle(LiquidGlassButtonStyle())
                    Button("Chạy vòng \(item.subRound + 2)") {
                        if let plan = try? store.db.latestPlan(itemId: item.id) {
                            store.reworkItemAsync(
                                item: item,
                                plan: plan,
                                feedback: reworkFeedback,
                                provider: codeProvider,
                                model: codeModel,
                                effort: codeEffort
                            )
                        }
                        reworkFeedback = ""
                        showReworkSheet = false
                    }
                    .buttonStyle(LiquidGlassButtonStyle(prominent: true, tint: LiquidPalette.accentAmber))
                    .disabled(reworkFeedback.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && uiPending == 0)
                }
            }
            .padding(24)
        }
        .frame(width: 580, height: 370)
    }

    private var createItemSheet: some View {
        ZStack {
            LiquidCanvasBackground()
            VStack(alignment: .leading, spacing: 14) {
                Text("Tạo mục cải tiến mới").font(.system(size: 20, weight: .bold)).foregroundColor(LiquidPalette.textPrimary(scheme))
                TextField("Tiêu đề ngắn gọn:", text: $newTitle).textFieldStyle(.roundedBorder)
                Picker("Loại:", selection: $newKind) {
                    ForEach(ItemKind.allCases) { k in Text(k.label).tag(k) }
                }
                Text("Mô tả vấn đề / mục tiêu:").font(.system(size: 12.5)).foregroundColor(LiquidPalette.textSecondary(scheme))
                TextEditor(text: $newSummary)
                    .frame(minHeight: 110)
                    .scrollContentBackground(.hidden)
                    .padding(8)
                    .liquidGlassCard(cornerRadius: 10)
                HStack {
                    Spacer()
                    Button("Huỷ") { showCreateSheet = false }.buttonStyle(LiquidGlassButtonStyle())
                    Button("Tạo mục") {
                        if let created = store.createItem(title: newTitle, summary: newSummary, kind: newKind) {
                            selectedItemId = created.id
                            stage = .plan
                        }
                        newTitle = ""
                        newSummary = ""
                        showCreateSheet = false
                    }
                    .buttonStyle(LiquidGlassButtonStyle(prominent: true))
                    .disabled(newTitle.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .padding(24)
        }
        .frame(width: 520, height: 340)
    }

    private func createItemFromSelectedTurns() {
        guard let turns = store.dbBundle?.failedTurns else { return }
        let picked = turns.filter { selectedTurnIds.contains($0.id) }
        guard !picked.isEmpty else { return }
        let refs = picked.map {
            (ref: "turn:\($0.id)", type: "failed_turn", text: "[\($0.status) / \($0.error)] Sếp: \($0.input) | Soul: \($0.output)")
        }
        let first = picked[0]
        if let created = store.createItem(
            title: "Sửa lỗi lượt #\(first.id) (\(first.error.isEmpty ? first.status : first.error))",
            summary: "Tạo từ \(picked.count) lượt chat lỗi trong DB chỉ đọc.",
            kind: .fix,
            evidence: refs
        ) {
            selectedItemId = created.id
            stage = .plan
        }
        selectedTurnIds.removeAll()
    }

    /// Colour of a ticket's state: amber waits for the owner, blue runs, green is done, red failed; nil for the rest (t25).
    private func stateStripeColor(_ state: ItemState, item: ImprovementItem) -> Color? {
        if item.title.hasPrefix(LabStore.gateTestPrefix), state == .resultReady { return LiquidPalette.accentEmerald }
        if state.needsOwnerAttention { return LiquidPalette.accentAmber }
        if state == .merged { return LiquidPalette.accentEmerald }
        if state == .failed || state == .pausedLimit { return LiquidPalette.accentCoral }
        if state.isActive { return LiquidPalette.accentBlue }
        return nil
    }

    /// Small pill with fixed one-line text, for ticket cards and the ticket header (t25).
    private func compactBadge(_ text: String, tint: Color, filled: Bool = false, dot: Bool = false, help: String = "") -> some View {
        HStack(spacing: 4) {
            if dot { Circle().fill(tint).frame(width: 5, height: 5) }
            Text(text)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundColor(filled ? .white : tint.opacity(0.92))
                .lineLimit(1)
        }
        .fixedSize()
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(Capsule().fill(filled ? tint.opacity(scheme == .dark ? 0.34 : 0.85) : (scheme == .dark ? Color.white.opacity(0.06) : Color.black.opacity(0.05))))
        .overlay(Capsule().stroke(filled ? tint.opacity(0.55) : (scheme == .dark ? Color.white.opacity(0.15) : Color.black.opacity(0.10)), lineWidth: 1))
        .help(help)
    }

    /// Compact state badge; a long label is shortened and the full one stays in the tooltip (t25).
    private func compactStatePill(_ state: ItemState, item: ImprovementItem) -> some View {
        let measured = item.title.hasPrefix(LabStore.gateTestPrefix) && state == .resultReady
        let full = measured ? "Đã đo" : state.label
        let text = full.count > 14 ? full.replacingOccurrences(of: "kế hoạch", with: "KH").replacingOccurrences(of: " (hạn mức)", with: "") : full
        let tint = stateStripeColor(state, item: item) ?? LiquidPalette.textSecondary(scheme)
        return compactBadge(text, tint: tint, filled: state.needsOwnerAttention || measured, dot: true, help: full)
    }

    /// Cost line at the foot of a ticket card; a closed ticket says when and why first (t25).
    @ViewBuilder
    private func ticketCostLine(_ item: ImprovementItem) -> some View {
        let cost = store.ticketCost(itemId: item.id)
        if item.state.isTerminal {
            Text(resolvedLine(item) + (cost > 0 ? " · \(cost.usdText)" : ""))
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .foregroundColor(item.state == .merged ? LiquidPalette.accentEmerald : LiquidPalette.textMuted(scheme))
                .lineLimit(1)
        } else if cost > 0 {
            Text(cost.usdText)
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .foregroundColor(LiquidPalette.accentAmber)
        }
    }

    private func statePill(_ state: ItemState, item: ImprovementItem? = nil) -> some View {
        // A gate re-test has no plan, code or merge: its states read Nháp → Đang đo → Đã đo.
        if let item, item.title.hasPrefix(LabStore.gateTestPrefix), state == .resultReady {
            return LiquidPill(text: "Đã đo", dotColor: LiquidPalette.accentEmerald, tint: LiquidPalette.accentEmerald, filled: true)
        }
        let color: Color = {
            if state.needsOwnerAttention { return LiquidPalette.accentAmber }
            if state == .merged { return LiquidPalette.accentEmerald }
            if state == .failed || state == .pausedLimit { return LiquidPalette.accentCoral }
            if state.isActive { return LiquidPalette.accentBlue }
            return LiquidPalette.textSecondary(scheme)
        }()
        return LiquidPill(text: state.label, dotColor: color, tint: color, filled: state.needsOwnerAttention)
    }
}

/// Thin drag bar that resizes the box beside it within `range` (t15). `.vertical` drags up/down (a height),
/// `.horizontal` drags left/right (a width). `shown` is the box's real size when it can be smaller than `value`.
struct ResizeHandle: View {
    @Environment(\.colorScheme) private var scheme
    let axis: Axis
    @Binding var value: Double
    let range: ClosedRange<Double>
    var shown: CGFloat? = nil
    @State private var start: Double?
    @State private var hovering = false
    @State private var pushed = false

    var body: some View {
        let vertical = axis == .vertical
        let active = hovering || start != nil
        Capsule()
            .fill(active ? LiquidPalette.accentBlue.opacity(0.8) : LiquidPalette.textMuted(scheme).opacity(0.35))
            .frame(width: vertical ? 40 : 3, height: vertical ? 3 : 40)
            .frame(maxWidth: vertical ? .infinity : 8, maxHeight: vertical ? 8 : .infinity)
            .contentShape(Rectangle())
            .onHover { inside in
                hovering = inside
                if inside { pushCursor(vertical) } else if start == nil { popCursor() }
            }
            .onDisappear { popCursor() }
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { g in
                        if start == nil { start = min(value, shown.map { Double($0) } ?? value) }
                        let delta = Double(vertical ? g.translation.height : g.translation.width)
                        value = min(range.upperBound, max(range.lowerBound, (start ?? value) + delta))
                    }
                    .onEnded { _ in
                        start = nil
                        if !hovering { popCursor() }
                    }
            )
    }

    private func pushCursor(_ vertical: Bool) {
        guard !pushed else { return }
        (vertical ? NSCursor.resizeUpDown : NSCursor.resizeLeftRight).push()
        pushed = true
    }

    private func popCursor() {
        guard pushed else { return }
        NSCursor.pop()
        pushed = false
    }
}

/// Offers its child at most `maxHeight` and takes the child's own height, so a short child is not stretched (t15).
struct CappedHeight: Layout {
    var maxHeight: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let child = subviews.first else { return .zero }
        let h = min(proposal.height ?? maxHeight, maxHeight)
        return child.sizeThatFits(ProposedViewSize(width: proposal.width, height: h))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(width: bounds.width, height: bounds.height))
    }
}

/// The phase backdrop of the live log box (t33): falling code, a magnifier reading the lines, or a notebook ticking off rows,
/// spread over the whole box. Still when Reduce Motion is on; never takes clicks.
struct LiveLogPhaseBackdrop: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let phase: ProjectPhase
    let cornerRadius: CGFloat

    var body: some View {
        GeometryReader { geo in
            Group {
                if reduceMotion {
                    animation(at: nil)
                } else {
                    TimelineView(.animation) { context in
                        animation(at: context.date.timeIntervalSinceReferenceDate)
                    }
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// `t` nil: a still frame.
    @ViewBuilder
    private func animation(at t: Double?) -> some View {
        switch phase {
        case .coding: LiveLogCodeRain(color: phase.color, t: t ?? 1.5)
        case .reviewing, .measuring: LiveLogReviewLens(color: phase.color, t: t)
        case .planning: LiveLogPlanNotebook(color: phase.color, t: t)
        }
    }
}

/// Columns of code characters falling down the whole box, as many columns as the width holds.
private struct LiveLogCodeRain: View {
    let color: Color
    let t: Double

    private static let glyphs = ["1", "0", "{", "}", ";", "<", "/", ">", "=>", "(", ")"]

    var body: some View {
        Canvas { ctx, size in
            guard size.width > 0, size.height > 0 else { return }
            let glyphs = Self.glyphs.map {
                ctx.resolve(Text($0).font(.system(size: 11, design: .monospaced)).foregroundColor(color.opacity(0.32)))
            }
            let count = max(1, Int(size.width / 26))
            let step = size.width / CGFloat(count)
            for i in 0..<count {
                let length = 6 + i % 3
                let columnHeight = CGFloat(length) * 12
                let travel = size.height + columnHeight
                let period = (2.2 + Double((i * 37) % 13) / 10) * Double(travel) / 190
                let u = liveLogCycle(t, period: period, delay: Double((i * 53) % 17) / 10)
                let top = -columnHeight + travel * CGFloat(u)
                let x = step * (CGFloat(i) + 0.5)
                for j in 0..<length {
                    ctx.draw(glyphs[(i * 7 + j * 3) % glyphs.count], at: CGPoint(x: x, y: top + CGFloat(j) * 12 + 6))
                }
            }
        }
    }
}

/// Fake text lines filling the box; a magnifier sweeps across each line and steps down to the next, then starts over.
private struct LiveLogReviewLens: View {
    let color: Color
    let t: Double?

    private static let widths: [CGFloat] = [0.9, 0.65, 0.8, 0.5, 0.75]

    var body: some View {
        Canvas { ctx, size in
            let pad: CGFloat = 14
            let lineStep: CGFloat = 14
            guard size.width > pad * 2 + 30, size.height > 0 else { return }
            let rows = max(1, Int((size.height - pad * 2 - 4) / lineStep) + 1)
            for r in 0..<rows {
                let w = (size.width - pad * 2) * Self.widths[r % Self.widths.count]
                let line = Path(roundedRect: CGRect(x: pad, y: pad + CGFloat(r) * lineStep, width: w, height: 4), cornerRadius: 2)
                ctx.fill(line, with: .color(color.opacity(0.3)))
            }

            let sweep = max(2.4, Double(size.width) / 220)
            let p = liveLogCycle(t ?? sweep * 0.5, period: sweep * Double(rows)) * Double(rows)
            let r = min(rows - 1, Int(p))
            let k = p - Double(r)
            let across = liveLogKeyframe(k, [(0, 0), (0.85, 1), (1, 1)], eased: true)
            let down = r < rows - 1 ? liveLogKeyframe(k, [(0, 0), (0.85, 0), (1, 1)], eased: true) : 0
            var shown = 1.0
            if r == rows - 1 { shown = min(shown, liveLogKeyframe(k, [(0, 1), (0.85, 1), (1, 0)])) }
            if r == 0 { shown = min(shown, liveLogKeyframe(k, [(0, 0), (0.1, 1), (1, 1)])) }

            let minX = pad + 11
            let maxX = max(minX, size.width - pad - 19)
            let cx = minX + (maxX - minX) * CGFloat(r % 2 == 0 ? across : 1 - across)
            let cy = pad + 2 + (CGFloat(r) + CGFloat(down)) * lineStep
            var lens = ctx
            lens.opacity = shown
            lens.fill(Path(ellipseIn: CGRect(x: cx - 11, y: cy - 11, width: 22, height: 22)), with: .color(color.opacity(0.18)))
            lens.stroke(Path(ellipseIn: CGRect(x: cx - 10, y: cy - 10, width: 20, height: 20)), with: .color(color.opacity(0.55)), lineWidth: 2)
            var handle = Path()
            handle.move(to: CGPoint(x: cx + 8, y: cy + 8))
            handle.addLine(to: CGPoint(x: cx + 14.5, y: cy + 14.5))
            lens.stroke(handle, with: .color(color.opacity(0.55)), lineWidth: 2)
        }
    }
}

/// A notebook page over the box; each row's bar grows, then its tick pops in, rows 1.2s apart, as many rows as the height holds.
private struct LiveLogPlanNotebook: View {
    let color: Color
    let t: Double?

    private static let barWidths: [CGFloat] = [0.85, 0.6, 0.75, 0.5, 0.7]

    var body: some View {
        Canvas { ctx, size in
            let page = CGRect(x: 8, y: 8, width: size.width - 16, height: size.height - 16)
            guard page.width > 60, page.height > 24 else { return }
            let pagePath = Path(roundedRect: page, cornerRadius: 6)
            ctx.fill(pagePath, with: .color(color.opacity(0.06)))
            ctx.stroke(pagePath, with: .color(color.opacity(0.4)), lineWidth: 1.5)
            var ringX = page.minX + 16
            while ringX < page.maxX - 8 {
                ctx.fill(Path(ellipseIn: CGRect(x: ringX - 2, y: page.minY - 2, width: 4, height: 4)), with: .color(color.opacity(0.5)))
                ringX += 18
            }

            let step: CGFloat = 14
            let rows = max(1, Int((page.height - 21) / step) + 1)
            let period = 1.2 * Double(rows) + 2.6
            let time = t ?? 1.2 * Double(rows - 1) + 2.0
            let fade = 1 - 0.6 / period
            let boxX = page.minX + 16
            let barX = boxX + 13
            for row in 0..<rows {
                let y = page.minY + 10 + step * CGFloat(row)
                let u = liveLogCycle(time, period: period, delay: 1.2 * Double(row))
                let barScale = liveLogKeyframe(u, [(0, 0), (1.0 / period, 1), (1, 1)])
                let barOpacity = liveLogKeyframe(u, [(0, 1), (fade, 1), (1, 0)])
                let tickOpacity = liveLogKeyframe(u, [(0, 0), (1.1 / period, 0), (1.5 / period, 1), (fade, 1), (1, 0)])
                let tickScale = liveLogKeyframe(u, [(0, 0.3), (1.1 / period, 0.3), (1.5 / period, 1.25), (1.7 / period, 1), (1, 1)])

                ctx.stroke(
                    Path(roundedRect: CGRect(x: boxX, y: y, width: 7, height: 7), cornerRadius: 1.5),
                    with: .color(color.opacity(0.6)), lineWidth: 1.4
                )
                let barWidth = (page.maxX - 12 - barX) * Self.barWidths[row % Self.barWidths.count] * CGFloat(barScale)
                ctx.fill(Path(roundedRect: CGRect(x: barX, y: y + 1.5, width: max(0, barWidth), height: 4), cornerRadius: 2),
                         with: .color(color.opacity(0.5 * barOpacity)))

                var tick = ctx
                tick.opacity = tickOpacity
                tick.translateBy(x: boxX + 3.75, y: y + 3.5)
                tick.scaleBy(x: CGFloat(tickScale), y: CGFloat(tickScale))
                tick.translateBy(x: -(boxX + 3.75), y: -(y + 3.5))
                var path = Path()
                path.move(to: CGPoint(x: boxX + 1, y: y + 3.5))
                path.addLine(to: CGPoint(x: boxX + 3, y: y + 5.5))
                path.addLine(to: CGPoint(x: boxX + 6.5, y: y + 1.5))
                tick.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
            }
        }
    }
}

/// Position in a repeating cycle, 0...1, for time `t` with the cycle starting `delay` seconds late.
private func liveLogCycle(_ t: Double, period: Double, delay: Double = 0) -> Double {
    guard period > 0 else { return 0 }
    let x = (t - delay).truncatingRemainder(dividingBy: period)
    return (x < 0 ? x + period : x) / period
}

/// Value at `u` between keyframes `(position, value)`; `eased` smooths each segment (ease-in-out).
private func liveLogKeyframe(_ u: Double, _ points: [(Double, Double)], eased: Bool = false) -> Double {
    guard let first = points.first, let last = points.last else { return 0 }
    if u <= first.0 { return first.1 }
    for i in 1..<points.count where u <= points[i].0 {
        let (p0, v0) = points[i - 1]
        let (p1, v1) = points[i]
        var k = p1 > p0 ? (u - p0) / (p1 - p0) : 1
        if eased { k = k * k * (3 - 2 * k) }
        return v0 + (v1 - v0) * k
    }
    return last.1
}
