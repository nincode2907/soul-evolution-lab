import Foundation

// MARK: - How the lab reaches Soul's MySQL (read-only account `soullab_ro`)

/// The lab's read-only connection. With a `mysql` client on the Mac it connects to the published port (127.0.0.1:13306);
/// without one (this Mac has no Homebrew) it runs the `mysql` that ships inside Soul's MySQL container through `docker exec`.
/// The password never goes on a command line: it is passed as `MYSQL_PWD` in the environment of the child process.
public struct MySQLConnection: Sendable {
    public enum Mode: Sendable {
        case native(binary: String)
        case docker(binary: String, container: String)
    }

    public let mode: Mode
    public let config: MySQLClientConfig

    public static func open(paths: LabPaths) throws -> MySQLConnection {
        let config = try MySQLClientConfig.load(url: paths.mysqlConfigURL)
        if let mysql = SoulMySQLClient.mysqlBinary() {
            return MySQLConnection(mode: .native(binary: mysql), config: config)
        }
        guard let docker = SoulDBSetup.dockerBinary() else { throw SoulDBError("Máy không có `mysql` lẫn `docker`.") }
        guard SoulDBSetup.dockerRunning(docker) else { throw SoulDBError("Docker chưa chạy, nên Soul và DB của Soul đang tắt.") }
        guard let container = SoulDBSetup.mysqlContainer(docker: docker, composeDir: config.composeDir) else {
            throw SoulDBError("Không thấy container MySQL của Soul đang chạy (dự án \(config.composeDir ?? "?")).")
        }
        return MySQLConnection(mode: .docker(binary: docker, container: container), config: config)
    }

    /// Runs SQL and returns the tab-separated output (no column names).
    public func run(sql: String, timeout: Double = 20) throws -> String {
        let common = ["--batch", "--raw", "--skip-column-names", "--user=\(config.user)", config.database]
        let out: CommandOutput
        switch mode {
        case .native(let binary):
            out = try ProcessRunner.run(
                executable: binary,
                arguments: ["--host=\(config.host)", "--port=\(config.port)"] + common,
                stdinText: sql, extraEnv: ["MYSQL_PWD": config.password], timeoutSeconds: timeout
            )
        case .docker(let binary, let container):
            out = try ProcessRunner.run(
                executable: binary,
                arguments: ["exec", "-i", "-e", "MYSQL_PWD", container, "mysql", "--host=127.0.0.1", "--port=3306"] + common,
                stdinText: sql, extraEnv: ["MYSQL_PWD": config.password], timeoutSeconds: timeout
            )
        }
        guard out.exitCode == 0 else {
            let err = out.stderr.components(separatedBy: .newlines).filter { !$0.contains("Using a password") && !$0.isEmpty }.joined(separator: " ")
            throw SoulDBError(err.isEmpty ? "mysql thoát mã \(out.exitCode)" : err)
        }
        return out.stdout
    }
}

public struct SoulDBError: Error, LocalizedError {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

/// `~/.soul-lab/secrets/mysql-ro.cnf` (chmod 600). `[client]` and `[mysql]` are what a native client reads;
/// `[soullab]` (ignored by mysql) remembers which compose project holds the container.
public struct MySQLClientConfig: Equatable, Sendable {
    public var user: String
    public var password: String
    public var host: String
    public var port: Int
    public var database: String
    public var composeDir: String?

    public static func parse(_ text: String) -> MySQLClientConfig {
        var c = MySQLClientConfig(user: "soullab_ro", password: "", host: "127.0.0.1", port: 13306, database: "soulcore", composeDir: nil)
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard !line.hasPrefix("#"), !line.hasPrefix("["), let eq = line.firstIndex(of: "=") else { continue }
            let key = line[..<eq].trimmingCharacters(in: .whitespaces)
            let value = line[line.index(after: eq)...].trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
            switch key {
            case "user": c.user = value
            case "password": c.password = value
            case "host": c.host = value
            case "port": c.port = Int(value) ?? c.port
            case "database": c.database = value
            case "compose_dir": c.composeDir = value
            default: break
            }
        }
        return c
    }

    public static func load(url: URL) throws -> MySQLClientConfig {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else {
            throw SoulDBError("Chưa có tài khoản chỉ đọc (\(url.path)). Mở Cài đặt → “Tạo tài khoản chỉ đọc”.")
        }
        return parse(text)
    }

    public var fileText: String {
        """
        # Tài khoản chỉ đọc của My Lab (tạo bởi lab). Không chia sẻ file này.
        [client]
        user=\(user)
        password=\(password)
        host=\(host)
        port=\(port)

        [mysql]
        database=\(database)

        [soullab]
        compose_dir=\(composeDir ?? "")

        """
    }
}

// MARK: - Creating the account and checking each step

public struct SetupStep: Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let ok: Bool?
    public let detail: String
}

public enum SoulDBSetup {
    /// Columns of `conversation_turns` the account may read: everything except `context` (Q16, L7) and the hashes.
    /// `path` and `timings` (owner 02/12/2026) show which way Soul answered and how long each step took.
    public static let turnColumns = "id, conversation_id, request_id, input, output, status, provider, model, error, elapsed_ms, created_at, finished_at, path, timings"
    public static let tables = ["model_usage", "tool_calls", "research_calls", "memory_candidates", "evolution_entries"]

    public static func dockerBinary() -> String? {
        ["/usr/local/bin/docker", "/opt/homebrew/bin/docker", "/Applications/Docker.app/Contents/Resources/bin/docker"]
            .first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    public static func dockerRunning(_ docker: String) -> Bool {
        (try? ProcessRunner.run(executable: docker, arguments: ["info", "--format", "{{.ServerVersion}}"], timeoutSeconds: 8))?.exitCode == 0
    }

    /// The running `mysql` service container of the compose project in `composeDir` (Soul's repo).
    public static func mysqlContainer(docker: String, composeDir: String?) -> String? {
        var args = ["ps", "-q", "--filter", "label=com.docker.compose.service=mysql"]
        if let composeDir, !composeDir.isEmpty { args += ["--filter", "label=com.docker.compose.project.working_dir=\(composeDir)"] }
        guard let out = try? ProcessRunner.run(executable: docker, arguments: args, timeoutSeconds: 10), out.exitCode == 0 else { return nil }
        return out.stdout.split(whereSeparator: \.isNewline).first.map(String.init)
    }

    /// One `KEY=value` line of the project's `.env`; nothing else of the file is kept.
    static func envValue(_ key: String, repoPath: String) -> String? {
        guard let text = try? String(contentsOfFile: (repoPath as NSString).appendingPathComponent(".env"), encoding: .utf8) else { return nil }
        for line in text.components(separatedBy: .newlines) where line.hasPrefix("\(key)=") {
            return line.dropFirst(key.count + 1).trimmingCharacters(in: CharacterSet(charactersIn: "\"' \r"))
        }
        return nil
    }

    static func randomPassword(length: Int = 28) -> String {
        let chars = Array("ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz23456789")
        var g = SystemRandomNumberGenerator()
        return String((0..<length).map { _ in chars[Int(g.next(upperBound: UInt64(chars.count)))] })
    }

    /// The SQL run as root. Read-only grants only; `context` is never granted.
    public static func grantSQL(database: String, password: String) -> String {
        var sql = """
        CREATE USER IF NOT EXISTS 'soullab_ro'@'%' IDENTIFIED BY '\(password)' WITH MAX_USER_CONNECTIONS 3;
        ALTER USER 'soullab_ro'@'%' IDENTIFIED BY '\(password)';
        GRANT SELECT (\(turnColumns)) ON `\(database)`.conversation_turns TO 'soullab_ro'@'%';

        """
        for t in tables { sql += "GRANT SELECT ON `\(database)`.\(t) TO 'soullab_ro'@'%';\n" }
        sql += "FLUSH PRIVILEGES;\n"
        return sql
    }

    /// Creates (or resets) `soullab_ro` with a new random password, with the root password of the project's `.env`
    /// (read, never shown or stored), then writes `mysql-ro.cnf` (600) and checks one read.
    public static func createReadOnlyAccount(paths: LabPaths, repoPath: String) throws -> String {
        guard let docker = dockerBinary() else { throw SoulDBError("Không thấy Docker trên máy.") }
        guard dockerRunning(docker) else { throw SoulDBError("Docker chưa chạy. Mở Docker và bật Soul rồi bấm lại.") }
        guard let container = mysqlContainer(docker: docker, composeDir: repoPath) else {
            throw SoulDBError("Container MySQL của Soul chưa chạy (dự án \(repoPath)).")
        }
        guard let root = envValue("DB_ROOT_PASSWORD", repoPath: repoPath), !root.isEmpty else {
            throw SoulDBError("Không đọc được DB_ROOT_PASSWORD trong .env của dự án.")
        }
        let database = envValue("DB_DATABASE", repoPath: repoPath) ?? "soulcore"
        let password = randomPassword()
        let out = try ProcessRunner.run(
            executable: docker, arguments: ["exec", "-i", "-e", "MYSQL_PWD", container, "mysql", "--user=root", "--batch"],
            stdinText: grantSQL(database: database, password: password), extraEnv: ["MYSQL_PWD": root], timeoutSeconds: 30
        )
        guard out.exitCode == 0 else {
            let err = out.stderr.components(separatedBy: .newlines).filter { !$0.contains("Using a password") && !$0.isEmpty }.joined(separator: " ")
            throw SoulDBError("Tạo tài khoản lỗi: \(err)")
        }
        try paths.ensureDirectories()
        let config = MySQLClientConfig(user: "soullab_ro", password: password, host: "127.0.0.1", port: 13306, database: database, composeDir: repoPath)
        try config.fileText.write(to: paths.mysqlConfigURL, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: paths.mysqlConfigURL.path)
        let conn = try MySQLConnection.open(paths: paths)
        let count = try conn.run(sql: "SELECT COUNT(*) FROM conversation_turns;").trimmingCharacters(in: .whitespacesAndNewlines)
        return "Đã tạo tài khoản chỉ đọc soullab_ro. Đọc thử: \(count) lượt chat."
    }

    /// Each step from Docker to every granted table, for the Settings screen. Never changes anything.
    public static func diagnose(paths: LabPaths, repoPath: String) -> [SetupStep] {
        var steps: [SetupStep] = []
        let docker = dockerBinary()
        let running = docker.map(dockerRunning) ?? false
        steps.append(SetupStep(id: "docker", title: "Docker", ok: running, detail: docker == nil ? "Chưa cài Docker" : (running ? "Đang chạy" : "Chưa chạy (Soul đang tắt)")))
        let container = running ? docker.flatMap { mysqlContainer(docker: $0, composeDir: repoPath) } : nil
        steps.append(SetupStep(id: "container", title: "MySQL của Soul", ok: running ? container != nil : nil,
                               detail: container.map { "Container \($0.prefix(12))" } ?? (running ? "Chưa chạy" : "—")))
        let hasConfig = FileManager.default.fileExists(atPath: paths.mysqlConfigURL.path)
        steps.append(SetupStep(id: "config", title: "Tài khoản chỉ đọc", ok: hasConfig,
                               detail: hasConfig ? "Có file cấu hình (600)" : "Chưa tạo"))
        let client = SoulMySQLClient.mysqlBinary()
        steps.append(SetupStep(id: "client", title: "Cách kết nối", ok: true,
                               detail: client.map { "mysql trên máy: \($0)" } ?? "mysql trong container (docker exec), không cần cài thêm"))
        guard hasConfig, container != nil || client != nil, let conn = try? MySQLConnection.open(paths: paths) else {
            steps.append(SetupStep(id: "read", title: "Đọc thử", ok: hasConfig && running ? false : nil, detail: hasConfig ? "Chưa kết nối được" : "—"))
            return steps
        }
        for (table, sql) in [("conversation_turns", "SELECT COUNT(*) FROM conversation_turns;")] + tables.map({ ($0, "SELECT COUNT(*) FROM \($0);") }) {
            do {
                let n = try conn.run(sql: sql, timeout: 10).trimmingCharacters(in: .whitespacesAndNewlines)
                steps.append(SetupStep(id: table, title: table, ok: true, detail: "\(n) dòng"))
            } catch {
                steps.append(SetupStep(id: table, title: table, ok: false, detail: error.localizedDescription))
            }
        }
        return steps
    }
}
