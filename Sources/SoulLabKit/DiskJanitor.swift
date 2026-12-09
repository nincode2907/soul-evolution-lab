import Foundation

/// Gives back disk space the lab no longer needs: the preview build kept per «Sửa My Lab» request (~30 MB each)
/// and old AI job logs. Their costs and results are already in the database, so nothing on screen depends on them.
public enum DiskJanitor {
    public static let previewFileName = "SoulEvolutionLab-preview"
    public static let logRetentionDays = 30

    /// Only a request being worked on or waiting for the owner opens or photographs its preview build.
    /// «Hỏng» rebuilds on «Thử lại»; applied, dropped, rolled back or ticketed never open it again.
    public static func needsPreview(_ state: TweakState) -> Bool {
        state == .ready || state.isActive
    }

    /// Deletes the preview build of every request that no longer needs one. Returns the bytes freed.
    @discardableResult
    public static func prunePreviews(store: TweakStore, requests: [TweakRequest]) -> Int64 {
        requests.filter { !needsPreview($0.state) }.reduce(0) { freed, r in
            freed + remove(store.dir.appendingPathComponent("t\(r.id)", isDirectory: true).appendingPathComponent(previewFileName))
        }
    }

    /// Deletes `.log` files in `logsDir` not written for `days` days. Returns the bytes freed.
    @discardableResult
    public static func pruneLogs(logsDir: URL, olderThan days: Int = logRetentionDays, now: Date = Date()) -> Int64 {
        let cutoff = now.addingTimeInterval(-Double(days) * 86_400)
        let keys: [URLResourceKey] = [.contentModificationDateKey, .isRegularFileKey]
        let files = (try? FileManager.default.contentsOfDirectory(at: logsDir, includingPropertiesForKeys: keys)) ?? []
        return files.reduce(0) { freed, url in
            guard url.pathExtension == "log",
                  let values = try? url.resourceValues(forKeys: Set(keys)), values.isRegularFile == true,
                  let modified = values.contentModificationDate, modified < cutoff else { return freed }
            return freed + remove(url)
        }
    }

    private static func remove(_ url: URL) -> Int64 {
        guard let size = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? Int64,
              (try? FileManager.default.removeItem(at: url)) != nil else { return 0 }
        return size
    }
}
