import Foundation

extension ImprovementEngine {
    /// After the verify commands: when the worktree can run a preview, the lab takes its own screenshots of the screens the
    /// project lists, so the owner and the reviewer see the UI without trusting the coder's «đã xem». Never blocks the card:
    /// a preview that does not start is written as such, and the problems the pages showed are listed for the owner.
    func captureShots(project: Project, item: ImprovementItem, worktreePath: String, round: Int,
                      onStep: ((String) -> Void)? = nil) -> String? {
        guard LabShot.isAvailable(repo: worktreePath), let ports = LabShot.ports(projectId: project.id) else { return nil }
        onStep?("Đang dựng bản xem thử và chụp màn hình")
        let dir = LabShot.roundDir(paths, itemId: item.id, round: round)
        do {
            let (manifest, out) = try LabShot.run(paths: paths, worktree: worktreePath, ports: ports, outDir: dir)
            guard let manifest else {
                let tail = (out.stderr + "\n" + out.stdout).split(separator: "\n").suffix(3).joined(separator: " ⏎ ")
                return "chụp màn: không chạy được\(out.timedOut ? " (quá giờ)" : "") (exit \(out.exitCode)) \(tail)"
            }
            return "chụp màn: \(manifest.line) → \(dir.path)"
        } catch {
            return "chụp màn: không chạy được (\(error.localizedDescription))"
        }
    }
}
