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

                // 0. Providers in use
                VStack(alignment: .leading, spacing: 10) {
                    Text("NHÀ CUNG CẤP DÙNG TRONG LAB")
                        .font(.system(size: 11, weight: .semibold)).tracking(0.8).foregroundColor(LiquidPalette.textMuted(scheme))
                    HStack(spacing: 22) {
                        ForEach(WorkerProvider.allCases) { p in
                            Toggle(isOn: Binding(get: { store.enabledProviders.contains(p) }, set: { store.setProvider(p, enabled: $0) })) {
                                Text(p.displayName).font(.system(size: 13, weight: .medium))
                            }
                            .toggleStyle(.checkbox)
                        }
                        Spacer()
                    }
                    Text("Chỉ nhà cung cấp được tích mới hiện ở các ô chọn model. Tắt một nhà cung cấp thì các vai đang dùng nó chuyển sang nhà cung cấp còn bật.")
                        .font(.system(size: 11.5)).foregroundColor(LiquidPalette.textMuted(scheme))
                }
                .padding(16)
                .liquidGlassCard(cornerRadius: 15)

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

                    Text("Lab đọc DB của Soul bằng tài khoản chỉ đọc `soullab_ro` (không có cột `context`). Máy không có `mysql` thì lab dùng `mysql` trong container của Soul qua `docker exec`, không cần cài thêm.")
                        .font(.system(size: 12)).foregroundColor(LiquidPalette.textSecondary(scheme))

                    if !store.dbSetupSteps.isEmpty {
                        VStack(alignment: .leading, spacing: 5) {
                            ForEach(store.dbSetupSteps) { step in
                                HStack(spacing: 8) {
                                    Image(systemName: step.ok == true ? "checkmark.circle.fill" : (step.ok == false ? "xmark.circle.fill" : "minus.circle"))
                                        .foregroundColor(step.ok == true ? LiquidPalette.accentEmerald : (step.ok == false ? LiquidPalette.accentCoral : LiquidPalette.textMuted(scheme)))
                                    Text(step.title).font(.system(size: 12.5, weight: .semibold)).frame(width: 170, alignment: .leading)
                                    Text(step.detail).font(.system(size: 12)).foregroundColor(LiquidPalette.textSecondary(scheme)).textSelection(.enabled)
                                    Spacer()
                                }
                            }
                        }
                        .padding(10)
                        .liquidGlassCard(cornerRadius: 10)
                    }

                    HStack(spacing: 10) {
                        Button {
                            store.createReadOnlyAccount()
                        } label: {
                            Label(FileManager.default.fileExists(atPath: store.paths.mysqlConfigURL.path) ? "Tạo lại tài khoản chỉ đọc" : "Tạo tài khoản chỉ đọc", systemImage: "person.badge.key")
                        }
                        .buttonStyle(LiquidGlassButtonStyle(prominent: true))
                        .disabled(store.dbSetupBusy)
                        .help("Dùng mật khẩu root trong .env của dự án (không hiện ra), tạo mật khẩu ngẫu nhiên cho soullab_ro, cấp quyền chỉ đọc và lưu \(store.paths.mysqlConfigURL.path) (600). Cần Soul đang chạy.")

                        Button("Kiểm tra từng bước") { store.diagnoseDB() }
                            .buttonStyle(LiquidGlassButtonStyle())
                            .disabled(store.dbSetupBusy)
                        if store.dbSetupBusy { ProgressView().controlSize(.small) }
                        Spacer()
                    }

                    Divider().overlay(Color.white.opacity(0.08))

                    HStack(spacing: 14) {
                        Text("Đủ dữ liệu để chạy vòng nhận xét khi có:").font(.system(size: 12.5)).foregroundColor(LiquidPalette.textSecondary(scheme))
                        Stepper("\(store.scanMinTurns) lượt chat", value: $store.scanMinTurns, in: 5...500, step: 5).font(.system(size: 12.5))
                        Text("hoặc").font(.system(size: 12.5)).foregroundColor(LiquidPalette.textMuted(scheme))
                        Stepper("\(store.scanMinIssues) lượt có vấn đề", value: $store.scanMinIssues, in: 1...100).font(.system(size: 12.5))
                        Spacer()
                    }
                    .onChange(of: store.scanMinTurns) { _ in store.saveScanThresholds() }
                    .onChange(of: store.scanMinIssues) { _ in store.saveScanThresholds() }
                }
                .padding(16)
                .liquidGlassCard(cornerRadius: 15)
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 24)
        }
        .onAppear { store.diagnoseDB() }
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
