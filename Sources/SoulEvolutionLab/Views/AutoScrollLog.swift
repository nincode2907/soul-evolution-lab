import SwiftUI

/// A log that follows its last line while it grows. The arrow button turns following off to read older lines
/// (the log keeps growing underneath) and on again to jump back to the end.
struct AutoScrollLog: View {
    @Environment(\.colorScheme) private var scheme
    let text: String
    var placeholder: String = "(Đang chờ dữ liệu từ tiến trình...)"
    var height: CGFloat = 150
    @State private var follow = true

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text(text.isEmpty ? placeholder : text)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundColor(text.isEmpty ? LiquidPalette.textMuted(scheme) : LiquidPalette.textPrimary(scheme))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                    Color.clear.frame(height: 1).id("log-end")
                }
            }
            .frame(height: height)
            .padding(10)
            .liquidGlassCard(cornerRadius: 10)
            .overlay(alignment: .topTrailing) {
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
                .padding(.top, 6).padding(.trailing, 14)
            }
            .onChange(of: text) { _ in if follow { scrollToEnd(proxy) } }
            .onAppear { DispatchQueue.main.async { scrollToEnd(proxy) } }
        }
    }

    private func scrollToEnd(_ proxy: ScrollViewProxy) {
        withAnimation(.easeOut(duration: 0.12)) { proxy.scrollTo("log-end", anchor: .bottom) }
    }
}
