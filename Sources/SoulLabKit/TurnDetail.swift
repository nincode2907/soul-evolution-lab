import Foundation

// MARK: - «Xem đủ»: everything the database knows about one real turn

public struct TurnModelCall: Equatable, Sendable, Identifiable {
    public let id: Int
    public let purpose: String
    public let model: String
    public let effort: String
    public let promptTokens: Int
    public let cachedTokens: Int
    public let completionTokens: Int
    public let latencyMs: Int
    public let cost: Double
    public let status: String
    public let error: String
}

public struct TurnToolCall: Equatable, Sendable, Identifiable {
    public let id: Int
    public let round: Int
    public let tool: String
    public let status: String
    public let error: String
    public let latencyMs: Int
    public let records: Int
    /// The arguments in one line (`topic`, `query`, … when they are there; the raw JSON otherwise).
    public let args: String
}

public struct TurnResearch: Equatable, Sendable, Identifiable {
    public let id: Int
    public let driver: String
    public let query: String
    public let why: String
    public let status: String
    public let error: String
    public let latencyMs: Int
    public let sources: Int
    public let answer: String
}

public struct ContextTurn: Equatable, Sendable, Identifiable {
    public let id: Int64
    public let createdAt: Date?
    public let input: String
    public let output: String
}

public struct TurnDetail: Equatable, Sendable {
    public let id: Int64
    public let conversationId: Int64
    public let createdAt: Date?
    public let finishedAt: Date?
    public let status: String
    public let error: String
    public let provider: String
    public let model: String
    public let elapsedMs: Int
    public let input: String
    public let output: String
    /// `fast` / `deep` …: which way Soul answered. Empty when the account cannot read the column.
    public let path: String
    /// Step → milliseconds, from the `timings` JSON.
    public let timings: [(step: String, ms: Int)]
    public let modelCalls: [TurnModelCall]
    public let tools: [TurnToolCall]
    public let research: [TurnResearch]
    public let before: [ContextTurn]
    public let after: [ContextTurn]

    public static func == (a: TurnDetail, b: TurnDetail) -> Bool { a.id == b.id && a.output == b.output && a.tools == b.tools }

    public var totalCost: Double { modelCalls.reduce(0) { $0 + $1.cost } }

    /// Flattens a `timings` JSON object (nested objects become `a.b`) into step → ms, keeping numbers only, in key order.
    public static func parseTimings(_ json: String) -> [(step: String, ms: Int)] {
        guard let data = json.data(using: .utf8), let obj = try? JSONSerialization.jsonObject(with: data) else { return [] }
        var out: [(String, Int)] = []
        func walk(_ v: Any, _ prefix: String) {
            if let d = v as? [String: Any] {
                for k in d.keys.sorted() { walk(d[k]!, prefix.isEmpty ? k : "\(prefix).\(k)") }
            } else if let n = v as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() {
                out.append((prefix, n.intValue))
            }
        }
        walk(obj, "")
        return out
    }

    /// `{"topic": "…", "query": "…"}` → «topic: … · query: …»; anything else → the JSON as is, cut.
    public static func argsLine(_ json: String) -> String {
        guard let data = json.data(using: .utf8), let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return String(json.prefix(300))
        }
        let keys = ["action", "topic", "query", "q", "text", "title", "kind", "format", "location", "body"]
        let parts = keys.compactMap { k -> String? in
            guard let v = obj[k] else { return nil }
            let s = (v as? String) ?? "\(v)"
            return s.isEmpty ? nil : "\(k): \(s.count > 160 ? String(s.prefix(160)) + "…" : s)"
        }
        return parts.isEmpty ? String(json.prefix(300)) : parts.joined(separator: " · ")
    }
}

public extension SoulMySQLClient {
    /// One turn with its model calls, tools, web research and the turns around it in the same conversation.
    /// `path` and `timings` need the 02/12 grant; without it the turn is still shown, without them.
    static func turnDetail(paths: LabPaths, turnId: Int64) throws -> TurnDetail {
        let conn = try MySQLConnection.open(paths: paths)
        let utc = DateFormatter()
        utc.timeZone = TimeZone(identifier: "UTC")
        utc.locale = Locale(identifier: "en_US_POSIX")
        utc.dateFormat = "yyyy-MM-dd HH:mm:ss"
        func b64(_ s: String) -> String { Data(base64Encoded: s).flatMap { String(data: $0, encoding: .utf8) } ?? "" }
        func enc(_ col: String, _ n: Int = 20000) -> String { "REPLACE(TO_BASE64(LEFT(COALESCE(\(col), ''), \(n))), '\\n', '')" }
        func date(_ col: String) -> String { "COALESCE(DATE_FORMAT(\(col), '%Y-%m-%d %H:%i:%s'), '')" }

        let base = "id, COALESCE(conversation_id, 0), \(date("created_at")), \(date("finished_at")), COALESCE(status, ''), \(enc("error", 500)), COALESCE(provider, ''), COALESCE(model, ''), COALESCE(elapsed_ms, 0), \(enc("input")), \(enc("output"))"
        var row: [String]
        var hasExtra = true
        do {
            row = try queryTSV(conn, sql: "SELECT \(base), COALESCE(path, ''), \(enc("CAST(timings AS CHAR)", 4000)) FROM conversation_turns WHERE id = \(turnId);").first ?? []
        } catch {
            hasExtra = false
            row = try queryTSV(conn, sql: "SELECT \(base) FROM conversation_turns WHERE id = \(turnId);").first ?? []
        }
        guard row.count >= 11 else { throw SoulDBError("Không thấy lượt \(turnId).") }
        let conversation = Int64(row[1]) ?? 0

        let models = ((try? queryTSV(conn, sql: """
        SELECT id, COALESCE(purpose, ''), COALESCE(model, ''), COALESCE(reasoning_effort, ''), COALESCE(prompt_tokens, 0), COALESCE(cached_prompt_tokens, 0),
               COALESCE(completion_tokens, 0), COALESCE(latency_ms, 0), COALESCE(cost, 0), COALESCE(status, ''), \(enc("error", 300))
        FROM model_usage WHERE conversation_turn_id = \(turnId) ORDER BY id;
        """)) ?? []).compactMap { r -> TurnModelCall? in
            guard r.count >= 11 else { return nil }
            return TurnModelCall(id: Int(r[0]) ?? 0, purpose: r[1], model: r[2], effort: r[3], promptTokens: Int(r[4]) ?? 0, cachedTokens: Int(r[5]) ?? 0,
                                 completionTokens: Int(r[6]) ?? 0, latencyMs: Int(r[7]) ?? 0, cost: Double(r[8]) ?? 0, status: r[9], error: b64(r[10]))
        }
        let tools = ((try? queryTSV(conn, sql: """
        SELECT id, COALESCE(round, 0), tool, COALESCE(status, ''), COALESCE(error, ''), COALESCE(latency_ms, 0), COALESCE(records, 0), \(enc("args_json", 2000))
        FROM tool_calls WHERE conversation_turn_id = \(turnId) ORDER BY id;
        """)) ?? []).compactMap { r -> TurnToolCall? in
            guard r.count >= 8 else { return nil }
            return TurnToolCall(id: Int(r[0]) ?? 0, round: Int(r[1]) ?? 0, tool: r[2], status: r[3], error: r[4], latencyMs: Int(r[5]) ?? 0,
                                records: Int(r[6]) ?? 0, args: TurnDetail.argsLine(b64(r[7])))
        }
        let research = ((try? queryTSV(conn, sql: """
        SELECT id, COALESCE(driver, ''), \(enc("`query`", 600)), \(enc("why", 600)), COALESCE(status, ''), \(enc("error", 300)), COALESCE(latency_ms, 0),
               COALESCE(source_count, 0), \(enc("answer", 1500))
        FROM research_calls WHERE conversation_turn_id = \(turnId) ORDER BY id;
        """)) ?? []).compactMap { r -> TurnResearch? in
            guard r.count >= 9 else { return nil }
            return TurnResearch(id: Int(r[0]) ?? 0, driver: r[1], query: b64(r[2]), why: b64(r[3]), status: r[4], error: b64(r[5]),
                                latencyMs: Int(r[6]) ?? 0, sources: Int(r[7]) ?? 0, answer: b64(r[8]))
        }
        func context(_ whereSQL: String) -> [ContextTurn] {
            ((try? queryTSV(conn, sql: "SELECT id, \(date("created_at")), \(enc("input", 2000)), \(enc("output", 2000)) FROM conversation_turns WHERE \(whereSQL);")) ?? [])
                .compactMap { r in
                    guard r.count >= 4, let id = Int64(r[0]) else { return nil }
                    return ContextTurn(id: id, createdAt: utc.date(from: r[1]), input: b64(r[2]), output: b64(r[3]))
                }
        }
        let before = conversation > 0 ? Array(context("conversation_id = \(conversation) AND id < \(turnId) ORDER BY id DESC LIMIT 2").reversed()) : []
        let after = conversation > 0 ? context("conversation_id = \(conversation) AND id > \(turnId) ORDER BY id ASC LIMIT 1") : []

        return TurnDetail(
            id: turnId, conversationId: conversation, createdAt: utc.date(from: row[2]), finishedAt: utc.date(from: row[3]),
            status: row[4], error: b64(row[5]), provider: row[6], model: row[7], elapsedMs: Int(row[8]) ?? 0,
            input: b64(row[9]), output: b64(row[10]),
            path: hasExtra && row.count > 11 ? row[11] : "",
            timings: hasExtra && row.count > 12 ? TurnDetail.parseTimings(b64(row[12])) : [],
            modelCalls: models, tools: tools, research: research, before: before, after: after
        )
    }
}
