import Foundation
import SQLite3

public enum LabDBError: Error, LocalizedError {
    case openFailed(String)
    case execFailed(String)
    case invalidTransition(String)
    case notFound(String)

    public var errorDescription: String? {
        switch self {
        case .openFailed(let m): return "Không mở được SQLite: \(m)"
        case .execFailed(let m): return "Lỗi SQLite: \(m)"
        case .invalidTransition(let m): return "Chuyển trạng thái không hợp lệ: \(m)"
        case .notFound(let m): return "Không tìm thấy: \(m)"
        }
    }
}

private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

public final class LabDatabase: @unchecked Sendable {
    private var db: OpaquePointer?
    private let lock = NSLock()
    public let path: String

    public init(path: String) throws {
        self.path = path
        if path != ":memory:" {
            let dir = URL(fileURLWithPath: path).deletingLastPathComponent()
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        }
        var handle: OpaquePointer?
        if sqlite3_open_v2(path, &handle, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil) != SQLITE_OK {
            let msg = handle.map { String(cString: sqlite3_errmsg($0)) } ?? "unknown"
            sqlite3_close(handle)
            throw LabDBError.openFailed(msg)
        }
        self.db = handle
        try migrate()
    }

    deinit {
        if let db { sqlite3_close(db) }
    }

    private func exec(_ sql: String) throws {
        var errMsg: UnsafeMutablePointer<CChar>?
        if sqlite3_exec(db, sql, nil, nil, &errMsg) != SQLITE_OK {
            let msg = errMsg.map { String(cString: $0) } ?? "unknown"
            sqlite3_free(errMsg)
            throw LabDBError.execFailed("\(msg) [SQL: \(sql.prefix(120))]")
        }
    }

    /// Deletes an item and every row that points at it (any table with an `item_id` column), in one transaction.
    /// The owner confirms this in the UI; worktrees are not touched here.
    public func deleteItem(id: Int64) throws {
        lock.lock(); defer { lock.unlock() }
        func strings(_ sql: String) -> [String] {
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
            defer { sqlite3_finalize(stmt) }
            var out: [String] = []
            while sqlite3_step(stmt) == SQLITE_ROW { out.append(String(cString: sqlite3_column_text(stmt, 0))) }
            return out
        }
        var sql = "BEGIN; PRAGMA defer_foreign_keys = ON;"
        for t in strings("SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite_%' AND name != 'item';")
        where strings("SELECT name FROM pragma_table_info('\(t)');").contains("item_id") {
            sql += "DELETE FROM \(t) WHERE item_id = \(id);"
        }
        sql += "DELETE FROM item WHERE id = \(id); COMMIT;"
        do { try exec(sql) } catch { try? exec("ROLLBACK;"); throw error }
    }

    private func scalarInt(_ sql: String) -> Int? {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_finalize(stmt) }
        return sqlite3_step(stmt) == SQLITE_ROW ? Int(sqlite3_column_int64(stmt, 0)) : nil
    }

    /// A call that belongs to no ticket (project profile, commit proposals, «Sửa My Lab»…) is recorded with no item. The first version of the
    /// `job` table demanded a real item, so those rows were refused and their cost never showed. SQLite cannot relax a column in place:
    /// the table is rebuilt with the same rows. A failure leaves the old table as it was (the app still runs, as before).
    private func relaxJobItemColumn() {
        guard scalarInt("SELECT \"notnull\" FROM pragma_table_info('job') WHERE name = 'item_id';") == 1 else { return }
        let cols = "id, project_id, item_id, kind, state, provider, model, effort, cwd, log_path, started_at, ended_at, exit_code, tokens_in, tokens_out, duration_ms, tokens_cached, cost_usd"
        _ = try? exec("PRAGMA foreign_keys = OFF;")
        do {
            try exec("""
            BEGIN;
            CREATE TABLE job_new (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                project_id TEXT NOT NULL REFERENCES project(id),
                item_id INTEGER REFERENCES item(id),
                kind TEXT NOT NULL,
                state TEXT NOT NULL,
                provider TEXT NOT NULL,
                model TEXT NOT NULL,
                effort TEXT,
                cwd TEXT NOT NULL,
                log_path TEXT NOT NULL,
                started_at TEXT NOT NULL,
                ended_at TEXT,
                exit_code INTEGER,
                tokens_in INTEGER NOT NULL DEFAULT 0,
                tokens_out INTEGER NOT NULL DEFAULT 0,
                duration_ms INTEGER NOT NULL DEFAULT 0,
                tokens_cached INTEGER NOT NULL DEFAULT 0,
                cost_usd REAL NOT NULL DEFAULT 0
            );
            INSERT INTO job_new (\(cols)) SELECT \(cols) FROM job;
            DROP TABLE job;
            ALTER TABLE job_new RENAME TO job;
            COMMIT;
            """)
        } catch {
            _ = try? exec("ROLLBACK;")
        }
        _ = try? exec("PRAGMA foreign_keys = ON;")
    }

    private func migrate() throws {
        lock.lock()
        defer { lock.unlock() }

        try exec("PRAGMA journal_mode = WAL;")
        try exec("PRAGMA foreign_keys = ON;")

        try exec("""
        CREATE TABLE IF NOT EXISTS project (
            id TEXT PRIMARY KEY,
            name TEXT NOT NULL,
            repo_path TEXT NOT NULL,
            default_branch TEXT NOT NULL DEFAULT 'main',
            rules_files_json TEXT NOT NULL DEFAULT '[]',
            verify_commands_json TEXT NOT NULL DEFAULT '{}',
            priority INTEGER NOT NULL DEFAULT 1,
            plugins_json TEXT NOT NULL DEFAULT '[]',
            data_policy TEXT NOT NULL DEFAULT 'ask_first',
            enabled INTEGER NOT NULL DEFAULT 1,
            created_at TEXT NOT NULL
        );

        CREATE TABLE IF NOT EXISTS item (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            project_id TEXT NOT NULL REFERENCES project(id),
            slug TEXT NOT NULL,
            title TEXT NOT NULL,
            summary TEXT NOT NULL DEFAULT '',
            kind TEXT NOT NULL DEFAULT 'fix',
            state TEXT NOT NULL DEFAULT 'draft',
            base_commit TEXT,
            branch TEXT,
            worktree_path TEXT,
            current_plan_id INTEGER,
            created_at TEXT NOT NULL,
            updated_at TEXT NOT NULL,
            closed_at TEXT
        );

        CREATE TABLE IF NOT EXISTS item_event (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            project_id TEXT NOT NULL REFERENCES project(id),
            item_id INTEGER NOT NULL REFERENCES item(id),
            at TEXT NOT NULL,
            from_state TEXT NOT NULL,
            to_state TEXT NOT NULL,
            actor TEXT NOT NULL,
            note TEXT NOT NULL DEFAULT '',
            payload_hash TEXT
        );

        CREATE TABLE IF NOT EXISTS evidence_ref (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            project_id TEXT NOT NULL REFERENCES project(id),
            item_id INTEGER NOT NULL REFERENCES item(id),
            ref TEXT NOT NULL,
            type TEXT NOT NULL,
            snapshot_text TEXT NOT NULL,
            added_at TEXT NOT NULL
        );

        CREATE TABLE IF NOT EXISTS plan (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            project_id TEXT NOT NULL REFERENCES project(id),
            item_id INTEGER NOT NULL REFERENCES item(id),
            version INTEGER NOT NULL DEFAULT 1,
            mode TEXT NOT NULL DEFAULT 'single',
            status TEXT NOT NULL DEFAULT 'ready',
            card_text TEXT NOT NULL,
            card_hash TEXT NOT NULL,
            approved_at TEXT,
            token_cap INTEGER NOT NULL DEFAULT 500000,
            created_at TEXT NOT NULL
        );

        CREATE TABLE IF NOT EXISTS packet (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            project_id TEXT NOT NULL REFERENCES project(id),
            item_id INTEGER NOT NULL REFERENCES item(id),
            kind TEXT NOT NULL,
            provider TEXT NOT NULL,
            model TEXT NOT NULL,
            path TEXT NOT NULL,
            sha256 TEXT NOT NULL,
            bytes INTEGER NOT NULL,
            has_owner_text INTEGER NOT NULL DEFAULT 0,
            preview_ack_at TEXT,
            sent_at TEXT,
            created_at TEXT NOT NULL
        );

        CREATE TABLE IF NOT EXISTS job (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            project_id TEXT NOT NULL REFERENCES project(id),
            item_id INTEGER REFERENCES item(id),
            kind TEXT NOT NULL,
            state TEXT NOT NULL,
            provider TEXT NOT NULL,
            model TEXT NOT NULL,
            effort TEXT,
            cwd TEXT NOT NULL,
            log_path TEXT NOT NULL,
            started_at TEXT NOT NULL,
            ended_at TEXT,
            exit_code INTEGER,
            tokens_in INTEGER NOT NULL DEFAULT 0,
            tokens_out INTEGER NOT NULL DEFAULT 0,
            duration_ms INTEGER NOT NULL DEFAULT 0
        );

        CREATE TABLE IF NOT EXISTS result_card (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            project_id TEXT NOT NULL REFERENCES project(id),
            item_id INTEGER NOT NULL REFERENCES item(id),
            diff_stat TEXT NOT NULL,
            patch_path TEXT NOT NULL,
            verify_summary TEXT NOT NULL,
            verdict TEXT NOT NULL,
            reasons TEXT NOT NULL DEFAULT '',
            decision TEXT,
            decided_at TEXT,
            merge_commit TEXT,
            created_at TEXT NOT NULL
        );

        CREATE TABLE IF NOT EXISTS memory_review (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            project_id TEXT NOT NULL REFERENCES project(id),
            candidate_id INTEGER NOT NULL,
            verdict TEXT NOT NULL,
            note TEXT NOT NULL DEFAULT '',
            reviewed_at TEXT NOT NULL,
            UNIQUE(project_id, candidate_id)
        );

        CREATE TABLE IF NOT EXISTS policy_event (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            project_id TEXT NOT NULL REFERENCES project(id),
            provider TEXT NOT NULL,
            model TEXT NOT NULL,
            decision TEXT NOT NULL,
            at TEXT NOT NULL
        );

        CREATE TABLE IF NOT EXISTS setting (
            project_id TEXT NOT NULL DEFAULT '_global',
            key TEXT NOT NULL,
            value TEXT NOT NULL,
            PRIMARY KEY (project_id, key)
        );

        CREATE TABLE IF NOT EXISTS variant_review (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            project_id TEXT NOT NULL REFERENCES project(id),
            variant_id TEXT NOT NULL,
            verdict TEXT NOT NULL,
            reviewed_at TEXT NOT NULL,
            UNIQUE(project_id, variant_id)
        );

        CREATE TABLE IF NOT EXISTS measurement (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            project_id TEXT NOT NULL REFERENCES project(id),
            item_id INTEGER NOT NULL REFERENCES item(id),
            phase TEXT NOT NULL,
            commit_hash TEXT NOT NULL,
            score INTEGER NOT NULL,
            total INTEGER NOT NULL,
            per_case_json TEXT NOT NULL,
            result_path TEXT NOT NULL,
            recorded_at TEXT NOT NULL
        );
        """)

        // Idempotent column upgrades for existing ~/.soul-lab/lab.sqlite files
        _ = try? exec("ALTER TABLE item ADD COLUMN cycle_number INTEGER NOT NULL DEFAULT 1;")
        _ = try? exec("ALTER TABLE item ADD COLUMN sub_round INTEGER NOT NULL DEFAULT 0;")
        _ = try? exec("ALTER TABLE measurement ADD COLUMN suite TEXT NOT NULL DEFAULT 'base';")
        _ = try? exec("ALTER TABLE measurement ADD COLUMN detail_json TEXT NOT NULL DEFAULT '';")
        _ = try? exec("ALTER TABLE job ADD COLUMN tokens_cached INTEGER NOT NULL DEFAULT 0;")
        _ = try? exec("ALTER TABLE job ADD COLUMN cost_usd REAL NOT NULL DEFAULT 0;")
        relaxJobItemColumn()
        // One append-only table for everything a round records beyond the item itself: permits, budget ledger, chunk results,
        // test/ratchet/lead evidence, review findings and their dispositions, waivers, plan meta. Typed wrappers live in RoundLedger.
        try exec("""
        CREATE TABLE IF NOT EXISTS round_record (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            project_id TEXT NOT NULL,
            item_id INTEGER NOT NULL DEFAULT 0,
            kind TEXT NOT NULL,
            key TEXT NOT NULL DEFAULT '',
            payload_json TEXT NOT NULL,
            created_at TEXT NOT NULL
        );
        CREATE INDEX IF NOT EXISTS round_record_item ON round_record(item_id, kind);
        CREATE INDEX IF NOT EXISTS round_record_kind ON round_record(project_id, kind, created_at);
        """)
        try exec("""
        CREATE TABLE IF NOT EXISTS review (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            project_id TEXT NOT NULL REFERENCES project(id),
            item_id INTEGER NOT NULL REFERENCES item(id),
            sub_round INTEGER NOT NULL DEFAULT 0,
            provider TEXT NOT NULL,
            model TEXT NOT NULL,
            commit_hash TEXT NOT NULL,
            verdict TEXT NOT NULL,
            text TEXT NOT NULL,
            created_at TEXT NOT NULL
        );
        """)
    }

    // MARK: - Helpers

    private func nowISO() -> String {
        ISO8601DateFormatter().string(from: Date())
    }

    private func bindText(_ stmt: OpaquePointer?, _ idx: Int32, _ value: String?) {
        if let value {
            sqlite3_bind_text(stmt, idx, value, -1, SQLITE_TRANSIENT)
        } else {
            sqlite3_bind_null(stmt, idx)
        }
    }

    private func colText(_ stmt: OpaquePointer?, _ idx: Int32) -> String {
        guard let ptr = sqlite3_column_text(stmt, idx) else { return "" }
        return String(cString: ptr)
    }

    private func colOptionalText(_ stmt: OpaquePointer?, _ idx: Int32) -> String? {
        guard sqlite3_column_type(stmt, idx) != SQLITE_NULL,
              let ptr = sqlite3_column_text(stmt, idx) else { return nil }
        return String(cString: ptr)
    }

    private func colOptionalInt64(_ stmt: OpaquePointer?, _ idx: Int32) -> Int64? {
        guard sqlite3_column_type(stmt, idx) != SQLITE_NULL else { return nil }
        return sqlite3_column_int64(stmt, idx)
    }

    private func colOptionalInt(_ stmt: OpaquePointer?, _ idx: Int32) -> Int? {
        guard sqlite3_column_type(stmt, idx) != SQLITE_NULL else { return nil }
        return Int(sqlite3_column_int(stmt, idx))
    }

    // MARK: - Projects

    public func upsertProject(_ project: Project) throws {
        lock.lock(); defer { lock.unlock() }
        let sql = """
        INSERT INTO project (id, name, repo_path, default_branch, rules_files_json, verify_commands_json, priority, plugins_json, data_policy, enabled, created_at)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT(id) DO UPDATE SET
            name = excluded.name,
            repo_path = excluded.repo_path,
            default_branch = excluded.default_branch,
            rules_files_json = excluded.rules_files_json,
            verify_commands_json = excluded.verify_commands_json,
            priority = excluded.priority,
            plugins_json = excluded.plugins_json,
            data_policy = excluded.data_policy,
            enabled = excluded.enabled;
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            throw LabDBError.execFailed(String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(stmt) }

        let rulesJSON = (try? String(data: JSONEncoder().encode(project.rulesFiles), encoding: .utf8)) ?? "[]"
        let verifyJSON = (try? String(data: JSONEncoder().encode(project.verifyCommands), encoding: .utf8)) ?? "{}"
        let pluginsJSON = (try? String(data: JSONEncoder().encode(project.plugins), encoding: .utf8)) ?? "[]"

        bindText(stmt, 1, project.id)
        bindText(stmt, 2, project.name)
        bindText(stmt, 3, project.repoPath)
        bindText(stmt, 4, project.defaultBranch)
        bindText(stmt, 5, rulesJSON)
        bindText(stmt, 6, verifyJSON)
        sqlite3_bind_int(stmt, 7, Int32(project.priority))
        bindText(stmt, 8, pluginsJSON)
        bindText(stmt, 9, project.dataPolicy.rawValue)
        sqlite3_bind_int(stmt, 10, project.enabled ? 1 : 0)
        bindText(stmt, 11, project.createdAt)

        guard sqlite3_step(stmt) == SQLITE_DONE else {
            throw LabDBError.execFailed(String(cString: sqlite3_errmsg(db)))
        }
    }

    public func listProjects() throws -> [Project] {
        lock.lock(); defer { lock.unlock() }
        let sql = "SELECT id, name, repo_path, default_branch, rules_files_json, verify_commands_json, priority, plugins_json, data_policy, enabled, created_at FROM project ORDER BY priority ASC, created_at ASC;"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            throw LabDBError.execFailed(String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(stmt) }

        var results: [Project] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            let rules = (try? JSONDecoder().decode([String].self, from: Data(colText(stmt, 4).utf8))) ?? []
            let verify = (try? JSONDecoder().decode([String: String].self, from: Data(colText(stmt, 5).utf8))) ?? [:]
            let plugins = (try? JSONDecoder().decode([String].self, from: Data(colText(stmt, 7).utf8))) ?? []
            let policy = DataPolicy(rawValue: colText(stmt, 8)) ?? .askFirst
            results.append(Project(
                id: colText(stmt, 0),
                name: colText(stmt, 1),
                repoPath: colText(stmt, 2),
                defaultBranch: colText(stmt, 3),
                rulesFiles: rules,
                verifyCommands: verify,
                priority: Int(sqlite3_column_int(stmt, 6)),
                plugins: plugins,
                dataPolicy: policy,
                enabled: sqlite3_column_int(stmt, 9) != 0,
                createdAt: colText(stmt, 10)
            ))
        }
        return results
    }

    /// Verify commands of the first lab build. `smoke` ran inside the live `app` container (main's code, not the
    /// worktree's) and `base-suite` spent a real-model run that the "Đo Sau" button repeats.
    static let legacySoulCoreVerifyCommands: [String: String] = [
        "smoke": "docker compose exec -T app php artisan soul:smoke --only=chat",
        "base-suite": "bash scripts/eval/base-suite.sh",
    ]

    /// Checks the worktree's own code without a model and without touching running containers:
    /// PHP syntax of every source file, in a throwaway container with the worktree mounted read-only.
    public static let defaultSoulCoreVerifyCommands: [String: String] = [
        "php-lint": #"docker run --rm -v "$PWD:/src:ro" -w /src soulcore-p0-app sh -c 'find app config routes database tests -name "*.php" -print0 | xargs -0 -n1 -P4 php -l >/dev/null'"#,
    ]

    public func seedDefaultSoulCoreIfNeeded(soulCorePath: String = NSHomeDirectory() + "/Desktop/workspace/personal/soul-core") throws {
        let existing = try listProjects()
        if !existing.isEmpty {
            for var project in existing where project.verifyCommands == Self.legacySoulCoreVerifyCommands {
                project.verifyCommands = Self.defaultSoulCoreVerifyCommands
                try upsertProject(project)
            }
            return
        }
        let rules = SoulEvolutionParser.discoverRuleFiles(repoPath: soulCorePath)
        let project = Project(
            id: "soulcore",
            name: "SoulCore",
            repoPath: soulCorePath,
            defaultBranch: "main",
            rulesFiles: rules,
            verifyCommands: Self.defaultSoulCoreVerifyCommands,
            priority: 1,
            plugins: ["evolution"],
            dataPolicy: .askFirst,
            enabled: true
        )
        try upsertProject(project)
    }

    // MARK: - Items & Append-Only Events

    public func nextCycleNumber(projectId: String) -> Int {
        lock.lock(); defer { lock.unlock() }
        let sql = "SELECT COALESCE(MAX(cycle_number), 0) FROM item WHERE project_id = ? AND state = 'merged';"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return 1 }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, projectId)
        guard sqlite3_step(stmt) == SQLITE_ROW else { return 1 }
        return Int(sqlite3_column_int(stmt, 0)) + 1
    }

    public func incrementSubRound(itemId: Int64) throws -> Int {
        lock.lock(); defer { lock.unlock() }
        let upd = "UPDATE item SET sub_round = sub_round + 1, updated_at = ? WHERE id = ?;"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, upd, -1, &stmt, nil) == SQLITE_OK else {
            throw LabDBError.execFailed(String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, nowISO())
        sqlite3_bind_int64(stmt, 2, itemId)
        guard sqlite3_step(stmt) == SQLITE_DONE else {
            throw LabDBError.execFailed(String(cString: sqlite3_errmsg(db)))
        }
        let sel = "SELECT sub_round FROM item WHERE id = ?;"
        var s2: OpaquePointer?
        var out = 1
        if sqlite3_prepare_v2(db, sel, -1, &s2, nil) == SQLITE_OK {
            sqlite3_bind_int64(s2, 1, itemId)
            if sqlite3_step(s2) == SQLITE_ROW { out = Int(sqlite3_column_int(s2, 0)) }
            sqlite3_finalize(s2)
        }
        return out
    }

    /// The description of a ticket that holds several issues is rebuilt when one of them is moved to a later ticket.
    public func updateItemSummary(id: Int64, summary: String) throws {
        lock.lock(); defer { lock.unlock() }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "UPDATE item SET summary = ?, updated_at = ? WHERE id = ?;", -1, &stmt, nil) == SQLITE_OK else {
            throw LabDBError.execFailed(String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, summary)
        bindText(stmt, 2, nowISO())
        sqlite3_bind_int64(stmt, 3, id)
        guard sqlite3_step(stmt) == SQLITE_DONE else { throw LabDBError.execFailed(String(cString: sqlite3_errmsg(db))) }
    }

    public func createItem(projectId: String, title: String, summary: String, kind: ItemKind, baseCommit: String? = nil, cycleNumber: Int? = nil) throws -> ImprovementItem {
        let cycle = cycleNumber ?? nextCycleNumber(projectId: projectId)
        lock.lock(); defer { lock.unlock() }
        let now = nowISO()
        let slug = LabPaths.slugify(title)
        let sql = """
        INSERT INTO item (project_id, slug, title, summary, kind, state, cycle_number, sub_round, base_commit, created_at, updated_at)
        VALUES (?, ?, ?, ?, ?, 'draft', ?, 0, ?, ?, ?);
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            throw LabDBError.execFailed(String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, projectId)
        bindText(stmt, 2, slug)
        bindText(stmt, 3, title)
        bindText(stmt, 4, summary)
        bindText(stmt, 5, kind.rawValue)
        sqlite3_bind_int(stmt, 6, Int32(cycle))
        bindText(stmt, 7, baseCommit)
        bindText(stmt, 8, now)
        bindText(stmt, 9, now)
        guard sqlite3_step(stmt) == SQLITE_DONE else {
            throw LabDBError.execFailed(String(cString: sqlite3_errmsg(db)))
        }
        let id = sqlite3_last_insert_rowid(db)
        try insertEventUnlocked(projectId: projectId, itemId: id, from: "none", to: ItemState.draft.rawValue, actor: "owner", note: "Tạo mục cải tiến (Đợt \(cycle))", payloadHash: nil)
        return ImprovementItem(
            id: id,
            projectId: projectId,
            slug: slug,
            title: title,
            summary: summary,
            kind: kind,
            state: .draft,
            cycleNumber: cycle,
            subRound: 0,
            baseCommit: baseCommit,
            createdAt: now,
            updatedAt: now
        )
    }

    /// A note in a ticket's history that does not change its state.
    public func addEvent(projectId: String, itemId: Int64, from: String, to: String, actor: String, note: String) throws {
        lock.lock(); defer { lock.unlock() }
        try insertEventUnlocked(projectId: projectId, itemId: itemId, from: from, to: to, actor: actor, note: note, payloadHash: nil)
    }

    private func insertEventUnlocked(projectId: String, itemId: Int64, from: String, to: String, actor: String, note: String, payloadHash: String?) throws {
        let sql = "INSERT INTO item_event (project_id, item_id, at, from_state, to_state, actor, note, payload_hash) VALUES (?, ?, ?, ?, ?, ?, ?, ?);"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            throw LabDBError.execFailed(String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, projectId)
        sqlite3_bind_int64(stmt, 2, itemId)
        bindText(stmt, 3, nowISO())
        bindText(stmt, 4, from)
        bindText(stmt, 5, to)
        bindText(stmt, 6, actor)
        bindText(stmt, 7, note)
        bindText(stmt, 8, payloadHash)
        guard sqlite3_step(stmt) == SQLITE_DONE else {
            throw LabDBError.execFailed(String(cString: sqlite3_errmsg(db)))
        }
    }

    public func listItems(projectId: String? = nil) throws -> [ImprovementItem] {
        lock.lock(); defer { lock.unlock() }
        let sql: String
        if projectId != nil {
            sql = "SELECT id, project_id, slug, title, summary, kind, state, cycle_number, sub_round, base_commit, branch, worktree_path, current_plan_id, created_at, updated_at, closed_at FROM item WHERE project_id = ? ORDER BY cycle_number DESC, updated_at DESC, id DESC;"
        } else {
            sql = "SELECT id, project_id, slug, title, summary, kind, state, cycle_number, sub_round, base_commit, branch, worktree_path, current_plan_id, created_at, updated_at, closed_at FROM item ORDER BY cycle_number DESC, updated_at DESC, id DESC;"
        }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            throw LabDBError.execFailed(String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(stmt) }
        if let projectId { bindText(stmt, 1, projectId) }

        var rows: [ImprovementItem] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            rows.append(ImprovementItem(
                id: sqlite3_column_int64(stmt, 0),
                projectId: colText(stmt, 1),
                slug: colText(stmt, 2),
                title: colText(stmt, 3),
                summary: colText(stmt, 4),
                kind: ItemKind(rawValue: colText(stmt, 5)) ?? .fix,
                state: ItemState(rawValue: colText(stmt, 6)) ?? .draft,
                cycleNumber: Int(sqlite3_column_int(stmt, 7)),
                subRound: Int(sqlite3_column_int(stmt, 8)),
                baseCommit: colOptionalText(stmt, 9),
                branch: colOptionalText(stmt, 10),
                worktreePath: colOptionalText(stmt, 11),
                currentPlanId: colOptionalInt64(stmt, 12),
                createdAt: colText(stmt, 13),
                updatedAt: colText(stmt, 14),
                closedAt: colOptionalText(stmt, 15)
            ))
        }
        return rows
    }

    public func getItem(id: Int64) throws -> ImprovementItem {
        let items = try listItems()
        guard let item = items.first(where: { $0.id == id }) else {
            throw LabDBError.notFound("item #\(id)")
        }
        return item
    }

    /// Strict state-machine transition with actor guard (owner-only for approval & merge).
    public func transitionItem(
        id: Int64,
        to target: ItemState,
        actor: String,
        note: String = "",
        payloadHash: String? = nil,
        branch: String? = nil,
        worktreePath: String? = nil,
        baseCommit: String? = nil,
        currentPlanId: Int64? = nil
    ) throws {
        let item = try getItem(id: id)

        // Hard invariant: only "owner" may approve plans or merge/discard results.
        if (target == .planApproved || target == .merged || target == .discarded) && actor != "owner" {
            throw LabDBError.invalidTransition("Chỉ chủ sở hữu (owner) mới được chuyển sang \(target.rawValue)")
        }
        // Hard invariant: never jump directly to working without plan_approved.
        if target == .working && item.state != .planApproved && item.state != .resultReady && item.state != .pausedLimit {
            throw LabDBError.invalidTransition("Không thể chuyển từ \(item.state.rawValue) sang working khi chưa duyệt kế hoạch")
        }
        // Hard invariant: never jump directly to merged without result_ready.
        if target == .merged && item.state != .resultReady {
            throw LabDBError.invalidTransition("Chỉ được Merge từ trạng thái result_ready (hiện tại: \(item.state.rawValue))")
        }

        lock.lock(); defer { lock.unlock() }
        let now = nowISO()
        let closedAt: String? = target.isTerminal ? now : item.closedAt
        let sql = """
        UPDATE item SET
            state = ?,
            branch = COALESCE(?, branch),
            worktree_path = COALESCE(?, worktree_path),
            base_commit = COALESCE(?, base_commit),
            current_plan_id = COALESCE(?, current_plan_id),
            updated_at = ?,
            closed_at = ?
        WHERE id = ?;
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            throw LabDBError.execFailed(String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, target.rawValue)
        bindText(stmt, 2, branch)
        bindText(stmt, 3, worktreePath)
        bindText(stmt, 4, baseCommit)
        if let currentPlanId {
            sqlite3_bind_int64(stmt, 5, currentPlanId)
        } else {
            sqlite3_bind_null(stmt, 5)
        }
        bindText(stmt, 6, now)
        bindText(stmt, 7, closedAt)
        sqlite3_bind_int64(stmt, 8, id)

        guard sqlite3_step(stmt) == SQLITE_DONE else {
            throw LabDBError.execFailed(String(cString: sqlite3_errmsg(db)))
        }
        try insertEventUnlocked(
            projectId: item.projectId,
            itemId: id,
            from: item.state.rawValue,
            to: target.rawValue,
            actor: actor,
            note: note,
            payloadHash: payloadHash
        )
    }

    public func listItemEvents(itemId: Int64) throws -> [ItemEvent] {
        lock.lock(); defer { lock.unlock() }
        let sql = "SELECT id, project_id, item_id, at, from_state, to_state, actor, note, payload_hash FROM item_event WHERE item_id = ? ORDER BY id ASC;"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            throw LabDBError.execFailed(String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_int64(stmt, 1, itemId)
        var events: [ItemEvent] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            events.append(ItemEvent(
                id: sqlite3_column_int64(stmt, 0),
                projectId: colText(stmt, 1),
                itemId: sqlite3_column_int64(stmt, 2),
                at: colText(stmt, 3),
                fromState: colText(stmt, 4),
                toState: colText(stmt, 5),
                actor: colText(stmt, 6),
                note: colText(stmt, 7),
                payloadHash: colOptionalText(stmt, 8)
            ))
        }
        return events
    }

    // MARK: - Evidence, Plans, Packets, Jobs, ResultCards

    public func addEvidence(projectId: String, itemId: Int64, ref: String, type: String, snapshotText: String) throws {
        lock.lock(); defer { lock.unlock() }
        let sql = "INSERT INTO evidence_ref (project_id, item_id, ref, type, snapshot_text, added_at) VALUES (?, ?, ?, ?, ?, ?);"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            throw LabDBError.execFailed(String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, projectId)
        sqlite3_bind_int64(stmt, 2, itemId)
        bindText(stmt, 3, ref)
        bindText(stmt, 4, type)
        bindText(stmt, 5, snapshotText)
        bindText(stmt, 6, nowISO())
        guard sqlite3_step(stmt) == SQLITE_DONE else {
            throw LabDBError.execFailed(String(cString: sqlite3_errmsg(db)))
        }
    }

    public func listEvidence(itemId: Int64) throws -> [EvidenceRef] {
        lock.lock(); defer { lock.unlock() }
        let sql = "SELECT id, project_id, item_id, ref, type, snapshot_text, added_at FROM evidence_ref WHERE item_id = ? ORDER BY id ASC;"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            throw LabDBError.execFailed(String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_int64(stmt, 1, itemId)
        var out: [EvidenceRef] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            out.append(EvidenceRef(
                id: sqlite3_column_int64(stmt, 0),
                projectId: colText(stmt, 1),
                itemId: sqlite3_column_int64(stmt, 2),
                ref: colText(stmt, 3),
                type: colText(stmt, 4),
                snapshotText: colText(stmt, 5),
                addedAt: colText(stmt, 6)
            ))
        }
        return out
    }

    public func savePacket(projectId: String, itemId: Int64, kind: String, provider: String, model: String, path: String, sha256: String, bytes: Int, hasOwnerText: Bool) throws -> PacketRecord {
        lock.lock(); defer { lock.unlock() }
        let now = nowISO()
        let sql = "INSERT INTO packet (project_id, item_id, kind, provider, model, path, sha256, bytes, has_owner_text, created_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?);"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            throw LabDBError.execFailed(String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, projectId)
        sqlite3_bind_int64(stmt, 2, itemId)
        bindText(stmt, 3, kind)
        bindText(stmt, 4, provider)
        bindText(stmt, 5, model)
        bindText(stmt, 6, path)
        bindText(stmt, 7, sha256)
        sqlite3_bind_int(stmt, 8, Int32(bytes))
        sqlite3_bind_int(stmt, 9, hasOwnerText ? 1 : 0)
        bindText(stmt, 10, now)
        guard sqlite3_step(stmt) == SQLITE_DONE else {
            throw LabDBError.execFailed(String(cString: sqlite3_errmsg(db)))
        }
        return PacketRecord(
            id: sqlite3_last_insert_rowid(db),
            projectId: projectId,
            itemId: itemId,
            kind: kind,
            provider: provider,
            model: model,
            path: path,
            sha256: sha256,
            bytes: bytes,
            hasOwnerText: hasOwnerText,
            previewAckAt: nil,
            sentAt: nil,
            createdAt: now
        )
    }

    public func acknowledgePacket(id: Int64) throws {
        lock.lock(); defer { lock.unlock() }
        let sql = "UPDATE packet SET preview_ack_at = ? WHERE id = ?;"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            throw LabDBError.execFailed(String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, nowISO())
        sqlite3_bind_int64(stmt, 2, id)
        guard sqlite3_step(stmt) == SQLITE_DONE else {
            throw LabDBError.execFailed(String(cString: sqlite3_errmsg(db)))
        }
    }

    public func savePlan(projectId: String, itemId: Int64, mode: PlanMode, cardText: String, tokenCap: Int = 500_000) throws -> PlanRecord {
        lock.lock(); defer { lock.unlock() }
        let now = nowISO()
        let hash = LabPaths.sha256Hex(cardText)
        let verSql = "SELECT COALESCE(MAX(version), 0) + 1 FROM plan WHERE item_id = ?;"
        var vStmt: OpaquePointer?
        var version = 1
        if sqlite3_prepare_v2(db, verSql, -1, &vStmt, nil) == SQLITE_OK {
            sqlite3_bind_int64(vStmt, 1, itemId)
            if sqlite3_step(vStmt) == SQLITE_ROW {
                version = Int(sqlite3_column_int(vStmt, 0))
            }
            sqlite3_finalize(vStmt)
        }

        let sql = "INSERT INTO plan (project_id, item_id, version, mode, status, card_text, card_hash, token_cap, created_at) VALUES (?, ?, ?, ?, 'ready', ?, ?, ?, ?);"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            throw LabDBError.execFailed(String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, projectId)
        sqlite3_bind_int64(stmt, 2, itemId)
        sqlite3_bind_int(stmt, 3, Int32(version))
        bindText(stmt, 4, mode.rawValue)
        bindText(stmt, 5, cardText)
        bindText(stmt, 6, hash)
        sqlite3_bind_int(stmt, 7, Int32(tokenCap))
        bindText(stmt, 8, now)
        guard sqlite3_step(stmt) == SQLITE_DONE else {
            throw LabDBError.execFailed(String(cString: sqlite3_errmsg(db)))
        }
        return PlanRecord(
            id: sqlite3_last_insert_rowid(db),
            projectId: projectId,
            itemId: itemId,
            version: version,
            mode: mode,
            status: "ready",
            cardText: cardText,
            cardHash: hash,
            approvedAt: nil,
            tokenCap: tokenCap,
            createdAt: now
        )
    }

    public func latestPlan(itemId: Int64) throws -> PlanRecord? {
        lock.lock(); defer { lock.unlock() }
        let sql = "SELECT id, project_id, item_id, version, mode, status, card_text, card_hash, approved_at, token_cap, created_at FROM plan WHERE item_id = ? ORDER BY version DESC LIMIT 1;"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            throw LabDBError.execFailed(String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_int64(stmt, 1, itemId)
        guard sqlite3_step(stmt) == SQLITE_ROW else { return nil }
        return PlanRecord(
            id: sqlite3_column_int64(stmt, 0),
            projectId: colText(stmt, 1),
            itemId: sqlite3_column_int64(stmt, 2),
            version: Int(sqlite3_column_int(stmt, 3)),
            mode: PlanMode(rawValue: colText(stmt, 4)) ?? .single,
            status: colText(stmt, 5),
            cardText: colText(stmt, 6),
            cardHash: colText(stmt, 7),
            approvedAt: colOptionalText(stmt, 8),
            tokenCap: Int(sqlite3_column_int(stmt, 9)),
            createdAt: colText(stmt, 10)
        )
    }

    public func markPlanApproved(planId: Int64) throws {
        lock.lock(); defer { lock.unlock() }
        let sql = "UPDATE plan SET status = 'approved', approved_at = ? WHERE id = ?;"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            throw LabDBError.execFailed(String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, nowISO())
        sqlite3_bind_int64(stmt, 2, planId)
        guard sqlite3_step(stmt) == SQLITE_DONE else {
            throw LabDBError.execFailed(String(cString: sqlite3_errmsg(db)))
        }
    }

    /// `itemId` 0 = a call that belongs to no ticket: stored with no item (read back as 0). `startedAt` / `endedAt` are for rebuilding
    /// a record from its log; otherwise both are now.
    public func recordJob(projectId: String, itemId: Int64, kind: String, state: String, provider: String, model: String, effort: String?, cwd: String, logPath: String, exitCode: Int?, tokensIn: Int, tokensOut: Int, durationMs: Int, tokensCached: Int = 0, costUSD: Double = 0, startedAt: String? = nil, endedAt: String? = nil) throws {
        lock.lock(); defer { lock.unlock() }
        let now = nowISO()
        let sql = "INSERT INTO job (project_id, item_id, kind, state, provider, model, effort, cwd, log_path, started_at, ended_at, exit_code, tokens_in, tokens_out, duration_ms, tokens_cached, cost_usd) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            throw LabDBError.execFailed(String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, projectId)
        if itemId == 0 { sqlite3_bind_null(stmt, 2) } else { sqlite3_bind_int64(stmt, 2, itemId) }
        bindText(stmt, 3, kind)
        bindText(stmt, 4, state)
        bindText(stmt, 5, provider)
        bindText(stmt, 6, model)
        bindText(stmt, 7, effort)
        bindText(stmt, 8, cwd)
        bindText(stmt, 9, logPath)
        bindText(stmt, 10, startedAt ?? now)
        bindText(stmt, 11, endedAt ?? startedAt ?? now)
        if let exitCode { sqlite3_bind_int(stmt, 12, Int32(exitCode)) } else { sqlite3_bind_null(stmt, 12) }
        sqlite3_bind_int(stmt, 13, Int32(tokensIn))
        sqlite3_bind_int(stmt, 14, Int32(tokensOut))
        sqlite3_bind_int(stmt, 15, Int32(durationMs))
        sqlite3_bind_int(stmt, 16, Int32(tokensCached))
        sqlite3_bind_double(stmt, 17, costUSD)
        guard sqlite3_step(stmt) == SQLITE_DONE else {
            throw LabDBError.execFailed(String(cString: sqlite3_errmsg(db)))
        }
    }

    public func listJobs(projectId: String? = nil, limit: Int = 50) throws -> [JobRecord] {
        lock.lock(); defer { lock.unlock() }
        let sql = projectId == nil
            ? "SELECT id, project_id, item_id, kind, state, provider, model, effort, cwd, log_path, started_at, ended_at, exit_code, tokens_in, tokens_out, duration_ms, tokens_cached, cost_usd FROM job ORDER BY id DESC LIMIT ?;"
            : "SELECT id, project_id, item_id, kind, state, provider, model, effort, cwd, log_path, started_at, ended_at, exit_code, tokens_in, tokens_out, duration_ms, tokens_cached, cost_usd FROM job WHERE project_id = ? ORDER BY id DESC LIMIT ?;"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            throw LabDBError.execFailed(String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(stmt) }
        if let projectId {
            bindText(stmt, 1, projectId)
            sqlite3_bind_int(stmt, 2, Int32(limit))
        } else {
            sqlite3_bind_int(stmt, 1, Int32(limit))
        }
        var rows: [JobRecord] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            rows.append(JobRecord(
                id: sqlite3_column_int64(stmt, 0),
                projectId: colText(stmt, 1),
                itemId: sqlite3_column_int64(stmt, 2),
                kind: colText(stmt, 3),
                state: colText(stmt, 4),
                provider: colText(stmt, 5),
                model: colText(stmt, 6),
                effort: colOptionalText(stmt, 7),
                cwd: colText(stmt, 8),
                logPath: colText(stmt, 9),
                startedAt: colText(stmt, 10),
                endedAt: colOptionalText(stmt, 11),
                exitCode: colOptionalInt(stmt, 12),
                tokensIn: Int(sqlite3_column_int(stmt, 13)),
                tokensOut: Int(sqlite3_column_int(stmt, 14)),
                durationMs: Int(sqlite3_column_int(stmt, 15)),
                tokensCached: Int(sqlite3_column_int(stmt, 16)),
                costUSD: sqlite3_column_double(stmt, 17)
            ))
        }
        return rows
    }

    public func saveResultCard(projectId: String, itemId: Int64, diffStat: String, patchPath: String, verifySummary: String, verdict: String, reasons: String) throws -> ResultCard {
        lock.lock(); defer { lock.unlock() }
        let now = nowISO()
        let sql = "INSERT INTO result_card (project_id, item_id, diff_stat, patch_path, verify_summary, verdict, reasons, created_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?);"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            throw LabDBError.execFailed(String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, projectId)
        sqlite3_bind_int64(stmt, 2, itemId)
        bindText(stmt, 3, diffStat)
        bindText(stmt, 4, patchPath)
        bindText(stmt, 5, verifySummary)
        bindText(stmt, 6, verdict)
        bindText(stmt, 7, reasons)
        bindText(stmt, 8, now)
        guard sqlite3_step(stmt) == SQLITE_DONE else {
            throw LabDBError.execFailed(String(cString: sqlite3_errmsg(db)))
        }
        return ResultCard(
            id: sqlite3_last_insert_rowid(db),
            projectId: projectId,
            itemId: itemId,
            diffStat: diffStat,
            patchPath: patchPath,
            verifySummary: verifySummary,
            verdict: verdict,
            reasons: reasons,
            decision: nil,
            decidedAt: nil,
            mergeCommit: nil,
            createdAt: now
        )
    }

    public func latestResultCard(itemId: Int64) throws -> ResultCard? {
        lock.lock(); defer { lock.unlock() }
        let sql = "SELECT id, project_id, item_id, diff_stat, patch_path, verify_summary, verdict, reasons, decision, decided_at, merge_commit, created_at FROM result_card WHERE item_id = ? ORDER BY id DESC LIMIT 1;"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            throw LabDBError.execFailed(String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_int64(stmt, 1, itemId)
        guard sqlite3_step(stmt) == SQLITE_ROW else { return nil }
        return ResultCard(
            id: sqlite3_column_int64(stmt, 0),
            projectId: colText(stmt, 1),
            itemId: sqlite3_column_int64(stmt, 2),
            diffStat: colText(stmt, 3),
            patchPath: colText(stmt, 4),
            verifySummary: colText(stmt, 5),
            verdict: colText(stmt, 6),
            reasons: colText(stmt, 7),
            decision: colOptionalText(stmt, 8),
            decidedAt: colOptionalText(stmt, 9),
            mergeCommit: colOptionalText(stmt, 10),
            createdAt: colText(stmt, 11)
        )
    }

    public func decideResultCard(cardId: Int64, decision: String, mergeCommit: String?) throws {
        lock.lock(); defer { lock.unlock() }
        let sql = "UPDATE result_card SET decision = ?, decided_at = ?, merge_commit = ? WHERE id = ?;"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            throw LabDBError.execFailed(String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, decision)
        bindText(stmt, 2, nowISO())
        bindText(stmt, 3, mergeCommit)
        sqlite3_bind_int64(stmt, 4, cardId)
        guard sqlite3_step(stmt) == SQLITE_DONE else {
            throw LabDBError.execFailed(String(cString: sqlite3_errmsg(db)))
        }
    }

    // MARK: - Memory Reviews (đúng / oan)

    public func setMemoryReview(projectId: String, candidateId: Int64, verdict: String, note: String = "") throws {
        lock.lock(); defer { lock.unlock() }
        let sql = """
        INSERT INTO memory_review (project_id, candidate_id, verdict, note, reviewed_at)
        VALUES (?, ?, ?, ?, ?)
        ON CONFLICT(project_id, candidate_id) DO UPDATE SET
            verdict = excluded.verdict,
            note = excluded.note,
            reviewed_at = excluded.reviewed_at;
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            throw LabDBError.execFailed(String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, projectId)
        sqlite3_bind_int64(stmt, 2, candidateId)
        bindText(stmt, 3, verdict)
        bindText(stmt, 4, note)
        bindText(stmt, 5, nowISO())
        guard sqlite3_step(stmt) == SQLITE_DONE else {
            throw LabDBError.execFailed(String(cString: sqlite3_errmsg(db)))
        }
    }

    public func listMemoryReviews(projectId: String) throws -> [Int64: MemoryReview] {
        lock.lock(); defer { lock.unlock() }
        let sql = "SELECT id, project_id, candidate_id, verdict, note, reviewed_at FROM memory_review WHERE project_id = ?;"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            throw LabDBError.execFailed(String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, projectId)
        var map: [Int64: MemoryReview] = [:]
        while sqlite3_step(stmt) == SQLITE_ROW {
            let cid = sqlite3_column_int64(stmt, 2)
            map[cid] = MemoryReview(
                id: sqlite3_column_int64(stmt, 0),
                projectId: colText(stmt, 1),
                candidateId: cid,
                verdict: colText(stmt, 3),
                note: colText(stmt, 4),
                reviewedAt: colText(stmt, 5)
            )
        }
        return map
    }

    // MARK: - Policy Events & Settings

    public func recordPolicyEvent(projectId: String, provider: String, model: String, decision: String) throws {
        lock.lock(); defer { lock.unlock() }
        let sql = "INSERT INTO policy_event (project_id, provider, model, decision, at) VALUES (?, ?, ?, ?, ?);"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            throw LabDBError.execFailed(String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, projectId)
        bindText(stmt, 2, provider)
        bindText(stmt, 3, model)
        bindText(stmt, 4, decision)
        bindText(stmt, 5, nowISO())
        guard sqlite3_step(stmt) == SQLITE_DONE else {
            throw LabDBError.execFailed(String(cString: sqlite3_errmsg(db)))
        }
    }

    public func isPolicyApproved(projectId: String, provider: String, model: String) throws -> Bool {
        lock.lock(); defer { lock.unlock() }
        let sql = "SELECT decision FROM policy_event WHERE project_id = ? AND provider = ? AND (model = ? OR model = '*') ORDER BY id DESC LIMIT 1;"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            throw LabDBError.execFailed(String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, projectId)
        bindText(stmt, 2, provider)
        bindText(stmt, 3, model)
        guard sqlite3_step(stmt) == SQLITE_ROW else { return false }
        return colText(stmt, 0) == "allow"
    }

    public func setSetting(projectId: String = "_global", key: String, value: String) throws {
        lock.lock(); defer { lock.unlock() }
        let sql = "INSERT INTO setting (project_id, key, value) VALUES (?, ?, ?) ON CONFLICT(project_id, key) DO UPDATE SET value = excluded.value;"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            throw LabDBError.execFailed(String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, projectId)
        bindText(stmt, 2, key)
        bindText(stmt, 3, value)
        guard sqlite3_step(stmt) == SQLITE_DONE else {
            throw LabDBError.execFailed(String(cString: sqlite3_errmsg(db)))
        }
    }

    public func getSetting(projectId: String = "_global", key: String) -> String? {
        lock.lock(); defer { lock.unlock() }
        let sql = "SELECT value FROM setting WHERE project_id = ? AND key = ? LIMIT 1;"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, projectId)
        bindText(stmt, 2, key)
        guard sqlite3_step(stmt) == SQLITE_ROW else { return nil }
        return colText(stmt, 0)
    }

    // MARK: - Variant Reviews (Q11) & Base Suite Measurements

    public func setVariantReview(projectId: String, variantId: String, verdict: String) throws {
        lock.lock(); defer { lock.unlock() }
        let sql = """
        INSERT INTO variant_review (project_id, variant_id, verdict, reviewed_at)
        VALUES (?, ?, ?, ?)
        ON CONFLICT(project_id, variant_id) DO UPDATE SET
            verdict = excluded.verdict,
            reviewed_at = excluded.reviewed_at;
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            throw LabDBError.execFailed(String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, projectId)
        bindText(stmt, 2, variantId)
        bindText(stmt, 3, verdict)
        bindText(stmt, 4, nowISO())
        guard sqlite3_step(stmt) == SQLITE_DONE else {
            throw LabDBError.execFailed(String(cString: sqlite3_errmsg(db)))
        }
    }

    public func listVariantReviews(projectId: String) throws -> [String: VariantReview] {
        lock.lock(); defer { lock.unlock() }
        let sql = "SELECT project_id, variant_id, verdict, reviewed_at FROM variant_review WHERE project_id = ?;"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            throw LabDBError.execFailed(String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, projectId)
        var map: [String: VariantReview] = [:]
        while sqlite3_step(stmt) == SQLITE_ROW {
            let vid = colText(stmt, 1)
            map[vid] = VariantReview(projectId: colText(stmt, 0), variantId: vid, verdict: colText(stmt, 2), reviewedAt: colText(stmt, 3))
        }
        return map
    }

    public func saveMeasurement(projectId: String, itemId: Int64, run: BaseSuiteRun) throws {
        lock.lock(); defer { lock.unlock() }
        let perCaseJSON = (try? String(data: JSONEncoder().encode(run.perCase), encoding: .utf8)) ?? "{}"
        let detailJSON = run.detail.flatMap { try? String(data: JSONEncoder().encode($0), encoding: .utf8) } ?? ""
        let sql = "INSERT INTO measurement (project_id, item_id, phase, commit_hash, score, total, per_case_json, result_path, recorded_at, suite, detail_json) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            throw LabDBError.execFailed(String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, projectId)
        sqlite3_bind_int64(stmt, 2, itemId)
        bindText(stmt, 3, run.phase)
        bindText(stmt, 4, run.commit)
        sqlite3_bind_int(stmt, 5, Int32(run.score))
        sqlite3_bind_int(stmt, 6, Int32(run.total))
        bindText(stmt, 7, perCaseJSON)
        bindText(stmt, 8, run.resultPath)
        bindText(stmt, 9, run.recordedAt)
        bindText(stmt, 10, run.suite)
        bindText(stmt, 11, detailJSON)
        guard sqlite3_step(stmt) == SQLITE_DONE else {
            throw LabDBError.execFailed(String(cString: sqlite3_errmsg(db)))
        }
    }

    public func listMeasurements(itemId: Int64) throws -> [BaseSuiteRun] {
        lock.lock(); defer { lock.unlock() }
        let sql = "SELECT phase, commit_hash, score, total, per_case_json, result_path, recorded_at, suite, detail_json FROM measurement WHERE item_id = ? ORDER BY id ASC;"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            throw LabDBError.execFailed(String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_int64(stmt, 1, itemId)
        var out: [BaseSuiteRun] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            let perCase = (try? JSONDecoder().decode([String: Bool].self, from: Data(colText(stmt, 4).utf8))) ?? [:]
            out.append(BaseSuiteRun(
                phase: colText(stmt, 0),
                commit: colText(stmt, 1),
                score: Int(sqlite3_column_int(stmt, 2)),
                total: Int(sqlite3_column_int(stmt, 3)),
                perCase: perCase,
                resultPath: colText(stmt, 5),
                recordedAt: colText(stmt, 6),
                suite: colText(stmt, 7),
                detail: try? JSONDecoder().decode(RunDetail.self, from: Data(colText(stmt, 8).utf8))
            ))
        }
        return out
    }

    // MARK: - Independent reviews

    public func saveReview(projectId: String, itemId: Int64, subRound: Int, provider: String, model: String, commit: String, verdict: String, text: String) throws -> ReviewRecord {
        lock.lock(); defer { lock.unlock() }
        let now = nowISO()
        let sql = "INSERT INTO review (project_id, item_id, sub_round, provider, model, commit_hash, verdict, text, created_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?);"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            throw LabDBError.execFailed(String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, projectId)
        sqlite3_bind_int64(stmt, 2, itemId)
        sqlite3_bind_int(stmt, 3, Int32(subRound))
        bindText(stmt, 4, provider)
        bindText(stmt, 5, model)
        bindText(stmt, 6, commit)
        bindText(stmt, 7, verdict)
        bindText(stmt, 8, text)
        bindText(stmt, 9, now)
        guard sqlite3_step(stmt) == SQLITE_DONE else {
            throw LabDBError.execFailed(String(cString: sqlite3_errmsg(db)))
        }
        return ReviewRecord(
            id: sqlite3_last_insert_rowid(db), projectId: projectId, itemId: itemId, subRound: subRound,
            provider: provider, model: model, commit: commit, verdict: verdict, text: text, createdAt: now
        )
    }

    public func listReviews(itemId: Int64) throws -> [ReviewRecord] {
        lock.lock(); defer { lock.unlock() }
        let sql = "SELECT id, project_id, item_id, sub_round, provider, model, commit_hash, verdict, text, created_at FROM review WHERE item_id = ? ORDER BY id ASC;"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            throw LabDBError.execFailed(String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_int64(stmt, 1, itemId)
        var out: [ReviewRecord] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            out.append(ReviewRecord(
                id: sqlite3_column_int64(stmt, 0),
                projectId: colText(stmt, 1),
                itemId: sqlite3_column_int64(stmt, 2),
                subRound: Int(sqlite3_column_int(stmt, 3)),
                provider: colText(stmt, 4),
                model: colText(stmt, 5),
                commit: colText(stmt, 6),
                verdict: colText(stmt, 7),
                text: colText(stmt, 8),
                createdAt: colText(stmt, 9)
            ))
        }
        return out
    }

    /// The provider and model of the last successful `implement` job of an item, if any.
    public func lastImplementer(itemId: Int64) throws -> (provider: String, model: String)? {
        lock.lock(); defer { lock.unlock() }
        let sql = "SELECT provider, model FROM job WHERE item_id = ? AND kind = 'implement' AND state = 'succeeded' ORDER BY id DESC LIMIT 1;"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            throw LabDBError.execFailed(String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_int64(stmt, 1, itemId)
        guard sqlite3_step(stmt) == SQLITE_ROW else { return nil }
        return (colText(stmt, 0), colText(stmt, 1))
    }

    // MARK: - Round records (append-only)

    public struct RoundRecord: Equatable, Sendable, Identifiable {
        public let id: Int64
        public let projectId: String
        public let itemId: Int64
        public let kind: String
        public let key: String
        public let payloadJSON: String
        public let createdAt: String
    }

    @discardableResult
    public func appendRecord(projectId: String, itemId: Int64 = 0, kind: String, key: String = "", payloadJSON: String) throws -> RoundRecord {
        lock.lock(); defer { lock.unlock() }
        let now = nowISO()
        let sql = "INSERT INTO round_record (project_id, item_id, kind, key, payload_json, created_at) VALUES (?, ?, ?, ?, ?, ?);"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            throw LabDBError.execFailed(String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, projectId)
        sqlite3_bind_int64(stmt, 2, itemId)
        bindText(stmt, 3, kind)
        bindText(stmt, 4, key)
        bindText(stmt, 5, payloadJSON)
        bindText(stmt, 6, now)
        guard sqlite3_step(stmt) == SQLITE_DONE else {
            throw LabDBError.execFailed(String(cString: sqlite3_errmsg(db)))
        }
        return RoundRecord(id: sqlite3_last_insert_rowid(db), projectId: projectId, itemId: itemId, kind: kind, key: key, payloadJSON: payloadJSON, createdAt: now)
    }

    /// Records of one kind, oldest first. `itemId: nil` lists across items of the project (`projectId` nil = every project).
    public func records(kind: String, itemId: Int64? = nil, projectId: String? = nil, sinceISO: String? = nil) throws -> [RoundRecord] {
        lock.lock(); defer { lock.unlock() }
        var sql = "SELECT id, project_id, item_id, kind, key, payload_json, created_at FROM round_record WHERE kind = ?"
        if itemId != nil { sql += " AND item_id = ?" }
        if projectId != nil { sql += " AND project_id = ?" }
        if sinceISO != nil { sql += " AND created_at >= ?" }
        sql += " ORDER BY id ASC;"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            throw LabDBError.execFailed(String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(stmt) }
        var idx: Int32 = 1
        bindText(stmt, idx, kind); idx += 1
        if let itemId { sqlite3_bind_int64(stmt, idx, itemId); idx += 1 }
        if let projectId { bindText(stmt, idx, projectId); idx += 1 }
        if let sinceISO { bindText(stmt, idx, sinceISO); idx += 1 }
        var out: [RoundRecord] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            out.append(RoundRecord(
                id: sqlite3_column_int64(stmt, 0), projectId: colText(stmt, 1), itemId: sqlite3_column_int64(stmt, 2),
                kind: colText(stmt, 3), key: colText(stmt, 4), payloadJSON: colText(stmt, 5), createdAt: colText(stmt, 6)
            ))
        }
        return out
    }

    /// Marks a single-use record as used. Returns false when it was already used (or never existed).
    public func consumeRecord(kind: String, key: String) throws -> Bool {
        lock.lock(); defer { lock.unlock() }
        var existsStmt: OpaquePointer?
        let existsSQL = "SELECT COUNT(*) FROM round_record WHERE kind = ? AND key = ?;"
        guard sqlite3_prepare_v2(db, existsSQL, -1, &existsStmt, nil) == SQLITE_OK else {
            throw LabDBError.execFailed(String(cString: sqlite3_errmsg(db)))
        }
        bindText(existsStmt, 1, kind)
        bindText(existsStmt, 2, key)
        let have = sqlite3_step(existsStmt) == SQLITE_ROW ? Int(sqlite3_column_int(existsStmt, 0)) : 0
        sqlite3_finalize(existsStmt)
        guard have > 0 else { return false }

        var usedStmt: OpaquePointer?
        let usedSQL = "SELECT COUNT(*) FROM round_record WHERE kind = ? AND key = ?;"
        guard sqlite3_prepare_v2(db, usedSQL, -1, &usedStmt, nil) == SQLITE_OK else {
            throw LabDBError.execFailed(String(cString: sqlite3_errmsg(db)))
        }
        bindText(usedStmt, 1, kind + ".used")
        bindText(usedStmt, 2, key)
        let used = sqlite3_step(usedStmt) == SQLITE_ROW ? Int(sqlite3_column_int(usedStmt, 0)) : 0
        sqlite3_finalize(usedStmt)
        if used > 0 { return false }

        var ins: OpaquePointer?
        let insSQL = "INSERT INTO round_record (project_id, item_id, kind, key, payload_json, created_at) VALUES ('_global', 0, ?, ?, '{}', ?);"
        guard sqlite3_prepare_v2(db, insSQL, -1, &ins, nil) == SQLITE_OK else {
            throw LabDBError.execFailed(String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(ins) }
        bindText(ins, 1, kind + ".used")
        bindText(ins, 2, key)
        bindText(ins, 3, nowISO())
        return sqlite3_step(ins) == SQLITE_DONE
    }
}

