import Foundation
import Testing
@testable import SoulLabKit

@Suite("Round: results, suites, flaky tasks")
struct RoundResultTests {
    @Test("Real result.json shapes: repeats, provider errors, memory summary, goals rows, skipped tasks")
    func parsesRealShapes() throws {
        // --repeat=3: MEM-CAL-TODAY passed once and failed twice on the same code.
        let rep = try #require(EvalResultParser.parse(Fx.data("result-base-repeat3.json")))
        let t = try #require(rep.trials["MEM-CAL-TODAY"])
        #expect(t.outcomes == [.pass, .fail, .fail])
        #expect(t.isMixed)
        #expect(!t.passedAll)
        #expect(rep.mixedTasks == ["MEM-CAL-TODAY"])
        #expect(rep.finished)
        #expect(rep.modelCalls == 7)   // calls_model summed over the three runs of the stored file

        // A turn that failed at the provider is NOT a failed task: it was not measured.
        let err = try #require(EvalResultParser.parse(Fx.data("result-provider-error.json")))
        #expect(err.trials["A-CAL-READ"]?.outcomes == [.error])
        #expect(err.trials["A-CAL-READ"]?.isMeasured == false)
        let run = BaseSuiteComparator.run(from: err, phase: "after", commit: "abc", resultPath: "/x", suite: "capability-suite-v1")
        #expect(run.perCase["A-CAL-READ"] == nil)
        #expect(run.total == 8)
        #expect(run.score == 6)

        // The memory suite's own summary becomes one Vietnamese line, nothing derived.
        let mem = try #require(EvalResultParser.parse(Fx.data("result-memory-summary.json")))
        #expect(mem.summaryLines.contains { $0.contains("từ chối oan 1/8 (12,5%)") && $0.contains("nhận nhầm 0/3") })

        // goals-suite.php writes top-level `rows` (no `runs`); a skipped row is not measured.
        let goals = #"{"suite":"goals-suite-v1","completed":true,"run_finished":"x","summary":{"goals_pass":1,"goals_total":2,"probes_pass":1,"probes_total":1,"faults_handled":0,"faults_total":1,"stop_pass":0,"stop_total":0,"calls_model":40},"rows":[{"id":"G01","kind":"goal","status":"completed","pass":true},{"id":"G02","kind":"goal","status":"completed","pass":false,"fail":["thiếu bước"]},{"id":"G03","kind":"goal","status":"skipped: chạm trần","pass":false}]}"#
        let g = try #require(EvalResultParser.parse(Data(goals.utf8)))
        #expect(g.trials["G01"]?.outcomes == [.pass])
        #expect(g.trials["G02"]?.failNotes == ["thiếu bước"])
        #expect(g.trials["G03"]?.outcomes == [.skipped])
        #expect(g.summaryLines.contains { $0.contains("mục tiêu 1/2") })
        #expect(g.modelCalls == 40)

        #expect(EvalResultParser.parse(Data("not json".utf8)) == nil)
        #expect(EvalResultParser.parse(Data(#"{"suite":"x","runs":[]}"#.utf8)) == nil)
    }

    @Test("Comparison by pass rate: improved, regressed, flaky drop, unmeasured; flaky named, not silent")
    func compareWithFlaky() throws {
        func run(_ phase: String, _ trials: [String: [TaskOutcome]]) -> BaseSuiteRun {
            let d = RunDetail(trials: trials.mapValues { TaskTrials(outcomes: $0) }, taskOrder: trials.keys.sorted(), suiteName: "s", repeats: 2)
            return BaseSuiteComparator.run(from: d, phase: phase, commit: phase == "before" ? "main111" : "wt22222", resultPath: "/x", suite: "s")
        }
        let before = run("before", [
            "STABLE-DROP": [.pass, .pass], "NOISY-DROP": [.pass, .pass], "UP": [.fail, .fail],
            "SAME": [.pass, .pass], "ERR": [.pass, .pass], "NOINVENT-DURATION": [.pass, .pass],
        ])
        let after = run("after", [
            "STABLE-DROP": [.fail, .fail], "NOISY-DROP": [.pass, .fail], "UP": [.pass, .pass],
            "SAME": [.pass, .pass], "ERR": [.error, .error], "NOINVENT-DURATION": [.fail, .fail],
        ])
        // Without a registry a mix inside the compared runs is only shown; with the stored file scanned it is proven noise.
        let bare = BaseSuiteComparator.compare(before: before, after: after)
        #expect(bare.rows.first { $0.caseId == "NOISY-DROP" }?.delta == .regressed)
        #expect(bare.rows.first { $0.caseId == "NOISY-DROP" }?.flakyNote != nil)
        let cmp = BaseSuiteComparator.compare(before: before, after: after, flaky: FlakyRegistry(history: ["NOINVENT-DURATION"], observed: ["NOISY-DROP": ["base-suite/run1/result.json"]]))
        func delta(_ id: String) -> CaseDelta? { cmp.rows.first { $0.caseId == id }?.delta }
        #expect(delta("STABLE-DROP") == .regressed)
        #expect(delta("NOISY-DROP") == .flakyRegressed)           // mixed after: noise inside one measurement
        #expect(delta("NOINVENT-DURATION") == .flakyRegressed)    // dropped, and named flaky by the project's history
        #expect(delta("UP") == .improved)
        #expect(delta("SAME") == .unchanged)
        #expect(delta("ERR") == .unmeasured)
        #expect(cmp.regressedCount == 1)
        #expect(cmp.flakyRegressedCount == 2)
        #expect(cmp.unmeasuredCount == 1)
        #expect(cmp.rows.first { $0.caseId == "NOISY-DROP" }?.afterTrials == "1/2")
        #expect(cmp.rows.first { $0.caseId == "NOINVENT-DURATION" }?.flakyNote?.contains("dự án") == true)
    }

    @Test("Flaky registry reads stored result files: a task that passed and failed on the same code is proven noise")
    func flakyScan() throws {
        let box = Sandbox()
        let evalRoot = box.root.appendingPathComponent("eval-results/base-suite/run1", isDirectory: true)
        try FileManager.default.createDirectory(at: evalRoot, withIntermediateDirectories: true)
        try Fx.data("result-base-repeat3.json").write(to: evalRoot.appendingPathComponent("result.json"))
        let reg = FlakyRegistry.scan(evalRoot: box.root.appendingPathComponent("eval-results").path, history: ["WEB-REAL-PUBLIC"])
        #expect(reg.observed["MEM-CAL-TODAY"]?.count == 1)
        #expect(reg.mark(for: "MEM-CAL-TODAY")?.contains("đạt lẫn trượt") == true)
        #expect(reg.mark(for: "WEB-REAL-PUBLIC")?.contains("ghi chép") == true)
        #expect(reg.mark(for: "OTHER") == nil)

        // On the real soul-core checkout the three tasks the owner named are all found flaky from stored results.
        if let core = Fx.soulCore {
            let real = FlakyRegistry.scan(evalRoot: core + "/storage/app/private/eval", history: [])
            for id in ["NOINVENT-DURATION", "WEB-REAL-PUBLIC", "MEM-CAL-TODAY"] {
                #expect(real.observed[id] != nil, "\(id) should show a pass/fail mix in stored runs")
            }
        }
    }

    @Test("Suite registry reads eval/: names, counts, status, script, criteria_changes; variants and non-suites are skipped")
    func registry() throws {
        let suites = SuiteRegistry.load(repoPath: Fx.dir.path)
        let byId = Dictionary(uniqueKeysWithValues: suites.map { ($0.id, $0) })
        #expect(Set(byId.keys) == ["base-suite-v1", "doc-export-v1", "intent-suite-v1", "memory-proposal-suite-v1", "capability-suite-v1", "goals-suite-v1"])
        #expect(byId["capability-suite-v1"]?.taskCount == 51)
        #expect(byId["capability-suite-v1"]?.isProposed == true)
        #expect(byId["capability-suite-v1"]?.criteriaChanges.count == 4)
        #expect(byId["doc-export-v1"]?.criteriaChanges.count == 4)
        #expect(byId["base-suite-v1"]?.taskCount == 20)
        #expect(byId["base-suite-v1"]?.isProposed == false)
        #expect(byId["intent-suite-v1"]?.script == .intent)
        #expect(byId["goals-suite-v1"]?.script == .goals)
        #expect(byId["goals-suite-v1"]?.taskCount == 20)
        #expect(byId["memory-proposal-suite-v1"]?.taskCount == 47)
        #expect(byId["base-suite-v1"]?.suiteFlag == nil)
        #expect(byId["capability-suite-v1"]?.suiteFlag == "--suite=/app/eval/capability-suite-v1.json")

        // On the real checkout the registry sees the same suites with the same counts.
        if let core = Fx.soulCore {
            let real = Dictionary(uniqueKeysWithValues: SuiteRegistry.load(repoPath: core).map { ($0.id, $0) })
            #expect(real["capability-suite-v1"]?.taskCount == 51)
            #expect(real["memory-proposal-suite-v1"]?.taskCount == 47)
            #expect(real["intent-suite-v1"]?.taskCount == 36)
            #expect(real["base-suite-v1"]?.taskCount == 20)
            #expect(real["doc-export-v1"]?.taskCount == 11)
            #expect(real["base-suite-v1-variants"] == nil)
        }
    }

    @Test("Chunking and flags: ≤12 tasks per call (goals: 3), intent never gets --minutes, base gets cap flags")
    func chunkingAndFlags() throws {
        let suites = Dictionary(uniqueKeysWithValues: SuiteRegistry.load(repoPath: Fx.dir.path).map { ($0.id, $0) })
        let mem = try #require(suites["memory-proposal-suite-v1"])
        let parts = SuiteRegistry.chunks(of: mem.taskIds, size: mem.script.chunkSize)
        #expect(parts.map(\.count) == [12, 12, 12, 11])
        let goals = try #require(suites["goals-suite-v1"])
        #expect(SuiteRegistry.chunks(of: goals.taskIds, size: goals.script.chunkSize).count == 7)

        let memArgs = SuiteRegistry.chunkArguments(suite: mem, taskIds: parts[0], allTaskCount: mem.taskCount, repeatCount: 2)
        #expect(memArgs.args.contains("--suite=/app/eval/memory-proposal-suite-v1.json"))
        #expect(memArgs.args.contains("--only=\(parts[0].joined(separator: ","))"))
        #expect(memArgs.args.contains("--repeat=2"))
        #expect(memArgs.args.contains("--judge=off"))
        #expect(memArgs.args.contains { $0.hasPrefix("--cap=") } && memArgs.args.contains { $0.hasPrefix("--minutes=") })

        // intent-suite.sh adds its own --minutes: a second one makes getopt return an array (the 21/11 run lost 8 calls to it).
        let intent = try #require(suites["intent-suite-v1"])
        let ia = SuiteRegistry.chunkArguments(suite: intent, taskIds: Array(intent.taskIds.prefix(12)), allTaskCount: intent.taskCount, repeatCount: 1)
        #expect(!ia.args.contains { $0.hasPrefix("--minutes") })
        #expect(ia.env["EVAL_MINUTES"] != nil && ia.env["EVAL_TIMEOUT"] != nil)

        // A full-suite call on the default base suite needs neither --only nor --suite.
        let base = try #require(suites["base-suite-v1"])
        let ba = SuiteRegistry.chunkArguments(suite: base, taskIds: base.taskIds, allTaskCount: base.taskCount, repeatCount: 1)
        #expect(!ba.args.contains { $0.hasPrefix("--only") || $0.hasPrefix("--suite") })
    }

    @Test("Cost: measured from stored runs when there are some, an honest guess otherwise")
    func cost() throws {
        let suites = SuiteRegistry.load(repoPath: Fx.dir.path)
        let base = try #require(suites.first { $0.id == "base-suite-v1" })
        let goals = try #require(suites.first { $0.id == "goals-suite-v1" })
        let guess = SuiteCost.estimate(suite: base, stored: [:])
        #expect(!guess.isMeasured)
        let measured = SuiteCost.estimate(suite: base, stored: ["base-suite-v1": (calls: [40, 42], tasks: [20, 20])])
        #expect(measured.isMeasured)
        #expect(measured.callsPerRun == 42)
        #expect(SuiteCost.estimate(suite: goals, stored: [:]).callsPerRun >= 400)   // goals suite never ran: a cap-sized guess, flagged as a guess
    }
}
