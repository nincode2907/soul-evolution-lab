import AppKit
import Combine
import SoulLabKit
import SwiftUI

/// Just the edit-mode switch and the hovered region: every editable view watches this, so it must stay small.
@MainActor
final class EditModeState: ObservableObject {
    static let shared = EditModeState()
    @Published var on = false
    /// True for the moment a region is photographed: outlines are hidden.
    @Published var capturing = false
    /// Regions under the pointer, outermost first: only the innermost one is outlined.
    @Published private(set) var hoverStack: [String] = []

    func toggle() {
        on.toggle()
        hoverStack = []
        TweakCenter.shared.note(on ? "Bật chế độ sửa" : "Tắt chế độ sửa")
    }

    /// Leaves edit mode whatever it was (a ⌥E pressed while a region is photographed must not turn it back on).
    func exit() {
        guard on else { hoverStack = []; return }
        on = false
        hoverStack = []
        TweakCenter.shared.note("Tắt chế độ sửa (đã chọn vùng)")
    }

    func hover(_ id: String, _ inside: Bool) {
        hoverStack.removeAll { $0 == id }
        if inside { hoverStack.append(id) }
    }

    var hovered: String? { hoverStack.last }
}

/// What the owner is writing before sending: the region, its picture, the words, the way it will go.
struct TweakDraft: Identifiable {
    let id = UUID()
    var kind: TweakKind
    var anchor: EditAnchor?
    var beforeImage: String?
    var text: String = ""
    var bug: BugContext?
    var lane: TweakLane?
    /// Model chosen in the composer (nil = the settings default of the lane).
    var provider: WorkerProvider?
    var model: String?
    var effort: WorkerEffort?
    /// “Duyệt checklist trước khi code” as ticked in the composer.
    var askChecklist: Bool?
    /// «Tinh chỉnh #N» chosen in the composer: the request goes on with applied change N behind N's flag.
    var refines: Int?
}

/// The commit the AI proposes when the owner settles an applied request («Chốt»): the owner reads and edits it, then confirms.
struct CommitDraft: Equatable {
    var subject: String
    var body: String
    var files: [String]
    /// Files that also hold other uncommitted changes: the commit would take those along.
    var overlap: [String]
    var version: ProjectVersion?
    var bump: ProjectVersion.Bump
    /// How the new version is written (the owner's choice when he confirmed «Áp dụng», else a tag).
    var mode: ProjectVersion.WriteMode = .tag
    var aiBump: ProjectVersion.Bump
    var reason: String
    var model: String
    var cost: Double
}

/// «Sửa My Lab»: the owner's requests to change the lab itself, from the region they picked to the new build running.
@MainActor
final class TweakCenter: ObservableObject {
    static let shared = TweakCenter()

    @Published private(set) var requests: [TweakRequest] = []
    @Published private(set) var rules: [OwnerRule] = []
    /// Facts about the shared machine for the tickets of every project (AI-written, owner-approved).
    @Published private(set) var envRules: [EnvRule] = []
    @Published private(set) var envWriting = false
    @Published var envMessage = ""
    @Published var basket: [TweakItem] = []
    @Published var draft: TweakDraft?
    @Published var showCenter = false
    @Published var selectedId: Int?
    /// The new build is in `dist/` and waits for a quiet moment to be opened.
    @Published var pendingRestart: TweakRequest?
    /// Same, after a ticket of the lab itself was merged through the improvement loop (no tweak request to point at).
    @Published var pendingMergeRestart: Int64?
    var hasPendingRestart: Bool { pendingRestart != nil || pendingMergeRestart != nil }
    /// The reopen helper is waiting for this process to end (one is enough, however often «Mở lại app ngay» is pressed).
    private var reopenScheduled = false
    /// Flags the lab's own code still reads (id → «path:line»), scanned from the repo.
    @Published private(set) var flagsInCode: [String: [String]] = [:]
    var pendingLabel: String {
        if let r = pendingRestart { return "#\(r.id)" }
        return pendingMergeRestart.map { "ticket #\($0)" } ?? ""
    }
    /// Last run ended without a normal quit and macOS kept a crash report.
    @Published var crashOffer: BugContext?
    @Published private(set) var liveLog: [Int: String] = [:]
    /// A config-lane request waiting for its project's data policy answer.
    @Published var scopeConfirmed: Set<Int> = []
    /// «Duyệt checklist trước khi code»: the AI writes what it will code, the owner approves, then it codes. On unless the owner turns it off.
    /// The composer starts ticked or not from the owner's last choice. A new key: the first version of this switch sat in the wrong place
    /// (the header of “Sửa My Lab”) and its stored value says nothing about what the owner wants.
    @Published var askChecklist: Bool = (UserDefaults.standard.object(forKey: "tweak.askChecklist.v2") as? Bool) ?? true {
        didSet { UserDefaults.standard.set(askChecklist, forKey: "tweak.askChecklist.v2") }
    }
    @Published var commitDrafts: [Int: CommitDraft] = [:]
    @Published private(set) var commitBusy: Set<Int> = []
    @Published var commitNotes: [Int: String] = [:]

    /// Popups (`.tweakablePopup`) open over the main window, innermost last. Edit mode works in the top one: its bar,
    /// pictures and composer belong to it, because a sheet of the main window cannot show while a popup covers it.
    @Published private(set) var popups: [String] = []
    var topPopup: String? { popups.last }
    /// «Sửa My Lab» is a popup too (regions inside it can be picked), but it is never the host of itself: it opens on the
    /// top popup under it, or on the main window.
    static let centerPopupId = "tweak-center"
    var centerHost: String? { popups.last { $0 != Self.centerPopupId } }
    /// For popups shown by views that do not pass the store along.
    var labStore: LabStore? { store }

    func popupOpened(_ id: String) {
        popups.removeAll { $0 == id }
        popups.append(id)
    }

    func popupClosed(_ id: String) { popups.removeAll { $0 == id } }

    /// Frames of editable regions in window coordinates, one per copy on screen (written during layout, so not published).
    private var frames: [String: [UUID: CGRect]] = [:]

    /// Regions seen on screen, by id (for requests started without a click, like `SOUL_LAB_AUTOTWEAK`).
    private var anchors: [String: EditAnchor] = [:]

    func setFrame(_ anchor: EditAnchor, _ instance: UUID, _ rect: CGRect?) {
        frames[anchor.id, default: [:]][instance] = rect
        anchors[anchor.id] = anchor
    }

    /// Copies of a region, top to bottom then left to right.
    private func ordered(_ id: String) -> [(UUID, CGRect)] {
        (frames[id] ?? [:]).sorted { a, b in
            abs(a.value.minY - b.value.minY) > 2 ? a.value.minY < b.value.minY : a.value.minX < b.value.minX
        }.map { ($0.key, $0.value) }
    }

    func frame(_ id: String, rank: Int) -> CGRect? {
        let list = ordered(id)
        return rank < list.count ? list[rank].1 : list.first?.1
    }
    private(set) var trail: [String] = []
    private weak var store: LabStore?
    private var workspace: TweakWorkspace?
    private var running: Int?
    private var previews: [Int: Process] = [:]
    private var logTimer: Timer?
    private var logPaths: [Int: String] = [:]

    var tweakStore: TweakStore { TweakStore(paths: store?.paths ?? LabPaths()) }
    static let labProjectId = "my-lab"

    // MARK: Start

    func attach(_ store: LabStore) {
        self.store = store
        let ts = TweakStore(paths: store.paths)
        TweakFlags.use(fileURL: ts.flagsURL)
        requests = ts.loadRequests()
        // Waiting requests scoped by an older rule: a file that became «guarded» (#27, TweakCenterView) asks the owner instead of blocking.
        for i in requests.indices where requests[i].state == .ready && requests[i].protectedFiles.contains(where: TweakContext.isGuarded) {
            requests[i].guardedFiles = requests[i].protectedFiles.filter(TweakContext.isGuarded)
            requests[i].protectedFiles = requests[i].protectedFiles.filter(TweakContext.isProtected)
        }
        rules = ts.loadRules()
        reloadEnvRules()
        trail = ts.loadTrail()
        if let repo = TweakContext.labRepoPath() { workspace = TweakWorkspace(repo: repo, paths: store.paths) }
        // Requests cut off by a quit go back to the owner as failed: their branch is still there to try again.
        var changed = false
        for i in requests.indices where requests[i].state.isActive {
            requests[i].state = .failed
            requests[i].error = "My Lab tắt khi yêu cầu này đang chạy. Bấm “Thử lại”."
            changed = true
        }
        if changed { save() }
        refreshFlagsInCode()
        installKeyMonitor()
        guard !PreviewGuard.isPreview else { return }
        checkLastRun(ts)
        // Disk: preview builds of finished requests and job logs older than 30 days.
        let finished = requests, logsDir = store.paths.logsDir
        Self.saveQueue.async {
            DiskJanitor.prunePreviews(store: ts, requests: finished)
            DiskJanitor.pruneLogs(logsDir: logsDir)
        }
        try? FileManager.default.createDirectory(at: ts.dir, withIntermediateDirectories: true)
        try? ISO8601DateFormatter().string(from: Date()).write(to: ts.runningMarkerURL, atomically: true, encoding: .utf8)
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: nil) { _ in
            try? FileManager.default.removeItem(at: ts.runningMarkerURL)
        }
    }

    private var keyMonitor: Any?

    /// ⌥E edit mode, ⌥⇧E «Sửa My Lab», Esc leaves edit mode. Read from the key's position (E = key code 14), not from
    /// the character: with ⌥ the E key types the accent «´», even inside a text field.
    private func installKeyMonitor() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])
            if event.keyCode == 14, mods == [.option] {
                if event.window?.identifier?.rawValue.hasPrefix(ProjectBrowserModel.windowId) == true {
                    Task { @MainActor in ProjectBrowserModel.shared.togglePick() }
                    return nil
                }
                Task { @MainActor in EditModeState.shared.toggle() }
                return nil
            }
            if event.keyCode == 14, mods == [.option, .shift] {
                Task { @MainActor in TweakCenter.shared.showCenter = true }
                return nil
            }
            // Esc leaves edit mode first, wherever it is on (in a popup it would otherwise close the popup).
            if event.keyCode == 53, mods.isEmpty, MainActor.assumeIsolated({ EditModeState.shared.on }),
               MainActor.assumeIsolated({ TweakCenter.shared.draft == nil }) {
                Task { @MainActor in EditModeState.shared.toggle() }
                return nil
            }
            return event
        }
    }

    /// After a restart on a new build: open the screen and the request the owner was on.
    func resumeIfNeeded() {
        // For screenshots: SOUL_LAB_EDITMODE=1 starts in edit mode.
        if ProcessInfo.processInfo.environment["SOUL_LAB_EDITMODE"] == "1" { EditModeState.shared.on = true }
        // For screenshots: SOUL_LAB_TWEAK=<id> opens «Sửa My Lab» on that request.
        if let raw = ProcessInfo.processInfo.environment["SOUL_LAB_TWEAK"], let id = Int(raw) {
            selectedId = id
            showCenter = true
        }
        let ts = tweakStore
        guard let data = try? Data(contentsOf: ts.resumeURL),
              let info = try? JSONDecoder().decode([String: String].self, from: data) else { return }
        try? FileManager.default.removeItem(at: ts.resumeURL)
        if let p = info["project"], store?.projects.contains(where: { $0.id == p }) == true { store?.selectedProjectId = p }
        if let s = info["screen"] { store?.destination = Self.destination(s) }
        if let raw = info["tweak"], let id = Int(raw) {
            update(id) { $0.setStep("apply.open", "Mở lại My Lab", .done, "đã mở lại trên bản mới") }
            selectedId = id
            showCenter = true
            store?.bannerSuccess = "My Lab đã mở lại trên bản mới (#\(id))."
        }
    }

    private func checkLastRun(_ ts: TweakStore) {
        guard let raw = try? String(contentsOf: ts.runningMarkerURL, encoding: .utf8),
              let since = ISO8601DateFormatter().date(from: raw.trimmingCharacters(in: .whitespacesAndNewlines)) else { return }
        guard let report = CrashReports.latest(process: "SoulEvolutionLab", since: since) else { return }
        crashOffer = BugContext(error: "My Lab tự tắt lần trước (\(report.headline)).", logTail: "", trail: trail,
                                crashReport: report.excerpt, commit: workspace.map { TweakRunner.headCommit(repo: $0.repo) } ?? "",
                                projectId: store?.selectedProjectId ?? "")
    }

    // MARK: Trail

    func note(_ text: String) {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        trail.append("\(f.string(from: Date())) \(text.prefix(200))")
        if trail.count > 40 { trail.removeFirst(trail.count - 40) }
        let copy = trail
        let ts = tweakStore
        DispatchQueue.global(qos: .utility).async { ts.saveTrail(copy) }
    }

    // MARK: Screens

    static func screenName(_ d: SidebarDestination) -> String {
        switch d {
        case .home: return "home"
        case .operate: return "operate"
        case .overview: return "overview"
        case .soulJourney: return "journey"
        case .improvement: return "improvement"
        case .settings: return "settings"
        }
    }

    static func destination(_ s: String) -> SidebarDestination {
        switch s {
        case "home": return .home
        case "operate": return .operate
        case "journey": return .soulJourney
        case "improvement": return .improvement
        case "settings": return .settings
        default: return .overview
        }
    }

    var windowSizeText: String {
        let size = RegionCapture.mainWindow?.frame.size ?? CGSize(width: 1300, height: 860)
        return "\(Int(size.width))x\(Int(size.height))"
    }

    // MARK: Composing

    /// The owner clicked a region in edit mode: photograph it now, leave edit mode, then ask what to change.
    func pick(_ anchor: EditAnchor, instance: UUID? = nil) {
        var a = anchor
        a.screen = Self.screenName(store?.destination ?? .overview)
        if let instance { a.instance = ordered(a.id).firstIndex { $0.0 == instance } ?? 0 }
        // The edit-mode outline, label, bar and basket must not be in the «before» picture: hide them for one frame, then photograph.
        EditModeState.shared.capturing = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            guard let self else { return }
            let shot = self.capture(anchorId: a.id, rank: a.instance, into: self.tweakStore.dir.appendingPathComponent("pending", isDirectory: true))
            // The whole window is only worth asking about with its picture: stay in edit mode and say so, so the owner can try again.
            if shot == nil, a.isWholeWindow || a.isWholePopup {
                EditModeState.shared.capturing = false
                let what = a.isWholePopup ? "popup" : "cửa sổ"
                self.store?.bannerError = "Không chụp được ảnh cả \(what). Bấm «Chọn cả \(what)» để thử lại."
                return
            }
            // Leave edit mode before the outlines come back, so they never show again after the pick.
            EditModeState.shared.exit()
            EditModeState.shared.capturing = false
            self.draft = TweakDraft(kind: .change, anchor: a, beforeImage: shot)
        }
    }

    /// «Chọn cả cửa sổ» in edit mode: the whole main window (sidebar and the screen in view) as one region;
    /// «Chọn cả popup» when a popup is on top: that popup.
    func pickWholeWindow() {
        let id = topPopup.map(EditAnchor.wholePopupId) ?? EditAnchor.wholeWindowId
        guard let anchor = anchors[id], let first = ordered(anchor.id).first else {
            store?.bannerError = topPopup == nil ? "Không thấy khung cả cửa sổ để chụp." : "Không thấy khung cả popup để chụp."
            return
        }
        pick(anchor, instance: first.0)
    }

    /// «Sửa lỗi này» on an error message: the lab gathers the context itself.
    func fixError(_ message: String) {
        guard let store else { return }
        var log = store.liveLogText
        if log.isEmpty, let path = store.activeLogPath, let text = try? String(contentsOfFile: path, encoding: .utf8) {
            log = WorkerAdapter.readableLog(text)
        }
        let item = store.bannerItemId.flatMap { id in store.allItems.first { $0.id == id } }
        let bug = BugContext(error: message, logTail: String(log.suffix(6000)), trail: trail,
                             commit: workspace.map { TweakRunner.headCommit(repo: $0.repo) } ?? "",
                             projectId: store.selectedProjectId,
                             ticketState: item.map { "#\($0.id) \($0.title) — \($0.state.label)" } ?? "")
        draft = TweakDraft(kind: .bug, anchor: nil, bug: bug)
    }

    func fixCrash() {
        guard let bug = crashOffer else { return }
        crashOffer = nil
        draft = TweakDraft(kind: .bug, anchor: nil, bug: bug)
    }

    func suggestedLane(for draft: TweakDraft) -> (lane: TweakLane, reason: String) {
        TweakContext.suggestLane(kind: draft.kind, items: [TweakItem(anchor: draft.anchor, text: draft.text)])
    }

    /// The settings default for a lane: the coder for code, the general AI model for panels.
    func defaultModel(for lane: TweakLane) -> (provider: WorkerProvider, model: String, effort: WorkerEffort) {
        guard let store else { return (.claude, "claude-sonnet-5-5", .medium) }
        return lane == .config ? (store.defaultAIProvider, store.defaultAIModel, store.defaultAIEffort)
                               : (store.defaultWorkerProvider, store.defaultWorkerModel, store.defaultWorkerEffort)
    }

    /// Model of a request: the owner's choice, else the lane's default now.
    private func modelFor(_ req: TweakRequest) -> (provider: WorkerProvider, model: String, effort: WorkerEffort) {
        let d = defaultModel(for: req.lane)
        guard let p = WorkerProvider(rawValue: req.provider), !req.model.isEmpty else { return d }
        return (p, req.model, WorkerEffort(rawValue: req.effort) ?? d.effort)
    }

    /// The model of the last item put in the basket goes with the whole basket.
    private var basketModel: (WorkerProvider, String, WorkerEffort)?

    func typicalText(_ lane: TweakLane) -> String? {
        TweakTiming.typicalSeconds(lane: lane, history: requests).map { "thường mất " + TweakTiming.text($0) }
    }

    func addToBasket(_ d: TweakDraft) {
        basket.append(TweakItem(anchor: d.anchor, text: d.text, beforeImage: d.beforeImage))
        if let p = d.provider, let m = d.model { basketModel = (p, m, d.effort ?? .medium) }
        if let ask = d.askChecklist { askChecklist = ask }
        draft = nil
        note("Thêm vào giỏ: \(d.text)")
    }

    func submit(_ d: TweakDraft) {
        if let ask = d.askChecklist { askChecklist = ask }   // the next composer starts from this choice
        let items = [TweakItem(anchor: d.anchor, text: d.text, beforeImage: d.beforeImage)]
        if d.kind == .change, let parent = d.refines.flatMap({ request($0) }), refineBlocker(parent) == nil {
            createRefinement(of: parent, items: items, model: d.provider.flatMap { p in d.model.map { (p, $0, d.effort ?? .medium) } },
                             askChecklist: d.askChecklist)
            draft = nil
            return
        }
        let suggestion = TweakContext.suggestLane(kind: d.kind, items: items)
        let lane = d.lane ?? suggestion.lane
        create(kind: d.kind, lane: lane, reason: d.lane == nil || d.lane == suggestion.lane ? suggestion.reason : "Sếp chọn “\(lane.label)”.",
               items: items, bug: d.bug) { req in
            if let ask = d.askChecklist { req.askChecklist = ask }
            if let p = d.provider, let m = d.model {
                req.provider = p.rawValue
                req.model = m
                req.effort = (d.effort ?? .medium).rawValue
            }
        }
        draft = nil
    }

    func submitBasket() {
        guard !basket.isEmpty else { return }
        let suggestion = TweakContext.suggestLane(kind: .change, items: basket)
        // A basket of config panels and code regions goes as code: config only when every item is a panel.
        let chosen = basketModel
        let ask = askChecklist
        create(kind: .change, lane: suggestion.lane, reason: suggestion.reason, items: basket, bug: nil) { req in
            if let (p, m, e) = chosen { req.provider = p.rawValue; req.model = m; req.effort = e.rawValue }
            req.askChecklist = ask
        }
        basket = []
        basketModel = nil
    }

    // MARK: Tinh chỉnh

    /// Why an applied change cannot be refined now (nil: it can).
    func refineBlocker(_ req: TweakRequest) -> String? {
        TweakRefine.blocker(req, in: requests, flagsInCode: flagsInCode, isOn: TweakFlags.on)
    }

    /// Applied changes with a flag whose code is in the picked region: the composer offers to refine them instead of a new request.
    func refineCandidates(for anchor: EditAnchor?) -> [TweakRequest] {
        guard let anchor, let repo = workspace?.repo ?? TweakContext.labRepoPath() else { return [] }
        return TweakRefine.candidates(for: anchor, repo: repo, all: requests, flagsInCode: flagsInCode, isOn: TweakFlags.on)
    }

    /// The root change and its refinements: they share one flag.
    func family(_ rootId: Int) -> [TweakRequest] {
        (request(rootId).map { [$0] } ?? []) + TweakRefine.refinements(of: rootId, in: requests)
    }

    /// «Tinh chỉnh» on an applied change: the owner says what else, on the change's own regions. Their «before» is the change's
    /// «after» (what the owner sees now), copied: the original pictures stay with the change.
    func refine(_ id: Int, text: String) {
        let what = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !what.isEmpty, let start = request(id), let root = TweakRefine.root(of: start, in: requests) else { return }
        if let why = refineBlocker(root) { store?.bannerError = why; return }
        let pending = tweakStore.dir.appendingPathComponent("pending", isDirectory: true)
        try? FileManager.default.createDirectory(at: pending, withIntermediateDirectories: true)
        // The newest picture of each region of the family: the last refinement's after, else the change's own.
        var latest: [String: (anchor: EditAnchor, image: String?)] = [:]
        var order: [String] = []
        for r in family(root.id) where r.state == .applied {
            for item in r.items {
                guard let a = item.anchor else { continue }
                if latest[a.captureKey] == nil { order.append(a.captureKey) }
                latest[a.captureKey] = (a, item.afterImage ?? latest[a.captureKey]?.image)
            }
        }
        var items: [TweakItem] = []
        for (n, key) in order.enumerated() {
            guard let entry = latest[key] else { continue }
            var before: String?
            if let img = entry.image, FileManager.default.fileExists(atPath: img) {
                let copy = pending.appendingPathComponent("refine-\(UUID().uuidString).png")
                if (try? FileManager.default.copyItem(atPath: img, toPath: copy.path)) != nil { before = copy.path }
            }
            let line = n == 0 ? what : "Vùng khác của #\(root.id): chỉ đổi nếu ý trên cần đổi cả ở đây."
            items.append(TweakItem(anchor: entry.anchor, text: line, beforeImage: before))
        }
        if items.isEmpty { items = [TweakItem(anchor: nil, text: what)] }
        createRefinement(of: root, items: items, model: nil, askChecklist: nil)
    }

    private func createRefinement(of root: TweakRequest, items: [TweakItem], model: (WorkerProvider, String, WorkerEffort)?, askChecklist ask: Bool?) {
        let files = Array(Set(family(root.id).filter { $0.state == .applied }.flatMap(\.changedFiles))).sorted()
        create(kind: .change, lane: .quick, reason: "Tinh chỉnh #\(root.id): sửa tiếp sau cờ \(root.flagId), không thêm cờ mới.", items: items, bug: nil) { req in
            req.refines = root.id
            req.extraAllowed = files
            req.askChecklist = ask ?? self.askChecklist
            if let (p, m, e) = model { req.provider = p.rawValue; req.model = m; req.effort = e.rawValue }
        }
    }

    private func create(kind: TweakKind, lane: TweakLane, reason: String, items: [TweakItem], bug: BugContext?,
                        adjust: (inout TweakRequest) -> Void = { _ in }) {
        let id = (requests.map(\.id).max() ?? 0) + 1
        var req = TweakRequest(id: id, kind: kind, lane: lane, laneReason: reason, items: [], projectId: store?.selectedProjectId ?? "", bug: bug)
        adjust(&req)
        // The pictures move from «pending» to the request's own folder.
        let folder = tweakStore.folder(for: id)
        req.items = items.map { item in
            var it = item
            if let img = item.beforeImage {
                let dest = folder.appendingPathComponent("before-\(it.id).png")
                try? FileManager.default.moveItem(at: URL(fileURLWithPath: img), to: dest)
                it.beforeImage = FileManager.default.fileExists(atPath: dest.path) ? dest.path : nil
            }
            return it
        }
        requests.append(req)
        save()
        selectedId = id
        showCenter = true
        note("Gửi yêu cầu sửa #\(id) (\(lane.label))")
        if lane == .full {
            makeTicket(id)
        } else {
            pump()
        }
    }

    // MARK: Queue

    private func index(_ id: Int) -> Int? { requests.firstIndex { $0.id == id } }

    func request(_ id: Int) -> TweakRequest? { requests.first { $0.id == id } }

    private func update(_ id: Int, _ change: (inout TweakRequest) -> Void) {
        guard let i = index(id) else { return }
        let was = requests[i].state
        change(&requests[i])
        save()
        // An apply ended (applied, refused, rolled back): the requests held behind it may start.
        if was == .applying, requests[i].state != .applying { pump() }
    }

    /// One writer, in order: two saves racing on a concurrent queue could leave the older state on disk.
    private static let saveQueue = DispatchQueue(label: "vn.soulcore.tweak.save", qos: .utility)

    private func save() {
        let copy = requests
        let ts = tweakStore
        let prune = !PreviewGuard.isPreview
        Self.saveQueue.async {
            ts.saveRequests(copy)
            // Applied, dropped or ticketed: its ~30 MB preview build is never opened again.
            if prune { DiskJanitor.prunePreviews(store: ts, requests: copy) }
        }
    }

    /// One request works at a time (they share the warm workspace); the next queued one starts when it ends.
    private func pump() {
        // Not while a change is being applied: its release build and a workspace build side by side ran the machine out of memory
        // and the apply build crawled for half an hour (#26 next to #28, 09/12/2026). The queue goes on when the apply ends.
        guard running == nil, !buildingAll, !requests.contains(where: { $0.state == .applying }),
              let next = requests.first(where: { $0.state == .queued }) else { return }
        running = next.id
        switch next.lane {
        case .config: runConfig(next.id)
        case .quick: runQuick(next.id)
        case .full: running = nil; makeTicket(next.id)
        }
    }

    private func finish(_ id: Int) {
        if running == id { running = nil }
        logPaths[id] = nil
        pump()
    }

    // MARK: Quick lane

    private func labProject() -> Project? {
        guard let store, let ws = workspace else { return nil }
        if let p = store.projects.first(where: { $0.id == Self.labProjectId }) { return p }
        // The lab becomes a project of its own: its full tickets and its jobs belong somewhere.
        // Like every project, the owner says once per model whether its code may be sent («Hỏi trước lần đầu»).
        let p = Project(id: Self.labProjectId, name: "My Lab", repoPath: ws.repo, rulesFiles: [],
                        verifyCommands: ["build": "swift build", "test": "swift test"], priority: 99, plugins: [], dataPolicy: .askFirst)
        try? store.db.upsertProject(p)
        store.projects = (try? store.db.listProjects()) ?? store.projects
        return p
    }

    private func runQuick(_ id: Int) {
        guard let store, let ws = workspace, let project = labProject(), let req = request(id) else {
            update(id) { $0.state = .failed; $0.error = "Không tìm thấy repo của My Lab trên máy." }
            finish(id)
            return
        }
        let chosen = modelFor(req)
        let provider = chosen.provider
        let model = chosen.model
        let effort = chosen.effort.rawValue
        let blocked = store.askApproval(project: project, models: [(provider, model)]) { [weak self] in
            self?.update(id) { $0.state = .queued; $0.error = "" }
            self?.pump()
        }
        if blocked {
            update(id) { $0.state = .failed; $0.error = "Đang chờ sếp cho phép gửi mã My Lab tới \(model) (hộp hỏi trên cửa sổ chính)." }
            finish(id)
            return
        }
        let inputs = TweakContext.Inputs(repoPath: ws.repo, rules: rules, history: requests)
        let paths = store.paths
        let db = store.db
        let folder = tweakStore.folder(for: id)
        let windowSize = windowSizeText
        // A checklist first when the owner asked for one, before the first round only (a rework goes on from the code), and never for
        // the mechanical flag cleanup.
        let needsPlan = (req.askChecklist ?? askChecklist) && req.plan == nil && req.feedback.isEmpty && req.cleanupTargets.isEmpty
            && req.carryBranch == nil
        update(id) {
            $0.state = .working
            $0.startedAt = Date()
            $0.error = ""
            $0.provider = provider.rawValue
            $0.model = model
            $0.effort = effort
            $0.steps = []
        }
        let report: @Sendable (String, String, StepStatus, String) -> Void = { [weak self] stepId, title, status, detail in
            Task { @MainActor in self?.update(id) { $0.setStep(stepId, title, status, detail) } }
        }
        let follow: @Sendable (String) -> Void = { [weak self] path in
            Task { @MainActor in self?.follow(id, path) }
        }
        let setState: @Sendable (TweakState) -> Void = { [weak self] s in Task { @MainActor in self?.update(id) { $0.state = s } } }
        let cleanupIds = Set(req.cleanupTargets.map { "t\($0)" })

        Task.detached {
            var r = req
            do {
                report("prepare", "Chuẩn bị bản tách của repo lab", .running, "")
                let (branch, base) = try TweakRunner.prepare(ws, request: r)
                r.branch = branch
                r.baseCommit = base
                await MainActor.run { [weak self] in self?.update(id) { $0.branch = branch; $0.baseCommit = base } }
                report("prepare", "Chuẩn bị bản tách của repo lab", .done, "\(branch) từ \(base.prefix(8))")

                // The model may only read inside its folder: the pictures go to the workspace's `.build` (ignored by git).
                var briefRequest = r
                let imageDir = URL(fileURLWithPath: ws.path).appendingPathComponent(".build/tweak-images", isDirectory: true)
                try? FileManager.default.createDirectory(at: imageDir, withIntermediateDirectories: true)
                for i in briefRequest.items.indices {
                    guard let img = briefRequest.items[i].beforeImage else { continue }
                    let dest = imageDir.appendingPathComponent("t\(id)-\(i + 1).png")
                    try? FileManager.default.removeItem(at: dest)
                    briefRequest.items[i].beforeImage = (try? FileManager.default.copyItem(atPath: img, toPath: dest.path)) != nil ? dest.path : nil
                }
                // «Làm lại trên mã mới»: the old code goes onto the new code first; the model only for what clashes.
                var carried = false
                if let old = r.carryBranch, let oldBase = r.carryBase {
                    report("carry", "Mang thay đổi cũ sang mã mới", .running, "")
                    switch TweakRunner.carry(ws, from: oldBase, branch: old) {
                    case .clean:
                        carried = TweakRunner.commitAll(ws, message: "Sửa My Lab #\(id): \(r.title) (mang sang mã mới)")
                        report("carry", "Mang thay đổi cũ sang mã mới", carried ? .done : .failed,
                               carried ? "tự khớp, không cần AI" : "không commit được: AI làm lại từ đầu")
                    case .conflicts(let files):
                        report("carry", "Mang thay đổi cũ sang mã mới", .running, "vướng ở \(files.count) file: AI gỡ chỗ vướng (\(model))")
                        let brief = TweakContext.carryBrief(r, files: files)
                        try? brief.write(to: folder.appendingPathComponent("brief-carry.md"), atomically: true, encoding: .utf8)
                        let fixed = try WorkerAdapter.run(paths: paths, db: db, project: project, itemId: 0, role: .implement, provider: provider,
                                                          model: model, effort: effort, brief: brief, cwd: ws.path, onLogPathReady: follow)
                        let left = TweakRunner.conflictMarkers(ws, files: files)
                        if fixed.ok, left.isEmpty, TweakRunner.commitAll(ws, message: "Sửa My Lab #\(id): \(r.title) (mang sang mã mới)") {
                            carried = true
                            report("carry", "Mang thay đổi cũ sang mã mới", .done, "AI gỡ vướng ở " + files.joined(separator: ", "))
                        } else {
                            TweakRunner.discard(ws)
                            report("carry", "Mang thay đổi cũ sang mã mới", .failed,
                                   (left.isEmpty ? "AI không gỡ xong" : "còn dấu vướng ở " + left.joined(separator: ", ")) + ": AI làm lại từ đầu")
                        }
                    case .failed(let why):
                        report("carry", "Mang thay đổi cũ sang mã mới", .failed, "không đặt được (\(why.prefix(120))): AI làm lại từ đầu")
                    }
                    TweakRunner.dropBranch(ws, branch: old)
                    r.carryBranch = nil
                    r.carryBase = nil
                    if !carried { r.freshStart = true }
                    let fresh = r.freshStart
                    await MainActor.run { [weak self] in self?.update(id) { $0.carryBranch = nil; $0.carryBase = nil; $0.freshStart = fresh } }
                    briefRequest.freshStart = r.freshStart
                }
                if needsPlan {
                    setState(.planning)
                    report("plan", "AI lập checklist (\(model))", .running, "")
                    let planBrief = TweakContext.quickBrief(briefRequest, inputs, mode: .plan)
                    try? planBrief.write(to: folder.appendingPathComponent("brief-plan.md"), atomically: true, encoding: .utf8)
                    let planned = try WorkerAdapter.run(paths: paths, db: db, project: project, itemId: 0, role: .diagnose, provider: provider,
                                                        model: model, effort: effort, brief: planBrief, cwd: ws.path, onLogPathReady: follow)
                    guard planned.ok, let plan = TweakPlan.parse(planned.text) else {
                        throw TweakRunner.Failure.step("AI không lập được checklist đọc được. Thử lại hoặc đổi model.\n\(String(planned.text.suffix(500)))")
                    }
                    report("plan", "AI lập checklist (\(model))", .done, "\(plan.items.count) việc, chờ sếp duyệt")
                    await MainActor.run { [weak self] in
                        self?.update(id) { $0.plan = plan; $0.state = .awaitingPlan }
                        self?.note("Checklist #\(id): \(plan.items.count) việc chờ duyệt")
                        self?.finish(id)
                    }
                    return
                }
                var summary = r.summary
                var committed = carried
                if !carried {
                    let brief = TweakContext.quickBrief(briefRequest, inputs)
                    try? brief.write(to: folder.appendingPathComponent("brief-\(r.feedback.count).md"), atomically: true, encoding: .utf8)
                    report("code", "AI sửa (\(model))", .running, "")
                    let result = try WorkerAdapter.run(paths: paths, db: db, project: project, itemId: 0, role: .implement, provider: provider,
                                                       model: model, effort: effort, brief: brief, cwd: ws.path, onLogPathReady: follow)
                    guard result.ok else { throw TweakRunner.Failure.step("AI không chạy xong: \(String(result.text.suffix(400)))") }
                    summary = result.text.trimmingCharacters(in: .whitespacesAndNewlines)
                    committed = TweakRunner.commitAll(ws, message: "Sửa My Lab #\(id): \(r.title)")
                    report("code", "AI sửa (\(model))", .done, "\(result.durationMs / 1000) giây")
                }
                let finalSummary = summary
                var changed = TweakRunner.changedFiles(ws, base: base)
                if !committed && changed.isEmpty {
                    // Nothing changed: for a bug that is an answer (not a lab bug); for a change it is a failure.
                    let kind = r.kind
                    await MainActor.run { [weak self] in
                        self?.update(id) {
                            $0.summary = finalSummary
                            $0.changedFiles = []
                            if kind == .bug {
                                $0.state = .ready
                                $0.finishedAt = Date()
                            } else {
                                $0.state = .failed
                                $0.error = "AI không sửa file nào." + (finalSummary.isEmpty ? "" : "\n" + String(finalSummary.prefix(800)))
                            }
                        }
                        self?.finish(id)
                    }
                    return
                }

                // Build, and let the model fix its own compile errors twice before giving up.
                setState(.checking)
                var attempt = 0
                func check() -> (ok: Bool, what: String, failure: String) {
                    report("build", "Build", .running, "")
                    let b = TweakRunner.build(ws, log: folder.appendingPathComponent("build.log"))
                    if b.exitCode != 0 {
                        report("build", "Build", .failed, "lỗi biên dịch")
                        return (false, "Build", TweakRunner.buildErrors(b))
                    }
                    report("build", "Build", .done, "\(b.durationMs / 1000) giây")
                    changed = TweakRunner.changedFiles(ws, base: base)
                    if TweakRunner.needsTests(changed) || r.kind == .bug {
                        report("test", "Chạy test lõi", .running, "")
                        let t = TweakRunner.test(ws, log: folder.appendingPathComponent("test.log"))
                        if t.exitCode != 0 {
                            report("test", "Chạy test lõi", .failed, "có test hỏng")
                            return (false, "Chạy test", TweakRunner.testFailures(t))
                        }
                        report("test", "Chạy test lõi", .done, "\(t.durationMs / 1000) giây")
                    } else {
                        report("test", "Chạy test lõi", .skipped, "chỉ đổi giao diện: lõi không đổi")
                    }
                    if !cleanupIds.isEmpty {
                        let left = TweakFlags.usages(inRepo: ws.path).filter { cleanupIds.contains($0.key) }
                        if !left.isEmpty {
                            let lines = left.keys.sorted().map { "\($0): " + left[$0]!.joined(separator: ", ") }
                            report("flags", "Tìm cờ còn sót", .failed, "còn \(left.values.map(\.count).reduce(0, +)) chỗ")
                            return (false, "Dọn cờ", "Còn lệnh gọi cờ phải dọn (giữ phần mới, xoá phần cũ):\n" + lines.joined(separator: "\n"))
                        }
                        report("flags", "Tìm cờ còn sót", .done, "không còn lệnh gọi " + cleanupIds.sorted().joined(separator: ", "))
                    }
                    return (true, "", "")
                }
                var outcome = check()
                while !outcome.ok && attempt < 2 {
                    attempt += 1
                    report("fix\(attempt)", "AI sửa lỗi \(outcome.what.lowercased()) (lần \(attempt))", .running, "")
                    let fix = try WorkerAdapter.run(paths: paths, db: db, project: project, itemId: 0, role: .implement, provider: provider,
                                                    model: model, effort: effort, brief: TweakContext.fixBrief(r, failure: outcome.failure, what: outcome.what),
                                                    cwd: ws.path, onLogPathReady: follow)
                    _ = TweakRunner.commitAll(ws, message: "Sửa My Lab #\(id): sửa \(outcome.what.lowercased())")
                    report("fix\(attempt)", "AI sửa lỗi \(outcome.what.lowercased()) (lần \(attempt))", fix.ok ? .done : .failed, "")
                    outcome = check()
                }
                if !outcome.ok { throw TweakRunner.Failure.step("\(outcome.what) vẫn hỏng sau 2 lần AI tự sửa:\n\(String(outcome.failure.suffix(1500)))") }
                let previewBinary = TweakRunner.keepPreviewBinary(ws, folder: folder) ?? ws.previewBinary

                // Scope, flag and the proof of a bug fix.
                changed = TweakRunner.changedFiles(ws, base: base)
                let scope = TweakContext.scope(changed: changed, request: r)
                let diff = TweakRunner.diff(ws, base: base)
                let flagged = diff.components(separatedBy: "\n").contains { $0.hasPrefix("+") && TweakFlags.ids(in: $0).contains(r.flagId) }
                var reproTests: [String] = []
                var proved = false
                if r.kind == .bug {
                    reproTests = TweakRunner.addedTests(diff: diff)
                    if !reproTests.isEmpty {
                        report("repro", "Chứng minh test bắt đúng lỗi", .running, reproTests.joined(separator: ", "))
                        let p = TweakRunner.proveRepro(ws, base: base, tests: reproTests, log: folder.appendingPathComponent("repro.log"))
                        proved = p.proved
                        report("repro", "Chứng minh test bắt đúng lỗi", p.proved ? .done : .failed, p.detail)
                    }
                }

                // After-pictures from the new build on a copy of the data, one launch per screen.
                var after: [String: String] = [:]
                let anchored = r.items.compactMap(\.anchor)
                if !anchored.isEmpty {
                    report("preview", "Chụp vùng trên bản mới", .running, "")
                    let sandbox = TweakRunner.makeSandbox(paths: paths, folder: folder)
                    let result = TweakRunner.captureAll(binary: previewBinary, sandbox: sandbox, projectId: r.projectId, anchors: anchored,
                                                        windowSize: windowSize, folder: folder)
                    after = result.shots
                    report("preview", "Chụp vùng trên bản mới", after.count == anchored.count ? .done : .failed, result.note)
                }
                var items = r.items
                for i in items.indices {
                    guard let a = items[i].anchor, let shot = after[a.captureKey] else { continue }
                    items[i].afterImage = shot
                    if let before = items[i].beforeImage {
                        let diffPath = folder.appendingPathComponent("diff-\(items[i].id).png").path
                        if let d = ImageDiff.compare(before: before, after: shot, output: diffPath) {
                            items[i].changedRatio = d.changedRatio
                            items[i].diffImage = diffPath
                        }
                    }
                }
                let finalItems = items
                let finalChanged = changed
                let finalTests = reproTests
                let finalProved = proved
                await MainActor.run { [weak self] in
                    self?.update(id) {
                        $0.items = finalItems
                        $0.changedFiles = finalChanged
                        $0.outOfScopeFiles = scope.outOfScope
                        $0.protectedFiles = scope.protected
                        $0.guardedFiles = scope.guarded.isEmpty ? nil : scope.guarded
                        $0.flagged = flagged
                        $0.reproTests = finalTests
                        $0.reproProved = finalProved
                        $0.summary = finalSummary
                        $0.freshStart = nil
                        $0.state = .ready
                        $0.finishedAt = Date()
                        if let s = $0.startedAt { $0.durationSeconds = Int(Date().timeIntervalSince(s)) }
                    }
                    self?.note("Yêu cầu sửa #\(id) xong, chờ duyệt")
                    self?.finish(id)
                }
            } catch {
                let message = error.localizedDescription
                await MainActor.run { [weak self] in
                    self?.update(id) {
                        $0.state = .failed
                        $0.error = message
                        if let i = $0.steps.lastIndex(where: { $0.status == .running }) { $0.steps[i].status = .failed }
                    }
                    self?.finish(id)
                }
            }
        }
    }

    // MARK: Config lane

    private func runConfig(_ id: Int) {
        guard let store, let req = request(id),
              let project = store.projects.first(where: { $0.id == req.projectId }) else {
            update(id) { $0.state = .failed; $0.error = "Chưa chọn project cho ô riêng." }
            finish(id)
            return
        }
        let chosen = modelFor(req)
        let provider = chosen.provider
        let model = chosen.model
        let blocked = store.askApproval(project: project, models: [(provider, model)]) { [weak self] in
            self?.update(id) { $0.state = .queued }
            self?.pump()
        }
        if blocked {
            update(id) { $0.state = .failed; $0.error = "Đang chờ sếp cho phép gửi mã \(project.name) tới \(model)." }
            finish(id)
            return
        }
        let current = ProjectSlots.load(db: store.db, projectId: project.id)
        let previous = ProjectSlots.rawJSON(db: store.db, projectId: project.id)
        let brief = TweakContext.configBrief(request: req, project: project, current: current, repoListing: ProjectSlots.repoListing(project.repoPath))
        let paths = store.paths, db = store.db
        let effort = chosen.effort.rawValue
        update(id) {
            $0.state = .working
            $0.startedAt = Date()
            $0.provider = provider.rawValue
            $0.model = model
            $0.effort = effort
            $0.steps = [TweakStep(id: "config", title: "AI viết cấu hình ô (\(model))", status: .running)]
        }
        let follow: @Sendable (String) -> Void = { [weak self] path in Task { @MainActor in self?.follow(id, path) } }
        Task.detached {
            do {
                let result = try WorkerAdapter.run(paths: paths, db: db, project: project, itemId: 0, role: .propose, provider: provider,
                                                   model: model, effort: effort, brief: brief, cwd: project.repoPath, onLogPathReady: follow)
                guard result.ok, let slots = ProjectSlots.parseAnswer(result.text) else {
                    throw TweakRunner.Failure.step("AI không trả về danh sách ô đọc được.\n\(String(result.text.suffix(600)))")
                }
                let problems = ProjectSlots.problems(slots)
                guard problems.isEmpty else { throw TweakRunner.Failure.step("Cấu hình AI viết chưa hợp lệ: " + problems.joined(separator: " ")) }
                let json = String(decoding: (try? JSONEncoder.lab.encode(slots)) ?? Data("[]".utf8), as: UTF8.self)
                let summary = result.text.components(separatedBy: "```").first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                await MainActor.run { [weak self] in
                    self?.update(id) {
                        $0.configPayload = json
                        $0.previousConfig = previous
                        $0.summary = summary
                        $0.setStep("config", "AI viết cấu hình ô (\(model))", .done, "\(slots.count) ô")
                        $0.state = .ready
                        $0.finishedAt = Date()
                        if let s = $0.startedAt { $0.durationSeconds = Int(Date().timeIntervalSince(s)) }
                    }
                    self?.finish(id)
                }
            } catch {
                let message = error.localizedDescription
                await MainActor.run { [weak self] in
                    self?.update(id) { $0.state = .failed; $0.error = message; $0.setStep("config", "AI viết cấu hình ô", .failed) }
                    self?.finish(id)
                }
            }
        }
    }

    // MARK: Full lane

    private func makeTicket(_ id: Int) {
        guard let store, let req = request(id), let project = labProject() else { return }
        var summary = "Từ “Sửa My Lab” #\(id).\n\n"
        for item in req.items {
            if let a = item.anchor { summary += "- Vùng “\(a.title)” (\(a.repoRelativePath):\(a.line)): \(item.text)\n" } else if !item.text.isEmpty { summary += "- \(item.text)\n" }
        }
        if let bug = req.bug {
            summary += "\nLỗi: \(bug.error)\n"
            if !bug.logTail.isEmpty { summary += "\nLog:\n\(String(bug.logTail.suffix(3000)))\n" }
            if !bug.crashReport.isEmpty { summary += "\nBáo cáo tự tắt:\n\(String(bug.crashReport.prefix(3000)))\n" }
        }
        if !req.changedFiles.isEmpty, !req.branch.isEmpty {
            summary += "\nLần sửa nhanh trước đã thử ở nhánh `\(req.branch)` (file: \(req.changedFiles.joined(separator: ", "))): đọc để tham khảo.\n"
        }
        do {
            let item = try store.db.createItem(projectId: project.id, title: String(req.title.prefix(120)), summary: summary,
                                               kind: req.kind == .bug ? .fix : .capability, baseCommit: workspace.map { TweakRunner.headCommit(repo: $0.repo) })
            update(id) { $0.state = .ticketed; $0.ticketId = item.id; $0.finishedAt = Date() }
            store.allItems = (try? store.db.listItems()) ?? store.allItems
            store.selectProject(project.id)
            store.destination = .improvement
            store.focusItemId = item.id
            store.bannerSuccess = "Đã tạo ticket #\(item.id) cho My Lab từ yêu cầu sửa #\(id)."
            showCenter = false
        } catch {
            update(id) { $0.state = .failed; $0.error = error.localizedDescription }
        }
    }

    func convertToTicket(_ id: Int) { makeTicket(id) }

    // MARK: Owner decisions

    /// «Thử lại» starts over from the repo's current commit (the old branch may predate a fix the owner just committed).
    /// `keepPlan`: the approved checklist still stands (the code under it moved, not the owner's mind): code it again directly.
    /// `carry`: «Làm lại trên mã mới»: the old code is kept aside and put onto the new code first; the model runs only for clashes.
    func retry(_ id: Int, keepPlan: Bool = false, carry: Bool = false) {
        guard let req = request(id) else { return }
        var kept: (branch: String, base: String)?
        if let ws = workspace, !req.branch.isEmpty {
            let old = req.branch + "-cu"
            if carry, !req.baseCommit.isEmpty, TweakRunner.hasCommits(ws, base: req.baseCommit, branch: req.branch),
               TweakRunner.keepBranch(ws, branch: req.branch, as: old) {
                kept = (old, req.baseCommit)
            }
            TweakRunner.dropBranch(ws, branch: req.branch)
        }
        let plan = keepPlan ? req.plan : nil
        update(id) {
            $0.carryBranch = kept?.branch
            $0.carryBase = kept?.base
            $0.freshStart = kept == nil && !req.branch.isEmpty ? true : nil
            $0.review = nil
            $0.state = .queued
            $0.error = ""
            $0.plan = plan
            $0.branch = ""
            $0.baseCommit = ""
            $0.changedFiles = []
            $0.outOfScopeFiles = []
            $0.protectedFiles = []
            $0.steps = []
            for i in $0.items.indices { $0.items[i].afterImage = nil; $0.items[i].diffImage = nil; $0.items[i].changedRatio = nil }
        }
        pump()
    }

    // MARK: Review (optional, when the owner asks)

    /// Requests whose review is running now.
    @Published var reviewing: Set<Int> = []

    /// «Review»: the model the owner picked reads the change of a request waiting for him. It reads a checkout of its own (the
    /// workspace goes on with the queue), never edits, and holds nothing back: the owner can apply or rework meanwhile.
    func review(_ id: Int, provider: WorkerProvider, model: String, effort: WorkerEffort) {
        guard let store, let ws = workspace, let project = labProject(), let req = request(id), req.state == .ready, req.lane == .quick,
              !req.branch.isEmpty, !req.baseCommit.isEmpty, !reviewing.contains(id) else { return }
        let blocked = store.askApproval(project: project, models: [(provider, model)]) { [weak self] in
            self?.review(id, provider: provider, model: model, effort: effort)
        }
        if blocked {
            store.bannerError = "Đang chờ sếp cho phép gửi mã My Lab tới \(model) (hộp hỏi trên cửa sổ chính)."
            return
        }
        reviewing.insert(id)
        let title = "AI review (\(model))"
        update(id) { $0.setStep("review", title, .running, "") }
        let paths = store.paths, db = store.db
        let folder = tweakStore.folder(for: id)
        let follow: @Sendable (String) -> Void = { [weak self] path in Task { @MainActor in self?.follow(id, path) } }
        Task.detached {
            var review = TweakReview(provider: provider.rawValue, model: model, round: req.feedback.count)
            var status = StepStatus.failed
            var detail = ""
            if let dir = TweakRunner.reviewCheckout(ws, branch: req.branch, id: id) {
                defer { TweakRunner.removeCheckout(ws, dir) }
                // Pictures inside the checkout: the model reads only its own folder (`.build` is ignored by git).
                let imageDir = URL(fileURLWithPath: dir).appendingPathComponent(".build/tweak-images", isDirectory: true)
                try? FileManager.default.createDirectory(at: imageDir, withIntermediateDirectories: true)
                let pictures = req.items.enumerated().map { n, item -> (before: String?, after: String?) in
                    func copy(_ path: String?, _ tag: String) -> String? {
                        guard let path else { return nil }
                        let dest = imageDir.appendingPathComponent("t\(id)-\(n + 1)-\(tag).png")
                        return (try? FileManager.default.copyItem(atPath: path, toPath: dest.path)) != nil ? dest.path : nil
                    }
                    return (copy(item.beforeImage, "truoc"), copy(item.afterImage, "sau"))
                }
                let brief = TweakContext.reviewBrief(req, diff: TweakRunner.diff(at: dir, base: req.baseCommit), summary: req.summary, pictures: pictures)
                try? brief.write(to: folder.appendingPathComponent("brief-review-\(req.feedback.count).md"), atomically: true, encoding: .utf8)
                do {
                    let res = try WorkerAdapter.run(paths: paths, db: db, project: project, itemId: 0, role: .review, provider: provider,
                                                    model: model, effort: effort.rawValue, brief: brief, cwd: dir, onLogPathReady: follow)
                    if res.ok {
                        review.text = res.text.trimmingCharacters(in: .whitespacesAndNewlines)
                        review.verdict = ReviewAdapter.verdict(review.text)
                        review.findings = ReviewAdapter.parseFindings(review.text, reviewId: 0)
                        let label = ["accept": "đạt", "revise": "nên chỉnh", "reject": "sai hướng"][review.verdict] ?? "chưa rõ phán quyết"
                        status = .done
                        detail = "\(label) · \(review.findings.count) ý"
                    } else {
                        review.note = res.limitSuspected ? "Model review chạm hạn mức: đổi model hoặc review lại sau."
                            : res.timedOut ? "Review chạy quá giờ nên lab dừng." : "Review không chạy xong: " + String(res.text.suffix(300))
                        detail = review.note
                    }
                } catch {
                    review.note = "Review không chạy được: \(error.localizedDescription)"
                    detail = review.note
                }
            } else {
                review.note = "Không tách được nhánh \(req.branch) để review."
                detail = review.note
            }
            let final = review, st = status, d = detail
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.reviewing.remove(id)
                self.update(id) {
                    $0.setStep("review", title, st, d)
                    // A failed run keeps the last good review (its note says why this one did not come).
                    if st == .done || $0.review == nil { $0.review = final } else { $0.review?.note = final.note }
                }
                self.note("Review #\(id): " + d)
            }
        }
    }

    /// «Chụp lại»: photograph the regions on the request's own build again (after a failed or wrong picture).
    func recapture(_ id: Int) {
        guard let store, let req = request(id), running == nil else { return }
        let folder = tweakStore.folder(for: id)
        let binary = folder.appendingPathComponent("SoulEvolutionLab-preview").path
        guard FileManager.default.fileExists(atPath: binary) else {
            store.bannerError = "Không còn bản build của yêu cầu #\(id): bấm “Thử lại”."
            return
        }
        let anchored = req.items.compactMap(\.anchor)
        guard !anchored.isEmpty else { return }
        running = id
        update(id) { $0.setStep("preview", "Chụp vùng trên bản mới", .running, "chụp lại") }
        let paths = store.paths
        let windowSize = windowSizeText
        Task.detached {
            let sandbox = TweakRunner.makeSandbox(paths: paths, folder: folder)
            let result = TweakRunner.captureAll(binary: binary, sandbox: sandbox, projectId: req.projectId, anchors: anchored,
                                                windowSize: windowSize, folder: folder)
            var items = req.items
            for i in items.indices {
                guard let a = items[i].anchor, let shot = result.shots[a.captureKey] else { continue }
                items[i].afterImage = shot
                if let before = items[i].beforeImage {
                    let diffPath = folder.appendingPathComponent("diff-\(items[i].id).png").path
                    if let d = ImageDiff.compare(before: before, after: shot, output: diffPath) {
                        items[i].changedRatio = d.changedRatio
                        items[i].diffImage = diffPath
                    }
                }
            }
            let final = items
            await MainActor.run { [weak self] in
                self?.update(id) {
                    $0.items = final
                    $0.setStep("preview", "Chụp vùng trên bản mới", result.shots.count == anchored.count ? .done : .failed, result.note)
                }
                self?.finish(id)
            }
        }
    }

    func rework(_ id: Int, feedback: String, asRule: Bool) {
        let text = feedback.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        if asRule { addRule(text, from: id) }
        update(id) {
            $0.feedback.append(text)
            $0.state = .queued
        }
        stopPreview(id)
        note("Chỉnh lại yêu cầu sửa #\(id)")
        pump()
    }

    func reject(_ id: Int, reason: String, asRule: Bool) {
        guard let req = request(id) else { return }
        let text = reason.trimmingCharacters(in: .whitespacesAndNewlines)
        if asRule, !text.isEmpty { addRule(text, from: id) }
        if let ws = workspace, !req.branch.isEmpty, req.lane == .quick { TweakRunner.dropBranch(ws, branch: req.branch) }
        stopPreview(id)
        update(id) { $0.state = .rejected; $0.rejectReason = text }
        note("Bỏ yêu cầu sửa #\(id)")
    }

    /// Apply: config is saved at once; code is merged, the app rebuilt and reopened on the screen the owner is on.
    /// `bump` / `mode`: the version the owner chose when he confirmed. On a merge it is written now (a tag on the merge commit, the merge
    /// message, or a version-file commit); on a patch (uncommitted code) there is no commit yet, so the choice waits for «Chốt».
    /// `build`: false = «Chỉ gộp, build sau»: merged (or patched) into the repo, no build, no reopen; «Build và mở lại app» does that
    /// for all of them at once.
    func apply(_ id: Int, bump: ProjectVersion.Bump = .none, mode: ProjectVersion.WriteMode = .tag, build buildNow: Bool = true) {
        guard let store, let req = request(id), req.state == .ready else { return }
        if req.lane == .config {
            guard let slots = try? JSONDecoder().decode([ProjectSlot].self, from: Data(req.configPayload.utf8)) else { return }
            do {
                try ProjectSlots.save(slots, db: store.db, projectId: req.projectId)
                update(id) { $0.state = .applied }
                SlotsModel.shared.reload(projectId: req.projectId)
                store.bannerSuccess = "Đã áp dụng \(slots.count) ô riêng cho project."
            } catch {
                store.bannerError = error.localizedDescription
            }
            return
        }
        guard !req.blockedByProtected else { return }
        guard !req.needsScopeConfirmation || scopeConfirmed.contains(id) else { return }
        if let why = applyBlocker(id) { store.bannerError = why; return }
        guard let ws = workspace else { return }
        stopPreview(id)
        update(id) { $0.state = .applying; $0.setStep("apply", "Gộp vào repo lab và build app", .running) }
        let folder = tweakStore.folder(for: id)
        note("Áp dụng yêu cầu sửa #\(id)")
        Task.detached { [weak self] in
            // One row per phase, each with its own clock: «Áp dụng» used to be a single line that stayed «đang chạy» for minutes.
            func mark(_ sid: String, _ title: String, _ st: StepStatus, _ detail: String = "") async {
                await self?.update(id) { $0.setStep(sid, title, st, detail) }
            }
            await mark("apply.version", "Đọc phiên bản", .running)
            // Built on committed code: a merge commit. Built on uncommitted code: a patch on the files (no commit).
            let inHistory = TweakRunner.isInHistory(repo: ws.repo, base: req.baseCommit)
            let baseSubject = "Sửa My Lab #\(id): \(req.title)"
            var version: ProjectVersion?
            if inHistory, bump != .none, let v = ProjectVersion.detect(repo: ws.repo) { version = v.writing(as: mode) }
            let next = version?.next(bump)
            await mark("apply.version", "Đọc phiên bản", .done,
                       next.map { "sẽ ghi \($0.text)" } ?? (bump == .none ? "giữ nguyên" : "không đọc được phiên bản, bỏ qua"))
            let mergeTitle = inHistory ? "Gộp nhánh vào repo lab" : "Áp bản vá vào file của repo lab"
            await mark("apply.merge", mergeTitle, .running)
            var message = baseSubject
            if let v = version, let next, case .commitSubject = v.source { message = ProjectVersion.subject(baseSubject, with: next.text) }
            let merged = inHistory
                ? TweakRunner.apply(repo: ws.repo, branch: req.branch, changed: req.changedFiles, message: message)
                : TweakRunner.applyPatch(repo: ws.repo, base: req.baseCommit, branch: req.branch, patchFile: folder.appendingPathComponent("applied.patch"))
            guard merged.ok else {
                await MainActor.run { [weak self] in
                    self?.update(id) {
                        $0.state = .ready
                        $0.setStep("apply.merge", mergeTitle, .failed, merged.error)
                        $0.setStep("apply", "Gộp vào repo lab và build app", .failed, merged.error)
                    }
                    // The same error again must show again (a banner with an unchanged text does not).
                    self?.store?.bannerError = nil
                    self?.store?.bannerError = merged.error
                }
                return
            }
            TweakRunner.dropBranch(ws, branch: req.branch)
            await mark("apply.merge", mergeTitle, .done)
            // The version of a merge goes in right after it; a patch keeps the owner's choice for «Chốt».
            var tag: String?
            var versionNote = ""
            if version != nil, let next { await mark("apply.tag", "Ghi phiên bản \(next.text)", .running) }
            if let v = version, let next {
                switch v.source {
                case .tag:
                    let t = CommitGit.createTag(repo: ws.repo, name: next.text, message: baseSubject)
                    if t.ok { tag = next.text } else { versionNote = "không gắn được tag \(next.text): \(t.message)" }
                case .file(let name):
                    let r = GitCommitOps.commitApplying(repo: ws.repo, subject: "Nâng phiên bản lên \(next.text)", body: "", pathspec: [name], version: v, bump: bump)
                    if r.hash == nil { versionNote = r.error ?? "không sửa được \(name)" }
                case .commitSubject:
                    break
                }
            }
            if version != nil, let next { await mark("apply.tag", "Ghi phiên bản \(next.text)", versionNote.isEmpty ? .done : .failed, versionNote) }
            let tagged = tag, note = versionNote
            // Kept even when the owner chose «Giữ nguyên»: that is a choice, and «Chốt» must not ask the AI's advice over it.
            let chosenBump: String? = bump.rawValue
            let chosenMode: String? = mode.rawValue
            let versionText = next?.text
            if !buildNow {
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    self.settleFlags(after: req, applied: true)
                    if !note.isEmpty { self.store?.bannerError = "Phiên bản #\(id): \(note)" }
                    self.update(id) {
                        $0.state = .applied
                        $0.mergeCommit = merged.mergeCommit
                        $0.versionTag = tagged
                        $0.versionBump = chosenBump
                        $0.versionMode = chosenMode
                        $0.awaitingBuild = true
                        $0.setStep("apply.build", "Build app (swift build, ký, đóng gói)", .skipped, "chờ build chung: «Build và mở lại app» ở đầu danh sách")
                        $0.setStep("apply", "Gộp vào repo lab", .done, "đã gộp, chưa build" + (versionText.map { inHistory ? " · phiên bản \($0)" : "" } ?? ""))
                    }
                    self.store?.bannerSuccess = "Đã gộp #\(id) vào repo lab, chưa build. Gộp thêm rồi bấm «Build và mở lại app» một lần."
                }
                return
            }
            let buildLog = folder.appendingPathComponent("app-build.log")
            // A request building in the workspace now: wait for it, two Swift builds at once ran the machine out of memory (#26).
            while let busy = await self?.running, busy != id {
                await mark("apply.build", "Build app (swift build, ký, đóng gói)", .running, "chờ yêu cầu #\(busy) build xong để không tranh RAM")
                try? await Task.sleep(nanoseconds: 3_000_000_000)
            }
            await mark("apply.build", "Build app (swift build, ký, đóng gói)", .running,
                       "thường khoảng 2 phút; log chạy ở khung bên dưới" + (TweakRunner.memoryNote().map { ". ⚠️ " + $0 } ?? ""))
            await self?.follow(id, buildLog.path)
            let build = TweakRunner.buildApp(repo: ws.repo, log: buildLog)
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.settleFlags(after: req, applied: true)
                if !note.isEmpty { self.store?.bannerError = "Phiên bản #\(id): \(note)" }
                if build.exitCode != 0 {
                    self.update(id) {
                        $0.state = .applied
                        $0.mergeCommit = merged.mergeCommit
                        $0.versionTag = tagged
                        $0.versionBump = chosenBump
                        $0.versionMode = chosenMode
                        $0.setStep("apply.build", "Build app (swift build, ký, đóng gói)", .failed,
                                   String(TweakRunner.buildErrors(build).suffix(300)) + (TweakRunner.memoryNote().map { "\n⚠️ " + $0 } ?? ""))
                        $0.setStep("apply", "Gộp vào repo lab và build app", .failed, "đã gộp, build app hỏng: " + String(TweakRunner.buildErrors(build).suffix(300)))
                    }
                    self.store?.bannerError = "Đã gộp #\(id) nhưng build app hỏng. Xem log trong yêu cầu sửa."
                    return
                }
                self.update(id) {
                    $0.state = .applied
                    $0.mergeCommit = merged.mergeCommit
                    $0.versionTag = tagged
                    $0.versionBump = chosenBump
                    $0.versionMode = chosenMode
                    var detail = "\(build.durationMs / 1000) giây"
                    if let versionText, inHistory { detail += " · phiên bản \(versionText)" } else if bump != .none, !inHistory { detail += " · phiên bản \(bump.label.lowercased()) ghi khi Chốt" }
                    $0.setStep("apply.build", "Build app (swift build, ký, đóng gói)", .done)
                    $0.setStep("apply.open", "Mở lại My Lab", .running, "")
                    $0.setStep("apply", "Gộp vào repo lab và build app", .done, detail)
                }
                // The build took every change already merged and waiting for one.
                self.builtTogether(self.awaitingBuild.map(\.id), with: "#\(id)")
                self.restartWhenQuiet(self.request(id))
            }
        }
    }

    /// One apply at a time: a second one writes the lab's files while the first builds them («input file … was modified during
    /// the build»: #25 applied during #26's build, 09/12/2026, and #26's build broke on #25's files).
    func applyBlocker(_ id: Int) -> String? {
        if buildingAll { return "Đang build app chung: đợi xong rồi áp dụng #\(id)." }
        guard let other = requests.first(where: { $0.state == .applying && $0.id != id }) else { return nil }
        return "Đang áp dụng #\(other.id) (gộp và build app): đợi xong rồi áp dụng #\(id)."
    }

    // MARK: Build once for many

    /// «Build và mở lại app» is running (one build for every change merged without one).
    @Published private(set) var buildingAll = false

    /// Changes merged into the repo with «Chỉ gộp, build sau», oldest first.
    var awaitingBuild: [TweakRequest] { requests.filter { $0.state == .applied && $0.awaitingBuild == true } }

    /// One build of the lab's repo as it is now: the changes merged without a build, and code written outside (another session,
    /// the editor). Built, the app reopens on the screen the owner is on; broken, the changes stay waiting with the errors.
    func buildAndRestart() {
        guard let store, let ws = workspace, !buildingAll else { return }
        if let other = requests.first(where: { $0.state == .applying }) {
            store.bannerError = "Đang áp dụng #\(other.id): đợi xong rồi build."
            return
        }
        let ids = awaitingBuild.map(\.id)
        let who = ids.isEmpty ? "mã hiện có trong repo" : ids.map { "#\($0)" }.joined(separator: ", ")
        buildingAll = true
        let log = tweakStore.dir.appendingPathComponent("build-all.log")
        for id in ids {
            update(id) { $0.setStep("apply.build", "Build app (swift build, ký, đóng gói)", .running,
                                    "build chung: \(who)" + (TweakRunner.memoryNote().map { ". ⚠️ " + $0 } ?? "")) }
        }
        if let last = ids.last { follow(last, log.path) }
        note("Build chung và mở lại app: \(who)")
        Task.detached { [weak self] in
            // A request building in the workspace: after it (two Swift builds at once ran the machine out of memory).
            while await self?.running != nil { try? await Task.sleep(nanoseconds: 3_000_000_000) }
            let build = TweakRunner.buildApp(repo: ws.repo, log: log)
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.buildingAll = false
                if build.exitCode != 0 {
                    let errors = String(TweakRunner.buildErrors(build).suffix(300)) + (TweakRunner.memoryNote().map { "\n⚠️ " + $0 } ?? "")
                    for id in ids { self.update(id) { $0.setStep("apply.build", "Build app (swift build, ký, đóng gói)", .failed, errors) } }
                    self.store?.bannerError = "Build chung hỏng (\(who)). Lỗi ở bước build của từng yêu cầu; log: \(log.path)"
                    self.pump()
                    return
                }
                self.builtTogether(ids, with: nil)
                let last = ids.last.flatMap { self.request($0) }
                if let id = last?.id { self.update(id) { $0.setStep("apply.open", "Mở lại My Lab", .running, "") } }
                self.restartWhenQuiet(last)
                self.pump()
            }
        }
    }

    /// The app was built with these changes in it: none waits for a build any more.
    private func builtTogether(_ ids: [Int], with other: String?) {
        let all = ids.map { "#\($0)" }.joined(separator: ", ")
        for id in ids {
            update(id) {
                $0.awaitingBuild = nil
                $0.setStep("apply.build", "Build app (swift build, ký, đóng gói)", .done, other.map { "build cùng \($0)" } ?? "build chung: \(all)")
                $0.setStep("apply", "Gộp vào repo lab và build app", .done, "đã build")
            }
        }
    }

    /// Go back: config returns to what it was; code is reverted, rebuilt and reopened.
    func rollback(_ id: Int) {
        guard let store, let req = request(id), req.state == .applied else { return }
        if req.lane == .config {
            try? store.db.setSetting(projectId: req.projectId, key: "slots", value: req.previousConfig.isEmpty ? "[]" : req.previousConfig)
            update(id) { $0.state = .rolledBack }
            SlotsModel.shared.reload(projectId: req.projectId)
            return
        }
        guard let ws = workspace, !req.mergeCommit.isEmpty else { return }
        if let why = applyBlocker(id) { store.bannerError = why; return }
        // Its refinements sit on its code: they go back first, newest first, or the revert would fight them.
        if let later = TweakRefine.refinements(of: id, in: requests).last(where: { $0.state == .applied }) {
            store.bannerError = "Quay lại tinh chỉnh #\(later.id) trước, rồi mới quay lại #\(id)."
            return
        }
        update(id) { $0.state = .applying; $0.setStep("rollback", "Hoàn tác và build lại app", .running) }
        let folder = tweakStore.folder(for: id)
        Task.detached {
            let r = TweakRunner.revert(repo: ws.repo, mergeCommit: req.mergeCommit, message: "Quay lại #\(id)")
            if r.ok, let tag = req.versionTag { CommitGit.deleteTag(repo: ws.repo, name: tag) }
            let build = r.ok ? TweakRunner.buildApp(repo: ws.repo, log: folder.appendingPathComponent("rollback-build.log")) : nil
            await MainActor.run { [weak self] in
                guard let self else { return }
                if !r.ok {
                    self.update(id) { $0.state = .applied; $0.setStep("rollback", "Hoàn tác và build lại app", .failed, r.error) }
                    return
                }
                let ok = build?.exitCode == 0
                self.update(id) {
                    $0.state = .rolledBack
                    $0.setStep("rollback", "Hoàn tác và build lại app", ok ? .done : .failed, ok ? "" : "đã hoàn tác, build app hỏng")
                }
                self.settleFlags(after: req, applied: false)
                if ok {
                    // That build took the changes merged without one too.
                    self.builtTogether(self.awaitingBuild.map(\.id), with: "quay lại #\(id)")
                    self.restartWhenQuiet(self.request(id))
                }
            }
        }
    }

    func toggleFlag(_ id: Int) {
        guard let req = request(id) else { return }
        TweakFlags.set(req.flagId, !TweakFlags.on(req.flagId))
        objectWillChange.send()
        store?.objectWillChange.send()
        note("\(TweakFlags.on(req.flagId) ? "Bật" : "Tắt") cờ \(req.flagId)")
    }

    /// «Giữ hẳn»: a new quick request that removes the flag and the old branch of the code.
    func cleanupFlag(_ id: Int) {
        // A refinement has no flag of its own: keeping it keeps the change it refines.
        guard let start = request(id), let req = TweakRefine.root(of: start, in: requests) else { return }
        let id = req.id
        let items = req.items.map { TweakItem(anchor: $0.anchor, text: "Giữ hẳn thay đổi #\(id): bỏ cờ \(req.flagId), xoá nhánh mã cũ và mọi lệnh gọi TweakFlags của \(req.flagId).") }
        create(kind: .change, lane: .quick, reason: "Dọn cờ \(req.flagId) sau khi sếp giữ hẳn thay đổi.", items: items, bug: nil) {
            $0.cleanupOf = id
            $0.extraAllowed = self.cleanupFiles([req])
        }
    }

    /// Applied changes whose flag the code still reads and that no cleanup or refinement is already working on. A refinement is not
    /// one of them: its flag is the one of the change it refines.
    var flagCleanupCandidates: [TweakRequest] {
        let settled: Set<TweakState> = [.applied, .rejected, .rolledBack, .ticketed, .failed]
        let moving = requests.filter { !settled.contains($0.state) }
        let busy = Set(moving.flatMap(\.cleanupTargets) + moving.compactMap(\.refines))
        return requests.filter { $0.state == .applied && $0.refines == nil && $0.cleanupTargets.isEmpty && flagsInCode[$0.flagId] != nil && !busy.contains($0.id) }
    }

    /// «Dọn hết cờ»: one quick request keeps every change whose flag is on. The AI removes the flags and the old code, the lab builds,
    /// tests and looks for a flag left behind, then it waits for the owner's «Áp dụng» like any request. A flag the owner turned off is
    /// left alone: keeping its new code would undo his choice.
    func cleanupAllFlags() {
        let targets = flagCleanupCandidates.filter { TweakFlags.on($0.flagId) }
        guard !targets.isEmpty else { return }
        let items = targets.map { TweakItem(anchor: nil, text: "Giữ hẳn #\($0.id) «\($0.title)»: bỏ cờ \($0.flagId), xoá nhánh mã cũ.") }
        create(kind: .change, lane: .quick, reason: "Dọn \(targets.count) cờ sau khi sếp giữ hẳn các thay đổi.", items: items, bug: nil) {
            $0.cleanupOfMany = targets.map(\.id)
            $0.extraAllowed = self.cleanupFiles(targets)
        }
    }

    /// The files a cleanup may touch: what the changes edited, and where their flags are read today.
    private func cleanupFiles(_ targets: [TweakRequest]) -> [String] {
        let reads = targets.flatMap { flagsInCode[$0.flagId] ?? [] }.compactMap { $0.split(separator: ":").first.map(String.init) }
        let edited = targets.flatMap { family($0.id).filter { $0.state == .applied }.flatMap(\.changedFiles) }
        return Array(Set(edited + reads)).sorted()
    }

    /// Scan the lab's code for the flags it still reads; an applied change whose flag is gone is no longer «flagged».
    func refreshFlagsInCode() {
        guard let repo = workspace?.repo ?? TweakContext.labRepoPath() else { return }
        Task.detached { [weak self] in
            let found = TweakFlags.usages(inRepo: repo)
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.flagsInCode = found
                var stale = false
                for i in self.requests.indices where self.requests[i].flagged && self.requests[i].state == .applied && found[self.requests[i].flagId] == nil {
                    self.requests[i].flagged = false
                    stale = true
                }
                if stale { self.save() }
            }
        }
    }

    /// A cleanup was applied (its targets lose their flag) or rolled back (they get it back).
    private func settleFlags(after req: TweakRequest, applied: Bool) {
        guard !req.cleanupTargets.isEmpty else { return }
        for t in req.cleanupTargets {
            // Kept: none of them is behind a flag any more. Back: the flag is the change's (its refinements stay as they were).
            for r in family(t) where r.state == .applied && (applied || r.id == t) { update(r.id) { $0.flagged = !applied } }
        }
        refreshFlagsInCode()
    }

    // MARK: The checklist before coding

    /// The owner edits the checklist (tick, text, add, remove).
    func updatePlan(_ id: Int, _ plan: TweakPlan) {
        guard request(id)?.state == .awaitingPlan else { return }
        update(id) { $0.plan = plan }
    }

    /// The owner approved the ticked jobs: the AI codes exactly those.
    func approvePlan(_ id: Int) {
        guard var plan = request(id)?.plan, request(id)?.state == .awaitingPlan, !plan.enabledItems.isEmpty else { return }
        plan.approved = true
        update(id) {
            $0.plan = plan
            $0.state = .queued
            $0.error = ""
            $0.steps.removeAll { $0.id == "plan" }
        }
        note("Duyệt checklist #\(id): \(plan.enabledItems.count) việc")
        pump()
    }

    /// The owner is not happy with the checklist: the AI writes another with his note.
    func replanChecklist(_ id: Int, note text: String) {
        guard request(id)?.state == .awaitingPlan else { return }
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        update(id) {
            if !t.isEmpty { $0.planNotes = ($0.planNotes ?? []) + [t] }
            $0.plan = nil
            $0.state = .queued
            $0.steps.removeAll { $0.id == "plan" }
        }
        note("Viết lại checklist #\(id)")
        pump()
    }

    // MARK: Settling an applied request: the commit

    /// «Áp dụng» on code that was not committed put the change on the files only. «Chốt» turns it into a commit.
    func canCommit(_ req: TweakRequest) -> Bool {
        req.state == .applied && req.lane == .quick && req.mergeCommit.hasPrefix(TweakRunner.patchPrefix)
    }

    /// Files of the request that also carry other uncommitted changes (compared by lines added / removed).
    nonisolated static func overlap(repo: String, patchPath: String, files: [String]) -> [String] {
        let wanted = CommitPlanning.parseNumstat(GitCommitOps.git(["apply", "--numstat", patchPath], repo: repo)?.stdout ?? "")
        let changes = (GitCommitOps.changes(repo: repo) ?? []).filter { files.contains($0.path) }
        let current = GitCommitOps.stats(repo: repo, changes: changes)
        return files.filter { f in
            guard let want = wanted[f], let have = current[f] else { return false }
            return want != have
        }
    }

    /// True when «Áp dụng» will merge (the change was built on committed code); false when it will patch the files.
    func appliesAsMerge(_ req: TweakRequest) -> Bool {
        guard let repo = workspace?.repo, !req.baseCommit.isEmpty else { return true }
        return TweakRunner.isInHistory(repo: repo, base: req.baseCommit)
    }

    /// The repo of the lab, for the version the owner picks before applying.
    func detectVersion() async -> ProjectVersion? {
        guard let repo = workspace?.repo else { return nil }
        return await Task.detached { ProjectVersion.detect(repo: repo) }.value
    }

    /// The AI reads the change and proposes the commit text and whether to raise the version. Nothing is committed here.
    func proposeCommit(_ id: Int) {
        guard let store, let ws = workspace, let project = labProject(), let req = request(id), canCommit(req), !commitBusy.contains(id) else { return }
        let provider = store.defaultAIProvider, model = store.defaultAIModel, effort = store.defaultAIEffort
        if store.askApproval(project: project, models: [(provider, model)], retry: { [weak self] in self?.proposeCommit(id) }) { return }
        commitBusy.insert(id)
        commitNotes[id] = nil
        let repo = ws.repo, files = req.changedFiles
        let patchPath = String(req.mergeCommit.dropFirst(TweakRunner.patchPrefix.count))
        let what = req.title + (req.summary.isEmpty ? "" : "\n" + String(req.summary.prefix(1500)))
        let paths = store.paths, db = store.db
        Task.detached {
            let diff = (try? String(contentsOfFile: patchPath, encoding: .utf8)) ?? ""
            let version = ProjectVersion.detect(repo: repo)
            let recent = (GitCommitOps.git(["log", "-n", "8", "--format=%s"], repo: repo)?.stdout ?? "")
                .components(separatedBy: .newlines).filter { !$0.isEmpty }
            let overlap = Self.overlap(repo: repo, patchPath: patchPath, files: files)
            let brief = CommitProposal.prompt(projectName: project.name, what: what, files: files, diff: diff, recentSubjects: recent, version: version)
            do {
                let res = try WorkerAdapter.run(paths: paths, db: db, project: project, itemId: 0, role: .diagnose, provider: provider, model: model,
                                                effort: effort.rawValue, brief: brief, cwd: repo)
                guard res.ok, let p = CommitProposal.parse(res.text) else {
                    throw TweakRunner.Failure.step("AI không trả về nội dung commit đọc được. Thử lại hoặc đổi model mặc định.")
                }
                // The owner already chose a version when he confirmed «Áp dụng»: that is the starting point, the AI's advice stays visible.
                let chosen = req.versionBump.flatMap { ProjectVersion.Bump(rawValue: $0) }
                let bump = version == nil ? ProjectVersion.Bump.none : (chosen ?? p.bump)
                let mode = req.versionMode.flatMap { ProjectVersion.WriteMode(rawValue: $0) } ?? .tag
                await MainActor.run { [weak self] in
                    self?.commitDrafts[id] = CommitDraft(subject: p.subject, body: p.body, files: files, overlap: overlap, version: version, bump: bump, mode: mode,
                                                         aiBump: version == nil ? .none : p.bump, reason: p.reason, model: model, cost: res.costUSD)
                    self?.commitBusy.remove(id)
                }
            } catch {
                let message = error.localizedDescription
                await MainActor.run { [weak self] in
                    self?.commitNotes[id] = message
                    self?.commitBusy.remove(id)
                }
            }
        }
    }

    func discardCommitDraft(_ id: Int) {
        commitDrafts[id] = nil
        commitNotes[id] = nil
    }

    /// The owner confirmed the draft: commit the request's files, with the new version when chosen.
    func confirmCommit(_ id: Int) {
        guard let ws = workspace, let draft = commitDrafts[id], let req = request(id), canCommit(req), !commitBusy.contains(id),
              !draft.subject.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        commitBusy.insert(id)
        commitNotes[id] = nil
        let repo = ws.repo, files = req.changedFiles
        let bump = draft.version == nil ? ProjectVersion.Bump.none : draft.bump
        Task.detached {
            let r = GitCommitOps.commitApplying(repo: repo, subject: draft.subject, body: draft.body, pathspec: files,
                                                version: draft.version?.writing(as: draft.mode), bump: bump)
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.commitBusy.remove(id)
                guard let hash = r.hash else {
                    self.commitNotes[id] = "Commit lỗi: " + (r.error ?? "không rõ")
                    return
                }
                // From now on «Quay lại» reverts this commit instead of taking the patch off.
                self.update(id) { $0.mergeCommit = hash; $0.versionTag = r.tag }
                self.commitDrafts[id] = nil
                var done = "Đã commit \(hash)"
                if let v = r.versionText { done += ", phiên bản \(v)" }
                if r.tag != nil { done += " (tag chỉ nằm trên máy: vào “Git của project” bấm Push để đẩy kèm)" }
                if let e = r.error { done += ". " + e }
                self.commitNotes[id] = done
                self.note("Chốt yêu cầu #\(id): commit \(hash)")
                self.store?.refreshAll()
            }
        }
    }

    // MARK: Rules

    func addRule(_ text: String, from id: Int? = nil) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, !rules.contains(where: { $0.text == t }) else { return }
        rules.append(OwnerRule(text: t, fromTweak: id))
        tweakStore.saveRules(rules)
    }

    func setRule(_ rule: OwnerRule, enabled: Bool) {
        guard let i = rules.firstIndex(where: { $0.id == rule.id }) else { return }
        rules[i].enabled = enabled
        tweakStore.saveRules(rules)
    }

    func deleteRule(_ rule: OwnerRule) {
        rules.removeAll { $0.id == rule.id }
        tweakStore.saveRules(rules)
    }

    // MARK: Environment rules (AI-written)

    private var envStore: EnvRuleStore { EnvRuleStore(paths: store?.paths ?? LabPaths()) }

    /// Reads the file again (coders and reviewers add proposals to it). A lab without the file keeps the seed on disk.
    func reloadEnvRules() {
        let s = envStore
        envRules = s.load()
        if !FileManager.default.fileExists(atPath: s.url.path) { s.save(envRules) }
    }

    private func changeEnvRules(_ change: (inout [EnvRule]) -> Void) {
        var all = envStore.load()
        change(&all)
        envStore.save(all)
        envRules = all
    }

    func approveEnvRule(_ rule: EnvRule) {
        changeEnvRules { all in
            if let i = all.firstIndex(where: { $0.id == rule.id }) { all[i].status = .active; all[i].enabled = true }
        }
    }

    func setEnvRule(_ rule: EnvRule, enabled: Bool) {
        changeEnvRules { all in
            if let i = all.firstIndex(where: { $0.id == rule.id }) { all[i].enabled = enabled }
        }
    }

    func deleteEnvRule(_ rule: EnvRule) {
        changeEnvRules { $0.removeAll { $0.id == rule.id } }
    }

    /// «Nhờ AI thêm luật»: the reviewer model checks the owner's idea against the real files (read-only) and writes the rule;
    /// it waits for the owner like any proposal. Only repos whose data policy lets this model read them are listed.
    func writeEnvRules(_ idea: String) {
        let idea = idea.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let store, let project = labProject(), !idea.isEmpty, !envWriting else { return }
        let chosen = store.ticketReviewer
        let provider = chosen.provider, model = chosen.model, effort = chosen.effort.rawValue
        if store.askApproval(project: project, models: [(provider, model)], retry: { [weak self] in self?.writeEnvRules(idea) }) { return }
        let paths = store.paths, db = store.db
        let readable = store.projects.filter { p in (try? WorkerAdapter.checkDataPolicy(project: p, provider: provider, model: model, db: db)) != nil }
        let workspace = (TweakContext.labRepoPath().map { ($0 as NSString).deletingLastPathComponent }) ?? NSHomeDirectory()
        let brief = EnvRules.writerPrompt(idea: idea, existing: envStore.load(), projects: readable, workspace: workspace)
        envWriting = true
        envMessage = "\(model) đang đối chiếu với tệp thật…"
        Task.detached { [weak self] in
            let outcome: Result<[EnvRules.Draft], Error> = Result {
                let res = try WorkerAdapter.run(paths: paths, db: db, project: project, itemId: 0, role: .diagnose, provider: provider,
                                                model: model, effort: effort, brief: brief, cwd: workspace)
                guard res.ok, let drafts = EnvRules.parseDrafts(res.text) else {
                    throw TweakRunner.Failure.step("AI không trả về danh sách luật đọc được.\n\(String(res.text.suffix(400)))")
                }
                return drafts
            }
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.envWriting = false
                switch outcome {
                case .success(let drafts) where drafts.isEmpty:
                    self.envMessage = "AI không đối chiếu được luật nào từ ý này."
                case .success(let drafts):
                    self.changeEnvRules { $0 = EnvRules.merge(drafts, into: $0, author: model) }
                    self.envMessage = "AI viết \(drafts.count) luật, đang chờ sếp duyệt."
                case .failure(let error):
                    self.envMessage = error.localizedDescription
                }
            }
        }
    }

    // MARK: Preview

    func openPreview(_ id: Int) {
        guard let store, let ws = workspace, let req = request(id) else { return }
        stopPreview(id)
        let folder = tweakStore.folder(for: id)
        let sandbox = TweakRunner.makeSandbox(paths: store.paths, folder: folder)
        let screen = req.items.compactMap { $0.anchor?.screen }.first ?? Self.screenName(store.destination)
        let target = TweakRunner.PreviewTarget(screen: screen, projectId: req.projectId, anchors: [])
        let kept = folder.appendingPathComponent("SoulEvolutionLab-preview").path
        let binary = FileManager.default.fileExists(atPath: kept) ? kept : ws.previewBinary
        if let p = TweakRunner.openPreview(binary: binary, sandbox: sandbox, target: target, windowSize: windowSizeText) {
            previews[id] = p
        } else {
            store.bannerError = "Không mở được bản xem thử (chưa build?)."
        }
    }

    func stopPreview(_ id: Int) {
        if let p = previews[id], p.isRunning { p.terminate() }
        previews[id] = nil
    }

    func diffText(_ id: Int) -> String {
        guard let ws = workspace, let req = request(id) else { return "" }
        if req.mergeCommit.hasPrefix(TweakRunner.patchPrefix) {
            return (try? String(contentsOfFile: String(req.mergeCommit.dropFirst(TweakRunner.patchPrefix.count)), encoding: .utf8)) ?? ""
        }
        if !req.mergeCommit.isEmpty {
            return TweakRunner.git(["show", "--stat", "-p", "-m", "--first-parent", req.mergeCommit], cwd: ws.repo).stdout
        }
        guard !req.branch.isEmpty, !req.baseCommit.isEmpty else { return "" }
        return TweakRunner.git(["diff", "--stat", "-p", req.baseCommit, req.branch], cwd: ws.repo).stdout
    }

    // MARK: Restart on the new build

    private func restartWhenQuiet(_ req: TweakRequest?) {
        guard let store else { return }
        pendingRestart = req
        if !store.isRunningSomething && running == nil { restartNow(); return }
        if let id = req?.id { update(id) { $0.setStep("apply.open", "Mở lại My Lab", .running, "đã build xong, chờ \(restartBlockReason)") } }
    }

    var canRestart: Bool { (store?.isRunningSomething == false) && running == nil }

    /// What the reopen is waiting for, in words (empty when nothing).
    var restartBlockReason: String {
        if let r = running { return "yêu cầu sửa #\(r) chạy xong" }
        guard let s = store else { return "" }
        if !s.busyMessage.isEmpty { return "“\(s.busyMessage)” xong" }
        if s.round.running { return "lượt chạy ticket đang chạy xong" }
        if !s.reportRunning.isEmpty { return "báo cáo đang lập xong" }
        if !s.worktreeBusy.isEmpty { return "việc trên worktree xong" }
        if s.usageReviewRunning { return "lượt review sử dụng xong" }
        if s.isBusy { return "tác vụ đang chạy xong" }
        return ""
    }

    /// A ticket of the «My Lab» project was merged through the improvement loop: build `dist/My Lab.app` from the merged code and
    /// reopen, so the running app is never older than `main`. Any other project: nothing to do.
    func rebuildAfterOwnMerge(project: Project, itemId: Int64) {
        guard let store, let repo = TweakContext.labRepoPath(),
              (project.repoPath as NSString).standardizingPath == (repo as NSString).standardizingPath else { return }
        let log = store.paths.logsDir.appendingPathComponent("app-build-item-\(itemId).log")
        store.bannerSuccess = "Đã Merge mục #\(itemId). Đang build lại My Lab từ mã vừa gộp…"
        Task.detached { [weak self] in
            let build = TweakRunner.buildApp(repo: repo, log: log)
            await MainActor.run { [weak self] in
                guard let self, let store = self.store else { return }
                if build.exitCode != 0 {
                    store.bannerError = "Đã gộp #\(itemId) nhưng build app hỏng (app đang chạy vẫn là bản cũ): " + String(TweakRunner.buildErrors(build).suffix(300))
                    return
                }
                self.pendingMergeRestart = itemId
                self.restartWhenQuiet(nil)
            }
        }
    }

    func restartNow() {
        guard let store, canRestart else { return }
        let bundle = Bundle.main.bundlePath
        guard bundle.hasSuffix(".app") else {
            store.bannerSuccess = "Đã build dist/My Lab.app. App đang chạy không phải bản đóng gói nên sếp tự mở lại."
            if let id = pendingRestart?.id { update(id) { $0.setStep("apply.open", "Mở lại My Lab", .skipped, "app đang chạy không phải bản đóng gói: sếp tự mở lại") } }
            pendingRestart = nil
            pendingMergeRestart = nil
            return
        }
        let id = pendingRestart?.id
        if let id { update(id) { $0.setStep("apply.open", "Mở lại My Lab", .running, "đang đóng app…") } }
        var info = ["screen": Self.screenName(store.destination), "project": store.selectedProjectId]
        if let id { info["tweak"] = String(id) }
        if let data = try? JSONEncoder().encode(info) { try? data.write(to: tweakStore.resumeURL, options: .atomic) }
        if !reopenScheduled {
            let pid = ProcessInfo.processInfo.processIdentifier
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/bin/sh")
            p.arguments = ["-c", "while kill -0 \(pid) 2>/dev/null; do sleep 0.2; done; /usr/bin/open \(ProjectOps.shellQuote(bundle))"]
            guard (try? p.run()) != nil else { return }
            reopenScheduled = true
        }
        // AppKit refuses to quit while a window has a sheet («Sửa My Lab» is one): close them first.
        Self.closeSheets()
        NSApp.terminate(nil)
        // Still here: something refused the quit. The helper is waiting, so a manual quit reopens the new build.
        let why = "app chưa đóng được: sếp bấm ⌘Q, app sẽ tự mở lại bản mới"
        if let id { update(id) { $0.setStep("apply.open", "Mở lại My Lab", .running, why) } }
        store.bannerError = "My Lab chưa đóng được để mở lại. Sếp bấm ⌘Q, app sẽ tự mở lại bản mới."
    }

    /// End every sheet, innermost first.
    private static func closeSheets() {
        func close(_ window: NSWindow) {
            guard let sheet = window.attachedSheet else { return }
            close(sheet)
            window.endSheet(sheet)
        }
        for window in NSApp.windows where window.sheetParent == nil { close(window) }
    }

    // MARK: Live log of a running request

    private func follow(_ id: Int, _ path: String) {
        logPaths[id] = path
        update(id) { if !$0.logPaths.contains(path) { $0.logPaths.append(path) } }
        if logTimer == nil {
            logTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.readLogs() }
            }
        }
    }

    private func readLogs() {
        if logPaths.isEmpty { logTimer?.invalidate(); logTimer = nil; return }
        for (id, path) in logPaths {
            guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { continue }
            let readable = String(WorkerAdapter.readableLog(text).suffix(8000))
            if liveLog[id] != readable { liveLog[id] = readable }
        }
    }

    func logText(_ id: Int) -> String {
        if let live = liveLog[id] { return live }
        guard let path = request(id)?.logPaths.last, let text = try? String(contentsOfFile: path, encoding: .utf8) else { return "" }
        return String(WorkerAdapter.readableLog(text).suffix(8000))
    }

    /// Waiting for the owner: a result to review or a checklist to approve.
    var readyCount: Int { requests.filter { $0.state == .ready || $0.state == .awaitingPlan }.count }
    var activeCount: Int { requests.filter { $0.state.isActive }.count }

    // MARK: Pictures

    /// Photograph one region of the window in front (the main window, or the popup on top of it) into `dir`.
    /// Nil when the region is not on screen.
    func capture(anchorId: String, rank: Int, into dir: URL) -> String? {
        // Regions have the coordinates of their own window: with another sheet over it (one that is not a tweakable
        // popup, or a sheet inside the popup) there is no picture rather than a picture of the wrong place.
        // A popup can open over another (the «Sửa My Lab» over a room): the innermost sheet is the one in front.
        var window = RegionCapture.mainWindow
        if topPopup != nil { while let sheet = window?.attachedSheet { window = sheet } }
        guard let window, window.attachedSheet == nil,
              let rect = frame(anchorId, rank: rank), let png = RegionCapture.png(rect: rect, in: window) else { return nil }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("\(UUID().uuidString).png")
        return (try? png.write(to: url)) != nil ? url.path : nil
    }

    /// For trying the whole path without clicking: `SOUL_LAB_AUTOTWEAK="home.header|chữ tiêu đề to hơn"` picks the region
    /// once the screen has loaded and sends the request.
    func runAutoTweakIfAsked() {
        guard !PreviewGuard.isPreview, let raw = ProcessInfo.processInfo.environment["SOUL_LAB_AUTOTWEAK"] else { return }
        let parts = raw.split(separator: "|", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { return }
        Task { @MainActor in
            for _ in 0..<24 where store?.projectLoading != false { try? await Task.sleep(nanoseconds: 500_000_000) }
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            guard let anchor = anchors[parts[0]] else { store?.bannerError = "Không thấy vùng \(parts[0]) trên màn này."; return }
            pick(anchor, instance: ordered(anchor.id).first?.0)
            try? await Task.sleep(nanoseconds: 600_000_000)
            guard var d = draft else { return }
            d.text = parts[1]
            submit(d)
        }
    }

    /// Scrolls the region to the top of the page's scroll view (a taller window first when the region is taller than the view),
    /// then waits for the region's frame to settle. Does nothing when the region is already fully in view. A region taller than
    /// the screen is photographed from its top: macOS does not let a window grow past the screen.
    func bringIntoView(_ id: String, rank: Int) async {
        var triedGrowing = false
        for _ in 0..<3 {
            guard let rect = frame(id, rank: rank), let window = RegionCapture.mainWindow, let root = window.contentView,
                  let sv = RegionCapture.pageScrollView(in: root, containing: rect) else { return }
            let view = RegionCapture.viewport(of: sv, in: root)
            let fits = rect.minY >= view.minY - 1 && rect.maxY <= view.maxY + 1
            if fits { return }
            if rect.height > view.height - 24, !triedGrowing {
                triedGrowing = true
                var f = window.frame
                let grow = min(3000, rect.height + 40 - view.height)
                f.size.height += grow
                f.origin.y -= grow
                window.setFrame(f, display: true)
                try? await Task.sleep(nanoseconds: 600_000_000)
                continue
            }
            guard let clip = sv.contentView as NSClipView?, let doc = sv.documentView else { return }
            let delta = rect.minY - (view.minY + 16)
            let target = clip.bounds.origin.y + (doc.isFlipped ? delta : -delta)
            let maxY = max(0, doc.bounds.height - clip.bounds.height)
            clip.scroll(to: NSPoint(x: clip.bounds.origin.x, y: min(max(0, target), maxY)))
            sv.reflectScrolledClipView(clip)
            try? await Task.sleep(nanoseconds: 700_000_000)
        }
    }

    /// For trying the checklist step without clicking: `SOUL_LAB_AUTOAPPROVE=1` approves every checklist that is waiting,
    /// now or once it arrives (ten minutes at most).
    func runAutoApproveIfAsked() {
        guard !PreviewGuard.isPreview, ProcessInfo.processInfo.environment["SOUL_LAB_AUTOAPPROVE"] != nil else { return }
        Task { @MainActor in
            for _ in 0..<1200 {
                if let r = requests.first(where: { $0.state == .awaitingPlan }) { approvePlan(r.id) }
                try? await Task.sleep(nanoseconds: 500_000_000)
            }
        }
    }

    /// Preview copy started with `SOUL_LAB_CAPTURE`: photograph the regions, then quit.
    func runCaptureModeIfAsked() {
        let env = ProcessInfo.processInfo.environment
        guard PreviewGuard.isPreview, let list = env["SOUL_LAB_CAPTURE"], let out = env["SOUL_LAB_CAPTURE_OUT"] else { return }
        let ids = list.split(separator: ",").map(String.init)
        Task { @MainActor in
            // Wait for the screen's data (or 12 s), then let animations settle.
            for _ in 0..<24 where store?.projectLoading != false { try? await Task.sleep(nanoseconds: 500_000_000) }
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            // For screenshots: SOUL_LAB_COMPOSE=<region id> opens the composer on that region first.
            if let id = env["SOUL_LAB_COMPOSE"], let anchor = anchors[id] {
                pick(anchor, instance: ordered(id).first?.0)
                try? await Task.sleep(nanoseconds: 1_500_000_000)
            }
            // Regions of «Sửa My Lab» are photographed with it open, from its own window.
            let inCenter = ids.contains { $0.hasPrefix("tweak.") || $0.hasPrefix(EditAnchor.wholePopupId(Self.centerPopupId)) }
            if inCenter {
                showCenter = true
                try? await Task.sleep(nanoseconds: 1_500_000_000)
            }
            var window = RegionCapture.mainWindow
            if inCenter { while let sheet = window?.attachedSheet { window = sheet } }
            let dir = URL(fileURLWithPath: out, isDirectory: true)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            for key in ids where key == "@windows" {
                // Every window of the app, sheets included (for screenshots of the lab itself).
                for (n, w) in NSApp.windows.enumerated() where w.isVisible {
                    guard let v = w.contentView, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { continue }
                    v.cacheDisplay(in: v.bounds, to: rep)
                    try? rep.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent("window-\(n).png"))
                }
            }
            for key in ids where key != "@windows" {
                let parts = key.split(separator: "#", maxSplits: 1).map(String.init)
                let rank = parts.count > 1 ? Int(parts[1]) ?? 0 : 0
                // The owner's picture was taken where he had scrolled to; this copy opens at the top of the page.
                // The whole window is never scrolled to: it is taller than any page view and would make the window grow.
                if parts[0] != EditAnchor.wholeWindowId, !inCenter { await bringIntoView(parts[0], rank: rank) }
                if let rect = frame(parts[0], rank: rank), let png = RegionCapture.png(rect: rect, in: window) {
                    try? png.write(to: dir.appendingPathComponent(TweakRunner.captureFileName(key)))
                }
            }
            try? "ok".write(to: dir.appendingPathComponent("done"), atomically: true, encoding: .utf8)
            NSApp.terminate(nil)
        }
    }
}

extension JSONEncoder {
    static var lab: JSONEncoder {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return e
    }
}

/// Pictures of the lab's own window, without the screen-recording permission (the app draws its own view into a bitmap).
enum RegionCapture {
    static var mainWindow: NSWindow? {
        NSApp.windows.first { $0.isVisible && $0.sheetParent == nil && $0.contentView != nil && $0.frame.width > 600 }
    }

    /// `rect` is in SwiftUI global coordinates (top-left of the window's content).
    static func png(rect: CGRect, in window: NSWindow? = mainWindow) -> Data? {
        guard let view = window?.contentView else { return nil }
        let r = view.isFlipped ? rect : CGRect(x: rect.minX, y: view.bounds.height - rect.maxY, width: rect.width, height: rect.height)
        let clipped = r.intersection(view.bounds).integral
        guard clipped.width > 4, clipped.height > 4, let rep = view.bitmapImageRepForCachingDisplay(in: clipped) else { return nil }
        view.cacheDisplay(in: clipped, to: rep)
        return rep.representation(using: .png, properties: [:])
    }

    /// The vertical scroll view of the page that holds `rect` (SwiftUI global coordinates): the widest one that covers
    /// the rectangle's horizontal middle and has more to scroll than it shows.
    static func pageScrollView(in root: NSView, containing rect: CGRect) -> NSScrollView? {
        var found: [NSScrollView] = []
        func walk(_ v: NSView) {
            if let sv = v as? NSScrollView, let doc = sv.documentView, doc.bounds.height > sv.contentView.bounds.height + 1 { found.append(sv) }
            v.subviews.forEach(walk)
        }
        walk(root)
        return found.filter { let r = viewport(of: $0, in: root); return r.minX <= rect.midX && rect.midX <= r.maxX }
            .max { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }
    }

    /// The part of the window the scroll view shows, in the same top-left coordinates as the regions.
    static func viewport(of sv: NSScrollView, in root: NSView) -> CGRect {
        let r = sv.convert(sv.bounds, to: root)
        return root.isFlipped ? r : CGRect(x: r.minX, y: root.bounds.height - r.maxY, width: r.width, height: r.height)
    }

    /// Preview copy: the window gets the same size as the owner's, so before and after pictures line up.
    static func applyWindowSizeIfAsked() {
        guard let raw = ProcessInfo.processInfo.environment["SOUL_LAB_WINDOW"] else { return }
        let parts = raw.split(separator: "x").compactMap { Double($0) }
        guard parts.count == 2, let w = mainWindow else { return }
        var f = w.frame
        f.size = CGSize(width: parts[0], height: parts[1])
        w.setFrame(f, display: true)
    }
}
