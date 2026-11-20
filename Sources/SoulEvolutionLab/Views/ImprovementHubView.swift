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
    @State private var reworkFeedback = ""

    @State private var newTitle = ""
    @State private var newSummary = ""
    @State private var newKind: ItemKind = .fix

    // Inline model & effort picker for "Ra lệnh Code" / "Code lại"
    @State private var codeProvider: WorkerProvider = .claude
    @State private var codeModel: String = "sonnet"
    @State private var codeEffort: WorkerEffort = .medium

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
                    Text("Tính theo từng Vòng: Xét dữ liệu → Phân tích & Đề xuất → Code → Review. Đạt thì chốt lên vòng kế; cần sửa thì chạy vòng nhỏ ngay trong vòng đó.")
                        .font(.system(size: 13))
                        .foregroundColor(LiquidPalette.textSecondary(scheme))
                }
                Spacer()
                Button {
                    showCreateSheet = true
                } label: {
                    Label("Tạo mục Vòng \(store.currentCycleNumber)", systemImage: "plus")
                }
                .buttonStyle(LiquidGlassButtonStyle(prominent: true))
            }

            // Pipeline 5-step interactive bar
            pipelineBar

            // Main body: Evidence view for Stage 1, or Split Items+Inspector for Stages 2–4 & All
            if stage == .evidence {
                evidenceStageView
            } else {
                itemsPipelineWorkspace
            }
        }
        .padding(.horizontal, 24)
        .padding(.bottom, 20)
        .onAppear {
            codeProvider = store.defaultWorkerProvider
            codeModel = store.defaultWorkerModel
            codeEffort = store.defaultWorkerEffort
        }
        .sheet(isPresented: $showCreateSheet) {
            createItemSheet.preferredColorScheme(store.isDarkMode ? .dark : .light)
        }
        .sheet(isPresented: $showPlanRoom) {
            if let item = selectedItem {
                PlanRoomSheet(item: item)
                    .environmentObject(store)
                    .preferredColorScheme(store.isDarkMode ? .dark : .light)
            }
        }
        .sheet(isPresented: $showReworkSheet) {
            if let item = selectedItem {
                reworkFeedbackSheet(item: item)
                    .preferredColorScheme(store.isDarkMode ? .dark : .light)
            }
        }
    }

    private var pipelineBar: some View {
        let items = store.selectedProjectItems
        let planCount = items.filter { $0.state == .draft || $0.state == .planning || $0.state == .planReady }.count
        let codeCount = items.filter { $0.state == .planApproved || $0.state == .working || $0.state == .measuring }.count
        let reviewCount = items.filter { $0.state == .resultReady }.count
        let evCount = (store.dbBundle?.failedTurns.count ?? 0) + (store.dbBundle?.rejectedMemories.count ?? 0)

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

    // MARK: - Stage 1: Xét dữ liệu (Bằng chứng)

    private var evidenceStageView: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let bundle = store.dbBundle, bundle.connected {
                HStack(spacing: 10) {
                    Button { evidenceSubTab = 0 } label: {
                        LiquidPill(text: "Lượt chat lỗi (\(bundle.failedTurns.count))", dotColor: LiquidPalette.accentCoral, tint: evidenceSubTab == 0 ? LiquidPalette.accentBlue : nil, filled: evidenceSubTab == 0)
                    }.buttonStyle(.plain).pointerCursor()

                    Button { evidenceSubTab = 1 } label: {
                        LiquidPill(text: "Từ chối ký ức (\(bundle.rejectedMemories.count))", dotColor: LiquidPalette.accentAmber, tint: evidenceSubTab == 1 ? LiquidPalette.accentBlue : nil, filled: evidenceSubTab == 1)
                    }.buttonStyle(.plain).pointerCursor()

                    Spacer()
                    if !selectedTurnIds.isEmpty {
                        Button {
                            createItemFromSelectedTurns()
                        } label: {
                            Label("Đưa sang Phân tích (\(selectedTurnIds.count) lượt)", systemImage: "arrow.right.circle.fill")
                        }
                        .buttonStyle(LiquidGlassButtonStyle(prominent: true))
                    }
                }

                if evidenceSubTab == 0 {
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
                    Text("Chưa kết nối MySQL chỉ đọc `soullab_ro`")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundColor(LiquidPalette.textPrimary(scheme))
                    Text("Mở icon Cài đặt (bánh răng góc phải trên) để sao chép SQL và cấu hình `~/.soul-lab/secrets/mysql-ro.cnf`. Sếp vẫn có thể tạo mục cải tiến thủ công ngay bây giờ.")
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
                                            statePill(item.state)
                                        }
                                        Text(item.title)
                                            .font(.system(size: 13, weight: .semibold))
                                            .foregroundColor(LiquidPalette.textPrimary(scheme))
                                            .lineLimit(2)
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

        return ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 8) {
                            LiquidPill(text: "\(item.cycleLabel) · #\(item.id)", tint: LiquidPalette.accentBlue, filled: true)
                            statePill(item.state)
                            if let branch = item.branch {
                                LiquidPill(text: branch)
                            }
                        }
                        Text(item.title)
                            .font(.system(size: 22, weight: .bold))
                            .foregroundColor(LiquidPalette.textPrimary(scheme))
                    }
                    Spacer()
                    if let wt = item.worktreePath {
                        HStack(spacing: 6) {
                            Button("VS Code") { GitInspector.openInVSCode(path: wt) }.buttonStyle(LiquidGlassButtonStyle())
                            Button("Terminal") { GitInspector.openInTerminal(path: wt) }.buttonStyle(LiquidGlassButtonStyle())
                        }
                    }
                }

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
                                Label("Chốt Vòng \(item.cycleNumber) & Lên Vòng \(item.cycleNumber + 1) (Merge)", systemImage: "arrow.triangle.merge")
                            }
                            .buttonStyle(LiquidGlassButtonStyle(prominent: true, tint: LiquidPalette.accentEmerald))
                            .disabled(card.verdict != "offer")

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

                if !item.summary.isEmpty {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("MÔ TẢ").font(.system(size: 10.5, weight: .semibold)).tracking(0.8).foregroundColor(LiquidPalette.textMuted(scheme))
                        Text(item.summary).font(.system(size: 13)).foregroundColor(LiquidPalette.textSecondary(scheme)).textSelection(.enabled)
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
                            Text("SHA \(String(plan.cardHash.prefix(12))) · Trần \(formatTokens(plan.tokenCap))")
                                .font(.system(size: 11, design: .monospaced)).foregroundColor(LiquidPalette.textMuted(scheme))
                        }
                        Text(plan.cardText).font(.system(size: 13)).foregroundColor(LiquidPalette.textPrimary(scheme)).textSelection(.enabled)
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .liquidGlassCard(cornerRadius: 14)
                }

                if let card {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("THẺ KẾT QUẢ & REVIEW").font(.system(size: 10.5, weight: .semibold)).tracking(0.8).foregroundColor(LiquidPalette.textMuted(scheme))
                            Spacer()
                            LiquidPill(
                                text: card.verdict.uppercased(),
                                dotColor: card.verdict == "offer" ? LiquidPalette.accentEmerald : LiquidPalette.accentCoral,
                                tint: card.verdict == "offer" ? LiquidPalette.accentEmerald : LiquidPalette.accentCoral,
                                filled: true
                            )
                        }
                        if !card.reasons.isEmpty {
                            Text("Lý do: \(card.reasons)").font(.system(size: 12.5, weight: .semibold)).foregroundColor(LiquidPalette.accentCoral)
                        }
                        Text(card.verifySummary).font(.system(size: 12, design: .monospaced)).foregroundColor(LiquidPalette.textSecondary(scheme))
                        Text(card.diffStat).font(.system(size: 11.5, design: .monospaced)).foregroundColor(LiquidPalette.textPrimary(scheme)).textSelection(.enabled)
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

                VStack(alignment: .leading, spacing: 5) {
                    Text("LỊCH SỬ TRẠNG THÁI (APPEND-ONLY · \(events.count))")
                        .font(.system(size: 10.5, weight: .semibold)).tracking(0.8).foregroundColor(LiquidPalette.textMuted(scheme))
                    ForEach(events) { ev in
                        HStack(spacing: 8) {
                            Text("\(ev.fromState) → \(ev.toState)").font(.system(size: 11.5, weight: .semibold, design: .monospaced)).foregroundColor(LiquidPalette.accentBlue)
                            Text("[\(ev.actor)]").font(.system(size: 11)).foregroundColor(LiquidPalette.accentAmber)
                            Text(ev.note).font(.system(size: 12)).foregroundColor(LiquidPalette.textSecondary(scheme))
                            Spacer()
                            Text(String(ev.at.prefix(19))).font(.system(size: 10.5, design: .monospaced)).foregroundColor(LiquidPalette.textMuted(scheme))
                        }
                    }
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .liquidGlassCard(cornerRadius: 14)
            }
        }
    }

    @ViewBuilder
    private var inlineCodeModelPickers: some View {
        let opts = codeProvider == .claude ? store.claudeModels : store.agyModels
        Picker("", selection: $codeProvider) {
            ForEach(WorkerProvider.allCases) { p in Text(p.displayName).tag(p) }
        }
        .labelsHidden()
        .frame(width: 96)

        if !opts.isEmpty {
            Picker("", selection: $codeModel) {
                ForEach(opts) { o in Text(o.label).tag(o.id) }
            }
            .labelsHidden()
            .frame(width: 185)
            .onChange(of: codeProvider) { _ in
                let next = codeProvider == .claude ? store.claudeModels : store.agyModels
                if let f = next.first { codeModel = f.id }
            }
        } else {
            TextField("Model", text: $codeModel).textFieldStyle(.roundedBorder).frame(width: 150)
        }

        if codeProvider == .claude {
            Picker("", selection: $codeEffort) {
                ForEach(WorkerEffort.allCases) { e in Text("Effort: \(e.label)").tag(e) }
            }
            .labelsHidden()
            .frame(width: 120)
        }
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

    private func statePill(_ state: ItemState) -> some View {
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
