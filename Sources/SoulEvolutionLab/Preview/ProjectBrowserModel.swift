import AppKit
import SwiftUI
import WebKit
import SoulLabKit

/// The lab's project browser (owner 09/12/2026): a preview of `main` or of a ticket's worktree in a phone or desktop frame;
/// ⌥E picks an element, the owner writes what to change, and the point goes to a ticket (`UINotes`) or becomes a new ticket.
@MainActor
final class ProjectBrowserModel: ObservableObject {
    static let shared = ProjectBrowserModel()
    static let windowId = "project-browser"

    enum Frame: String, CaseIterable, Identifiable {
        case phone, tablet, laptop
        var id: String { rawValue }
        var label: String {
            switch self {
            case .phone: return "Điện thoại"
            case .tablet: return "Máy tính bảng"
            case .laptop: return "Máy tính"
            }
        }
        var size: CGSize {
            switch self {
            case .phone: return CGSize(width: 390, height: 844)
            case .tablet: return CGSize(width: 820, height: 1180)
            case .laptop: return CGSize(width: 1440, height: 900)
            }
        }
        var userAgent: String? {
            switch self {
            case .phone: return "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"
            case .tablet: return "Mozilla/5.0 (iPad; CPU OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"
            case .laptop: return nil
            }
        }
    }

    /// Where a picked point goes: an open ticket's next code round, or a new draft ticket.
    enum Destination: String, CaseIterable, Identifiable {
        case existing, new
        var id: String { rawValue }
        var label: String { self == .existing ? "Ticket đang mở" : "Ticket mới" }
    }

    /// One tree the preview can run from.
    struct Tree: Hashable, Identifiable {
        let label: String
        let path: String
        let itemId: Int64?
        var id: String { path }
    }

    /// What ⌥E picked on the page.
    struct Pick: Equatable {
        var route: String
        var rect: CGRect
        var loc: String
        var chain: [String]
        var selector: String
        var html: String
        var text: String
        var elementImage: String?
        var pageImage: String?
    }

    weak var store: LabStore? {
        // Previews a killed or crashed run of the app left behind go as soon as the lab knows where its data is.
        didSet { if let paths = store?.paths, oldValue == nil { Task.detached { PreviewSession.reapOrphans(paths) } } }
    }
    @Published var projectId: String = ""
    @Published var treePath: String = ""
    @Published var frame: Frame = .phone
    @Published var phase: String = ""
    @Published var logTail: String = ""
    @Published var readyURL: URL?
    @Published var error: String?
    /// The page itself failed to load (the preview runs, the page does not).
    @Published var pageError: String?
    /// Pages loaded so far: a trial waits for the first one.
    @Published var pageLoads = 0
    @Published var picking = false
    @Published var pick: Pick?
    @Published var request = ""
    @Published var targetItemId: Int64?
    @Published var destination: Destination = .new
    /// Saving the point failed (shown on the card, not under the page).
    @Published var noteError: String?
    /// The page is drawn smaller to fit the window (1440 px desktop in an 800 pt pane); off = 100 % with scrolling.
    @Published var fitToWindow = true
    /// Page zoom in use: CSS px × zoom = points in the web view (the picker reports CSS px).
    var zoom: CGFloat = 1
    @Published var notes: [UINote] = []
    @Published var usedRounds: [String: Int] = [:]
    @Published var banner: String?

    weak var webView: WKWebView?
    private var session: PreviewSession?
    private var terminateObserver: NSObjectProtocol?

    private init() {
        terminateObserver = NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { ProjectBrowserModel.shared.session?.stop() }
        }
    }

    // MARK: Choices

    /// Projects whose repo can run a preview.
    var projects: [Project] {
        (store?.projects ?? []).filter { $0.enabled && LabShot.isAvailable(repo: $0.repoPath) }
    }

    var project: Project? { projects.first { $0.id == projectId } }

    /// `main` and every open ticket of the project whose worktree can run a preview.
    var trees: [Tree] {
        guard let project else { return [] }
        var out = [Tree(label: "main", path: project.repoPath, itemId: nil)]
        for item in openItems {
            if let wt = item.worktreePath, LabShot.isAvailable(repo: wt) {
                out.append(Tree(label: "#\(item.id)", path: wt, itemId: item.id))
            }
        }
        return out
    }

    var tree: Tree? { trees.first { $0.path == treePath } }

    /// Tickets a point can go to: not merged, discarded or cancelled; those already under way first, newest first.
    var openItems: [ImprovementItem] {
        (store?.allItems ?? []).filter { $0.projectId == projectId && ![.merged, .discarded, .cancelled].contains($0.state) }
            .sorted { ($0.state == .draft ? 1 : 0, -$0.id) < ($1.state == .draft ? 1 : 0, -$1.id) }
    }

    /// Opens the browser on a project (and a ticket's tree when it has one).
    func open(projectId: String? = nil, itemId: Int64? = nil) {
        if let projectId { self.projectId = projectId }
        if self.projectId.isEmpty || project == nil {
            self.projectId = projects.first { $0.id == store?.selectedProjectId }?.id ?? projects.first?.id ?? ""
        }
        if let itemId {
            targetItemId = itemId
            if let t = trees.first(where: { $0.itemId == itemId }) { treePath = t.path }
        }
        if tree == nil { treePath = trees.first?.path ?? "" }
        if targetItemId == nil || !openItems.contains(where: { $0.id == targetItemId }) {
            targetItemId = tree?.itemId ?? openItems.first?.id
        }
        defaultDestination()
        reloadNotes()
    }

    /// A ticket's tree: points go to that ticket. `main`: a new ticket.
    private func defaultDestination() {
        destination = tree?.itemId != nil && targetItemId != nil ? .existing : .new
    }

    func projectChanged() {
        stop()
        treePath = trees.first?.path ?? ""
        targetItemId = openItems.first?.id
        defaultDestination()
        reloadNotes()
    }

    func treeChanged() {
        stop()
        if let id = tree?.itemId { targetItemId = id }
        defaultDestination()
        reloadNotes()
    }

    // MARK: Preview

    var isRunning: Bool { session != nil && (readyURL != nil || error == nil) }

    func start() {
        guard let store, let project, let tree else { return }
        stop()
        guard let ports = LabShot.ports(projectId: project.id) else {
            error = "Dev Hub chưa có khối cổng cho `\(project.id)`."
            return
        }
        error = nil
        readyURL = nil
        phase = "Đang dựng bản xem thử của \(tree.label) (lần đầu có thể mất vài phút)…"
        do {
            let s = try PreviewSession.start(paths: store.paths, projectId: project.id, tree: tree.path, label: tree.label, ports: ports)
            session = s
            Task.detached(priority: .userInitiated) { [weak self] in
                // The log tail while it builds, then the outcome.
                let poll = Task { @MainActor [weak self] in
                    while let self, self.session === s, self.readyURL == nil, self.error == nil {
                        self.logTail = s.logTail()
                        try? await Task.sleep(nanoseconds: 1_500_000_000)
                    }
                }
                let st = s.waitReady()
                poll.cancel()
                await MainActor.run { [weak self] in
                    guard let self, self.session === s else { return }
                    self.logTail = s.logTail()
                    switch st {
                    case .ready(let url):
                        self.readyURL = url
                        self.phase = "Bản \(tree.label) ở \(url.absoluteString)"
                    case .failed(let why):
                        self.error = why
                        self.phase = ""
                    default:
                        break
                    }
                }
            }
        } catch {
            self.error = error.localizedDescription
            phase = ""
        }
    }

    func stop() {
        session?.stop()
        session = nil
        readyURL = nil
        picking = false
        phase = ""
        logTail = ""
    }

    // MARK: Picking

    func togglePick() {
        guard readyURL != nil, let webView else { return }
        picking.toggle()
        webView.evaluateJavaScript("window.__labPick && window.__labPick.set(\(picking))")
        if picking { pick = nil }
    }

    /// The page reported a click in pick mode: capture the element and the screen, resolve its source in the tree.
    func picked(_ body: [String: Any]) {
        picking = false
        if body["cancel"] != nil { return }
        guard let store, let webView, let tree else { return }
        let r = body["rect"] as? [String: Double] ?? [:]
        let rect = CGRect(x: r["x"] ?? 0, y: r["y"] ?? 0, width: r["width"] ?? 0, height: r["height"] ?? 0)
        let loc = (body["loc"] as? String).map { UINotes.resolveLocation(tree: tree.path, loc: $0) } ?? ""
        let chain = ((body["chain"] as? [String]) ?? []).map { UINotes.resolveLocation(tree: tree.path, loc: $0) }
        var p = Pick(route: body["route"] as? String ?? "/", rect: rect, loc: loc, chain: chain,
                     selector: body["selector"] as? String ?? "", html: body["html"] as? String ?? "", text: body["text"] as? String ?? "")
        pick = p
        request = ""
        noteError = nil
        let dir = UINotes.imagesDir(store.paths, itemId: targetItemId ?? 0)
        let stamp = Int(Date().timeIntervalSince1970 * 1000)
        // The page reports CSS px; the web view is drawn at `zoom`.
        let z = zoom
        let shown = CGRect(x: rect.minX * z, y: rect.minY * z, width: rect.width * z, height: rect.height * z)
        let visible = shown.intersection(CGRect(origin: .zero, size: webView.bounds.size))
        snapshot(webView, rect: nil, to: dir.appendingPathComponent("\(stamp)-page.png")) { [weak self] page in
            p.pageImage = page
            if visible.width >= 2, visible.height >= 2 {
                self?.snapshot(webView, rect: visible.insetBy(dx: -6, dy: -6).intersection(CGRect(origin: .zero, size: webView.bounds.size)),
                               to: dir.appendingPathComponent("\(stamp)-element.png")) { el in
                    p.elementImage = el
                    if self?.pick?.route == p.route, self?.pick?.selector == p.selector { self?.pick = p }
                }
            } else if self?.pick?.selector == p.selector {
                self?.pick = p
            }
        }
    }

    private func snapshot(_ webView: WKWebView, rect: CGRect?, to url: URL, done: @escaping (String?) -> Void) {
        let config = WKSnapshotConfiguration()
        if let rect { config.rect = rect }
        // A page drawn smaller to fit the window is still saved at its real size.
        let width = (rect ?? webView.bounds).width
        if zoom > 0, zoom < 1 { config.snapshotWidth = NSNumber(value: Double(width / zoom)) }
        webView.takeSnapshot(with: config) { image, _ in
            guard let image, let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
                  let png = rep.representation(using: .png, properties: [:]) else { return done(nil) }
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            done((try? png.write(to: url)) != nil ? url.path : nil)
        }
    }

    // MARK: Notes

    func reloadNotes() {
        guard let store, let id = targetItemId else { notes = []; usedRounds = [:]; return }
        notes = UINotes.all(db: store.db, itemId: id).reversed()
        usedRounds = UINotes.usedRounds(db: store.db, itemId: id)
    }

    private func note(for itemId: Int64) -> UINote? {
        guard let pick, let project, let tree else { return nil }
        let text = request.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        let size = frame.size
        return UINote(projectId: project.id, itemId: itemId, request: text, route: pick.route,
                      viewport: "\(Int(size.width))×\(Int(size.height))", tree: tree.label,
                      commit: GitInspector.headCommit(repoPath: tree.path) ?? "", source: pick.loc, components: pick.chain,
                      selector: pick.selector, html: pick.html, text: pick.text,
                      elementImage: pick.elementImage, pageImage: pick.pageImage)
    }

    /// The card's main button: the chosen destination.
    func save() {
        if destination == .new { saveAsNewTicket() } else { saveToTicket() }
    }

    /// «Ghi vào #N»: goes into that ticket's next code round.
    func saveToTicket() {
        guard let store, let id = targetItemId, let n = note(for: id) else { return }
        do {
            try UINotes.add(db: store.db, n)
            banner = "Đã ghi ý cho #\(id): đi kèm vòng code kế tiếp."
            noteError = nil
            pick = nil
            request = ""
            reloadNotes()
        } catch {
            noteError = "Không ghi được ý: \(error.localizedDescription)"
        }
    }

    /// «Ticket mới»: a draft ticket whose first round carries the point.
    func saveAsNewTicket() {
        guard let store, let project, let draft = note(for: 0) else { return }
        let title = String(draft.request.split(separator: "\n").first ?? "").prefix(80)
        var summary = draft.request
        summary += "\n\nGhi từ trình duyệt của lab: màn `\(draft.route)`, khung \(draft.viewport), bản \(draft.tree)"
        if !draft.source.isEmpty { summary += ", phần tử `\(draft.source)`" }
        summary += "."
        let item: ImprovementItem
        do {
            item = try store.db.createItem(projectId: project.id, title: "Giao diện: \(title)", summary: summary, kind: .fix,
                                           baseCommit: GitInspector.headCommit(repoPath: project.repoPath))
        } catch {
            noteError = "Không tạo được ticket: \(error.localizedDescription)"
            return
        }
        var n = draft
        n.itemId = item.id
        do {
            try UINotes.add(db: store.db, n)
            noteError = nil
        } catch {
            noteError = "Đã tạo #\(item.id) nhưng không ghi được ý: \(error.localizedDescription)"
        }
        store.refreshAll()
        targetItemId = item.id
        // The next points go to this ticket too, like a basket: the owner switches back to «Ticket mới» for another one.
        destination = .existing
        banner = "Đã tạo ticket #\(item.id) (nháp) kèm ý này. Duyệt kế hoạch ở tab ticket của My Lab."
        pick = nil
        request = ""
        reloadNotes()
    }

    func remove(_ n: UINote) {
        guard let store else { return }
        try? UINotes.remove(db: store.db, n)
        reloadNotes()
    }
}
