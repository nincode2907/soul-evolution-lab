import Foundation

/// «Xem giao diện» của project web (chủ sở hữu 09/12/2026): coder của Lingora báo nhiều vòng liền «không có công cụ trình duyệt
/// nên mới chỉ build được, chưa xem tận mắt». Project tự nói cách dựng bản xem thử của nó (`scripts/preview.sh`, nhận
/// `PREVIEW_PORT`, `PREVIEW_API_PORT`, `PREVIEW_DATA_DIR`) và các màn cần chụp (`scripts/screens.json`); lab giữ một công cụ
/// chung `~/.soul-lab/tools/lab-shot` (Playwright) dựng bản xem thử của cây mã hiện tại, chụp, rồi tắt.
/// Coder gọi cùng lệnh đó để tự nhìn ảnh; lab gọi nó sau lệnh kiểm để có ảnh không phụ thuộc lời tự báo.
public enum LabShot {
    /// Khớp bản Chromium/WebKit đã có trong `~/Library/Caches/ms-playwright` (chromium-1248, webkit-2370).
    public static let playwrightVersion = "1.64.1"
    public static let previewScript = "scripts/preview.sh"
    public static let screensFile = "scripts/screens.json"

    public static func toolDir(_ paths: LabPaths) -> URL {
        paths.rootDir.appendingPathComponent("tools/lab-shot", isDirectory: true)
    }

    public static func shotsDir(_ paths: LabPaths) -> URL {
        paths.rootDir.appendingPathComponent("shots", isDirectory: true)
    }

    /// The project knows how to run a preview of one of its trees.
    public static func isAvailable(repo: String) -> Bool {
        FileManager.default.fileExists(atPath: URL(fileURLWithPath: repo).appendingPathComponent(previewScript).path)
    }

    /// The last 20 ports of the project's Dev Hub block (Lingora: 16280–16299), away from the ports the app and its coders use.
    public static func ports(projectId: String, registry: DevHubRegistry? = DevHubRegistry.load()) -> ClosedRange<Int>? {
        guard let block = registry?.projects.first(where: { $0.id == projectId })?.portBlock else { return nil }
        return max(block.lowerBound, block.upperBound - 19)...block.upperBound
    }

    /// Writes the scripts every time (a lab update reaches them) and installs Playwright once. Returns the command's path.
    @discardableResult
    public static func install(_ paths: LabPaths) throws -> URL {
        let dir = toolDir(paths)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let files: [(String, String)] = [("package.json", packageJSON), ("shot.mjs", shotScript), ("lab-shot.sh", wrapperScript)]
        for (name, text) in files {
            let url = dir.appendingPathComponent(name)
            if (try? String(contentsOf: url, encoding: .utf8)) != text {
                try text.write(to: url, atomically: true, encoding: .utf8)
            }
        }
        let installed = dir.appendingPathComponent("node_modules/playwright/package.json")
        let wanted = "\"version\": \"\(playwrightVersion)\""
        if !((try? String(contentsOf: installed, encoding: .utf8))?.contains(wanted) ?? false) {
            let out = try ProcessRunner.run(executable: "/bin/sh", arguments: ["-c", "npm install --no-audit --no-fund"],
                                            cwd: dir.path, extraEnv: ["PLAYWRIGHT_SKIP_BROWSER_DOWNLOAD": "1"], timeoutSeconds: 300)
            guard out.exitCode == 0 else {
                throw LabShotError.install(String((out.stderr + out.stdout).suffix(600)))
            }
        }
        return dir.appendingPathComponent("lab-shot.sh")
    }

    /// The exact line a coder runs inside its worktree.
    public static func command(paths: LabPaths, ports: ClosedRange<Int>) -> String {
        "LAB_SHOT_PORTS=\"\(ports.lowerBound) \(ports.upperBound)\" sh '\(toolDir(paths).appendingPathComponent("lab-shot.sh").path)'"
    }

    /// For the brief of a role that writes code.
    public static func briefSection(command: String) -> String {
        """
        ## Xem giao diện (công cụ của My Lab)
        Project này dựng được bản xem thử của cây mã hiện tại. Sau khi sửa phần giao diện, chạy trong thư mục worktree:

            \(command)

        Lệnh dựng bản xem thử (dữ liệu là bản sao, không phải dữ liệu thật; lần đầu có thể mất vài phút vì biên dịch máy chủ), chụp các màn \
        trong `\(screensFile)` ở khung điện thoại và máy tính, in đường dẫn từng ảnh PNG kèm lỗi console, request hỏng và tràn ngang, rồi tự tắt.
        Chỉ chụp một phần: thêm `--only id,id`, `--viewports mobile` hoặc `--routes "/#/grammar/12"`.
        MỞ các ảnh bằng công cụ Read để tự nhìn: khung điện thoại (390×844) là chính. Sửa đến khi ổn rồi chụp lại.
        Ảnh nằm ngoài repo: không commit ảnh. Trong báo cáo ghi màn nào đã xem trên ảnh và chỗ nào còn chưa ổn.
        Màn mới thì thêm vào `\(screensFile)` để các vòng sau và lab cùng chụp.
        """
    }

    public struct Shot: Codable, Equatable, Sendable, Identifiable {
        public var id: String
        public var name: String
        public var route: String
        public var viewport: String
        public var file: String?
        public var ok: Bool
        public var problems: [String]

        public var key: String { "\(id)-\(viewport)" }
    }

    public struct Manifest: Codable, Equatable, Sendable {
        public var base: String
        public var takenAt: String
        public var shots: [Shot]

        public var problemCount: Int { shots.reduce(0) { $0 + $1.problems.count } }
        public var failedCount: Int { shots.filter { !$0.ok }.count }

        /// «12 ảnh · 3 vấn đề» for the result card.
        public var line: String {
            var parts = ["\(shots.count) ảnh"]
            if failedCount > 0 { parts.append("\(failedCount) màn không chụp được") }
            parts.append(problemCount == 0 ? "không thấy lỗi console hay tràn ngang" : "\(problemCount) vấn đề")
            return parts.joined(separator: " · ")
        }

        public static func load(_ dir: URL) -> Manifest? {
            guard let data = try? Data(contentsOf: dir.appendingPathComponent("manifest.json")) else { return nil }
            return try? JSONDecoder().decode(Manifest.self, from: data)
        }
    }

    /// Item round shots: `artifacts/item-34-r2-shots/`.
    public static func roundDir(_ paths: LabPaths, itemId: Int64, round: Int) -> URL {
        paths.artifactsDir.appendingPathComponent("item-\(itemId)-r\(round)-shots", isDirectory: true)
    }

    /// Runs the tool in `worktree` and returns what it wrote. Never throws for a page problem: those are in the manifest.
    public static func run(paths: LabPaths, worktree: String, ports: ClosedRange<Int>, outDir: URL,
                           arguments: [String] = [], timeoutSeconds: Double = 1500) throws -> (manifest: Manifest?, output: CommandOutput) {
        let tool = try install(paths)
        try? FileManager.default.removeItem(at: outDir)
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
        let out = try ProcessRunner.run(
            executable: "/bin/sh", arguments: [tool.path] + arguments, cwd: worktree,
            extraEnv: ["LAB_SHOT_PORTS": "\(ports.lowerBound) \(ports.upperBound)", "LAB_SHOT_OUT": outDir.path],
            timeoutSeconds: timeoutSeconds,
            liveLogURL: outDir.appendingPathComponent("lab-shot.log"))
        return (Manifest.load(outDir), out)
    }
}

public enum LabShotError: LocalizedError {
    case install(String)

    public var errorDescription: String? {
        switch self {
        case .install(let detail): return "Không cài được Playwright cho công cụ chụp màn: \(detail)"
        }
    }
}

extension LabShot {
    static let packageJSON = """
    {
      "name": "lab-shot",
      "private": true,
      "type": "module",
      "dependencies": { "playwright": "\(playwrightVersion)" }
    }

    """

    // BEGIN shot.mjs
    static let shotScript = ##"""
    // My Lab · chụp màn một bản xem thử đang chạy bằng Playwright, theo scripts/screens.json của project.
    // Ngoài các thao tác khai trong screens.json, không bấm hay gõ gì trên trang.
    //   node shot.mjs --base http://127.0.0.1:16280 --spec screens.json --out DIR
    //                 [--only id,id] [--viewports mobile,desktop] [--routes "/#/a,/#/b"]
    // Ghi DIR/manifest.json và in một dòng cho mỗi ảnh.
    import fs from 'node:fs';
    import path from 'node:path';
    import { chromium, webkit } from 'playwright';

    const argv = process.argv.slice(2);
    const opt = {};
    for (let i = 0; i < argv.length; i++) {
      if (!argv[i].startsWith('--')) continue;
      const next = argv[i + 1];
      opt[argv[i].slice(2)] = next !== undefined && !next.startsWith('--') ? (i++, next) : 'true';
    }
    const list = (s) => (s ? String(s).split(',').map((x) => x.trim()).filter(Boolean) : null);

    const base = (opt.base || '').replace(/\/$/, '');
    const out = path.resolve(opt.out || 'shots');
    const spec = opt.spec && fs.existsSync(opt.spec) ? JSON.parse(fs.readFileSync(opt.spec, 'utf8')) : { viewports: {}, targets: [] };
    const viewports = Object.keys(spec.viewports || {}).length
      ? spec.viewports
      : { mobile: { width: 390, height: 844, deviceScaleFactor: 2, mobile: true }, desktop: { width: 1440, height: 900 } };
    const onlyIds = list(opt.only);
    const onlyVps = list(opt.viewports);
    const settleMs = Number(opt.settle || 500);

    let targets = (spec.targets || []).filter((t) => !onlyIds || onlyIds.includes(t.id));
    const extra = list(opt.routes) || [];
    extra.forEach((route, i) => {
      targets.push({ id: `route-${i + 1}`, name: route, route, viewports: Object.keys(viewports) });
    });
    if (opt.routes && !opt.only) targets = targets.filter((t) => t.id.startsWith('route-'));

    fs.mkdirSync(out, { recursive: true });
    const engines = { chromium, webkit };
    const shots = [];

    async function act(page, a) {
      const t = a.timeoutMs || 5000;
      switch (a.type) {
        case 'click': return page.click(a.selector, { timeout: t });
        case 'fill': return page.fill(a.selector, a.value, { timeout: t });
        case 'press': return page.press(a.selector, a.key, { timeout: t });
        case 'wait': return page.waitForTimeout(Math.min(a.ms || 0, 3000));
        case 'waitFor': return page.waitForSelector(a.selector, { state: a.state || 'visible', timeout: t });
        case 'hover': return page.hover(a.selector, { timeout: t });
        case 'scrollIntoView': return page.locator(a.selector).first().scrollIntoViewIfNeeded({ timeout: t });
        case 'selectOption': return page.selectOption(a.selector, a.value, { timeout: t });
        default: throw new Error(`thao tác lạ: ${a.type}`);
      }
    }

    for (const [vpId, vp] of Object.entries(viewports)) {
      if (onlyVps && !onlyVps.includes(vpId)) continue;
      const mine = targets.filter((t) => (t.viewports || Object.keys(viewports)).includes(vpId));
      if (!mine.length) continue;
      const engine = engines[vp.engine || 'chromium'] || chromium;
      const browser = await engine.launch();
      const context = await browser.newContext({
        viewport: { width: vp.width, height: vp.height },
        deviceScaleFactor: vp.deviceScaleFactor || 1,
        isMobile: Boolean(vp.mobile) && engine === chromium,
        hasTouch: Boolean(vp.mobile),
        locale: 'vi-VN',
      });
      for (const t of mine) {
        const page = await context.newPage();
        const problems = [];
        page.on('console', (m) => { if (m.type() === 'error') problems.push(`console: ${m.text()}`.slice(0, 400)); });
        page.on('pageerror', (e) => problems.push(`lỗi JS: ${e.message}`.slice(0, 400)));
        page.on('requestfailed', (r) => problems.push(`request hỏng: ${r.method()} ${r.url()} (${r.failure()?.errorText || ''})`.slice(0, 400)));
        page.on('response', (r) => { if (r.status() >= 400) problems.push(`HTTP ${r.status()}: ${r.request().method()} ${r.url()}`.slice(0, 400)); });
        const file = path.join(out, `${t.id}-${vpId}.png`);
        let ok = true;
        try {
          await page.goto(base + t.route, { waitUntil: 'networkidle', timeout: 30000 });
          for (const a of t.actions || []) await act(page, a);
          await page.waitForTimeout(settleMs);
          const overflow = await page.evaluate(() => document.documentElement.scrollWidth - window.innerWidth);
          if (overflow > 1) problems.push(`tràn ngang ${overflow}px (trang rộng hơn khung nhìn)`);
          await page.screenshot({ path: file, fullPage: (t.captureMode || 'fullPage') === 'fullPage' });
        } catch (e) {
          ok = false;
          problems.push(`không chụp được: ${String(e.message || e).split('\n')[0]}`.slice(0, 400));
          try { await page.screenshot({ path: file }); } catch { /* trang không mở được */ }
        }
        const shot = { id: t.id, name: t.name || t.id, route: t.route, viewport: vpId, file: fs.existsSync(file) ? file : null, ok, problems };
        shots.push(shot);
        console.log(`${ok && !problems.length ? '✓' : ok ? '!' : '✗'} ${shot.name} · ${vpId} → ${shot.file || '(không có ảnh)'}${problems.length ? `\n    ${problems.join('\n    ')}` : ''}`);
        await page.close();
      }
      await browser.close();
    }

    fs.writeFileSync(path.join(out, 'manifest.json'), JSON.stringify({ base, takenAt: new Date().toISOString(), shots }, null, 2));
    console.log(`manifest: ${path.join(out, 'manifest.json')}`);
    process.exit(shots.length && shots.every((s) => !s.ok) ? 1 : 0);
    """##
    // END shot.mjs

    // BEGIN lab-shot.sh
    static let wrapperScript = ##"""
    #!/bin/sh
    # My Lab · chạy bản xem thử của cây mã hiện tại (scripts/preview.sh của project), chụp màn rồi tắt.
    #   lab-shot.sh [--only id,id] [--viewports mobile,desktop] [--routes "/#/a,/#/b"]
    # Biến: LAB_SHOT_PORTS="thấp cao" (khoảng cổng được dùng), LAB_SHOT_OUT (thư mục ảnh), LAB_SHOT_WAIT (giây chờ bản xem thử, mặc định 900).
    # In đường dẫn từng ảnh PNG; ảnh nằm ngoài repo, không commit.
    set -u
    TOOL=$(cd "$(dirname "$0")" && pwd)
    ROOT=$(git rev-parse --show-toplevel 2>/dev/null) || { echo "Chạy lệnh này trong repo của project." >&2; exit 2; }
    PREVIEW="$ROOT/scripts/preview.sh"
    SPEC="$ROOT/scripts/screens.json"
    [ -f "$PREVIEW" ] || { echo "Project chưa có scripts/preview.sh: không dựng được bản xem thử." >&2; exit 2; }

    set -- ${LAB_SHOT_PORTS:-16280 16299} "$@"
    LO=$1; HI=$2; shift 2
    listening() { nc -z 127.0.0.1 "$1" >/dev/null 2>&1; }
    PORT=""
    p=$LO
    while [ "$p" -lt "$HI" ]; do
      if ! listening "$p" && ! listening $((p + 1)); then PORT=$p; break; fi
      p=$((p + 2))
    done
    [ -n "$PORT" ] || { echo "Hết cổng trống trong $LO–$HI." >&2; exit 2; }

    KEY=$(printf '%s' "$ROOT" | shasum | cut -c1-10)
    STAMP=$(date +%Y%m%d-%H%M%S)
    OUT=${LAB_SHOT_OUT:-$TOOL/../../shots/$(basename "$ROOT")/$STAMP}
    mkdir -p "$OUT"
    OUT=$(cd "$OUT" && pwd)
    LOG="$OUT/preview.log"
    DATA=${LAB_SHOT_DATA:-${TMPDIR:-/tmp}/lab-shot-data-$KEY}

    echo "Dựng bản xem thử ở cổng $PORT (log: $LOG)"
    PREVIEW_PORT=$PORT PREVIEW_API_PORT=$((PORT + 1)) PREVIEW_DATA_DIR="$DATA" sh "$PREVIEW" >"$LOG" 2>&1 &
    PID=$!
    stop() { kill "$PID" 2>/dev/null; wait "$PID" 2>/dev/null; }
    trap stop EXIT
    trap 'exit 143' INT TERM

    WAIT=${LAB_SHOT_WAIT:-900}
    start=$(date +%s)
    until curl -sf "http://127.0.0.1:$PORT/" >/dev/null 2>&1; do
      if ! kill -0 "$PID" 2>/dev/null; then
        echo "Bản xem thử dừng trước khi sẵn sàng. Cuối log:" >&2
        tail -30 "$LOG" >&2
        exit 3
      fi
      if [ $(( $(date +%s) - start )) -gt "$WAIT" ]; then
        echo "Quá $WAIT giây mà bản xem thử chưa mở. Cuối log:" >&2
        tail -30 "$LOG" >&2
        exit 3
      fi
      sleep 2
    done

    PLAYWRIGHT_SKIP_BROWSER_DOWNLOAD=1 node "$TOOL/shot.mjs" --base "http://127.0.0.1:$PORT" --spec "$SPEC" --out "$OUT" "$@"
    """##
    // END lab-shot.sh
}
