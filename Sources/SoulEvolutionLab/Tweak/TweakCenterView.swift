import SoulLabKit
import SwiftUI

/// «Sửa My Lab»: every request with its pictures, files and checks, and the owner's decisions.
struct TweakCenterView: View {
    @Environment(\.colorScheme) private var scheme
    @EnvironmentObject var store: LabStore
    @ObservedObject private var center = TweakCenter.shared
    @State private var tab = 0
    @State private var newRule = ""
    @State private var envIdea = ""
    /// Rules unfolded to show what the AI wrote; folded they show only their title.
    @State private var envOpen: Set<String> = []
    @State private var doneOpen = false

    var body: some View { sheetBody.tweakablePopup(TweakCenter.centerPopupId, "Cả «Sửa My Lab»") }


    @ViewBuilder private var sheetBody: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "wand.and.rays").font(.system(size: 17)).foregroundColor(LiquidPalette.accentBlue)
                Text("Sửa My Lab").font(.system(size: 17, weight: .bold)).foregroundColor(LiquidPalette.textPrimary(scheme))
                Picker("", selection: $tab) {
                    Text("Yêu cầu").tag(0)
                    Text("Luật của sếp (\(center.rules.filter(\.enabled).count))").tag(1)
                    Text("Luật môi trường · AI (\(center.envRules.filter { $0.status == .active && $0.enabled }.count)\(envPending > 0 ? " · \(envPending) chờ" : ""))").tag(2)
                }
                .pickerStyle(.segmented).labelsHidden().frame(width: 520)
                .onChange(of: tab) { t in if t == 2 { center.reloadEnvRules() } }
                Spacer()
                Button {
                    if !EditModeState.shared.on { EditModeState.shared.toggle() }
                } label: { Label("Chọn vùng để sửa", systemImage: "cursorarrow.rays") }
                    .buttonStyle(LiquidGlassButtonStyle(prominent: true))
                    .help("Bật chế độ sửa ngay trong khung này. Muốn chọn ở cửa sổ chính: bấm «Ra cửa sổ chính» trên thanh chế độ sửa.")
                Button("Đóng") { center.showCenter = false }.buttonStyle(LiquidGlassButtonStyle()).keyboardShortcut(.cancelAction)
            }
            .padding(16)
            Divider()
            if tab == 0 {
                HStack(spacing: 0) {
                    requestList.frame(width: 270).editable("tweak.list", "Danh sách yêu cầu")
                    Divider()
                    if let id = center.selectedId, let req = center.request(id) {
                        TweakDetailView(req: req).id(id)
                    } else {
                        VStack(spacing: 10) {
                            Image(systemName: "cursorarrow.rays").font(.system(size: 30)).foregroundColor(LiquidPalette.textMuted(scheme))
                            Text("Bật chế độ sửa (⌥E), bấm vào vùng muốn đổi rồi gõ yêu cầu.")
                                .font(.system(size: 13)).foregroundColor(LiquidPalette.textSecondary(scheme))
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
            } else if tab == 1 {
                rulesView.editable("tweak.rules", "Luật của sếp")
            } else {
                envRulesView.editable("tweak.envRules", "Luật môi trường")
            }
        }
        .frame(width: TweakFlags.pick("t27", 1280, 1080), height: TweakFlags.pick("t27", 840, 720))
        .background(LiquidCanvasBackground())
    }

    /// Open requests first (running, waiting for the owner, failed); the ones with nothing left to decide are gathered
    /// under «Đã xong», closed until the owner opens it (or picks one of them).
    private var requestList: some View {
        let open = Array(center.requests.reversed().filter { !$0.state.isFinished })
        let done = Array(center.requests.reversed().filter { $0.state.isFinished })
        let selectedIsDone = center.selectedId.flatMap { center.request($0) }?.state.isFinished == true
        return ScrollView {
            VStack(spacing: 6) {
                if center.requests.isEmpty {
                    Text("Chưa có yêu cầu nào.").font(.system(size: 12)).foregroundColor(LiquidPalette.textMuted(scheme)).padding(.top, 20)
                } else if open.isEmpty {
                    Text("Không còn yêu cầu nào đang chờ.").font(.system(size: 12)).foregroundColor(LiquidPalette.textMuted(scheme)).padding(.vertical, 8)
                }
                if !center.awaitingBuild.isEmpty || center.buildingAll { buildAllRow }
                ForEach(open) { r in requestRow(r) }
                if !done.isEmpty {
                    Button {
                        withAnimation(.easeInOut(duration: 0.18)) { doneOpen.toggle() }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold))
                                .rotationEffect(.degrees(doneOpen || selectedIsDone ? 90 : 0))
                            Text("ĐÃ XONG (\(done.count))").font(.system(size: 10.5, weight: .semibold)).tracking(0.8)
                            Spacer()
                            Text(doneSummary(done)).font(.system(size: 10.5))
                        }
                        .foregroundColor(LiquidPalette.textMuted(scheme))
                        .padding(.horizontal, 6).padding(.top, open.isEmpty ? 0 : 10).padding(.bottom, 2)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .pointerCursor()
                    let flagged = center.flagCleanupCandidates
                    if !flagged.isEmpty { flagCleanupRow(flagged) }
                    if doneOpen || selectedIsDone {
                        ForEach(done) { r in requestRow(r, compact: true) }
                    }
                }
            }
            .padding(10)
        }
        .onChange(of: center.selectedId) { id in
            if let id, center.request(id)?.state.isFinished == true { doneOpen = true }
        }
    }

    /// «5 thay đổi còn cờ · Dọn hết cờ»: one request keeps them all; the flags the owner turned off stay.
    private func flagCleanupRow(_ flagged: [TweakRequest]) -> some View {
        let on = flagged.filter { TweakFlags.on($0.flagId) }
        let off = flagged.filter { !TweakFlags.on($0.flagId) }
        let list: ([TweakRequest]) -> String = { $0.map { "#\($0.id)" }.joined(separator: ", ") }
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Image(systemName: "flag.fill").font(.system(size: 9)).foregroundColor(LiquidPalette.accentBlue)
                Text("\(flagged.count) còn cờ").font(.system(size: 11)).lineLimit(1)
                    .foregroundColor(LiquidPalette.textSecondary(scheme))
                Spacer(minLength: 4)
                if !on.isEmpty {
                    Button { center.cleanupAllFlags() } label: {
                        Label("Dọn hết cờ", systemImage: "checkmark.seal").font(.system(size: 11, weight: .medium)).lineLimit(1).fixedSize()
                    }
                        .buttonStyle(LiquidGlassButtonStyle())
                        .controlSize(.small)
                        .help("Giữ hẳn \(list(on)): AI bỏ cờ và mã cũ, lab build, chạy test và tìm cờ còn sót; xong thì chờ sếp duyệt rồi mới áp dụng.")
                }
            }
            if !off.isEmpty {
                Text("Cờ đang tắt (\(list(off))) không dọn: bật lại, hoặc «Quay lại bản trước» nếu bỏ hẳn.")
                    .font(.system(size: 10.5)).foregroundColor(LiquidPalette.textMuted(scheme))
            }
        }
        .padding(.horizontal, 6).padding(.vertical, 4)
    }

    /// «2 đã gộp, chưa build · Build và mở lại app»: one build for the changes merged with «Chỉ gộp, build sau».
    private var buildAllRow: some View {
        let waiting = center.awaitingBuild
        let list = waiting.map { "#\($0.id)" }.joined(separator: ", ")
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "hammer.fill").font(.system(size: 10)).foregroundColor(LiquidPalette.accentAmber)
                Text(center.buildingAll ? "Đang build chung \(list)" : "\(waiting.count) đã gộp, chưa build").font(.system(size: 11.5, weight: .semibold))
                    .foregroundColor(LiquidPalette.textPrimary(scheme)).lineLimit(1)
                Spacer(minLength: 4)
                if center.buildingAll {
                    ProgressView().controlSize(.small)
                } else {
                    Button { center.buildAndRestart() } label: {
                        Label("Build và mở lại app", systemImage: "arrow.triangle.2.circlepath").font(.system(size: 11, weight: .medium)).lineLimit(1).fixedSize()
                    }
                    .buttonStyle(LiquidGlassButtonStyle(prominent: true, tint: LiquidPalette.accentAmber))
                    .controlSize(.small)
                    .help("Build một lần mã đang có trong repo lab (\(list) và mã sửa ngoài lab nếu có), rồi mở lại app.")
                }
            }
            if !center.buildingAll {
                Text("\(list) · gộp thêm hoặc chờ code ngoài xong rồi build một lần.").font(.system(size: 10.5))
                    .foregroundColor(LiquidPalette.textMuted(scheme)).lineLimit(2)
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(LiquidPalette.accentAmber.opacity(0.10)))
    }

    /// «3 áp dụng · 1 bỏ»
    private func doneSummary(_ done: [TweakRequest]) -> String {
        let applied = done.filter { $0.state == .applied }.count
        let dropped = done.filter { $0.state == .rejected }.count
        let other = done.count - applied - dropped
        return [applied > 0 ? "\(applied) áp dụng" : nil, dropped > 0 ? "\(dropped) bỏ" : nil, other > 0 ? "\(other) khác" : nil]
            .compactMap { $0 }.joined(separator: " · ")
    }

    private func requestRow(_ r: TweakRequest, compact: Bool = false) -> some View {
        let phase = TweakFlags.on("t38") ? center.phase(of: r) : nil
        return Button { center.selectedId = r.id } label: {
            VStack(alignment: .leading, spacing: compact ? 2 : 4) {
                HStack(spacing: 6) {
                    Text("#\(r.id)").font(.system(size: 11, weight: .bold, design: .monospaced)).foregroundColor(LiquidPalette.textMuted(scheme))
                    TweakStatePill(state: r.state, phase: phase)
                    if let parent = r.refines {
                        Text("↳ #\(parent)").font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                            .foregroundColor(LiquidPalette.accentBlue)
                            .help("Tinh chỉnh của #\(parent): chung cờ t\(parent).")
                    }
                    Spacer()
                    if r.awaitingBuild == true, r.state == .applied {
                        Image(systemName: "hammer").font(.system(size: 9.5)).foregroundColor(LiquidPalette.accentAmber)
                            .help("Đã gộp vào repo, chưa build: app đang chạy chưa có thay đổi này.")
                    }
                    if compact, r.flagged, r.state == .applied {
                        Image(systemName: "flag.fill").font(.system(size: 9)).foregroundColor(LiquidPalette.accentBlue)
                            .help("Còn cờ \(r.flagId): bật/tắt hoặc “Giữ hẳn” trong yêu cầu này.")
                    }
                    Text(r.lane.label).font(.system(size: 10)).foregroundColor(LiquidPalette.textMuted(scheme))
                }
                Text(r.title).font(.system(size: compact ? 11.5 : 12.5, weight: .medium))
                    .foregroundColor(compact ? LiquidPalette.textSecondary(scheme) : LiquidPalette.textPrimary(scheme))
                    .lineLimit(compact ? 1 : 2).multilineTextAlignment(.leading)
            }
            .padding(compact ? 7 : 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .liquidGlassCard(cornerRadius: 10, highlighted: center.selectedId == r.id)
            .overlay {
                if let phase {
                    ProjectPhaseBackdrop(phase: phase, cornerRadius: 10)
                        .id(phase)
                        .transition(.opacity)
                }
            }
            .animation(.easeInOut(duration: 0.35), value: phase)
            .opacity(compact && center.selectedId != r.id ? 0.85 : 1)
        }
        .buttonStyle(.plain)
        .pointerCursor()
    }

    private var envPending: Int { center.envRules.filter { $0.status == .pending }.count }

    /// Facts about the shared machine for the tickets of every project. AI-written: the owner approves, switches off or deletes.
    private var envRulesView: some View {
        let pending = center.envRules.filter { $0.status == .pending }
        let active = center.envRules.filter { $0.status == .active }
        return VStack(alignment: .leading, spacing: 10) {
            Text("Sự thật về máy và dịch vụ dùng chung (codex-server, cổng, Docker, Tailscale…) cho AI lập kế hoạch, code và review mọi project. AI viết và đối chiếu với tệp thật; người code, người review cũng đề xuất được. Sếp duyệt thì luật mới vào brief.")
                .font(.system(size: 12.5)).foregroundColor(LiquidPalette.textSecondary(scheme))
            HStack {
                TextField("Nhờ AI thêm luật, ví dụ: cách app trong Docker đọc file ở máy", text: $envIdea)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { center.writeEnvRules(envIdea); envIdea = "" }
                Button(center.envWriting ? "AI đang viết…" : "Nhờ AI thêm") { center.writeEnvRules(envIdea); envIdea = "" }
                    .buttonStyle(LiquidGlassButtonStyle(prominent: true))
                    .disabled(center.envWriting || envIdea.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            if !center.envMessage.isEmpty {
                Text(center.envMessage).font(.system(size: 11.5)).foregroundColor(LiquidPalette.textMuted(scheme)).textSelection(.enabled)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    if !pending.isEmpty {
                        Text("Chờ sếp duyệt (\(pending.count))").font(.system(size: 12, weight: .semibold)).foregroundColor(LiquidPalette.accentAmber)
                        ForEach(pending) { rule in envRow(rule) }
                    }
                    Text("Đang dùng (\(active.filter(\.enabled).count)/\(active.count))").font(.system(size: 12, weight: .semibold))
                        .foregroundColor(LiquidPalette.textPrimary(scheme)).padding(.top, pending.isEmpty ? 0 : 8)
                    ForEach(active) { rule in envRow(rule) }
                }
            }
        }
        .padding(16)
    }

    private func envRow(_ rule: EnvRule) -> some View {
        let open = envOpen.contains(rule.id)
        let scope = rule.projects.isEmpty ? "mọi project" : rule.projects.joined(separator: ", ")
        let roles = rule.roles.isEmpty ? "mọi vai" : rule.roles.compactMap { EnvRuleRole(rawValue: $0)?.label }.joined(separator: ", ")
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                if rule.status == .active {
                    Toggle("", isOn: Binding(get: { rule.enabled }, set: { center.setEnvRule(rule, enabled: $0) })).labelsHidden()
                }
                Button {
                    withAnimation(.easeInOut(duration: 0.15)) { if open { envOpen.remove(rule.id) } else { envOpen.insert(rule.id) } }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold))
                            .rotationEffect(.degrees(open ? 90 : 0))
                            .foregroundColor(LiquidPalette.textMuted(scheme))
                        Text(rule.heading).font(.system(size: 13, weight: .semibold))
                            .foregroundColor(rule.enabled || rule.status == .pending ? LiquidPalette.textPrimary(scheme) : LiquidPalette.textMuted(scheme))
                        Text(scope).font(.system(size: 10.5)).foregroundColor(LiquidPalette.textMuted(scheme))
                        Spacer()
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain).pointerCursor()
                if rule.status == .pending {
                    Button("Duyệt") { center.approveEnvRule(rule) }.buttonStyle(LiquidGlassButtonStyle(prominent: true))
                    Button("Bỏ") { center.deleteEnvRule(rule) }.buttonStyle(LiquidGlassButtonStyle())
                } else {
                    Button { center.deleteEnvRule(rule) } label: { Image(systemName: "trash") }
                        .buttonStyle(.plain).foregroundColor(LiquidPalette.accentCoral).pointerCursor()
                }
            }
            if open {
                VStack(alignment: .leading, spacing: 4) {
                    Text(rule.text).font(.system(size: 12.5)).foregroundColor(LiquidPalette.textPrimary(scheme)).textSelection(.enabled)
                    Text("\(scope) · \(roles) · \(rule.author)\(rule.source.isEmpty ? "" : " · nguồn: \(rule.source)")")
                        .font(.system(size: 10.5)).foregroundColor(LiquidPalette.textMuted(scheme)).textSelection(.enabled)
                }
                .padding(.leading, rule.status == .active ? 52 : 16)
            }
        }
        .padding(10)
        .liquidGlassCard(cornerRadius: 10)
    }

    private var rulesView: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Mỗi lần sếp bỏ hoặc chỉnh lại một thay đổi, câu dặn có thể thành luật. Luật đang bật đi kèm mọi yêu cầu sửa sau.")
                .font(.system(size: 12.5)).foregroundColor(LiquidPalette.textSecondary(scheme))
            HStack {
                TextField("Thêm luật, ví dụ: chữ hiện cho sếp luôn tiếng Việt", text: $newRule)
                    .textFieldStyle(.roundedBorder)
                Button("Thêm") { center.addRule(newRule); newRule = "" }
                    .buttonStyle(LiquidGlassButtonStyle(prominent: true))
                    .disabled(newRule.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            ScrollView {
                VStack(spacing: 6) {
                    ForEach(center.rules) { rule in
                        HStack(spacing: 10) {
                            Toggle("", isOn: Binding(get: { rule.enabled }, set: { center.setRule(rule, enabled: $0) })).labelsHidden()
                            VStack(alignment: .leading, spacing: 2) {
                                Text(rule.text).font(.system(size: 12.5)).foregroundColor(LiquidPalette.textPrimary(scheme))
                                Text(rule.fromTweak.map { "từ yêu cầu #\($0)" } ?? "sếp thêm tay")
                                    .font(.system(size: 10.5)).foregroundColor(LiquidPalette.textMuted(scheme))
                            }
                            Spacer()
                            Button { center.deleteRule(rule) } label: { Image(systemName: "trash") }
                                .buttonStyle(.plain).foregroundColor(LiquidPalette.accentCoral).pointerCursor()
                        }
                        .padding(10)
                        .liquidGlassCard(cornerRadius: 10)
                    }
                }
            }
        }
        .padding(16)
    }
}

extension TweakState {
    /// Bước của project tương ứng với trạng thái yêu cầu (nil: không đang ở bước nào).
    var phase: ProjectPhase? {
        switch self {
        case .planning: return .planning
        case .working: return .coding
        case .checking, .applying: return .measuring
        default: return nil
        }
    }
}

extension TweakCenter {
    /// Bước đang chạy của yêu cầu: lượt review riêng (đang chờ sếp duyệt) tính là «Đang review».
    func phase(of req: TweakRequest) -> ProjectPhase? {
        reviewing.contains(req.id) ? .reviewing : req.state.phase
    }
}

struct TweakStatePill: View {
    let state: TweakState
    var phase: ProjectPhase? = nil
    var body: some View {
        let color: Color = {
            if TweakFlags.on("t38"), let phase = phase ?? state.phase { return phase.color }
            switch state {
            case .ready, .awaitingPlan: return LiquidPalette.accentAmber
            case .applied, .ticketed: return LiquidPalette.accentEmerald
            case .failed: return LiquidPalette.accentCoral
            case .rejected, .rolledBack: return .gray
            default: return LiquidPalette.accentBlue
            }
        }()
        return HStack(spacing: 4) {
            PulsingDot(color: color, size: 6, active: state.isActive || (TweakFlags.on("t38") && phase != nil))
            Text(state.label).font(.system(size: 10.5, weight: .semibold))
        }
        .foregroundColor(color)
        .padding(.horizontal, 7).padding(.vertical, 2)
        .background(Capsule().fill(color.opacity(0.14)))
    }
}

struct TweakDetailView: View {
    @Environment(\.colorScheme) private var scheme
    @EnvironmentObject var store: LabStore
    @ObservedObject private var center = TweakCenter.shared
    let req: TweakRequest
    @State private var feedback = ""
    @State private var reason = ""
    @State private var asRule = true
    @State private var mode: Int? = nil   // 1 = chỉnh lại, 2 = bỏ, 3 = xác nhận áp dụng, 4 = tinh chỉnh (đã áp dụng)

    private var phase: ProjectPhase? { TweakFlags.on("t38") ? center.phase(of: req) : nil }

    /// The change whose flag this one sits behind: itself, or the one it refines.
    private var flagOwner: TweakRequest { TweakRefine.root(of: req, in: center.requests) ?? req }
    @State private var replanning = false
    @State private var applyBump: ProjectVersion.Bump = TweakFlags.pick("t39", .none, .patch)
    @State private var applyMode: ProjectVersion.WriteMode = .tag
    /// «Build và mở lại app ngay» or «Chỉ gộp, build sau» (several changes, or code being written outside, then one build).
    @State private var buildNow = TweakFlags.pick("t39", false, true)
    @State private var applyVersion: ProjectVersion?
    @State private var applyVersionLoaded = false
    @State private var planNote = ""
    @State private var diffFiles: [PatchFile]?
    @State private var diffFile: String?
    /// The review points ticked for «Chỉnh lại theo review», per request and round (nil: the ones worth fixing).
    @State private var reviewPicks: [String: Set<Int>] = [:]
    @State private var reviewFull = false
    /// The reviewer the owner picks (remembered under «tweak.review»; the ticket reviewer the first time).
    @State private var reviewProvider: WorkerProvider = .claude
    @State private var reviewModel = ""
    @State private var reviewEffort: WorkerEffort = .medium
    @State private var stepLog: [LoggedStep] = []
    @State private var stepLive: [String: String] = [:]
    @State private var stepSeq = 0
    /// The Before / After / difference pictures open in the slider popup (#43) instead of Preview.
    @State private var viewing: ImageCarousel?

    private struct LoggedStep: Identifiable {
        let id: String
        var step: TweakStep
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                header.editable("tweak.header", "Đầu yêu cầu")
                if !req.steps.isEmpty || (TweakFlags.on("t37") && !stepLog.isEmpty) { steps.editable("tweak.steps", "Các bước chạy") }
                // Once applied, what is left to do (settle with a commit, switch the flag, go back) comes first, not after the pictures.
                // The same for a checklist waiting to be approved: it is the one thing to do.
                if req.state == .applied || req.state == .awaitingPlan { actions.editable("tweak.actions", "Nút quyết định") }
                if let plan = req.plan, plan.approved { approvedChecklist(plan) }
                if req.state.isActive {
                    AutoScrollLog(text: center.logText(req.id), placeholder: "(Đang chờ AI bắt đầu…)", height: 170,
                                  running: req.state.isActive, since: req.startedAt)
                        .background {
                            if let phase {
                                LiveLogPhaseBackdrop(phase: phase, cornerRadius: 6)
                                    .padding(EdgeInsets(top: 40, leading: 10, bottom: 10, trailing: 10))
                                    .id(phase)
                                    .transition(.opacity)
                            }
                        }
                        .animation(.easeInOut(duration: 0.35), value: phase)
                }
                if !req.error.isEmpty {
                    Text(req.error).font(.system(size: 12, design: .monospaced)).foregroundColor(LiquidPalette.accentCoral)
                        .textSelection(.enabled).padding(10).frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 10).fill(LiquidPalette.accentCoral.opacity(0.10)))
                }
                ForEach(req.items) { item in itemView(item) }
                if !req.summary.isEmpty {
                    section("AI NÓI") {
                        Text((try? AttributedString(markdown: req.summary, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
                             ?? AttributedString(req.summary)).font(.system(size: 12.5)).foregroundColor(LiquidPalette.textPrimary(scheme)).textSelection(.enabled)
                    }
                }
                if req.lane == .quick, req.review != nil || (req.state == .ready && !req.changedFiles.isEmpty) {
                    reviewSection(req.review).editable("tweak.review", "Review của AI")
                }
                if req.lane == .config, !req.configPayload.isEmpty { configPreview }
                if !req.changedFiles.isEmpty { files.editable("tweak.files", "File đã đổi") }
                if let files = diffFiles, !files.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("DIFF").font(.system(size: 10.5, weight: .semibold)).tracking(0.8).foregroundColor(LiquidPalette.textMuted(scheme))
                        PatchDiffView(files: files, selection: $diffFile, minHeight: 300, listWidth: 220)
                    }
                }
                if req.state != .applied, req.state != .awaitingPlan { actions.editable("tweak.actions", "Nút quyết định") }
            }
            .padding(18)
        }
        .sheet(item: $viewing) { ImageSliderSheet(carousel: $0).preferredColorScheme(scheme) }
        // The diff is read from git once the change exists, and again when it moves (merged, reverted, reworked).
        .task(id: "\(req.state.rawValue)-\(req.branch)-\(req.mergeCommit)-\(req.feedback.count)") {
            guard req.lane == .quick, !req.state.isActive, !req.branch.isEmpty || !req.mergeCommit.isEmpty else { diffFiles = nil; return }
            let text = center.diffText(req.id)
            diffFiles = PatchFile.split(text)
        }
        .onAppear {
            // The picker brings back the last reviewer chosen here after this default.
            let r = store.ticketReviewer
            reviewProvider = r.provider
            reviewModel = r.model
            reviewEffort = r.effort
        }
        .onAppear { syncStepLog() }
        .onChange(of: req.steps) { _ in syncStepLog() }
        .onChange(of: req.id) { _ in
            stepLog = []; stepLive = [:]
            syncStepLog()
        }
    }

    /// Keeps every step of every round in order: a step that runs again (a rework, a new review) is added as a new row, not written over the old one.
    private func syncStepLog() {
        var log = stepLog, live = stepLive
        if req.steps.isEmpty {
            live = [:]
            for i in log.indices where log[i].step.status == .running { log[i].step.status = .skipped }
        }
        for s in req.steps {
            if let key = live[s.id], let i = log.firstIndex(where: { $0.id == key }) {
                let was = log[i].step.status
                let restarted = (was == .done || was == .failed || was == .skipped) && (s.status == .running || s.status == .pending)
                if !restarted { log[i].step = s; continue }
            }
            stepSeq += 1
            let key = "\(s.id)#\(stepSeq)"
            log.append(LoggedStep(id: key, step: s))
            live[s.id] = key
        }
        stepLog = log
        stepLive = live
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text("#\(req.id)").font(.system(size: 13, weight: .bold, design: .monospaced)).foregroundColor(LiquidPalette.textMuted(scheme))
                TweakStatePill(state: req.state, phase: phase)
                if let phase {
                    Text(phase.label)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(phase.color)
                        .id(phase)
                        .transition(.opacity)
                }
                LiquidPill(text: req.lane.label, dotColor: LiquidPalette.accentBlue, tint: LiquidPalette.accentBlue)
                if flagOwner.flagged {
                    LiquidPill(text: "cờ \(req.flagId) · \(TweakFlags.on(req.flagId) ? "bật" : "tắt")" + (req.refines != nil ? " · chung với #\(flagOwner.id)" : ""),
                               dotColor: LiquidPalette.accentEmerald, tint: LiquidPalette.accentEmerald)
                }
                Spacer()
                if let d = req.durationSeconds { Text(TweakTiming.text(d)).font(.system(size: 11)).foregroundColor(LiquidPalette.textMuted(scheme)) }
                if !req.model.isEmpty { Text([req.provider, req.model, req.effort].filter { !$0.isEmpty }.joined(separator: " · ")).font(.system(size: 11, design: .monospaced)).foregroundColor(LiquidPalette.textMuted(scheme)) }
            }
            .animation(.easeInOut(duration: 0.35), value: phase)
            Text(req.title).font(.system(size: 15, weight: .semibold)).foregroundColor(LiquidPalette.textPrimary(scheme))
            Text(req.laneReason).font(.system(size: 11.5)).foregroundColor(LiquidPalette.textSecondary(scheme))
            refineLinks
            if !req.feedback.isEmpty {
                Text("Sếp đã dặn chỉnh: " + req.feedback.joined(separator: " · ")).font(.system(size: 11.5)).foregroundColor(LiquidPalette.textSecondary(scheme))
            }
        }
    }

    /// «Tinh chỉnh của #15» / «Đã tinh chỉnh: #22, #26»: one click to the other members of the family.
    @ViewBuilder private var refineLinks: some View {
        let others = req.refines.map { parent in [parent] } ?? TweakRefine.refinements(of: req.id, in: center.requests).map(\.id)
        if !others.isEmpty {
            HStack(spacing: 6) {
                Text(req.refines != nil ? "Tinh chỉnh của" : "Đã tinh chỉnh:").font(.system(size: 11.5)).foregroundColor(LiquidPalette.textSecondary(scheme))
                ForEach(others, id: \.self) { id in
                    Button("#\(id) · \(center.request(id)?.state.label ?? "")") { center.selectedId = id }
                        .buttonStyle(.link).font(.system(size: 11.5))
                }
            }
        }
    }

    /// The one-line «apply» row is the umbrella of the phase rows («apply.merge», «apply.build»…): hidden when they exist.
    private var visibleSteps: [TweakStep] {
        let hasPhases = req.steps.contains { $0.id.hasPrefix("apply.") }
        return req.steps.filter { !(hasPhases && $0.id == "apply") }
    }

    /// «12 giây» running (ticks each second) or the time it took.
    @ViewBuilder
    private func stepClock(_ s: TweakStep) -> some View {
        if s.status == .running, let t0 = s.startedAt {
            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                Text("\(max(0, Int(ctx.date.timeIntervalSince(t0)))) giây").monospacedDigit()
                    .font(.system(size: 11.5, weight: .semibold)).foregroundColor(LiquidPalette.accentBlue)
            }
        } else if let sec = s.seconds, sec > 0 {
            Text("\(sec) giây").monospacedDigit().font(.system(size: 11.5)).foregroundColor(LiquidPalette.textMuted(scheme))
        }
    }

    /// Every round's steps in the order they ran; the «apply» umbrella row is hidden once its phase rows exist.
    private var loggedSteps: [LoggedStep] {
        let hasPhases = stepLog.contains { $0.step.id.hasPrefix("apply.") }
        return stepLog.filter { !(hasPhases && $0.step.id == "apply") }
    }

    private func stepRow(_ s: TweakStep) -> some View {
        HStack(spacing: 8) {
            stepIcon(s).frame(width: 16)
            Text(s.title).font(.system(size: 12.5)).foregroundColor(LiquidPalette.textPrimary(scheme))
            stepClock(s)
            if !s.detail.isEmpty {
                Text(s.detail).font(.system(size: 11.5)).foregroundColor(LiquidPalette.textMuted(scheme)).lineLimit(2)
            }
            Spacer()
        }
    }

    private var steps: some View {
        VStack(alignment: .leading, spacing: 5) {
            if TweakFlags.on("t37") {
                ForEach(loggedSteps) { row in stepRow(row.step) }
            } else {
                ForEach(visibleSteps) { s in stepRow(s) }
            }
        }
        .padding(12)
        .liquidGlassCard(cornerRadius: 10)
    }

    @ViewBuilder
    private func stepIcon(_ step: TweakStep) -> some View {
        switch step.status {
        case .running:
            if TweakFlags.on("t38") {
                PulsingDot(color: (step.id == "review" ? ProjectPhase.reviewing : req.state.phase)?.color ?? LiquidPalette.accentBlue, size: 6, active: true)
            } else {
                ProgressView().scaleEffect(0.5)
            }
        case .done: Image(systemName: "checkmark.circle.fill").foregroundColor(LiquidPalette.accentEmerald)
        case .failed: Image(systemName: "xmark.octagon.fill").foregroundColor(LiquidPalette.accentCoral)
        case .skipped: Image(systemName: "minus.circle").foregroundColor(LiquidPalette.textMuted(scheme))
        case .pending: Image(systemName: "circle").foregroundColor(LiquidPalette.textMuted(scheme))
        }
    }

    private func itemView(_ item: TweakItem) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                if let a = item.anchor {
                    Text(a.title).font(.system(size: 12.5, weight: .semibold)).foregroundColor(LiquidPalette.accentBlue)
                    Text("\(a.repoRelativePath):\(a.line)").font(.system(size: 10.5, design: .monospaced)).foregroundColor(LiquidPalette.textMuted(scheme))
                }
                Spacer()
                if let r = item.changedRatio {
                    Text(String(format: "%.1f%% điểm ảnh đổi", r * 100)).font(.system(size: 10.5)).foregroundColor(LiquidPalette.textMuted(scheme))
                }
            }
            if !item.text.isEmpty { Text(item.text).font(.system(size: 12.5)).foregroundColor(LiquidPalette.textPrimary(scheme)) }
            if item.beforeImage != nil || item.afterImage != nil {
                HStack(alignment: .top, spacing: 10) {
                    picture("Trước", item.beforeImage, of: item)
                    picture("Sau", item.afterImage, of: item)
                    if item.diffImage != nil { picture("Chỗ khác (tô đỏ)", item.diffImage, of: item) }
                }
            }
        }
        .padding(12)
        .liquidGlassCard(cornerRadius: 10)
    }

    /// Before, After and the difference of one region, in the order they sit on the card.
    private func carouselItems(_ item: TweakItem) -> [ImageCarousel.Item] {
        let region = item.anchor?.title ?? ""
        return [("Trước", item.beforeImage), ("Sau", item.afterImage), ("Chỗ khác (tô đỏ)", item.diffImage)]
            .compactMap { label, path in path.map { ImageCarousel.Item(id: label, path: $0, title: label, subtitle: region) } }
    }

    private func picture(_ label: String, _ path: String?, of item: TweakItem) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label.uppercased()).font(.system(size: 9.5, weight: .semibold)).tracking(0.8).foregroundColor(LiquidPalette.textMuted(scheme))
            if let path, let image = NSImage(contentsOfFile: path) {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fit)
                    .frame(maxWidth: .infinity, maxHeight: 220)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .onTapGesture { viewing = ImageCarousel(items: carouselItems(item), startingAtId: label) }
                    .pointerCursor()
                    .help("Bấm để xem lớn (← → chuyển Trước / Sau)")
            } else {
                RoundedRectangle(cornerRadius: 6).fill(Color.gray.opacity(0.12)).frame(height: 80)
                    .overlay(Text(req.state.isActive ? "đang chờ" : "không có ảnh").font(.system(size: 11)).foregroundColor(LiquidPalette.textMuted(scheme)))
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var files: some View {
        section("FILE ĐÃ ĐỔI (\(req.changedFiles.count))") {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(req.changedFiles, id: \.self) { f in
                    HStack(spacing: 6) {
                        Text(f).font(.system(size: 11.5, design: .monospaced)).foregroundColor(LiquidPalette.textPrimary(scheme))
                        if req.protectedFiles.contains(f) {
                            LiquidPill(text: "phần bảo vệ", dotColor: LiquidPalette.accentCoral, tint: LiquidPalette.accentCoral)
                        } else if req.outOfScopeFiles.contains(f) {
                            LiquidPill(text: "ngoài vùng đã chọn", dotColor: LiquidPalette.accentAmber, tint: LiquidPalette.accentAmber)
                        }
                    }
                }
                if !req.reproTests.isEmpty {
                    Label(req.reproProved ? "Test tái hiện: hỏng trên mã cũ, qua trên mã mới (\(req.reproTests.joined(separator: ", ")))"
                                          : "Test mới chưa chứng minh bắt đúng lỗi (\(req.reproTests.joined(separator: ", ")))",
                          systemImage: req.reproProved ? "checkmark.seal.fill" : "exclamationmark.triangle")
                        .font(.system(size: 11.5))
                        .foregroundColor(req.reproProved ? LiquidPalette.accentEmerald : LiquidPalette.accentAmber)
                        .padding(.top, 4)
                }
            }
        }
    }

    private var reviewKey: String { "\(req.id)-\(req.review?.round ?? 0)" }

    /// Model · ✓ · «Review»: only on a change waiting for the owner, and never two at once for one request.
    @ViewBuilder private var reviewRunner: some View {
        if req.state == .ready, !req.changedFiles.isEmpty, !req.branch.isEmpty {
            let running = center.reviewing.contains(req.id)
            HStack(spacing: 8) {
                ModelPickerRow(provider: $reviewProvider, model: $reviewModel, effort: $reviewEffort, providerWidth: 96, modelWidth: 185,
                               effortWidth: 100, remember: "tweak.review")
                Button { center.review(req.id, provider: reviewProvider, model: reviewModel, effort: reviewEffort) } label: {
                    Label(running ? "Đang review…" : (req.review?.verdict.isEmpty == false ? "Review lại" : "Review"), systemImage: "eye.circle")
                }
                .buttonStyle(LiquidGlassButtonStyle(prominent: req.review == nil))
                .disabled(running || reviewModel.isEmpty)
                .help("Model này đọc thay đổi (diff, ảnh trước/sau, lời dặn của sếp) và nêu ý theo luật review của ticket. Không sửa mã, không chặn «Áp dụng».")
                Spacer()
            }
            if reviewProvider.rawValue == req.provider && reviewModel == req.model {
                Text("Đây là model đã code thay đổi này: nên chọn model khác để có người đọc độc lập.")
                    .font(.system(size: 11.5)).foregroundColor(LiquidPalette.accentAmber)
            }
        }
    }

    private func picked(_ review: TweakReview) -> Set<Int> {
        reviewPicks[reviewKey] ?? Set(review.pointsToFix.map(\.index))
    }

    private func severityColor(_ s: ReviewFinding.Severity) -> Color {
        switch s {
        case .major: return LiquidPalette.accentCoral
        case .medium: return LiquidPalette.accentAmber
        default: return LiquidPalette.textMuted(scheme)
        }
    }

    /// Optional review: pick a model and ask; then its verdict, its points (ticked ones go into «Chỉnh lại»), the full text folded.
    private func reviewSection(_ last: TweakReview?) -> some View {
        section("REVIEW (TUỲ CHỌN)" + (last.map { $0.round < req.feedback.count } == true ? " · KẾT QUẢ CỦA VÒNG TRƯỚC" : "")) {
            VStack(alignment: .leading, spacing: 8) {
                reviewRunner
                if let last { reviewResult(last) }
            }
        }
    }

    private func reviewResult(_ review: TweakReview) -> some View {
        let stale = review.round < req.feedback.count
        let verdict: (String, Color) = switch review.verdict {
        case "accept": ("đạt", LiquidPalette.accentEmerald)
        case "revise": ("nên chỉnh", LiquidPalette.accentAmber)
        case "reject": ("sai hướng", LiquidPalette.accentCoral)
        case "": ("không chạy", LiquidPalette.textMuted(scheme))
        default: ("chưa rõ", LiquidPalette.textMuted(scheme))
        }
        return VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    LiquidPill(text: verdict.0, dotColor: verdict.1, tint: verdict.1)
                    if !review.model.isEmpty {
                        Text([review.provider, review.model].filter { !$0.isEmpty }.joined(separator: " · "))
                            .font(.system(size: 11, design: .monospaced)).foregroundColor(LiquidPalette.textMuted(scheme))
                    }
                    Spacer()
                }
                if !review.note.isEmpty {
                    Text(review.note).font(.system(size: 12)).foregroundColor(LiquidPalette.textSecondary(scheme)).fixedSize(horizontal: false, vertical: true)
                }
                if review.verdict == "accept" && review.findings.isEmpty {
                    Text("Không có ý nào cần sửa.").font(.system(size: 12)).foregroundColor(LiquidPalette.textSecondary(scheme))
                }
                ForEach(review.findings, id: \.index) { f in
                    HStack(alignment: .top, spacing: 8) {
                        if req.state == .ready && !stale {
                            Toggle("", isOn: Binding(get: { picked(review).contains(f.index) },
                                                     set: { on in
                                                         var s = picked(review)
                                                         if on { s.insert(f.index) } else { s.remove(f.index) }
                                                         reviewPicks[reviewKey] = s
                                                     }))
                                .labelsHidden().toggleStyle(.checkbox)
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text("\(f.index). \(f.severity.rawValue)").font(.system(size: 11, weight: .bold)).foregroundColor(severityColor(f.severity))
                                if f.outOfScope { Text("ngoài phạm vi").font(.system(size: 10.5)).foregroundColor(LiquidPalette.textMuted(scheme)) }
                                if f.skippable { Text("có thể bỏ qua").font(.system(size: 10.5)).foregroundColor(LiquidPalette.textMuted(scheme)) }
                            }
                            Text(f.headline).font(.system(size: 12.5)).foregroundColor(LiquidPalette.textPrimary(scheme))
                                .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                            if !f.location.isEmpty {
                                Text(f.location).font(.system(size: 10.5, design: .monospaced)).foregroundColor(LiquidPalette.textMuted(scheme))
                            }
                        }
                    }
                }
                if !review.text.isEmpty {
                    DisclosureGroup(isExpanded: $reviewFull) {
                        Text((try? AttributedString(markdown: review.text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
                             ?? AttributedString(review.text))
                            .font(.system(size: 12)).foregroundColor(LiquidPalette.textPrimary(scheme)).textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } label: {
                        Text("Toàn văn review").font(.system(size: 11.5)).foregroundColor(LiquidPalette.textSecondary(scheme))
                    }
                }
                if req.state == .ready && !stale && !review.findings.isEmpty && !center.reviewing.contains(req.id) {
                    let chosen = review.findings.filter { picked(review).contains($0.index) }
                    HStack {
                        Spacer()
                        Button {
                            feedback = "Sửa theo review (\(review.model)):\n" + chosen.map { "- [\($0.severity.rawValue)] \($0.displayText)" }.joined(separator: "\n")
                            asRule = false
                            mode = 1
                        } label: { Label("Chỉnh lại theo review (\(chosen.count) ý)", systemImage: "arrow.uturn.backward") }
                            .buttonStyle(LiquidGlassButtonStyle(prominent: review.verdict == "revise"))
                            .disabled(chosen.isEmpty)
                            .help("Điền các ý đã tick vào ô «Chỉnh lại» bên dưới: sếp sửa hoặc thêm lời dặn rồi bấm Gửi.")
                    }
                }
        }
    }

    private var configPreview: some View {
        let slots = (try? JSONDecoder().decode([ProjectSlot].self, from: Data(req.configPayload.utf8))) ?? []
        return section("Ô RIÊNG SAU KHI ÁP DỤNG (\(slots.count))") {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(slots) { s in
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: s.kind.icon).foregroundColor(LiquidPalette.accentBlue).frame(width: 16)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(s.title) · \(s.place.label) · \(s.kind.label)").font(.system(size: 12.5, weight: .semibold))
                            Text(s.value).font(.system(size: 11, design: .monospaced)).foregroundColor(LiquidPalette.textSecondary(scheme)).textSelection(.enabled)
                            if !s.note.isEmpty { Text(s.note).font(.system(size: 11)).foregroundColor(LiquidPalette.textMuted(scheme)) }
                        }
                    }
                }
                Text("Ô “Kết quả lệnh” và “Con số” tự chạy lệnh trong repo mỗi lần mở màn: đọc kỹ lệnh trước khi áp dụng.")
                    .font(.system(size: 11)).foregroundColor(LiquidPalette.accentAmber)
            }
        }
    }

    @ViewBuilder
    private var actions: some View {
        VStack(alignment: .leading, spacing: 10) {
            switch req.state {
            case .ready:
                if req.lane == .quick && req.changedFiles.isEmpty {
                    HStack {
                        Text("AI không sửa file nào.").font(.system(size: 12.5)).foregroundColor(LiquidPalette.textSecondary(scheme))
                        Spacer()
                        Button("Đóng yêu cầu") { center.reject(req.id, reason: "", asRule: false) }.buttonStyle(LiquidGlassButtonStyle())
                        Button("Chuyển thành ticket") { center.convertToTicket(req.id) }.buttonStyle(LiquidGlassButtonStyle())
                    }
                } else {
                    if req.blockedByProtected {
                        Text("Thay đổi chạm phần được bảo vệ: không áp dụng nhanh được. Chuyển thành ticket để có kế hoạch và review.")
                            .font(.system(size: 12)).foregroundColor(LiquidPalette.accentCoral)
                    } else if req.needsScopeConfirmation {
                        Toggle(isOn: Binding(get: { center.scopeConfirmed.contains(req.id) },
                                             set: { if $0 { center.scopeConfirmed.insert(req.id) } else { center.scopeConfirmed.remove(req.id) } })) {
                            VStack(alignment: .leading, spacing: 2) {
                                if !req.outOfScopeFiles.isEmpty {
                                    Text("Đồng ý sửa cả file ngoài vùng đã chọn: \(req.outOfScopeFiles.joined(separator: ", "))").font(.system(size: 12))
                                }
                                if let g = req.guardedFiles, !g.isEmpty {
                                    Text("Đồng ý sửa giao diện khung «Sửa My Lab» (\(g.map { ($0 as NSString).lastPathComponent }.joined(separator: ", "))). Hỏng thì tắt cờ \(req.flagId) hoặc «Quay lại bản trước».")
                                        .font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }
                    }
                    if let failed = req.steps.first(where: { $0.id == "apply" && $0.status == .failed }), req.state == .ready {
                        // «Áp dụng» refused (the lab's code moved on and the same lines changed): say so here, next to the button.
                        VStack(alignment: .leading, spacing: 6) {
                            Label("Lần áp dụng trước không được", systemImage: "exclamationmark.triangle.fill")
                                .font(.system(size: 12.5, weight: .bold)).foregroundColor(LiquidPalette.accentCoral)
                            Text(failed.detail).font(.system(size: 12)).foregroundColor(LiquidPalette.textSecondary(scheme))
                                .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                            HStack(spacing: 8) {
                                Button { center.retry(req.id, keepPlan: true, carry: true) } label: { Label("Làm lại trên mã mới", systemImage: "arrow.clockwise") }
                                    .buttonStyle(LiquidGlassButtonStyle(prominent: true, tint: LiquidPalette.accentAmber))
                                    .help("Đặt lại thay đổi cũ lên mã hiện tại của repo lab: chỗ nào tự khớp thì không cần AI, chỗ vướng thì AI chỉ gỡ chỗ vướng. Rồi build, chụp lại và review. Không đặt được thì AI làm lại từ đầu.")
                                Spacer()
                            }
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 10).fill(LiquidPalette.accentCoral.opacity(0.08)))
                    }
                    HStack(spacing: 8) {
                        Button {
                            // Code asks first (what will happen, which version); a panel config has nothing to confirm.
                            if req.lane == .config { center.apply(req.id) } else { mode = 3 }
                        } label: { Label(req.lane == .config ? "Áp dụng" : "Áp dụng và mở lại app", systemImage: "checkmark") }
                            .buttonStyle(LiquidGlassButtonStyle(prominent: true, tint: LiquidPalette.accentEmerald))
                            .disabled(req.blockedByProtected || (req.needsScopeConfirmation && !center.scopeConfirmed.contains(req.id)) || center.applyBlocker(req.id) != nil)
                            .help(center.applyBlocker(req.id) ?? (store.isRunningSomething ? "Đang có việc chạy: app sẽ mở lại khi việc đó xong." : "Gộp vào repo lab, build app rồi mở lại đúng màn này."))
                        if req.lane == .quick, req.items.contains(where: { $0.anchor != nil && $0.afterImage == nil }) {
                            Button { center.recapture(req.id) } label: { Label("Chụp lại", systemImage: "camera") }
                                .buttonStyle(LiquidGlassButtonStyle())
                                .help("Chụp lại vùng trên bản build của yêu cầu này (tự thử 2 lần).")
                        }
                        if req.lane == .quick {
                            Button { center.openPreview(req.id) } label: { Label("Mở bản xem thử", systemImage: "eye") }
                                .buttonStyle(LiquidGlassButtonStyle())
                                .help("Mở bản mới trên bản sao dữ liệu để bấm thử. Bản này không ghi gì vào repo thật.")
                        }
                        Button { mode = 1 } label: { Label("Chỉnh lại", systemImage: "arrow.uturn.backward") }.buttonStyle(LiquidGlassButtonStyle())
                        Button { mode = 2 } label: { Label("Bỏ", systemImage: "xmark") }.buttonStyle(LiquidGlassButtonStyle())
                        Spacer()
                        if req.lane == .quick {
                            Button("Chuyển thành ticket") { center.convertToTicket(req.id) }.buttonStyle(LiquidGlassButtonStyle())
                        }
                    }
                    if mode == 3 {
                        applyConfirm
                    } else if mode == 1 {
                        OwnerNoteBox(title: "SẾP DẶN CHỈNH LẠI", placeholder: "Ví dụ: nhỏ hơn chút, giữ màu cũ", text: $feedback)
                        HStack {
                            Toggle("Ghi thành luật cho lần sau", isOn: $asRule).font(.system(size: 12))
                            Spacer()
                            Button("Gửi") { center.rework(req.id, feedback: feedback, asRule: asRule); feedback = ""; mode = nil }
                                .buttonStyle(LiquidGlassButtonStyle(prominent: true))
                                .disabled(feedback.trimmingCharacters(in: .whitespaces).isEmpty)
                        }
                    } else if mode == 2 {
                        OwnerNoteBox(title: "VÌ SAO BỎ (KHÔNG BẮT BUỘC)", placeholder: "Ví dụ: không dùng màu đỏ cho trạng thái thường", text: $reason)
                        HStack {
                            Toggle("Ghi thành luật cho lần sau", isOn: $asRule).font(.system(size: 12))
                            Spacer()
                            Button("Bỏ thay đổi") { center.reject(req.id, reason: reason, asRule: asRule); mode = nil }
                                .buttonStyle(LiquidGlassButtonStyle(prominent: true, tint: LiquidPalette.accentCoral))
                        }
                    }
                }
            case .awaitingPlan:
                planEditor
            case .applied:
                VStack(alignment: .leading, spacing: 10) {
                commitBlock
                HStack(spacing: 8) {
                    if flagOwner.flagged {
                        let blocker = center.refineBlocker(req)
                        Button { mode = mode == 4 ? nil : 4 } label: { Label("Tinh chỉnh", systemImage: "slider.horizontal.3") }
                            .buttonStyle(LiquidGlassButtonStyle(prominent: blocker == nil))
                            .disabled(blocker != nil)
                            .help(blocker ?? "Sửa tiếp thay đổi này sau chính cờ \(req.flagId): không thêm cờ mới, tắt cờ là tắt cả hai.")
                        Button { center.toggleFlag(req.id) } label: {
                            Label(TweakFlags.on(req.flagId) ? "Tắt thay đổi này" : "Bật lại thay đổi này",
                                  systemImage: TweakFlags.on(req.flagId) ? "switch.2" : "power")
                        }
                        .buttonStyle(LiquidGlassButtonStyle())
                        .help("Đổi cờ \(req.flagId): có hiệu lực ngay, không build lại.")
                        Button { center.cleanupFlag(req.id) } label: { Label("Giữ hẳn (dọn cờ)", systemImage: "checkmark.seal") }
                            .buttonStyle(LiquidGlassButtonStyle())
                            .help("Tạo một yêu cầu sửa nhanh bỏ cờ và nhánh mã cũ.")
                    }
                    if req.awaitingBuild == true {
                        Button { center.buildAndRestart() } label: { Label("Build và mở lại app", systemImage: "arrow.triangle.2.circlepath") }
                            .buttonStyle(LiquidGlassButtonStyle(prominent: true, tint: LiquidPalette.accentAmber))
                            .disabled(center.buildingAll)
                            .help("Build một lần cho mọi thay đổi đã gộp chưa build: " + center.awaitingBuild.map { "#\($0.id)" }.joined(separator: ", "))
                    }
                    Button { center.rollback(req.id) } label: { Label("Quay lại bản trước", systemImage: "arrow.counterclockwise") }
                        .buttonStyle(LiquidGlassButtonStyle(tint: LiquidPalette.accentCoral))
                    Spacer()
                    if center.pendingRestart?.id == req.id {
                        Button("Mở lại app ngay") { center.restartNow() }
                            .buttonStyle(LiquidGlassButtonStyle(prominent: true))
                            .disabled(!center.canRestart)
                    }
                }
                if mode == 4, flagOwner.flagged {
                    OwnerNoteBox(title: "SẾP MUỐN CHỈNH TIẾP GÌ", placeholder: "Ví dụ: nút nhỏ lại, bỏ dòng chữ phụ", text: $feedback)
                    HStack {
                        Text("Ảnh «trước» là ảnh «sau» của lần trước. AI sửa tiếp sau cờ \(req.flagId), lab build và chụp lại, rồi chờ sếp duyệt.")
                            .font(.system(size: 11.5)).foregroundColor(LiquidPalette.textSecondary(scheme)).fixedSize(horizontal: false, vertical: true)
                        Spacer()
                        Button("Gửi") { center.refine(req.id, text: feedback); feedback = ""; mode = nil }
                            .buttonStyle(LiquidGlassButtonStyle(prominent: true))
                            .disabled(feedback.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
                }
            case .failed:
                HStack(spacing: 8) {
                    Button { center.retry(req.id) } label: { Label("Thử lại", systemImage: "arrow.clockwise") }
                        .buttonStyle(LiquidGlassButtonStyle(prominent: true))
                    Button("Chuyển thành ticket") { center.convertToTicket(req.id) }.buttonStyle(LiquidGlassButtonStyle())
                    Button("Bỏ") { center.reject(req.id, reason: "", asRule: false) }.buttonStyle(LiquidGlassButtonStyle())
                }
            case .ticketed:
                if let t = req.ticketId {
                    Button("Mở ticket #\(t)") {
                        store.selectProject(TweakCenter.labProjectId)
                        store.destination = .improvement
                        store.focusItemId = t
                        center.showCenter = false
                    }
                    .buttonStyle(LiquidGlassButtonStyle(prominent: true))
                }
            default:
                EmptyView()
            }
        }
    }

    // MARK: Confirm «Áp dụng»

    /// What «Áp dụng» will do, and the version to go with it. Small tweaks are nearly always patches, so patch is the default.
    private var applyConfirm: some View {
        let patchMode = !center.appliesAsMerge(req)
        return section("XÁC NHẬN ÁP DỤNG") {
            Text((patchMode
                 ? "Mã đang chạy còn thay đổi chưa commit, nên thay đổi này sẽ được vá thẳng vào file (chưa có commit)"
                 : "Gộp nhánh vào \(req.branch.isEmpty ? "repo" : "main") (tạo commit)")
                 + (buildNow ? ", build rồi mở lại app." : ". Chưa build: app đang chạy giữ bản cũ tới khi sếp bấm «Build và mở lại app».")
                 + (patchMode ? " Bấm “Chốt” sau đó để commit." : ""))
                .font(.system(size: 12.5)).foregroundColor(LiquidPalette.textSecondary(scheme)).fixedSize(horizontal: false, vertical: true)
            Picker("", selection: $buildNow) {
                Text("Build và mở lại app ngay").tag(true)
                Text("Chỉ gộp, build sau").tag(false)
            }
            .pickerStyle(.segmented).labelsHidden().frame(maxWidth: 380)
            if !buildNow, !center.awaitingBuild.isEmpty {
                Text("Đang chờ build chung: " + center.awaitingBuild.map { "#\($0.id)" }.joined(separator: ", "))
                    .font(.system(size: 11.5)).foregroundColor(LiquidPalette.textMuted(scheme))
            }
            if let v = applyVersion {
                VersionBumpRow(version: v, bump: $applyBump, aiBump: .patch,
                               reason: "chỉnh nhỏ của My Lab thường là patch.", adviceLabel: "Gợi ý", mode: $applyMode,
                               effect: v.writing(as: applyMode).effect(of: applyBump, subject: req.title, which: patchMode ? "commit khi Chốt" : "commit gộp"))
                if patchMode, applyBump != .none {
                    Label("Chưa có commit để gắn: phiên bản được ghi khi sếp Chốt (đã nhớ lựa chọn này).", systemImage: "info.circle")
                        .font(.system(size: 11.5)).foregroundColor(LiquidPalette.textMuted(scheme))
                }
            } else if applyVersionLoaded {
                Text("Repo chưa có phiên bản nào (tag, file hay tiêu đề commit dạng v1.0): bỏ qua bước này.")
                    .font(.system(size: 11.5)).foregroundColor(LiquidPalette.textMuted(scheme))
            } else {
                HStack(spacing: 6) { ProgressView().controlSize(.small); Text("Đang đọc phiên bản…").font(.system(size: 11.5)).foregroundColor(LiquidPalette.textMuted(scheme)) }
            }
            HStack(spacing: 8) {
                Button {
                    center.apply(req.id, bump: applyVersion == nil ? .none : applyBump, mode: applyMode, build: buildNow)
                    mode = nil
                } label: {
                    Label((buildNow ? "Áp dụng" : "Gộp, chưa build")
                          + (applyBump != .none && applyVersion != nil ? " · nâng lên \(applyVersion?.nextText(applyBump) ?? "")" : ""),
                          systemImage: buildNow ? "checkmark" : "tray.and.arrow.down")
                }
                .buttonStyle(LiquidGlassButtonStyle(prominent: true, tint: LiquidPalette.accentEmerald))
                .disabled(req.blockedByProtected || (req.needsScopeConfirmation && !center.scopeConfirmed.contains(req.id)) || !applyVersionLoaded)
                Button("Huỷ") { mode = nil }.buttonStyle(LiquidGlassButtonStyle())
                Spacer()
            }
        }
        .task {
            guard !applyVersionLoaded else { return }
            applyVersion = await center.detectVersion()
            applyVersionLoaded = true
        }
    }

    // MARK: Checklist before coding

    private var planBinding: Binding<TweakPlan> {
        Binding(get: { req.plan ?? TweakPlan() }, set: { center.updatePlan(req.id, $0) })
    }

    private func fileChip(_ file: String) -> some View {
        let scope = TweakContext.scope(changed: [file], request: req)
        let protected = !scope.protected.isEmpty
        let outside = !scope.outOfScope.isEmpty
        let color: Color = protected ? LiquidPalette.accentCoral : (outside ? LiquidPalette.accentAmber : LiquidPalette.textMuted(scheme))
        let note = protected ? " · phần được bảo vệ" : (outside ? " · ngoài vùng đã chọn" : "")
        return Text((file as NSString).lastPathComponent + note)
            .font(.system(size: 10.5, weight: .medium, design: .monospaced)).foregroundColor(color)
            .padding(.horizontal, 6).padding(.vertical, 1)
            .background(Capsule().fill(color.opacity(0.13)))
            .help(protected ? "File này thuộc phần được bảo vệ: không áp dụng nhanh được, phải chuyển thành ticket."
                  : (outside ? "File này ngoài vùng sếp chọn: sếp sẽ phải đồng ý riêng khi duyệt kết quả." : file))
    }

    private var planEditor: some View {
        let plan = planBinding
        let ticked = plan.wrappedValue.enabledItems.count
        return section("CHECKLIST CẦN CODE · AI ĐỀ XUẤT · sếp duyệt rồi AI mới code") {
            if !plan.wrappedValue.approach.isEmpty {
                Text(LogLines.markdown(plan.wrappedValue.approach)).font(.system(size: 12.5)).foregroundColor(LiquidPalette.textSecondary(scheme))
                    .fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: 6) {
                ForEach(plan.items) { $item in
                    HStack(alignment: .top, spacing: 8) {
                        Toggle("", isOn: $item.enabled).toggleStyle(.checkbox).labelsHidden().padding(.top, 2)
                            .help("Bỏ tick thì AI không làm việc này.")
                        VStack(alignment: .leading, spacing: 3) {
                            TextField("Việc cần code", text: $item.text, axis: .vertical)
                                .textFieldStyle(.plain).lineLimit(1...4)
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundColor(item.enabled ? LiquidPalette.textPrimary(scheme) : LiquidPalette.textMuted(scheme))
                                .strikethrough(!item.enabled)
                            HStack(spacing: 6) {
                                if let f = item.file { fileChip(f) }
                                if item.fromOwner { Text("sếp thêm").font(.system(size: 10.5)).foregroundColor(LiquidPalette.accentBlue) }
                            }
                        }
                        Spacer(minLength: 0)
                        Button {
                            var p = plan.wrappedValue
                            p.items.removeAll { $0.id == item.id }
                            plan.wrappedValue = p
                        } label: { Image(systemName: "trash").font(.system(size: 11)) }
                            .buttonStyle(.plain).foregroundColor(LiquidPalette.textMuted(scheme)).pointerCursor()
                            .help("Xoá việc này khỏi checklist")
                    }
                    .padding(8)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(scheme == .dark ? Color.white.opacity(0.04) : Color.black.opacity(0.03)))
                }
                Button {
                    var p = plan.wrappedValue
                    p.items.append(PlanItem(text: "", fromOwner: true))
                    plan.wrappedValue = p
                } label: { Label("Thêm việc", systemImage: "plus") }
                    .buttonStyle(LiquidGlassButtonStyle())
            }
            ForEach(plan.wrappedValue.risks, id: \.self) { r in
                Label { Text(LogLines.markdown(r)) } icon: { Image(systemName: "exclamationmark.triangle.fill") }
                    .font(.system(size: 11.5)).foregroundColor(LiquidPalette.accentAmber)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 8) {
                Button { center.approvePlan(req.id) } label: {
                    Label(ticked == 0 ? "Chưa tick việc nào" : "Duyệt và làm \(ticked) việc", systemImage: "checkmark")
                }
                .buttonStyle(LiquidGlassButtonStyle(prominent: true, tint: LiquidPalette.accentEmerald))
                .disabled(ticked == 0)
                .help("AI sẽ code đúng các việc đã tick, không làm thêm.")
                Button { replanning.toggle() } label: { Label("Viết lại checklist", systemImage: "arrow.triangle.2.circlepath") }
                    .buttonStyle(LiquidGlassButtonStyle())
                Button { center.reject(req.id, reason: "", asRule: false) } label: { Label("Bỏ yêu cầu", systemImage: "xmark") }
                    .buttonStyle(LiquidGlassButtonStyle())
                Spacer()
            }
            if replanning {
                OwnerNoteBox(title: "SẾP DẶN KHI VIẾT LẠI CHECKLIST", placeholder: "Ví dụ: đừng đụng LabStore, thêm việc viết test", text: $planNote)
                HStack {
                    Spacer()
                    Button("Gửi") { center.replanChecklist(req.id, note: planNote); planNote = ""; replanning = false }
                        .buttonStyle(LiquidGlassButtonStyle(prominent: true))
                }
            }
        }
    }

    /// What the owner approved, kept in sight while and after the AI codes it.
    private func approvedChecklist(_ plan: TweakPlan) -> some View {
        section("CHECKLIST ĐÃ DUYỆT (\(plan.enabledItems.count) việc)") {
            ForEach(plan.items.filter { !$0.text.trimmingCharacters(in: .whitespaces).isEmpty }) { item in
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: item.enabled ? "checkmark.square.fill" : "square")
                        .font(.system(size: 12)).foregroundColor(item.enabled ? LiquidPalette.accentEmerald : LiquidPalette.textMuted(scheme))
                    Text(LogLines.markdown(item.text)).font(.system(size: 12.5))
                        .foregroundColor(item.enabled ? LiquidPalette.textPrimary(scheme) : LiquidPalette.textMuted(scheme))
                        .strikethrough(!item.enabled)
                    if let f = item.file { fileChip(f) }
                }
            }
        }
    }

    // MARK: Settling: commit and version

    /// The description box grows with its text, up to a limit.
    private static func bodyHeight(_ body: String) -> CGFloat {
        var lines = 0
        for line in body.components(separatedBy: "\n") { lines += 1 + line.count / 100 }
        return min(220, max(62, CGFloat(lines) * 17 + 18))
    }

    private func draftBinding<T>(_ keyPath: WritableKeyPath<CommitDraft, T>, fallback: T) -> Binding<T> {
        Binding(get: { center.commitDrafts[req.id]?[keyPath: keyPath] ?? fallback },
                set: { if var d = center.commitDrafts[req.id] { d[keyPath: keyPath] = $0; center.commitDrafts[req.id] = d } })
    }

    @ViewBuilder private var commitBlock: some View {
        let busy = center.commitBusy.contains(req.id)
        if let draft = center.commitDrafts[req.id] {
            section("CHỐT: COMMIT (AI ĐỀ XUẤT · \(draft.model) · \(draft.cost.usdText))") {
                HStack(spacing: 8) {
                    TextField("Tiêu đề commit (một dòng)", text: draftBinding(\.subject, fallback: ""))
                        .textFieldStyle(.plain).font(.system(size: 13, weight: .semibold))
                        .padding(.horizontal, 8).padding(.vertical, 6)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(scheme == .dark ? Color.white.opacity(0.05) : Color.black.opacity(0.04)))
                    Text("\(draft.subject.count)/\(CommitMessage.subjectLimit)")
                        .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                        .foregroundColor(draft.subject.count > CommitMessage.subjectLimit ? LiquidPalette.accentAmber : LiquidPalette.textMuted(scheme))
                }
                TextEditor(text: draftBinding(\.body, fallback: ""))
                    .font(.system(size: 12.5)).scrollContentBackground(.hidden).padding(6)
                    .frame(height: Self.bodyHeight(draft.body))
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(scheme == .dark ? Color.white.opacity(0.05) : Color.black.opacity(0.04)))
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(draft.files, id: \.self) { f in
                        HStack(spacing: 6) {
                            Text((f as NSString).lastPathComponent).font(.system(size: 12, weight: .semibold, design: .monospaced))
                            Text((f as NSString).deletingLastPathComponent).font(.system(size: 11, design: .monospaced))
                                .foregroundColor(LiquidPalette.textMuted(scheme)).lineLimit(1).truncationMode(.head)
                            if draft.overlap.contains(f) {
                                Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 10)).foregroundColor(LiquidPalette.accentAmber)
                                    .help("File này còn thay đổi khác chưa commit: commit sẽ lấy cả những thay đổi đó.")
                            }
                        }
                    }
                }
                if !draft.overlap.isEmpty {
                    Label("\(draft.overlap.count) file còn thay đổi khác chưa commit; commit sẽ lấy cả phần đó. Muốn tách riêng thì commit trong “Git của project”.",
                          systemImage: "exclamationmark.triangle.fill")
                        .font(.system(size: 11.5)).foregroundColor(LiquidPalette.accentAmber).fixedSize(horizontal: false, vertical: true)
                }
                if let v = draft.version {
                    VersionBumpRow(version: v, bump: draftBinding(\.bump, fallback: .none), aiBump: draft.aiBump, reason: draft.reason,
                                   mode: draftBinding(\.mode, fallback: .tag),
                                   effect: v.writing(as: draft.mode).effect(of: draft.bump, subject: draft.subject, which: "commit này"))
                }
                HStack(spacing: 8) {
                    Button { center.confirmCommit(req.id) } label: {
                        HStack(spacing: 6) {
                            if busy { ProgressView().controlSize(.small) }
                            Text(busy ? "Đang commit…" : (draft.bump != .none ? "Commit và nâng lên \(draft.version?.nextText(draft.bump) ?? "")" : "Commit"))
                        }
                    }
                    .buttonStyle(LiquidGlassButtonStyle(prominent: true, tint: LiquidPalette.accentEmerald))
                    .disabled(busy || draft.subject.trimmingCharacters(in: .whitespaces).isEmpty)
                    Button("Huỷ") { center.discardCommitDraft(req.id) }.buttonStyle(LiquidGlassButtonStyle()).disabled(busy)
                    Spacer()
                }
                if let n = center.commitNotes[req.id] { Text(n).font(.system(size: 11.5)).foregroundColor(LiquidPalette.accentCoral) }
            }
        } else if center.canCommit(req) {
            HStack(spacing: 8) {
                Button { center.proposeCommit(req.id) } label: {
                    HStack(spacing: 6) {
                        if busy { ProgressView().controlSize(.small) } else { Image(systemName: "sparkles") }
                        Text(busy ? "AI đang đọc thay đổi…" : "Chốt: AI đề xuất commit")
                    }
                }
                .buttonStyle(LiquidGlassButtonStyle(prominent: true))
                .disabled(busy)
                .help("Thay đổi mới nằm trong file, chưa commit. AI viết nội dung commit và gợi ý nâng phiên bản; sếp xem, sửa rồi xác nhận mới commit.")
                if let n = center.commitNotes[req.id] {
                    Text(n).font(.system(size: 11.5)).foregroundColor(n.hasPrefix("Đã") ? LiquidPalette.accentEmerald : LiquidPalette.accentCoral)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
            }
        } else if !req.mergeCommit.isEmpty, !req.mergeCommit.hasPrefix(TweakRunner.patchPrefix) {
            VStack(alignment: .leading, spacing: 4) {
                Label("Đã commit \(String(req.mergeCommit.prefix(7)))" + (req.versionTag.map { " · tag \($0)" } ?? ""), systemImage: "checkmark.circle.fill")
                    .font(.system(size: 12, weight: .medium)).foregroundColor(LiquidPalette.accentEmerald)
                if let n = center.commitNotes[req.id], n.hasPrefix("Đã") {
                    Text(n).font(.system(size: 11.5)).foregroundColor(LiquidPalette.textMuted(scheme))
                }
            }
        }
    }

    private func section<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.system(size: 10.5, weight: .semibold)).tracking(0.8).foregroundColor(LiquidPalette.textMuted(scheme))
            content()
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .liquidGlassCard(cornerRadius: 10)
    }
}
