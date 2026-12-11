import SoulLabKit
import SwiftUI

/// Tab 2: Hành trình Soul — Xem những gì Soul làm, Soul tiến bộ, ngân sách ngày, hiệu năng & sổ quyết định.
struct SoulJourneyView: View {
    @Environment(\.colorScheme) private var scheme
    @EnvironmentObject var store: LabStore
    @State private var subTab = 0
    @State private var decisionQuery = ""
    @State private var showDecisionDraft = false
    @State private var draftDecisionText = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Hành trình Soul")
                        .font(.system(size: 30, weight: .bold))
                        .foregroundColor(LiquidPalette.textPrimary(scheme))
                    Text("Theo dõi những gì Soul đã làm, độ tin cậy 14 ngày, chi phí, nhật ký tiến bộ, sổ quyết định và câu trả lời qua từng phiên bản.")
                        .font(.system(size: 13))
                        .foregroundColor(LiquidPalette.textSecondary(scheme))
                }
                Spacer()
            }

            // Sub-navigation pills
            HStack(spacing: 8) {
                pillTab(0, title: "Tiến bộ & Nhật ký (\(store.leadLogEntries.count))", dot: LiquidPalette.accentEmerald)
                pillTab(1, title: "Hiệu năng & Chi phí", dot: LiquidPalette.accentBlue)
                pillTab(2, title: "Sổ quyết định (\(store.decisions.count))", dot: LiquidPalette.accentAmber)
                pillTab(3, title: "So sánh", dot: LiquidPalette.accentCoral)
                Spacer()
            }
            .padding(8)
            .liquidGlassCard(cornerRadius: 13)
            .editable("soulJourney.tabs", "Thanh tab hành trình Soul")

            if subTab == 0 {
                progressAndLogSection.editable("soulJourney.progress", "Tiến bộ & nhật ký")
            } else if subTab == 1 {
                performanceAndBudgetSection.editable("soulJourney.performance", "Hiệu năng & chi phí")
            } else if subTab == 2 {
                decisionsSection.editable("soulJourney.decisions", "Sổ quyết định")
            } else {
                AnswerCompareView()
            }
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 24)
        .sheet(isPresented: $showDecisionDraft) {
            decisionDraftSheet.tweakablePopup("decision-draft", "Cả hộp nháp quyết định")
        }
    }

    private func pillTab(_ idx: Int, title: String, dot: Color) -> some View {
        Button {
            subTab = idx
        } label: {
            LiquidPill(text: title, dotColor: dot, tint: subTab == idx ? LiquidPalette.accentBlue : nil, filled: subTab == idx)
        }
        .buttonStyle(.plain)
        .pointerCursor()
    }

    // 1. Nhật ký tiến bộ + Chẩn đoán gần nhất
    private var progressAndLogSection: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 14) {
                if let diag = store.dbBundle?.latestDiagnosis {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("TỰ CHẨN ĐOÁN GẦN NHẤT CỦA SOUL")
                                .font(.system(size: 10.5, weight: .semibold)).tracking(0.8).foregroundColor(LiquidPalette.textMuted(scheme))
                            Spacer()
                            LiquidPill(text: "vòng \(diag.round) · \(diag.createdAt)", dotColor: LiquidPalette.accentBlue)
                        }
                        Text(diag.summary)
                            .font(.system(size: 13))
                            .foregroundColor(LiquidPalette.textPrimary(scheme))
                            .textSelection(.enabled)
                    }
                    .padding(15)
                    .liquidGlassCard(cornerRadius: 14)
                }

                Text("CÁC MỐC TIẾN BỘ GẦN ĐÂY (LEAD-LOG.MD)")
                    .font(.system(size: 10.5, weight: .semibold))
                    .tracking(0.8)
                    .foregroundColor(LiquidPalette.textMuted(scheme))

                if store.leadLogEntries.isEmpty {
                    Text("Chưa đọc được nhật ký tiến bộ từ `docs/evolution/lead-log.md`.")
                        .foregroundColor(LiquidPalette.textMuted(scheme))
                        .padding()
                } else {
                    ForEach(store.leadLogEntries) { entry in
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                if !entry.date.isEmpty {
                                    LiquidPill(text: entry.date, dotColor: LiquidPalette.accentEmerald)
                                }
                                Text(entry.title)
                                    .font(.system(size: 14, weight: .bold))
                                    .foregroundColor(LiquidPalette.textPrimary(scheme))
                                Spacer()
                            }
                            ForEach(entry.bullets, id: \.self) { bullet in
                                HStack(alignment: .top, spacing: 8) {
                                    Circle().fill(LiquidPalette.accentBlue).frame(width: 5, height: 5).padding(.top, 6)
                                    MarkdownText(bullet)
                                        .font(.system(size: 12.5))
                                        .foregroundColor(LiquidPalette.textSecondary(scheme))
                                        .textSelection(.enabled)
                                }
                            }
                        }
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .liquidGlassCard(cornerRadius: 14)
                    }
                }
            }
        }
    }

    // 2. Hiệu năng 14 ngày & Ngân sách ngày
    private var performanceAndBudgetSection: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 16) {
                if let rel = store.dbBundle?.reliability {
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                        LiquidKPICard(
                            label: "Chat thành công 14 ngày",
                            value: String(format: "%.1f%%", rel.successRate),
                            subtitle: "\(rel.completedTurns) đạt / \(rel.failedTurns) lỗi (ngưỡng ≥ 98%)",
                            valueColor: rel.successRate >= 98 ? LiquidPalette.accentEmerald : LiquidPalette.accentCoral
                        )
                        LiquidKPICard(label: "Độ trễ p50", value: "\(rel.p50Ms / 1000)s", subtitle: "\(rel.p50Ms) ms")
                        LiquidKPICard(label: "Độ trễ p95", value: "\(rel.p95Ms / 1000)s", subtitle: "\(rel.p95Ms) ms")
                        LiquidKPICard(
                            label: "Lỗi tool / web (24h)",
                            value: "\(rel.toolErrors24h) / \(rel.researchErrors24h)",
                            subtitle: "tool_calls / research_calls",
                            valueColor: (rel.toolErrors24h + rel.researchErrors24h) == 0 ? LiquidPalette.accentEmerald : LiquidPalette.accentAmber
                        )
                    }
                }

                VStack(alignment: .leading, spacing: 12) {
                    Text("SOUL DÙNG MODEL HÔM NAY")
                        .font(.system(size: 11, weight: .semibold)).tracking(0.8).foregroundColor(LiquidPalette.textMuted(scheme))
                    if let budget = store.dbBundle?.budget {
                        let soulCost = budget.byPurpose.reduce(0.0) { $0 + (store.priceBook.cost(model: $1.model, usage: TokenUsage(input: $1.totalTokens)) ?? 0) }
                        HStack(spacing: 24) {
                            Text("Token: \(formatTokens(budget.totalTokens))")
                            Text("Lượt gọi: \(budget.totalCalls)")
                            Text("Chi phí ≥ \(soulCost.usdText)")
                                .foregroundColor(LiquidPalette.accentAmber)
                                .help("Theo giá đầu vào của model trong codex-server/data/models.json (Soul chỉ ghi tổng token), nên là con số tối thiểu.")
                            Spacer()
                        }
                        .font(.system(size: 15, weight: .bold, design: .monospaced))
                        .foregroundColor(LiquidPalette.textPrimary(scheme))
                        if !budget.byPurpose.isEmpty {
                            Divider().overlay(Color.white.opacity(0.08))
                            ForEach(budget.byPurpose) { row in
                                HStack {
                                    Text(row.purpose).font(.system(size: 13, weight: .semibold)).foregroundColor(LiquidPalette.textPrimary(scheme)).frame(width: 130, alignment: .leading)
                                    Text(row.model).font(.system(size: 12, design: .monospaced)).foregroundColor(LiquidPalette.textMuted(scheme))
                                    Spacer()
                                    LiquidPill(text: "\(row.calls) lượt")
                                    Text(formatTokens(row.totalTokens))
                                        .font(.system(size: 13, weight: .bold, design: .monospaced))
                                        .foregroundColor(LiquidPalette.accentBlue)
                                        .frame(width: 80, alignment: .trailing)
                                }
                            }
                        }
                    } else {
                        HStack {
                            Text("Chưa kết nối MySQL chỉ đọc `soullab_ro`. Mở Cài đặt (góc phải trên) để cấu hình.")
                                .font(.system(size: 13))
                                .foregroundColor(LiquidPalette.textMuted(scheme))
                            Spacer()
                            Button("Mở Cài đặt") { store.destination = .settings }
                                .buttonStyle(LiquidGlassButtonStyle(prominent: true))
                        }
                    }
                }
                .padding(16)
                .liquidGlassCard(cornerRadius: 15)

                VStack(alignment: .leading, spacing: 10) {
                    Text("LỊCH SỬ LƯỢT CHẠY CLI CỦA LAB (\(store.jobs.count))")
                        .font(.system(size: 11, weight: .semibold)).tracking(0.8).foregroundColor(LiquidPalette.textMuted(scheme))
                    if store.jobs.isEmpty {
                        Text("Chưa có lượt gọi Claude, Gemini hay Codex nào từ Lab.")
                            .font(.system(size: 13)).foregroundColor(LiquidPalette.textMuted(scheme))
                    } else {
                        ForEach(store.jobs.prefix(15)) { job in
                            HStack {
                                Text("ITEM-\(job.itemId) · \(job.kind)").font(.system(size: 12.5, weight: .semibold, design: .monospaced)).foregroundColor(LiquidPalette.accentBlue)
                                Text("\(job.provider)/\(job.model)").font(.system(size: 12, design: .monospaced)).foregroundColor(LiquidPalette.textSecondary(scheme))
                                Spacer()
                                LiquidPill(text: job.state, dotColor: job.state == "succeeded" ? LiquidPalette.accentEmerald : LiquidPalette.accentCoral)
                                Text("\(formatTokens(job.tokensIn + job.tokensOut)) tok · \(job.costUSD.usdText) · \(job.durationMs / 1000)s")
                                    .font(.system(size: 11.5, design: .monospaced))
                                    .foregroundColor(LiquidPalette.textMuted(scheme))
                            }
                        }
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .liquidGlassCard(cornerRadius: 15)
            }
        }
    }

    // 3. Sổ quyết định
    private var decisionsSection: some View {
        let q = decisionQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let filtered = q.isEmpty ? store.decisions : store.decisions.filter {
            $0.code.lowercased().contains(q) || $0.text.lowercased().contains(q)
        }
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                LiquidSearchField(placeholder: "Tìm theo mã (Q21, N1...) hoặc nội dung...", text: $decisionQuery)
                Button {
                    showDecisionDraft = true
                } label: {
                    Label("Đề xuất quyết định mới", systemImage: "plus")
                }
                .buttonStyle(LiquidGlassButtonStyle(prominent: true))
            }
            ScrollView(showsIndicators: false) {
                VStack(spacing: 8) {
                    ForEach(filtered) { entry in
                        HStack(alignment: .top, spacing: 12) {
                            Text(entry.code)
                                .font(.system(size: 12, weight: .bold, design: .monospaced))
                                .foregroundColor(entry.isPrinciple ? LiquidPalette.accentAmber : LiquidPalette.accentBlue)
                                .frame(width: 44, alignment: .leading)
                            MarkdownText(entry.text)
                                .font(.system(size: 13))
                                .foregroundColor(LiquidPalette.textPrimary(scheme))
                                .textSelection(.enabled)
                            Spacer()
                            Text(entry.dateOrSource)
                                .font(.system(size: 11))
                                .foregroundColor(LiquidPalette.textMuted(scheme))
                        }
                        .padding(12)
                        .liquidGlassCard(cornerRadius: 12)
                    }
                }
            }
        }
    }

    private var decisionDraftSheet: some View {
        ZStack {
            LiquidCanvasBackground()
            VStack(alignment: .leading, spacing: 14) {
                Text("Đề xuất bổ sung quyết định mới").font(.system(size: 20, weight: .bold)).foregroundColor(LiquidPalette.textPrimary(scheme))
                Text("Tạo một Mục cải tiến loại `Tài liệu` để nối thêm vào `decisions.md` qua worktree và nút Merge (L8).")
                    .font(.system(size: 12.5)).foregroundColor(LiquidPalette.textSecondary(scheme))
                TextEditor(text: $draftDecisionText)
                    .frame(minHeight: 120)
                    .scrollContentBackground(.hidden)
                    .padding(8)
                    .liquidGlassCard(cornerRadius: 10)
                HStack {
                    Spacer()
                    Button("Huỷ") { showDecisionDraft = false }.buttonStyle(LiquidGlassButtonStyle())
                    Button("Tạo mục cải tiến") {
                        let nextQ = store.decisions.filter { $0.code.hasPrefix("Q") }.count + 1
                        let made = store.createItem(
                            title: "Bổ sung quyết định Q\(nextQ)",
                            summary: "Nối thêm dòng quyết định mới vào docs/evolution/decisions.md:\n\n\(draftDecisionText)",
                            kind: .doc
                        )
                        draftDecisionText = ""
                        showDecisionDraft = false
                        // The new ticket itself, not the list's first one (#44).
                        if let made { store.openItem(made.id) } else { store.destination = .improvement }
                    }
                    .buttonStyle(LiquidGlassButtonStyle(prominent: true))
                    .disabled(draftDecisionText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .padding(24)
        }
        .frame(width: 540, height: 320)
        .preferredColorScheme(store.preferredScheme)
    }
}
