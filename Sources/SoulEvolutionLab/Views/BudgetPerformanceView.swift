import SoulLabKit
import SwiftUI

struct BudgetPerformanceView: View {
    @EnvironmentObject var store: LabStore
    @State private var tokenCapMillions: String = "400"
    @State private var callCapText: String = "4000"

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 6) {
                    LiquidPill(text: "Q27 · Trần ngày toàn hệ thống", dotColor: LiquidPalette.accentBlue)
                    Text("Ngân sách ngày & Hiệu năng")
                        .font(.system(size: 30, weight: .bold))
                        .foregroundColor(LiquidPalette.textPrimary)
                    Text("Tính trên mọi lượt gọi model của Soul trong ngày (kể cả trò chuyện). Chạm trần thì việc nền ngưng, trò chuyện không bị chặn.")
                        .font(.system(size: 13))
                        .foregroundColor(LiquidPalette.textSecondary)
                }

                // KPI Cards row
                if let rel = store.dbBundle?.reliability {
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                        LiquidKPICard(
                            label: "Chat thành công 14 ngày",
                            value: String(format: "%.1f%%", rel.successRate),
                            subtitle: "\(rel.completedTurns) đạt / \(rel.failedTurns) lỗi (≥ 98%)",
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

                // Daily Budget Gauge Card
                VStack(alignment: .leading, spacing: 12) {
                    Text("ĐỒNG HỒ NGÂN SÁCH NGÀY").font(.system(size: 11, weight: .semibold)).tracking(0.8).foregroundColor(LiquidPalette.textMuted)
                    if let budget = store.dbBundle?.budget {
                        HStack(spacing: 24) {
                            VStack(alignment: .leading, spacing: 6) {
                                Text("Token: \(formatTokens(budget.totalTokens)) / \(formatTokens(budget.tokenCap))")
                                    .font(.system(size: 15, weight: .bold, design: .monospaced))
                                    .foregroundColor(LiquidPalette.textPrimary)
                                ProgressView(value: budget.tokenFraction)
                                    .tint(budget.tokenFraction > 0.85 ? LiquidPalette.accentCoral : LiquidPalette.accentEmerald)
                            }
                            VStack(alignment: .leading, spacing: 6) {
                                Text("Lượt gọi: \(budget.totalCalls) / \(budget.callCap)")
                                    .font(.system(size: 15, weight: .bold, design: .monospaced))
                                    .foregroundColor(LiquidPalette.textPrimary)
                                ProgressView(value: budget.callFraction)
                                    .tint(budget.callFraction > 0.85 ? LiquidPalette.accentCoral : LiquidPalette.accentBlue)
                            }
                        }
                        if !budget.byPurpose.isEmpty {
                            Divider().overlay(Color.white.opacity(0.08))
                            ForEach(budget.byPurpose) { row in
                                HStack {
                                    Text(row.purpose).font(.system(size: 13, weight: .semibold)).foregroundColor(LiquidPalette.textPrimary).frame(width: 130, alignment: .leading)
                                    Text(row.model).font(.system(size: 12, design: .monospaced)).foregroundColor(LiquidPalette.textMuted)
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
                        Text("Chưa có dữ liệu ngân sách (cần kết nối MySQL chỉ đọc `soullab_ro` ở tab Bằng chứng).")
                            .font(.system(size: 13))
                            .foregroundColor(LiquidPalette.textMuted)
                    }
                }
                .padding(16)
                .liquidGlassCard(cornerRadius: 15)

                // Cap editor
                VStack(alignment: .leading, spacing: 10) {
                    Text("CHỈNH TRẦN ĐỒNG HỒ TRONG LAB (L6)").font(.system(size: 11, weight: .semibold)).tracking(0.8).foregroundColor(LiquidPalette.textMuted)
                    HStack(spacing: 16) {
                        HStack {
                            Text("Trần token (triệu):").font(.system(size: 12.5)).foregroundColor(LiquidPalette.textSecondary)
                            TextField("400", text: $tokenCapMillions).frame(width: 80).textFieldStyle(.roundedBorder)
                        }
                        HStack {
                            Text("Trần lượt gọi:").font(.system(size: 12.5)).foregroundColor(LiquidPalette.textSecondary)
                            TextField("4000", text: $callCapText).frame(width: 80).textFieldStyle(.roundedBorder)
                        }
                        Button("Lưu trần") {
                            let m = max(1, Int(tokenCapMillions) ?? 400)
                            let c = max(10, Int(callCapText) ?? 4000)
                            store.updateBudgetCaps(tokens: m * 1_000_000, calls: c)
                        }
                        .buttonStyle(LiquidGlassButtonStyle(prominent: true))
                        Spacer()
                    }
                }
                .padding(16)
                .liquidGlassCard(cornerRadius: 15)

                // Lab CLI Jobs
                VStack(alignment: .leading, spacing: 10) {
                    Text("LỊCH SỬ CHẠY CLI CỦA LAB (\(store.jobs.count))").font(.system(size: 11, weight: .semibold)).tracking(0.8).foregroundColor(LiquidPalette.textMuted)
                    if store.jobs.isEmpty {
                        Text("Chưa có lượt gọi `claude` hoặc `agy` nào từ Lab.").font(.system(size: 13)).foregroundColor(LiquidPalette.textMuted)
                    } else {
                        ForEach(store.jobs.prefix(15)) { job in
                            HStack {
                                Text("ITEM-\(job.itemId) · \(job.kind)").font(.system(size: 12.5, weight: .semibold, design: .monospaced)).foregroundColor(LiquidPalette.accentBlue)
                                Text("\(job.provider)/\(job.model)").font(.system(size: 12, design: .monospaced)).foregroundColor(LiquidPalette.textSecondary)
                                Spacer()
                                LiquidPill(
                                    text: job.state,
                                    dotColor: job.state == "succeeded" ? LiquidPalette.accentEmerald : LiquidPalette.accentCoral
                                )
                                Text("\(formatTokens(job.tokensIn + job.tokensOut)) tok · \(job.durationMs / 1000)s")
                                    .font(.system(size: 11.5, design: .monospaced))
                                    .foregroundColor(LiquidPalette.textMuted)
                            }
                            .padding(.vertical, 4)
                        }
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .liquidGlassCard(cornerRadius: 15)
            }
            .padding(24)
        }
        .onAppear {
            tokenCapMillions = String(store.tokenCap / 1_000_000)
            callCapText = String(store.callCap)
        }
    }
}
