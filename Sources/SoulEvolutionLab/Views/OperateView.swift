import AppKit
import SoulLabKit
import SwiftUI

/// What the owner is about to run: shown word for word, nothing starts before he confirms.
private struct PendingRun: Identifiable {
    let id = UUID()
    let title: String
    let lines: [String]
    let confirm: String
    let action: () -> Void
}

/// Vận hành & Phát hành of the selected project: run, stop, health, release with a way back, and tickets from its logs.
struct OperateView: View {
    @Environment(\.colorScheme) private var scheme
    @EnvironmentObject var store: LabStore
    @State private var config = OpsConfig()
    @State private var steps: [ReleaseStep] = []
    @State private var editingCommands = false
    @State private var pending: PendingRun?
    @State private var missingEnv: [String] = []
    @State private var blockers: [String] = []

    private var eco: EcosystemStore { store.eco }
    private var busy: Bool { store.isBusy || eco.opsRunning != nil || eco.releaseRunning || store.isStopped }

    var body: some View {
        ScrollView {
            if let project = store.selectedProject {
                VStack(alignment: .leading, spacing: 14) {
                    header(project).editable("operate.header", "Đầu trang vận hành")
                    runSection(project).editable("operate.run", "Chạy / tắt project")
                    releaseSection(project).editable("operate.release", "Phát hành")
                    feedbackSection(project).editable("operate.feedback", "Phản hồi từ log")
                    ProjectSlotsSection(place: .operate)
                    if !store.liveLogText.isEmpty { logSection.editable("operate.log", "Log vận hành") }
                }
                .padding(20)
            }
        }
        .onAppear(perform: load)
        .onChange(of: store.selectedProjectId) { _ in load() }
        .sheet(item: $pending) { run in confirmSheet(run).tweakablePopup("operate-confirm", "Cả hộp xác nhận chạy") }
    }

    private func load() {
        guard let project = store.selectedProject else { return }
        if eco.lastScan == nil { store.refreshEcosystem() }
        config = eco.opsConfig(for: project)
        steps = eco.releaseSteps(for: project)
        eco.loadHistory(for: project)
        eco.refreshRuntime(for: project)
        let path = project.repoPath
        Task.detached {
            let env = ProjectOps.missingEnvKeys(repoPath: path)
            let block = ReleaseRunner.blockers(repoPath: path)
            await MainActor.run { missingEnv = env; blockers = block }
        }
    }

    // MARK: - Header

    private func header(_ project: Project) -> some View {
        let kind = eco.kind(of: project)
        let entry = eco.entry(for: project)
        return HStack(spacing: 12) {
            ProjectIconView(project: project, size: 40)
            VStack(alignment: .leading, spacing: 3) {
                Text("Vận hành & Phát hành").font(.system(size: 22, weight: .bold)).foregroundColor(LiquidPalette.textPrimary(scheme))
                HStack(spacing: 6) {
                    Image(systemName: kind.icon).font(.system(size: 11))
                    Text("\(project.name) · \(kind.label)\(entry.map { " · \($0.stage.label)" } ?? "")").font(.system(size: 12.5))
                }
                .foregroundColor(LiquidPalette.textSecondary(scheme))
            }
            Spacer()
            Button { load() } label: { Label("Làm mới", systemImage: "arrow.clockwise") }.buttonStyle(LiquidGlassButtonStyle())
        }
    }

    // MARK: - Run

    private func runSection(_ project: Project) -> some View {
        let status = eco.runtime[eco.entry(for: project)?.path ?? project.repoPath]
        let hub = eco.hub(of: project)
        let probe = eco.health[project.id]
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                title("CHẠY TRÊN MÁY NÀY")
                Spacer()
                LiquidPill(text: status?.isRunning == true ? "Đang chạy" : "Đang tắt",
                           dotColor: status?.isRunning == true ? LiquidPalette.accentEmerald : LiquidPalette.textMuted(scheme),
                           tint: status?.isRunning == true ? LiquidPalette.accentEmerald : LiquidPalette.accentBlue, filled: status?.isRunning == true)
                if let probe {
                    LiquidPill(text: "Sức khỏe: \(probe.detail)", dotColor: probe.ok ? LiquidPalette.accentEmerald : LiquidPalette.accentCoral,
                               tint: probe.ok ? LiquidPalette.accentEmerald : LiquidPalette.accentCoral)
                }
            }

            if let hub {
                ForEach(hub.services) { s in
                    let up = s.localPort.map { status?.listening.contains($0) ?? false } ?? false
                    HStack(spacing: 8) {
                        Circle().fill(up ? LiquidPalette.accentEmerald : LiquidPalette.textMuted(scheme)).frame(width: 7, height: 7)
                        Text(s.name).font(.system(size: 12.5, weight: .semibold)).foregroundColor(LiquidPalette.textPrimary(scheme)).frame(width: 110, alignment: .leading)
                        Text(s.localPort.map { "127.0.0.1:\($0)" } ?? "—").font(.system(size: 12, design: .monospaced)).foregroundColor(LiquidPalette.textSecondary(scheme))
                        if let h = s.hostname { Text(h).font(.system(size: 11.5)).foregroundColor(LiquidPalette.textMuted(scheme)) }
                        Spacer()
                        if up, let port = s.localPort, let url = URL(string: "http://127.0.0.1:\(port)/") {
                            Button("Mở") { NSWorkspace.shared.open(url) }.buttonStyle(LiquidGlassButtonStyle())
                        }
                    }
                }
            } else if eco.kind(of: project).hasServer {
                note("Project chưa có khối cổng trong Dev Hub (\(DevHubRegistry.defaultPath)). Đăng ký ở đó để lab biết cổng và tên miền.", warn: true)
            }

            if let containers = status?.containers, !containers.isEmpty {
                ForEach(containers) { c in
                    HStack(spacing: 8) {
                        Image(systemName: "shippingbox").font(.system(size: 10.5)).foregroundColor(c.isUp ? LiquidPalette.accentEmerald : LiquidPalette.textMuted(scheme))
                        Text(c.name).font(.system(size: 12, design: .monospaced)).foregroundColor(LiquidPalette.textPrimary(scheme))
                        Text(c.status).font(.system(size: 11.5)).foregroundColor(LiquidPalette.textSecondary(scheme))
                        Spacer()
                    }
                }
            }

            if !missingEnv.isEmpty {
                note(".env thiếu \(missingEnv.count) khóa so với .env.example: \(missingEnv.prefix(8).joined(separator: ", "))\(missingEnv.count > 8 ? "…" : "") (lab chỉ so tên khóa, không đọc giá trị).", warn: true)
            }

            HStack(spacing: 8) {
                opsButton(project, "Bật", "play.fill", config.start, detached: config.detached, prominent: true)
                opsButton(project, "Khởi động lại", "arrow.triangle.2.circlepath", config.restart)
                opsButton(project, "Tắt", "stop.fill", config.stop, tint: LiquidPalette.accentCoral)
                Button { eco.runOps(project: project, label: "Xem log", command: config.logs) } label: { Label("Xem log", systemImage: "doc.text") }
                    .buttonStyle(LiquidGlassButtonStyle()).disabled(busy || config.logs.isEmpty)
                Spacer()
                Button(editingCommands ? "Xong" : "Sửa lệnh") {
                    if editingCommands { eco.saveOps(config, for: project) }
                    editingCommands.toggle()
                }
                .buttonStyle(LiquidGlassButtonStyle())
            }

            if editingCommands {
                VStack(alignment: .leading, spacing: 6) {
                    commandField("Bật", $config.start)
                    commandField("Khởi động lại", $config.restart)
                    commandField("Tắt", $config.stop)
                    commandField("Xem log", $config.logs)
                    commandField("URL sức khỏe", $config.healthURL)
                    Toggle("Lệnh bật chạy mãi (dev server): lab chạy nền và giữ log", isOn: $config.detached).font(.system(size: 12))
                    HStack {
                        Text("Lệnh chạy trong \(project.repoPath). Lab đề xuất theo loại project; sửa cho đúng cách project này chạy (profile, service).")
                            .font(.system(size: 11)).foregroundColor(LiquidPalette.textMuted(scheme))
                        Spacer()
                        Button("Lấy lại đề xuất") { config = OpsConfig.suggested(kind: eco.kind(of: project), repoPath: project.repoPath, hub: eco.hub(of: project)) }
                            .buttonStyle(LiquidGlassButtonStyle())
                    }
                }
            } else if config.start.isEmpty && config.stop.isEmpty {
                note("Loại project này không có service để bật/tắt. Bấm “Sửa lệnh” nếu sếp muốn khai lệnh riêng.")
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .liquidGlassCard(cornerRadius: 14)
    }

    private func opsButton(_ project: Project, _ label: String, _ icon: String, _ command: String, detached: Bool = false,
                           prominent: Bool = false, tint: Color? = nil) -> some View {
        Button {
            pending = PendingRun(title: "\(label) \(project.name)", lines: [command], confirm: label) {
                eco.runOps(project: project, label: label, command: command, detached: detached)
            }
        } label: { Label(label, systemImage: icon) }
        .buttonStyle(tint.map { LiquidGlassButtonStyle(tint: $0) } ?? LiquidGlassButtonStyle(prominent: prominent))
        .disabled(busy || command.trimmingCharacters(in: .whitespaces).isEmpty)
    }

    // MARK: - Release

    private func releaseSection(_ project: Project) -> some View {
        let history = eco.releaseHistory[project.id] ?? []
        let lastGood = history.first { $0.ok && $0.tag.hasPrefix("release-") }
        let branch = eco.entry(for: project)?.branch ?? project.defaultBranch
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                title("PHÁT HÀNH")
                Spacer()
                if let lastGood { Text("Bản đang dùng: \(lastGood.tag) (\(lastGood.commit))").font(.system(size: 11.5, design: .monospaced)).foregroundColor(LiquidPalette.textSecondary(scheme)) }
            }
            Text("Kiểm → build → khởi động → kiểm sức khỏe → gắn tag → push. Tag chỉ gắn khi các bước trước đạt; bản trước luôn là điểm quay lại.")
                .font(.system(size: 11.5)).foregroundColor(LiquidPalette.textMuted(scheme))

            ForEach($steps) { $step in
                let state = eco.releaseStatus[step.id]
                HStack(spacing: 8) {
                    Toggle("", isOn: $step.enabled).labelsHidden().toggleStyle(.checkbox).disabled(eco.releaseRunning)
                        .onChange(of: step.enabled) { _ in eco.saveReleaseSteps(steps, for: project) }
                    statusIcon(state?.status ?? .pending)
                    Text(step.title).font(.system(size: 12.5, weight: .semibold)).foregroundColor(LiquidPalette.textPrimary(scheme)).frame(width: 200, alignment: .leading).lineLimit(1)
                    if step.kind == .shell || step.kind == .health {
                        TextField("", text: $step.command, onCommit: { eco.saveReleaseSteps(steps, for: project) })
                            .textFieldStyle(.roundedBorder).font(.system(size: 11.5, design: .monospaced)).disabled(eco.releaseRunning)
                    } else {
                        Text(step.kind == .tag ? "git tag (lab đặt tên theo ngày)" : "git push origin \(branch) + tag")
                            .font(.system(size: 11.5, design: .monospaced)).foregroundColor(LiquidPalette.textSecondary(scheme))
                        Spacer()
                    }
                    if let message = state?.message, !message.isEmpty {
                        Text(message).font(.system(size: 11)).lineLimit(1).frame(maxWidth: 220, alignment: .trailing)
                            .foregroundColor(state?.status == .failed ? LiquidPalette.accentCoral : LiquidPalette.textMuted(scheme)).help(message)
                    }
                }
            }

            ForEach(blockers, id: \.self) { note($0, warn: true) }

            HStack(spacing: 8) {
                Button {
                    let tag = ReleaseRunner.nextTag(existing: ReleaseRunner.tags(repoPath: project.repoPath))
                    pending = PendingRun(title: "Phát hành \(project.name) · \(tag)", lines: ReleaseRunner.preview(steps: steps, tag: tag, branch: branch), confirm: "Phát hành") {
                        eco.saveReleaseSteps(steps, for: project)
                        eco.release(project: project, steps: steps)
                    }
                } label: { Label("Phát hành…", systemImage: "paperplane.fill") }
                .buttonStyle(LiquidGlassButtonStyle(prominent: true))
                .disabled(busy || !blockers.isEmpty || !steps.contains { $0.enabled })

                if let lastGood, let previous = history.dropFirst(history.firstIndex(of: lastGood).map { $0 + 1 } ?? 0).first(where: { $0.ok && $0.tag.hasPrefix("release-") }) {
                    rollbackButton(project, to: previous.tag, branch: branch)
                } else if let failed = history.first, !failed.ok, !failed.previousTag.isEmpty {
                    rollbackButton(project, to: failed.previousTag, branch: branch)
                }
                Spacer()
                Button("Lấy lại các bước đề xuất") {
                    eco.resetReleaseSteps(for: project)
                    steps = eco.releaseSteps(for: project)
                }
                .buttonStyle(LiquidGlassButtonStyle()).disabled(eco.releaseRunning)
            }

            if !history.isEmpty {
                Divider().overlay(Color.white.opacity(0.08))
                ForEach(history.prefix(6)) { r in
                    HStack(spacing: 8) {
                        Image(systemName: r.ok ? "checkmark.circle.fill" : "xmark.circle.fill").font(.system(size: 11))
                            .foregroundColor(r.ok ? LiquidPalette.accentEmerald : LiquidPalette.accentCoral)
                        Text(r.tag).font(.system(size: 12, design: .monospaced)).foregroundColor(LiquidPalette.textPrimary(scheme))
                        Text(String(r.at.prefix(16)).replacingOccurrences(of: "T", with: " ")).font(.system(size: 11)).foregroundColor(LiquidPalette.textMuted(scheme))
                        if !r.commit.isEmpty { Text(r.commit).font(.system(size: 11, design: .monospaced)).foregroundColor(LiquidPalette.textMuted(scheme)) }
                        if !r.ok { Text("dừng ở “\(r.failedStep)”").font(.system(size: 11.5)).foregroundColor(LiquidPalette.accentCoral).lineLimit(1).help(r.note) }
                        Spacer()
                    }
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .liquidGlassCard(cornerRadius: 14)
    }

    private func rollbackButton(_ project: Project, to tag: String, branch: String) -> some View {
        Button {
            pending = PendingRun(title: "Quay lại \(tag) · \(project.name)",
                                 lines: ReleaseRunner.rollbackCommands(tag: tag, branch: branch, steps: steps), confirm: "Quay lại \(tag)") {
                eco.rollback(project: project, tag: tag, steps: steps)
            }
        } label: { Label("Quay lại \(tag)", systemImage: "arrow.uturn.backward") }
        .buttonStyle(LiquidGlassButtonStyle(tint: LiquidPalette.accentAmber))
        .disabled(busy || !blockers.isEmpty)
        .help("Build và chạy lại mã của \(tag), rồi đưa thư mục về nhánh \(branch). Nhánh không bị dời.")
    }

    // MARK: - Feedback

    private func feedbackSection(_ project: Project) -> some View {
        let lines = eco.logSignals[project.id]
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                title("PHẢN HỒI TỪ LÚC CHẠY THẬT")
                Spacer()
                Button { eco.scanLogs(project: project) } label: { Label("Quét log tìm lỗi", systemImage: "waveform.path.ecg") }
                    .buttonStyle(LiquidGlassButtonStyle()).disabled(busy || config.logs.isEmpty)
            }
            if let lines {
                if lines.isEmpty {
                    note("Log gần đây không có dòng lỗi.")
                } else {
                    ForEach(lines.prefix(8), id: \.self) { line in
                        Text(line).font(.system(size: 11, design: .monospaced)).foregroundColor(LiquidPalette.textSecondary(scheme)).lineLimit(2).textSelection(.enabled)
                    }
                    HStack {
                        Text("\(lines.count) kiểu lỗi khác nhau.").font(.system(size: 11.5)).foregroundColor(LiquidPalette.textMuted(scheme))
                        Spacer()
                        Button {
                            let created = store.createItem(
                                title: "Lỗi trong log khi chạy thật (\(lines.count) kiểu)",
                                summary: "Lab quét log của \(project.name) và thấy các dòng lỗi dưới đây. Tìm nguyên nhân gốc, sửa, và thêm kiểm để lỗi không quay lại.",
                                kind: .fix,
                                evidence: lines.prefix(20).enumerated().map { (ref: "log-\($0.offset + 1)", type: "log", text: $0.element) })
                            if created != nil { eco.logSignals[project.id] = nil; store.destination = .improvement }
                        } label: { Label("Tạo ticket từ các lỗi này", systemImage: "plus.circle") }
                        .buttonStyle(LiquidGlassButtonStyle(prominent: true))
                    }
                }
            } else {
                note(config.logs.isEmpty ? "Khai lệnh xem log (Sửa lệnh) để lab quét lỗi lúc chạy thật và đề xuất ticket."
                                         : "Lab đọc log của project, gom các dòng lỗi theo kiểu, rồi sếp tạo ticket để Lab cải tiến xử lý.")
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .liquidGlassCard(cornerRadius: 14)
    }

    private var logSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                title("LOG LỆNH GẦN NHẤT")
                if let p = store.activeLogPath { Text(URL(fileURLWithPath: p).lastPathComponent).font(.system(size: 11, design: .monospaced)).foregroundColor(LiquidPalette.textMuted(scheme)) }
                Spacer()
            }
            AutoScrollLog(text: store.liveLogText, height: 200, running: store.isBusy)
        }
        .padding(14)
        .liquidGlassCard(cornerRadius: 14)
    }

    // MARK: - Pieces

    private func confirmSheet(_ run: PendingRun) -> some View {
        ZStack {
            LiquidCanvasBackground()
            VStack(alignment: .leading, spacing: 12) {
                Text(run.title).font(.system(size: 18, weight: .bold)).foregroundColor(LiquidPalette.textPrimary(scheme))
                Text("Lab sẽ chạy đúng các lệnh dưới đây, theo thứ tự, trong thư mục của project. Hỏng ở bước nào thì dừng ở bước đó.")
                    .font(.system(size: 12)).foregroundColor(LiquidPalette.textSecondary(scheme))
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(Array(run.lines.enumerated()), id: \.offset) { i, line in
                        HStack(alignment: .top, spacing: 8) {
                            Text("\(i + 1).").font(.system(size: 11.5, design: .monospaced)).foregroundColor(LiquidPalette.textMuted(scheme))
                            Text(line).font(.system(size: 11.5, design: .monospaced)).foregroundColor(LiquidPalette.textPrimary(scheme)).textSelection(.enabled)
                        }
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .liquidGlassCard(cornerRadius: 10)
                HStack {
                    Spacer()
                    Button("Huỷ") { pending = nil }.buttonStyle(LiquidGlassButtonStyle())
                    Button(run.confirm) { pending = nil; run.action() }.buttonStyle(LiquidGlassButtonStyle(prominent: true))
                }
            }
            .padding(22)
        }
        .frame(width: 640)
    }

    private func title(_ text: String) -> some View {
        Text(text).font(.system(size: 10.5, weight: .semibold)).tracking(0.8).foregroundColor(LiquidPalette.textMuted(scheme))
    }

    private func note(_ text: String, warn: Bool = false) -> some View {
        Text(text).font(.system(size: 11.5)).foregroundColor(warn ? LiquidPalette.accentAmber : LiquidPalette.textMuted(scheme))
            .fixedSize(horizontal: false, vertical: true)
    }

    private func commandField(_ label: String, _ text: Binding<String>) -> some View {
        HStack {
            Text(label).font(.system(size: 12)).foregroundColor(LiquidPalette.textSecondary(scheme)).frame(width: 110, alignment: .leading)
            TextField("", text: text).textFieldStyle(.roundedBorder).font(.system(size: 11.5, design: .monospaced))
        }
    }

    private func statusIcon(_ status: StepStatus) -> some View {
        Group {
            switch status {
            case .pending: Image(systemName: "circle").foregroundColor(LiquidPalette.textMuted(scheme))
            case .running: ProgressView().controlSize(.mini)
            case .done: Image(systemName: "checkmark.circle.fill").foregroundColor(LiquidPalette.accentEmerald)
            case .failed: Image(systemName: "xmark.circle.fill").foregroundColor(LiquidPalette.accentCoral)
            case .skipped: Image(systemName: "minus.circle").foregroundColor(LiquidPalette.textMuted(scheme))
            }
        }
        .font(.system(size: 13)).frame(width: 16)
    }
}
