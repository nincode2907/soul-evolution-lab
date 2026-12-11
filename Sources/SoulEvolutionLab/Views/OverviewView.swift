import SoulLabKit
import SwiftUI

struct OverviewView: View {
    @Environment(\.colorScheme) private var scheme
    @EnvironmentObject var store: LabStore
    @State private var selectedLevelDetail: Int = 3

    // Command box for "Chờ sếp quyết" -> assign to AI
    @State private var aiCommandText: String = ""
    @State private var aiProvider: WorkerProvider = .claude
    @State private var aiModel: String = "claude-sonnet-5-5"
    @State private var aiEffort: WorkerEffort = .medium
    /// Lines of «Chờ sếp quyết» the owner ticked; together they become one command (owner 02/12: one item).
    @State private var pickedWaiting: [String] = []
    /// Gates ticked for a re-test on Soul's real model, and the model Soul answers with.
    @State private var pickedGates: Set<String> = []
    @State private var gateSoulModel: String = ""
    @State private var allowUnknownOwner = false

    /// Effort is shown for Claude and Codex, and for Gemini models whose id carries no effort suffix.
    private var aiShowsEffort: Bool {
        aiProvider != .agy || (store.models(for: aiProvider).first { $0.id == aiModel }?.supportsEffortFlag ?? false)
    }

    /// The pick answered a real call (✓ button).
    private var aiChoiceConfirmed: Bool {
        store.checkState(aiProvider, aiModel)?.isOK == true
    }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 20) {
                headerSection.editable("soul.header", "Đầu trang SoulCore")

                if let evo = currentEvolution {
                    roadmapSection(evo).editable("soul.roadmap", "Lộ trình 7 cấp")
                    level3GatesSection(evo).editable("soul.gates", "Các cửa của cấp")
                    DisclosureGroup {
                        LevelGatesView(level: evo.level).padding(.top, 8)
                    } label: {
                        Text("Từng cửa: bằng chứng và cái gì làm nó tiến (đợt cải tiến, thời gian, hay sếp dùng thật)")
                            .font(.system(size: 12.5, weight: .semibold)).foregroundColor(LiquidPalette.textSecondary(scheme))
                    }
                    waitingAndNextSection(evo).editable("soul.next", "Đang chờ và bước tiếp")
                }

                if let git = store.gitStatus {
                    gitCard(git).editable("soul.git", "Thẻ git")
                }

                ProjectSlotsSection(place: .overview)

                if store.projectLoading, currentEvolution == nil, store.gitStatus == nil {
                    SkeletonSection(lines: 3, height: 150)
                    SkeletonSection(lines: 5, height: 190)
                    SkeletonSection(lines: 2)
                }
            }
            .animation(.easeOut(duration: 0.25), value: store.projectLoading)
            .padding(.horizontal, 14)
            .padding(.bottom, 24)
        }
        .background(MeasurementSheetHost(round: store.round, allowUnknown: $allowUnknownOwner))
        .onAppear {
            if let lvl = store.evolution?.level, lvl > 0 {
                selectedLevelDetail = lvl
            }
            aiProvider = store.defaultAIProvider
            aiModel = store.defaultAIModel
            aiEffort = store.defaultAIEffort
            if gateSoulModel.isEmpty { gateSoulModel = store.rememberedModel("gate.soul") ?? store.soulModelOptions.first?.id ?? "" }
        }
    }

    /// The evolution snapshot belongs to the selected project only; right after a switch the old one may still be loaded.
    private var currentEvolution: EvolutionStateSnapshot? {
        store.selectedProject?.hasEvolutionPlugin == true ? store.evolution : nil
    }

    private var headerSection: some View {
        HStack(alignment: .bottom) {
            HStack(alignment: .center, spacing: 14) {
                if let p = store.selectedProject {
                    ProjectIconView(project: p, size: 46)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(store.selectedProject?.name ?? "Chưa có dự án")
                        .font(.system(size: 30, weight: .bold))
                        .foregroundColor(LiquidPalette.textPrimary(scheme))
                    if let evo = currentEvolution {
                        Text("Lộ trình tiến hóa 7 cấp · Cập nhật \(evo.updatedAt.isEmpty ? "—" : evo.updatedAt)")
                            .font(.system(size: 13))
                            .foregroundColor(LiquidPalette.textSecondary(scheme))
                    } else if let p = store.selectedProject {
                        Text(p.repoPath)
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundColor(LiquidPalette.textMuted(scheme))
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .textSelection(.enabled)
                    }
                }
            }
            Spacer()
            if let p = store.selectedProject {
                HStack(spacing: 8) {
                    if p.hasEvolutionPlugin {
                        Button {
                            store.createStateExportItem()
                        } label: {
                            Label("Xuất state.md", systemImage: "doc.badge.arrow.up")
                        }
                        .buttonStyle(LiquidGlassButtonStyle())
                        .help("Tạo mục cải tiến cập nhật docs/evolution/state.md qua Merge (L8)")
                    }
                    Button {
                        GitInspector.openInVSCode(path: p.repoPath)
                    } label: {
                        Label("VS Code", systemImage: "chevron.left.forwardslash.chevron.right")
                    }
                    .buttonStyle(LiquidGlassButtonStyle())

                    Button {
                        GitInspector.openInTerminal(path: p.repoPath)
                    } label: {
                        Label("Terminal", systemImage: "terminal")
                    }
                    .buttonStyle(LiquidGlassButtonStyle())
                }
            }
        }
    }

    // Visual 7-Level Roadmap showing exact progress
    private func roadmapSection(_ evo: EvolutionStateSnapshot) -> some View {
        let levels = evo.levels.isEmpty ? fallbackLevels : evo.levels
        let overallPct = Int(((Double(max(0, evo.level - 1)) + Double(evo.progress) / 100.0) / 7.0) * 100.0)

        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("LỘ TRÌNH 7 CẤP CỦA SOUL")
                        .font(.system(size: 11, weight: .semibold))
                        .tracking(0.8)
                        .foregroundColor(LiquidPalette.textMuted(scheme))
                    Text("Đang ở Cấp \(evo.level) / 7 (\(evo.progress)% của cấp hiện tại · tổng lộ trình ~\(overallPct)%)")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundColor(LiquidPalette.textPrimary(scheme))
                }
                Spacer()
                Text("levels.md #\(String(evo.levelsHash.prefix(8)))")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(LiquidPalette.textMuted(scheme))
            }

            // 7-step horizontal glass roadmap
            HStack(spacing: 8) {
                ForEach(levels) { lvl in
                    let isPassed = lvl.level < evo.level
                    let isCurrent = lvl.level == evo.level
                    let isSelected = lvl.level == selectedLevelDetail

                    Button {
                        selectedLevelDetail = lvl.level
                    } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                ZStack {
                                    Circle()
                                        .fill(isPassed ? LiquidPalette.accentEmerald : (isCurrent ? LiquidPalette.accentBlue : Color.gray.opacity(0.25)))
                                        .frame(width: 22, height: 22)
                                    if isPassed {
                                        Image(systemName: "checkmark")
                                            .font(.system(size: 10, weight: .bold))
                                            .foregroundColor(.white)
                                    } else {
                                        Text("\(lvl.level)")
                                            .font(.system(size: 11, weight: .bold, design: .rounded))
                                            .foregroundColor(isCurrent ? .white : LiquidPalette.textSecondary(scheme))
                                    }
                                }
                                Spacer()
                                if isCurrent {
                                    Text("\(evo.progress)%")
                                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                                        .foregroundColor(LiquidPalette.accentBlue)
                                }
                            }
                            Text(lvl.name)
                                .font(.system(size: 12, weight: isCurrent ? .bold : .semibold))
                                .foregroundColor(LiquidPalette.textPrimary(scheme))
                                .lineLimit(2)
                                .fixedSize(horizontal: false, vertical: true)
                            if isCurrent {
                                ProgressView(value: Double(evo.progress), total: 100.0)
                                    .tint(LiquidPalette.accentBlue)
                            } else {
                                Text(isPassed ? "Đã qua" : "Sắp tới")
                                    .font(.system(size: 10.5))
                                    .foregroundColor(isPassed ? LiquidPalette.accentEmerald : LiquidPalette.textMuted(scheme))
                            }
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, minHeight: 96, alignment: .topLeading)
                        .liquidGlassCard(cornerRadius: 13, highlighted: isSelected || isCurrent)
                    }
                    .buttonStyle(.plain)
                    .pointerCursor()
                }
            }

            if let picked = levels.first(where: { $0.level == selectedLevelDetail }) {
                HStack(spacing: 10) {
                    LiquidPill(text: "Cấp \(picked.level): \(picked.name)", dotColor: picked.level <= evo.level ? LiquidPalette.accentEmerald : LiquidPalette.accentBlue)
                    Text(picked.usage)
                        .font(.system(size: 12.5))
                        .foregroundColor(LiquidPalette.textSecondary(scheme))
                    Spacer()
                    MarkdownText(picked.status)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundColor(LiquidPalette.textMuted(scheme))
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .liquidGlassCard(cornerRadius: 11)
            }
        }
        .padding(16)
        .liquidGlassCard(cornerRadius: 16)
    }

    private func level3GatesSection(_ evo: EvolutionStateSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("4 CỬA CẦN QUA CỦA CẤP \(evo.level)")
                .font(.system(size: 11, weight: .semibold))
                .tracking(0.8)
                .foregroundColor(LiquidPalette.textMuted(scheme))

            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                ForEach(evo.level3Gates) { gate in
                    let testable = LevelTracking.testSuite(forGate: gate.name) != nil
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 6) {
                            if testable {
                                Toggle("", isOn: Binding(
                                    get: { pickedGates.contains(gate.name) },
                                    set: { if $0 { pickedGates.insert(gate.name) } else { pickedGates.remove(gate.name) } }
                                ))
                                .toggleStyle(.checkbox)
                                .labelsHidden()
                                .help("Chọn để test lại cửa này trên model thật của Soul")
                            }
                            Text(gate.name.uppercased())
                                .font(.system(size: 10.5, weight: .semibold))
                                .tracking(0.6)
                                .foregroundColor(LiquidPalette.textSecondary(scheme))
                            Spacer()
                            Text("\(gate.score)/\(gate.maxScore)")
                                .font(.system(size: 14, weight: .bold, design: .rounded))
                                .foregroundColor(gateColor(gate.score))
                        }
                        ProgressView(value: Double(gate.score), total: Double(max(1, gate.maxScore)))
                            .tint(gateColor(gate.score))
                        MarkdownText("Ngưỡng: \(gate.threshold)")
                            .font(.system(size: 11))
                            .foregroundColor(LiquidPalette.textMuted(scheme))
                            .lineLimit(2)
                        MarkdownText(gate.current)
                            .font(.system(size: 11.5))
                            .foregroundColor(LiquidPalette.textSecondary(scheme))
                            .lineLimit(3)
                        Spacer(minLength: 0)
                        if let r = store.gateResults[gate.name] {
                            gateResultBadge(r)
                        } else if !testable {
                            Text(LevelTracking.untestableReason(forGate: gate.name))
                                .font(.system(size: 10.5))
                                .foregroundColor(LiquidPalette.textMuted(scheme))
                                .italic()
                        }
                    }
                    .padding(13)
                    .frame(maxWidth: .infinity, minHeight: 190, alignment: .topLeading)
                    .liquidGlassCard(cornerRadius: 14)
                }
            }
            if !pickedGates.isEmpty {
                gateTestBar
            }
        }
    }

    private func gateResultBadge(_ r: GateResult) -> some View {
        let color = r.verdict.met == true ? LiquidPalette.accentEmerald : (r.verdict.met == false ? LiquidPalette.accentCoral : LiquidPalette.accentAmber)
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text(r.verdict.met == true ? "ĐẠT NGƯỠNG" : (r.verdict.met == false ? "CHƯA ĐẠT" : "ĐÃ ĐO"))
                    .font(.system(size: 10, weight: .bold)).tracking(0.5)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(Capsule().fill(color.opacity(0.18)))
                    .foregroundColor(color)
                Text("Test lại \(StateTimelineView.timeText(r.run.recordedAt))\(r.run.detail?.model.map { " · \($0)" } ?? "")")
                    .font(.system(size: 10.5)).foregroundColor(LiquidPalette.textMuted(scheme))
            }
            Text(r.verdict.line).font(.system(size: 11)).foregroundColor(LiquidPalette.textSecondary(scheme)).lineLimit(2)
        }
    }

    /// Ticked gates → model Soul answers with → the usual measurement confirmation (cost, owner not chatting) → real run on main.
    private var gateTestBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "testtube.2").foregroundColor(LiquidPalette.accentBlue)
            Text("Test lại \(pickedGates.count) cửa trên model thật của Soul với")
                .font(.system(size: 12.5)).foregroundColor(LiquidPalette.textPrimary(scheme))
            Picker("", selection: $gateSoulModel) {
                ForEach(store.soulModelOptions, id: \.id) { o in Text(o.label).tag(o.id) }
            }
            .labelsHidden()
            .frame(width: 230)
            Button {
                store.prepareGateTest(gateNames: Array(pickedGates).sorted(), soulModel: gateSoulModel)
            } label: {
                Label("Lập kế hoạch đo", systemImage: "play.fill")
            }
            .buttonStyle(LiquidGlassButtonStyle(prominent: true))
            .disabled(gateSoulModel.isEmpty || store.round.running || store.isStopped)
            .help("Mở bảng xác nhận: số lần gọi ước tính, chi phí, kiểm sếp không chat. Chưa gọi model nào cho tới khi sếp xác nhận.")
            Spacer()
            Button("Bỏ chọn") { pickedGates = [] }.buttonStyle(LiquidGlassButtonStyle())
        }
        .padding(12)
        .liquidGlassCard(cornerRadius: 12)
        .onAppear {
            if let saved = store.rememberedModel("gate.soul"), store.soulModelOptions.contains(where: { $0.id == saved }) { gateSoulModel = saved }
            if gateSoulModel.isEmpty { gateSoulModel = store.rememberedModel("gate.soul") ?? store.soulModelOptions.first?.id ?? "" }
        }
        .onChange(of: gateSoulModel) { store.rememberModel("gate.soul", $0) }
    }

    private func waitingAndNextSection(_ evo: EvolutionStateSnapshot) -> some View {
        HStack(alignment: .top, spacing: 14) {
            // Next Steps
            VStack(alignment: .leading, spacing: 10) {
                Text("VIỆC KẾ TIẾP (STATE.MD)")
                    .font(.system(size: 11, weight: .semibold))
                    .tracking(0.8)
                    .foregroundColor(LiquidPalette.textMuted(scheme))
                VStack(spacing: 8) {
                    ForEach(evo.nextSteps.prefix(5)) { step in
                        HStack(alignment: .top, spacing: 10) {
                            Text("#\(step.index)")
                                .font(.system(size: 11.5, weight: .bold, design: .monospaced))
                                .foregroundColor(LiquidPalette.accentBlue)
                                .frame(width: 24, alignment: .leading)
                            VStack(alignment: .leading, spacing: 3) {
                                MarkdownText(step.task)
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundColor(LiquidPalette.textPrimary(scheme))
                                MarkdownText(step.nextAction)
                                    .font(.system(size: 11.5))
                                    .foregroundColor(LiquidPalette.textSecondary(scheme))
                                    .lineLimit(2)
                            }
                            Spacer()
                        }
                        .padding(11)
                        .liquidGlassCard(cornerRadius: 12)
                    }
                }
            }
            .frame(maxWidth: .infinity)

            // Waiting for owner + AI Command Dispatcher
            VStack(alignment: .leading, spacing: 10) {
                Text("CHỜ SẾP QUYẾT & GIAO LỆNH AI")
                    .font(.system(size: 11, weight: .semibold))
                    .tracking(0.8)
                    .foregroundColor(LiquidPalette.textMuted(scheme))
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(evo.waitingOwner, id: \.self) { line in
                        let on = pickedWaiting.contains(line)
                        HStack(alignment: .top, spacing: 8) {
                            Toggle("", isOn: Binding(get: { on }, set: { toggleWaiting(line, $0) }))
                                .toggleStyle(.checkbox)
                                .labelsHidden()
                            MarkdownText(line)
                                .font(.system(size: 12.5))
                                .foregroundColor(on ? LiquidPalette.textPrimary(scheme) : LiquidPalette.textSecondary(scheme))
                                .textSelection(.enabled)
                            Spacer(minLength: 4)
                        }
                        .padding(.vertical, 2)
                        .contentShape(Rectangle())
                    }
                    if !evo.waitingOwner.isEmpty {
                        HStack {
                            Text(pickedWaiting.isEmpty ? "Tích các việc muốn giao, chúng được gộp thành một lệnh." : "Đã chọn \(pickedWaiting.count) việc · gộp thành một mục")
                                .font(.system(size: 11)).foregroundColor(LiquidPalette.textMuted(scheme))
                            Spacer()
                            if !pickedWaiting.isEmpty {
                                Button("Bỏ chọn") { pickedWaiting = []; aiCommandText = "" }
                                    .buttonStyle(LiquidGlassButtonStyle()).controlSize(.small)
                            }
                            Button(pickedWaiting.count == evo.waitingOwner.count ? "Bỏ chọn tất cả" : "Chọn tất cả") {
                                if pickedWaiting.count == evo.waitingOwner.count { pickedWaiting = []; aiCommandText = "" }
                                else { pickedWaiting = evo.waitingOwner; aiCommandText = commandText(for: pickedWaiting) }
                            }
                            .buttonStyle(LiquidGlassButtonStyle()).controlSize(.small)
                        }
                    }

                    Divider().overlay(Color.white.opacity(0.08))

                    Text("GIAO LỆNH CHO AI QUẢN LÝ (VÒNG \(store.currentCycleNumber))")
                        .font(.system(size: 10, weight: .semibold))
                        .tracking(0.7)
                        .foregroundColor(LiquidPalette.textMuted(scheme))

                    TextEditor(text: $aiCommandText)
                        .font(.system(size: 12.5))
                        .frame(height: 68)
                        .scrollContentBackground(.hidden)
                        .padding(7)
                        .liquidGlassCard(cornerRadius: 10)

                    ModelPickerRow(
                        provider: $aiProvider, model: $aiModel, effort: $aiEffort,
                        providerWidth: 86, modelWidth: nil, effortWidth: 84,
                        onVerified: { store.saveDefaultAI(provider: aiProvider, model: aiModel, effort: aiShowsEffort ? aiEffort : nil) },
                        remember: "overview.command"
                    )

                    if store.checkState(aiProvider, aiModel) == nil {
                        Text("Bấm ✓ để gọi thử model trước khi giao lệnh.")
                            .font(.system(size: 11))
                            .foregroundColor(LiquidPalette.accentAmber)
                    }

                    Button {
                        let clean = aiCommandText.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !clean.isEmpty, aiChoiceConfirmed else { return }
                        let modelLabel = store.models(for: aiProvider).first { $0.id == aiModel }?.label ?? aiModel
                        store.defaultProposerProvider = aiProvider
                        store.defaultProposerModel = aiModel
                        store.defaultWorkerProvider = aiProvider
                        store.defaultWorkerModel = aiModel
                        if aiShowsEffort {
                            store.defaultProposerEffort = aiEffort
                            store.defaultWorkerEffort = aiEffort
                        }
                        let made = store.createItem(
                            title: String(clean.prefix(70)),
                            summary: "Chỉ thị từ mục Chờ sếp quyết (\(aiProvider.displayName) · \(modelLabel)):\n\n\(clean)",
                            kind: .capability
                        )
                        aiCommandText = ""
                        pickedWaiting = []
                        // The new ticket itself, not the list's first one (#44).
                        if let made { store.openItem(made.id) } else { store.destination = .improvement }
                    } label: {
                        HStack {
                            Image(systemName: "paperplane.fill")
                            Text("Giao AI chạy Đợt \(store.currentCycleNumber)")
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(LiquidGlassButtonStyle(prominent: true))
                    .disabled(aiCommandText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !aiChoiceConfirmed)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .liquidGlassCard(cornerRadius: 14)
            }
            .frame(width: 375)
        }
    }

    private func toggleWaiting(_ line: String, _ on: Bool) {
        if on { if !pickedWaiting.contains(line) { pickedWaiting.append(line) } } else { pickedWaiting.removeAll { $0 == line } }
        aiCommandText = commandText(for: pickedWaiting)
    }

    /// One line → the line itself; several → a numbered list under one instruction.
    private func commandText(for lines: [String]) -> String {
        guard lines.count > 1 else { return lines.first ?? "" }
        return "Xử lý giúp sếp \(lines.count) việc đang chờ quyết:\n" + lines.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n")
    }

    private func gitCard(_ git: GitStatusSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("GIT & WORKTREES")
                .font(.system(size: 11, weight: .semibold))
                .tracking(0.8)
                .foregroundColor(LiquidPalette.textMuted(scheme))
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
                Divider().overlay(Color.white.opacity(0.08))
                WorktreesPanel()
            }
            .padding(14)
            .liquidGlassCard(cornerRadius: 14)
        }
    }

    private func gateColor(_ score: Int) -> Color {
        if score >= 20 { return LiquidPalette.accentEmerald }
        if score >= 12 { return LiquidPalette.accentAmber }
        return LiquidPalette.accentCoral
    }

    private var fallbackLevels: [LevelInfo] {
        [
            LevelInfo(level: 1, name: "Chatbot phản xạ", usage: "Hỏi, Soul trả lời", status: "Đã qua"),
            LevelInfo(level: 2, name: "Trợ lý tri thức", usage: "Biết sếp là ai, trả lời theo ký ức", status: "Đã qua"),
            LevelInfo(level: 3, name: "Trợ lý thực thi", usage: "Ra lệnh từng việc, làm bằng công cụ thật", status: "Đang ở đây"),
            LevelInfo(level: 4, name: "Đặc vụ theo mục tiêu", usage: "Giao mục tiêu, tự chia bước, tự sửa lỗi", status: "Có nền"),
            LevelInfo(level: 5, name: "Giám sát chủ động", usage: "Chạy nền, lên tiếng đúng lúc", status: "Mới có mầm"),
            LevelInfo(level: 6, name: "Tổng chỉ huy", usage: "Điều phối đội tác tử con trong sandbox", status: "Chưa có"),
            LevelInfo(level: 7, name: "Lõi tự tiến hóa", usage: "Tự viết công cụ, tự cải thiện có đối chứng", status: "Chưa có"),
        ]
    }
}


/// Shows the measurement confirmation sheet of a gate re-test started from the Overview (the round store is a separate object,
/// so it is observed here).
struct MeasurementSheetHost: View {
    @EnvironmentObject var store: LabStore
    @ObservedObject var round: RoundStore
    @Binding var allowUnknown: Bool

    var body: some View {
        Color.clear
            .sheet(item: Binding(get: { round.pending }, set: { if $0 == nil { round.cancelPending() } })) { p in
                MeasurementConfirmSheet(round: round, pending: p, allowUnknown: $allowUnknown, replan: {
                    if let project = store.selectedProject {
                        round.prepare(project: project, item: p.item, phase: p.plan.phase, requests: p.requests,
                                      allowUnknownOwner: allowUnknown, soulModel: p.plan.soulModel)
                    }
                })
                .environmentObject(store)
                .preferredColorScheme(store.preferredScheme)
            }
    }
}
