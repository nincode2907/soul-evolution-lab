import Foundation
import Testing
@testable import SoulLabKit

/// Owner 09/12/2026: a browser in the lab that runs a project's preview; ⌥E picks an element and the point goes to a ticket.
@Suite("Project browser: points picked on the preview go to the ticket's next code round, and the preview starts and stops")
struct ProjectBrowserTests {
    private static func tempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("browser-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private static func note(_ request: String, item: Int64 = 38) -> UINote {
        UINote(projectId: "language-learn", itemId: item, request: request, route: "/#/", viewport: "390×844", tree: "#34",
               commit: "85821c4abcdef", source: "web/src/App.svelte:54", components: ["web/src/main.js:3"],
               selector: "header > nav > a:nth-of-type(2)", html: "<a href=\"#/grammar\">Ngữ pháp</a>", text: "Ngữ pháp",
               elementImage: "/x/el.png", pageImage: "/x/page.png")
    }

    @Test("A point waits for the next code round once, can be taken back before it is used, and never goes twice")
    func lifecycle() throws {
        let db = try LabDatabase(path: ":memory:")
        try db.upsertProject(Project(id: "language-learn", name: "Lingora", repoPath: "/r"))
        let a = try UINotes.add(db: db, Self.note("Menu gãy chữ hai dòng trên điện thoại"))
        let b = try UINotes.add(db: db, Self.note("Nút to hơn"))
        _ = try UINotes.add(db: db, Self.note("Ý của ticket khác", item: 39))
        #expect(UINotes.pending(db: db, itemId: 38).map(\.request) == [a.request, b.request])

        try UINotes.remove(db: db, b)
        #expect(UINotes.pending(db: db, itemId: 38).map(\.id) == [a.id])
        #expect(UINotes.all(db: db, itemId: 38).count == 1)

        UINotes.markUsed(db: db, [a], round: 2)
        #expect(UINotes.pending(db: db, itemId: 38).isEmpty)
        #expect(UINotes.usedRounds(db: db, itemId: 38) == [a.id: 2])
        #expect(UINotes.all(db: db, itemId: 38).map(\.id) == [a.id], "a used point stays listed")
        #expect(UINotes.pending(db: db, itemId: 39).count == 1)
    }

    @Test("The brief tells the coder where each point is: screen, frame, tree, source, element, images")
    func brief() {
        #expect(UINotes.brief([]).isEmpty)
        let text = UINotes.brief([Self.note("Menu gãy chữ hai dòng"), Self.note("Nút to hơn")])
        #expect(text.hasPrefix("## Ý giao diện sếp ghi trong trình duyệt của lab (2 ý)"))
        #expect(text.contains("UI1. «Menu gãy chữ hai dòng»") && text.contains("UI2. «Nút to hơn»"))
        #expect(text.contains("Màn `/#/` · khung 390×844 · bản #34 (commit 85821c4)"))
        #expect(text.contains("`web/src/App.svelte:54` (trong `web/src/main.js:3`)"))
        #expect(text.contains("Ảnh: phần tử /x/el.png · cả màn /x/page.png"))
        #expect(text.contains("BÁO CÁO TỪNG Ý") && text.contains("UI1: đã sửa"))
    }

    @Test("A source the dev server reports from its own root is found in the tree")
    func resolveSource() throws {
        let tree = try Self.tempDir()
        defer { try? FileManager.default.removeItem(at: tree) }
        try FileManager.default.createDirectory(at: tree.appendingPathComponent("web/src"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: tree.appendingPathComponent("node_modules/src"), withIntermediateDirectories: true)
        try "x".write(to: tree.appendingPathComponent("web/src/App.svelte"), atomically: true, encoding: .utf8)
        try "x".write(to: tree.appendingPathComponent("node_modules/src/App.svelte"), atomically: true, encoding: .utf8)
        #expect(UINotes.resolveLocation(tree: tree.path, loc: "src/App.svelte:49") == "web/src/App.svelte:49")
        #expect(UINotes.resolveLocation(tree: tree.path, loc: "/src/App.svelte:49") == "web/src/App.svelte:49")
        #expect(UINotes.resolveLocation(tree: tree.path, loc: "web/src/App.svelte:7") == "web/src/App.svelte:7")
        #expect(UINotes.resolveLocation(tree: tree.path, loc: "src/Nope.svelte:1") == "src/Nope.svelte:1")
        #expect(UINotes.resolveLocation(tree: tree.path, loc: "") == "")
    }

    @Test("Ports: the first even pair with both free, skipping taken ones")
    func pickPort() {
        let busy: Set<Int> = [16280, 16283]
        #expect(PreviewSession.pickPort(in: 16280...16299, isListening: { busy.contains($0) }) == 16284)
        #expect(PreviewSession.pickPort(in: 16280...16299, taken: [16284], isListening: { busy.contains($0) }) == 16286)
        #expect(PreviewSession.pickPort(in: 16280...16281, isListening: { $0 == 16281 }) == nil)
    }

    @Test("A preview starts from the tree's script, answers on its port, and stop() ends it")
    func session() throws {
        let tree = try Self.tempDir()
        let root = try Self.tempDir()
        defer { try? FileManager.default.removeItem(at: tree); try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: tree.appendingPathComponent("scripts"), withIntermediateDirectories: true)
        // Stands in for a project's preview: serves the data dir it was given on the web port.
        try """
        #!/bin/sh
        echo "port $PREVIEW_PORT api $PREVIEW_API_PORT"
        cd "$PREVIEW_DATA_DIR" && exec python3 -m http.server "$PREVIEW_PORT" --bind 127.0.0.1
        """.write(to: tree.appendingPathComponent("scripts/preview.sh"), atomically: true, encoding: .utf8)
        let paths = LabPaths(rootDir: root)

        let s = try PreviewSession.start(paths: paths, projectId: "p", tree: tree.path, label: "#7", ports: 16290...16293)
        let st = s.waitReady(timeout: 30)
        #expect(st == .ready(URL(string: "http://127.0.0.1:\(s.port)/")!))
        #expect(PreviewSession.dataDir(paths, projectId: "p", label: "#7").lastPathComponent == "p-item-7")
        #expect(s.logTail().contains("port \(s.port) api \(s.port + 1)"))

        s.stop()
        #expect(s.state == .stopped)
        var closed = false
        for _ in 0..<50 where !closed {
            closed = !PortProbe.isListening(s.port)
            if !closed { Thread.sleep(forTimeInterval: 0.1) }
        }
        #expect(closed, "the preview's port is free after stop()")
    }

    @Test("A preview left by a killed run of the app is stopped by the next start, never one this run still owns")
    func orphans() throws {
        let tree = try Self.tempDir()
        let root = try Self.tempDir()
        defer { try? FileManager.default.removeItem(at: tree); try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: tree.appendingPathComponent("scripts"), withIntermediateDirectories: true)
        // Like a real project's script: it stays the parent of its server and stops it on SIGTERM.
        try """
        #!/bin/sh
        cd "$PREVIEW_DATA_DIR" || exit 1
        python3 -m http.server "$PREVIEW_PORT" --bind 127.0.0.1 &
        PY=$!
        trap 'kill $PY; exit 143' TERM
        wait $PY
        """.write(to: tree.appendingPathComponent("scripts/preview.sh"), atomically: true, encoding: .utf8)
        let paths = LabPaths(rootDir: root)
        let s = try PreviewSession.start(paths: paths, projectId: "p", tree: tree.path, label: "main", ports: 16294...16297)
        #expect(s.waitReady(timeout: 30) == .ready(s.url))
        #expect(PreviewSession.reapOrphans(paths) == 0, "a preview this run owns stays")
        #expect(PortProbe.isListening(s.port))

        PreviewSession.forgetOwned()   // as if the app had been killed and started again
        #expect(PreviewSession.reapOrphans(paths) == 1)
        var closed = false
        for _ in 0..<50 where !closed {
            closed = !PortProbe.isListening(s.port)
            if !closed { Thread.sleep(forTimeInterval: 0.1) }
        }
        #expect(closed)
        #expect(PreviewSession.reapOrphans(paths) == 0)
    }

    @Test("A tree without a preview script is refused with a reason")
    func noScript() throws {
        let tree = try Self.tempDir()
        defer { try? FileManager.default.removeItem(at: tree) }
        #expect(throws: PreviewError.self) {
            try PreviewSession.start(paths: LabPaths(rootDir: tree), projectId: "p", tree: tree.path, label: "main", ports: 16290...16299)
        }
    }
}
