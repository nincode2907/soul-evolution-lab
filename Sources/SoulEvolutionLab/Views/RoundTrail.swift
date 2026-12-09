import SoulLabKit
import SwiftUI

/// One code round as the owner reads it (owner 04/12/2026): its own diff against the round before, the review points it was
/// asked to fix and what became of each, and the review it got.
struct RoundTrailRound: Identifiable {
    struct Point: Identifiable {
        let finding: ReviewFinding
        let outcome: RoundHistory.Outcome?
        var id: String { finding.id }
    }

    let span: RoundHistory.Span
    /// Nil when the lab did not record where the round ended, or git could not read it.
    let files: [PatchFile]?
    /// Files an earlier round of the ticket already touched («sửa tiếp» vs «mới đụng»).
    let earlierFiles: Set<String>
    /// The review whose points this round fixed (the last review of the round before).
    let asked: ReviewRecord?
    let points: [Point]
    /// This round's last review and its findings.
    let review: ReviewRecord?
    let findings: [ReviewFinding]

    var id: Int { span.subRound }
    var sub: Int { span.subRound }
    var added: Int { files?.reduce(0) { $0 + $1.added } ?? 0 }
    var removed: Int { files?.reduce(0) { $0 + $1.removed } ?? 0 }

    /// «sửa 2/3 ý vòng 1», or «đụng file 3/3 ý vòng 1» when only the lab's guess exists.
    var pointsSummary: String? {
        guard !points.isEmpty, let asked else { return nil }
        let judged = points.filter { $0.outcome.map { $0.source != .guess } ?? false }
        if judged.isEmpty {
            let touched = points.filter { $0.outcome?.status == .touched }.count
            return "đụng file \(touched)/\(points.count) ý vòng \(asked.subRound + 1)"
        }
        let fixed = points.filter { $0.outcome?.status == .fixed }.count
        let partial = points.filter { $0.outcome?.status == .partial }.count
        return "sửa \(fixed)/\(points.count) ý vòng \(asked.subRound + 1)\(partial > 0 ? " (\(partial) một phần)" : "")"
    }

    /// «4 ý · 3 mới · 1 nối tiếp ý cũ · 1 có thể bỏ qua» for this round's review.
    var findingsSummary: String? {
        guard !findings.isEmpty else { return nil }
        let cont = findings.filter { !$0.continues.isEmpty }.count
        let skip = findings.filter(\.skippable).count
        var parts = ["\(findings.count) ý"]
        if cont > 0 { parts.append("\(findings.count - cont) mới"); parts.append("\(cont) nối tiếp ý cũ") }
        if skip > 0 { parts.append("\(skip) có thể bỏ qua") }
        let outside = findings.filter(\.outOfScope).count
        if outside > 0 { parts.append("\(outside) ngoài phạm vi") }
        return parts.joined(separator: " · ")
    }

    func tag(for path: String) -> String? {
        guard sub > 0 else { return nil }
        return earlierFiles.contains(path) ? "sửa tiếp" : "mới đụng"
    }
}

struct RoundTrail {
    var rounds: [RoundTrailRound] = []
    /// True while git is still being read in the background (the screen shows what it knew before, or nothing).
    var loading = false
    func round(_ sub: Int) -> RoundTrailRound? { rounds.first { $0.sub == sub } }
}

/// Builds the trail of a ticket from what the lab recorded plus git. A round's patch never changes once the round is over, so
/// patches are cached by their commits. Git is read **off the main thread** (owner 07/12/2026: opening a ticket with a worktree froze the
/// window, and twice the app aborted inside the view update): `trail` answers at once with the last trail it has, and tells the
/// store to redraw when a newer one is ready.
@MainActor
final class RoundTrailCache {
    static let shared = RoundTrailCache()
    /// Called on the main thread when a background build produced a different trail.
    var onChange: (() -> Void)?

    private struct Latest { var trail: RoundTrail; var softKey: String; var fullKey: String; var checkedAt: Date }
    private var latest: [Int64: Latest] = [:]
    private var pending: Set<Int64> = []
    private let store = Store()
    /// How long a trail is trusted before git is asked again whether the head moved.
    private let recheckAfter: TimeInterval = 3

    /// Memory shared with the background builds.
    private final class Store: @unchecked Sendable {
        private let lock = NSLock()
        private var trails: [String: RoundTrail] = [:]
        private var patches: [String: String] = [:]
        func trail(_ k: String) -> RoundTrail? { lock.lock(); defer { lock.unlock() }; return trails[k] }
        func put(trail: RoundTrail, _ k: String) { lock.lock(); trails[k] = trail; if trails.count > 40 { trails.removeAll() }; lock.unlock() }
        func patch(_ k: String) -> String? { lock.lock(); defer { lock.unlock() }; return patches[k] }
        func put(patch: String, _ k: String) { lock.lock(); patches[k] = patch; if patches.count > 200 { patches.removeAll() }; lock.unlock() }
    }

    private struct Inputs {
        var item: ImprovementItem
        var defaultBranch: String
        var repoPath: String
        var reports: [WorkerReport]
        var reviews: [ReviewRecord]
        var findings: [ReviewFinding]
        var judgments: [String: RoundHistory.Judgment]
    }

    func trail(item: ImprovementItem, project: Project?, db: LabDatabase) -> RoundTrail {
        guard let project, item.worktreePath != nil || item.baseCommit != nil else { return RoundTrail() }
        // Database reads only (small, local); every git call is in `build`.
        let reports = WorkerReports.all(db: db, itemId: item.id)
        let reviews = (try? db.listReviews(itemId: item.id)) ?? []
        let findings = RoundLedger(db: db).findings(itemId: item.id)
        let judgments = RoundHistory.judgments(db: db, itemId: item.id)
        let softKey = [String(item.id), String(item.subRound), String(reports.count), String(reviews.count), String(judgments.count),
                       findings.map { "\($0.id)\($0.disposition.rawValue)" }.joined()].joined(separator: "|")
        if let l = latest[item.id], l.softKey == softKey, Date().timeIntervalSince(l.checkedAt) < recheckAfter { return l.trail }
        if !pending.contains(item.id) {
            pending.insert(item.id)
            let inputs = Inputs(item: item, defaultBranch: project.defaultBranch, repoPath: project.repoPath, reports: reports, reviews: reviews,
                                findings: findings, judgments: judgments)
            let store = self.store
            Task.detached(priority: .userInitiated) {
                let (trail, fullKey) = RoundTrailCache.build(inputs, store: store)
                await MainActor.run {
                    let cache = RoundTrailCache.shared
                    cache.pending.remove(inputs.item.id)
                    let old = cache.latest[inputs.item.id]
                    cache.latest[inputs.item.id] = Latest(trail: trail, softKey: softKey, fullKey: fullKey, checkedAt: Date())
                    if old == nil || old?.fullKey != fullKey || old?.softKey != softKey { cache.onChange?() }
                }
            }
        }
        if let l = latest[item.id] { return l.trail }
        var t = RoundTrail(); t.loading = true
        return t
    }

    /// After a commit or a merge: the next ask reads git again, but the screen keeps the last trail until the new one is ready.
    func invalidate() { for k in latest.keys { latest[k]?.checkedAt = .distantPast } }

    nonisolated private static func build(_ i: Inputs, store: Store) -> (RoundTrail, String) {
        let item = i.item
        let wt = item.worktreePath.flatMap { FileManager.default.fileExists(atPath: $0) ? $0 : nil }
        let gitDir = wt ?? i.repoPath
        let head = wt.flatMap { GitInspector.headCommitCached(repoPath: $0, maxAge: 1) }
        let base = item.baseCommit ?? i.defaultBranch
        let reports = i.reports, reviews = i.reviews, findings = i.findings, judgments = i.judgments

        let key = [String(item.id), head ?? "-", base, String(item.subRound), String(reports.count), String(reviews.count), String(judgments.count),
                   findings.map { "\($0.id)\($0.disposition.rawValue)" }.joined()].joined(separator: "|")
        if let t = store.trail(key) { return (t, key) }

        let needLog = (0..<max(0, item.subRound)).contains { sub in
            !reports.contains { $0.subRound == sub && !$0.commit.isEmpty } && !reviews.contains { $0.subRound == sub && $0.commit != "-" }
        }
        let logHead = head ?? reports.last?.commit ?? "HEAD"
        let log = needLog ? RoundHistory.log(gitDir: gitDir, base: base, head: logHead) : []
        let spans = RoundHistory.spans(base: base, subRound: item.subRound, reports: reports, reviews: reviews, head: head, log: log)
        let lastEnd = spans.last?.to ?? head
        let ticketFiles = lastEnd.map { RoundHistory.ticketFiles(gitDir: gitDir, base: base, head: $0) } ?? []

        var rounds: [RoundTrailRound] = []
        var earlier: Set<String> = []
        for span in spans {
            let files = patch(gitDir: gitDir, span: span, files: ticketFiles, store: store).map { PatchFile.split($0) }
            let touched = files?.map(\.path)
            let asked = RoundHistory.pointsFor(round: span.subRound, reviews: reviews, findings: findings)
            let coderText = reports.last { $0.subRound == span.subRound }?.text
            let points = (asked?.points ?? []).map { f in
                RoundTrailRound.Point(finding: f, outcome: RoundHistory.outcome(of: f, judgment: judgments[f.id], coderText: coderText, touched: touched))
            }
            let review = reviews.last { $0.subRound == span.subRound }
            rounds.append(RoundTrailRound(span: span, files: files, earlierFiles: earlier, asked: asked?.review, points: points,
                                          review: review, findings: review.map { r in findings.filter { $0.reviewId == r.id } } ?? []))
            earlier.formUnion(touched ?? [])
        }
        let trail = RoundTrail(rounds: rounds)
        store.put(trail: trail, key)
        return (trail, key)
    }

    nonisolated private static func patch(gitDir: String, span: RoundHistory.Span, files: [String], store: Store) -> String? {
        guard let to = span.to else { return nil }
        let key = "\(gitDir)|\(span.from)|\(to)|\(span.firstRound)|\(files.joined(separator: ","))"
        if let p = store.patch(key) { return p }
        guard let p = RoundHistory.patch(gitDir: gitDir, span: span, files: files) else { return nil }
        store.put(patch: p, key)
        return p
    }
}

/// The status of an earlier review point: icon, colour, words, and who said so.
struct FollowUpBadge: View {
    @Environment(\.colorScheme) private var scheme
    let outcome: RoundHistory.Outcome?

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: icon).font(.system(size: 11, weight: .bold))
            Text(outcome?.status.label ?? "chưa rõ").font(.system(size: 11.5, weight: .semibold))
        }
        .foregroundColor(color)
        .padding(.horizontal, 7).padding(.vertical, 2)
        .background(Capsule().fill(color.opacity(0.13)))
        .help(outcome.map { $0.source.label } ?? "Chưa có ai chấm, vòng này chưa có diff")
    }

    private var icon: String {
        switch outcome?.status {
        case .fixed: return "checkmark.circle.fill"
        case .partial: return "circle.lefthalf.filled"
        case .notFixed: return "xmark.circle.fill"
        case .touched: return "pencil.circle"
        case .untouched: return "circle.dashed"
        case nil: return "questionmark.circle"
        }
    }

    private var color: Color {
        switch outcome?.status {
        case .fixed: return LiquidPalette.accentEmerald
        case .partial, .touched: return LiquidPalette.accentAmber
        case .notFixed: return LiquidPalette.accentCoral
        case .untouched, nil: return LiquidPalette.textMuted(scheme)
        }
    }
}
