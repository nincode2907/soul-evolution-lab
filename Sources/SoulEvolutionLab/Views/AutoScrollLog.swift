import SwiftUI
import SoulLabKit

/// A log that follows its last line while it grows. Lines are coloured by what they are (error, warning, done, the AI's words,
/// a tool it called); «Chỉ lỗi» keeps only the errors; «Sao chép lỗi» puts them on the clipboard. While `running`, the last line
/// has a pulsing dot and a clock counts the seconds. The arrow button turns following off to read older lines
/// (the log keeps growing underneath) and on again to jump back to the end.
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
    @State private var follow = true
    @State private var errorsOnly = false
    @State private var copied = false
    @State private var startedAt: Date?

    /// Only the tail is drawn: a long log must not make every poll slow.
    private static let maxLines = 600

    private struct Shown {
        var body: AttributedString
        var last: AttributedString?
        var lineCount: Int
    }

    private var allLines: [String] { text.components(separatedBy: .newlines) }

    private var errorCount: Int {
        text.isEmpty ? 0 : LogLines.classify(allLines).filter { $0 == .error }.count
    }

    private func shown() -> Shown {
        let lines = allLines
        let kinds = LogLines.classify(lines)
        var rows = Array(zip(lines, kinds))
        if errorsOnly { rows = rows.filter { $0.1.isError } }
        if rows.count > Self.maxLines { rows = Array(rows.suffix(Self.maxLines)) }
        while let l = rows.last, l.0.trimmingCharacters(in: .whitespaces).isEmpty { rows.removeLast() }
        guard let last = rows.last else { return Shown(body: AttributedString(), last: nil, lineCount: 0) }
        var body = AttributedString()
        // A newline after the block's own last line would show as a blank line before the newest row.
        let older = rows.dropLast()
        for (i, row) in older.enumerated() { body.append(styled(row.0, row.1, newline: i < older.count - 1)) }
        return Shown(body: body, last: styled(last.0, last.1, newline: false), lineCount: rows.count)
    }

    private func styled(_ line: String, _ kind: LogKind, newline: Bool) -> AttributedString {
        var a = AttributedString((line.isEmpty ? " " : line) + (newline ? "\n" : ""))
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
        let errors = errorCount
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if text.isEmpty || view.last == nil {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(text.isEmpty ? placeholder : "(Chưa có dòng lỗi)")
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundColor(LiquidPalette.textMuted(scheme))
                            if running { PulseDot(reduceMotion: reduceMotion) }
                        }
                    } else {
                        if !view.body.characters.isEmpty {
                            Text(view.body)
                                .font(.system(size: 11, design: .monospaced))
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .textSelection(.enabled)
                        }
                        // The newest line is its own row so it can fade in; the older ones are one selectable block.
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(view.last ?? AttributedString())
                                .font(.system(size: 11, design: .monospaced))
                                .textSelection(.enabled)
                                .id(view.lineCount)
                                .transition(.opacity)
                            if running { PulseDot(reduceMotion: reduceMotion) }
                            Spacer(minLength: 0)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    Color.clear.frame(height: 1).id("log-end")
                }
                .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: view.lineCount)
            }
            .frame(height: height)
            .padding(10)
            .liquidGlassCard(cornerRadius: 10)
            .overlay(alignment: .topTrailing) { controls(proxy, errors: errors) }
            .overlay(alignment: .bottomTrailing) { clock }
            .editable("liveLog.box", "Khung log tự cuộn")
            .onChange(of: text) { _ in if follow { scrollToEnd(proxy) } }
            .onChange(of: errorsOnly) { _ in if follow { DispatchQueue.main.async { scrollToEnd(proxy) } } }
            .onAppear {
                if running, startedAt == nil { startedAt = since ?? Date() }
                DispatchQueue.main.async { scrollToEnd(proxy) }
            }
            .onChange(of: running) { now in
                if now { startedAt = since ?? Date() } else { startedAt = nil }
            }
        }
    }

    // MARK: Controls

    private func controls(_ proxy: ScrollViewProxy, errors: Int) -> some View {
        HStack(spacing: 6) {
            HStack(spacing: 0) {
                chip("Tất cả", on: !errorsOnly) { errorsOnly = false }
                chip(errors > 0 ? "Chỉ lỗi (\(errors))" : "Chỉ lỗi", on: errorsOnly, tint: LiquidPalette.accentCoral) { errorsOnly = true }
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
        .padding(.top, 6).padding(.trailing, 14)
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

    @ViewBuilder private var clock: some View {
        if running, let start = startedAt {
            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                Text("đang chạy \(Self.elapsed(ctx.date.timeIntervalSince(start)))")
                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                    .foregroundColor(LiquidPalette.textSecondary(scheme))
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(Capsule().fill(scheme == .dark ? Color.white.opacity(0.10) : Color.white.opacity(0.7)))
            }
            .padding(.bottom, 8).padding(.trailing, 14)
            .allowsHitTesting(false)
        }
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

/// The dot at the end of the last line while the run goes on: it stops pulsing when the run ends (the view goes away).
private struct PulseDot: View {
    let reduceMotion: Bool
    @State private var lit = false

    var body: some View {
        Circle()
            .fill(LiquidPalette.accentBlue)
            .frame(width: 7, height: 7)
            .opacity(lit ? 1 : 0.25)
            .onAppear {
                guard !reduceMotion else { lit = true; return }
                withAnimation(.easeInOut(duration: 0.6).repeatForever(autoreverses: true)) { lit = true }
            }
    }
}
