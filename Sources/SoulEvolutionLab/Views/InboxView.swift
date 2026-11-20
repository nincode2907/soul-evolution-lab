import SoulLabKit
import SwiftUI

struct InboxView: View {
    @EnvironmentObject var store: LabStore

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 6) {
                    LiquidPill(text: "Toàn cục", dotColor: LiquidPalette.accentCoral)
                    Text("Hộp duyệt chung")
                        .font(.system(size: 30, weight: .bold))
                        .foregroundColor(LiquidPalette.textPrimary)
                    Text("Mọi thẻ kế hoạch và kết quả cần chủ sở hữu xác nhận từ tất cả các dự án.")
                        .font(.system(size: 13))
                        .foregroundColor(LiquidPalette.textSecondary)
                }

                if store.inboxItems.isEmpty {
                    HStack(spacing: 12) {
                        Image(systemName: "checkmark.seal.fill")
                            .font(.title2)
                            .foregroundColor(LiquidPalette.accentEmerald)
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Không có thẻ nào đang chờ duyệt")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundColor(LiquidPalette.textPrimary)
                            Text("Tạo mục cải tiến mới trong tab Mục cải tiến hoặc chọn lượt lỗi trong Bằng chứng.")
                                .font(.system(size: 12))
                                .foregroundColor(LiquidPalette.textSecondary)
                        }
                        Spacer()
                    }
                    .padding(16)
                    .liquidGlassCard(cornerRadius: 15)
                } else {
                    VStack(spacing: 10) {
                        ForEach(store.inboxItems) { item in
                            HStack(spacing: 14) {
                                Text("#\(item.id)")
                                    .font(.system(size: 13, weight: .bold, design: .monospaced))
                                    .foregroundColor(LiquidPalette.accentBlue)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(item.title)
                                        .font(.system(size: 14, weight: .semibold))
                                        .foregroundColor(LiquidPalette.textPrimary)
                                    Text("\(item.projectId.uppercased()) · \(item.kind.label)")
                                        .font(.system(size: 11.5))
                                        .foregroundColor(LiquidPalette.textMuted)
                                }
                                Spacer()
                                LiquidPill(text: item.state.label, dotColor: LiquidPalette.accentAmber, tint: LiquidPalette.accentAmber, filled: true)
                                Button("Mở mục") {
                                    store.selectedProjectId = item.projectId
                                    store.destination = .items
                                }
                                .buttonStyle(LiquidGlassButtonStyle(prominent: true))
                            }
                            .padding(14)
                            .liquidGlassCard(cornerRadius: 14)
                        }
                    }
                }

                if let evo = store.evolution, !evo.waitingOwner.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("CHỜ SẾP QUYẾT (SOULCORE STATE.MD)")
                            .font(.system(size: 11, weight: .semibold))
                            .tracking(0.8)
                            .foregroundColor(LiquidPalette.textMuted)
                        VStack(alignment: .leading, spacing: 10) {
                            ForEach(evo.waitingOwner, id: \.self) { line in
                                HStack(alignment: .top, spacing: 10) {
                                    Image(systemName: "questionmark.circle.fill")
                                        .foregroundColor(LiquidPalette.accentAmber)
                                    Text(line)
                                        .font(.system(size: 13))
                                        .foregroundColor(LiquidPalette.textPrimary)
                                        .textSelection(.enabled)
                                }
                            }
                        }
                        .padding(16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .liquidGlassCard(cornerRadius: 15)
                    }
                }
            }
            .padding(24)
        }
    }
}
