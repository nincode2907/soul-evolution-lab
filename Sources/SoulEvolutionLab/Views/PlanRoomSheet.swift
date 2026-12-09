import SoulLabKit
import SwiftUI

struct PlanRoomSheet: View {
    @Environment(\.colorScheme) private var scheme
    @EnvironmentObject var store: LabStore
    @Environment(\.dismiss) var dismiss

    let item: ImprovementItem

    @State private var mode: PlanMode = .threeRound
    @State private var proposerProvider: WorkerProvider = .claude
    @State private var proposerModel: String = "claude-sonnet-5-5"
    @State private var proposerEffort: WorkerEffort = .medium
    @State private var criticProvider: WorkerProvider = .agy
    @State private var criticModel: String = "gemini-4-neon-high"
    @State private var criticEffort: WorkerEffort = .high

    @State private var preparedPacket: PacketRecord?
    @State private var packetContent: String = ""
    @State private var ownerAcknowledged = false
    /// The owner's order or adjustment for this planning run; part of the packet he previews, so editing it voids the preview.
    @State private var ownerNote: String = ""
    @State private var previewedNote: String = ""
    @State private var localError: String?

    private var hasPlan: Bool { ((try? store.db.latestPlan(itemId: item.id)) ?? nil) != nil }

    var body: some View {
        ZStack {
            LiquidCanvasBackground()
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        LiquidPill(text: "Phòng kế hoạch · ITEM-\(item.id)", dotColor: LiquidPalette.accentBlue, tint: LiquidPalette.accentBlue, filled: true)
                        Text(item.title).font(.system(size: 20, weight: .bold)).foregroundColor(LiquidPalette.textPrimary(scheme))
                    }
                    Spacer()
                    Picker("Chế độ", selection: $mode) {
                        ForEach(PlanMode.allCases) { m in Text(m.label).tag(m) }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 260)
                }
                .editable("plan.header", "Đầu phòng kế hoạch")

                OwnerNoteBox(
                    title: hasPlan ? "SẾP CHỈNH KẾ HOẠCH" : "SẾP DẶN THÊM",
                    placeholder: hasPlan
                        ? "Ghi điều sếp muốn đổi trong kế hoạch hiện tại (bỏ phần X, thêm kiểm Y, làm theo hướng Z…). AI sửa kế hoạch đó theo lời sếp, không viết lại từ đầu; lời sếp nằm trong gói gửi đi bên dưới."
                        : "Không bắt buộc. Hướng sếp muốn, điều cần tránh, phạm vi…; lời sếp nằm trong gói gửi đi bên dưới.",
                    text: $ownerNote, height: 84
                )
                .padding(14)
                .liquidGlassCard(cornerRadius: 14)
                .editable("plan.ownerNote", "Ô sếp dặn / chỉnh kế hoạch")
                .onChange(of: ownerNote) { newValue in
                    store.setOwnerNote(item.id, newValue)   // closing the sheet keeps what the owner wrote
                    // The packet no longer shows what will be sent: build and read it again.
                    if preparedPacket != nil, newValue != previewedNote {
                        preparedPacket = nil
                        packetContent = ""
                        ownerAcknowledged = false
                    }
                }

                VStack(alignment: .leading, spacing: 10) {
                    Text("MODEL THEO VAI (MẶC ĐỊNH TỪ CÀI ĐẶT)").font(.system(size: 10.5, weight: .semibold)).tracking(0.8).foregroundColor(LiquidPalette.textMuted(scheme))
                    HStack(alignment: .top) {
                        Text("Đề xuất / Tổng hợp:").font(.system(size: 12.5)).foregroundColor(LiquidPalette.textSecondary(scheme)).frame(width: 140, alignment: .leading).padding(.top, 3)
                        ModelPickerRow(provider: $proposerProvider, model: $proposerModel, effort: $proposerEffort, providerWidth: 105, modelWidth: nil, effortWidth: 105, remember: "plan.proposer")
                    }

                    if mode == .threeRound {
                        HStack(alignment: .top) {
                            Text("Phản biện (vòng 2):").font(.system(size: 12.5)).foregroundColor(LiquidPalette.textSecondary(scheme)).frame(width: 140, alignment: .leading).padding(.top, 3)
                            ModelPickerRow(provider: $criticProvider, model: $criticModel, effort: $criticEffort, providerWidth: 105, modelWidth: nil, effortWidth: 105, remember: "plan.critic")
                        }
                    }
                }
                .padding(14)
                .liquidGlassCard(cornerRadius: 14)
                .editable("plan.models", "Model theo vai")

                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("GÓI DỮ LIỆU GỬI ĐI (BẮT BUỘC XEM TRƯỚC)").font(.system(size: 10.5, weight: .semibold)).tracking(0.8).foregroundColor(LiquidPalette.textMuted(scheme))
                        Spacer()
                        Button("Dựng & Xem gói gửi đi") { buildPreview() }
                            .buttonStyle(LiquidGlassButtonStyle())
                    }

                    if let pkt = preparedPacket {
                        Text("\(pkt.bytes) bytes · SHA-256: \(String(pkt.sha256.prefix(12))) · Chữ sếp: \(pkt.hasOwnerText ? "Có" : "Không") · Ký ức: Không")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundColor(LiquidPalette.accentBlue)
                    }

                    if !packetContent.isEmpty {
                        ScrollView {
                            Text(packetContent)
                                .font(.system(size: 11.5, design: .monospaced))
                                .foregroundColor(LiquidPalette.textPrimary(scheme))
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .textSelection(.enabled)
                        }
                        .frame(height: 220)
                        .padding(10)
                        .liquidGlassCard(cornerRadius: 10)

                        Toggle("Tôi đã xem đúng từng byte gói gửi đi và đồng ý gửi tới \(proposerProvider.rawValue) (\(proposerModel))", isOn: $ownerAcknowledged)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundColor(LiquidPalette.textPrimary(scheme))
                            .pointerCursor()
                    }
                }
                .padding(14)
                .liquidGlassCard(cornerRadius: 14)
                .editable("plan.packet", "Gói dữ liệu gửi đi")

                if let err = localError {
                    Text(err).font(.system(size: 12.5)).foregroundColor(LiquidPalette.accentCoral)
                }

                HStack {
                    Spacer()
                    Button("Đóng") { dismiss() }.buttonStyle(LiquidGlassButtonStyle())
                    Button("Chạy lập kế hoạch") { startPlanning() }
                        .buttonStyle(LiquidGlassButtonStyle(prominent: true))
                        .disabled(preparedPacket == nil || !ownerAcknowledged || store.isStopped)
                }
                .editable("plan.actions", "Nút đóng / chạy lập kế hoạch")
            }
            .padding(24)
        }
        .frame(width: 780)
        .tweakablePopup("plan-room", "Cả phòng kế hoạch")
        .onAppear {
            ownerNote = store.ownerNote(item.id)
            mode = store.defaultPlanMode
            proposerProvider = store.defaultProposerProvider
            proposerModel = store.defaultProposerModel
            proposerEffort = store.defaultProposerEffort
            criticProvider = store.defaultCriticProvider
            criticModel = store.defaultCriticModel
            criticEffort = store.defaultCriticEffort
        }
    }

    private func buildPreview() {
        guard let proj = store.selectedProject else { return }
        do {
            let res = try store.engine.preparePlanPacket(project: proj, item: item, provider: proposerProvider, model: proposerModel, ownerNote: ownerNote)
            previewedNote = ownerNote
            preparedPacket = res.packet
            packetContent = res.content
            ownerAcknowledged = false
            localError = nil
        } catch {
            localError = error.localizedDescription
        }
    }

    private func startPlanning() {
        guard var pkt = preparedPacket else { return }
        do {
            try store.db.acknowledgePacket(id: pkt.id)
            pkt.previewAckAt = ISO8601DateFormatter().string(from: Date())
            store.runPlanAsync(
                item: item,
                packet: pkt,
                packetContent: packetContent,
                mode: mode,
                proposerProvider: proposerProvider,
                proposerModel: proposerModel,
                proposerEffort: proposerEffort,
                criticProvider: criticProvider,
                criticModel: criticModel,
                criticEffort: criticEffort,
                ownerNote: previewedNote
            )
            dismiss()
        } catch {
            localError = error.localizedDescription
        }
    }
}
