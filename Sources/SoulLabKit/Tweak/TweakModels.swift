import Foundation

// MARK: - «Sửa My Lab»: the owner changes the lab from inside the lab
//
// A region of a screen («vùng») carries its own source location, so a request starts from the exact view instead of the
// whole repo. Each request goes one of three ways («làn»): config (no build), quick (one region, a few files, build + check)
// or a full ticket. Work happens in one long-lived worktree of the lab repo so its build stays warm.

/// One editable region of a screen: id, name, and where its view is written (filled by the compiler through `#fileID`/`#line`).
public struct EditAnchor: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var title: String
    /// `#fileID` of the view: `SoulEvolutionLab/Views/HomeView.swift`.
    public var file: String
    public var line: Int
    /// The screen the region was picked on (`home`, `overview`…), to open the same screen for the after-image.
    public var screen: String
    /// Which copy of a repeated region (the 3rd project card = 2), counted top to bottom, left to right.
    public var instance: Int

    public init(id: String, title: String, file: String, line: Int, screen: String = "", instance: Int = 0) {
        self.id = id; self.title = title; self.file = file; self.line = line; self.screen = screen; self.instance = instance
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        title = try c.decode(String.self, forKey: .title)
        file = try c.decode(String.self, forKey: .file)
        line = try c.decode(Int.self, forKey: .line)
        screen = (try? c.decode(String.self, forKey: .screen)) ?? ""
        instance = (try? c.decode(Int.self, forKey: .instance)) ?? 0
    }

    /// `home.projectCard#2`: what the preview app is asked to photograph.
    public var captureKey: String { "\(id)#\(instance)" }

    /// `#filePath` (absolute, from the compiler) → the part under `Sources/`: `SoulEvolutionLab/Views/HomeView.swift`.
    /// (`#fileID` only gives `Module/File.swift`, without the folders.)
    public static func sourceRelative(_ filePath: String) -> String {
        if let r = filePath.range(of: "/Sources/", options: .backwards) { return String(filePath[r.upperBound...]) }
        return filePath
    }

    /// Path of the file inside the repo: `Sources/SoulEvolutionLab/Views/HomeView.swift`.
    public var repoRelativePath: String { "Sources/" + file }
    /// Regions that hold a project's own panels: requests there are config, not code.
    public var isSlot: Bool { id.hasPrefix("slot.") }
    /// Id of the region that covers the whole main window (picked with «Chọn cả cửa sổ» in edit mode).
    public static let wholeWindowId = "window"
    /// The whole main window: the file is only where the window is laid out, not where the change will land.
    public var isWholeWindow: Bool { id == Self.wholeWindowId }
    /// Id of the region that covers a whole popup (`popup.<id>`, picked with «Chọn cả popup»). Unlike the main window,
    /// the popup's file is where its changes land, so it takes the usual lanes.
    public static func wholePopupId(_ popup: String) -> String { "popup.\(popup)" }
    public var isWholePopup: Bool { id.hasPrefix("popup.") }
}

public enum TweakLane: String, Codable, CaseIterable, Sendable, Identifiable {
    case config, quick, full
    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .config: return "Chỉ đổi cấu hình"
        case .quick: return "Sửa nhanh"
        case .full: return "Ticket đầy đủ"
        }
    }
    public var detail: String {
        switch self {
        case .config: return "Ghi cấu hình ô của project, áp ngay, không build lại app."
        case .quick: return "Bỏ bước lập kế hoạch: một model sửa, lab build và kiểm, chụp trước/sau cho sếp duyệt."
        case .full: return "Tạo ticket cho project My Lab: kế hoạch → code → review như các project khác."
        }
    }
}

public enum TweakKind: String, Codable, Sendable {
    /// The owner wants something to look or behave differently.
    case change
    /// Something broke: the request carries the error, the log and the owner's last actions.
    case bug
}

public enum TweakState: String, Codable, Sendable {
    case queued, working, checking, ready, applying, applied, rejected, failed, rolledBack, ticketed
    /// The AI is writing the checklist of what it will code, and the owner has not approved it yet.
    case planning, awaitingPlan
    public var label: String {
        switch self {
        case .queued: return "Đang chờ"
        case .working: return "AI đang sửa"
        case .checking: return "Đang build & kiểm"
        case .ready: return "Chờ sếp duyệt"
        case .applying: return "Đang áp dụng"
        case .applied: return "Đã áp dụng"
        case .rejected: return "Đã bỏ"
        case .failed: return "Hỏng"
        case .rolledBack: return "Đã quay lại"
        case .ticketed: return "Đã chuyển thành ticket"
        case .planning: return "AI đang lập checklist"
        case .awaitingPlan: return "Chờ sếp duyệt checklist"
        }
    }
    public var isActive: Bool { [.queued, .planning, .working, .checking, .applying].contains(self) }
    /// Nothing left for the owner to decide: applied (ok), dropped, rolled back or turned into a ticket.
    /// «Hỏng» is not here: it waits for «Thử lại» or «Bỏ».
    public var isFinished: Bool { [.applied, .rejected, .rolledBack, .ticketed].contains(self) }
}

/// One job on the checklist the AI proposes before it codes. The owner ticks, edits, adds and removes; only ticked jobs are done.
public struct PlanItem: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var text: String
    /// The file the job touches (repo-relative), when the AI named one.
    public var file: String?
    public var enabled: Bool
    public var fromOwner: Bool
    public init(id: String = UUID().uuidString, text: String, file: String? = nil, enabled: Bool = true, fromOwner: Bool = false) {
        self.id = id; self.text = text; self.file = file; self.enabled = enabled; self.fromOwner = fromOwner
    }
}

/// What the AI will code, written first and approved by the owner before any file is touched.
public struct TweakPlan: Codable, Equatable, Sendable {
    public var approach: String
    public var items: [PlanItem]
    public var risks: [String]
    public var approved: Bool

    public init(approach: String = "", items: [PlanItem] = [], risks: [String] = [], approved: Bool = false) {
        self.approach = approach; self.items = items; self.risks = risks; self.approved = approved
    }

    /// The jobs to do: ticked and not empty.
    public var enabledItems: [PlanItem] { items.filter { $0.enabled && !$0.text.trimmingCharacters(in: .whitespaces).isEmpty } }
    public var skippedItems: [PlanItem] { items.filter { !$0.enabled && !$0.text.trimmingCharacters(in: .whitespaces).isEmpty } }

    /// `{"approach":…,"items":[{"text":…,"file":…}],"risks":[…]}` from the model's answer. Nil without a single job.
    public static func parse(_ text: String) -> TweakPlan? {
        guard let s = text.firstIndex(of: "{"), let e = text.lastIndex(of: "}"), s < e,
              let data = String(text[s...e]).data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let raw = obj["items"] as? [[String: Any]] else { return nil }
        var items: [PlanItem] = []
        for (n, r) in raw.enumerated() {
            let t = (r["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !t.isEmpty, items.count < 12 else { continue }
            let f = (r["file"] as? String)?.trimmingCharacters(in: .whitespaces)
            items.append(PlanItem(id: "p\(n + 1)", text: t, file: (f?.isEmpty ?? true) ? nil : f))
        }
        guard !items.isEmpty else { return nil }
        return TweakPlan(approach: (obj["approach"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines), items: items,
                         risks: (obj["risks"] as? [String] ?? []).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty })
    }
}

/// One thing the owner asked, on one region (or none: a bug, a general wish).
public struct TweakItem: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var anchor: EditAnchor?
    public var text: String
    /// Picture of the region when the owner asked (taken by the running app).
    public var beforeImage: String?
    public var afterImage: String?
    public var diffImage: String?
    /// Share of the region's pixels that changed (0…1), nil when the two pictures cannot be compared.
    public var changedRatio: Double?

    public init(id: String = UUID().uuidString, anchor: EditAnchor?, text: String, beforeImage: String? = nil) {
        self.id = id; self.anchor = anchor; self.text = text; self.beforeImage = beforeImage
    }
}

/// What the lab gathers when the owner presses «Sửa lỗi này».
public struct BugContext: Codable, Equatable, Sendable {
    public var error: String
    public var logTail: String
    public var trail: [String]
    public var crashReport: String
    public var commit: String
    public var projectId: String
    public var ticketState: String

    public init(error: String, logTail: String = "", trail: [String] = [], crashReport: String = "", commit: String = "",
                projectId: String = "", ticketState: String = "") {
        self.error = error; self.logTail = logTail; self.trail = trail; self.crashReport = crashReport
        self.commit = commit; self.projectId = projectId; self.ticketState = ticketState
    }
}

/// One step of a request as the owner reads it: «Build ✓ 38 giây».
public struct TweakStep: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var title: String
    public var status: StepStatus
    public var detail: String
    /// When the step began running and how many seconds it took (set by `setStep`; older saved requests have neither).
    public var startedAt: Date?
    public var seconds: Int?
    public init(id: String, title: String, status: StepStatus = .pending, detail: String = "") {
        self.id = id; self.title = title; self.status = status; self.detail = detail
    }
}

/// The independent review of a quick change, before the owner decides (the same rules and shape as a ticket's review).
public struct TweakReview: Codable, Equatable, Sendable {
    public var provider: String
    public var model: String
    /// accept | revise | reject | unknown; empty when it did not run (`note` says why).
    public var verdict: String
    public var text: String
    public var findings: [ReviewFinding]
    public var note: String
    /// The round it read (`feedback.count` then): a review of an earlier round is shown as such.
    public var round: Int

    public init(provider: String = "", model: String = "", verdict: String = "", text: String = "", findings: [ReviewFinding] = [],
                note: String = "", round: Int = 0) {
        self.provider = provider; self.model = model; self.verdict = verdict; self.text = text; self.findings = findings
        self.note = note; self.round = round
    }

    /// The points worth another round by default: in scope, heavy or medium, and not «có thể bỏ qua».
    public var pointsToFix: [ReviewFinding] {
        findings.filter { !$0.outOfScope && !$0.skippable && ($0.severity == .major || $0.severity == .medium) }
    }
}

public struct TweakRequest: Codable, Equatable, Sendable, Identifiable {
    public var id: Int
    public var createdAt: Date
    public var kind: TweakKind
    public var lane: TweakLane
    public var laneReason: String
    public var items: [TweakItem]
    /// The project selected when the owner asked (context for project panels and bugs).
    public var projectId: String
    public var bug: BugContext?
    public var state: TweakState = .queued
    public var steps: [TweakStep] = []
    public var branch: String = ""
    public var baseCommit: String = ""
    public var mergeCommit: String = ""
    /// The tag the owner's «Chốt» put on the commit (optional: older files do not have it).
    public var versionTag: String?
    /// The checklist the AI proposed before coding (optional: older files do not have it), and what the owner told it when he asked for another.
    public var plan: TweakPlan?
    /// The owner ticked “Duyệt checklist trước khi code” in the composer for this request (nil: older requests, the lab default applies).
    public var askChecklist: Bool?
    /// What the owner chose for the version when he confirmed «Áp dụng» (`ProjectVersion.Bump` / `WriteMode` raw values). On a patch (uncommitted
    /// code) it is carried to «Chốt», where the commit exists; on a merge it was written at once.
    public var versionBump: String?
    public var versionMode: String?
    public var planNotes: [String]?
    public var changedFiles: [String] = []
    public var outOfScopeFiles: [String] = []
    public var protectedFiles: [String] = []
    /// Files of «Sửa My Lab»'s own screen the change touched: allowed once the owner confirms (`TweakContext.guardedPaths`).
    public var guardedFiles: [String]?
    /// The change sits behind `TweakFlags` («t12»): the owner can turn it off without a rebuild.
    public var flagged: Bool = false
    /// Red on the old code, green on the new: the names of the tests that show it.
    public var reproTests: [String] = []
    public var reproProved: Bool = false
    /// What the model says it did (or why it did nothing).
    public var summary: String = ""
    public var error: String = ""
    /// Config lane: the JSON the owner approves, and what it replaces (for going back).
    public var configPayload: String = ""
    public var previousConfig: String = ""
    public var logPaths: [String] = []
    public var feedback: [String] = []
    public var rejectReason: String = ""
    public var ticketId: Int64?
    public var startedAt: Date?
    public var finishedAt: Date?
    /// Seconds from start to ready.
    public var durationSeconds: Int?
    /// The model the owner chose for this request (empty = the lab's default for the lane, read when it runs).
    public var provider: String = ""
    public var model: String = ""
    public var effort: String = ""
    /// «Giữ hẳn»: this request removes the flag of an applied one.
    public var cleanupOf: Int?
    /// «Dọn hết cờ»: this request removes the flags of several applied ones at once.
    public var cleanupOfMany: [Int]?
    /// Files a request may touch besides its regions' (the files of the change a cleanup tidies up).
    public var extraAllowed: [String] = []
    /// «Tinh chỉnh»: this request goes on with applied change #N, behind N's own flag (no flag of its own), so one switch still
    /// turns the whole change off and one cleanup keeps it.
    public var refines: Int?
    /// «Chỉ gộp, build sau»: the code is in the lab's repo, the running app is not built from it yet. One «Build và mở lại app»
    /// builds every such change (and whatever else the repo holds) at once.
    public var awaitingBuild: Bool?
    /// The last review the owner asked for (optional: «Review» on a change waiting for him, with the model he picks).
    public var review: TweakReview?
    /// «Làm lại trên mã mới»: the old code, kept under this branch, is carried onto the new code first (AI only for what clashes).
    public var carryBranch: String?
    public var carryBase: String?
    /// The code of the round before was dropped: the workspace holds only the new code (the brief must not say otherwise).
    public var freshStart: Bool?

    public init(id: Int, kind: TweakKind, lane: TweakLane, laneReason: String, items: [TweakItem], projectId: String,
                bug: BugContext? = nil, createdAt: Date = Date()) {
        self.id = id; self.kind = kind; self.lane = lane; self.laneReason = laneReason; self.items = items
        self.projectId = projectId; self.bug = bug; self.createdAt = createdAt
    }

    /// The flag the change sits behind: its own, or the one of the change it refines.
    public var flagId: String { "t\(refines ?? id)" }
    /// The requests whose flags this one removes (empty: not a cleanup).
    public var cleanupTargets: [Int] { cleanupOfMany ?? cleanupOf.map { [$0] } ?? [] }
    public var title: String {
        if kind == .bug, let bug { return "Sửa lỗi: " + String(bug.error.prefix(80)) }
        let first = items.first?.text ?? ""
        return items.count > 1 ? "\(items.count) chỉnh: " + String(first.prefix(60)) + "…" : String(first.prefix(90))
    }
    public var needsScopeConfirmation: Bool { !outOfScopeFiles.isEmpty || !(guardedFiles ?? []).isEmpty }
    public var blockedByProtected: Bool { !protectedFiles.isEmpty }

    public mutating func setStep(_ id: String, _ title: String, _ status: StepStatus, _ detail: String = "") {
        let now = Date()
        if let i = steps.firstIndex(where: { $0.id == id }) {
            if status == .running, steps[i].status != .running { steps[i].startedAt = now; steps[i].seconds = nil }
            if status == .done || status == .failed, steps[i].status == .running, let t0 = steps[i].startedAt {
                steps[i].seconds = max(0, Int(now.timeIntervalSince(t0).rounded()))
            }
            steps[i].status = status
            steps[i].detail = detail
            steps[i].title = title
        } else {
            var step = TweakStep(id: id, title: title, status: status, detail: detail)
            if status == .running { step.startedAt = now }
            steps.append(step)
        }
    }
}

/// A rule the owner taught the lab by rejecting or correcting a change («giữ tiếng Việt», «padding thẻ là 14»).
public struct OwnerRule: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var text: String
    public var fromTweak: Int?
    public var createdAt: Date
    public var enabled: Bool
    public init(id: String = UUID().uuidString, text: String, fromTweak: Int? = nil, createdAt: Date = Date(), enabled: Bool = true) {
        self.id = id; self.text = text; self.fromTweak = fromTweak; self.createdAt = createdAt; self.enabled = enabled
    }
}

/// Files under `<lab root>/tweaks/`: requests, rules, flags, the action trail and each request's pictures and logs.
public struct TweakStore: Sendable {
    public let dir: URL

    public init(paths: LabPaths) { self.dir = paths.rootDir.appendingPathComponent("tweaks", isDirectory: true) }
    public init(dir: URL) { self.dir = dir }

    public var requestsURL: URL { dir.appendingPathComponent("requests.json") }
    public var rulesURL: URL { dir.appendingPathComponent("rules.json") }
    public var flagsURL: URL { dir.appendingPathComponent("flags.json") }
    public var trailURL: URL { dir.appendingPathComponent("trail.json") }
    /// Present while the app runs; still there at launch = the last run did not end normally.
    public var runningMarkerURL: URL { dir.appendingPathComponent("running") }
    /// Where to go back to after the app restarts on a new build.
    public var resumeURL: URL { dir.appendingPathComponent("resume.json") }

    public func folder(for id: Int) -> URL {
        let url = dir.appendingPathComponent("t\(id)", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    func ensure() { try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true) }

    static func encoder() -> JSONEncoder {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return e
    }
    static func decoder() -> JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }

    public func loadRequests() -> [TweakRequest] {
        guard let data = try? Data(contentsOf: requestsURL) else { return [] }
        return (try? Self.decoder().decode([TweakRequest].self, from: data)) ?? []
    }

    public func saveRequests(_ all: [TweakRequest]) {
        ensure()
        if let data = try? Self.encoder().encode(Array(all.suffix(300))) { try? data.write(to: requestsURL, options: .atomic) }
    }

    public func loadRules() -> [OwnerRule] {
        guard let data = try? Data(contentsOf: rulesURL) else { return [] }
        return (try? Self.decoder().decode([OwnerRule].self, from: data)) ?? []
    }

    public func saveRules(_ rules: [OwnerRule]) {
        ensure()
        if let data = try? Self.encoder().encode(rules) { try? data.write(to: rulesURL, options: .atomic) }
    }

    public func loadTrail() -> [String] {
        guard let data = try? Data(contentsOf: trailURL) else { return [] }
        return (try? JSONDecoder().decode([String].self, from: data)) ?? []
    }

    public func saveTrail(_ trail: [String]) {
        ensure()
        if let data = try? JSONEncoder().encode(Array(trail.suffix(40))) { try? data.write(to: trailURL, options: .atomic) }
    }
}

/// Typical time of a lane, from the requests that reached «ready» before: «thường mất ~2 phút».
public enum TweakTiming {
    public static func typicalSeconds(lane: TweakLane, history: [TweakRequest]) -> Int? {
        let d = history.filter { $0.lane == lane }.compactMap(\.durationSeconds).suffix(7).sorted()
        guard !d.isEmpty else { return nil }
        return d[d.count / 2]
    }

    public static func text(_ seconds: Int) -> String {
        seconds < 90 ? "~\(max(5, seconds)) giây" : "~\(Int((Double(seconds) / 60).rounded())) phút"
    }
}
