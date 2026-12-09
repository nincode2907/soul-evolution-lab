import SwiftUI
import SoulLabKit

/// A log that follows its last line while it grows. Lines are coloured by what they are (error, warning, done, the AI's words,
/// a tool it called) and the AI's markdown shows as formatting. A toolbar above the text holds the clock (while the run goes on),
/// «AI thinking / Tất cả / Chỉ lỗi», «Sao chép lỗi» and the follow button, so nothing floats over the text. While `running`, the last line ends
/// with a pulsing dot. The arrow button turns following off to read older lines (the log keeps growing underneath) and on again.
struct AutoScrollLog: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let text: String
    var placeholder: String = "(Đang chờ dữ liệu từ tiến trình...)"
    var height: CGFloat = 150
    /// The run is still going: pulsing dot and clock.
    var running: Bool = false
    /// When the run began; without it the clock counts from the moment `running` turned on.
    var since: Date? = nil
    /// Show the «AI thinking» tab (only the AI's words) and open on it.
    var aiTab: Bool = false
    @State private var follow = true
    @State private var picked: Filter?
    @State private var copied = false
    @State private var startedAt: Date?

    private enum Filter: Equatable { case ai, all, errors }

    private var filter: Filter {
        let f = picked ?? (aiTab ? .ai : .all)
        return f == .ai && !aiTab ? .all : f
    }

    /// Only the tail is drawn: a long log must not make every poll slow.
    private static let maxLines = 600

    private struct Shown {
        var body: AttributedString
        var last: AttributedString?
        var lastKind: LogKind = .plain
        var lineCount: Int
        var errors: Int
        var aiTurns: Int = 0
    }

    /// The AI's messages, one per turn, without the blank lines that trail them.
    private static func aiTurns(_ lines: [String], _ kinds: [LogKind]) -> [[(String, LogKind)]] {
        var turns: [[(String, LogKind)]] = []
        var current: [(String, LogKind)] = []
        func close() {
            while let l = current.last, l.0.trimmingCharacters(in: .whitespaces).isEmpty { current.removeLast() }
            if !current.isEmpty { turns.append(current) }
            current = []
        }
        for (i, kind) in kinds.enumerated() {
            guard kind == .ai else { close(); continue }
            let l = lines[i].trimmingCharacters(in: .whitespaces)
            if l.hasPrefix("Claude:") || l.hasPrefix("Codex:") { close() }
            current.append((lines[i], kind))
        }
        close()
        return turns
    }

    private func shown() -> Shown {
        let lines = text.components(separatedBy: .newlines)
        let kinds = text.isEmpty ? [] : LogLines.classify(lines)
        let errors = kinds.filter { $0 == .error }.count
        let turns = aiTab ? Self.aiTurns(lines, kinds) : []
        var rows = Array(zip(lines, kinds))
        switch filter {
        case .errors: rows = rows.filter { $0.1.isError }
        case .ai:
            // A blank row between turns so each message reads on its own.
            rows = []
            for turn in turns {
                if !rows.isEmpty { rows.append(("", .plain)) }
                rows += turn
            }
        case .all: break
        }
        if rows.count > Self.maxLines { rows = Array(rows.suffix(Self.maxLines)) }
        while let l = rows.last, l.0.trimmingCharacters(in: .whitespaces).isEmpty { rows.removeLast() }
        guard let last = rows.last else { return Shown(body: AttributedString(), last: nil, lineCount: 0, errors: errors, aiTurns: turns.count) }
        var body = AttributedString()
        let older = Array(rows.dropLast())
        var segments: [AttributedString] = []
        var i = 0
        while i < older.count {
            if older[i].1 == .ai {
                // The AI's message is parsed as a whole, so bold or code that runs over a line break still works.
                var j = i
                var block: [String] = []
                while j < older.count, older[j].1 == .ai { block.append(older[j].0); j += 1 }
                segments.append(aiText(block.joined(separator: "\n")))
                i = j
            } else {
                segments.append(styled(older[i].0, older[i].1))
                i += 1
            }
        }
        for (n, seg) in segments.enumerated() {
            body.append(seg)
            if n < segments.count - 1 { body.append(AttributedString("\n")) }
        }
        let lastText = last.1 == .ai ? aiText(last.0) : styled(last.0, last.1)
        return Shown(body: body, last: lastText, lastKind: last.1 == .success && last.0.hasPrefix("■") ? .success : last.1,
                     lineCount: rows.count, errors: errors, aiTurns: turns.count)
    }

    private func aiText(_ text: String) -> AttributedString {
        var a = LogLines.markdown(text)
        a.foregroundColor = Self.color(.ai, scheme)
        return a
    }

    private func styled(_ line: String, _ kind: LogKind) -> AttributedString {
        let shownLine = LogLines.shortened(line.isEmpty ? " " : line, kind: kind)
        var a = AttributedString(shownLine)
        a.foregroundColor = Self.color(kind, scheme)
        switch kind {
        case .error: a.backgroundColor = LiquidPalette.accentCoral.opacity(0.12)
        case .errorDetail: a.backgroundColor = LiquidPalette.accentCoral.opacity(0.07)
        case .step: a.font = .system(size: 11, weight: .bold, design: .monospaced)
        default: break
        }
        return a
    }

    static func color(_ kind: LogKind, _ scheme: ColorScheme) -> Color {
        switch kind {
        case .error: return LiquidPalette.accentCoral
        case .errorDetail: return LiquidPalette.accentCoral.opacity(0.8)
        case .warning: return LiquidPalette.accentAmber
        case .success: return LiquidPalette.accentEmerald
        case .step: return LiquidPalette.accentBlue
        case .tool: return LiquidPalette.textMuted(scheme)
        case .ai, .plain: return LiquidPalette.textPrimary(scheme)
        }
    }

    var body: some View {
        let view = shown()
        ScrollViewReader { proxy in
            VStack(alignment: .leading, spacing: 6) {
                toolbar(proxy, errors: view.errors, aiTurns: view.aiTurns, lines: view.lineCount)
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        if text.isEmpty || view.last == nil {
                            Text(text.isEmpty ? placeholder
                                 : filter == .ai ? "(AI chưa nói gì — bấm Tất cả để xem log đầy đủ)" : "(Chưa có dòng lỗi)")
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundColor(LiquidPalette.textMuted(scheme))
                        } else {
                            if !view.body.characters.isEmpty {
                                Text(view.body)
                                    .font(.system(size: 11, design: .monospaced))
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .textSelection(.enabled)
                            }
                            // The newest line is its own row so it can fade in; the older ones are one selectable block.
                            // The pulsing dot is the last character of that row, so it follows the line when it wraps.
                            lastRow(view)
                                .id(view.lineCount)
                                .transition(.opacity)
                        }
                        Color.clear.frame(height: 1).id("log-end")
                    }
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: view.lineCount)
                }
                .frame(height: height)
            }
            .padding(10)
            .liquidGlassCard(cornerRadius: 10)
            .editable("liveLog.box", "Khung log tự cuộn")
            .onChange(of: text) { _ in if follow { scrollToEnd(proxy) } }
            .onChange(of: filter) { _ in if follow { DispatchQueue.main.async { scrollToEnd(proxy) } } }
            .onAppear {
                if running, startedAt == nil { startedAt = since ?? Date() }
                DispatchQueue.main.async { scrollToEnd(proxy) }
            }
            .onChange(of: running) { now in
                if now { startedAt = since ?? Date() } else { startedAt = nil }
            }
        }
    }

    @ViewBuilder private func lastRow(_ view: Shown) -> some View {
        let last = view.last ?? AttributedString()
        // No dot after «■ Xong»: that call has ended, whatever the lab does next.
        let dot = running && !(view.lastKind == .success && String(last.characters).hasPrefix("■"))
        if dot {
            TimelineView(.periodic(from: .now, by: 0.6)) { ctx in
                let lit = reduceMotion || Int(ctx.date.timeIntervalSinceReferenceDate / 0.6) % 2 == 0
                Text(withDot(last, lit: lit))
                    .font(.system(size: 11, design: .monospaced))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
            }
        } else {
            Text(last)
                .font(.system(size: 11, design: .monospaced))
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
        }
    }

    private func withDot(_ line: AttributedString, lit: Bool) -> AttributedString {
        var out = line
        var dot = AttributedString("  ●")
        dot.foregroundColor = LiquidPalette.accentBlue.opacity(lit ? 1 : 0.25)
        dot.backgroundColor = nil
        out.append(dot)
        return out
    }

    // MARK: Toolbar

    private func toolbar(_ proxy: ScrollViewProxy, errors: Int, aiTurns: Int, lines: Int) -> some View {
        HStack(spacing: 8) {
            clock(lines: lines)
            Spacer(minLength: 8)
            HStack(spacing: 0) {
                if aiTab {
                    chip(aiTurns > 0 ? "AI thinking (\(aiTurns))" : "AI thinking", on: filter == .ai) { picked = .ai }
                        .help("Chỉ lời AI nói: nó định làm gì, kiểm tra thêm gì, kết luận ra sao.")
                }
                chip("Tất cả", on: filter == .all) { picked = .all }
                chip(errors > 0 ? "Chỉ lỗi (\(errors))" : "Chỉ lỗi", on: filter == .errors, tint: LiquidPalette.accentCoral) { picked = .errors }
            }
            .background(Capsule().fill(scheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.06)))
            Button { copyErrors() } label: {
                Label(copied ? "Đã chép" : "Sao chép lỗi", systemImage: copied ? "checkmark" : "doc.on.doc")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundColor(errors == 0 ? LiquidPalette.textMuted(scheme) : (copied ? LiquidPalette.accentEmerald : LiquidPalette.textSecondary(scheme)))
                    .padding(.horizontal, 8).frame(height: 22)
                    .background(Capsule().fill(scheme == .dark ? Color.white.opacity(0.12) : Color.black.opacity(0.08)))
            }
            .buttonStyle(.plain)
            .disabled(errors == 0)
            .pointerCursor()
            .help(errors == 0 ? "Log chưa có dòng lỗi." : "Chép các dòng lỗi (kèm đoạn mã dưới lỗi) vào clipboard để dán cho AI hoặc báo cáo.")
            Button {
                follow.toggle()
                if follow { scrollToEnd(proxy) }
            } label: {
                Image(systemName: "arrow.down.to.line")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(follow ? .white : LiquidPalette.textSecondary(scheme))
                    .frame(width: 24, height: 22)
                    .background(Capsule().fill(follow ? LiquidPalette.accentBlue.opacity(0.75) : (scheme == .dark ? Color.white.opacity(0.12) : Color.black.opacity(0.08))))
            }
            .buttonStyle(.plain)
            .pointerCursor()
            .help(follow ? "Đang tự cuộn theo dòng log mới nhất. Bấm để dừng cuộn và đọc phần cũ." : "Bấm để cuộn xuống dòng mới nhất và tự theo từ đây.")
        }
        .frame(height: 24)
    }

    @ViewBuilder private func clock(lines: Int) -> some View {
        if running, let start = startedAt {
            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                // Without its own `since`, the lab's live log counts from when the call began (`RunClock`),
                // not from when this box appeared, so switching screens and back no longer restarts it at 0.
                let from = (since == nil ? RunClock.shared.busySince : nil) ?? start
                Text("đang chạy \(Self.elapsed(ctx.date.timeIntervalSince(from)))")
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundColor(LiquidPalette.textSecondary(scheme))
            }
        } else if lines > 0 {
            Text("\(lines) dòng").font(.system(size: 11)).foregroundColor(LiquidPalette.textMuted(scheme))
        }
    }

    private func chip(_ title: String, on: Bool, tint: Color = LiquidPalette.accentBlue, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundColor(on ? .white : LiquidPalette.textSecondary(scheme))
                .padding(.horizontal, 8).frame(height: 22)
                .background(Capsule().fill(on ? tint.opacity(0.8) : Color.clear))
        }
        .buttonStyle(.plain)
        .pointerCursor()
    }

    static func elapsed(_ seconds: TimeInterval) -> String {
        let s = max(0, Int(seconds))
        return s < 60 ? "\(s) giây" : "\(s / 60) phút \(String(format: "%02d", s % 60)) giây"
    }

    private func copyErrors() {
        let lines = LogLines.errorLines(in: text)
        guard !lines.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(lines.joined(separator: "\n"), forType: .string)
        withAnimation(.easeOut(duration: 0.15)) { copied = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { withAnimation(.easeOut(duration: 0.15)) { copied = false } }
    }

    private func scrollToEnd(_ proxy: ScrollViewProxy) {
        withAnimation(.easeOut(duration: 0.12)) { proxy.scrollTo("log-end", anchor: .bottom) }
    }
}
