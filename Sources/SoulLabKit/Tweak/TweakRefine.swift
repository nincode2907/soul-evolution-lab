import Foundation

/// «Tinh chỉnh»: going on with an applied quick change whose flag is still in the code, behind that same flag, instead of a new
/// request whose flag would sit inside it (turning the first off would silently hide the second, and cleanups would have an order).
public enum TweakRefine {
    /// States in which a request is still on its way: a refinement or a cleanup in them holds the change it works on.
    static let inFlight: Set<TweakState> = [.queued, .planning, .awaitingPlan, .working, .checking, .ready, .applying]

    /// The change a request belongs to: itself, or the one it refines.
    public static func root(of request: TweakRequest, in all: [TweakRequest]) -> TweakRequest? {
        guard let parent = request.refines else { return request }
        return all.first { $0.id == parent }
    }

    /// Refinements of a change, oldest first.
    public static func refinements(of id: Int, in all: [TweakRequest]) -> [TweakRequest] {
        all.filter { $0.refines == id }.sorted { $0.id < $1.id }
    }

    /// Why a change cannot be refined now (nil: it can). Refining needs the change applied, its flag still read by the code and on
    /// (off, the preview would show the old code), and no cleanup or other refinement of it on its way.
    public static func blocker(_ request: TweakRequest, in all: [TweakRequest], flagsInCode: [String: [String]],
                               isOn: (String) -> Bool) -> String? {
        guard let root = root(of: request, in: all) else { return "Không thấy thay đổi gốc #\(request.refines ?? request.id)." }
        guard root.state == .applied, root.lane == .quick, root.kind == .change, root.cleanupTargets.isEmpty else {
            return "Chỉ tinh chỉnh được thay đổi sửa nhanh đã áp dụng."
        }
        guard flagsInCode[root.flagId] != nil else { return "Cờ \(root.flagId) đã dọn: tạo yêu cầu mới." }
        guard isOn(root.flagId) else { return "Cờ \(root.flagId) đang tắt: bật lại rồi tinh chỉnh." }
        if let busy = all.first(where: { inFlight.contains($0.state) && ($0.refines == root.id || $0.cleanupTargets.contains(root.id)) }) {
            return busy.refines == root.id ? "Đang có tinh chỉnh #\(busy.id) của #\(root.id)." : "Đang dọn cờ của #\(root.id) (#\(busy.id))."
        }
        return nil
    }

    /// Flags read by the code of a region: its declaration and the sections it calls.
    public static func flags(in anchor: EditAnchor, repo: String) -> [String] {
        let source = (try? String(contentsOfFile: (repo as NSString).appendingPathComponent(anchor.repoRelativePath), encoding: .utf8)) ?? ""
        guard !source.isEmpty else { return [] }
        let main = TweakContext.snippet(source: source, path: anchor.repoRelativePath, line: anchor.line)
        let called = TweakContext.memberSnippets(source: source, path: anchor.repoRelativePath, line: anchor.line)
        return TweakFlags.ids(in: ([main] + called).map(\.code).joined(separator: "\n"))
    }

    /// Changes the owner could refine instead of asking anew in this region: the ones asked on the same region first, then the ones
    /// whose flagged code is in the region's code; newest first in each group. The whole window is too broad to say.
    public static func candidates(for anchor: EditAnchor, repo: String, all: [TweakRequest], flagsInCode: [String: [String]],
                                  isOn: (String) -> Bool, limit: Int = 3) -> [TweakRequest] {
        guard !anchor.isWholeWindow, !anchor.isSlot else { return [] }
        let inRegion = Set(flags(in: anchor, repo: repo))
        var sameRegion: [TweakRequest] = []
        var flagged: [TweakRequest] = []
        for r in all.reversed() where r.refines == nil && blocker(r, in: all, flagsInCode: flagsInCode, isOn: isOn) == nil {
            let family = [r] + refinements(of: r.id, in: all)
            if family.contains(where: { $0.items.contains { $0.anchor?.id == anchor.id } }) {
                sameRegion.append(r)
            } else if inRegion.contains(r.flagId) {
                flagged.append(r)
            }
        }
        return Array((sameRegion + flagged).prefix(limit))
    }
}
