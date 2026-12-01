import AppKit
import SoulLabKit
import SwiftUI

/// Settings tab opened from the top-right gear icon:
/// - Default AI Model (Provider: Claude / Gemini / Codex -> Model -> Effort)
/// - Per-role Model & Effort (Propose/Synthesise, Critique, Worker Code)
/// - Daily budget cap settings & CLI / Read-only MySQL setup
struct SettingsView: View {
    @Environment(\.colorScheme) private var scheme
    @EnvironmentObject var store: LabStore

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Cài đặt Lab")
                        .font(.system(size: 30, weight: .bold))
                        .foregroundColor(LiquidPalette.textPrimary(scheme))
                    Text("Chọn AI Model mặc định, phân model & effort cho từng vai, bảng giá model và kết nối DB chỉ đọc.")
                        .font(.system(size: 13))
                        .foregroundColor(LiquidPalette.textSecondary(scheme))
                }

                // 1. Default AI Model (general / command dispatcher)
                VStack(alignment: .leading, spacing: 12) {
                    Text("AI MODEL MẶC ĐỊNH (QUẢN LÝ & GIAO LỆNH)")
                        .font(.system(size: 11, weight: .semibold)).tracking(0.8).foregroundColor(LiquidPalette.textMuted(scheme))

                    rolePickerRow(
                        title: "AI mặc định:",
                        provider: $store.defaultAIProvider,
                        model: $store.defaultAIModel,
                        effort: $store.defaultAIEffort
                    )

                    HStack(spacing: 10) {
                        Button("Lưu AI mặc định") {
                            store.saveModelSettings()
                        }
                        .buttonStyle(LiquidGlassButtonStyle(prominent: true))

                        Button("Áp dụng cho vai Đề xuất & Code") {
                            store.applyDefaultAIToAllRoles()
                        }
                        .buttonStyle(LiquidGlassButtonStyle())
                        Spacer()
                    }
                }
                .padding(16)
                .liquidGlassCard(cornerRadius: 15)

                // 2. Per-role Model & Effort
                VStack(alignment: .leading, spacing: 14) {
                    Text("MODEL & EFFORT THEO TỪNG VAI")
                        .font(.system(size: 11, weight: .semibold)).tracking(0.8).foregroundColor(LiquidPalette.textMuted(scheme))

                    HStack {
                        Text("Chế độ lập kế hoạch:")
                            .font(.system(size: 13))
                            .foregroundColor(LiquidPalette.textSecondary(scheme))
                            .frame(width: 165, alignment: .leading)
                        Picker("", selection: $store.defaultPlanMode) {
                            ForEach(PlanMode.allCases) { m in Text(m.label).tag(m) }
                        }
                        .pickerStyle(.segmented)
                        .frame(width: 280)
                        Spacer()
                    }

                    rolePickerRow(
                        title: "Đề xuất & Tổng hợp:",
                        provider: $store.defaultProposerProvider,
                        model: $store.defaultProposerModel,
                        effort: $store.defaultProposerEffort
                    )

                    rolePickerRow(
                        title: "Phản biện (vòng 2):",
                        provider: $store.defaultCriticProvider,
                        model: $store.defaultCriticModel,
                        effort: $store.defaultCriticEffort
                    )

                    rolePickerRow(
                        title: "Worker Code (worktree):",
                        provider: $store.defaultWorkerProvider,
                        model: $store.defaultWorkerModel,
                        effort: $store.defaultWorkerEffort
                    )

                    HStack(spacing: 10) {
                        Button("Lưu cấu hình các vai") {
                            store.saveModelSettings()
                        }
                        .buttonStyle(LiquidGlassButtonStyle(prominent: true))

                        Button("Quét lại danh sách model") {
                            store.refreshAll()
                        }
                        .buttonStyle(LiquidGlassButtonStyle())
                        Spacer()
                    }
                }
                .padding(16)
                .liquidGlassCard(cornerRadius: 15)

                // 3. Model prices (cost of each round replaces the old daily caps)
                VStack(alignment: .leading, spacing: 8) {
                    Text("GIÁ MODEL ĐỂ TÍNH CHI PHÍ VÒNG")
                        .font(.system(size: 11, weight: .semibold)).tracking(0.8).foregroundColor(LiquidPalette.textMuted(scheme))
                    Text("Lab không đặt trần token hay lượt gọi. Chi phí mỗi vòng = số token × giá model, giá lấy từ codex-server/data/models.json (tự chép lại mỗi khi file đó mới hơn). Muốn dừng thì bấm «Tạm dừng vòng» trên thanh chi phí khi vòng đang chạy.")
                        .font(.system(size: 12.5))
                        .foregroundColor(LiquidPalette.textSecondary(scheme))
                    HStack(spacing: 10) {
                        LiquidPill(
                            text: store.priceBook.prices.isEmpty ? "Chưa đọc được bảng giá" : "\(store.priceBook.prices.count) model có giá · kiểm \(store.priceBook.checkedOn)",
                            dotColor: store.priceBook.prices.isEmpty ? LiquidPalette.accentCoral : LiquidPalette.accentEmerald
                        )
                        Text(store.paths.modelsCatalogURL.path)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundColor(LiquidPalette.textMuted(scheme))
                            .textSelection(.enabled)
                        Spacer()
                    }
                }
                .padding(16)
                .liquidGlassCard(cornerRadius: 15)

                // 4. CLI & Read-Only MySQL Status
                VStack(alignment: .leading, spacing: 12) {
                    Text("CÔNG CỤ CLI & KẾT NỐI MYSQL CHỈ ĐỌC (L7)")
                        .font(.system(size: 11, weight: .semibold)).tracking(0.8).foregroundColor(LiquidPalette.textMuted(scheme))

                    HStack(spacing: 12) {
                        LiquidPill(
                            text: "Claude CLI: \(store.claudeProbe?.installed == true ? (store.claudeProbe?.version ?? "Sẵn sàng") : "Chưa thấy")",
                            dotColor: store.claudeProbe?.installed == true ? LiquidPalette.accentEmerald : LiquidPalette.accentCoral
                        )
                        LiquidPill(
                            text: "Gemini (agy): \(store.agyProbe?.installed == true ? (store.agyProbe?.version ?? "Sẵn sàng") : "Chưa thấy")",
                            dotColor: store.agyProbe?.installed == true ? LiquidPalette.accentEmerald : LiquidPalette.accentCoral
                        )
                        LiquidPill(
                            text: "Codex CLI: \(store.codexProbe?.installed == true ? (store.codexProbe?.version ?? "Sẵn sàng") : "Chưa thấy")",
                            dotColor: store.codexProbe?.installed == true ? LiquidPalette.accentEmerald : LiquidPalette.accentCoral
                        )
                        LiquidPill(
                            text: "MySQL chỉ đọc: \(store.dbBundle?.connected == true ? "Đã kết nối" : "Chưa kết nối")",
                            dotColor: store.dbBundle?.connected == true ? LiquidPalette.accentEmerald : LiquidPalette.accentAmber
                        )
                        Spacer()
                    }

                    Divider().overlay(Color.white.opacity(0.08))

                    Text("Đường dẫn cấu hình MySQL chỉ đọc: \(store.paths.mysqlConfigURL.path) (chmod 600)")
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundColor(LiquidPalette.textSecondary(scheme))
                        .textSelection(.enabled)

                    HStack(spacing: 10) {
                        Button("Sao chép SQL tạo soullab_ro") {
                            let sql = """
                            CREATE USER IF NOT EXISTS 'soullab_ro'@'%' IDENTIFIED BY '<MAT_KHAU_NG_NHIEN>' WITH MAX_USER_CONNECTIONS 3;
                            GRANT SELECT (id, conversation_id, request_id, input, output, status, provider, model, error, elapsed_ms, created_at, finished_at, path, timings, model_started_at) ON soulcore.conversation_turns TO 'soullab_ro'@'%';
                            GRANT SELECT ON soulcore.model_usage TO 'soullab_ro'@'%';
                            GRANT SELECT ON soulcore.tool_calls TO 'soullab_ro'@'%';
                            GRANT SELECT ON soulcore.research_calls TO 'soullab_ro'@'%';
                            GRANT SELECT ON soulcore.memory_candidates TO 'soullab_ro'@'%';
                            GRANT SELECT ON soulcore.evolution_entries TO 'soullab_ro'@'%';
                            FLUSH PRIVILEGES;
                            """
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(sql, forType: .string)
                            store.bannerSuccess = "Đã sao chép SQL tạo tài khoản soullab_ro."
                        }
                        .buttonStyle(LiquidGlassButtonStyle())

                        Button("Kiểm tra lại kết nối") {
                            store.refreshAll()
                        }
                        .buttonStyle(LiquidGlassButtonStyle(prominent: true))
                        Spacer()
                    }
                }
                .padding(16)
                .liquidGlassCard(cornerRadius: 15)
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 24)
        }
    }

    private func rolePickerRow(
        title: String,
        provider: Binding<WorkerProvider>,
        model: Binding<String>,
        effort: Binding<WorkerEffort>
    ) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(title)
                .font(.system(size: 13))
                .foregroundColor(LiquidPalette.textSecondary(scheme))
                .frame(width: 165, alignment: .leading)
                .padding(.top, 3)
            ModelPickerRow(provider: provider, model: model, effort: effort, providerWidth: 110, modelWidth: 240, effortWidth: 110)
            Spacer()
        }
    }
}
