import Foundation

public enum SoulMySQLClient {
    public static let defaultTokenCap = 400_000_000
    public static let defaultCallCap = 4_000

    public static func mysqlBinary() -> String? {
        let candidates = ["/opt/homebrew/bin/mysql", "/usr/local/bin/mysql", "/usr/bin/mysql"]
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    public static func loadBundle(paths: LabPaths, tokenCap: Int = defaultTokenCap, callCap: Int = defaultCallCap) -> SoulDBBundle {
        func failed(_ configured: Bool, _ message: String) -> SoulDBBundle {
            SoulDBBundle(configured: configured, connected: false, errorMessage: message, budget: nil, reliability: nil,
                         failedTurns: [], rejectedMemories: [], latestDiagnosis: nil)
        }
        guard FileManager.default.fileExists(atPath: paths.mysqlConfigURL.path) else {
            return failed(false, "Chưa có tài khoản chỉ đọc (\(paths.mysqlConfigURL.path)). Mở Cài đặt → “Tạo tài khoản chỉ đọc”.")
        }
        let conn: MySQLConnection
        do {
            conn = try MySQLConnection.open(paths: paths)
            _ = try queryTSV(conn, sql: "SELECT 1;")
        } catch {
            return failed(true, "Không kết nối được MySQL chỉ đọc: \(error.localizedDescription)")
        }

        let budget = fetchDailyBudget(conn: conn, tokenCap: tokenCap, callCap: callCap)
        let reliability = fetchReliability(conn: conn)
        let failedTurns = fetchFailedTurns(conn: conn)
        let rejectedMemories = fetchRejectedMemories(conn: conn)
        let diagnosis = fetchLatestDiagnosis(conn: conn)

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

    static func queryTSV(_ conn: MySQLConnection, sql: String) throws -> [[String]] {
        let out = try conn.run(sql: "SET SESSION TRANSACTION READ ONLY; \(sql)")
        return out
            .components(separatedBy: .newlines)
            .filter { !$0.isEmpty }
            .map { $0.components(separatedBy: "\t") }
    }

    private static func fetchDailyBudget(conn: MySQLConnection, tokenCap: Int, callCap: Int) -> DailyBudgetSnapshot? {
        let sql = """
        SELECT COALESCE(purpose, 'unknown'), COALESCE(model, 'unknown'), COUNT(*), COALESCE(SUM(total_tokens), 0)
        FROM model_usage
        WHERE DATE(CONVERT_TZ(created_at, '+00:00', '+07:00')) = DATE(CONVERT_TZ(UTC_TIMESTAMP(), '+00:00', '+07:00'))
        GROUP BY purpose, model
        ORDER BY SUM(total_tokens) DESC;
        """
        guard let rows = try? queryTSV(conn, sql: sql) else { return nil }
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

    private static func fetchReliability(conn: MySQLConnection) -> ReliabilitySnapshot? {
        let countSQL = """
        SELECT
            SUM(CASE WHEN status = 'completed' AND (error IS NULL OR error = '') THEN 1 ELSE 0 END),
            SUM(CASE WHEN status != 'completed' OR (error IS NOT NULL AND error != '') THEN 1 ELSE 0 END)
        FROM conversation_turns
        WHERE created_at >= UTC_TIMESTAMP() - INTERVAL 14 DAY;
        """
        guard let cRows = try? queryTSV(conn, sql: countSQL),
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
        let latValues = ((try? queryTSV(conn, sql: latSQL)) ?? [])
            .compactMap { $0.first.flatMap(Int.init) }
        let p50 = percentile(latValues, 0.50)
        let p95 = percentile(latValues, 0.95)

        let toolErrSQL = "SELECT COUNT(*) FROM tool_calls WHERE status != 'ok' AND status != 'proposed' AND created_at >= UTC_TIMESTAMP() - INTERVAL 24 HOUR;"
        let toolErr = ((try? queryTSV(conn, sql: toolErrSQL)) ?? []).first?.first.flatMap(Int.init) ?? 0

        let resErrSQL = "SELECT COUNT(*) FROM research_calls WHERE status != 'ok' AND created_at >= UTC_TIMESTAMP() - INTERVAL 24 HOUR;"
        let resErr = ((try? queryTSV(conn, sql: resErrSQL)) ?? []).first?.first.flatMap(Int.init) ?? 0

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

    private static func fetchFailedTurns(conn: MySQLConnection) -> [FailedTurnEvidence] {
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
        guard let rows = try? queryTSV(conn, sql: sql) else { return [] }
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

    /// Memory proposals the gate refused: `tool_calls` of `de_xuat_ky_uc` with status `rejected` (what the «Ký ức động» gate
    /// counts, e.g. «19/42 lần gọi bị từ chối»). The refusal reason is not stored; the proposal's topic and kind are.
    /// `memory_candidates` has no `status` column (checked on the real database 02/12/2026); candidates the owner refused
    /// carry `rejected_at` and are listed after the gate's refusals.
    private static func fetchRejectedMemories(conn: MySQLConnection) -> [MemoryCandidateRow] {
        let sql = """
        SELECT id, REPLACE(REPLACE(COALESCE(IF(JSON_VALID(args_json), JSON_UNQUOTE(JSON_EXTRACT(args_json, '$.topic')), NULL), ''), '\\t', ' '), '\\n', ' '),
               'rejected', CONCAT('cổng từ chối đề xuất · loại ', COALESCE(IF(JSON_VALID(args_json), JSON_UNQUOTE(JSON_EXTRACT(args_json, '$.kind')), NULL), '?')),
               COALESCE(created_at, '')
        FROM tool_calls
        WHERE tool = 'de_xuat_ky_uc' AND status = 'rejected'
        ORDER BY id DESC
        LIMIT 40;
        """
        var out: [MemoryCandidateRow] = ((try? queryTSV(conn, sql: sql)) ?? []).compactMap { r in
            guard r.count >= 5, let id = Int64(r[0]) else { return nil }
            return MemoryCandidateRow(id: id, topic: r[1], status: r[2], rejectionReason: r[3], createdAt: r[4])
        }
        let owner = """
        SELECT id, REPLACE(REPLACE(COALESCE(topic, ''), '\\t', ' '), '\\n', ' '), 'owner_rejected',
               REPLACE(REPLACE(LEFT(COALESCE(rejection_reason, 'sếp từ chối'), 200), '\\t', ' '), '\\n', ' '), COALESCE(rejected_at, '')
        FROM memory_candidates WHERE rejected_at IS NOT NULL ORDER BY id DESC LIMIT 20;
        """
        out += ((try? queryTSV(conn, sql: owner)) ?? []).compactMap { r in
            guard r.count >= 5, let id = Int64(r[0]) else { return nil }
            // Negative ids keep the owner's refusals apart from tool-call ids in the lab's đúng/oan reviews.
            return MemoryCandidateRow(id: -id, topic: r[1], status: r[2], rejectionReason: r[3], createdAt: r[4])
        }
        return out
    }

    private static func fetchLatestDiagnosis(conn: MySQLConnection) -> DiagnosisSnapshot? {
        let sql = """
        SELECT id, COALESCE(round, ''), COALESCE(created_at, ''),
               REPLACE(REPLACE(LEFT(COALESCE(summary, ''), 500), '\\t', ' '), '\\n', ' '),
               COALESCE(status, '')
        FROM evolution_entries
        WHERE kind = 'diagnosis'
        ORDER BY id DESC
        LIMIT 1;
        """
        guard let r = (try? queryTSV(conn, sql: sql))?.first, r.count >= 5, let id = Int64(r[0]) else {
            return nil
        }
        return DiagnosisSnapshot(id: id, round: r[1], createdAt: r[2], summary: r[3], status: r[4])
    }

    /// Seconds since the newest real turn in `conversation_turns` (created or finished), computed by MySQL itself so no timezone
    /// is guessed. Evaluation scripts run on an in-container SQLite, so every row here is a real turn of the owner (or a smoke
    /// check that rolls back and leaves none). Reads only `created_at` and `finished_at`, never text.
    /// Returns nil when there are no turns; throws when the read-only account is missing or the database is down.
    public static func secondsSinceLastOwnerTurn(paths: LabPaths) throws -> Int? {
        let conn = try MySQLConnection.open(paths: paths)
        let sql = "SELECT TIMESTAMPDIFF(SECOND, GREATEST(MAX(created_at), COALESCE(MAX(finished_at), MAX(created_at))), UTC_TIMESTAMP()) FROM conversation_turns;"
        let rows = try queryTSV(conn, sql: sql)
        guard let cell = rows.first?.first, cell != "NULL", let seconds = Int(cell) else { return nil }
        return max(0, seconds)
    }

    public static func percentile(_ sorted: [Int], _ p: Double) -> Int {
        guard !sorted.isEmpty else { return 0 }
        let idx = min(sorted.count - 1, max(0, Int(Double(sorted.count - 1) * p)))
        return sorted[idx]
    }
}
