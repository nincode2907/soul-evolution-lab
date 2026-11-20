import SoulLabKit
import SwiftUI

struct PlanRoomSheet: View {
    @Environment(\.colorScheme) private var scheme
    @EnvironmentObject var store: LabStore
    @Environment(\.dismiss) var dismiss

    let item: ImprovementItem

    @State private var mode: PlanMode = .threeRound
    @State private var proposerProvider: WorkerProvider = .claude
    @State private var proposerModel: String = "sonnet"
    @State private var proposerEffort: WorkerEffort = .medium
    @State private var criticProvider: WorkerProvider = .agy
    @State private var criticModel: String = "gemini-4-neon-high"
    @State private var criticEffort: WorkerEffort = .high
    @State private var tokenCapK: String = "500"

    @State private var preparedPacket: PacketRecord?
    @State private var packetContent: String = ""
    @State private var ownerAcknowledged = false
    @State private var localError: String?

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

                VStack(alignment: .leading, spacing: 10) {
                    Text("MODEL THEO VAI (MẶC ĐỊNH TỪ CÀI ĐẶT)").font(.system(size: 10.5, weight: .semibold)).tracking(0.8).foregroundColor(LiquidPalette.textMuted(scheme))
                    HStack {
                        Text("Đề xuất / Tổng hợp:").font(.system(size: 12.5)).foregroundColor(LiquidPalette.textSecondary(scheme)).frame(width: 140, alignment: .leading)
                        Picker("", selection: $proposerProvider) {
                            ForEach(WorkerProvider.allCases) { p in Text(p.displayName).tag(p) }
                        }
                        .labelsHidden()
                        .frame(width: 105)
                        modelPicker(provider: proposerProvider, selection: $proposerModel)
                        if proposerProvider == .claude {
                            Picker("", selection: $proposerEffort) {
                                ForEach(WorkerEffort.allCases) { e in Text("Effort: \(e.label)").tag(e) }
                            }
                            .labelsHidden()
                            .frame(width: 125)
                        }
                    }

                    if mode == .threeRound {
                        HStack {
                            Text("Phản biện (vòng 2):").font(.system(size: 12.5)).foregroundColor(LiquidPalette.textSecondary(scheme)).frame(width: 140, alignment: .leading)
                            Picker("", selection: $criticProvider) {
                                ForEach(WorkerProvider.allCases) { p in Text(p.displayName).tag(p) }
                            }
                            .labelsHidden()
                            .frame(width: 105)
                            modelPicker(provider: criticProvider, selection: $criticModel)
                            if criticProvider == .claude {
                                Picker("", selection: $criticEffort) {
                                    ForEach(WorkerEffort.allCases) { e in Text("Effort: \(e.label)").tag(e) }
                                }
                                .labelsHidden()
                                .frame(width: 125)
                            }
                        }
                    }

                    HStack {
                        Text("Trần token mục (k):").font(.system(size: 12.5)).foregroundColor(LiquidPalette.textSecondary(scheme)).frame(width: 140, alignment: .leading)
                        TextField("500", text: $tokenCapK).frame(width: 80).textFieldStyle(.roundedBorder)
                        Spacer()
                        if let proj = store.selectedProject, proj.dataPolicy == .askFirst {
                            Button("Cho phép \(proposerProvider.rawValue)/\(proposerModel)") {
                                store.allowPolicyOnce(projectId: proj.id, provider: proposerProvider, model: proposerModel)
                                if mode == .threeRound {
                                    store.allowPolicyOnce(projectId: proj.id, provider: criticProvider, model: criticModel)
                                }
                            }
                            .buttonStyle(LiquidGlassButtonStyle())
                        }
                    }
                }
                .padding(14)
                .liquidGlassCard(cornerRadius: 14)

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
            }
            .padding(24)
        }
        .frame(width: 780)
        .onAppear {
            mode = store.defaultPlanMode
            proposerProvider = store.defaultProposerProvider
            proposerModel = store.defaultProposerModel
            proposerEffort = store.defaultProposerEffort
            criticProvider = store.defaultCriticProvider
            criticModel = store.defaultCriticModel
            criticEffort = store.defaultCriticEffort
        }
    }

    @ViewBuilder
    private func modelPicker(provider: WorkerProvider, selection: Binding<String>) -> some View {
        let options = provider == .claude ? store.claudeModels : store.agyModels
        if options.isEmpty {
            TextField("Model ID", text: selection).textFieldStyle(.roundedBorder)
        } else {
            Picker("", selection: selection) {
                ForEach(options) { opt in Text(opt.label).tag(opt.id) }
            }
            .onAppear {
                if !options.contains(where: { $0.id == selection.wrappedValue }), let first = options.first {
                    selection.wrappedValue = first.id
                }
            }
        }
    }

    private func buildPreview() {
        guard let proj = store.selectedProject else { return }
        do {
            let res = try store.engine.preparePlanPacket(project: proj, item: item, provider: proposerProvider, model: proposerModel)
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
            let cap = max(50, Int(tokenCapK) ?? 500) * 1000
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
                tokenCap: cap
            )
            dismiss()
        } catch {
            localError = error.localizedDescription
        }
    }
}
