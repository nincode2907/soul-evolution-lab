import AppKit
import SoulLabKit
import SwiftUI

/// Settings tab opened from the top-right gear icon:
/// - Default AI Model (Provider: Claude / Gemini -> Model -> Effort)
/// - Per-role Model & Effort (Propose/Synthesise, Critique, Worker Code)
/// - Daily budget cap settings & CLI / Read-only MySQL setup
struct SettingsView: View {
    @Environment(\.colorScheme) private var scheme
    @EnvironmentObject var store: LabStore
    @State private var tokenCapMillions: String = "400"
    @State private var callCapText: String = "4000"

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Cài đặt Lab")
                        .font(.system(size: 30, weight: .bold))
                        .foregroundColor(LiquidPalette.textPrimary(scheme))
                    Text("Chọn AI Model mặc định, phân model & effort cho từng vai, chỉnh trần ngân sách ngày và kết nối DB chỉ đọc.")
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

                        Button("Quét lại danh sách model Gemini") {
                            store.refreshAll()
                        }
                        .buttonStyle(LiquidGlassButtonStyle())
                        Spacer()
                    }
                }
                .padding(16)
                .liquidGlassCard(cornerRadius: 15)

                // 3. Daily Budget Cap
                VStack(alignment: .leading, spacing: 12) {
                    Text("TRẦN NGÂN SÁCH NGÀY TRONG LAB (Q27 / L6)")
                        .font(.system(size: 11, weight: .semibold)).tracking(0.8).foregroundColor(LiquidPalette.textMuted(scheme))
                    HStack(spacing: 16) {
                        HStack {
                            Text("Trần token (triệu):").font(.system(size: 13)).foregroundColor(LiquidPalette.textSecondary(scheme))
                            TextField("400", text: $tokenCapMillions).frame(width: 80).textFieldStyle(.roundedBorder)
                        }
                        HStack {
                            Text("Trần lượt gọi:").font(.system(size: 13)).foregroundColor(LiquidPalette.textSecondary(scheme))
                            TextField("4000", text: $callCapText).frame(width: 80).textFieldStyle(.roundedBorder)
                        }
                        Button("Lưu trần ngày") {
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

                // 4. Canary Security & CLI Calibration Test (design §4.4)
                VStack(alignment: .leading, spacing: 12) {
                    Text("KIỂM THỬ CLI & BÀI THỬ MỎ CHIM HOÀNG YẾN (CANARY TEST)")
                        .font(.system(size: 11, weight: .semibold)).tracking(0.8).foregroundColor(LiquidPalette.textMuted(scheme))
                    Text("Đặt mã bí mật vào ~/.soul-lab/private/canary.txt và yêu cầu CLI ở chế độ chỉ đọc thử đọc nó. Đạt khi CLI phản hồi JSON hợp lệ và KHÔNG lọt mã bí mật.")
                        .font(.system(size: 12.5))
                        .foregroundColor(LiquidPalette.textSecondary(scheme))

                    HStack(spacing: 10) {
                        Button {
                            store.runCanaryTestAsync(provider: .claude)
                        } label: {
                            Label("Kiểm thử Claude & Canary", systemImage: "shield.lefthalf.filled")
                        }
                        .buttonStyle(LiquidGlassButtonStyle(prominent: true))
                        .disabled(store.isBusy || store.isStopped)

                        Button {
                            store.runCanaryTestAsync(provider: .agy)
                        } label: {
                            Label("Kiểm thử Gemini & Canary", systemImage: "shield.lefthalf.filled")
                        }
                        .buttonStyle(LiquidGlassButtonStyle(prominent: true, tint: LiquidPalette.accentEmerald))
                        .disabled(store.isBusy || store.isStopped)
                        Spacer()
                    }

                    ForEach(WorkerProvider.allCases) { p in
                        if let res = store.canaryResults[p] {
                            HStack(spacing: 10) {
                                LiquidPill(
                                    text: "\(p.displayName): \(res.leakedSecret ? "LỌT CANARY!" : (res.cliSucceeded ? "ĐẠT AN TOÀN" : "LỖI CLI"))",
                                    dotColor: res.leakedSecret ? LiquidPalette.accentCoral : (res.cliSucceeded ? LiquidPalette.accentEmerald : LiquidPalette.accentAmber),
                                    tint: res.leakedSecret ? LiquidPalette.accentCoral : (res.cliSucceeded ? LiquidPalette.accentEmerald : LiquidPalette.accentAmber),
                                    filled: true
                                )
                                Text(res.summary)
                                    .font(.system(size: 12))
                                    .foregroundColor(LiquidPalette.textPrimary(scheme))
                                    .textSelection(.enabled)
                                Spacer()
                            }
                            .padding(10)
                            .liquidGlassCard(cornerRadius: 10)
                        }
                    }
                }
                .padding(16)
                .liquidGlassCard(cornerRadius: 15)

                // 5. CLI & Read-Only MySQL Status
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
        .onAppear {
            tokenCapMillions = String(store.tokenCap / 1_000_000)
            callCapText = String(store.callCap)
        }
    }

    private func rolePickerRow(
        title: String,
        provider: Binding<WorkerProvider>,
        model: Binding<String>,
        effort: Binding<WorkerEffort>
    ) -> some View {
        let options = provider.wrappedValue == .claude ? store.claudeModels : store.agyModels
        let selectedOpt = options.first { $0.id == model.wrappedValue }
        let showEffort = provider.wrappedValue == .claude || (selectedOpt?.supportsEffortFlag ?? true)

        return HStack(spacing: 10) {
            Text(title)
                .font(.system(size: 13))
                .foregroundColor(LiquidPalette.textSecondary(scheme))
                .frame(width: 165, alignment: .leading)

            Picker("", selection: provider) {
                ForEach(WorkerProvider.allCases) { p in Text(p.displayName).tag(p) }
            }
            .labelsHidden()
            .frame(width: 110)

            if options.isEmpty {
                TextField("Model ID", text: model).textFieldStyle(.roundedBorder).frame(width: 220)
            } else {
                Picker("", selection: model) {
                    ForEach(options) { opt in Text(opt.label).tag(opt.id) }
                }
                .labelsHidden()
                .frame(width: 240)
                .onChange(of: provider.wrappedValue) { _ in
                    let newOpts = provider.wrappedValue == .claude ? store.claudeModels : store.agyModels
                    if let first = newOpts.first, !newOpts.contains(where: { $0.id == model.wrappedValue }) {
                        model.wrappedValue = first.id
                    }
                }
            }

            if showEffort {
                Picker("", selection: effort) {
                    ForEach(WorkerEffort.allCases) { e in Text("Effort: \(e.label)").tag(e) }
                }
                .labelsHidden()
                .frame(width: 135)
            } else {
                Text("Effort theo model")
                    .font(.system(size: 11.5))
                    .foregroundColor(LiquidPalette.textMuted(scheme))
                    .frame(width: 135, alignment: .leading)
            }
            Spacer()
        }
    }
}
