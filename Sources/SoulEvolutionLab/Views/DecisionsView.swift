import SoulLabKit
import SwiftUI

struct DecisionsView: View {
    @EnvironmentObject var store: LabStore
    @State private var searchText = ""
    @State private var showDraftSheet = false
    @State private var draftText = ""

    private var filtered: [DecisionEntry] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if q.isEmpty { return store.decisions }
        return store.decisions.filter {
            $0.code.lowercased().contains(q) || $0.text.lowercased().contains(q) || $0.dateOrSource.lowercased().contains(q)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 6) {
                    LiquidPill(text: "git show main:docs/evolution/decisions.md", dotColor: LiquidPalette.accentBlue)
                    Text("Sổ quyết định & Nguyên tắc")
                        .font(.system(size: 30, weight: .bold))
                        .foregroundColor(LiquidPalette.textPrimary)
                    Text("Chỉ đọc từ nhánh gốc; mọi bổ sung mới đi qua Mục cải tiến và nút Merge (L8).")
                        .font(.system(size: 13))
                        .foregroundColor(LiquidPalette.textSecondary)
                }
                Spacer()
                Button {
                    showDraftSheet = true
                } label: {
                    Label("Đề xuất quyết định mới", systemImage: "plus")
                }
                .buttonStyle(LiquidGlassButtonStyle(prominent: true))
            }

            LiquidSearchField(placeholder: "Tìm theo mã (Q21, N1...) hoặc nội dung...", text: $searchText)

            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 14) {
                    sectionBlock(title: "NGUYÊN TẮC GỐC (N1–N6)", entries: filtered.filter { $0.isPrinciple })
                    sectionBlock(title: "QUYẾT ĐỊNH ĐÃ CHỐT (Q1–Qn)", entries: filtered.filter { !$0.isPrinciple })
                }
            }
        }
        .padding(24)
        .sheet(isPresented: $showDraftSheet) {
            ZStack {
                LiquidCanvasBackground()
                VStack(alignment: .leading, spacing: 14) {
                    Text("Đề xuất bổ sung quyết định mới").font(.system(size: 20, weight: .bold)).foregroundColor(LiquidPalette.textPrimary)
                    Text("Tạo một Mục cải tiến loại `Tài liệu` để nối thêm vào `decisions.md` qua worktree và nút Merge (L8).")
                        .font(.system(size: 12.5))
                        .foregroundColor(LiquidPalette.textSecondary)
                    TextEditor(text: $draftText)
                        .frame(minHeight: 120)
                        .scrollContentBackground(.hidden)
                        .padding(8)
                        .liquidGlassCard(cornerRadius: 10)
                    HStack {
                        Spacer()
                        Button("Huỷ") { showDraftSheet = false }.buttonStyle(LiquidGlassButtonStyle())
                        Button("Tạo mục cải tiến") {
                            let nextQ = store.decisions.filter { $0.code.hasPrefix("Q") }.count + 1
                            _ = store.createItem(
                                title: "Bổ sung quyết định Q\(nextQ)",
                                summary: "Nối thêm dòng quyết định mới vào docs/evolution/decisions.md:\n\n\(draftText)",
                                kind: .doc
                            )
                            draftText = ""
                            showDraftSheet = false
                            store.destination = .items
                        }
                        .buttonStyle(LiquidGlassButtonStyle(prominent: true))
                        .disabled(draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
                .padding(24)
            }
            .frame(width: 540, height: 320)
            .preferredColorScheme(.dark)
        }
    }

    private func sectionBlock(title: String, entries: [DecisionEntry]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .tracking(0.8)
                .foregroundColor(LiquidPalette.textMuted)
            ForEach(entries) { entry in
                HStack(alignment: .top, spacing: 12) {
                    Text(entry.code)
                        .font(.system(size: 12, weight: .bold, design: .monospaced))
                        .foregroundColor(entry.isPrinciple ? LiquidPalette.accentAmber : LiquidPalette.accentBlue)
                        .frame(width: 44, alignment: .leading)
                    Text(entry.text)
                        .font(.system(size: 13))
                        .foregroundColor(LiquidPalette.textPrimary)
                        .textSelection(.enabled)
                    Spacer()
                    Text(entry.dateOrSource)
                        .font(.system(size: 11))
                        .foregroundColor(LiquidPalette.textMuted)
                }
                .padding(12)
                .liquidGlassCard(cornerRadius: 12)
            }
        }
    }
}
