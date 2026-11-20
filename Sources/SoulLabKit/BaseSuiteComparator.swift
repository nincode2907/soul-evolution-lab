import Foundation

public enum BaseSuiteComparator {
    /// Defensively parses `base-suite` `result.json` (tolerates unknown fields).
    public static func parseResultJSON(_ data: Data, phase: String, commit: String, resultPath: String) -> BaseSuiteRun? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }

        var perCase: [String: Bool] = [:]
        if let cases = root["cases"] as? [[String: Any]] {
            for item in cases {
                guard let id = (item["id"] as? String) ?? (item["case"] as? String) else { continue }
                let passed: Bool
                if let p = item["passed"] as? Bool {
                    passed = p
                } else if let ok = item["ok"] as? Bool {
                    passed = ok
                } else if let st = item["status"] as? String {
                    passed = st.lowercased() == "pass" || st.lowercased() == "passed" || st.lowercased() == "ok"
                } else {
                    passed = false
                }
                perCase[id] = passed
            }
        } else if let results = root["results"] as? [[String: Any]] {
            for item in results {
                guard let id = (item["id"] as? String) ?? (item["name"] as? String) else { continue }
                let passed = (item["passed"] as? Bool) ?? (item["ok"] as? Bool) ?? false
                perCase[id] = passed
            }
        }

        let passedCount = (root["passed"] as? Int) ?? perCase.values.filter { $0 }.count
        let totalCount = (root["total"] as? Int) ?? perCase.count
        let now = ISO8601DateFormatter().string(from: Date())
        return BaseSuiteRun(
            phase: phase,
            commit: commit,
            score: passedCount,
            total: totalCount,
            perCase: perCase,
            resultPath: resultPath,
            recordedAt: now
        )
    }

    /// Compares before and after runs, returning per-case diff rows and whether any regression occurred (Q11, N6).
    public static func compare(before: BaseSuiteRun?, after: BaseSuiteRun?) -> (rows: [BaseSuiteDiffRow], hasRegression: Bool, improvedCount: Int, regressedCount: Int) {
        let allIds = Set((before?.perCase.keys.map { $0 } ?? []) + (after?.perCase.keys.map { $0 } ?? [])).sorted()
        var rows: [BaseSuiteDiffRow] = []
        var improved = 0
        var regressed = 0

        for id in allIds {
            let b = before?.perCase[id]
            let a = after?.perCase[id]
            let delta: CaseDelta
            if b == false && a == true {
                delta = .improved
                improved += 1
            } else if b == true && a == false {
                delta = .regressed
                regressed += 1
            } else {
                delta = .unchanged
            }
            rows.append(BaseSuiteDiffRow(caseId: id, beforePassed: b, afterPassed: a, delta: delta))
        }
        return (rows, regressed > 0, improved, regressed)
    }

    /// Extracts output directory printed on line 1 of `scripts/eval/base-suite.sh`: "Kết quả lưu tại /path/..."
    public static func extractResultPath(fromStdout stdout: String) -> String? {
        for line in stdout.components(separatedBy: .newlines) {
            if let range = line.range(of: "Kết quả lưu tại ") {
                let dir = String(line[range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
                if !dir.isEmpty {
                    return (dir as NSString).appendingPathComponent("result.json")
                }
            }
        }
        return nil
    }
}
