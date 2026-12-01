import Foundation

/// «Owner first» (new rule 21/11/2026): evaluation load made the owner's real chat fail, so no measurement starts unless
/// there has been no real owner turn for `requiredIdleSeconds`.
public enum OwnerActivity: Equatable, Sendable {
    /// Quiet long enough. `sinceSeconds` is nil when the database holds no turn at all.
    case idle(sinceSeconds: Int?)
    /// A turn is too recent: wait `waitSeconds` more.
    case busy(waitSeconds: Int)
    /// The read-only database cannot be read. Never treated as idle.
    case unknown(reason: String)
}

public protocol OwnerActivityProbe: Sendable {
    /// Seconds since the last real owner turn; nil when none exists. Throws when the answer cannot be read.
    func secondsSinceLastOwnerTurn() throws -> Int?
}

public struct MySQLOwnerActivityProbe: OwnerActivityProbe {
    public let paths: LabPaths
    public init(paths: LabPaths) { self.paths = paths }
    public func secondsSinceLastOwnerTurn() throws -> Int? {
        try SoulMySQLClient.secondsSinceLastOwnerTurn(paths: paths)
    }
}

public enum OwnerFirst {
    public static func evaluate(probe: OwnerActivityProbe, requiredIdleSeconds: Int) -> OwnerActivity {
        do {
            guard let since = try probe.secondsSinceLastOwnerTurn() else { return .idle(sinceSeconds: nil) }
            return since >= requiredIdleSeconds ? .idle(sinceSeconds: since) : .busy(waitSeconds: requiredIdleSeconds - since)
        } catch {
            return .unknown(reason: error.localizedDescription)
        }
    }
}

/// The machine-wide measurement slot: `scripts/eval/eval-lock.sh` makes a directory `<main repo>/storage/app/private/eval/.eval-lock`
/// holding the pid of the script that owns it. The lab only READS it, so it can show «đang chờ lượt» before it starts a chunk.
public enum EvalQueue {
    public static func lockPath(repoPath: String) -> String {
        // The lock sits in the main repo, shared by every worktree; the project path is that main repo.
        (repoPath as NSString).appendingPathComponent("storage/app/private/eval/.eval-lock")
    }

    /// True when another measurement owns the slot (its pid is alive). An orphan lock (dead pid) does not count: the next script removes it.
    public static func isBusy(repoPath: String) -> Bool {
        let lock = lockPath(repoPath: repoPath)
        guard FileManager.default.fileExists(atPath: lock) else { return false }
        guard let pidText = try? String(contentsOfFile: (lock as NSString).appendingPathComponent("pid"), encoding: .utf8),
              let pid = Int32(pidText.trimmingCharacters(in: .whitespacesAndNewlines)) else { return true }
        return kill(pid, 0) == 0 || errno == EPERM
    }
}
