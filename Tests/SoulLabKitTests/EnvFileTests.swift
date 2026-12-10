import Foundation
import Testing
@testable import SoulLabKit

/// Lingora ran four milestones without `.env` (`CODEX_SERVER_URL` empty, its AI never ran). The project screen now says which
/// variables of `.env.example` are set, empty or missing, explained, without ever showing a value of `.env`.
@Suite("A project's .env against .env.example, values never read out")
struct EnvFileTests {
    static let example = """
    # Cổng web trên máy.
    APP_PORT=16200

    # Địa chỉ codex-server nhìn từ trong container.
    # Để trống thì việc AI chỉ chờ.
    CODEX_SERVER_URL=http://host.docker.internal:15600/chat
    export CODEX_SERVER_HOST_HEADER="codex-server.localhost"  # như soul-core
    OPTIONAL_FLAG=
    SECRET_TOKEN=
    bad line
    """

    @Test("Comments above a key explain it; export, quotes and trailing comments are read")
    func parse() {
        let e = EnvFile.parse(Self.example)
        #expect(e.map(\.key) == ["APP_PORT", "CODEX_SERVER_URL", "CODEX_SERVER_HOST_HEADER", "OPTIONAL_FLAG", "SECRET_TOKEN"])
        #expect(e[0].note == "Cổng web trên máy.")
        #expect(e[1].note == "Địa chỉ codex-server nhìn từ trong container. Để trống thì việc AI chỉ chờ.")
        #expect(e[1].value == "http://host.docker.internal:15600/chat")
        #expect(e[2].value == "codex-server.localhost" && e[2].note.isEmpty)
        #expect(EnvFile.parse("A=1 # x\nB='q # r'\n").map(\.value) == ["1", "q # r"])
    }

    @Test("Each variable is set, empty or missing; problems are the ones the owner has to fix")
    func report() throws {
        let repo = FileManager.default.temporaryDirectory.appendingPathComponent("envf-\(UUID().uuidString)").path
        try FileManager.default.createDirectory(atPath: repo, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: repo) }
        #expect(EnvFile.report(repo: repo) == nil)

        try Self.example.write(toFile: repo + "/.env.example", atomically: true, encoding: .utf8)
        let none = try #require(EnvFile.report(repo: repo, rules: EnvRules.seed))
        #expect(!none.envExists && none.variables.allSatisfy { $0.status == .missing })
        #expect(none.problems.isEmpty)                                // missing = the app's default; the screen flags the missing file

        try "APP_PORT=16200\nCODEX_SERVER_URL=\nCODEX_SERVER_HOST_HEADER=other\nOPTIONAL_FLAG=\nSECRET_TOKEN=\nEXTRA=1\n"
            .write(toFile: repo + "/.env", atomically: true, encoding: .utf8)
        let r = try #require(EnvFile.report(repo: repo, rules: EnvRules.seed, tracked: { _ in true }))
        let by = Dictionary(uniqueKeysWithValues: r.variables.map { ($0.key, $0) })
        #expect(by["APP_PORT"]?.status == .set && by["APP_PORT"]?.sameAsSuggested == true)
        #expect(by["CODEX_SERVER_HOST_HEADER"]?.status == .set && by["CODEX_SERVER_HOST_HEADER"]?.sameAsSuggested == false)
        #expect(by["CODEX_SERVER_URL"]?.status == .empty)
        // Empty with a suggestion is a problem; empty with nothing suggested and no rule naming it is fine.
        #expect(r.problems.map(\.key) == ["CODEX_SERVER_URL"])
        #expect(r.extraKeys == ["EXTRA"])
        #expect(r.envTracked)
        // The report carries no value of .env, only what .env.example suggests.
        #expect(!"\(r)".contains("other"))
    }

    @Test("A variable an environment rule names is flagged, and empty it is a problem even without a suggestion")
    func namedByRule() throws {
        let rule = EnvRule(text: "KHI gọi AI · LÀM đặt `MY_AI_URL` và MY_AI_HOST=x · KIỂM y · VÌ z", source: "s", author: "m", status: .active)
        #expect(EnvFile.keysNamed(by: [rule]) == ["MY_AI_URL", "MY_AI_HOST"])
        var off = rule; off.enabled = false
        #expect(EnvFile.keysNamed(by: [off]).isEmpty)
        #expect(EnvFile.keysNamed(by: EnvRules.seed).contains("CODEX_SERVER_URL") == false)   // the seed names no variable yet

        let repo = FileManager.default.temporaryDirectory.appendingPathComponent("envr-\(UUID().uuidString)").path
        try FileManager.default.createDirectory(atPath: repo, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: repo) }
        try "MY_AI_URL=\n".write(toFile: repo + "/.env.example", atomically: true, encoding: .utf8)
        try "MY_AI_URL=\n".write(toFile: repo + "/.env", atomically: true, encoding: .utf8)
        let r = try #require(EnvFile.report(repo: repo, rules: [rule]))
        #expect(r.variables[0].namedByRule && r.problems.map(\.key) == ["MY_AI_URL"])
        try "OTHER=1\n".write(toFile: repo + "/.env", atomically: true, encoding: .utf8)
        #expect(EnvFile.report(repo: repo, rules: [rule])?.problems.map(\.key) == ["MY_AI_URL"])   // missing but named: still a problem
    }

    @Test("«Tạo .env» copies the example and never overwrites an existing .env")
    func create() throws {
        let repo = FileManager.default.temporaryDirectory.appendingPathComponent("envc-\(UUID().uuidString)").path
        try FileManager.default.createDirectory(atPath: repo, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: repo) }
        try "A=1\n".write(toFile: repo + "/.env.example", atomically: true, encoding: .utf8)
        try EnvFile.createFromExample(repo: repo)
        #expect(try String(contentsOfFile: repo + "/.env", encoding: .utf8) == "A=1\n")
        try "A=mine\n".write(toFile: repo + "/.env", atomically: true, encoding: .utf8)
        try EnvFile.createFromExample(repo: repo)
        #expect(try String(contentsOfFile: repo + "/.env", encoding: .utf8) == "A=mine\n")
    }
}
