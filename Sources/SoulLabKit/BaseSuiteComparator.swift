import Foundation

public enum BaseSuiteComparator {
    /// Parses a SoulCore eval `result.json` (see `EvalResultParser` for the shapes).
    /// A task counts as passed only when it passes in every repeat that measured it. Tasks the run did not measure
    /// (provider error, skipped by the cap) are left out of `perCase`; their outcome is kept in `detail`.
    public static func parseResultJSON(_ data: Data, phase: String, commit: String, resultPath: String, suite: String = "base") -> BaseSuiteRun? {
        guard let detail = EvalResultParser.parse(data, resultPath: resultPath) else { return nil }
        return run(from: detail, phase: phase, commit: commit, resultPath: resultPath, suite: suite, legacyRoot: data)
    }

    /// Builds the stored run from a parsed (possibly merged) result.
    public static func run(from detail: RunDetail, phase: String, commit: String, resultPath: String, suite: String, legacyRoot: Data? = nil) -> BaseSuiteRun {
        var perCase: [String: Bool] = [:]
        for (id, t) in detail.trials where t.isMeasured {
            perCase[id] = t.passedAll
        }
        var score = perCase.values.filter { $0 }.count
        var total = perCase.count
        // The oldest accepted shape (`cases` with top-level `passed` / `total`) states its own totals.
        if let legacyRoot, let root = try? JSONSerialization.jsonObject(with: legacyRoot) as? [String: Any],
           root["runs"] == nil, root["rows"] == nil {
            score = (root["passed"] as? Int) ?? score
            total = (root["total"] as? Int) ?? total
        }
        return BaseSuiteRun(
            phase: phase, commit: commit, score: score, total: total, perCase: perCase, resultPath: resultPath,
            recordedAt: ISO8601DateFormatter().string(from: Date()), suite: suite, detail: detail
        )
    }

    /// `base-suite.php` writes `completed: true` and `run_finished` only when the whole run ended;
    /// a run cut off by the call cap or the time limit has neither.
    public static func isFinished(_ data: Data) -> Bool {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return false }
        return EvalResultParser.isFinished(root)
    }

    /// Compares before and after runs, returning per-case diff rows and whether any regression occurred (Q11, N6).
    /// A case present before but absent after is reported as `missing` (not counted as a regression).
    /// When the runs kept their repeats the comparison is by pass rate, a task that mixes pass and fail on the same code
    /// is marked flaky, and a drop on a flaky task is `flakyRegressed`: neither ignored nor counted as a hard regression.
    public static func compare(before: BaseSuiteRun?, after: BaseSuiteRun?, flaky: FlakyRegistry = FlakyRegistry()) -> (rows: [BaseSuiteDiffRow], hasRegression: Bool, improvedCount: Int, regressedCount: Int, missingCount: Int, flakyRegressedCount: Int, unmeasuredCount: Int) {
        func trials(_ run: BaseSuiteRun?, _ id: String) -> TaskTrials? {
            guard let run else { return nil }
            if let t = run.detail?.trials[id] { return t }
            guard let passed = run.perCase[id] else { return nil }
            return TaskTrials(outcomes: [passed ? .pass : .fail])
        }
        var ids = Set(before?.perCase.keys.map { $0 } ?? []).union(after?.perCase.keys.map { $0 } ?? [])
        ids.formUnion(before?.detail?.trials.keys.map { $0 } ?? [])
        ids.formUnion(after?.detail?.trials.keys.map { $0 } ?? [])

        var rows: [BaseSuiteDiffRow] = []
        var improved = 0, regressed = 0, missing = 0, flakyRegressed = 0, unmeasured = 0
        for id in ids.sorted() {
            let bt = trials(before, id)
            let at = trials(after, id)
            let b = before?.perCase[id]
            let a = after?.perCase[id]
            // «Flaky» for the verdict means proven or recorded noise (the registry). A mix inside the two compared runs is shown
            // on the row but is not enough to excuse a drop by itself; it enters the registry as soon as its file is stored.
            let registryNote = flaky.mark(for: id)
            let note = registryNote ?? ((bt?.isMixed == true || at?.isMixed == true) ? "đạt lẫn trượt ngay trong lượt đo" : nil)
            let bLine = bt.map { $0.outcomes.count > 1 || $0.isMixed ? "\($0.passes)/\($0.trials)" : nil } ?? nil
            let aLine = at.map { $0.outcomes.count > 1 || $0.isMixed ? "\($0.passes)/\($0.trials)" : nil } ?? nil

            let delta: CaseDelta
            if let bt, let at, bt.isMeasured, at.isMeasured {
                if at.passRate > bt.passRate {
                    delta = .improved
                    improved += 1
                } else if at.passRate < bt.passRate {
                    if registryNote != nil {
                        delta = .flakyRegressed
                        flakyRegressed += 1
                    } else {
                        delta = .regressed
                        regressed += 1
                    }
                } else {
                    delta = .unchanged
                }
            } else if (bt != nil && bt?.isMeasured == false) || (at != nil && at?.isMeasured == false) {
                delta = .unmeasured
                unmeasured += 1
            } else if b != nil && a == nil && after != nil {
                delta = .missing
                missing += 1
            } else {
                delta = .unchanged
            }
            rows.append(BaseSuiteDiffRow(caseId: id, beforePassed: b, afterPassed: a, delta: delta, beforeTrials: bLine, afterTrials: aLine, flakyNote: note))
        }
        return (rows, regressed > 0, improved, regressed, missing, flakyRegressed, unmeasured)
    }

    /// Groups an item's measurements by suite and compares the latest "before" with the latest "after" of each.
    public static func compareBySuite(_ measurements: [BaseSuiteRun], flaky: FlakyRegistry = FlakyRegistry()) -> [SuiteComparison] {
        var order: [String] = []
        for m in measurements where !order.contains(m.suite) { order.append(m.suite) }
        return order.map { suite in
            let ofSuite = measurements.filter { $0.suite == suite }
            let before = ofSuite.last { $0.phase == "before" }
            let after = ofSuite.last { $0.phase == "after" }
            let cmp = compare(before: before, after: after, flaky: flaky)
            return SuiteComparison(
                suite: suite, before: before, after: after, rows: cmp.rows,
                improvedCount: cmp.improvedCount, regressedCount: cmp.regressedCount, missingCount: cmp.missingCount,
                flakyRegressedCount: cmp.flakyRegressedCount, unmeasuredCount: cmp.unmeasuredCount
            )
        }
    }

    /// Reasons that must block Merge: a case that passed before now fails, or the "after" run was
    /// measured on a commit older than the worktree's current HEAD (code changed after measuring).
    public static func mergeBlockers(_ comparisons: [SuiteComparison], worktreeHead: String?) -> [String] {
        var reasons: [String] = []
        for c in comparisons {
            if c.regressedCount > 0 {
                let ids = c.rows.filter { $0.delta == .regressed }.map(\.caseId).joined(separator: ", ")
                reasons.append("Bộ `\(c.suite)` tụt \(c.regressedCount) ca: \(ids)")
            }
            if let after = c.after, let head = worktreeHead, !head.isEmpty, head != "-", after.commit != head {
                reasons.append("Bộ `\(c.suite)` đo «sau» ở \(after.commit), worktree nay ở \(head): cần đo lại")
            }
        }
        return reasons
    }

    /// Extracts output directory printed on line 1 of the eval scripts: "Kết quả lưu tại /path/..."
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
