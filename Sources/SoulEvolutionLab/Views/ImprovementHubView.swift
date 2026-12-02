import SoulLabKit
import SwiftUI

/// Tab 3: Cải tiến & Duyệt — Quy trình khép kín 4 chặng:
/// 1. Xét dữ liệu (Bằng chứng) → 2. Phân tích & Đề xuất (Phòng kế hoạch) → 3. Code (Worktree) → 4. Review & Code lại / Merge
struct ImprovementHubView: View {
    @Environment(\.colorScheme) private var scheme
    @EnvironmentObject var store: LabStore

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
    @State private var showUsageScan = false
    @State private var deletingItem: ImprovementItem?
    @State private var showFullReview = false

    private var stageFilteredItems: [ImprovementItem] {
        let base = store.selectedProjectItems
        let byStage: [ImprovementItem]
        switch stage {
        case .evidence, .all:
            byStage = base
        case .plan:
            byStage = base.filter { $0.state == .draft || $0.state == .planning || $0.state == .planReady || $0.state == .failed }
        case .code:
            byStage = base.filter { $0.state == .planApproved || $0.state == .working || $0.state == .measuring || $0.state == .pausedLimit }
        case .review:
            byStage = base.filter { $0.state == .resultReady || $0.state == .merged || $0.state == .discarded }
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
        store.focusItemId = nil
    }

    private var selectedItem: ImprovementItem? {
        stageFilteredItems.first { $0.id == selectedItemId } ?? stageFilteredItems.first
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Header
            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 10) {
                        Text("Cải tiến & Duyệt")
                            .font(.system(size: 30, weight: .bold))
                            .foregroundColor(LiquidPalette.textPrimary(scheme))
                        LiquidPill(
                            text: "Đang ở Vòng \(store.currentCycleNumber)",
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
                    Label("Tạo mục Vòng \(store.currentCycleNumber)", systemImage: "plus")
                }
                .buttonStyle(LiquidGlassButtonStyle(prominent: true))
            }

            // Pipeline 5-step interactive bar
            pipelineBar

            // Live Streaming Log Drawer (auto-visible when activeLogPath exists & toggled)
            if store.activeLogPath != nil || store.isBusy {
                liveLogDrawer
            }

            // Main body: Evidence view for Stage 1, or Split Items+Inspector for Stages 2–4 & All
            if stage == .evidence {
                evidenceStageView
            } else {
                itemsPipelineWorkspace
            }
        }
        .padding(.horizontal, 24)
        .padding(.bottom, 20)
        .onChange(of: store.focusItemId) { _ in focusRequestedItem() }
        .alert(
            "Xoá ticket này?",
            isPresented: Binding(get: { deletingItem != nil }, set: { if !$0 { deletingItem = nil } }),
            presenting: deletingItem
        ) { item in
            Button("Xoá #\(item.id)", role: .destructive) { store.deleteItem(item); deletingItem = nil }
            Button("Giữ lại", role: .cancel) { deletingItem = nil }
        } message: { item in
            Text("«\(item.title)» cùng kế hoạch, lượt gọi model, số đo và lịch sử của nó sẽ bị xoá khỏi lab. \(item.worktreePath != nil && !store.engine.isAdoptedWorktree(item) ? "Worktree lab tạo cho ticket này cũng bị xoá." : "")")
        }
        .onAppear {
            focusRequestedItem()
            codeProvider = store.defaultWorkerProvider
            codeModel = store.defaultWorkerModel
            codeEffort = store.defaultWorkerEffort
        }
        .sheet(isPresented: $showCreateSheet) {
            createItemSheet.preferredColorScheme(store.preferredScheme)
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

    private var pipelineBar: some View {
        let items = store.selectedProjectItems
        let planCount = items.filter { $0.state == .draft || $0.state == .planning || $0.state == .planReady }.count
        let codeCount = items.filter { $0.state == .planApproved || $0.state == .working || $0.state == .measuring }.count
        let reviewCount = items.filter { $0.state == .resultReady }.count
        let evCount = (store.dbBundle?.failedTurns.count ?? 0) + (store.dbBundle?.rejectedMemories.count ?? 0) + store.variants.count

        return HStack(spacing: 8) {
            stagePill(.evidence, count: evCount, dot: LiquidPalette.accentCoral)
            Image(systemName: "chevron.right").font(.system(size: 10)).foregroundColor(LiquidPalette.textMuted(scheme))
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
        return Button {
            stage = s
        } label: {
            LiquidPill(
                text: "\(s.title) (\(count))",
                dotColor: dot,
                tint: active ? LiquidPalette.accentBlue : nil,
                filled: active
            )
        }
        .buttonStyle(.plain)
        .pointerCursor()
    }

    // MARK: - Live Streaming Log Drawer

    private var liveLogDrawer: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                HStack(spacing: 6) {
                    Circle()
                        .fill(store.isBusy ? LiquidPalette.accentEmerald : LiquidPalette.accentBlue)
                        .frame(width: 7, height: 7)
                    Text(store.isBusy ? "LIVE LOG (ĐANG CHẠY)" : "LOG LƯỢT CHẠY GẦN NHẤT")
                        .font(.system(size: 10.5, weight: .semibold)).tracking(0.8).foregroundColor(LiquidPalette.textMuted(scheme))
                    if let p = store.activeLogPath {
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
                Button(showLiveLog ? "Thu gọn" : "Mở xem log") {
                    withAnimation(.easeInOut(duration: 0.15)) { showLiveLog.toggle() }
                }
                .buttonStyle(LiquidGlassButtonStyle())
            }

            if showLiveLog || store.isBusy {
                ScrollView {
                    Text(store.liveLogText.isEmpty ? "(Đang chờ dữ liệu từ tiến trình...)" : store.liveLogText)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundColor(LiquidPalette.textPrimary(scheme))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                }
                .frame(height: 150)
                .padding(10)
                .liquidGlassCard(cornerRadius: 10)
            }
        }
        .padding(10)
        .liquidGlassCard(cornerRadius: 13)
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
        HStack(spacing: 14) {
            // Left list
            VStack(alignment: .leading, spacing: 10) {
                LiquidSearchField(placeholder: "Tìm mục cải tiến...", text: $searchText)
                if stageFilteredItems.isEmpty {
                    VStack(spacing: 6) {
                        Text("Chưa có mục nào ở chặng này").font(.system(size: 13.5, weight: .semibold)).foregroundColor(LiquidPalette.textPrimary(scheme))
                        Text("Tạo mục mới hoặc chọn lượt lỗi từ chặng 1. Xét dữ liệu.").font(.system(size: 12)).foregroundColor(LiquidPalette.textMuted(scheme)).multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView(showsIndicators: false) {
                        VStack(spacing: 8) {
                            ForEach(stageFilteredItems) { item in
                                let active = item.id == selectedItem?.id
                                Button {
                                    selectedItemId = item.id
                                } label: {
                                    VStack(alignment: .leading, spacing: 6) {
                                        HStack {
                                            Text("\(item.cycleLabel.uppercased()) · #\(item.id)")
                                                .font(.system(size: 11, weight: .bold, design: .monospaced))
                                                .foregroundColor(LiquidPalette.accentBlue)
                                            Spacer()
                                            statePill(item.state, item: item)
                                        }
                                        Text(item.title)
                                            .font(.system(size: 13, weight: .semibold))
                                            .foregroundColor(LiquidPalette.textPrimary(scheme))
                                            .lineLimit(2)
                                        let cost = store.ticketCost(itemId: item.id)
                                        if cost > 0 {
                                            Text(cost.usdText)
                                                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                                .foregroundColor(LiquidPalette.accentAmber)
                                        }
                                    }
                                    .padding(12)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .liquidGlassCard(cornerRadius: 13, highlighted: active)
                                }
                                .buttonStyle(.plain)
                                .pointerCursor()
                            }
                        }
                    }
                }
            }
            .frame(width: 295)

            // Right detail inspector
            if let item = selectedItem {
                itemDetailInspector(item)
            } else {
                Text("Chọn một mục để xem chi tiết quy trình.")
                    .foregroundColor(LiquidPalette.textMuted(scheme))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private func itemDetailInspector(_ item: ImprovementItem) -> some View {
        let plan = try? store.db.latestPlan(itemId: item.id)
        let card = try? store.db.latestResultCard(itemId: item.id)
        let evidence = (try? store.db.listEvidence(itemId: item.id)) ?? []
        let events = (try? store.db.listItemEvents(itemId: item.id)) ?? []
        let measurements = (try? store.db.listMeasurements(itemId: item.id)) ?? []
        let comparisons = BaseSuiteComparator.compareBySuite(measurements)
        let gateReport = item.state == .resultReady ? store.round.gates[item.id] : nil
        let mergeBlockers = gateReport?.blockers ?? []
        let mergeLockedByRegression = gateReport.map { !$0.canMerge } ?? false
        let reviews = (try? store.db.listReviews(itemId: item.id)) ?? []
        let latestReview = reviews.last
        let reviewIsStale = latestReview.map { $0.subRound != item.subRound } ?? false

        return ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 8) {
                            LiquidPill(text: "\(item.cycleLabel) · #\(item.id)", tint: LiquidPalette.accentBlue, filled: true)
                            statePill(item.state, item: item)
                            if let branch = item.branch {
                                LiquidPill(text: branch)
                            }
                        }
                        Text(item.title)
                            .font(.system(size: 22, weight: .bold))
                            .foregroundColor(LiquidPalette.textPrimary(scheme))
                    }
                    Spacer()
                    HStack(spacing: 6) {
                        let cost = store.ticketCost(itemId: item.id)
                        if cost > 0 {
                            LiquidPill(text: "Chi phí ticket \(cost.usdText)", dotColor: LiquidPalette.accentAmber, tint: LiquidPalette.accentAmber)
                                .help("Gọi AI và đo trên model thật của riêng ticket này (chi tiết: Lịch sử → Model & chi phí)")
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

                if item.title.hasPrefix(LabStore.gateTestPrefix) {
                    MeasurementResultsPanel(item: item, measurements: measurements)
                    if !measurements.isEmpty || store.reportRunning.contains(item.id) {
                        MeasurementReportSection(item: item, measurements: measurements)
                    }
                } else {
                // Action Bar matching current stage (with inline model + effort selection for Code)
                VStack(alignment: .leading, spacing: 10) {
                    Text("KHUNG DUYỆT & RA LỆNH CODE (\(item.cycleLabel.uppercased()))")
                        .font(.system(size: 10.5, weight: .semibold)).tracking(0.8).foregroundColor(LiquidPalette.textMuted(scheme))

                    if item.state == .draft || item.state == .failed || item.state == .planReady {
                        HStack(spacing: 10) {
                            Button {
                                showPlanRoom = true
                            } label: {
                                Label(plan == nil ? "2. Phân tích & Lập kế hoạch" : "Lập lại kế hoạch", systemImage: "sparkles")
                            }
                            .buttonStyle(LiquidGlassButtonStyle(prominent: true))
                            .disabled(store.isBusy || store.isStopped)

                            if item.state == .planReady, let plan {
                                Button {
                                    store.approvePlan(item: item, plan: plan)
                                } label: {
                                    Label("Duyệt kế hoạch v\(plan.version)", systemImage: "checkmark.seal.fill")
                                }
                                .buttonStyle(LiquidGlassButtonStyle(prominent: true, tint: LiquidPalette.accentEmerald))
                            }
                            Spacer()
                        }
                    }

                    if item.state == .planApproved, let plan {
                        HStack(spacing: 8) {
                            inlineCodeModelPickers
                            Button {
                                store.executeItemAsync(
                                    item: item,
                                    plan: plan,
                                    provider: codeProvider,
                                    model: codeModel,
                                    effort: codeEffort
                                )
                            } label: {
                                Label("3. Ra lệnh Code (worktree)", systemImage: "play.fill")
                            }
                            .buttonStyle(LiquidGlassButtonStyle(prominent: true))
                            .disabled(store.isBusy || store.isStopped)
                            Spacer()
                        }
                    }

                    if item.state == .resultReady, let card {
                        HStack(spacing: 10) {
                            Button {
                                showReworkSheet = true
                            } label: {
                                Label("Code lại (vòng nhỏ \(item.cycleNumber).\(item.subRound + 1))", systemImage: "arrow.uturn.backward.circle.fill")
                            }
                            .buttonStyle(LiquidGlassButtonStyle(prominent: true, tint: LiquidPalette.accentAmber))
                            .disabled(store.isBusy || store.isStopped)

                            Button {
                                store.mergeItem(item: item, card: card)
                            } label: {
                                Label(
                                    mergeLockedByRegression
                                        ? "Khoá Merge (xem «Cửa Merge»)"
                                        : "Chốt Vòng \(item.cycleNumber) & Lên Vòng \(item.cycleNumber + 1) (Merge)",
                                    systemImage: mergeLockedByRegression ? "lock.fill" : "arrow.triangle.merge"
                                )
                            }
                            .buttonStyle(LiquidGlassButtonStyle(prominent: true, tint: mergeLockedByRegression ? LiquidPalette.accentCoral : LiquidPalette.accentEmerald))
                            .disabled(card.verdict != "offer" || mergeLockedByRegression)

                            Button {
                                store.discardItem(item: item, card: card)
                            } label: {
                                Label("Discard", systemImage: "trash")
                            }
                            .buttonStyle(LiquidGlassButtonStyle(prominent: true, tint: LiquidPalette.accentCoral))
                            Spacer()
                        }
                    }
                }
                .padding(14)
                .liquidGlassCard(cornerRadius: 14)
                }

                if !item.summary.isEmpty {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("MÔ TẢ").font(.system(size: 10.5, weight: .semibold)).tracking(0.8).foregroundColor(LiquidPalette.textMuted(scheme))
                        MarkdownDocument(item.summary)
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .liquidGlassCard(cornerRadius: 14)
                }

                if let plan {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("THẺ KẾ HOẠCH v\(plan.version) (\(plan.mode.label.uppercased()))")
                                .font(.system(size: 10.5, weight: .semibold)).tracking(0.8).foregroundColor(LiquidPalette.textMuted(scheme))
                            Spacer()
                            Text("SHA \(String(plan.cardHash.prefix(12)))")
                                .font(.system(size: 11, design: .monospaced)).foregroundColor(LiquidPalette.textMuted(scheme))
                        }
                        MarkdownDocument(plan.cardText)
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .liquidGlassCard(cornerRadius: 14)
                }

                if let card {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("THẺ KẾT QUẢ & REVIEW").font(.system(size: 10.5, weight: .semibold)).tracking(0.8).foregroundColor(LiquidPalette.textMuted(scheme))
                            Spacer()
                            LiquidPill(
                                text: mergeLockedByRegression ? "KHOÁ MERGE" : card.verdict.uppercased(),
                                dotColor: (card.verdict == "offer" && !mergeLockedByRegression) ? LiquidPalette.accentEmerald : LiquidPalette.accentCoral,
                                tint: (card.verdict == "offer" && !mergeLockedByRegression) ? LiquidPalette.accentEmerald : LiquidPalette.accentCoral,
                                filled: true
                            )
                        }
                        if store.selectedProject?.hasEvolutionPlugin == true {
                            MeasurePanel(round: store.round, item: item)
                        }
                        if !card.reasons.isEmpty {
                            Text("Lý do: \(card.reasons)").font(.system(size: 12.5, weight: .semibold)).foregroundColor(LiquidPalette.accentCoral)
                        }
                        if item.state == .resultReady {
                            GatePanel(round: store.round, item: item)
                        }
                        Text(card.verifySummary).font(.system(size: 12, design: .monospaced)).foregroundColor(LiquidPalette.textSecondary(scheme))
                        if item.kind == .eval {
                            Text("Mục loại Đánh giá: bản vá được sửa eval/ và scripts/eval (Q33), nên bộ đo «sau» có thể khác bộ đo «trước». Đọc kỹ diff của bộ đo trước khi Merge.")
                                .font(.system(size: 12)).foregroundColor(LiquidPalette.accentAmber)
                        }

                        // Before -> After comparison, one table per measured suite (Q11 / N6)
                        ForEach(comparisons) { cmp in
                            suiteComparisonTable(cmp)
                        }

                        // Independent review by a model other than the one that wrote the patch (N4, Q28, Q30)
                        Divider().overlay(Color.white.opacity(0.08))
                        reviewSection(item: item, plan: plan, card: card, latestReview: latestReview, reviewIsStale: reviewIsStale, reviewCount: reviews.count)

                        // Diff Stat + Colorized Patch Viewer
                        Divider().overlay(Color.white.opacity(0.08))
                        HStack {
                            Text("DIFF STAT & PATCH").font(.system(size: 10.5, weight: .semibold)).tracking(0.7).foregroundColor(LiquidPalette.textMuted(scheme))
                            Spacer()
                            Button(showFullPatch ? "Ẩn patch chi tiết" : "Xem patch có màu") {
                                withAnimation(.easeInOut(duration: 0.15)) { showFullPatch.toggle() }
                            }
                            .buttonStyle(LiquidGlassButtonStyle())
                        }
                        Text(card.diffStat).font(.system(size: 11.5, design: .monospaced)).foregroundColor(LiquidPalette.textPrimary(scheme)).textSelection(.enabled)

                        if showFullPatch, let patchText = try? String(contentsOfFile: card.patchPath, encoding: .utf8), !patchText.isEmpty {
                            ScrollView {
                                LazyVStack(alignment: .leading, spacing: 1) {
                                    ForEach(Array(patchText.components(separatedBy: .newlines).prefix(400).enumerated()), id: \.offset) { _, line in
                                        Text(line.isEmpty ? " " : line)
                                            .font(.system(size: 11, design: .monospaced))
                                            .foregroundColor(diffLineColor(line))
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                            .padding(.horizontal, 6)
                                            .background(diffLineBg(line))
                                    }
                                }
                            }
                            .frame(height: 240)
                            .padding(6)
                            .liquidGlassCard(cornerRadius: 10)
                        }
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .liquidGlassCard(cornerRadius: 14)
                }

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

                if !item.title.hasPrefix(LabStore.gateTestPrefix), !measurements.isEmpty {
                    MeasurementReportSection(item: item, measurements: measurements)
                }

                ItemHistoryView(events: events, jobs: store.jobsByItem[item.id] ?? [], measurements: measurements, gateTest: item.title.hasPrefix(LabStore.gateTestPrefix))
            }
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

    @ViewBuilder
    private func reviewSection(item: ImprovementItem, plan: PlanRecord?, card: ResultCard, latestReview: ReviewRecord?, reviewIsStale: Bool, reviewCount: Int) -> some View {
        HStack(spacing: 8) {
            Text("REVIEW ĐỘC LẬP (N4 · Q30)")
                .font(.system(size: 10.5, weight: .semibold)).tracking(0.7).foregroundColor(LiquidPalette.textMuted(scheme))
            if let r = latestReview {
                LiquidPill(
                    text: "\(r.verdict.uppercased()) · \(r.provider)/\(r.model) · \(r.commit)",
                    tint: reviewVerdictColor(r.verdict), filled: true
                )
                if reviewIsStale {
                    LiquidPill(text: "Của vòng nhỏ \(item.cycleNumber).\(r.subRound), mã đã đổi", tint: LiquidPalette.accentAmber, filled: true)
                }
            } else {
                LiquidPill(text: "Chưa review", tint: LiquidPalette.accentAmber, filled: true)
            }
            Spacer()
        }
        if item.state == .resultReady {
            HStack(spacing: 8) {
                ModelPickerRow(provider: $reviewProvider, model: $reviewModel, effort: $reviewEffort, providerWidth: 96, modelWidth: 185, effortWidth: 100)
                Button {
                    store.runReviewAsync(item: item, plan: plan, card: card, provider: reviewProvider, model: reviewModel, effort: reviewProvider == .agy ? nil : reviewEffort)
                } label: {
                    Label(reviewCount == 0 ? "Review độc lập" : "Review lại", systemImage: "eye.fill")
                }
                .buttonStyle(LiquidGlassButtonStyle(prominent: true, tint: LiquidPalette.accentBlue))
                .disabled(store.isBusy || store.isStopped || reviewModel.trimmingCharacters(in: .whitespaces).isEmpty)
                Spacer()
            }
        }
        if let r = latestReview {
            MarkdownDocument(showFullReview || r.text.count <= 1200 ? r.text : String(r.text.prefix(1200)) + "…", baseSize: 12.5)
                .padding(10)
                .liquidGlassCard(cornerRadius: 10)
            FindingsPanel(round: store.round, item: item, latestReviewId: r.id)
            HStack(spacing: 8) {
                if r.text.count > 1200 {
                    Button(showFullReview ? "Thu gọn" : "Xem hết review") {
                        withAnimation(.easeInOut(duration: 0.15)) { showFullReview.toggle() }
                    }
                    .buttonStyle(LiquidGlassButtonStyle())
                }
                if item.state == .resultReady {
                    Button("Đưa review vào góp ý Code lại") {
                        reworkFeedback = r.text
                        showReworkSheet = true
                    }
                    .buttonStyle(LiquidGlassButtonStyle())
                    .disabled(store.isBusy || store.isStopped)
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

    private var inlineCodeModelPickers: some View {
        ModelPickerRow(provider: $codeProvider, model: $codeModel, effort: $codeEffort, providerWidth: 96, modelWidth: 185, effortWidth: 100)
    }

    private func reworkFeedbackSheet(item: ImprovementItem) -> some View {
        ZStack {
            LiquidCanvasBackground()
            VStack(alignment: .leading, spacing: 14) {
                Text("Review → Vòng nhỏ \(item.cycleNumber).\(item.subRound + 1) (Code lại)")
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
                HStack {
                    Spacer()
                    Button("Huỷ") { showReworkSheet = false }.buttonStyle(LiquidGlassButtonStyle())
                    Button("Chạy Vòng nhỏ \(item.cycleNumber).\(item.subRound + 1)") {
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
                    .disabled(reworkFeedback.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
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

    private func diffLineColor(_ line: String) -> Color {
        if line.hasPrefix("+") && !line.hasPrefix("+++") { return LiquidPalette.accentEmerald }
        if line.hasPrefix("-") && !line.hasPrefix("---") { return LiquidPalette.accentCoral }
        if line.hasPrefix("@@") { return LiquidPalette.accentBlue }
        return LiquidPalette.textSecondary(scheme)
    }

    private func diffLineBg(_ line: String) -> Color {
        if line.hasPrefix("+") && !line.hasPrefix("+++") { return LiquidPalette.accentEmerald.opacity(0.10) }
        if line.hasPrefix("-") && !line.hasPrefix("---") { return LiquidPalette.accentCoral.opacity(0.10) }
        if line.hasPrefix("@@") { return LiquidPalette.accentBlue.opacity(0.10) }
        return Color.clear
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
