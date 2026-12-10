import Foundation

/// A point the owner made on the UI in the lab's project browser (owner 09/12/2026): picked on the running preview, so it
/// carries where it is (screen, frame, the component's file and line, the element) and what it looked like (images).
/// It belongs to a ticket and goes, once, into the brief of that ticket's next code round.
public struct UINote: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var projectId: String
    public var itemId: Int64
    /// The owner's words: what to change.
    public var request: String
    /// `/#/review`
    public var route: String
    /// `390×844`
    public var viewport: String
    /// The tree the preview ran from: «main», «#34».
    public var tree: String
    public var commit: String
    /// `web/src/screens/Review.svelte:88`, empty when the page gave no source.
    public var source: String
    /// The components around it, innermost first.
    public var components: [String]
    public var selector: String
    public var html: String
    public var text: String
    public var elementImage: String?
    public var pageImage: String?
    public var createdAt: String

    public init(id: String = UUID().uuidString, projectId: String, itemId: Int64, request: String, route: String, viewport: String,
                tree: String, commit: String, source: String, components: [String] = [], selector: String, html: String, text: String,
                elementImage: String? = nil, pageImage: String? = nil, createdAt: String = ISO8601DateFormatter().string(from: Date())) {
        self.id = id; self.projectId = projectId; self.itemId = itemId; self.request = request; self.route = route
        self.viewport = viewport; self.tree = tree; self.commit = commit; self.source = source; self.components = components
        self.selector = selector; self.html = html; self.text = text; self.elementImage = elementImage; self.pageImage = pageImage
        self.createdAt = createdAt
    }
}

public enum UINotes {
    public static let kind = "ui_note"
    /// key = note id, payload `{"round": N}`: the note went into the brief of code round N.
    public static let usedKind = "ui_note_used"
    /// key = note id: the owner took it back before it was used.
    public static let removedKind = "ui_note_removed"

    public static func imagesDir(_ paths: LabPaths, itemId: Int64) -> URL {
        paths.artifactsDir.appendingPathComponent("ui-notes/item-\(itemId)", isDirectory: true)
    }

    @discardableResult
    public static func add(db: LabDatabase, _ note: UINote) throws -> UINote {
        let json = String(decoding: try JSONEncoder().encode(note), as: UTF8.self)
        _ = try db.appendRecord(projectId: note.projectId, itemId: note.itemId, kind: kind, key: note.id, payloadJSON: json)
        return note
    }

    public static func all(db: LabDatabase, itemId: Int64) -> [UINote] {
        let removed = Set(((try? db.records(kind: removedKind, itemId: itemId)) ?? []).map(\.key))
        return ((try? db.records(kind: kind, itemId: itemId)) ?? [])
            .compactMap { try? JSONDecoder().decode(UINote.self, from: Data($0.payloadJSON.utf8)) }
            .filter { !removed.contains($0.id) }
    }

    /// Round each used note went into.
    public static func usedRounds(db: LabDatabase, itemId: Int64) -> [String: Int] {
        var out: [String: Int] = [:]
        for r in (try? db.records(kind: usedKind, itemId: itemId)) ?? [] {
            let round = (try? JSONSerialization.jsonObject(with: Data(r.payloadJSON.utf8)) as? [String: Any])?["round"] as? Int
            out[r.key] = round ?? 0
        }
        return out
    }

    /// Notes not yet sent to a coder.
    public static func pending(db: LabDatabase, itemId: Int64) -> [UINote] {
        let used = usedRounds(db: db, itemId: itemId)
        return all(db: db, itemId: itemId).filter { used[$0.id] == nil }
    }

    public static func remove(db: LabDatabase, _ note: UINote) throws {
        _ = try db.appendRecord(projectId: note.projectId, itemId: note.itemId, kind: removedKind, key: note.id, payloadJSON: "{}")
    }

    public static func markUsed(db: LabDatabase, _ notes: [UINote], round: Int) {
        for n in notes {
            _ = try? db.appendRecord(projectId: n.projectId, itemId: n.itemId, kind: usedKind, key: n.id, payloadJSON: "{\"round\": \(round)}")
        }
    }

    /// `src/App.svelte` as the page reports it (relative to the dev server's root) → the path in the tree (`web/src/App.svelte`).
    public static func resolveSource(tree: String, file: String) -> String {
        let clean = file.hasPrefix("/") ? String(file.dropFirst()) : file
        guard !clean.isEmpty else { return "" }
        let fm = FileManager.default
        let root = URL(fileURLWithPath: tree)
        if fm.fileExists(atPath: root.appendingPathComponent(clean).path) { return clean }
        for top in (try? fm.contentsOfDirectory(atPath: tree)) ?? [] where !top.hasPrefix(".") && top != "node_modules" {
            let candidate = "\(top)/\(clean)"
            if fm.fileExists(atPath: root.appendingPathComponent(candidate).path) { return candidate }
        }
        if file.hasPrefix(tree + "/") { return String(file.dropFirst(tree.count + 1)) }
        return clean
    }

    /// `src/App.svelte:49` with its file resolved in the tree.
    public static func resolveLocation(tree: String, loc: String) -> String {
        guard let colon = loc.lastIndex(of: ":"), Int(loc[loc.index(after: colon)...]) != nil else {
            return resolveSource(tree: tree, file: loc)
        }
        return resolveSource(tree: tree, file: String(loc[..<colon])) + loc[colon...]
    }

    /// For the coder's brief: every point with where it is and its images.
    public static func brief(_ notes: [UINote]) -> String {
        guard !notes.isEmpty else { return "" }
        var lines = ["## Ý giao diện sếp ghi trong trình duyệt của lab (\(notes.count) ý)",
                     "Sếp bấm vào đúng phần tử trên bản xem thử rồi gõ yêu cầu. Mở các ảnh bằng Read để thấy đúng chỗ sếp nói. Sửa từng ý, chụp lại bằng công cụ xem giao diện để kiểm, rồi trong BÁO CÁO TỪNG Ý ghi `UI1: đã sửa — file` (hoặc `chưa sửa — lý do`)."]
        for (i, n) in notes.enumerated() {
            lines.append("")
            lines.append("UI\(i + 1). «\(n.request)»")
            var at = "   Màn `\(n.route)` · khung \(n.viewport) · bản \(n.tree)"
            if !n.commit.isEmpty { at += " (commit \(n.commit.prefix(7)))" }
            lines.append(at)
            var el = "   Phần tử:"
            if !n.source.isEmpty { el += " `\(n.source)`" }
            if !n.components.isEmpty { el += " (trong \(n.components.prefix(3).map { "`\($0)`" }.joined(separator: " ← ")))" }
            if !n.selector.isEmpty { el += " · `\(n.selector)`" }
            if !n.text.isEmpty { el += " · chữ: «\(n.text.prefix(80))»" }
            lines.append(el)
            if !n.html.isEmpty { lines.append("   HTML: `\(n.html.prefix(300).replacingOccurrences(of: "\n", with: " "))`") }
            let images = [n.elementImage.map { "phần tử \($0)" }, n.pageImage.map { "cả màn \($0)" }].compactMap { $0 }
            if !images.isEmpty { lines.append("   Ảnh: \(images.joined(separator: " · "))") }
        }
        return lines.joined(separator: "\n")
    }
}
