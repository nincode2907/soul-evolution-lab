import AppKit
import SoulLabKit
import SwiftUI

/// What one capture is doing, kept outside the view so it survives the panel being redrawn or the owner switching project.
@MainActor
final class UILensModel: ObservableObject {
    @Published var runningProject: String?
    @Published var live: UILens.Run?
    @Published var via: UILens.Via?
    @Published var results: [String: (run: UILens.Run, via: UILens.Via)] = [:]
    @Published var errors: [String: String] = [:]

    func capture(project: Project, config: UILens.Config, request: UILens.Request, done: @escaping () -> Void) {
        guard runningProject == nil else { return }
        runningProject = project.id
        live = nil; via = nil
        errors[project.id] = nil; results[project.id] = nil
        Task {
            defer { runningProject = nil; live = nil; done() }
            guard await UILens.appIsUp(baseUrl: config.baseUrl) else {
                errors[project.id] = "App chưa chạy ở \(config.baseUrl): bật app rồi chụp lại."
                return
            }
            do {
                let (run, via) = try await UILens.capture(request) { run, via in
                    Task { @MainActor in self.live = run; self.via = via }
                }
                results[project.id] = (run, via)
                if run.failed { errors[project.id] = run.error ?? "ui-lens dừng giữa chừng." }
            } catch {
                errors[project.id] = error.localizedDescription
            }
        }
    }
}

/// «Chụp màn · ui-lens» on a web project's screen: pick screens and sizes from `.ui-review.json`, capture the running app,
/// reveal `review-pack.zip` in Finder. Projects without the file get a ticket to write it.
struct UILensPanel: View {
    @Environment(\.colorScheme) private var scheme
    @EnvironmentObject var store: LabStore
    let project: Project
    @StateObject private var model = UILensModel()
    @State private var config: UILens.ConfigState?
    @State private var webPort: Int?
    @State private var past: [UILens.PastRun] = []
    @State private var preset: String?
    @State private var targets: Set<String> = []
    @State private var sizes: Set<String> = []
    @State private var pdf = true
    @State private var open = false
    @State private var showAll = false
    @State private var note = ""
    @State private var issueSize: String?
    @State private var issueTarget: String?
    @State private var expanded: Set<String> = []

    var body: some View {
        Group {
            if let config, shown(config) {
                card(config)
            } else {
                Color.clear.frame(height: 1)
            }
        }
        .task(id: project.id) { reload(resetChoice: true) }
    }

    /// A native app (My Lab) has no web page to capture: the card shows for a project with the file or a web port.
    private func shown(_ state: UILens.ConfigState) -> Bool {
        if case .missing = state { return webPort != nil }
        return true
    }

    private func reload(resetChoice: Bool) {
        let state = UILens.loadConfig(repo: project.repoPath)
        config = state
        webPort = DevHubRegistry.load()?.projects.first { $0.id == project.id }?.webPort
        guard case .ready(let c) = state else { past = []; return }
        past = UILens.history(repo: project.repoPath, config: c)
        if resetChoice || targets.isEmpty {
            note = ""
            if let first = c.presets["product-review"] != nil ? "product-review" : c.presetIds.first {
                apply(preset: first, c)
            } else {
                preset = nil
                targets = Set(c.targets.map(\.id)); sizes = Set(c.viewportIds)
            }
        }
    }

    private func apply(preset id: String?, _ c: UILens.Config) {
        preset = id
        if let id, let p = c.presets[id] { targets = Set(p.targets); sizes = Set(p.viewports) }
    }

    private var running: Bool { model.runningProject == project.id }

    private static func ready(_ state: UILens.ConfigState) -> UILens.Config? {
        if case .ready(let c) = state { return c }
        return nil
    }

    // MARK: Card

    private func card(_ state: UILens.ConfigState) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Button {
                    withAnimation(.easeInOut(duration: 0.15)) { open.toggle() }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold))
                            .rotationEffect(.degrees(open || running ? 90 : 0)).foregroundColor(LiquidPalette.textMuted(scheme))
                        Text("Chụp màn · ui-lens").font(.system(size: 13, weight: .semibold)).foregroundColor(LiquidPalette.textPrimary(scheme))
                        summary(state)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain).pointerCursor()
                Spacer()
                if case .ready(let c) = state { captureButton(c) }
                Button { reload(resetChoice: false) } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(LiquidGlassButtonStyle()).help("Đọc lại .ui-review.json và các lần chụp")
            }
            if TweakFlags.on("t42") {
                if case .ready(let c) = state {
                    picker(c)
                        .disabled(running)
                        .opacity(running ? 0.55 : 1)
                }
                if open && !running {
                    details(state).transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
            if running { progress }
            if let error = model.errors[project.id] {
                Text(error).font(.system(size: 11.5)).foregroundColor(LiquidPalette.accentCoral).textSelection(.enabled)
            }
            if !running, let result = model.results[project.id] {
                if TweakFlags.on("t42") {
                    lensResult(result.run, via: result.via, config: Self.ready(state))
                } else {
                    resultView(result.run, via: result.via)
                }
            }
            if !TweakFlags.on("t42"), open && !running { details(state) }
        }
        .padding(14)
        .liquidGlassCard(cornerRadius: 12)
        .onChange(of: model.results[project.id]?.run.id) { _ in
            issueSize = nil; issueTarget = nil; expanded = []
        }
    }

    @ViewBuilder private func summary(_ state: UILens.ConfigState) -> some View {
        switch state {
        case .missing: LiquidPill(text: "chưa có .ui-review.json", dotColor: LiquidPalette.textMuted(scheme))
        case .invalid: LiquidPill(text: ".ui-review.json lỗi", dotColor: LiquidPalette.accentCoral)
        case .ready(let c):
            LiquidPill(text: "\(c.targets.count) màn · \(c.viewports.count) cỡ", dotColor: LiquidPalette.accentBlue)
            if let last = past.first?.manifest {
                LiquidPill(text: "lần trước \(Self.when(last.capturedAt))",
                           dotColor: last.summary.failed > 0 ? LiquidPalette.accentAmber : LiquidPalette.accentEmerald)
            }
        }
    }

    private func captureButton(_ c: UILens.Config) -> some View {
        let count = c.shotCount(targets: targets, viewports: sizes)
        let blocked = count == 0 || !c.targetsWithoutSize(targets: targets, viewports: sizes).isEmpty
        let busyElsewhere = model.runningProject != nil && !running
        let screens = targets.intersection(c.targets.map(\.id)).count
        let chosenSizes = sizes.intersection(c.viewportIds).count
        return Button { capture(c) } label: {
            if running {
                Text("Đang chụp…")
            } else if TweakFlags.on("t42") {
                HStack(spacing: 0) {
                    Text("Chụp ")
                    Text("\(count)").contentTransition(.numericText())
                    Text(" ảnh · ")
                    Text("\(screens)").contentTransition(.numericText())
                    Text(" màn × ")
                    Text("\(chosenSizes)").contentTransition(.numericText())
                    Text(" cỡ")
                }
                .animation(Self.spring, value: count)
                .animation(Self.spring, value: screens)
                .animation(Self.spring, value: chosenSizes)
            } else {
                Text("Chụp \(count) ảnh")
            }
        }
            .buttonStyle(LiquidGlassButtonStyle(prominent: true))
            .disabled(running || blocked || busyElsewhere)
            .help(busyElsewhere ? "Đang chụp project khác, chờ xong." : "Chụp app đang chạy ở \(c.baseUrl) rồi đóng gói review-pack.zip.")
    }

    private func capture(_ c: UILens.Config) {
        let order = c.targets.map(\.id).filter(targets.contains)
        let request = UILens.Request(projectId: project.id, targets: order,
                                     viewports: c.viewportIds.filter(sizes.contains), pdf: pdf)
        model.capture(project: project, config: c, request: request) { reload(resetChoice: false) }
    }

    private var progress: some View {
        let run = model.live
        let total = max(run?.total ?? 0, 1)
        return VStack(alignment: .leading, spacing: 4) {
            ProgressView(value: Double(run?.done ?? 0), total: Double(total))
            HStack(spacing: 6) {
                Text(run.map { "\($0.done)/\($0.total)" } ?? "Đang chuẩn bị…")
                    .font(.system(size: 11.5, weight: .semibold)).foregroundColor(LiquidPalette.textSecondary(scheme))
                if let current = run?.current {
                    Text(current).font(.system(size: 11.5)).foregroundColor(LiquidPalette.textMuted(scheme))
                }
                Spacer()
                if let via = model.via {
                    Text(via == .service ? "qua service ui-lens" : "qua CLI (service đang tắt)")
                        .font(.system(size: 11)).foregroundColor(LiquidPalette.textMuted(scheme))
                }
            }
        }
    }

    // MARK: Result

    @ViewBuilder private func resultView(_ run: UILens.Run, via: UILens.Via) -> some View {
        if let m = run.manifest {
            VStack(alignment: .leading, spacing: 6) {
                runHeader(m)
                ForEach(m.targets.filter { !$0.success || $0.problemCount > 0 }) { shotLine($0) }
                HStack(spacing: 8) { packButtons(run, via: via) }
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 9).fill(LiquidPalette.textMuted(scheme).opacity(0.08)))
        }
    }

    /// Dòng tổng kết của một lần chụp.
    private func runHeader(_ m: UILens.Manifest) -> some View {
        HStack(spacing: 6) {
            Image(systemName: m.summary.failed == 0 ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .foregroundColor(m.summary.failed == 0 ? LiquidPalette.accentEmerald : LiquidPalette.accentAmber)
            Text("Đã chụp \(m.summary.passed)/\(m.summary.passed + m.summary.failed) ảnh"
                 + (m.problemCount > 0 ? " · \(m.problemCount) lỗi trong trang" : " · trang không báo lỗi"))
                .font(.system(size: 12.5, weight: .semibold)).foregroundColor(LiquidPalette.textPrimary(scheme))
        }
    }

    /// Các nút đi kèm gói review: Finder, chép đường dẫn, trang báo cáo.
    @ViewBuilder private func packButtons(_ run: UILens.Run, via: UILens.Via) -> some View {
        if let pack = run.packPath {
            Button("Hiện trong Finder") { reveal(pack) }.buttonStyle(LiquidGlassButtonStyle(prominent: true))
                .help("Mở Finder, chọn sẵn review-pack.zip để kéo đi")
            Button("Chép đường dẫn") { copy(pack) }
                .buttonStyle(LiquidGlassButtonStyle())
        }
        if via == .service {
            Button("Mở báo cáo") { NSWorkspace.shared.open(UILens.reportURL(runId: run.id)) }
                .buttonStyle(LiquidGlassButtonStyle()).help("Trang báo cáo của service ui-lens (mất khi service khởi động lại)")
        }
    }

    private func shotLine(_ s: UILens.Manifest.Shot) -> some View {
        var parts: [String] = []
        if s.consoleErrorCount > 0 { parts.append("\(s.consoleErrorCount) lỗi console") }
        if s.pageErrorCount > 0 { parts.append("\(s.pageErrorCount) lỗi trang") }
        if s.failedRequestCount > 0 { parts.append("\(s.failedRequestCount) request hỏng") }
        if s.httpErrorCount > 0 { parts.append("\(s.httpErrorCount) HTTP lỗi") }
        let text = s.success ? parts.joined(separator: ", ") : "không chụp được: \(s.error ?? "không rõ")"
        return HStack(alignment: .top, spacing: 6) {
            Image(systemName: s.success ? "exclamationmark.circle" : "xmark.circle.fill")
                .foregroundColor(s.success ? LiquidPalette.accentAmber : LiquidPalette.accentCoral).font(.system(size: 11.5))
            Text("\(s.targetName) · \(s.viewport.id): \(text)")
                .font(.system(size: 11.5)).foregroundColor(LiquidPalette.textSecondary(scheme)).textSelection(.enabled)
        }
    }

    // MARK: Details

    @ViewBuilder private func details(_ state: UILens.ConfigState) -> some View {
        switch state {
        case .missing: missing
        case .invalid(let why):
            VStack(alignment: .leading, spacing: 6) {
                Text(".ui-review.json không đọc được: \(why).").font(.system(size: 12)).foregroundColor(LiquidPalette.accentCoral)
                Button("Mở .ui-review.json") { openInEditor(project.repoPath + "/" + UILens.configFile) }.buttonStyle(LiquidGlassButtonStyle())
            }
        case .ready(let c):
            if TweakFlags.on("t42") { advanced(c) } else { chooser(c) }
        }
    }

    private var missing: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Project chưa có .ui-review.json nên ui-lens chưa biết chụp màn nào. Tạo một ticket để AI viết file (màn chính, cỡ desktop và mobile, bộ «product-review») và chụp thử từ worktree làm bằng chứng.")
                .font(.system(size: 11.5)).foregroundColor(LiquidPalette.textMuted(scheme))
            HStack(spacing: 8) {
                Button("Tạo ticket viết cấu hình chụp") {
                    let t = UILens.configTicket(projectId: project.id, webPort: webPort)
                    if store.createItem(title: t.title, summary: t.summary, kind: .capability) != nil {
                        note = "Đã tạo ticket: duyệt kế hoạch ở tab ticket."
                    }
                }
                .buttonStyle(LiquidGlassButtonStyle(prominent: true))
                .disabled(store.selectedProjectId != project.id)
                if !note.isEmpty { Text(note).font(.system(size: 11.5)).foregroundColor(LiquidPalette.accentEmerald) }
            }
        }
    }

    private func chooser(_ c: UILens.Config) -> some View {
        let missingSize = c.targetsWithoutSize(targets: targets, viewports: sizes)
        let pdfTargets = c.targets.filter { $0.pdf && targets.contains($0.id) }.count
        return VStack(alignment: .leading, spacing: 10) {
            if !c.presets.isEmpty {
                section("Bộ có sẵn") {
                    chip("Tự chọn", on: preset == nil) { preset = nil }
                    ForEach(c.presetIds, id: \.self) { id in
                        chip(id, on: preset == id) { apply(preset: id, c) }
                    }
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                label("Màn")
                ForEach(listed(c)) { t in
                    Toggle(isOn: Binding(get: { targets.contains(t.id) }, set: { on in
                        if on { targets.insert(t.id) } else { targets.remove(t.id) }
                        preset = nil
                    })) {
                        HStack(spacing: 6) {
                            Text(t.name).font(.system(size: 12)).foregroundColor(LiquidPalette.textPrimary(scheme))
                            Text(t.route).font(.system(size: 10.5, design: .monospaced)).foregroundColor(LiquidPalette.textSecondary(scheme))
                                .padding(.horizontal, 5).padding(.vertical, 1)
                                .background(RoundedRectangle(cornerRadius: 4).fill(LiquidPalette.textMuted(scheme).opacity(0.12)))
                            Text(t.viewports.joined(separator: " · ")).font(.system(size: 11)).foregroundColor(LiquidPalette.textMuted(scheme))
                            if t.pdf { Text("PDF").font(.system(size: 10, weight: .semibold)).foregroundColor(LiquidPalette.accentBlue) }
                        }
                    }
                    .toggleStyle(.checkbox)
                }
                HStack(spacing: 10) {
                    if c.targets.count > Self.shortList {
                        Button(showAll ? "Chỉ hiện màn đang chọn" : "Hiện cả \(c.targets.count) màn") { showAll.toggle() }.buttonStyle(.link)
                    }
                    Button("Chọn hết") { targets = Set(c.targets.map(\.id)); preset = nil }.buttonStyle(.link)
                    Button("Bỏ hết") { targets = []; preset = nil }.buttonStyle(.link)
                }
                .font(.system(size: 11))
            }
            section("Cỡ màn hình") {
                ForEach(c.viewportIds, id: \.self) { id in
                    let v = c.viewports[id]
                    chip("\(id) \(v.map { "\($0.width)×\($0.height)" } ?? "")", on: sizes.contains(id)) {
                        if sizes.contains(id) { sizes.remove(id) } else { sizes.insert(id) }
                        preset = nil
                    }
                }
            }
            Toggle("Xuất PDF" + (pdfTargets > 0 ? " (\(pdfTargets) màn có bật PDF)" : " (không màn nào đã chọn bật PDF)"),
                   isOn: Binding(get: { pdf && pdfTargets > 0 }, set: { pdf = $0 }))
                .toggleStyle(.checkbox).font(.system(size: 12)).disabled(pdfTargets == 0)
            if !missingSize.isEmpty {
                Text("Chưa chọn cỡ nào hợp với: \(missingSize.map(\.name).joined(separator: ", ")). ui-lens sẽ từ chối cả lần chụp.")
                    .font(.system(size: 11.5)).foregroundColor(LiquidPalette.accentAmber)
            }
            Text("Chụp app đang chạy ở \(c.baseUrl), lưu vào \(c.outputDir)/ trong repo. Kéo review-pack.zip vào ChatGPT để review; xem diagnostics.json trước khi gửi đi vì log console có thể chứa nội dung của app.")
                .font(.system(size: 11)).foregroundColor(LiquidPalette.textMuted(scheme))
            if !past.isEmpty { history }
        }
    }

    /// A long config (MemoryOS: 39 screens) shows the chosen screens until the owner asks for all of them.
    static let shortList = 8

    private func listed(_ c: UILens.Config) -> [UILens.Config.Target] {
        guard c.targets.count > Self.shortList, !showAll else { return c.targets }
        return c.targets.filter { targets.contains($0.id) }
    }

    private var history: some View {
        VStack(alignment: .leading, spacing: 4) {
            label("Các lần chụp trước")
            ForEach(past) { p in
                HStack(spacing: 8) {
                    Text(p.manifest.map { Self.when($0.capturedAt) } ?? p.folder.lastPathComponent.prefix(16).description)
                        .font(.system(size: 11.5, weight: .semibold)).foregroundColor(LiquidPalette.textSecondary(scheme))
                    if let m = p.manifest {
                        Text("\(m.summary.passed)/\(m.summary.passed + m.summary.failed) ảnh"
                             + (m.problemCount > 0 ? " · \(m.problemCount) lỗi trong trang" : ""))
                            .font(.system(size: 11.5)).foregroundColor(LiquidPalette.textMuted(scheme))
                        if let git = m.git {
                            Text("\(git.branch) \(git.commit.prefix(7))\(git.dirty ? " · sửa dở" : "")")
                                .font(.system(size: 11, design: .monospaced)).foregroundColor(LiquidPalette.textMuted(scheme))
                        }
                    } else {
                        Text("dừng giữa chừng").font(.system(size: 11.5)).foregroundColor(LiquidPalette.textMuted(scheme))
                    }
                    Spacer()
                    Button(p.packPath == nil ? "Mở thư mục" : "Hiện zip") { reveal(p.packPath ?? p.folder.path) }
                        .buttonStyle(LiquidGlassButtonStyle())
                }
            }
        }
    }

    // MARK: Picker (t42)

    static let spring = Animation.spring(response: 0.35, dampingFraction: 0.78)

    /// Chọn màn và cỡ ngay trên thẻ, kèm dòng nhắc khi lựa chọn chưa chụp được.
    private func picker(_ c: UILens.Config) -> some View {
        let count = c.shotCount(targets: targets, viewports: sizes)
        let missingSize = c.targetsWithoutSize(targets: targets, viewports: sizes)
        return VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 5) {
                label("Cỡ")
                FlowLayout(spacing: 6) {
                    ForEach(c.viewportIds, id: \.self) { id in
                        let v = c.viewports[id]
                        lensChip(on: sizes.contains(id), dimmed: false,
                                 icon: (v?.width ?? 0) < 700 ? "iphone" : "laptopcomputer",
                                 text: "\(id)" + (v.map { " \($0.width)×\($0.height)" } ?? "")) {
                            if sizes.contains(id) { sizes.remove(id) } else { sizes.insert(id) }
                            preset = nil
                        }
                    }
                }
            }
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 10) {
                    label("Màn")
                    Text("\(targets.intersection(c.targets.map(\.id)).count)/\(c.targets.count)")
                        .font(.system(size: 11)).foregroundColor(LiquidPalette.textMuted(scheme))
                    Spacer()
                    Button("Chọn hết") { withAnimation(Self.spring) { targets = Set(c.targets.map(\.id)); preset = nil } }
                        .buttonStyle(.link).pointerCursor()
                    Button("Bỏ hết") { withAnimation(Self.spring) { targets = []; preset = nil } }
                        .buttonStyle(.link).pointerCursor()
                }
                .font(.system(size: 11))
                FlowLayout(spacing: 6) {
                    ForEach(c.targets) { t in
                        let fits = t.viewports.contains(where: sizes.contains)
                        lensChip(on: targets.contains(t.id), dimmed: !fits, icon: nil, text: t.name) {
                            if targets.contains(t.id) { targets.remove(t.id) } else { targets.insert(t.id) }
                            preset = nil
                        }
                        .help("\(t.route) · cỡ: \(t.viewports.joined(separator: " · "))" + (fits ? "" : " (chưa chọn cỡ nào hợp)"))
                    }
                }
            }
            if count == 0 || !missingSize.isEmpty {
                Text(count == 0
                     ? "Chưa có ảnh nào để chụp: chọn ít nhất một màn và một cỡ hợp với màn đó."
                     : "Chưa chọn cỡ nào hợp với: \(missingSize.map(\.name).joined(separator: ", ")). ui-lens sẽ từ chối cả lần chụp.")
                    .font(.system(size: 11.5)).foregroundColor(LiquidPalette.accentAmber)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .animation(Self.spring, value: count == 0 || !missingSize.isEmpty)
    }

    /// Phần mở bằng mũi tên khi có cờ t42: bộ có sẵn, PDF, các lần chụp trước.
    private func advanced(_ c: UILens.Config) -> some View {
        let pdfTargets = c.targets.filter { $0.pdf && targets.contains($0.id) }.count
        return VStack(alignment: .leading, spacing: 10) {
            if !c.presets.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    label("Bộ có sẵn")
                    FlowLayout(spacing: 6) {
                        lensChip(on: preset == nil, dimmed: false, icon: nil, text: "Tự chọn") { preset = nil }
                        ForEach(c.presetIds, id: \.self) { id in
                            lensChip(on: preset == id, dimmed: false, icon: nil, text: id) { apply(preset: id, c) }
                        }
                    }
                }
            }
            Toggle("Xuất PDF" + (pdfTargets > 0 ? " (\(pdfTargets) màn có bật PDF)" : " (không màn nào đã chọn bật PDF)"),
                   isOn: Binding(get: { pdf && pdfTargets > 0 }, set: { pdf = $0 }))
                .toggleStyle(.checkbox).font(.system(size: 12)).disabled(pdfTargets == 0)
            Text("Chụp app đang chạy ở \(c.baseUrl), lưu vào \(c.outputDir)/ trong repo. Kéo review-pack.zip vào ChatGPT để review; xem diagnostics.json trước khi gửi đi vì log console có thể chứa nội dung của app.")
                .font(.system(size: 11)).foregroundColor(LiquidPalette.textMuted(scheme))
            if !past.isEmpty { history }
        }
    }

    private func lensChip(on: Bool, dimmed: Bool, icon: String?, text: String, action: @escaping () -> Void) -> some View {
        Button {
            withAnimation(Self.spring) { action() }
        } label: {
            HStack(spacing: 5) {
                if let icon { Image(systemName: icon).font(.system(size: 11, weight: .medium)) }
                Text(text).font(.system(size: 11.5, weight: on ? .semibold : .regular))
            }
            .padding(.horizontal, 9).padding(.vertical, 4)
            .foregroundColor(on ? .white : LiquidPalette.textSecondary(scheme))
            .background(Capsule().fill(on ? LiquidPalette.accentBlue : LiquidPalette.textMuted(scheme).opacity(0.12)))
            .opacity(dimmed ? 0.45 : 1)
            .scaleEffect(on ? 1 : 0.97)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain).pointerCursor()
    }

    // MARK: Result (t42)

    /// Một lỗi đã gộp: cùng màn, cùng nội dung, có thể ở nhiều cỡ.
    private struct LensIssue: Identifiable {
        let targetId: String
        let targetName: String
        let route: String
        let detail: String
        let failed: Bool
        var sizes: [String]
        var id: String { targetId + "|" + detail }
        var headline: String { UILensPanel.headline(detail) }
        /// Mở được khi dòng tóm tắt khác nội dung gốc hoặc đủ dài để có thể bị cắt.
        var hasMore: Bool { detail.trimmingCharacters(in: .whitespacesAndNewlines) != headline || headline.count > 60 }
    }

    private func issues(_ m: UILens.Manifest) -> [LensIssue] {
        var out: [LensIssue] = []
        for s in m.targets where !s.success || s.problemCount > 0 {
            let text = s.success ? Self.problemText(s) : (s.error ?? "không chụp được, không rõ lý do")
            if let i = out.firstIndex(where: { $0.targetId == s.targetId && $0.detail == text }) {
                if !out[i].sizes.contains(s.viewport.id) { out[i].sizes.append(s.viewport.id) }
            } else {
                out.append(LensIssue(targetId: s.targetId, targetName: s.targetName, route: s.route,
                                     detail: text, failed: !s.success, sizes: [s.viewport.id]))
            }
        }
        return out
    }

    private static func problemText(_ s: UILens.Manifest.Shot) -> String {
        var parts: [String] = []
        if s.consoleErrorCount > 0 { parts.append("\(s.consoleErrorCount) lỗi console") }
        if s.pageErrorCount > 0 { parts.append("\(s.pageErrorCount) lỗi trang") }
        if s.failedRequestCount > 0 { parts.append("\(s.failedRequestCount) request hỏng") }
        if s.httpErrorCount > 0 { parts.append("\(s.httpErrorCount) HTTP lỗi") }
        return parts.joined(separator: ", ")
    }

    /// Dòng đầu của lỗi, bỏ tiền tố kiểu «locator.click: Error: ».
    static func headline(_ text: String) -> String {
        var line = text.split(separator: "\n").first.map(String.init) ?? text
        line = line.trimmingCharacters(in: .whitespaces)
        if let r = line.range(of: #"^[A-Za-z_]+(\.[A-Za-z_]+)+:\s*"#, options: .regularExpression) { line.removeSubrange(r) }
        if line.hasPrefix("Error: ") { line.removeFirst(7) }
        return line.isEmpty ? text : line
    }

    @ViewBuilder private func lensResult(_ run: UILens.Run, via: UILens.Via, config: UILens.Config?) -> some View {
        if let m = run.manifest {
            let all = issues(m)
            let sizeIds = all.flatMap(\.sizes).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
            let screenIds = all.map(\.targetId).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
            let shown = all.filter { (issueSize == nil || $0.sizes.contains(issueSize!)) && (issueTarget == nil || $0.targetId == issueTarget) }
            let groups = shown.map(\.targetId).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
            let errTargets = Set(all.map(\.targetId))
            let errSizes = Set(all.flatMap(\.sizes))
            let errPairs = Set(all.flatMap { i in i.sizes.map { i.targetId + "|" + $0 } }).count
            let extra = max(0, (config?.shotCount(targets: errTargets, viewports: errSizes) ?? errPairs) - errPairs)
            VStack(alignment: .leading, spacing: 8) {
                runHeader(m)
                if sizeIds.count > 1 {
                    FlowLayout(spacing: 6) {
                        lensChip(on: issueSize == nil, dimmed: false, icon: nil, text: "Tất cả") { issueSize = nil }
                        ForEach(sizeIds, id: \.self) { id in
                            let wide = m.targets.first { $0.viewport.id == id }.map { $0.viewport.width >= 700 } ?? true
                            lensChip(on: issueSize == id, dimmed: false, icon: wide ? "laptopcomputer" : "iphone", text: id) {
                                issueSize = issueSize == id ? nil : id
                            }
                        }
                    }
                }
                if screenIds.count > 1 {
                    FlowLayout(spacing: 6) {
                        lensChip(on: issueTarget == nil, dimmed: false, icon: nil, text: "Mọi màn") { issueTarget = nil }
                        ForEach(screenIds, id: \.self) { id in
                            let name = all.first { $0.targetId == id }?.targetName ?? id
                            lensChip(on: issueTarget == id, dimmed: false, icon: nil, text: name) {
                                issueTarget = issueTarget == id ? nil : id
                            }
                        }
                    }
                }
                ForEach(groups, id: \.self) { tid in
                    let rows = shown.filter { $0.targetId == tid }
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Text(rows.first?.targetName ?? tid)
                                .font(.system(size: 12, weight: .semibold)).foregroundColor(LiquidPalette.textPrimary(scheme))
                            if let route = rows.first?.route {
                                Text(route).font(.system(size: 10.5, design: .monospaced)).foregroundColor(LiquidPalette.textSecondary(scheme))
                                    .padding(.horizontal, 5).padding(.vertical, 1)
                                    .background(RoundedRectangle(cornerRadius: 4).fill(LiquidPalette.textMuted(scheme).opacity(0.12)))
                            }
                        }
                        ForEach(rows) { issueRow($0) }
                    }
                    .padding(.vertical, 2)
                    .transition(.opacity.combined(with: .scale(scale: 0.98, anchor: .top)))
                }
                if shown.isEmpty && !all.isEmpty {
                    HStack(spacing: 8) {
                        Text("Không có lỗi khớp bộ lọc.")
                            .font(.system(size: 11.5)).foregroundColor(LiquidPalette.textMuted(scheme))
                        Button("Bỏ lọc") { withAnimation(Self.spring) { issueSize = nil; issueTarget = nil } }
                            .buttonStyle(.link).font(.system(size: 11.5)).pointerCursor()
                    }
                    .transition(.opacity)
                }
                HStack(spacing: 8) {
                    packButtons(run, via: via)
                    if !all.isEmpty {
                        Button("Chọn màn và cỡ có lỗi") {
                            withAnimation(Self.spring) {
                                targets = errTargets
                                sizes = errSizes
                                preset = nil
                            }
                        }
                        .buttonStyle(LiquidGlassButtonStyle())
                        .help("Chọn sẵn những màn và cỡ vừa lỗi ở dải chọn phía trên: xem lại rồi bấm Chụp."
                              + (extra > 0 ? " ui-lens chụp mọi cặp màn × cỡ nên sẽ chụp thêm \(extra) ảnh ở cỡ khác." : ""))
                    }
                }
                if extra > 0 {
                    Text("«Chọn màn và cỡ có lỗi» sẽ chụp thêm \(extra) ảnh ở cỡ khác: ui-lens chụp mọi cặp màn × cỡ đã chọn, bỏ bớt ở dải chọn nếu không cần.")
                        .font(.system(size: 11)).foregroundColor(LiquidPalette.textMuted(scheme))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .animation(Self.spring, value: shown.map(\.id))
            .animation(Self.spring, value: issueSize)
            .animation(Self.spring, value: issueTarget)
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 9).fill(LiquidPalette.textMuted(scheme).opacity(0.08)))
        }
    }

    private func issueRow(_ i: LensIssue) -> some View {
        let isOpen = expanded.contains(i.id)
        return VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: i.failed ? "xmark.circle.fill" : "exclamationmark.circle")
                    .foregroundColor(i.failed ? LiquidPalette.accentCoral : LiquidPalette.accentAmber).font(.system(size: 11.5))
                Text(i.headline)
                    .font(.system(size: 11.5)).foregroundColor(LiquidPalette.textSecondary(scheme))
                    .lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 6)
                Text(i.sizes.joined(separator: " · "))
                    .font(.system(size: 10.5, weight: .medium)).foregroundColor(LiquidPalette.textMuted(scheme))
                    .padding(.horizontal, 6).padding(.vertical, 1)
                    .background(Capsule().fill(LiquidPalette.textMuted(scheme).opacity(0.12)))
                if i.hasMore {
                    Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold))
                        .foregroundColor(LiquidPalette.textMuted(scheme))
                        .rotationEffect(.degrees(isOpen ? 90 : 0))
                }
            }
            .contentShape(Rectangle())
            .onTapGesture {
                guard i.hasMore else { return }
                withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
                    if isOpen { expanded.remove(i.id) } else { expanded.insert(i.id) }
                }
            }
            .modifier(HandIf(active: i.hasMore))
            .help(i.hasMore ? "Bấm để xem toàn văn · chuột phải để chép" : "Chuột phải để chép")
            .contextMenu {
                Button("Chép lỗi") { copy(i.detail) }
                Button("Chép kèm màn và cỡ") { copy("\(i.targetName) \(i.route) · \(i.sizes.joined(separator: " · "))\n\(i.detail)") }
            }
            if isOpen {
                Text(i.detail)
                    .font(.system(size: 11, design: .monospaced)).foregroundColor(LiquidPalette.textSecondary(scheme))
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
                    .background(RoundedRectangle(cornerRadius: 7).fill(LiquidPalette.textMuted(scheme).opacity(0.08)))
                    .padding(.leading, 18)
                    .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .top)))
            }
        }
    }

    // MARK: Bits

    private func section<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            label(title)
            HStack(spacing: 6) { content() }
        }
    }

    private func label(_ text: String) -> some View {
        Text(text).font(.system(size: 11, weight: .semibold)).foregroundColor(LiquidPalette.textMuted(scheme))
    }

    private func chip(_ text: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(text).font(.system(size: 11.5, weight: on ? .semibold : .regular))
                .padding(.horizontal, 9).padding(.vertical, 4)
                .foregroundColor(on ? .white : LiquidPalette.textSecondary(scheme))
                .background(Capsule().fill(on ? LiquidPalette.accentBlue : LiquidPalette.textMuted(scheme).opacity(0.12)))
        }
        .buttonStyle(.plain).pointerCursor()
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    private func reveal(_ path: String) {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }

    private func openInEditor(_ path: String) {
        _ = try? ProcessRunner.run(executable: "/usr/bin/open", arguments: ["-t", path], timeoutSeconds: 10)
    }

    private static let iso: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    private static let short: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "dd/MM HH:mm"
        return f
    }()

    static func when(_ iso8601: String) -> String {
        iso.date(from: iso8601).map { short.string(from: $0) } ?? iso8601
    }
}

/// Con trỏ bàn tay chỉ khi dòng mở được.
private struct HandIf: ViewModifier {
    let active: Bool
    func body(content: Content) -> some View {
        if active { content.pointerCursor() } else { content }
    }
}
