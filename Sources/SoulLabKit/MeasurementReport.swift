import Foundation

// MARK: - Report after a measurement: was it measured right, against the threshold and the last time, why cases failed, what next

public struct MeasurementReportRecord: Codable, Equatable, Sendable {
    public let provider: String
    public let model: String
    public let createdAt: String
    public let text: String
    public let proposals: [UsageProposal]
    public let costUSD: Double

    public init(provider: String, model: String, createdAt: String, text: String, proposals: [UsageProposal], costUSD: Double) {
        self.provider = provider; self.model = model; self.createdAt = createdAt; self.text = text; self.proposals = proposals; self.costUSD = costUSD
    }

    public var commentary: String { UsageReview.commentary(text) }
}

/// A failed or unmeasured task of a run, with what Soul answered (eval data: synthetic owner, never real chats).
public struct FailingCase: Equatable, Sendable {
    public let id: String
    public let outcome: String
    public let ability: String
    public let notes: [String]
    public let turns: [AnswerTurn]
}

public enum MeasurementReport {
    public static let recordKind = "measure_report"

    /// Failed and unmeasured tasks of a run, read back from its `result.json` files for the answers.
    public static func failingCases(run: BaseSuiteRun, limit: Int = 20) -> [FailingCase] {
        guard let d = run.detail else { return [] }
        let bad = d.taskOrder.filter { id in
            guard let t = d.trials[id] else { return false }
            return t.fails > 0 || !t.isMeasured
        }
        var answers: [String: (String, [AnswerTurn])] = [:]
        for path in d.resultPaths {
            guard let data = FileManager.default.contents(atPath: path) else { continue }
            for (task, ability, sample) in AnswerHistory.parse(data, resultPath: path) where bad.contains(task) && answers[task] == nil {
                answers[task] = (ability, sample.turns)
            }
        }
        return bad.prefix(limit).map { id in
            let t = d.trials[id]
            let outcome = t.map { $0.isMeasured ? "trượt \($0.fails)/\($0.trials)" : "không đo được" } ?? "?"
            return FailingCase(id: id, outcome: outcome, ability: answers[id]?.0 ?? "", notes: t?.failNotes ?? [], turns: answers[id]?.1 ?? [])
        }
    }

    public static func prompt(
        item: ImprovementItem, runs: [BaseSuiteRun], previous: [BaseSuiteRun], suites: [SuiteInfo],
        gates: [LevelGateRow], level: Int
    ) -> String {
        func clip(_ s: String, _ n: Int) -> String { let t = s.replacingOccurrences(of: "\n", with: " "); return t.count > n ? String(t.prefix(n)) + "…" : t }
        var body = ""
        for run in runs {
            let suite = suites.first { $0.id == run.suite }
            let d = run.detail
            body += """
            ## Bộ đo \(run.suite)
            - Mục đích: \(suite?.purpose ?? "?")
            - Trạng thái bộ đo: \(suite?.statusLabel ?? "?") · \(suite?.taskCount ?? run.total) ca trong file
            - Đo trên: \(run.phase == "after" ? "worktree (sau sửa)" : "main") @ \(run.commit) · model của Soul: \(d?.model ?? "?") · lặp \(d?.repeats ?? 1) lượt
            - Kết quả: \(run.score)/\(run.total) ca đạt · lần gọi model \(d?.modelCalls ?? 0) · token \(d?.tokens ?? 0)
            - Tóm tắt của script (mỗi dòng là một phần đo, phải cộng lại): \(d?.summaryLines.joined(separator: " | ") ?? "")

            """
            for gate in gates where gate.level == level && LevelTracking.testSuite(forGate: gate.name) == run.suite {
                let v = LevelTracking.verdict(gateName: gate.name, run: run)
                body += """
                - Cửa «\(gate.name)»: ngưỡng «\(gate.threshold)» · lab đọc: \(v.line) → \(v.met == true ? "ĐẠT" : (v.met == false ? "CHƯA ĐẠT" : "chưa rõ"))
                - levels.md đang ghi: \(clip(gate.current, 900)) · điểm \(gate.score.map { "\($0)/\(gate.maxScore ?? 25)" } ?? "?")

                """
            }
            let older = previous.filter { $0.suite == run.suite }.sorted { $0.recordedAt > $1.recordedAt }.prefix(4)
            if !older.isEmpty {
                body += "Các lần đo trước của bộ này:\n" + older.map { "- \($0.recordedAt.prefix(16)) · \($0.score)/\($0.total) · \($0.detail?.summaryLines.joined(separator: " | ") ?? "")" }.joined(separator: "\n") + "\n\n"
            }
            let cases = failingCases(run: run)
            if !cases.isEmpty {
                body += "### Ca trượt hoặc không đo được\n"
                for c in cases {
                    body += "- **\(c.id)** (\(c.outcome)) \(c.ability.isEmpty ? "" : "— khả năng: \(c.ability)")\n"
                    if !c.notes.isEmpty { body += "  Lý do chấm: \(c.notes.joined(separator: "; "))\n" }
                    for t in c.turns.prefix(3) { body += "  Sếp: \(clip(t.input, 220)) → Soul: \(clip(t.answer, 320))\n" }
                }
                body += "\n"
            }
        }
        return """
        Em là AI quản lý việc đo cho sếp. Lab vừa đo Soul trên model thật cho ticket «\(item.title)». Viết báo cáo tiếng Việt, ngắn,
        có tiêu đề nhỏ, đúng 4 phần:
        1. **Đo có đúng không** — ca nào lỗi hay không đo được, bộ đo đã được sếp duyệt chưa, số lượt có đủ tin không, có gì bất thường.
        2. **So với ngưỡng và lần trước** — tiến hay lùi, con số cụ thể (cộng đủ các phần đo).
        3. **Vì sao trượt** — gom các ca trượt theo nguyên nhân, dẫn mã ca.
        4. **Cần làm gì tiếp** — việc cụ thể; điểm của cửa do lead chấm trong levels.md, em chỉ nói bằng chứng hôm nay ủng hộ giữ, tăng hay giảm.
        Không bịa số ngoài dữ liệu dưới đây. Chỉ đọc, không sửa file.
        Cuối cùng ĐÚNG MỘT khối ```json là mảng đề xuất (có thể rỗng), mỗi mục:
        {"title": "tên ngắn", "problem": "vấn đề", "evidence": [], "gate": "tên cửa", "fix": "hướng sửa", "kind": "fix|capability|data|eval|doc"}

        \(body)
        """
    }

    public static func save(db: LabDatabase, projectId: String, itemId: Int64, _ r: MeasurementReportRecord) throws {
        let json = String(data: try JSONEncoder().encode(r), encoding: .utf8) ?? "{}"
        _ = try db.appendRecord(projectId: projectId, itemId: itemId, kind: recordKind, payloadJSON: json)
    }

    public static func latest(db: LabDatabase, itemId: Int64) -> MeasurementReportRecord? {
        guard let r = (try? db.records(kind: recordKind, itemId: itemId))?.last else { return nil }
        return try? JSONDecoder().decode(MeasurementReportRecord.self, from: Data(r.payloadJSON.utf8))
    }
}
