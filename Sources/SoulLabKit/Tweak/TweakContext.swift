import Foundation

/// What the model reads for one request: only the region's code, the data it uses, the theme and a map of the repo,
/// instead of searching the whole lab.
public enum TweakContext {
    /// Files a quick change may not touch: the ticket engine, the lab database and «Sửa My Lab» itself.
    /// A change there goes through a full ticket.
    public static let protectedPaths = [
        "Sources/SoulLabKit/ImprovementEngine.swift",
        "Sources/SoulLabKit/ImprovementEngine+Round.swift",
        "Sources/SoulLabKit/LabDatabase.swift",
        "Sources/SoulLabKit/Tweak/",
        "Sources/SoulEvolutionLab/Tweak/",
        "Package.swift",
        "scripts/",
    ]

    /// Views of «Sửa My Lab» itself, inside the protected folder: a quick change may touch them (the owner asks to resize the
    /// window, #27), but he confirms it apart. A broken screen here is the one he fixes things with; its flag and «Quay lại» stay.
    public static let guardedPaths = [
        "Sources/SoulEvolutionLab/Tweak/TweakCenterView.swift",
    ]

    public static func isGuarded(_ path: String) -> Bool { guardedPaths.contains(path) }

    public static func isProtected(_ path: String) -> Bool {
        !isGuarded(path) && protectedPaths.contains { $0.hasSuffix("/") ? path.hasPrefix($0) : path == $0 }
    }

    /// The lab's own repo: where this file was compiled from, when it is still there.
    public static func labRepoPath(compiledFrom file: String = #filePath) -> String? {
        // For trying «Sửa My Lab» on a clone without touching the real repo.
        if let override = ProcessInfo.processInfo.environment["SOUL_LAB_REPO"], !override.isEmpty { return override }
        var url = URL(fileURLWithPath: file)
        for _ in 0..<4 { url.deleteLastPathComponent() }   // Tweak → SoulLabKit → Sources → repo
        let repo = url.path
        return FileManager.default.fileExists(atPath: (repo as NSString).appendingPathComponent("Package.swift")) ? repo : nil
    }

    // MARK: Source of a region

    public struct Snippet: Equatable, Sendable {
        public var path: String
        public var startLine: Int
        public var endLine: Int
        public var declName: String
        public var code: String
        /// Only the head and a window around the region are in `code`.
        public var truncated: Bool = false
    }

    /// The top-level declaration that holds `line` (a `struct … : View` most of the time). A declaration longer than
    /// `maxLines` is cut to its head (stored properties) plus a window around the line.
    public static func snippet(source: String, path: String, line: Int, maxLines: Int = 260, window: Int = 90) -> Snippet {
        let lines = source.components(separatedBy: "\n")
        let target = min(max(line - 1, 0), max(lines.count - 1, 0))
        let declRe = try! NSRegularExpression(pattern: #"^(?:public |private |fileprivate |internal |@MainActor )*(?:final )?(struct|class|enum|extension|protocol|func|actor)\s+([A-Za-z_][A-Za-z0-9_]*)"#)
        func declName(_ s: String) -> String? {
            let ns = s as NSString
            guard let m = declRe.firstMatch(in: s, range: NSRange(location: 0, length: ns.length)) else { return nil }
            return ns.substring(with: m.range(at: 2))
        }
        var start = 0
        var name = ""
        var i = target
        while i >= 0 {
            if let n = declName(lines[i]) { start = i; name = n; break }
            i -= 1
        }
        // The end: braces opened by the declaration close again (strings and comments are rare enough in views to ignore).
        var depth = 0
        var opened = false
        var end = lines.count - 1
        scan: for j in start..<lines.count {
            for ch in lines[j] {
                if ch == "{" { depth += 1; opened = true }
                if ch == "}" { depth -= 1 }
                if opened && depth == 0 { end = j; break scan }
            }
        }
        if end < target { end = min(lines.count - 1, target + window) }
        func numbered(_ range: ClosedRange<Int>) -> String {
            range.map { "\(String(format: "%4d", $0 + 1))  \(lines[$0])" }.joined(separator: "\n")
        }
        if end - start + 1 <= maxLines {
            return Snippet(path: path, startLine: start + 1, endLine: end + 1, declName: name, code: numbered(start...end))
        }
        // Long view: its head (properties before `var body`) and the part around the region.
        var headEnd = start
        for j in start...end where lines[j].contains("var body") { headEnd = j; break }
        headEnd = min(headEnd, start + 60)
        let lo = max(headEnd + 1, target - window)
        let hi = min(end, target + window)
        var code = numbered(start...headEnd)
        if lo > headEnd + 1 { code += "\n      …" }
        if lo <= hi { code += "\n" + numbered(lo...hi) }
        if hi < end { code += "\n      …" }
        return Snippet(path: path, startLine: start + 1, endLine: end + 1, declName: name, code: code, truncated: true)
    }

    /// A region marked where a section is called (`headerSection.editable(…)`, `card(e).editable(…)`): the code of the members
    /// named on that line (`private var headerSection: some View`, `private func card(`), so the model sees the section itself.
    public static func memberSnippets(source: String, path: String, line: Int, maxLines: Int = 220) -> [Snippet] {
        let lines = source.components(separatedBy: "\n")
        guard line >= 1, line <= lines.count else { return [] }
        // The call may sit a few lines above the modifier (`VStack { … }` chains): look at the line and the 3 before it.
        let window = lines[max(0, line - 4)...(line - 1)].joined(separator: "\n")
        let idRe = try! NSRegularExpression(pattern: #"\b([a-z][A-Za-z0-9_]*)\b"#)
        let ns = window as NSString
        var names: [String] = []
        for m in idRe.matches(in: window, range: NSRange(location: 0, length: ns.length)) {
            let n = ns.substring(with: m.range(at: 1))
            if !names.contains(n), !["body", "some", "var", "let", "func", "private", "if", "else", "self"].contains(n) { names.append(n) }
        }
        var out: [Snippet] = []
        for name in names {
            let declRe = try! NSRegularExpression(pattern: #"^\s*(?:private |fileprivate )?(?:var\s+"# + name + #"\s*:\s*some View|func\s+"# + name + #"\s*\()"#)
            guard let idx = lines.firstIndex(where: { declRe.firstMatch(in: $0, range: NSRange(location: 0, length: ($0 as NSString).length)) != nil }),
                  idx + 1 != line else { continue }
            var depth = 0, opened = false, end = idx
            scan: for j in idx..<lines.count {
                for ch in lines[j] {
                    if ch == "{" { depth += 1; opened = true }
                    if ch == "}" { depth -= 1 }
                    if opened && depth == 0 { end = j; break scan }
                }
            }
            end = min(end, idx + maxLines - 1)
            let code = (idx...end).map { "\(String(format: "%4d", $0 + 1))  \(lines[$0])" }.joined(separator: "\n")
            out.append(Snippet(path: path, startLine: idx + 1, endLine: end + 1, declName: name, code: code))
            if out.count >= 3 { break }
        }
        return out
    }

    /// Store members a piece of view code reads (`store.selectedProject`, `store.eco.portfolio`).
    public static func storeMembers(in code: String) -> [String] {
        let re = try! NSRegularExpression(pattern: #"\b(?:store\.eco|store|eco|tweaks)\.([a-zA-Z_][a-zA-Z0-9_]*)"#)
        let ns = code as NSString
        var out: [String] = []
        for m in re.matches(in: code, range: NSRange(location: 0, length: ns.length)) {
            let name = ns.substring(with: m.range(at: 1))
            if name != "eco", !out.contains(name) { out.append(name) }
        }
        return out
    }

    /// Declaration line of each member in the store files: `@Published var portfolio: [PortfolioEntry] = []`.
    public static func declarations(of members: [String], in files: [(path: String, source: String)]) -> [String] {
        var out: [String] = []
        for name in members {
            let re = try! NSRegularExpression(pattern: #"^\s*(?:@Published\s+)?(?:private\(set\)\s+)?(?:public\s+)?(?:var|let|func)\s+"# + NSRegularExpression.escapedPattern(for: name) + #"\b"#)
            outer: for file in files {
                for (n, line) in file.source.components(separatedBy: "\n").enumerated() {
                    if re.firstMatch(in: line, range: NSRange(location: 0, length: (line as NSString).length)) != nil {
                        out.append("\((file.path as NSString).lastPathComponent):\(n + 1)  \(line.trimmingCharacters(in: .whitespaces))")
                        break outer
                    }
                }
            }
        }
        return out
    }

    /// Theme names a change should use instead of new colours: palette entries and view modifiers.
    public static func themeVocabulary(sources: [String]) -> String {
        let re = try! NSRegularExpression(pattern: #"^\s*(?:static\s+(?:let|func)\s+([a-zA-Z]+)|func\s+([a-zA-Z]+)\()"#)
        var names: [String] = []
        for s in sources {
            for line in s.components(separatedBy: "\n") {
                let ns = line as NSString
                guard let m = re.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) else { continue }
                for r in 1...2 where m.range(at: r).location != NSNotFound {
                    let n = ns.substring(with: m.range(at: r))
                    if n != "body", n != "makeBody", !names.contains(n) { names.append(n) }
                }
            }
        }
        return names.joined(separator: ", ")
    }

    /// `TypeName → path:line` for every type of the repo: the model goes straight to a file instead of searching.
    public static func typeIndex(repoPath: String) -> String {
        let root = URL(fileURLWithPath: repoPath).appendingPathComponent("Sources").resolvingSymlinksInPath()
        let base = root.deletingLastPathComponent().path
        guard let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil) else { return "" }
        let re = try! NSRegularExpression(pattern: #"^(?:public |private |fileprivate |@MainActor )*(?:final )?(?:struct|class|enum|protocol|actor)\s+([A-Za-z_][A-Za-z0-9_]*)"#)
        var rows: [String] = []
        for case let url as URL in walker where url.pathExtension == "swift" {
            guard let text = try? String(contentsOf: url, encoding: .utf8) else { continue }
            let full = url.resolvingSymlinksInPath().path
            let rel = full.hasPrefix(base + "/") ? String(full.dropFirst(base.count + 1)) : url.lastPathComponent
            for (n, line) in text.components(separatedBy: "\n").enumerated() {
                let ns = line as NSString
                if let m = re.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) {
                    rows.append("\(ns.substring(with: m.range(at: 1))) → \(rel):\(n + 1)")
                }
            }
        }
        return rows.sorted().joined(separator: "\n")
    }

    // MARK: Lane

    /// Which way a request should go, and why (the owner can change it).
    public static func suggestLane(kind: TweakKind, items: [TweakItem]) -> (lane: TweakLane, reason: String) {
        let anchors = items.compactMap(\.anchor)
        // The whole window's file only lays the window out: a quick fix there could not reach the screen's own files,
        // and a config-only run could not change the window at all — so it wins over a project slot in the same basket.
        if anchors.contains(where: \.isWholeWindow) {
            return (.full, "Cả cửa sổ: chưa rõ chỗ sửa, để kế hoạch xác định.")
        }
        if anchors.contains(where: \.isSlot) {
            return (.config, "Vùng là ô riêng của project: chỉ cần ghi cấu hình, không build lại.")
        }
        let files = Set(anchors.map(\.repoRelativePath))
        if let p = files.first(where: isProtected) {
            return (.full, "Vùng nằm trong phần được bảo vệ (\((p as NSString).lastPathComponent)): đi ticket đầy đủ.")
        }
        let guarded = files.contains(where: isGuarded)
        let text = items.map(\.text).joined(separator: " ").lowercased()
        let heavy = ["logic", "dữ liệu", "database", " db", "luồng", "pipeline", "migrate", "tự động chạy", "quy trình", "thuật toán",
                     "thêm màn", "màn mới", "trang mới", "kiến trúc"]
        if let word = heavy.first(where: { text.contains($0) }) {
            return (.full, "Yêu cầu chạm tới “\(word.trimmingCharacters(in: .whitespaces))”: cần kế hoạch và review.")
        }
        if kind == .bug {
            return (.quick, "Sửa lỗi: viết test tái hiện (nếu lỗi ở phần lõi) rồi sửa, lab build và kiểm.")
        }
        if anchors.isEmpty {
            return (.full, "Không chọn vùng nào: chưa biết sửa ở đâu, để kế hoạch xác định.")
        }
        if files.count > 3 {
            return (.full, "Chạm \(files.count) file khác nhau: rộng hơn một lần sửa nhanh.")
        }
        if guarded {
            return (.quick, "Khung «Sửa My Lab»: sửa nhanh được, sếp xác nhận riêng trước khi áp dụng.")
        }
        return (.quick, "\(anchors.count) vùng trong \(files.count) file: sửa nhanh, lab build và chụp trước/sau.")
    }

    /// Files the change may touch without asking: the region's files; for a bug, any source file.
    public static func allowedFiles(_ request: TweakRequest) -> [String] {
        if request.kind == .bug { return ["Sources/", "Tests/"] }
        return Array(Set(request.items.compactMap { $0.anchor?.repoRelativePath } + request.extraAllowed)).sorted()
    }

    public static func scope(changed: [String], request: TweakRequest) -> (outOfScope: [String], protected: [String], guarded: [String]) {
        let allowed = allowedFiles(request)
        let protected = changed.filter(isProtected)
        let guarded = changed.filter(isGuarded)
        let out = changed.filter { path in
            !isProtected(path) && !isGuarded(path) && !allowed.contains { $0.hasSuffix("/") ? path.hasPrefix($0) : path == $0 }
        }
        return (out, protected, guarded)
    }

    // MARK: Briefs

    public struct Inputs: Sendable {
        public var repoPath: String
        public var rules: [OwnerRule]
        public var history: [TweakRequest]
        public init(repoPath: String, rules: [OwnerRule], history: [TweakRequest]) {
            self.repoPath = repoPath; self.rules = rules; self.history = history
        }
    }

    static func read(_ repo: String, _ rel: String) -> String {
        (try? String(contentsOfFile: (repo as NSString).appendingPathComponent(rel), encoding: .utf8)) ?? ""
    }

    public enum BriefMode: Sendable {
        /// Write the checklist of what to code; touch nothing.
        case plan
        /// Do the job (with the owner's approved checklist when there is one).
        case code
    }

    /// The brief of a quick change or a bug fix.
    public static func quickBrief(_ request: TweakRequest, _ inputs: Inputs, mode: BriefMode = .code) -> String {
        let repo = inputs.repoPath
        var s = """
        # My Lab — \(request.kind == .bug ? "Sửa lỗi" : "Sửa nhanh") #\(request.id)

        Em đang sửa chính app My Lab của sếp: SwiftUI cho macOS 13 trở lên, SwiftPM, hai target `SoulLabKit` (lõi, có test) và
        `SoulEvolutionLab` (giao diện). Thư mục hiện tại là bản tách riêng của repo: sửa thẳng file ở đây, không tạo nhánh, không commit,
        không chạy lệnh build (lab tự build và kiểm sau khi em xong). Chữ hiện cho sếp viết tiếng Việt.

        """
        if request.kind == .bug, let bug = request.bug {
            s += """
            ## Lỗi sếp gặp
            \(bug.error)

            """
            if !bug.ticketState.isEmpty { s += "Trạng thái ticket liên quan: \(bug.ticketState)\n" }
            if !bug.projectId.isEmpty { s += "Project đang chọn: \(bug.projectId)\n" }
            if !bug.commit.isEmpty { s += "Commit đang chạy: \(bug.commit)\n" }
            if !bug.trail.isEmpty {
                s += "\n## Những thao tác cuối của sếp (cũ → mới)\n" + bug.trail.suffix(20).map { "- \($0)" }.joined(separator: "\n") + "\n"
            }
            if !bug.logTail.isEmpty { s += "\n## Đoạn log quanh lỗi\n```\n\(String(bug.logTail.suffix(6000)))\n```\n" }
            if !bug.crashReport.isEmpty { s += "\n## Báo cáo app tự tắt\n```\n\(String(bug.crashReport.prefix(6000)))\n```\n" }
            s += """

            ## Cách sửa lỗi
            1. Tìm nguyên nhân trong mã (bản đồ kiểu → file ở cuối giúp đi thẳng tới file).
            2. Nếu lỗi nằm trong `Sources/SoulLabKit`: viết TRƯỚC một test tái hiện trong `Tests/SoulLabKitTests` (Swift Testing: `@Test`,
               `#expect`) mà trên mã cũ phải hỏng, rồi mới sửa cho test qua. Lab sẽ chạy test đó trên mã cũ và mã mới để chứng minh.
            3. Nếu đây không phải lỗi của My Lab (mạng, CLI hết hạn mức, repo của project, cấu hình máy…): KHÔNG sửa file nào,
               chỉ giải thích nguyên nhân và việc sếp cần làm.

            """
        }
        let items = request.items.filter { !$0.text.isEmpty || $0.anchor != nil }
        if !items.isEmpty {
            s += "## Sếp yêu cầu\n"
            for (n, item) in items.enumerated() {
                if let a = item.anchor {
                    s += "\(n + 1). Vùng “\(a.title)” (`\(a.id)`, \(a.repoRelativePath) dòng \(a.line)): \(item.text)\n"
                } else {
                    s += "\(n + 1). \(item.text)\n"
                }
                if let img = item.beforeImage { s += "   Ảnh vùng lúc sếp yêu cầu: \(img) (mở file ảnh để xem)\n" }
            }
            s += "\n"
        }
        if !request.feedback.isEmpty {
            s += "## Sếp xem bản trước và dặn chỉnh lại\n" + request.feedback.map { "- \($0)" }.joined(separator: "\n") + "\n"
            s += request.freshStart == true
                ? "Bản trước đã bị bỏ: thư mục này là mã mới nhất, CHƯA có bản trước. Làm lại từ đầu theo yêu cầu và các lời dặn trên.\n\n"
                : "Bản trước đã có trong thư mục này (mã hiện tại): sửa tiếp từ đó.\n\n"
        }
        let allowed = allowedFiles(request)
        if request.kind == .change {
            s += """
            ## Phạm vi
            Chỉ sửa: \(allowed.joined(separator: ", ")).
            Bắt buộc sửa file khác thì được, nhưng phải nêu lý do ở câu trả lời: sếp sẽ duyệt riêng phần đó.

            """
        }
        s += "Không đụng (phần chạy ticket, dữ liệu, cơ chế sửa này): " + protectedPaths.joined(separator: ", ") + "\n"
        s += "Riêng giao diện khung «Sửa My Lab» (" + guardedPaths.joined(separator: ", ") + ") sửa được khi sếp yêu cầu: chỉ đổi giao diện, sếp duyệt riêng.\n\n"
        let targets = request.cleanupTargets
        if !targets.isEmpty {
            let ids = targets.map { "`t\($0)`" }.joined(separator: ", ")
            let what = targets.count == 1 ? "thay đổi #\(targets[0])" : "các thay đổi " + targets.map { "#\($0)" }.joined(separator: ", ")
            s += """
            ## Dọn cờ
            Sếp giữ hẳn \(what). Với mỗi cờ \(ids): ở mọi chỗ `TweakFlags.on("tN")` / `TweakFlags.pick("tN", mới, cũ)`, giữ phần mới,
            xoá phần cũ và lệnh gọi cờ. Phần cũ thành thừa (hàm, biến, import chỉ nhánh cũ dùng) thì xoá luôn. Không đổi gì khác.
            Lab sẽ build, chạy test và tìm lại lệnh gọi các cờ này: còn sót là phải sửa tiếp.

            """
        } else if let parentId = request.refines {
            s += refineSection(request, parentId: parentId, inputs)
        } else if request.kind == .change {
            s += """
            ## Cờ bật/tắt
            Đặt mã mới sau cờ `"\(request.flagId)"` để sếp tắt được mà không phải build lại (`TweakFlags` có sẵn trong `SoulLabKit`, đã import):
            - một giá trị: `.padding(TweakFlags.pick("\(request.flagId)", 14, 10))`
            - một khối: `if TweakFlags.on("\(request.flagId)") { mới } else { cũ }`
            Giữ nguyên mã cũ ở nhánh còn lại. Chỗ nào không bọc được (đổi kiểu dữ liệu, thêm hàm) thì thôi.

            """
            s += otherFlagsNote(request, inputs)
        }
        let rules = inputs.rules.filter(\.enabled)
        if !rules.isEmpty {
            s += "## Luật của sếp (rút ra từ những lần sửa trước)\n" + rules.map { "- \($0.text)" }.joined(separator: "\n") + "\n\n"
        }
        let anchorIds = Set(request.items.compactMap { $0.anchor?.id })
        let past = inputs.history.filter { r in r.id != request.id && r.items.contains { $0.anchor.map { anchorIds.contains($0.id) } ?? false } }
            .suffix(4)
        if !past.isEmpty {
            s += "## Những lần sửa trước ở vùng này\n"
            for r in past {
                var line = "- #\(r.id) (\(r.state.label)): \(r.items.map(\.text).joined(separator: " / "))"
                if !r.changedFiles.isEmpty { line += " → " + r.changedFiles.joined(separator: ", ") }
                if !r.rejectReason.isEmpty { line += " · sếp bỏ vì: \(r.rejectReason)" }
                s += line + "\n"
            }
            s += "\n"
        }
        // Code of each region, once per declaration.
        var seen = Set<String>()
        var members: [String] = []
        for a in request.items.compactMap(\.anchor) {
            let src = read(repo, a.repoRelativePath)
            guard !src.isEmpty else { continue }
            let snip = snippet(source: src, path: a.repoRelativePath, line: a.line)
            let key = "\(snip.path):\(snip.startLine)"
            if !seen.contains(key) {
                seen.insert(key)
                s += "## Mã của vùng: \(snip.path) dòng \(snip.startLine)–\(snip.endLine) (`\(snip.declName)`)\n```swift\n\(snip.code)\n```\n\n"
                members += storeMembers(in: snip.code).filter { !members.contains($0) }
            }
            for m in memberSnippets(source: src, path: a.repoRelativePath, line: a.line) {
                let mk = "\(m.path):\(m.startLine)"
                if seen.contains(mk) || (m.startLine >= snip.startLine && m.endLine <= snip.endLine && !snip.truncated) { continue }
                seen.insert(mk)
                s += "## Phần vùng “\(a.title)” gọi tới: `\(m.declName)` (\(m.path) dòng \(m.startLine)–\(m.endLine))\n```swift\n\(m.code)\n```\n\n"
                members += storeMembers(in: m.code).filter { !members.contains($0) }
            }
        }
        if !members.isEmpty {
            let stores = ["Sources/SoulEvolutionLab/LabStore.swift", "Sources/SoulEvolutionLab/EcosystemStore.swift"].map { ($0, read(repo, $0)) }
            let decls = declarations(of: members, in: stores)
            if !decls.isEmpty { s += "## Dữ liệu vùng dùng (khai báo)\n" + decls.joined(separator: "\n") + "\n\n" }
        }
        let theme = themeVocabulary(sources: [read(repo, "Sources/SoulEvolutionLab/Theme/LiquidGlassTheme.swift"),
                                              read(repo, "Sources/SoulEvolutionLab/Theme/Motion.swift")])
        if !theme.isEmpty {
            s += "## Màu và hiệu ứng có sẵn (dùng lại, không đặt màu mới)\n\(theme)\n\n"
        }
        s += "## Bản đồ kiểu → file\n" + typeIndex(repoPath: repo) + "\n\n"
        if mode == .plan {
            if let notes = request.planNotes, !notes.isEmpty {
                s += "## Sếp dặn khi xem checklist trước (làm lại theo đó)\n" + notes.map { "- \($0)" }.joined(separator: "\n") + "\n\n"
            }
            s += """
            ## Việc cần làm bây giờ: chỉ lập checklist, CHƯA sửa file nào
            Đọc mã ở trên (được mở thêm file để xem) rồi liệt kê những việc cần CODE để làm đúng ý sếp. Sếp duyệt từng việc rồi em mới code.
            - Mỗi việc nhỏ, kiểm chứng được: một thay đổi cụ thể ở một chỗ. Tối đa 8 việc, theo thứ tự làm.
            - `file`: đường dẫn trong repo của file việc đó sẽ đụng. Việc cần sửa phần được bảo vệ hoặc ngoài vùng sếp chọn thì nói rõ trong `text`.
            - `approach`: 1–2 câu tiếng Việt về cách làm. `risks`: điều em chưa chắc hoặc có thể hỏng (có thể để trống).
            - Với lỗi ở lõi (`Sources/SoulLabKit`): việc đầu tiên là viết test tái hiện.
            - Không viết mã, không sửa file, không chạy lệnh. Chữ trong `text` và `approach` là tiếng Việt, ngắn gọn.

            Chỉ trả JSON này, không thêm gì trước hoặc sau:
            {"approach":"…","items":[{"text":"…","file":"đường/dẫn.swift"}],"risks":["…"]}
            """
            return s
        }
        if let plan = request.plan, plan.approved {
            s += "## Checklist sếp đã duyệt: làm đúng các việc này, không làm thêm việc ngoài danh sách\n"
            for (n, item) in plan.enabledItems.enumerated() {
                s += "\(n + 1). \(item.text)" + (item.file.map { " (`\($0)`)" } ?? "") + (item.fromOwner ? " — sếp tự thêm" : "") + "\n"
            }
            let skipped = plan.skippedItems
            if !skipped.isEmpty {
                s += "\nSếp đã bỏ tick, KHÔNG làm:\n" + skipped.map { "- \($0.text)" }.joined(separator: "\n") + "\n"
            }
            s += "\n"
        }
        let report = (request.plan?.approved == true)
            ? "Cuối cùng viết tiếng Việt cho sếp: từng việc của checklist đã làm hay chưa (nếu chưa thì vì sao), rồi 1–3 dòng về file đã đổi, có đặt sau cờ không, sửa ngoài phạm vi thì vì sao."
            : "Cuối cùng viết 2–5 dòng tiếng Việt cho sếp: đã đổi gì, ở file nào, có đặt sau cờ không; sửa ngoài phạm vi thì vì sao; không sửa gì thì vì sao."
        s += """
        ## Trả lời
        \(report)
        """
        return s
    }

    /// «Tinh chỉnh»: what the change being refined asked and did, where its flag is read, and how to go on behind that flag.
    static func refineSection(_ request: TweakRequest, parentId: Int, _ inputs: Inputs) -> String {
        let flag = request.flagId
        var s = "## Tinh chỉnh thay đổi #\(parentId) (đã áp dụng, còn cờ `\(flag)`)\n"
        if let parent = inputs.history.first(where: { $0.id == parentId }) {
            s += "#\(parentId) sếp yêu cầu: " + parent.items.map(\.text).joined(separator: " / ") + "\n"
            if !parent.changedFiles.isEmpty { s += "#\(parentId) đã đổi: " + parent.changedFiles.joined(separator: ", ") + "\n" }
            if !parent.summary.isEmpty { s += "AI làm #\(parentId) đã báo: " + String(parent.summary.prefix(800)) + "\n" }
        }
        let earlier = inputs.history.filter { $0.refines == parentId && $0.id != request.id && $0.state == .applied }
        if !earlier.isEmpty {
            s += "Đã tinh chỉnh trước đó: " + earlier.map { "#\($0.id) " + $0.items.map(\.text).joined(separator: " / ") }.joined(separator: "; ") + "\n"
        }
        let reads = TweakFlags.usages(inRepo: inputs.repoPath)[flag] ?? []
        if !reads.isEmpty {
            s += "Mã của #\(parentId) đang nằm sau cờ `\(flag)` ở: " + reads.prefix(30).joined(separator: ", ") + (reads.count > 30 ? ", …" : "") + "\n"
        }
        s += """

        Việc này nối tiếp #\(parentId), không phải một thay đổi mới:
        - Sửa trong phần MỚI của cờ `\(flag)`: khối `if TweakFlags.on("\(flag)") { … }`, giá trị đầu của `TweakFlags.pick("\(flag)", mới, cũ)`.
        - Nhánh cũ giữ nguyên: tắt `\(flag)` phải ra đúng như trước #\(parentId).
        - Chỗ cần đổi chưa nằm sau cờ thì bọc bằng chính `\(flag)` (nhánh cũ là mã hiện tại).
        - KHÔNG tạo cờ mới (`t\(request.id)` hay số nào khác), không dùng cờ của thay đổi khác.

        """
        return s
    }

    /// A new change in files that still hold other changes' flagged code: say where, so the model keeps out of their branches.
    static func otherFlagsNote(_ request: TweakRequest, _ inputs: Inputs) -> String {
        let files = Set(allowedFiles(request).filter { !$0.hasSuffix("/") })
        guard !files.isEmpty else { return "" }
        let others = TweakFlags.usages(inRepo: inputs.repoPath)
            .filter { $0.key != request.flagId }
            .mapValues { $0.filter { files.contains(String($0.split(separator: ":").first ?? "")) } }
            .filter { !$0.value.isEmpty }
        guard !others.isEmpty else { return "" }
        let lines = others.keys.sorted { Int($0.dropFirst()) ?? 0 < Int($1.dropFirst()) ?? 0 }.map { id in
            let at = others[id]!
            return "- `\(id)` (thay đổi #\(id.dropFirst())): " + at.prefix(8).joined(separator: ", ") + (at.count > 8 ? ", …" : "")
        }
        return """
        ## Mã của thay đổi khác còn cờ trong các file này
        \(lines.joined(separator: "\n"))
        Không đặt cờ `\(request.flagId)` lồng bên trong nhánh của các cờ đó: tắt cờ ngoài sẽ giấu luôn thay đổi này mà sếp không biết.
        Nếu ý sếp buộc phải sửa trong nhánh của cờ `tK` thì vẫn làm, nhưng ghi rõ ở câu trả lời: «Lồng trong cờ tK: nên dùng Tinh chỉnh #K».

        """
    }

    /// «Làm lại trên mã mới» when the old change clashed with the new code: only the clashes, nothing else.
    public static func carryBrief(_ request: TweakRequest, files: [String]) -> String {
        """
        # My Lab — #\(request.id): mang thay đổi cũ sang mã mới

        Thay đổi #\(request.id) đã làm xong trên mã cũ. Mã của repo lab đổi từ đó, nên lab đặt lại thay đổi này lên mã mới:
        phần lớn tự khớp, còn vướng ở các file sau (có dấu `<<<<<<<`, `=======`, `>>>>>>>`):
        \(files.map { "- `\($0)`" }.joined(separator: "\n"))

        Việc của em: gỡ từng chỗ vướng sao cho mã mới vẫn chạy đúng VÀ giữ đúng ý thay đổi cũ. Xoá hết các dấu vướng.
        Không làm gì khác, không sửa file khác, không chạy lệnh build, không commit.

        Ý của thay đổi (sếp yêu cầu): \(request.items.map(\.text).joined(separator: " / "))
        \(request.summary.isEmpty ? "" : "AI làm lần trước đã báo: " + String(request.summary.prefix(800)))
        \(request.feedback.isEmpty ? "" : "Sếp đã dặn chỉnh: " + request.feedback.joined(separator: " / "))

        Cuối cùng viết 1–3 dòng tiếng Việt: đã gỡ chỗ vướng nào, giữ ý cũ thế nào.
        """
    }

    /// The independent review of a quick change: the ticket review's rules, on a small diff, with the owner's words and the pictures.
    public static func reviewBrief(_ request: TweakRequest, diff: String, summary: String, pictures: [(before: String?, after: String?)]) -> String {
        let flagRule: String
        if let parent = request.refines {
            flagRule = "Đây là tinh chỉnh của #\(parent): mã mới phải nằm sau chính cờ `\(request.flagId)`, không có cờ mới."
        } else if request.kind == .change {
            flagRule = "Mã mới nên nằm sau cờ `\(request.flagId)` (`TweakFlags.on/pick`), nhánh cũ giữ nguyên để tắt cờ là về như trước."
        } else {
            flagRule = "Sửa lỗi: không bắt buộc có cờ. Lỗi ở `Sources/SoulLabKit` thì phải có test tái hiện."
        }
        var s = """
        # Review sửa nhanh #\(request.id) của My Lab

        Bạn là người review độc lập, không phải người viết thay đổi này. Thư mục hiện tại là bản tách của repo My Lab (SwiftUI, macOS) đã có
        thay đổi: đọc file liên quan để kiểm, đừng chỉ dựa vào diff. Không sửa file, không chạy lệnh ghi; lệnh chỉ đọc (cat, sed -n, rg,
        git diff, git show) thì được. Phiên tự động: đừng hỏi lại, đọc xong thì kết luận. Lab đã build và chạy test: đều qua.

        ## Sếp yêu cầu
        \(request.items.map { item in "- " + (item.anchor.map { "Vùng “\($0.title)” (`\($0.repoRelativePath)`): " } ?? "") + item.text }.joined(separator: "\n"))

        """
        if !request.feedback.isEmpty { s += "## Sếp đã dặn chỉnh qua các vòng\n" + request.feedback.map { "- \($0)" }.joined(separator: "\n") + "\n\n" }
        let shots = pictures.enumerated().compactMap { n, p -> String? in
            guard p.before != nil || p.after != nil else { return nil }
            return "- Vùng \(n + 1): " + [p.before.map { "trước `\($0)`" }, p.after.map { "sau `\($0)`" }].compactMap { $0 }.joined(separator: ", ")
        }
        if !shots.isEmpty { s += "## Ảnh vùng (mở để xem)\n" + shots.joined(separator: "\n") + "\n\n" }
        if !summary.isEmpty { s += "## Người code báo\n" + String(summary.prefix(1500)) + "\n\n" }
        if let prev = request.review, !prev.findings.isEmpty {
            s += """
            ## Review vòng trước đã nêu
            \(prev.findings.map { "- [\($0.severity.rawValue)] \($0.headline)" }.joined(separator: "\n"))
            Vòng này sửa theo lời dặn của sếp ở trên. Kiểm lại các ý đó và lỗi do chính lần sửa này gây ra; đừng nêu ý mới về phần không đổi.

            """
        }
        let cut = diff.count > 40_000
        s += """
        ## Thay đổi\(cut ? " (đã cắt; đọc phần còn lại bằng git diff trong thư mục)" : "")
        ```diff
        \(cut ? String(diff.prefix(40_000)) : diff)
        ```

        ## Kiểm theo thứ tự
        1. Có làm đúng ý sếp không (chữ của sếp và ảnh trước/sau); phần nào chưa làm hoặc làm khác ý.
        2. Lỗi logic, ca biên, hồi quy do chính các dòng thay đổi gây ra, kể cả ở chỗ khác đang dùng mã đó.
        3. \(flagRule)
        4. Sửa ngoài vùng sếp chọn mà không cần thiết.
        5. Có nặng hơn mức yêu cầu cần không: tự viết lại thứ đã có sẵn, lớp phòng thủ cho ca gần như không xảy ra. Nêu ở mức nhẹ, đề nghị bỏ bớt.

        Phạm vi là thay đổi này, không phải cả màn xung quanh: lỗi đã có từ trước, hay mong muốn làm thêm, thì ghi PHẠM VI: ngoài.

        Mức độ (đừng xếp mọi ý là «vừa»):
        - nặng: hỏng màn hay luồng chính, mất dữ liệu, sai hẳn ý sếp.
        - vừa: sai ở một ca sếp gặp thường xuyên.
        - nhẹ: ca hiếm, thẩm mỹ nhỏ, câu chữ, dọn mã.
        - Ý nặng hoặc vừa phải có dòng KỊCH BẢN: sếp làm gì thì thấy sai gì. Không viết được kịch bản thì ý đó là nhẹ.
        - Thay đổi nhỏ thì ý ít: không có gì đáng nêu thì không nêu. Việc chỉ sếp làm được (thử bằng tay, chọn kiểu) ghi trong mục `\(RoundHistory.ownerHeading):` trước dòng phán quyết, không tính vào phán quyết.

        Trả lời tiếng Việt cho sếp đọc (tên màn, tên nút người dùng thấy). Mỗi phát hiện là một mục đánh số, đúng khung:
        1. [nặng|vừa|nhẹ] Ý CHÍNH: <một câu dưới 25 chữ: lỗi gì và nên làm gì>
           PHẠM VI: trong | ngoài
           NÊN: sửa | có thể bỏ qua
           KỊCH BẢN: <chỉ với ý nặng hoặc vừa>
           Chi tiết: <`đường/dẫn/file:dòng`, lập luận, cách sửa đề nghị>

        Phán quyết: revise chỉ khi còn ít nhất một ý TRONG phạm vi ở mức nặng hoặc vừa, có KỊCH BẢN; reject khi đi sai hẳn ý sếp; còn lại accept.
        Dòng cuối cùng phải đúng một trong ba dạng:
        PHÁN QUYẾT: accept
        PHÁN QUYẾT: revise
        PHÁN QUYẾT: reject
        """
        return s
    }

    /// Second try after the lab's build or tests failed on the model's change.
    public static func fixBrief(_ request: TweakRequest, failure: String, what: String) -> String {
        """
        # My Lab — #\(request.id): \(what) hỏng sau thay đổi của em

        Thư mục hiện tại đã có thay đổi của em. Lab vừa \(what.lowercased()) và hỏng:
        ```
        \(String(failure.suffix(8000)))
        ```
        Sửa cho qua, giữ đúng ý sếp: \(request.items.map(\.text).joined(separator: " / "))
        Không chạy lệnh build, không commit. Cuối cùng viết 1–3 dòng tiếng Việt: đã sửa gì.
        """
    }

    /// Config lane: the model writes the project's panels as JSON.
    public static func configBrief(request: TweakRequest, project: Project, current: [ProjectSlot], repoListing: String) -> String {
        let currentJSON = (try? String(decoding: JSONEncoder.pretty.encode(current), as: UTF8.self)) ?? "[]"
        return """
        # My Lab — Ô riêng của project \(project.name) (#\(request.id))

        Sếp muốn: \(request.items.map(\.text).joined(separator: " / "))

        My Lab hiện các “ô” riêng cho từng project ở trang Tổng quan (`overview`) và Vận hành (`operate`). Em chỉ đọc repo
        (thư mục hiện tại) để biết lệnh, file và cổng thật, rồi trả về TOÀN BỘ danh sách ô mới của project dưới dạng JSON.

        Kiểu ô (`kind`):
        - `command`: chạy lệnh shell trong repo, hiện phần cuối kết quả. `value` = lệnh (chỉ đọc, chạy dưới 20 giây).
        - `metric`: chạy lệnh, lấy con số đầu tiên khớp `pattern` (regex, nhóm 1), hiện kèm `unit`.
        - `file`: hiện phần cuối một file trong repo. `value` = đường dẫn tương đối, không có `..`.
        - `link`: một đường link (`http(s)://…`).
        - `button`: nút chạy lệnh khi sếp bấm (lệnh có thể ghi). `value` = lệnh.

        Mỗi ô: `{"id": "chu-thuong-gach-noi", "place": "overview" | "operate", "kind": …, "title": "tiếng Việt ngắn",
        "value": …, "pattern": "", "unit": "", "note": "một câu giải thích"}`. Giữ các ô hiện có trừ khi sếp muốn bỏ/sửa.

        Ô hiện có:
        ```json
        \(currentJSON)
        ```

        Các file ở gốc repo:
        \(repoListing)

        Trả lời: một dòng tiếng Việt nói em đổi gì, rồi đúng một khối ```json … ``` chứa mảng ô.
        """
    }
}

extension JSONEncoder {
    static var pretty: JSONEncoder {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return e
    }
}
