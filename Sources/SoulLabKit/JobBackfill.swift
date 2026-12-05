import Foundation

/// Rebuilds the records of AI calls that belong to no ticket (project profile, commit proposals, «Sửa My Lab»…) and were made while the
/// `job` table refused them. Their logs are still in `~/.soul-lab/logs` (`job-<project>-item0-<role>-<time>.log`); a claude log holds its
/// own answer, tokens and duration, so the cost can be read back. Runs once.
public enum JobBackfill {
    static let flagKey = "jobs_without_ticket_recovered_v1"

    struct Name { var project: String; var role: String; var time: TimeInterval }

    static func parseName(_ file: String) -> Name? {
        guard let re = try? NSRegularExpression(pattern: #"^job-(.+)-item0-([a-z]+)-(\d+)\.log$"#),
              let m = re.firstMatch(in: file, range: NSRange(location: 0, length: (file as NSString).length)), m.numberOfRanges == 4 else { return nil }
        let ns = file as NSString
        return Name(project: ns.substring(with: m.range(at: 1)), role: ns.substring(with: m.range(at: 2)),
                    time: TimeInterval(ns.substring(with: m.range(at: 3))) ?? 0)
    }

    struct Recovered { var model: String; var cwd: String; var usage: TokenUsage; var cost: Double; var durationMs: Int; var succeeded: Bool }

    /// A claude stream log read back; nil for a log of another CLI, or one that never reached its result (killed: nothing to read).
    static func read(_ raw: String, prices: PriceBook) -> Recovered? {
        var model = "", cwd = ""
        var resultLine: [String: Any]?
        for line in raw.split(whereSeparator: \.isNewline) where line.first == "{" {
            let isInit = line.contains("\"subtype\":\"init\""), isResult = line.contains("\"type\":\"result\"")
            guard isInit || isResult, let obj = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any] else { continue }
            if isInit, model.isEmpty { model = obj["model"] as? String ?? ""; cwd = obj["cwd"] as? String ?? "" }
            if isResult, obj["type"] as? String == "result" { resultLine = obj }
        }
        guard !model.isEmpty, let result = resultLine else { return nil }
        let parsed = WorkerAdapter.parseOutput(provider: .claude, stdout: raw)
        let cost = prices.cost(model: model, usage: parsed.usage) ?? (result["total_cost_usd"] as? Double) ?? 0
        return Recovered(model: model, cwd: cwd, usage: parsed.usage, cost: cost, durationMs: result["duration_ms"] as? Int ?? 0, succeeded: parsed.succeeded)
    }

    /// Adds a `job` row for every such log that has none. Returns how many were added. Does nothing the second time.
    @discardableResult
    public static func recoverTicketlessJobs(db: LabDatabase, paths: LabPaths) -> Int {
        guard db.getSetting(key: flagKey) == nil else { return 0 }
        let projects = Set(((try? db.listProjects()) ?? []).map(\.id))
        let known = Set(((try? db.listJobs(projectId: nil, limit: 1_000_000)) ?? []).map(\.logPath))
        let prices = PriceBook.load(paths: paths)
        let formatter = ISO8601DateFormatter()
        let files = ((try? FileManager.default.contentsOfDirectory(at: paths.logsDir, includingPropertiesForKeys: nil)) ?? [])
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        var added = 0
        for url in files {
            guard let name = parseName(url.lastPathComponent), projects.contains(name.project), !known.contains(url.path),
                  let attrs = try? FileManager.default.attributesOfItem(atPath: url.path), (attrs[.size] as? Int ?? 0) < 40_000_000,
                  let raw = try? String(contentsOf: url, encoding: .utf8), let r = read(raw, prices: prices) else { continue }
            let start = Date(timeIntervalSince1970: name.time)
            let ok = (try? db.recordJob(
                projectId: name.project, itemId: 0, kind: name.role, state: r.succeeded ? "succeeded" : "failed", provider: "claude",
                model: r.model, effort: nil, cwd: r.cwd, logPath: url.path, exitCode: r.succeeded ? 0 : 1, tokensIn: r.usage.input,
                tokensOut: r.usage.output, durationMs: r.durationMs, tokensCached: r.usage.cached, costUSD: r.cost,
                startedAt: formatter.string(from: start), endedAt: formatter.string(from: start.addingTimeInterval(Double(r.durationMs) / 1000)))) != nil
            if ok { added += 1 }
        }
        try? db.setSetting(key: flagKey, value: "\(added)")
        return added
    }
}
