import Foundation

/// The newest crash report of the app since a date, cut to what a model needs.
public enum CrashReports {
    public struct Report: Sendable { public var headline: String; public var excerpt: String }

    public static func latest(process: String, since: Date) -> Report? {
        let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/DiagnosticReports")
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: dir.path) else { return nil }
        let candidates = names.filter { $0.hasPrefix(process) && ($0.hasSuffix(".ips") || $0.hasSuffix(".crash")) }
            .map { dir.appendingPathComponent($0) }
            .compactMap { url -> (URL, Date)? in
                guard let d = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate, d > since else { return nil }
                return (url, d)
            }
            .sorted { $0.1 > $1.1 }
        guard let url = candidates.first?.0, let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        return summarize(text)
    }

    /// `.ips` = one JSON header line + one JSON body: exception, reason and the frames of the crashed thread.
    public static func summarize(_ text: String) -> Report {
        guard let nl = text.firstIndex(of: "\n"),
              let body = try? JSONSerialization.jsonObject(with: Data(text[text.index(after: nl)...].utf8)) as? [String: Any] else {
            return Report(headline: "báo cáo lỗi", excerpt: String(text.prefix(6000)))
        }
        var lines: [String] = []
        var headline = "báo cáo lỗi"
        if let ex = body["exception"] as? [String: Any] {
            let type = ex["type"] as? String ?? ""
            let signal = ex["signal"] as? String ?? ""
            headline = [type, signal].filter { !$0.isEmpty }.joined(separator: " ")
            lines.append("Exception: \(headline) \(ex["subtype"] as? String ?? "")")
        }
        if let term = body["termination"] as? [String: Any], let ind = term["indicator"] as? String { lines.append("Termination: \(ind)") }
        if let asi = body["asi"] as? [String: Any] { lines.append("Thông điệp: \(asi)") }
        let images = (body["usedImages"] as? [[String: Any]]) ?? []
        if let idx = body["faultingThread"] as? Int, let threads = body["threads"] as? [[String: Any]], idx < threads.count,
           let frames = threads[idx]["frames"] as? [[String: Any]] {
            lines.append("Luồng bị lỗi \(idx):")
            for (n, f) in frames.prefix(40).enumerated() {
                let image = (f["imageIndex"] as? Int).flatMap { $0 < images.count ? images[$0]["name"] as? String : nil } ?? "?"
                var s = "\(n) \(image) \(f["symbol"] as? String ?? "")"
                if let file = f["sourceFile"] as? String { s += " (\(file):\(f["sourceLine"] as? Int ?? 0))" }
                lines.append(s)
            }
        }
        return Report(headline: headline, excerpt: lines.joined(separator: "\n"))
    }
}
