import Foundation
@testable import SoulLabKit

/// Helpers shared by the round tests: fixture files, throwaway git repos and lab folders, and a fake measurement script.
enum Fx {
    static var dir: URL { URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures", isDirectory: true) }
    static func data(_ name: String) -> Data { try! Data(contentsOf: dir.appendingPathComponent(name)) }
    static func text(_ name: String) -> String { String(data: data(name), encoding: .utf8)! }
    static var evalDir: String { dir.appendingPathComponent("eval").path }
    /// The real soul-core checkout, when this machine has it (a few tests cross-check against it; they skip otherwise).
    static var soulCore: String? {
        let p = "/Users/buivannin/Desktop/workspace/personal/soul-core"
        return FileManager.default.fileExists(atPath: p + "/eval/base-suite-v1.json") ? p : nil
    }
}

final class Sandbox {
    let root: URL
    init() {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("soul-lab-test-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }
    deinit { try? FileManager.default.removeItem(at: root) }

    var paths: LabPaths { LabPaths(rootDir: root.appendingPathComponent("lab", isDirectory: true)) }

    @discardableResult
    func git(_ repo: String, _ args: [String]) -> String {
        let out = try! ProcessRunner.run(executable: GitInspector.gitBinary()!, arguments: ["-C", repo] + args, timeoutSeconds: 30)
        precondition(out.exitCode == 0, "git \(args.joined(separator: " ")): \(out.stderr)")
        return out.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// A repo with `eval/` (the fixture suites), an `app/` folder and one commit on `main`.
    func makeRepo(name: String = "repo", files: [String: String] = [:]) -> String {
        let repo = root.appendingPathComponent(name, isDirectory: true)
        try! FileManager.default.createDirectory(at: repo.appendingPathComponent("app"), withIntermediateDirectories: true)
        try! FileManager.default.copyItem(at: Fx.dir.appendingPathComponent("eval"), to: repo.appendingPathComponent("eval"))
        try! "<?php\n".write(to: repo.appendingPathComponent("app/A.php"), atomically: true, encoding: .utf8)
        for (rel, text) in files {
            let u = repo.appendingPathComponent(rel)
            try! FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
            try! text.write(to: u, atomically: true, encoding: .utf8)
        }
        git(repo.path, ["init", "-q", "-b", "main"])
        git(repo.path, ["config", "user.name", "Lab Test"])
        git(repo.path, ["config", "user.email", "lab@example.invalid"])
        git(repo.path, ["add", "."])
        git(repo.path, ["commit", "-q", "-m", "base"])
        return repo.path
    }

    func commit(_ repo: String, file: String, text: String, message: String) {
        let u = URL(fileURLWithPath: repo).appendingPathComponent(file)
        try! FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        try! text.write(to: u, atomically: true, encoding: .utf8)
        git(repo, ["add", "."])
        git(repo, ["commit", "-q", "-m", message])
    }
}

/// Stands in for `bash scripts/eval/<script>`: records every call and writes a `result.json` in the real shape,
/// then prints the line the real scripts print («Kết quả lưu tại <dir>»). Costs nothing and calls no model.
final class FakeEvalScript: MeasurementExecutor, @unchecked Sendable {
    struct Call { let arguments: [String]; let env: [String: String]; let cwd: String }
    private let lock = NSLock()
    private(set) var calls: [Call] = []
    let outRoot: URL
    /// Task ids that fail on every run (anything else passes).
    var failing: Set<String> = []
    /// Task ids that fail only on the second repeat (flaky within one measurement).
    var failOnSecondRepeat: Set<String> = []
    /// Task ids reported as a provider error (not measured).
    var providerError: Set<String> = []
    var modelCallsPerTask = 2
    var finished = true
    var suiteIdsByFlag: [String: [String]]  // `--suite=/app/eval/<file>` (or "default") → all task ids

    init(outRoot: URL, suites: [String: [String]]) {
        self.outRoot = outRoot
        self.suiteIdsByFlag = suites
    }

    func run(arguments: [String], cwd: String, env: [String: String], timeoutSeconds: Double, liveLog: URL?) throws -> CommandOutput {
        lock.lock(); defer { lock.unlock() }
        calls.append(Call(arguments: arguments, env: env, cwd: cwd))
        let suiteFlag = arguments.first { $0.hasPrefix("--suite=") }
        let key = suiteFlag.map { String($0.dropFirst("--suite=/app/eval/".count)) } ?? (arguments.first.map { URL(fileURLWithPath: $0).lastPathComponent } ?? "default")
        var ids = suiteIdsByFlag[key] ?? suiteIdsByFlag["default"] ?? []
        if let only = arguments.first(where: { $0.hasPrefix("--only=") }) {
            ids = String(only.dropFirst("--only=".count)).components(separatedBy: ",")
        }
        let repeats = arguments.first(where: { $0.hasPrefix("--repeat=") }).flatMap { Int($0.dropFirst("--repeat=".count)) } ?? 1
        let out = outRoot.appendingPathComponent("run-\(calls.count)", isDirectory: true)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        var runs: [[String: Any]] = []
        for n in 1...repeats {
            let rows: [[String: Any]] = ids.map { id in
                if providerError.contains(id) {
                    return ["id": id, "kind": "chat", "status": "failed", "pass": false, "fail": [], "reason_class": "model/provider"]
                }
                let pass = !failing.contains(id) && !(failOnSecondRepeat.contains(id) && n == 2)
                return ["id": id, "kind": "chat", "status": "completed", "pass": pass, "fail": pass ? [] : ["thiếu nút"], "reason_class": pass ? NSNull() : "model"]
            }
            runs.append(["n": n, "rows": rows, "calls": ids.count * modelCallsPerTask, "judge_calls": 0,
                         "summary": ["pass": rows.filter { ($0["pass"] as? Bool) == true }.count, "total": rows.count, "calls_model": ids.count * modelCallsPerTask, "calls_judge": 0, "tokens": 1000, "wall_s": 5]])
        }
        var root: [String: Any] = ["suite": "fake", "model": "fake-model", "cap": 60, "repeat": repeats, "runs": runs]
        if finished { root["completed"] = true; root["run_finished"] = "2026-11-21T10:00:00+00:00" }
        try JSONSerialization.data(withJSONObject: root).write(to: out.appendingPathComponent("result.json"))
        return CommandOutput(exitCode: 0, stdout: "Kết quả lưu tại \(out.path)\n", stderr: "", durationMs: 1)
    }
}

/// Scripted owner activity: each call to the probe returns the next value (the last one repeats).
final class FakeOwnerProbe: OwnerActivityProbe, @unchecked Sendable {
    enum Step { case seconds(Int?), fail(String) }
    private let lock = NSLock()
    private var steps: [Step]
    private(set) var reads = 0
    init(_ steps: [Step]) { self.steps = steps }
    func secondsSinceLastOwnerTurn() throws -> Int? {
        lock.lock(); defer { lock.unlock() }
        reads += 1
        let s = steps.count > 1 ? steps.removeFirst() : steps[0]
        switch s {
        case .seconds(let v): return v
        case .fail(let m): throw NSError(domain: "probe", code: 1, userInfo: [NSLocalizedDescriptionKey: m])
        }
    }
}

final class SleepCounter: @unchecked Sendable {
    private let lock = NSLock()
    private(set) var total = 0.0
    private(set) var count = 0
    func add(_ s: Double) { lock.lock(); total += s; count += 1; lock.unlock() }
}

final class ProgressLog: @unchecked Sendable {
    private let lock = NSLock()
    private(set) var events: [MeasurementProgress] = []
    func add(_ e: MeasurementProgress) { lock.lock(); events.append(e); lock.unlock() }
}
