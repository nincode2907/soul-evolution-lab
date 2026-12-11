import SoulLabKit
import SwiftUI

struct ContentView: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.controlActiveState) private var controlActiveState
    @EnvironmentObject var store: LabStore
    @State private var showRegisterProject = false
    @State private var projectFilter = ""
    /// Project card being dragged to a new place in the list (its place is its priority).
    @State private var draggingProjectId: String?
    /// How far the dragged card sits from its current place in the list, and how much of the drag already became list moves.
    @State private var dragOffset: CGFloat = 0
    @State private var dragConsumed: CGFloat = 0
    @State private var projectRowHeight: CGFloat = 58
    @ObservedObject private var tweaks = TweakCenter.shared
    @ObservedObject private var editMode = EditModeState.shared
    @ObservedObject private var runClock = RunClock.shared
    /// How far the window's close/minimise/zoom buttons reach from the top edge (t14); nil until measured.
    @State private var trafficLightBottom: CGFloat?
    /// The project column is hidden (t15); remembered across launches.
    @AppStorage("t15.sidebarHidden") private var sidebarHidden = false
    /// The last screen that was not Settings, where the gear button goes back to (t20).
    @State private var screenBeforeSettings: SidebarDestination = .overview
    /// Refresh button state (t17): spinning, just finished (shows a tick), and when it last ran.
    @State private var refreshing = false
    @State private var refreshDone = false
    @State private var lastRefreshAt: Date?
    /// Project the live log belongs to (t36), bound to the log file it was read from: «Lab cải tiến» of another project does not show it.
    @State private var logProjectId: String?
    @State private var logOwnerPath: String?
    /// Region whose button is under the pointer in the edit-mode row (t35): its panel gets a dashed outline.
    @State private var hoveredRegion: String?

    /// The left column is folded away (t15).
    private var sidebarCollapsed: Bool { TweakFlags.on("t15") && sidebarHidden }

    /// The row «Khung trái / Khung phải / Màn đang xem» shows only in edit mode, outside a capture, with no popup on top (t35).
    private var regionButtonsVisible: Bool { editMode.on && !editMode.capturing && tweaks.topPopup == nil }

    private var isSoulProject: Bool { store.selectedProject?.hasEvolutionPlugin == true }

    /// Tickets of the selected project waiting for the owner.
    private var projectInboxCount: Int {
        store.inboxItems.filter { $0.projectId == store.selectedProjectId }.count
    }

    private var filteredProjects: [Project] {
        let q = projectFilter.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if q.isEmpty { return store.projects }
        return store.projects.filter { $0.name.lowercased().contains(q) || $0.id.lowercased().contains(q) }
    }

    /// Where the right panel and the screen in view are laid out (the body below), for regions picked from the button row (t35).
    private static let mainPanelLine = #line
    var body: some View {
        ZStack {
            LiquidCanvasBackground()

            // Owner 02/12/2026: less padding, more room for the work.
            HStack(spacing: TweakFlags.on("t35") && sidebarCollapsed ? 0 : 8) {
                if TweakFlags.on("t35") {
                    // Always in the layout: the width folds 226↔0 while the column slides out and fades,
                    // so the right panel widens in the same beat. The mask clips, leaving room for the shadow.
                    sidebarPanel
                        .frame(width: 226)
                        .overlay { regionOutline("sidebar.panel", cornerRadius: 18) }
                        .offset(x: sidebarCollapsed ? -226 : 0)
                        .opacity(sidebarCollapsed ? 0 : 1)
                        .frame(width: sidebarCollapsed ? 0 : 226, alignment: .leading)
                        .mask(Rectangle().padding(-40))
                        .allowsHitTesting(!sidebarCollapsed)
                        .accessibilityHidden(sidebarCollapsed)
                } else {
                    if !(TweakFlags.on("t15") && sidebarHidden) {
                        sidebarPanel
                            .frame(width: 226)
                            .transition(.move(edge: .leading).combined(with: .opacity))
                    }
                }

                VStack(spacing: 0) {
                    topRightUtilityBar
                    statusBanners
                    // Top-aligned and clipped: a screen taller than the window is cut at the bottom,
                    // never centred so that its title slides under the window's title bar.
                    // A new screen fades and rises in; the old one fades out first. The id is the screen, not the project,
                    // so a screen keeps its own state when the owner switches project (it reloads through its own onChange).
                    ZStack(alignment: .top) {
                        detailView
                            .environment(\.liveLogProjectId, TweakFlags.on("t36") ? liveLogShown.project : nil)
                            .environment(\.liveLogWaiting, TweakFlags.on("t36") && liveLogShown.waiting)
                            .id(String(describing: store.destination))
                            .transition(.asymmetric(insertion: .opacity.combined(with: .offset(y: 12)), removal: .opacity))
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    }
                    .animation(.easeOut(duration: 0.24), value: String(describing: store.destination))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .clipped()
                    .whenFlag("t35") {
                        $0.editableFrame("main.screen", "Màn đang xem", line: Self.mainPanelLine)
                            .overlay { regionOutline("main.screen", cornerRadius: 12) }
                    }
                }
                .liquidGlassPanel(cornerRadius: 18, opacity: 0.50)
                .whenFlag("t35") {
                    $0.editableFrame("main.panel", "Cả khung phải", line: Self.mainPanelLine)
                        .overlay { regionOutline("main.panel", cornerRadius: 18) }
                }
            }
            .whenFlag("t35") { $0.animation(.spring(response: 0.35, dampingFraction: 0.88), value: sidebarHidden) }
            // The panels start just under the window's three buttons (measured, plus a small gap),
            // not 8pt from the edge where the buttons sat on the sidebar.
            .padding(.top, (trafficLightBottom ?? 22) + 6)
            .padding([.horizontal, .bottom], 8)
            // The whole window as one region («Chọn cả cửa sổ» in the edit-mode bar): its frame only, no outline.
            .editableFrame(EditAnchor.wholeWindowId, "Cả cửa sổ")
            // The hidden title bar still keeps ~28pt of safe area on top; let the panels rise into it.
            .ignoresSafeArea(.container, edges: .top)

            // Edit mode and the basket float at the bottom: the top bar stays usable.
            VStack {
                Spacer()
                HStack(alignment: .bottom, spacing: 12) {
                    Spacer()
                    if TweakFlags.on("t35") {
                        VStack(alignment: .trailing, spacing: 8) {
                            if regionButtonsVisible {
                                regionButtonRow
                                    .transition(.move(edge: .bottom).combined(with: .opacity))
                            }
                            EditModeBar()
                        }
                        .animation(.easeOut(duration: 0.18), value: editMode.on)
                    } else {
                        EditModeBar()
                    }
                    // Out of the «before» picture while a region is photographed.
                    if !editMode.capturing { BasketCapsule() }
                }
                .padding(.leading, 250).padding([.trailing, .bottom], 18)
            }
            .animation(.easeOut(duration: 0.2), value: tweaks.basket.count)
        }
        // With a tweakable popup open, these open on top of the popup instead (`.tweakablePopup`).
        .sheet(item: Binding(get: { tweaks.topPopup == nil ? tweaks.draft : nil }, set: { tweaks.draft = $0 })) { d in
            TweakComposerSheet(draft: d)
                .environmentObject(store)
                .preferredColorScheme(store.preferredScheme)
        }
        .sheet(isPresented: Binding(get: { tweaks.centerHost == nil && tweaks.showCenter }, set: { tweaks.showCenter = $0 })) {
            TweakCenterView()
                .environmentObject(store)
                .preferredColorScheme(store.preferredScheme)
        }
        .onChange(of: store.destination) { dest in
            if TweakFlags.on("t20"), dest != .settings { screenBeforeSettings = dest }
        }
        // t36: recorded even with the flag off, so turning it back on mid-run already knows the log's project.
        .onChange(of: store.activeLogPath) { path in recordLogOwner(path) }
        .onChange(of: store.isRunningSomething) { busy in
            // A new build waiting for a quiet moment: open it as soon as the running work ends.
            if !busy, tweaks.hasPendingRestart, tweaks.canRestart { tweaks.restartNow() }
            runClock.update(busy: store.isBusy, running: busy)
        }
        // t14: the run's clock lives here (this view never goes away), so switching screens no longer restarts it at 0.
        .onChange(of: store.isBusy) { busy in runClock.update(busy: busy, running: store.isRunningSomething) }
        .onAppear {
            runClock.update(busy: store.isBusy, running: store.isRunningSomething)
            recordLogOwner(store.activeLogPath)
            // The window exists only after the first layout pass.
            DispatchQueue.main.async { measureTrafficLights() }
        }
        .alert(
            "Cho phép gửi mã tới model này?",
            isPresented: Binding(get: { store.pendingApproval != nil }, set: { if !$0 { store.pendingApproval = nil } }),
            presenting: store.pendingApproval
        ) { a in
            Button("Cho phép & chạy tiếp") { store.approvePendingPolicy() }
            Button("Không", role: .cancel) { store.pendingApproval = nil }
        } message: { a in
            Text("Dự án \(a.projectId) đang ở chế độ “Hỏi trước lần đầu”. Bước này sẽ gửi mã nguồn tới \(a.provider.displayName) · \(a.modelLabel). Cho phép một lần thì những lần sau với đúng model này không hỏi lại.")
        }
        .sheet(isPresented: $showRegisterProject) {
            RegisterProjectSheet()
                .environmentObject(store)
                .preferredColorScheme(store.preferredScheme)
        }
    }

    /// Binds the project to the log file it belongs to (t36).
    private func recordLogOwner(_ path: String?) {
        logOwnerPath = path
        logProjectId = path.map(liveLogOwner)
    }

    /// Project of a log file (t36): the one named in «job-<project>-…»/«…-<project>-item…», else the running ticket's, else the selected one.
    private func liveLogOwner(_ path: String) -> String {
        let name = URL(fileURLWithPath: path).lastPathComponent
        let named = store.projects.map(\.id)
            .filter { name.hasPrefix("job-\($0)-") || name.contains("-\($0)-item") }
            .max(by: { $0.count < $1.count })
        return named ?? store.runningTicket?.projectId ?? store.selectedProjectId
    }

    /// Where the live log shows (t36): on its own project; while a ticket runs on a log not yet its own, on the ticket's project, waiting for the new log.
    private var liveLogShown: (project: String?, waiting: Bool) {
        let logProject = store.activeLogPath.flatMap { $0 == logOwnerPath ? logProjectId : liveLogOwner($0) }
        if let ticketProject = store.runningTicket?.projectId, ticketProject != logProject { return (ticketProject, true) }
        return (logProject, false)
    }

    /// Light/Dark in English for the appearance button; "Hệ thống" stays (t20).
    private func appearanceText(_ mode: AppearanceMode) -> String {
        switch mode {
        case .light: return "Light"
        case .dark: return "Dark"
        case .system: return mode.label
        }
    }

    /// Text that always takes the width of `widest`, so a button does not resize when its text changes (t20).
    private func fixedWidthText(_ text: String, widest: String) -> some View {
        ZStack {
            Text(widest).hidden()
            Text(text)
        }
    }

    /// Reads where the window's three buttons end, so the panels can start right under them (t14).
    private func measureTrafficLights() {
        guard let window = NSApp.keyWindow ?? NSApp.windows.first(where: { $0.isVisible && $0.contentView != nil }),
              let close = window.standardWindowButton(.closeButton), let content = window.contentView else { return }
        let f = close.convert(close.bounds, to: content)
        let bottom = content.isFlipped ? f.maxY : content.bounds.height - f.minY
        if bottom > 0, bottom < 80 { trafficLightBottom = bottom }
    }

    /// Refreshes the data and plays the button's spin, then a tick, so the refresh is visible on every screen (t17).
    private func runRefresh() {
        guard !refreshing else { return }
        let stamp = Date()
        refreshDone = false
        refreshing = true
        lastRefreshAt = stamp
        store.refreshAll()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
            refreshing = false
            withAnimation(.easeInOut(duration: 0.2)) { refreshDone = true }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
            if lastRefreshAt == stamp { withAnimation(.easeInOut(duration: 0.2)) { refreshDone = false } }
        }
    }

    private var refreshHelp: String {
        guard let at = lastRefreshAt else { return "Làm mới dữ liệu" }
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return "Làm mới dữ liệu · lần cuối \(f.string(from: at))"
    }

    // Top-right bar inside main glass panel: Dark Mode toggle, Settings icon, Refresh, STOP
    private var topRightUtilityBar: some View {
        HStack(spacing: 10) {
            if TweakFlags.on("t15") {
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) { sidebarHidden.toggle() }
                } label: {
                    Image(systemName: "sidebar.left")
                        .font(.system(size: 12.5))
                }
                .buttonStyle(LiquidGlassButtonStyle(prominent: sidebarHidden))
                .help(sidebarHidden ? "Hiện cột trái (menu và danh sách dự án)" : "Ẩn cột trái để vùng làm việc rộng hơn")
            }
            if let proj = store.selectedProject {
                HStack(spacing: 6) {
                    ProjectIconView(project: proj, size: 18)
                    Text(proj.name)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(LiquidPalette.textPrimary(scheme))
                }
                if let evo = store.evolution, proj.hasEvolutionPlugin {
                    LiquidPill(
                        text: "Cấp \(evo.level)/7 · \(evo.progress)%",
                        dotColor: LiquidPalette.accentEmerald,
                        tint: LiquidPalette.accentEmerald,
                        filled: true
                    )
                }
            }
            if TweakFlags.on("t15"), store.isRunningSomething {
                runningInline
            }
            Spacer()

            if PreviewGuard.isPreview {
                LiquidPill(text: "BẢN XEM THỬ · dữ liệu sao chép · không ghi vào repo", dotColor: LiquidPalette.accentAmber,
                           tint: LiquidPalette.accentAmber, filled: true)
            }

            // «Sửa My Lab»: pick a region of the screen and say what to change (⌥E).
            Button {
                editMode.toggle()
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "cursorarrow.rays")
                    // While photographing, show the button as it normally looks so the «before» picture is clean.
                    if TweakFlags.on("t20") {
                        fixedWidthText(editMode.on && !editMode.capturing ? "Đang chọn vùng" : "Sửa", widest: "Đang chọn vùng")
                    } else {
                        Text(editMode.on && !editMode.capturing ? "Đang chọn vùng" : "Sửa")
                    }
                }
            }
            .buttonStyle(LiquidGlassButtonStyle(prominent: editMode.on && !editMode.capturing))
            .help("Chế độ sửa (⌥E): bấm vào vùng muốn đổi của chính My Lab rồi gõ yêu cầu.")
            .editable("topbar.tweak", "Nút Sửa")

            Button {
                tweaks.showCenter = true
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: tweaks.activeCount > 0 ? "hammer.fill" : "wand.and.rays")
                    if tweaks.readyCount + tweaks.activeCount > 0 {
                        Text("\(tweaks.readyCount + tweaks.activeCount)").font(.system(size: 11, weight: .bold, design: .rounded))
                    }
                }
            }
            .buttonStyle(LiquidGlassButtonStyle(prominent: tweaks.readyCount > 0, tint: LiquidPalette.accentAmber))
            .help("Sửa My Lab (⌥⇧E): các yêu cầu sửa, ảnh trước/sau, duyệt và quay lại.")

            // Dark / Light Mode toggle
            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    store.toggleDarkMode()
                }
            } label: {
                if TweakFlags.on("t20") {
                    HStack(spacing: 5) {
                        Image(systemName: store.appearance.icon)
                            .contentTransition(.opacity)
                        fixedWidthText(appearanceText(store.appearance), widest: "Hệ thống")
                            .contentTransition(.opacity)
                    }
                    .animation(.easeInOut(duration: 0.2), value: store.appearance)
                } else {
                    HStack(spacing: 5) {
                        Image(systemName: store.appearance.icon)
                        Text(store.appearance.label)
                    }
                }
            }
            .buttonStyle(LiquidGlassButtonStyle())
            .help("Giao diện: Sáng → Tối → Hệ thống (theo macOS). Bấm để đổi.")

            // Settings tab icon
            Button {
                if TweakFlags.on("t20") {
                    store.destination = store.destination == .settings ? screenBeforeSettings : .settings
                } else {
                    store.destination = .settings
                }
            } label: {
                Image(systemName: "gearshape.fill")
                    .font(.system(size: 13))
            }
            .buttonStyle(LiquidGlassButtonStyle(prominent: store.destination == .settings))
            .help(TweakFlags.on("t20") && store.destination == .settings
                  ? "Đang ở Cài đặt: bấm lần nữa để thoát"
                  : "Cài đặt (Model theo vai, Ngân sách, DB chỉ đọc)")

            // Refresh
            if TweakFlags.on("t17") {
                Button {
                    runRefresh()
                } label: {
                    ZStack {
                        Image(systemName: "arrow.clockwise")
                            .rotationEffect(.degrees(refreshing ? 360 : 0))
                            .animation(refreshing ? .linear(duration: 0.8).repeatForever(autoreverses: false) : .easeOut(duration: 0.2),
                                       value: refreshing)
                            .opacity(refreshDone ? 0 : 1)
                        Image(systemName: "checkmark")
                            .foregroundColor(LiquidPalette.accentEmerald)
                            .scaleEffect(refreshDone ? 1 : 0.6)
                            .opacity(refreshDone ? 1 : 0)
                    }
                    .font(.system(size: 12.5))
                }
                .buttonStyle(LiquidGlassButtonStyle())
                .help(refreshHelp)
            } else {
                Button {
                    store.refreshAll()
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 12.5))
                }
                .buttonStyle(LiquidGlassButtonStyle())
                .help("Làm mới dữ liệu")
            }

            // Global Emergency STOP
            Button {
                store.toggleStop()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: store.isStopped ? "play.fill" : "stop.fill")
                    if TweakFlags.on("t20") {
                        fixedWidthText(store.isStopped ? "Gỡ STOP" : "STOP", widest: "Gỡ STOP")
                    } else {
                        Text(store.isStopped ? "Gỡ STOP" : "STOP")
                    }
                }
            }
            .buttonStyle(LiquidGlassButtonStyle(prominent: true, tint: store.isStopped ? LiquidPalette.accentAmber : LiquidPalette.accentCoral))
            .help(store.isStopped
                  ? "Lab đang khoá: không lệnh AI hay lượt đo nào chạy được. Bấm để mở khoá."
                  : "Dừng khẩn cấp: giết ngay mọi lệnh AI và lượt đo đang chạy, rồi KHOÁ lab (tạo ~/.soul-lab/STOP) cho tới khi bấm “Gỡ STOP”. Chỉ muốn dừng vòng đang chạy thì dùng “Tạm dừng vòng”.")
        }
        .padding(.horizontal, 14)
        .padding(.top, 6)
        .padding(.bottom, 6)
        .editable("topbar", "Thanh trên cùng")
    }

    /// The lab's logo (`MyLabLogo.png` in the app bundle); the old symbol when running outside the bundle.
    @ViewBuilder
    private var brandLogo: some View {
        if let url = Bundle.main.url(forResource: "MyLabLogo", withExtension: "png"), let image = NSImage(contentsOf: url) {
            Image(nsImage: image)
                .resizable()
                .interpolation(.high)
                .frame(width: 36, height: 36)
                .shadow(color: Color.black.opacity(0.18), radius: 3, y: 1.5)
        } else {
            Image(systemName: "flask.fill")
                .font(.system(size: 18, weight: .bold))
                .foregroundColor(.white)
                .frame(width: 36, height: 36)
                .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Color(red: 0.4, green: 0.4, blue: 0.9)))
        }
    }

    /// Where the left column is laid out, for the region picked with «Khung trái» (t35).
    private static let sidebarPanelLine = #line
    private var sidebarPanel: some View {
        VStack(alignment: .leading, spacing: 14) {
            // App Brand Header
            HStack(spacing: 10) {
                brandLogo
                VStack(alignment: .leading, spacing: 1) {
                    Text("My Lab")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundColor(LiquidPalette.textPrimary(scheme))
                    Text("Claude · Gemini · Codex")
                        .font(.system(size: 10.5))
                        .foregroundColor(LiquidPalette.textMuted(scheme))
                }
                Spacer()
            }
            .padding(.top, 4)
            .editable("sidebar.brand", "Logo và tên app")

            // Consolidated 3 Core Tabs
            VStack(spacing: 4) {
                // All projects of the workspace, above the screens of the selected one.
                navRow(.home, title: "Nhà", icon: "house", badge: store.eco.suggestions.filter { $0.level == .act }.count)
                Divider().overlay(Color.white.opacity(0.08)).padding(.vertical, 2)
                // Each project has its own management screens: SoulCore (evolution plugin) keeps its roadmap,
                // Soul DB and data review; other projects get a report, their own journey and the improvement lab.
                if isSoulProject {
                    navRow(.overview, title: "Tổng quan & Lộ trình", icon: "map")
                    navRow(.soulJourney, title: "Hành trình Soul", icon: "chart.line.uptrend.xyaxis")
                    navRow(.improvement, title: "Cải tiến & Duyệt", icon: "wand.and.stars", badge: projectInboxCount)
                    navRow(.operate, title: "Vận hành & Phát hành", icon: "shippingbox")
                } else {
                    navRow(.overview, title: "Tổng quan", icon: "map")
                    navRow(.soulJourney, title: "Hành trình", icon: "chart.line.uptrend.xyaxis")
                    navRow(.improvement, title: "Lab cải tiến", icon: "flask", badge: projectInboxCount)
                    navRow(.operate, title: "Vận hành & Phát hành", icon: "shippingbox")
                }
            }
            .editable("sidebar.nav", "Menu các màn")

            Divider().overlay(Color.white.opacity(0.08))

            // Projects Section
            HStack {
                Text("DỰ ÁN")
                    .font(.system(size: 10.5, weight: .semibold))
                    .tracking(1.0)
                    .foregroundColor(LiquidPalette.textMuted(scheme))
                Spacer()
                Button {
                    showRegisterProject = true
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundColor(LiquidPalette.accentBlue)
                        .padding(5)
                        .background(Circle().fill(Color.white.opacity(scheme == .dark ? 0.08 : 0.6)))
                }
                .buttonStyle(.plain)
                .pointerCursor()
                .help("Đăng ký dự án mới")
            }

            LiquidSearchField(placeholder: "Tìm dự án...", text: $projectFilter)

            ScrollView(showsIndicators: false) {
                VStack(spacing: 8) {
                    ForEach(filteredProjects) { project in
                        projectCard(project)
                    }
                }
                .padding(TweakFlags.pick("t21", 6, 0))
            }
            .editable("sidebar.projects", "Danh sách dự án")

            Spacer(minLength: 4)

            // Bottom: what Soul spent today (no cap, owner 01/12/2026)
            if let budget = store.dbBundle?.budget {
                HStack {
                    Text("Soul hôm nay")
                        .font(.system(size: 10.5))
                        .foregroundColor(LiquidPalette.textMuted(scheme))
                    Spacer()
                    Text("\(formatTokens(budget.totalTokens)) · \(budget.totalCalls) lượt")
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundColor(LiquidPalette.textSecondary(scheme))
                }
                .padding(10)
                .liquidGlassCard(cornerRadius: 11)
                .editable("sidebar.budget", "Soul hôm nay")
            }
        }
        .padding(12)
        .liquidGlassPanel(cornerRadius: 18, opacity: 0.56)
        .whenFlag("t35") { $0.editableFrame("sidebar.panel", "Cả khung trái", line: Self.sidebarPanelLine) }
    }

    /// Photographs one of the big panels and opens the request composer, like a region clicked in edit mode (t35).
    /// «Màn đang xem» keeps its region id for the picture but points at the file of the screen in view.
    private func pickRegion(_ id: String, _ title: String, line: Int) {
        hoveredRegion = nil
        var anchor = EditAnchor(id: id, title: title, file: EditAnchor.sourceRelative(#filePath), line: line)
        if id == "main.screen" {
            let src = screenSource
            anchor.file = "SoulEvolutionLab/Views/\(src.file)"
            anchor.line = Self.declarationLine(of: src.type, in: src.file)
        }
        tweaks.pick(anchor)
    }

    /// File and type of the screen `detailView` shows now (t35).
    private var screenSource: (file: String, type: String) {
        switch store.destination {
        case .home: return ("HomeView.swift", "HomeView")
        case .operate: return ("OperateView.swift", "OperateView")
        case .overview: return isSoulProject ? ("OverviewView.swift", "OverviewView") : ("ProjectViews.swift", "ProjectOverviewView")
        case .soulJourney: return isSoulProject ? ("SoulJourneyView.swift", "SoulJourneyView") : ("ProjectViews.swift", "ProjectJourneyView")
        case .improvement: return ("ImprovementHubView.swift", "ImprovementHubView")
        case .settings: return ("SettingsView.swift", "SettingsView")
        }
    }

    /// Line of `struct <type>` in a file next to this one, read from the source so it never goes stale; 1 when not found.
    private static func declarationLine(of type: String, in file: String, here: String = #filePath) -> Int {
        let url = URL(fileURLWithPath: here).deletingLastPathComponent().appendingPathComponent(file)
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return 1 }
        let lines = text.components(separatedBy: "\n")
        return (lines.firstIndex { $0.hasPrefix("struct \(type):") || $0.hasPrefix("struct \(type) ") } ?? 0) + 1
    }

    /// Edit-mode row to pick a whole panel: the left column (when shown), the right panel, the screen in view (t35).
    private var regionButtonRow: some View {
        HStack(spacing: 8) {
            Image(systemName: "rectangle.dashed")
            Text("Chọn khung:")
                .font(.system(size: 12, weight: .semibold))
            if !sidebarCollapsed {
                regionButton("sidebar.panel", label: "Khung trái", title: "Cả khung trái", icon: "sidebar.left",
                             line: Self.sidebarPanelLine, help: "Chọn cả cột trái (menu và danh sách dự án) làm một vùng.")
            }
            regionButton("main.panel", label: "Khung phải", title: "Cả khung phải", icon: "rectangle.righthalf.inset.filled",
                         line: Self.mainPanelLine, help: "Chọn cả khung bên phải (thanh trên cùng và màn đang xem) làm một vùng.")
            regionButton("main.screen", label: "Màn đang xem", title: "Màn đang xem", icon: "rectangle.inset.filled",
                         line: Self.mainPanelLine, help: "Chọn riêng màn đang xem (không gồm thanh trên cùng) làm một vùng.")
        }
        .foregroundColor(.white)
        .padding(.horizontal, 12).padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(LiquidPalette.accentBlue.opacity(0.92)))
        .shadow(color: .black.opacity(0.2), radius: 12, y: 4)
        .onDisappear { hoveredRegion = nil }
    }

    private func regionButton(_ id: String, label: String, title: String, icon: String, line: Int, help: String) -> some View {
        Button {
            pickRegion(id, title, line: line)
        } label: {
            Label(label, systemImage: icon)
        }
        .buttonStyle(LiquidGlassButtonStyle(prominent: hoveredRegion == id))
        .help(help)
        .onHover { inside in
            if inside { hoveredRegion = id } else if hoveredRegion == id { hoveredRegion = nil }
        }
    }

    /// Dashed outline over a panel while its button in the edit-mode row is under the pointer; never in a capture (t35).
    @ViewBuilder
    private func regionOutline(_ id: String, cornerRadius: CGFloat) -> some View {
        if TweakFlags.on("t35"), regionButtonsVisible, hoveredRegion == id {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(LiquidPalette.accentBlue.opacity(0.06))
                .overlay(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .strokeBorder(LiquidPalette.accentBlue, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                )
                .allowsHitTesting(false)
                .transition(.opacity)
        }
    }

    private func navRow(_ dest: SidebarDestination, title: String, icon: String, badge: Int = 0) -> some View {
        let active = store.destination == dest
        return Button {
            store.destination = dest
        } label: {
            HStack(spacing: 9) {
                Image(systemName: icon)
                    .font(.system(size: 13))
                    .foregroundColor(active ? LiquidPalette.accentBlue : LiquidPalette.textSecondary(scheme))
                    .frame(width: 18)
                Text(title)
                    .font(.system(size: 13.5, weight: active ? .semibold : .regular))
                    .foregroundColor(active ? LiquidPalette.textPrimary(scheme) : LiquidPalette.textSecondary(scheme))
                    .lineLimit(1).minimumScaleFactor(0.8)
                Spacer()
                if badge > 0 {
                    Text("\(badge)")
                        .font(.system(size: TweakFlags.pick("t25", 10, 11), weight: .bold, design: .rounded))
                        .padding(.horizontal, TweakFlags.pick("t25", 5, 7))
                        .padding(.vertical, TweakFlags.pick("t25", 1, 2))
                        .background(Capsule().fill(LiquidPalette.accentCoral))
                        .foregroundColor(.white)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(active ? (scheme == .dark ? Color.white.opacity(0.11) : Color.white.opacity(0.8)) : Color.clear)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .stroke(active ? LiquidPalette.accentBlue.opacity(0.35) : Color.clear, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .pointerCursor()
    }

    /// Opens the ticket in «Lab cải tiến», switching to its project first when another one is selected (t23).
    private func openRunningTicket(_ item: ImprovementItem) {
        if item.projectId != store.selectedProjectId { store.selectProject(item.projectId) }
        store.openItem(item.id)
    }

    /// The running work in the top bar (t15): spinner, what runs, clock, ticket cost, «Xem» and «Tạm dừng vòng».
    private var runningInline: some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Group {
                if let until = store.round.waitUntil, !store.isBusy {
                    TimelineView(.periodic(from: .now, by: 1)) { ctx in
                        let left = max(0, Int(until.timeIntervalSince(ctx.date)))
                        Text(left > 0
                             ? "Sếp vừa chat · chạy \(store.round.waitChunk) sau \(left / 60):\(String(format: "%02d", left % 60))"
                             : "Sếp vừa chat · đang kiểm lại lượt chat…")
                            .font(.system(size: 12, design: .monospaced))
                    }
                } else {
                    let text = store.isBusy ? store.busyMessage : (store.round.progressText.isEmpty ? "Đang chạy…" : store.round.progressText)
                    Text(text)
                        .font(.system(size: 12))
                        .help(text)
                }
            }
            .foregroundColor(LiquidPalette.textPrimary(scheme))
            .lineLimit(1)
            .truncationMode(.tail)
            if let start = runClock.since {
                TimelineView(.periodic(from: .now, by: 1)) { ctx in
                    Label(AutoScrollLog.elapsed(ctx.date.timeIntervalSince(start)), systemImage: "timer")
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundColor(LiquidPalette.textSecondary(scheme))
                        .lineLimit(1)
                        .fixedSize()
                }
                .help("Thời gian chạy của việc hiện tại.")
            }
            if let t = store.runningTicket {
                LiquidPill(text: "#\(t.id) · \(store.ticketCost(itemId: t.id).usdText)", dotColor: LiquidPalette.accentAmber, tint: LiquidPalette.accentAmber, filled: true)
                    .fixedSize()
                    .help("Chi phí của ticket “\(t.title)” (cập nhật liên tục). Mỗi ticket tính riêng.")
                Button {
                    if TweakFlags.on("t23") { openRunningTicket(t) } else { store.openItem(t.id) }
                } label: {
                    Image(systemName: "eye")
                }
                .buttonStyle(LiquidGlassButtonStyle())
                .help("Xem: mở ticket #\(t.id) đang chạy trong Lab cải tiến.")
            }
            Button {
                store.pauseRound()
            } label: {
                Label("Tạm dừng vòng", systemImage: "pause.fill")
                    .fixedSize()
            }
            .buttonStyle(LiquidGlassButtonStyle(prominent: true, tint: LiquidPalette.accentAmber))
            .disabled(store.pauseRequested)
            .help("Dừng lệnh AI hoặc lượt đo đang chạy. Không khoá lab: bấm lại bước đó là chạy tiếp.")
        }
        .padding(.leading, 6)
        .padding(.trailing, 2)
        .padding(.vertical, 2)
        .background(Capsule().fill(LiquidPalette.accentBlue.opacity(0.14)))
    }

    @ViewBuilder
    private var statusBanners: some View {
        if store.isRunningSomething && !TweakFlags.on("t15") {
            HStack(spacing: 10) {
                ProgressView().scaleEffect(0.65)
                if let until = store.round.waitUntil, !store.isBusy {
                    // The owner chatted: count down to the next chunk instead of «chờ thêm 3 phút».
                    TimelineView(.periodic(from: .now, by: 1)) { ctx in
                        let left = max(0, Int(until.timeIntervalSince(ctx.date)))
                        Text(left > 0
                             ? "Sếp vừa chat · chạy \(store.round.waitChunk) sau \(left / 60):\(String(format: "%02d", left % 60))"
                             : "Sếp vừa chat · đang kiểm lại lượt chat…")
                            .font(.system(size: 12.5, design: .monospaced)).foregroundColor(LiquidPalette.textPrimary(scheme))
                            .lineLimit(1)
                    }
                } else {
                    Text(store.isBusy ? store.busyMessage : (store.round.progressText.isEmpty ? "Đang chạy…" : store.round.progressText))
                        .font(.system(size: 12.5)).foregroundColor(LiquidPalette.textPrimary(scheme))
                        .lineLimit(1)
                }
                if let start = runClock.since {
                    // How long the current run has gone on; kept by `RunClock`, so it survives switching screens.
                    TimelineView(.periodic(from: .now, by: 1)) { ctx in
                        Label(AutoScrollLog.elapsed(ctx.date.timeIntervalSince(start)), systemImage: "timer")
                            .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                            .foregroundColor(LiquidPalette.textSecondary(scheme))
                            .lineLimit(1)
                            .fixedSize()
                    }
                    .help("Thời gian chạy của việc hiện tại.")
                }
                Spacer()
                if let t = store.runningTicket {
                    LiquidPill(text: "#\(t.id) · \(store.ticketCost(itemId: t.id).usdText)", dotColor: LiquidPalette.accentAmber, tint: LiquidPalette.accentAmber, filled: true)
                        .help("Chi phí của ticket “\(t.title)” (cập nhật liên tục). Mỗi ticket tính riêng.")
                    // «Xem»: jump to the running ticket in «Lab cải tiến».
                    Button {
                        if TweakFlags.on("t23") { openRunningTicket(t) } else { store.openItem(t.id) }
                    } label: {
                        Label("Xem", systemImage: "eye")
                    }
                    .buttonStyle(LiquidGlassButtonStyle())
                    .help("Mở ticket #\(t.id) đang chạy trong Lab cải tiến.")
                }
                Button {
                    store.pauseRound()
                } label: {
                    Label("Tạm dừng vòng", systemImage: "pause.fill")
                }
                .buttonStyle(LiquidGlassButtonStyle(prominent: true, tint: LiquidPalette.accentAmber))
                .disabled(store.pauseRequested)
                .help("Dừng lệnh AI hoặc lượt đo đang chạy. Không khoá lab: bấm lại bước đó là chạy tiếp.")
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .background(LiquidPalette.accentBlue.opacity(0.16))
        }
        if let err = store.bannerError {
            HStack {
                Image(systemName: "exclamationmark.triangle.fill").foregroundColor(LiquidPalette.accentCoral)
                Text(err).font(.system(size: 12.5)).foregroundColor(LiquidPalette.textPrimary(scheme)).textSelection(.enabled)
                Spacer()
                if store.bannerItemId != nil {
                    Button("Xem") {
                        if TweakFlags.on("t23") {
                            if let item = store.allItems.first(where: { $0.id == store.bannerItemId }),
                               item.projectId != store.selectedProjectId {
                                store.selectProject(item.projectId)
                            }
                            store.openBannerItem()
                        } else {
                            store.openBannerItem()
                        }
                    }.buttonStyle(LiquidGlassButtonStyle(prominent: true))
                }
                if !PreviewGuard.isPreview {
                    Button {
                        tweaks.fixError(err)
                    } label: { Label("Sửa lỗi này", systemImage: "ladybug") }
                        .buttonStyle(LiquidGlassButtonStyle(tint: LiquidPalette.accentCoral))
                        .help("Lab gom lỗi, log, thao tác cuối của sếp và commit đang chạy, rồi nhờ AI tìm nguyên nhân và sửa.")
                }
                Button("Đóng") { store.bannerError = nil }.buttonStyle(LiquidGlassButtonStyle())
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .background(LiquidPalette.accentCoral.opacity(0.16))
        }
        if let crash = tweaks.crashOffer {
            HStack {
                Image(systemName: "exclamationmark.octagon.fill").foregroundColor(LiquidPalette.accentCoral)
                Text(crash.error + " Nhờ AI đọc báo cáo và sửa?").font(.system(size: 12.5)).foregroundColor(LiquidPalette.textPrimary(scheme))
                Spacer()
                Button { tweaks.fixCrash() } label: { Label("Sửa lỗi này", systemImage: "ladybug") }
                    .buttonStyle(LiquidGlassButtonStyle(prominent: true, tint: LiquidPalette.accentCoral))
                Button("Bỏ qua") { tweaks.crashOffer = nil }.buttonStyle(LiquidGlassButtonStyle())
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .background(LiquidPalette.accentCoral.opacity(0.16))
        }
        if tweaks.hasPendingRestart {
            HStack {
                Image(systemName: "arrow.triangle.2.circlepath").foregroundColor(LiquidPalette.accentEmerald)
                Text(tweaks.canRestart
                     ? "Bản mới của My Lab (\(tweaks.pendingLabel)) đã build xong."
                     : "Bản mới của My Lab (\(tweaks.pendingLabel)) đã build xong: tự mở lại khi \(tweaks.restartBlockReason).")
                    .font(.system(size: 12.5)).foregroundColor(LiquidPalette.textPrimary(scheme))
                Spacer()
                Button("Mở lại ngay") { tweaks.restartNow() }
                    .buttonStyle(LiquidGlassButtonStyle(prominent: true))
                    .disabled(!tweaks.canRestart)
                Button("Để sau") { tweaks.pendingRestart = nil; tweaks.pendingMergeRestart = nil }.buttonStyle(LiquidGlassButtonStyle())
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .background(LiquidPalette.accentEmerald.opacity(0.15))
        }
        if let ok = store.bannerSuccess {
            HStack {
                Image(systemName: "checkmark.circle.fill").foregroundColor(LiquidPalette.accentEmerald)
                Text(ok).font(.system(size: 12.5)).foregroundColor(LiquidPalette.textPrimary(scheme)).textSelection(.enabled)
                Spacer()
                if store.bannerItemId != nil {
                    Button("Xem") { store.openBannerItem() }.buttonStyle(LiquidGlassButtonStyle(prominent: true))
                }
                Button("Đóng") { store.bannerSuccess = nil }.buttonStyle(LiquidGlassButtonStyle())
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .background(LiquidPalette.accentEmerald.opacity(0.15))
            // t24: seen (window in front) → closes by itself after 5s; the wait restarts when the window comes back to the front.
            .task(id: "\(ok)|\(controlActiveState != .inactive)") {
                guard TweakFlags.on("t24"), controlActiveState != .inactive else { return }
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                if !Task.isCancelled, store.bannerSuccess == ok {
                    withAnimation(.easeOut(duration: 0.2)) { store.bannerSuccess = nil }
                }
            }
        }
    }

    @ViewBuilder
    private var detailView: some View {
        switch store.destination {
        case .home:
            HomeView()
        case .operate:
            OperateView()
        case .overview:
            if isSoulProject { OverviewView() } else { ProjectOverviewView() }
        case .soulJourney:
            if isSoulProject { SoulJourneyView() } else { ProjectJourneyView() }
        case .improvement:
            ImprovementHubView()
        case .settings:
            SettingsView()
        }
    }

    /// One project in the sidebar. Click selects it; dragging it up or down changes its place, and the place is its
    /// priority (1 on top). A plain view with gestures, not a Button: on macOS a Button swallows the drag.
    private func projectCard(_ project: Project) -> some View {
        let selected = project.id == store.selectedProjectId
        let dragging = draggingProjectId == project.id
        let openCount = store.allItems.filter { $0.projectId == project.id && !$0.state.isTerminal }.count
        let pitch = projectRowHeight + 8
        let phase = TweakFlags.on("t21") ? projectPhase(for: project) : nil
        return HStack(alignment: .top, spacing: 9) {
            ProjectIconView(project: project, size: 30)
            VStack(alignment: .leading, spacing: 3) {
                Text(project.name)
                    .font(.system(size: 13, weight: selected ? .bold : .semibold))
                    .foregroundColor(selected ? LiquidPalette.accentBlue : LiquidPalette.textPrimary(scheme))
                    .lineLimit(1)
                Text(phase.map { "\($0.label) · ưu tiên \(project.priority)" } ?? "\(openCount) mở · ưu tiên \(project.priority)")
                    .font(.system(size: 11))
                    .lineLimit(1)
                    .foregroundColor(selected ? LiquidPalette.textSecondary(scheme) : LiquidPalette.textMuted(scheme))
            }
            Spacer()
            lightDot(store.projectLight(for: project), phase: phase)
                .padding(.top, 4)
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .liquidGlassCard(cornerRadius: 13, highlighted: selected || dragging)
        .overlay {
            if let phase {
                ProjectPhaseBackdrop(phase: phase, cornerRadius: 13)
                    .id(phase)
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.35), value: phase)
        .overlay {
            // The project the screens on the right belong to: tinted card and strong border.
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(LiquidPalette.accentBlue.opacity(selected ? (scheme == .dark ? 0.20 : 0.13) : 0))
                .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .stroke(LiquidPalette.accentBlue.opacity(selected ? 0.95 : 0), lineWidth: 1.6))
                .allowsHitTesting(false)
        }
        .shadow(color: LiquidPalette.accentBlue.opacity(selected ? 0.38 : 0), radius: 9, y: 2)
        .animation(.easeOut(duration: 0.2), value: selected)
        .background(GeometryReader { geo in
            Color.clear.onAppear { projectRowHeight = geo.size.height }
        })
        .contentShape(Rectangle())
        .scaleEffect(dragging ? 1.03 : 1)
        .shadow(color: .black.opacity(dragging ? 0.22 : 0), radius: 10, y: 4)
        .offset(y: dragging ? dragOffset : 0)
        .zIndex(dragging ? 1 : 0)
        .pointerCursor()
        .help(projectFilter.isEmpty
              ? (TweakFlags.on("t40") && projectPhase(for: project) != nil
                 ? "Bấm để mở ticket đang chạy · kéo lên xuống để đổi thứ tự ưu tiên"
                 : "Bấm để mở · kéo lên xuống để đổi thứ tự ưu tiên")
              : "")
        .onTapGesture {
            if TweakFlags.on("t40") {
                store.selectProject(project.id)
                if projectPhase(for: project) != nil {
                    if let ticket = activeTicket(for: project) {
                        store.openItem(ticket.id)
                    } else {
                        store.destination = .improvement
                    }
                }
            } else {
                store.selectProject(project.id)
            }
        }
        .gesture(
            // Global space: the card's own space moves with it when the list reorders under the pointer.
            DragGesture(minimumDistance: 5, coordinateSpace: .global)
                .onChanged { value in
                    if draggingProjectId != project.id {
                        draggingProjectId = project.id
                        dragConsumed = 0
                    }
                    let steps = Int(((value.translation.height - dragConsumed) / pitch).rounded())
                    if steps != 0 {
                        // The list move and the offset change together, so the card stays under the pointer.
                        withAnimation(.easeInOut(duration: 0.15)) {
                            let moved = store.shiftProject(project.id, by: steps)
                            dragConsumed += CGFloat(moved) * pitch
                            dragOffset = value.translation.height - dragConsumed
                        }
                    } else {
                        dragOffset = value.translation.height - dragConsumed
                    }
                }
                .onEnded { _ in
                    withAnimation(.easeOut(duration: 0.15)) {
                        dragOffset = 0
                        draggingProjectId = nil
                    }
                    dragConsumed = 0
                    store.saveProjectOrder()
                },
            // Off while a search filter hides part of the list.
            including: projectFilter.isEmpty ? .all : .subviews
        )
    }

    /// What the project is doing now: the AI call or test running live first, then its tickets' states.
    /// Coding wins, then review, then measuring, then planning; nil when idle.
    private func projectPhase(for project: Project) -> ProjectPhase? {
        let items = store.allItems.filter { $0.projectId == project.id }
        let ids = Set(items.map(\.id))
        var phases = Set<ProjectPhase>()
        var handedOff: Int64?
        if store.isBusy, let active = store.activeItemId, ids.contains(active) {
            let roles = store.activeRunModels.keys
            if roles.contains("implement") {
                // The worker handed off: `finishCode` reports its steps as «#id vòng N · …» while it checks the diff and runs the checks.
                if store.busyMessage.hasPrefix("#\(active) vòng ") {
                    handedOff = active
                    phases.insert(.measuring)
                } else {
                    phases.insert(.coding)
                }
            }
            if roles.contains("review") { phases.insert(.reviewing) }
            if roles.contains(where: { ["propose", "critique", "synthesise"].contains($0) }) { phases.insert(.planning) }
        }
        if store.round.running, let running = store.round.runningItemId, ids.contains(running) { phases.insert(.measuring) }
        if store.pipelineStep.keys.contains(where: ids.contains) { phases.insert(.measuring) }
        for item in items {
            switch item.state {
            case .working where item.id == handedOff: phases.insert(.measuring)
            case .working: phases.insert(.coding)
            case .measuring: phases.insert(.measuring)
            case .planning: phases.insert(.planning)
            default: break
            }
        }
        return [ProjectPhase.coding, .reviewing, .measuring, .planning].first(where: phases.contains)
    }

    /// The ticket of the project running now: the live one, else working, measuring, then the most recently updated planning one.
    private func activeTicket(for project: Project) -> ImprovementItem? {
        if let running = store.runningTicket, running.projectId == project.id { return running }
        let items = store.allItems.filter { $0.projectId == project.id }
        for state in [ItemState.working, .measuring, .planning] {
            if let item = items.filter({ $0.state == state }).max(by: { $0.updatedAt < $1.updatedAt }) { return item }
        }
        return nil
    }

    @ViewBuilder
    private func lightDot(_ light: ProjectLight, phase: ProjectPhase? = nil) -> some View {
        if let phase {
            PulsingDot(color: phase.color, size: 7, active: true)
                .id(phase)
        } else {
            let color: Color = {
                switch light {
                case .waitingOwner: return LiquidPalette.accentCoral
                case .failed: return LiquidPalette.accentCoral
                case .running: return LiquidPalette.accentBlue
                case .idle: return LiquidPalette.accentEmerald
                }
            }()
            PulsingDot(color: color, size: 7, active: light == .running)
        }
    }
}

/// The step a project's tickets are at (t21), which sets the colour of its card in the sidebar.
enum ProjectPhase: Hashable {
    case planning, coding, reviewing, measuring

    var label: String {
        switch self {
        case .planning: return "Đang lập KH"
        case .coding: return "Đang code"
        case .reviewing: return "Đang review"
        case .measuring: return "Đang đo/test"
        }
    }

    var color: Color {
        switch self {
        case .planning: return LiquidPalette.accentEmerald
        case .coding: return LiquidPalette.accentBlue
        case .reviewing: return LiquidPalette.violetGlow
        case .measuring: return LiquidPalette.accentAmber
        }
    }
}

func formatTokens(_ count: Int) -> String {
    if count >= 1_000_000 {
        return String(format: "%.1fM", Double(count) / 1_000_000.0)
    } else if count >= 1_000 {
        return String(format: "%.1fk", Double(count) / 1_000.0)
    }
    return "\(count)"
}

/// When the work running now began (t14), kept outside the screens so a clock does not restart at 0 when the owner
/// switches screen and back. `busySince` is the AI/step call (`store.isBusy`, what the live logs show);
/// `runningSince` is any running work (`store.isRunningSomething`, what the top banner shows).
/// Only changed from `ContentView` on the main thread; not actor-bound so the live logs can read it too.
final class RunClock: ObservableObject {
    static let shared = RunClock()
    @Published private(set) var busySince: Date?
    @Published private(set) var runningSince: Date?

    /// The clock of the top banner: the current call if there is one, else the running work as a whole.
    var since: Date? { busySince ?? runningSince }

    func update(busy: Bool, running: Bool) {
        if busy { if busySince == nil { busySince = Date() } } else if busySince != nil { busySince = nil }
        if running || busy { if runningSince == nil { runningSince = Date() } } else if runningSince != nil { runningSince = nil }
    }
}

/// Position in a repeating cycle, 0...1, for time `t` with the cycle starting `delay` seconds late.
private func phaseCycle(_ t: Double, period: Double, delay: Double = 0) -> Double {
    let x = (t - delay).truncatingRemainder(dividingBy: period)
    return (x < 0 ? x + period : x) / period
}

/// Value at `u` between keyframes `(position, value)`; `eased` smooths each segment (ease-in-out).
private func phaseKeyframe(_ u: Double, _ points: [(Double, Double)], eased: Bool = false) -> Double {
    guard let first = points.first, let last = points.last else { return 0 }
    if u <= first.0 { return first.1 }
    for i in 1..<points.count where u <= points[i].0 {
        let (p0, v0) = points[i - 1]
        let (p1, v1) = points[i]
        var k = (u - p0) / (p1 - p0)
        if eased { k = k * k * (3 - 2 * k) }
        return v0 + (v1 - v0) * k
    }
    return last.1
}

/// The animated backdrop of a working project's card (t21): falling code, a magnifier over text, or a notebook ticking
/// off lines, in the phase colour on the right 62% of the card and fading out to the left. Still when Reduce Motion is on;
/// never takes clicks or drags.
struct ProjectPhaseBackdrop: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let phase: ProjectPhase
    let cornerRadius: CGFloat

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .trailing) {
                zone
                    .frame(width: geo.size.width * 0.62, height: geo.size.height)
                    .mask(
                        LinearGradient(
                            stops: [
                                .init(color: .clear, location: 0),
                                .init(color: .black, location: 0.35),
                                .init(color: .black, location: 1)
                            ],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .trailing)
        }
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private var zone: some View {
        if reduceMotion {
            animation(at: staticTime)
        } else {
            TimelineView(.animation) { context in
                animation(at: context.date.timeIntervalSinceReferenceDate)
            }
        }
    }

    private var staticTime: Double {
        switch phase {
        case .coding: return 1.5
        case .reviewing, .measuring: return 0
        case .planning: return 4.3
        }
    }

    @ViewBuilder
    private func animation(at t: Double) -> some View {
        switch phase {
        case .coding: ProjectCodeRain(color: phase.color, t: t)
        case .reviewing, .measuring: ProjectReviewLens(color: phase.color, t: t)
        case .planning: ProjectPlanNotebook(color: phase.color, t: t)
        }
    }
}

/// Five columns of code characters falling at their own speeds.
private struct ProjectCodeRain: View {
    let color: Color
    let t: Double

    private static let columns: [(chars: [String], duration: Double, delay: Double)] = [
        (["1", "0", "{", "}", ";", "<", "/", ">"], 3.0, 0),
        (["=>", "0", "1", "(", ")", ";", "}"], 2.2, 0.6),
        (["{", "1", "/", "0", "<", ">", "}", ";"], 3.4, 1.1),
        (["0", ";", "(", "1", ")", "{", "=>"], 2.6, 0.2),
        (["}", "<", "1", ";", "0", "/", "{", ">"], 3.1, 1.5)
    ]

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            ForEach(0..<Self.columns.count, id: \.self) { i in
                let column = Self.columns[i]
                let u = phaseCycle(t, period: column.duration, delay: column.delay)
                VStack(spacing: 0) {
                    ForEach(0..<column.chars.count, id: \.self) { j in
                        Text(column.chars[j]).frame(height: 12)
                    }
                }
                .offset(y: CGFloat(-110 + 190 * u))
            }
        }
        .font(.system(size: 11, design: .monospaced))
        .foregroundColor(color.opacity(0.32))
        .padding(.trailing, 28)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
    }
}

/// Five lines of fake text with a magnifier sliding over them: right, down, then back to the start (3.6s).
private struct ProjectReviewLens: View {
    let color: Color
    let t: Double

    private static let widths: [CGFloat] = [0.9, 0.65, 0.8, 0.5, 0.75]

    var body: some View {
        let u = phaseCycle(t, period: 3.6)
        let x = phaseKeyframe(u, [(0, 0), (0.25, 45), (0.5, 100), (0.75, 120), (1, 0)], eased: true)
        let y = phaseKeyframe(u, [(0, 0), (0.25, 6), (0.5, -4), (0.75, 8), (1, 0)], eased: true)
        ZStack(alignment: .topLeading) {
            VStack(alignment: .leading, spacing: 5) {
                ForEach(0..<Self.widths.count, id: \.self) { i in
                    RoundedRectangle(cornerRadius: 2)
                        .fill(color.opacity(0.3))
                        .frame(width: 150 * Self.widths[i], height: 4)
                }
            }
            .padding(.top, 2)
            ZStack(alignment: .topLeading) {
                Circle()
                    .fill(color.opacity(0.18))
                    .overlay(Circle().strokeBorder(color, lineWidth: 2))
                    .frame(width: 22, height: 22)
                Rectangle()
                    .fill(color)
                    .frame(width: 9, height: 2)
                    .rotationEffect(.degrees(45))
                    .offset(x: 20, y: 24)
            }
            .offset(x: CGFloat(x), y: CGFloat(10 + y))
        }
        .frame(width: 150, height: 46, alignment: .topLeading)
        .padding(.trailing, 36)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
    }
}

/// A notebook with three lines: each bar grows left to right, then its tick pops in; 5s cycle, lines 1.2s apart.
private struct ProjectPlanNotebook: View {
    let color: Color
    let t: Double

    private static let barWidths: [CGFloat] = [60, 44, 52]

    var body: some View {
        Canvas { ctx, _ in
            let page = Path(roundedRect: CGRect(x: 22, y: 4, width: 96, height: 40), cornerRadius: 4)
            ctx.fill(page, with: .color(color.opacity(0.06)))
            ctx.stroke(page, with: .color(color.opacity(0.4)), lineWidth: 1.5)
            for x in [38, 56, 74, 92, 108] as [CGFloat] {
                ctx.fill(Path(ellipseIn: CGRect(x: x - 2, y: 2, width: 4, height: 4)), with: .color(color.opacity(0.5)))
            }
            for row in 0..<3 {
                let y = 11 + 11 * CGFloat(row)
                let u = phaseCycle(t, period: 5, delay: 1.2 * Double(row))
                let barScale = phaseKeyframe(u, [(0, 0), (0.2, 1), (1, 1)])
                let barOpacity = phaseKeyframe(u, [(0, 1), (0.88, 1), (1, 0)])
                let tickOpacity = phaseKeyframe(u, [(0, 0), (0.22, 0), (0.3, 1), (0.88, 1), (1, 0)])
                let tickScale = phaseKeyframe(u, [(0, 0.3), (0.22, 0.3), (0.3, 1.25), (0.36, 1), (1, 1)])

                ctx.stroke(
                    Path(roundedRect: CGRect(x: 30, y: y, width: 7, height: 7), cornerRadius: 1.5),
                    with: .color(color.opacity(0.6)), lineWidth: 1.4
                )
                let bar = Path(roundedRect: CGRect(x: 43, y: y + 1.5, width: Self.barWidths[row] * CGFloat(barScale), height: 4), cornerRadius: 2)
                ctx.fill(bar, with: .color(color.opacity(0.5 * barOpacity)))

                var tick = ctx
                tick.opacity = tickOpacity
                tick.translateBy(x: 33.75, y: y + 3.5)
                tick.scaleBy(x: CGFloat(tickScale), y: CGFloat(tickScale))
                tick.translateBy(x: -33.75, y: -(y + 3.5))
                var path = Path()
                path.move(to: CGPoint(x: 31, y: y + 3.5))
                path.addLine(to: CGPoint(x: 33, y: y + 5.5))
                path.addLine(to: CGPoint(x: 36.5, y: y + 1.5))
                tick.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
            }
        }
        .frame(width: 150, height: 46)
        .padding(.trailing, 36)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
    }
}

/// Project the live log belongs to (t36); nil = unknown, the log shows on every project.
private struct LiveLogProjectKey: EnvironmentKey {
    static let defaultValue: String? = nil
}

/// The running ticket's log has not started yet (t36): the log on hand is an older run's.
private struct LiveLogWaitingKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var liveLogProjectId: String? {
        get { self[LiveLogProjectKey.self] }
        set { self[LiveLogProjectKey.self] = newValue }
    }
    var liveLogWaiting: Bool {
        get { self[LiveLogWaitingKey.self] }
        set { self[LiveLogWaitingKey.self] = newValue }
    }
}

private extension View {
    /// Applies `transform` only while the tweak flag is on; the view stays as it was when the flag is off.
    @ViewBuilder
    func whenFlag<V: View>(_ flag: String, _ transform: (Self) -> V) -> some View {
        if TweakFlags.on(flag) { transform(self) } else { self }
    }
}
