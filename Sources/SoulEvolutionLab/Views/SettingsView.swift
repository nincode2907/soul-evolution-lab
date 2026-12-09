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

    private var workerPermissionCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("QUYỀN CỦA AI KHI VIẾT CODE")
                .font(.system(size: 11, weight: .semibold)).tracking(0.8).foregroundColor(LiquidPalette.textMuted(scheme))
            Picker("", selection: Binding(get: { store.workerPermissionMode }, set: { store.setWorkerPermissionMode($0) })) {
                ForEach(WorkerPermissionMode.allCases) { m in Text(m.label).tag(m) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 360)
            Text(store.workerPermissionMode == .ask
                 ? "Sửa file trong worktree thì AI tự làm. Lệnh khác (cargo, npm, mạng…) hiện hộp xin quyền: Enter cho phép, ⌘Enter cho phép cả loại lệnh đó tới hết lượt, Esc từ chối. Không trả lời trong 15 phút thì lệnh bị từ chối."
                 : "AI được chạy mọi lệnh mà không hỏi. Mỗi lệnh được cho phép đều ghi vào log quyền để xem lại. Codex vẫn chỉ ghi được trong worktree nhưng được dùng mạng.")
                .font(.system(size: 11.5)).foregroundColor(LiquidPalette.textMuted(scheme))
                .fixedSize(horizontal: false, vertical: true)
            Text("Chỉ vai viết code đổi theo lựa chọn này; các vai chỉ đọc vẫn chỉ được Read, Grep, Glob. Codex không hỏi được nên ở chế độ «Hỏi từng lần» vẫn chạy trong sandbox như cũ.")
                .font(.system(size: 11.5)).foregroundColor(LiquidPalette.textMuted(scheme))
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                Button("Mở log quyền") {
                    let url = PermissionAudit.logURL(store.paths)
                    if !FileManager.default.fileExists(atPath: url.path) {
                        FileManager.default.createFile(atPath: url.path, contents: nil, attributes: [.posixPermissions: 0o600])
                    }
                    NSWorkspace.shared.open(url)
                }
                .buttonStyle(LiquidGlassButtonStyle())
                Text(PermissionAudit.logURL(store.paths).path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
                    .font(.system(size: 11, design: .monospaced)).foregroundColor(LiquidPalette.textMuted(scheme))
                Spacer()
            }
        }
        .padding(16)
        .liquidGlassCard(cornerRadius: 15)
    }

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
                .editable("settings.header", "Đầu trang cài đặt")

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
                        Button("Quét lại danh sách model") {
                            store.refreshAll()
                        }
                        .buttonStyle(LiquidGlassButtonStyle())
                        Text("Chọn xong là tự lưu.").font(.system(size: 11.5)).foregroundColor(LiquidPalette.textMuted(scheme))
                        Spacer()
                    }
                }
                .padding(16)
                .liquidGlassCard(cornerRadius: 15)

                // 2b. What the code-writing AI may do beyond editing its worktree
                workerPermissionCard

                // 2c. The lab on the phone
                TelegramSettingsCard()

                // 3. Model prices (cost of each round replaces the old daily caps)
                VStack(alignment: .leading, spacing: 8) {
                    Text("GIÁ MODEL ĐỂ TÍNH CHI PHÍ VÒNG")
                        .font(.system(size: 11, weight: .semibold)).tracking(0.8).foregroundColor(LiquidPalette.textMuted(scheme))
                    Text("Lab không đặt trần token hay lượt gọi. Chi phí mỗi vòng = số token × giá model, giá lấy từ codex-server/data/models.json (tự chép lại mỗi khi file đó mới hơn). Muốn dừng thì bấm “Tạm dừng vòng” trên thanh chi phí khi vòng đang chạy.")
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
                }
                .padding(16)
                .liquidGlassCard(cornerRadius: 15)
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 24)
        }
        .onAppear { store.diagnoseDB() }
        // Every pick here is saved at once (owner 02/12/2026: a model set once stays set).
        .onChange(of: modelSettingsKey) { _ in store.saveModelSettings(quiet: true) }
    }

    private var modelSettingsKey: String {
        [store.defaultAIProvider.rawValue, store.defaultAIModel, store.defaultAIEffort.rawValue, store.defaultPlanMode.rawValue,
         store.defaultProposerProvider.rawValue, store.defaultProposerModel, store.defaultProposerEffort.rawValue,
         store.defaultCriticProvider.rawValue, store.defaultCriticModel, store.defaultCriticEffort.rawValue,
         store.defaultWorkerProvider.rawValue, store.defaultWorkerModel, store.defaultWorkerEffort.rawValue].joined(separator: "|")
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

/// Telegram bot: token and owner id (kept in ~/.soul-lab/secrets), on/off, check, and the bot's own log.
struct TelegramSettingsCard: View {
    @Environment(\.colorScheme) private var scheme
    @EnvironmentObject var store: LabStore
    @ObservedObject private var bot = TelegramBridge.shared
    @State private var token = ""
    @State private var ownerId = ""
    @State private var enabled = false
    @State private var sendDetails = true
    @State private var message = ""
    @State private var checking = false

    private var draft: TelegramConfig {
        TelegramConfig(token: token.trimmingCharacters(in: .whitespacesAndNewlines), ownerId: Int64(ownerId.trimmingCharacters(in: .whitespaces)) ?? 0,
                       enabled: enabled, sendDetails: sendDetails)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("ĐIỀU KHIỂN QUA TELEGRAM")
                    .font(.system(size: 11, weight: .semibold)).tracking(0.8).foregroundColor(LiquidPalette.textMuted(scheme))
                Spacer()
                Text(bot.status).font(.system(size: 11.5, weight: .medium))
                    .foregroundColor(bot.status == "Đang nghe" ? LiquidPalette.accentEmerald : LiquidPalette.textMuted(scheme))
            }
            Text("Nhận tin khi ticket chờ sếp hoặc AI xin quyền, bấm nút để cho phép, duyệt kế hoạch, làm vòng sau, merge; /status, /log, /stop. Chỉ tài khoản có user id dưới đây được nghe. Mac phải bật và My Lab phải mở.")
                .font(.system(size: 11.5)).foregroundColor(LiquidPalette.textMuted(scheme))
                .fixedSize(horizontal: false, vertical: true)
            Toggle("Bật bot", isOn: $enabled).toggleStyle(.switch)
            HStack {
                Text("Token bot:").font(.system(size: 13)).frame(width: 120, alignment: .leading)
                SecureField("123456:ABC… (từ @BotFather)", text: $token).textFieldStyle(.roundedBorder)
            }
            HStack {
                Text("User id của sếp:").font(.system(size: 13)).frame(width: 120, alignment: .leading)
                TextField("số, ví dụ 123456789 (hỏi @userinfobot)", text: $ownerId).textFieldStyle(.roundedBorder).frame(width: 260)
                Spacer()
            }
            Toggle("Gửi chi tiết (lệnh xin quyền, log, kế hoạch, review: có thể chứa code). Dự án deny_all không bao giờ gửi.", isOn: $sendDetails)
                .toggleStyle(.checkbox).font(.system(size: 12))
            HStack(spacing: 10) {
                Button("Lưu") {
                    do { try bot.save(draft); message = "Đã lưu." } catch { message = error.localizedDescription }
                }
                .buttonStyle(LiquidGlassButtonStyle(prominent: true))
                Button(checking ? "Đang kiểm tra…" : "Kiểm tra & gửi tin chào") {
                    checking = true
                    let c = draft
                    Task { message = await bot.check(c); checking = false }
                }
                .buttonStyle(LiquidGlassButtonStyle())
                .disabled(checking || draft.token.isEmpty)
                Button("Mở log Telegram") {
                    let url = TelegramAudit.logURL(store.paths)
                    if !FileManager.default.fileExists(atPath: url.path) {
                        FileManager.default.createFile(atPath: url.path, contents: nil, attributes: [.posixPermissions: 0o600])
                    }
                    NSWorkspace.shared.open(url)
                }
                .buttonStyle(LiquidGlassButtonStyle())
                Spacer()
            }
            if !message.isEmpty {
                Text(message).font(.system(size: 11.5)).foregroundColor(LiquidPalette.textSecondary(scheme))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text("Cách lấy: nhắn @BotFather lệnh /newbot để có token; nhắn @userinfobot để biết user id; mở bot vừa tạo và bấm Start một lần.")
                .font(.system(size: 11)).foregroundColor(LiquidPalette.textMuted(scheme))
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .liquidGlassCard(cornerRadius: 15)
        .onAppear {
            let c = bot.config
            token = c.token
            ownerId = c.ownerId == 0 ? "" : String(c.ownerId)
            enabled = c.enabled
            sendDetails = c.sendDetails
        }
    }
}
