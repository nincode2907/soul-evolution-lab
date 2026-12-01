import Foundation

public enum SoulMySQLClient {
    public static let defaultTokenCap = 400_000_000
    public static let defaultCallCap = 4_000

    public static func mysqlBinary() -> String? {
        let candidates = ["/opt/homebrew/bin/mysql", "/usr/local/bin/mysql", "/usr/bin/mysql"]
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    public static func loadBundle(paths: LabPaths, tokenCap: Int = defaultTokenCap, callCap: Int = defaultCallCap) -> SoulDBBundle {
        let cnf = paths.mysqlConfigURL
        guard FileManager.default.fileExists(atPath: cnf.path) else {
            return SoulDBBundle(
                configured: false,
                connected: false,
                errorMessage: "Chưa có file cấu hình kết nối chỉ đọc tại \(cnf.path)",
                budget: nil,
                reliability: nil,
                failedTurns: [],
                rejectedMemories: [],
                latestDiagnosis: nil
            )
        }
        guard let mysql = mysqlBinary() else {
            return SoulDBBundle(
                configured: true,
                connected: false,
                errorMessage: "Không tìm thấy lệnh `mysql` trên máy (/opt/homebrew/bin/mysql).",
                budget: nil,
                reliability: nil,
                failedTurns: [],
                rejectedMemories: [],
                latestDiagnosis: nil
            )
        }

        // Ping read-only session first
        do {
            _ = try queryTSV(mysql: mysql, cnfPath: cnf.path, sql: "SELECT 1;")
        } catch {
            return SoulDBBundle(
                configured: true,
                connected: false,
                errorMessage: "Không kết nối được MySQL chỉ đọc: \(error.localizedDescription)",
                budget: nil,
                reliability: nil,
                failedTurns: [],
                rejectedMemories: [],
                latestDiagnosis: nil
            )
        }

        let budget = fetchDailyBudget(mysql: mysql, cnfPath: cnf.path, tokenCap: tokenCap, callCap: callCap)
        let reliability = fetchReliability(mysql: mysql, cnfPath: cnf.path)
        let failedTurns = fetchFailedTurns(mysql: mysql, cnfPath: cnf.path)
        let rejectedMemories = fetchRejectedMemories(mysql: mysql, cnfPath: cnf.path)
        let diagnosis = fetchLatestDiagnosis(mysql: mysql, cnfPath: cnf.path)

        return SoulDBBundle(
            configured: true,
            connected: true,
            errorMessage: nil,
            budget: budget,
            reliability: reliability,
            failedTurns: failedTurns,
            rejectedMemories: rejectedMemories,
            latestDiagnosis: diagnosis
        )
    }

    private static func queryTSV(mysql: String, cnfPath: String, sql: String) throws -> [[String]] {
        let guardedSQL = "SET SESSION TRANSACTION READ ONLY; \(sql)"
        let out = try ProcessRunner.run(
            executable: mysql,
            arguments: ["--defaults-extra-file=\(cnfPath)", "--batch", "--raw", "--skip-column-names", "-e", guardedSQL],
            timeoutSeconds: 15
        )
        guard out.exitCode == 0 else {
            throw NSError(domain: "SoulMySQLClient", code: Int(out.exitCode), userInfo: [NSLocalizedDescriptionKey: out.stderr.trimmingCharacters(in: .whitespacesAndNewlines)])
        }
        return out.stdout
            .components(separatedBy: .newlines)
            .filter { !$0.isEmpty }
            .map { $0.components(separatedBy: "\t") }
    }

    private static func fetchDailyBudget(mysql: String, cnfPath: String, tokenCap: Int, callCap: Int) -> DailyBudgetSnapshot? {
        let sql = """
        SELECT COALESCE(purpose, 'unknown'), COALESCE(model, 'unknown'), COUNT(*), COALESCE(SUM(total_tokens), 0)
        FROM model_usage
        WHERE DATE(CONVERT_TZ(created_at, '+00:00', '+07:00')) = DATE(CONVERT_TZ(UTC_TIMESTAMP(), '+00:00', '+07:00'))
        GROUP BY purpose, model
        ORDER BY SUM(total_tokens) DESC;
        """
        guard let rows = try? queryTSV(mysql: mysql, cnfPath: cnfPath, sql: sql) else { return nil }
        var totalTokens = 0
        var totalCalls = 0
        var byPurpose: [PurposeUsage] = []
        for r in rows where r.count >= 4 {
            let calls = Int(r[2]) ?? 0
            let tokens = Int(r[3]) ?? 0
            totalCalls += calls
            totalTokens += tokens
            byPurpose.append(PurposeUsage(purpose: r[0], model: r[1], calls: calls, totalTokens: tokens))
        }
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd"
        return DailyBudgetSnapshot(
            day: df.string(from: Date()),
            totalTokens: totalTokens,
            totalCalls: totalCalls,
            tokenCap: tokenCap,
            callCap: callCap,
            byPurpose: byPurpose
        )
    }

    private static func fetchReliability(mysql: String, cnfPath: String) -> ReliabilitySnapshot? {
        let countSQL = """
        SELECT
            SUM(CASE WHEN status = 'completed' AND (error IS NULL OR error = '') THEN 1 ELSE 0 END),
            SUM(CASE WHEN status != 'completed' OR (error IS NOT NULL AND error != '') THEN 1 ELSE 0 END)
        FROM conversation_turns
        WHERE created_at >= UTC_TIMESTAMP() - INTERVAL 14 DAY;
        """
        guard let cRows = try? queryTSV(mysql: mysql, cnfPath: cnfPath, sql: countSQL),
              let first = cRows.first, first.count >= 2 else { return nil }
        let completed = Int(first[0]) ?? 0
        let failed = Int(first[1]) ?? 0
        let total = completed + failed
        let rate = total > 0 ? (Double(completed) / Double(total)) * 100.0 : 100.0

        let latSQL = """
        SELECT elapsed_ms
        FROM conversation_turns
        WHERE status = 'completed' AND elapsed_ms IS NOT NULL AND created_at >= UTC_TIMESTAMP() - INTERVAL 14 DAY
        ORDER BY elapsed_ms ASC;
        """
        let latValues = ((try? queryTSV(mysql: mysql, cnfPath: cnfPath, sql: latSQL)) ?? [])
            .compactMap { $0.first.flatMap(Int.init) }
        let p50 = percentile(latValues, 0.50)
        let p95 = percentile(latValues, 0.95)

        let toolErrSQL = "SELECT COUNT(*) FROM tool_calls WHERE status != 'ok' AND status != 'proposed' AND created_at >= UTC_TIMESTAMP() - INTERVAL 24 HOUR;"
        let toolErr = ((try? queryTSV(mysql: mysql, cnfPath: cnfPath, sql: toolErrSQL)) ?? []).first?.first.flatMap(Int.init) ?? 0

        let resErrSQL = "SELECT COUNT(*) FROM research_calls WHERE status != 'ok' AND created_at >= UTC_TIMESTAMP() - INTERVAL 24 HOUR;"
        let resErr = ((try? queryTSV(mysql: mysql, cnfPath: cnfPath, sql: resErrSQL)) ?? []).first?.first.flatMap(Int.init) ?? 0

        return ReliabilitySnapshot(
            days: 14,
            completedTurns: completed,
            failedTurns: failed,
            successRate: rate,
            p50Ms: p50,
            p95Ms: p95,
            toolErrors24h: toolErr,
            researchErrors24h: resErr
        )
    }

    private static func fetchFailedTurns(mysql: String, cnfPath: String) -> [FailedTurnEvidence] {
        // Strictly excludes `context` column (Q16, L7).
        let sql = """
        SELECT id, COALESCE(created_at, ''), COALESCE(status, ''), COALESCE(error, ''), COALESCE(model, ''),
               COALESCE(elapsed_ms, 0),
               REPLACE(REPLACE(LEFT(COALESCE(input, ''), 400), '\\t', ' '), '\\n', ' '),
               REPLACE(REPLACE(LEFT(COALESCE(output, ''), 400), '\\t', ' '), '\\n', ' ')
        FROM conversation_turns
        WHERE status != 'completed' OR (error IS NOT NULL AND error != '')
        ORDER BY id DESC
        LIMIT 30;
        """
        guard let rows = try? queryTSV(mysql: mysql, cnfPath: cnfPath, sql: sql) else { return [] }
        return rows.compactMap { r in
            guard r.count >= 8, let id = Int64(r[0]) else { return nil }
            return FailedTurnEvidence(
                id: id,
                createdAt: r[1],
                status: r[2],
                error: r[3],
                model: r[4],
                elapsedMs: Int(r[5]) ?? 0,
                input: r[6],
                output: r[7]
            )
        }
    }

    private static func fetchRejectedMemories(mysql: String, cnfPath: String) -> [MemoryCandidateRow] {
        let sql = """
        SELECT id, REPLACE(REPLACE(COALESCE(topic, ''), '\\t', ' '), '\\n', ' '),
               COALESCE(status, ''),
               REPLACE(REPLACE(COALESCE(rejection_reason, ''), '\\t', ' '), '\\n', ' '),
               COALESCE(created_at, '')
        FROM memory_candidates
        WHERE status = 'rejected' OR rejection_reason IS NOT NULL
        ORDER BY id DESC
        LIMIT 40;
        """
        guard let rows = try? queryTSV(mysql: mysql, cnfPath: cnfPath, sql: sql) else { return [] }
        return rows.compactMap { r in
            guard r.count >= 5, let id = Int64(r[0]) else { return nil }
            return MemoryCandidateRow(id: id, topic: r[1], status: r[2], rejectionReason: r[3], createdAt: r[4])
        }
    }

    private static func fetchLatestDiagnosis(mysql: String, cnfPath: String) -> DiagnosisSnapshot? {
        let sql = """
        SELECT id, COALESCE(round, ''), COALESCE(created_at, ''),
               REPLACE(REPLACE(LEFT(COALESCE(summary, ''), 500), '\\t', ' '), '\\n', ' '),
               COALESCE(status, '')
        FROM evolution_entries
        WHERE kind = 'diagnosis'
        ORDER BY id DESC
        LIMIT 1;
        """
        guard let r = (try? queryTSV(mysql: mysql, cnfPath: cnfPath, sql: sql))?.first, r.count >= 5, let id = Int64(r[0]) else {
            return nil
        }
        return DiagnosisSnapshot(id: id, round: r[1], createdAt: r[2], summary: r[3], status: r[4])
    }

    /// Seconds since the newest real turn in `conversation_turns` (created or finished), computed by MySQL itself so no timezone
    /// is guessed. Evaluation scripts run on an in-container SQLite, so every row here is a real turn of the owner (or a smoke
    /// check that rolls back and leaves none). Reads only `created_at` and `finished_at`, never text.
    /// Returns nil when there are no turns; throws when the read-only account is missing or the database is down.
    public static func secondsSinceLastOwnerTurn(paths: LabPaths) throws -> Int? {
        let cnf = paths.mysqlConfigURL
        guard FileManager.default.fileExists(atPath: cnf.path) else {
            throw NSError(domain: "SoulMySQLClient", code: 1, userInfo: [NSLocalizedDescriptionKey: "Chưa có tài khoản chỉ đọc (\(cnf.path))."])
        }
        guard let mysql = mysqlBinary() else {
            throw NSError(domain: "SoulMySQLClient", code: 2, userInfo: [NSLocalizedDescriptionKey: "Không tìm thấy lệnh `mysql`."])
        }
        let sql = "SELECT TIMESTAMPDIFF(SECOND, GREATEST(MAX(created_at), COALESCE(MAX(finished_at), MAX(created_at))), UTC_TIMESTAMP()) FROM conversation_turns;"
        let rows = try queryTSV(mysql: mysql, cnfPath: cnf.path, sql: sql)
        guard let cell = rows.first?.first, cell != "NULL", let seconds = Int(cell) else { return nil }
        return max(0, seconds)
    }

    public static func percentile(_ sorted: [Int], _ p: Double) -> Int {
        guard !sorted.isEmpty else { return 0 }
        let idx = min(sorted.count - 1, max(0, Int(Double(sorted.count - 1) * p)))
        return sorted[idx]
    }
}
