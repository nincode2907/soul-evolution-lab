import SoulLabKit
import SwiftUI

/// «Phòng ý tưởng» (owner 08/12/2026), opened by «Tạo project mới». Four stages in one large sheet:
/// 1 the idea and who talks (a lead model, an optional advisor model), 2 the discussion beside the blueprint it builds,
/// 3 settling and creating the project, 4 the plan as a checklist that ticks as the work gets done.
/// Every stage keeps a live log of the call in progress at the bottom, so the owner sees what is happening.
struct IdeaRoomSheet: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject var store: LabStore
    @ObservedObject var room: IdeaRoomStore

    @State private var quick = false
    @Namespace private var stepper

    private var eco: EcosystemStore { store.eco }

    var body: some View {
        ZStack {
            LiquidCanvasBackground()
            if quick, let d = room.draft {
                NewProjectSheet(initialName: d.name, initialIdea: d.idea).environmentObject(store)
            } else if let d = room.draft {
                VStack(spacing: 0) {
                    header(d).editable("idea.header", "Đầu phòng ý tưởng")
                    Divider().opacity(0.5)
                    Group {
                        switch d.stage {
                        case .start: IdeaStartStage(room: room, quick: $quick, close: close).editable("idea.start", "Bước viết ý tưởng")
                        case .discuss: IdeaDiscussStage(room: room)
                        case .finalize: IdeaFinalizeStage(room: room).editable("idea.finalize", "Bước chốt")
                        case .building: IdeaBuildStage(room: room, close: close).editable("idea.building", "Bước xây dựng")
                        }
                    }
                    .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity), removal: .opacity))
                }
                .animation(.spring(response: 0.45, dampingFraction: 0.86), value: d.stage)
            } else {
                ProgressView()
            }
        }
        .frame(minWidth: 1100, idealWidth: 1260, maxWidth: 1600, minHeight: 740, idealHeight: 860, maxHeight: 1200)
        .tweakablePopup("idea-room", "Cả phòng ý tưởng")
        .onAppear {
            if room.draft == nil {
                if let id = ProcessInfo.processInfo.environment["SOUL_LAB_IDEA"], room.drafts.contains(where: { $0.id == id }) { room.open(id) }
                else { room.newDraft(lead: defaultLead, advisor: defaultAdvisor) }
            }
            if eco.registry == nil { store.refreshEcosystem() }
        }
        .interactiveDismissDisabled(eco.birthRunning)
    }

    private var defaultLead: IdeaAI {
        IdeaAI(provider: store.defaultWorkerProvider, model: store.defaultWorkerModel, effort: WorkerEffort.high.rawValue)
    }

    /// Another maker than the lead when one is switched on: a second view is worth more from a different model family.
    private var defaultAdvisor: IdeaAI {
        let others = store.providerOptions().filter { $0 != store.defaultWorkerProvider && store.enabledProviders.contains($0) }
        let other = others.first { !store.models(for: $0).isEmpty } ?? store.defaultWorkerProvider
        let model = store.models(for: other).first(where: { $0.id != store.defaultWorkerModel })?.id ?? store.models(for: other).first?.id ?? ""
        return IdeaAI(provider: other, model: model, effort: WorkerEffort.medium.rawValue)
    }

    private func close() {
        guard !eco.birthRunning else { return }
        if room.draft?.stage == .finalize { eco.clearBirth() }
        room.close()
        dismiss()
    }

    // MARK: Header

    private func header(_ d: IdeaDraft) -> some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text(d.stage == .building ? "Xây dựng · \(d.displayName)" : "Phòng ý tưởng · \(d.displayName)")
                    .font(.system(size: 18, weight: .bold)).foregroundColor(LiquidPalette.textPrimary(scheme)).lineLimit(1)
                Text(d.slug.isEmpty ? "\(Portfolio.defaultRoot)/…" : "\((Portfolio.defaultRoot as NSString).appendingPathComponent(d.slug)) · \(d.kind.label)")
                    .font(.system(size: 11.5, design: .monospaced)).foregroundColor(LiquidPalette.textMuted(scheme)).lineLimit(1)
            }
            .frame(maxWidth: 340, alignment: .leading)
            Spacer()
            stepperView(d.stage)
            Spacer()
            HStack(spacing: 10) {
                if d.costUSD > 0 {
                    Text(d.costUSD.usdText).font(.system(size: 11.5, design: .monospaced)).foregroundColor(LiquidPalette.textSecondary(scheme))
                        .help("Chi phí các lượt model của nháp này")
                }
                Text(room.busy ? "Đang chạy…" : "Đã tự lưu").font(.system(size: 11.5)).foregroundColor(LiquidPalette.textMuted(scheme))
                Button(d.stage == .building ? "Đóng" : "Để sau") { close() }
                    .buttonStyle(LiquidGlassButtonStyle()).disabled(eco.birthRunning)
                    .help(d.stage == .building ? "" : "Đóng lại; mở tiếp từ «Đang bàn ý tưởng» ở Nhà")
            }
            .fixedSize()
        }
        .padding(.horizontal, 20).padding(.vertical, 12)
    }

    private func stepperView(_ stage: IdeaStage) -> some View {
        let steps: [(IdeaStage, String)] = [(.start, "Ý tưởng"), (.discuss, "Bàn"), (.finalize, "Chốt"), (.building, "Xây dựng")]
        let order: [IdeaStage] = steps.map(\.0)
        let current = order.firstIndex(of: stage) ?? 0
        return HStack(spacing: 6) {
            ForEach(Array(steps.enumerated()), id: \.offset) { i, s in
                if i > 0 {
                    Capsule().fill(i <= current ? LiquidPalette.accentEmerald.opacity(0.7) : LiquidPalette.textMuted(scheme).opacity(0.3))
                        .frame(width: 18, height: 2)
                }
                HStack(spacing: 5) {
                    if i < current {
                        Image(systemName: "checkmark").font(.system(size: 9.5, weight: .bold))
                    } else {
                        Text("\(i + 1)").font(.system(size: 11, weight: .bold))
                    }
                    Text(s.1).font(.system(size: 12, weight: .semibold))
                }
                .lineLimit(1).fixedSize()
                .padding(.horizontal, 10).padding(.vertical, 5)
                .foregroundColor(i == current ? .white : (i < current ? LiquidPalette.accentEmerald : LiquidPalette.textSecondary(scheme)))
                .background {
                    if i == current {
                        Capsule().fill(LiquidPalette.accentBlue).matchedGeometryEffect(id: "stage", in: stepper)
                    } else {
                        Capsule().fill(i < current ? LiquidPalette.accentEmerald.opacity(0.14) : Color.primary.opacity(0.05))
                    }
                }
            }
        }
    }
}

// MARK: - Shared pieces

/// A label row («NGƯỜI DẪN», «TRỢ LÝ GÓP Ý»…).
struct IdeaLabel: View {
    @Environment(\.colorScheme) private var scheme
    let text: String
    var body: some View {
        Text(text).font(.system(size: 10.5, weight: .semibold)).tracking(0.8).foregroundColor(LiquidPalette.textMuted(scheme))
    }
}

/// Three dots that rise and fall while a model writes.
struct TypingDots: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var color: Color
    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion)) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate
            HStack(spacing: 4) {
                ForEach(0..<3, id: \.self) { i in
                    Circle().fill(color).frame(width: 6, height: 6)
                        .offset(y: reduceMotion ? 0 : -3.5 * max(0, sin(t * 6 - Double(i) * 0.7)))
                        .opacity(reduceMotion ? 0.8 : 0.45 + 0.55 * max(0, sin(t * 6 - Double(i) * 0.7)))
                }
            }
        }
        .frame(height: 12)
    }
}

/// Seconds since `since`, ticking.
struct ElapsedText: View {
    let since: Date?
    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            let s = max(0, Int(ctx.date.timeIntervalSince(since ?? ctx.date)))
            Text(s < 60 ? "\(s) giây" : "\(s / 60) phút \(s % 60) giây").monospacedDigit()
        }
    }
}

/// A bar that grows to `value` (0…1).
struct GrowBar: View {
    @Environment(\.colorScheme) private var scheme
    var value: Double
    var color: Color = LiquidPalette.accentEmerald
    var height: CGFloat = 7
    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(scheme == .dark ? Color.white.opacity(0.12) : Color.black.opacity(0.08))
                Capsule().fill(LinearGradient(colors: [color.opacity(0.75), color], startPoint: .leading, endPoint: .trailing))
                    .frame(width: max(value > 0 ? height : 0, geo.size.width * min(1, max(0, value))))
                    .shadow(color: color.opacity(0.5), radius: 4)
            }
        }
        .frame(height: height)
        .animation(.spring(response: 0.6, dampingFraction: 0.8), value: value)
    }
}

/// The live log at the bottom of every stage: what the model (or the lab) is doing now.
struct IdeaLogDrawer: View {
    @Environment(\.colorScheme) private var scheme
    let title: String
    let text: String
    let running: Bool
    var since: Date? = nil
    var placeholder = "Chưa có lượt nào chạy. Log của model hiện ở đây khi nó làm việc."
    @AppStorage("ideaRoom.logOpen") private var open = true

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                withAnimation(.easeOut(duration: 0.2)) { open.toggle() }
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: "chevron.right").font(.system(size: 9.5, weight: .bold)).rotationEffect(.degrees(open ? 90 : 0))
                    PulsingDot(color: running ? LiquidPalette.accentBlue : LiquidPalette.textMuted(scheme), size: 6, active: running)
                        .id(running)
                    IdeaLabel(text: "LOG · \(title.uppercased())")
                    if running, let since {
                        ElapsedText(since: since).font(.system(size: 11)).foregroundColor(LiquidPalette.textSecondary(scheme))
                    }
                    Spacer()
                    if !open && !text.isEmpty {
                        Text(text.split(whereSeparator: \.isNewline).last.map(String.init) ?? "")
                            .font(.system(size: 11, design: .monospaced)).foregroundColor(LiquidPalette.textMuted(scheme)).lineLimit(1)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if open {
                AutoScrollLog(text: text, placeholder: placeholder, height: 104, running: running, since: since)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
        }
        .padding(.horizontal, 20).padding(.vertical, 10)
    }
}

/// «Đã chốt», «Đang bàn», «AI đề xuất»; clickable to settle or reopen a line.
struct MarkPill: View {
    let mark: IdeaMark
    var action: (() -> Void)? = nil
    var body: some View {
        let color = mark == .agreed ? LiquidPalette.accentEmerald : (mark == .discussing ? LiquidPalette.accentAmber : LiquidPalette.accentBlue)
        let pill = Text(mark.label).font(.system(size: 11, weight: .semibold)).foregroundColor(color)
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(Capsule().fill(color.opacity(0.15)))
        if let action {
            Button(action: action) { pill }.buttonStyle(.plain).pointerCursor()
                .help(mark == .agreed ? "Bấm để mở lại bàn tiếp" : "Bấm để chốt dòng này")
        } else {
            pill
        }
    }
}

extension IdeaRoomStore {
    func binding(_ kp: WritableKeyPath<IdeaDraft, IdeaAI>) -> (provider: Binding<WorkerProvider>, model: Binding<String>, effort: Binding<WorkerEffort>) {
        (Binding(get: { self.draft?[keyPath: kp].provider ?? .claude }, set: { v in self.update { $0[keyPath: kp].provider = v } }),
         Binding(get: { self.draft?[keyPath: kp].model ?? "" }, set: { v in self.update { $0[keyPath: kp].model = v } }),
         Binding(get: { WorkerEffort(rawValue: self.draft?[keyPath: kp].effort ?? "") ?? .medium },
                 set: { v in self.update { $0[keyPath: kp].effort = v.rawValue } }))
    }
}

// MARK: - 1 · Start

struct IdeaStartStage: View {
    @Environment(\.colorScheme) private var scheme
    @EnvironmentObject var store: LabStore
    @ObservedObject var room: IdeaRoomStore
    @Binding var quick: Bool
    let close: () -> Void

    var body: some View {
        let d = room.draft
        let lead = room.binding(\.lead)
        let advisor = room.binding(\.advisor)
        ScrollView {
            VStack(spacing: 22) {
                VStack(spacing: 6) {
                    Text("Project mới bắt đầu từ một ý tưởng").font(.system(size: 26, weight: .bold)).foregroundColor(LiquidPalette.textPrimary(scheme))
                    Text("Sếp viết vài dòng. Người dẫn hỏi lại, cùng sếp làm rõ chức năng và kế hoạch. Chốt xong lab mới tạo thư mục.")
                        .font(.system(size: 14)).foregroundColor(LiquidPalette.textSecondary(scheme)).multilineTextAlignment(.center)
                }
                .padding(.top, 28)

                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .bottom, spacing: 12) {
                        VStack(alignment: .leading, spacing: 5) {
                            IdeaLabel(text: "TÊN PROJECT")
                            TextField("vd: Sổ Quán Cà Phê", text: Binding(get: { d?.name ?? "" }, set: { v in room.update { $0.name = v } }))
                                .textFieldStyle(.roundedBorder).font(.system(size: 14))
                        }
                        VStack(alignment: .leading, spacing: 5) {
                            IdeaLabel(text: "LOẠI PROJECT")
                            Picker("", selection: Binding(get: { d?.kind ?? .dockerWeb }, set: { v in room.update { $0.kind = v } })) {
                                ForEach(ProjectKind.allCases) { k in Label(k.label, systemImage: k.icon).tag(k) }
                            }
                            .labelsHidden().frame(width: 210)
                        }
                    }
                    OwnerNoteBox(title: "Ý TƯỞNG CỦA SẾP",
                                 placeholder: "Viết thô cũng được: project này để làm gì, cho ai dùng, điều gì quan trọng nhất.",
                                 text: Binding(get: { d?.idea ?? "" }, set: { v in room.update { $0.idea = v } }), height: 110)
                }
                .padding(16)
                .liquidGlassCard(cornerRadius: 16)

                HStack(alignment: .top, spacing: 14) {
                    VStack(alignment: .leading, spacing: 9) {
                        HStack(spacing: 7) {
                            Circle().fill(LiquidPalette.accentBlue).frame(width: 9, height: 9)
                            IdeaLabel(text: "NGƯỜI DẪN · BẮT BUỘC")
                        }
                        Text("Hỏi lại sếp, viết bản thiết kế, soạn kế hoạch. Cũng là model dựng nền repo lúc khởi tạo.")
                            .font(.system(size: 12)).foregroundColor(LiquidPalette.textSecondary(scheme)).fixedSize(horizontal: false, vertical: true)
                        ModelPickerRow(provider: lead.provider, model: lead.model, effort: lead.effort, providerWidth: 96, modelWidth: nil, effortWidth: 90, remember: "idea.lead")
                    }
                    .padding(16).frame(maxWidth: .infinity, alignment: .leading)
                    .liquidGlassCard(cornerRadius: 16)

                    VStack(alignment: .leading, spacing: 9) {
                        HStack(spacing: 7) {
                            Circle().fill(LiquidPalette.accentAmber).frame(width: 9, height: 9)
                            IdeaLabel(text: "TRỢ LÝ GÓP Ý · TÙY CHỌN")
                            Spacer()
                            Toggle("", isOn: Binding(get: { d?.advisorOn ?? false }, set: { v in withAnimation { room.update { $0.advisorOn = v } } }))
                                .toggleStyle(.switch).labelsHidden().tint(LiquidPalette.accentAmber)
                        }
                        Text("Đọc cùng cuộc bàn, chỉ ra chỗ thiếu, chỗ làm quá tay. Nên chọn hãng khác người dẫn.")
                            .font(.system(size: 12)).foregroundColor(LiquidPalette.textSecondary(scheme)).fixedSize(horizontal: false, vertical: true)
                        if d?.advisorOn == true {
                            ModelPickerRow(provider: advisor.provider, model: advisor.model, effort: advisor.effort, providerWidth: 96, modelWidth: nil, effortWidth: 90, remember: "idea.advisor")
                            Picker("", selection: Binding(get: { d?.advisorMode ?? .everyTurn }, set: { v in room.update { $0.advisorMode = v } })) {
                                ForEach(AdvisorMode.allCases) { m in Text(m.label).tag(m) }
                            }
                            .pickerStyle(.segmented).labelsHidden()
                            .transition(.opacity)
                        }
                    }
                    .padding(16).frame(maxWidth: .infinity, alignment: .leading)
                    .liquidGlassCard(cornerRadius: 16)
                    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(LiquidPalette.accentAmber.opacity(d?.advisorOn == true ? 0.55 : 0.15), style: StrokeStyle(lineWidth: 1, dash: [5, 4])))
                }

                HStack(spacing: 10) {
                    Text("Chưa tạo gì trên đĩa ở bước này. Nháp tự lưu, mở lại từ «Đang bàn ý tưởng» ở Nhà.")
                        .font(.system(size: 12)).foregroundColor(LiquidPalette.textMuted(scheme))
                    Spacer()
                    Button("Huỷ") { close() }.buttonStyle(LiquidGlassButtonStyle())
                    Button("Khởi tạo luôn, bỏ qua bàn bạc") { quick = true }.buttonStyle(LiquidGlassButtonStyle())
                        .disabled(d?.slug.isEmpty ?? true)
                    Button { room.start() } label: { Label("Bắt đầu bàn", systemImage: "bubble.left.and.bubble.right.fill") }
                        .buttonStyle(LiquidGlassButtonStyle(prominent: true))
                        .keyboardShortcut(.return, modifiers: .command)
                        .disabled((d?.slug.isEmpty ?? true) || (d?.idea.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
                                  || (d?.lead.model.isEmpty ?? true) || (d?.advisorOn == true && d?.advisor.model.isEmpty == true))
                }
            }
            .frame(maxWidth: 900)
            .padding(24)
            .frame(maxWidth: .infinity)
        }
    }
}

// MARK: - 2 · Discuss

struct IdeaDiscussStage: View {
    @Environment(\.colorScheme) private var scheme
    @ObservedObject var room: IdeaRoomStore
    @State private var input = ""
    @State private var tab = "features"
    @State private var showLeadPicker = false
    @State private var showAdvisorPicker = false

    var body: some View {
        if let d = room.draft {
            VStack(spacing: 0) {
                modelBar(d).editable("idea.models", "Thanh chọn model")
                Divider().opacity(0.4)
                HStack(spacing: 0) {
                    chat(d).frame(minWidth: 480, maxWidth: .infinity).editable("idea.chat", "Khung bàn với người dẫn")
                    Divider().opacity(0.4)
                    IdeaBlueprintPanel(room: room, tab: $tab).frame(minWidth: 440, maxWidth: .infinity)
                        .editable("idea.blueprint", "Bản thiết kế (ý tưởng, chức năng, kế hoạch, câu hỏi)")
                }
                Divider().opacity(0.4)
                IdeaLogDrawer(title: room.thinking == .advisor ? "trợ lý góp ý · \(d.advisor.model)" : "người dẫn · \(d.lead.model)",
                              text: room.logText, running: room.busy, since: room.thinkingSince)
                    .editable("idea.log", "Ngăn log của model")
                Divider().opacity(0.4)
                footer(d).editable("idea.footer", "Chân phòng ý tưởng")
            }
            .onChange(of: room.flash) { f in
                // Show the card the lead just changed, unless the owner is reading another one that also changed.
                if !f.isEmpty, !f.contains(tab), let first = ["features", "idea", "plan", "questions"].first(where: f.contains) {
                    withAnimation(.easeOut(duration: 0.25)) { tab = first }
                }
            }
        }
    }

    private func modelBar(_ d: IdeaDraft) -> some View {
        let lead = room.binding(\.lead)
        let advisor = room.binding(\.advisor)
        return HStack(spacing: 12) {
            IdeaLabel(text: "NGƯỜI DẪN")
            Button { showLeadPicker.toggle() } label: {
                HStack(spacing: 7) { Circle().fill(LiquidPalette.accentBlue).frame(width: 8, height: 8); Text(d.lead.label) }
            }
            .buttonStyle(LiquidGlassButtonStyle()).disabled(room.busy)
            .popover(isPresented: $showLeadPicker) {
                ModelPickerRow(provider: lead.provider, model: lead.model, effort: lead.effort, providerWidth: 96, modelWidth: 220, effortWidth: 90).padding(14)
            }
            Rectangle().fill(Color.primary.opacity(0.15)).frame(width: 1, height: 22).padding(.horizontal, 4)
            IdeaLabel(text: "TRỢ LÝ GÓP Ý")
            Toggle("", isOn: Binding(get: { d.advisorOn }, set: { v in withAnimation { room.update { $0.advisorOn = v } } }))
                .toggleStyle(.switch).labelsHidden().tint(LiquidPalette.accentAmber).controlSize(.small)
            if d.advisorOn {
                Button { showAdvisorPicker.toggle() } label: {
                    HStack(spacing: 7) { Circle().fill(LiquidPalette.accentAmber).frame(width: 8, height: 8); Text(d.advisor.label) }
                }
                .buttonStyle(LiquidGlassButtonStyle()).disabled(room.busy)
                .popover(isPresented: $showAdvisorPicker) {
                    ModelPickerRow(provider: advisor.provider, model: advisor.model, effort: advisor.effort, providerWidth: 96, modelWidth: 220, effortWidth: 90).padding(14)
                }
                Picker("", selection: Binding(get: { d.advisorMode }, set: { v in room.update { $0.advisorMode = v } })) {
                    ForEach(AdvisorMode.allCases) { m in Text(m.label).tag(m) }
                }
                .pickerStyle(.segmented).labelsHidden().frame(width: 270)
                .transition(.opacity.combined(with: .move(edge: .leading)))
            } else {
                Text("Đang tắt: chỉ sếp và người dẫn bàn với nhau.").font(.system(size: 12)).foregroundColor(LiquidPalette.textMuted(scheme))
            }
            Spacer()
        }
        .font(.system(size: 12.5))
        .padding(.horizontal, 20).padding(.vertical, 9)
        .background(Color.primary.opacity(scheme == .dark ? 0.03 : 0.02))
    }

    private func chat(_ d: IdeaDraft) -> some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        ForEach(d.messages) { m in
                            IdeaBubble(room: room, message: m, isLastLead: m.id == d.messages.last(where: { $0.speaker == .lead })?.id && d.messages.last?.speaker != .owner)
                                .id(m.id)
                                .transition(.asymmetric(insertion: .move(edge: .bottom).combined(with: .opacity), removal: .opacity))
                        }
                        if let who = room.thinking {
                            thinkingBubble(who, d).id("thinking")
                                .transition(.scale(scale: 0.9, anchor: .bottomLeading).combined(with: .opacity))
                        }
                        if let e = room.error {
                            Label(e, systemImage: "exclamationmark.triangle.fill").font(.system(size: 12))
                                .foregroundColor(LiquidPalette.accentCoral).textSelection(.enabled)
                        }
                        Color.clear.frame(height: 1).id("bottom")
                    }
                    .padding(.horizontal, 20).padding(.vertical, 16)
                    .animation(.spring(response: 0.42, dampingFraction: 0.85), value: d.messages.count)
                    .animation(.easeOut(duration: 0.25), value: room.thinking)
                }
                .onChange(of: d.messages.count) { _ in withAnimation(.easeOut(duration: 0.3)) { proxy.scrollTo("bottom", anchor: .bottom) } }
                .onChange(of: room.thinking) { _ in withAnimation(.easeOut(duration: 0.3)) { proxy.scrollTo("bottom", anchor: .bottom) } }
                .onAppear { proxy.scrollTo("bottom", anchor: .bottom) }
            }
            composer(d)
        }
    }

    private func thinkingBubble(_ who: IdeaSpeaker, _ d: IdeaDraft) -> some View {
        let advisor = who == .advisor
        let color = advisor ? LiquidPalette.accentAmber : LiquidPalette.accentBlue
        return HStack(spacing: 10) {
            TypingDots(color: color)
            Text(advisor ? "\(d.advisor.model) đang đọc cuộc bàn để góp ý…" : "\(d.lead.model) đang suy nghĩ…")
                .font(.system(size: 12.5, weight: .medium)).foregroundColor(color)
            ElapsedText(since: room.thinkingSince).font(.system(size: 11.5)).foregroundColor(LiquidPalette.textMuted(scheme))
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(color.opacity(0.10)))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(color.opacity(0.35)))
        .padding(.leading, advisor ? 28 : 0)
    }

    private func composer(_ d: IdeaDraft) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            FlowRow(spacing: 7) {
                quickButton("Hỏi tôi tiếp", "questionmark.bubble", .askMore)
                quickButton("Thu hẹp đợt đầu", "arrow.down.right.and.arrow.up.left", .narrow)
                quickButton("Phản biện ý này", "exclamationmark.bubble", .challenge)
                quickButton("Soạn kế hoạch", "list.number", .plan)
                if d.advisorOn {
                    quickButton("Nhờ trợ lý góp ý", "lightbulb", .advisor, tint: LiquidPalette.accentAmber)
                }
            }
            HStack(alignment: .bottom, spacing: 10) {
                TextField("Nói thêm ý của sếp, hoặc trả lời câu hỏi… (⌘↩ để gửi)", text: $input, axis: .vertical)
                    .textFieldStyle(.plain).font(.system(size: 13.5)).lineLimit(1...5)
                    .padding(.horizontal, 12).padding(.vertical, 10)
                    .liquidGlassCard(cornerRadius: 10)
                Button {
                    room.send(input)
                    input = ""
                } label: {
                    Image(systemName: "paperplane.fill").font(.system(size: 14, weight: .semibold)).frame(width: 22, height: 22)
                }
                .buttonStyle(LiquidGlassButtonStyle(prominent: true))
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(room.busy || input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .help("Gửi (⌘↩)")
            }
        }
        .padding(.horizontal, 20).padding(.vertical, 12)
    }

    private func quickButton(_ title: String, _ icon: String, _ action: IdeaRoomStore.QuickAction, tint: Color = LiquidPalette.accentBlue) -> some View {
        Button { room.quick(action) } label: { Label(title, systemImage: icon).font(.system(size: 12)).lineLimit(1).fixedSize() }
            .buttonStyle(LiquidGlassButtonStyle(tint: tint)).disabled(room.busy)
    }

    private func footer(_ d: IdeaDraft) -> some View {
        let s = d.blueprint.settled
        let open = d.blueprint.openQuestions.count
        return HStack(spacing: 14) {
            GrowBar(value: s.total == 0 ? 0 : Double(s.done) / Double(s.total)).frame(width: 180)
            Text(s.total == 0 ? "Bản thiết kế chưa có gì: người dẫn điền sau lượt đầu."
                 : "Đã chốt \(s.done)/\(s.total) mục\(open > 0 ? " · \(open) câu hỏi mở (vẫn chốt được, ghi vào docs/plan.md)" : "")\(d.blueprint.milestones.isEmpty ? " · chưa có kế hoạch" : "")")
                .font(.system(size: 12)).foregroundColor(LiquidPalette.textSecondary(scheme))
            Spacer()
            if s.done < s.total {
                Button("Chốt hết các đề xuất") { withAnimation(.spring(response: 0.4, dampingFraction: 0.8)) { room.agreeAll() } }
                    .buttonStyle(LiquidGlassButtonStyle()).disabled(room.busy)
            }
            Button {
                room.update { $0.stage = .finalize }
            } label: { Label("Chốt bản thiết kế", systemImage: "checkmark.seal.fill") }
                .buttonStyle(LiquidGlassButtonStyle(prominent: true))
                .disabled(room.busy || d.blueprint.isEmpty)
        }
        .padding(.horizontal, 20).padding(.vertical, 12)
    }
}

/// One message of the discussion.
struct IdeaBubble: View {
    @Environment(\.colorScheme) private var scheme
    @ObservedObject var room: IdeaRoomStore
    let message: IdeaMessage
    var isLastLead: Bool

    var body: some View {
        switch message.speaker {
        case .owner:
            HStack {
                Spacer(minLength: 80)
                Text(message.text).font(.system(size: 13.5)).foregroundColor(.white).textSelection(.enabled)
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .background(UnevenBubble().fill(LiquidPalette.accentBlue.opacity(scheme == .dark ? 0.55 : 0.85)))
            }
        case .lead:
            VStack(alignment: .leading, spacing: 8) {
                Text("\(room.draft?.lead.model ?? "") · người dẫn").font(.system(size: 11.5, weight: .semibold)).foregroundColor(LiquidPalette.accentBlue)
                Text(.init(message.text)).font(.system(size: 13.5)).foregroundColor(LiquidPalette.textPrimary(scheme))
                    .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                if isLastLead && !message.choices.isEmpty {
                    FlowRow(spacing: 7) {
                        ForEach(message.choices, id: \.self) { c in
                            Button(c) { room.send(c) }.buttonStyle(LiquidGlassButtonStyle()).disabled(room.busy)
                        }
                    }
                }
                if !message.changes.isEmpty {
                    Label(message.changes, systemImage: "sparkles").font(.system(size: 11.5)).foregroundColor(LiquidPalette.textMuted(scheme))
                }
            }
            .padding(14)
            .frame(maxWidth: 620, alignment: .leading)
            .liquidGlassCard(cornerRadius: 14)
        case .advisor:
            advisor
        case .system:
            HStack {
                Spacer()
                Text(message.text).font(.system(size: 11.5)).foregroundColor(LiquidPalette.textMuted(scheme)).multilineTextAlignment(.center)
                Spacer()
            }
        }
    }

    private var advisor: some View {
        let amber = LiquidPalette.accentAmber
        let quiet = message.verdict == .dismissed && message.about.isEmpty
        return VStack(alignment: .leading, spacing: 8) {
            Text("\(room.draft?.advisor.model ?? "") · trợ lý góp ý\(message.about.isEmpty ? "" : " · về «\(message.about)»")")
                .font(.system(size: 11.5, weight: .semibold)).foregroundColor(amber)
            Text(.init(message.text)).font(.system(size: quiet ? 12 : 13.5))
                .foregroundColor(quiet ? LiquidPalette.textMuted(scheme) : LiquidPalette.textPrimary(scheme))
                .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            switch message.verdict {
            case .open?:
                HStack(spacing: 7) {
                    Button("Nhận góp ý, sửa bản thiết kế") { room.accept(message.id) }.buttonStyle(LiquidGlassButtonStyle(prominent: true, tint: amber))
                    Button("Hỏi người dẫn nghĩ sao") { room.askLead(message.id) }.buttonStyle(LiquidGlassButtonStyle())
                    Button("Bỏ qua") { withAnimation { room.dismiss(message.id) } }.buttonStyle(LiquidGlassButtonStyle())
                }
                .disabled(room.busy)
            case .accepted?: verdictLabel("Sếp đã nhận góp ý", "checkmark.circle.fill", LiquidPalette.accentEmerald)
            case .asked?: verdictLabel("Đã hỏi người dẫn", "arrowshape.turn.up.left.fill", LiquidPalette.accentBlue)
            case .dismissed? where !quiet: verdictLabel("Sếp bỏ qua", "minus.circle", LiquidPalette.textMuted(scheme))
            default: EmptyView()
            }
        }
        .padding(14)
        .frame(maxWidth: 600, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(amber.opacity(message.verdict == .open ? 0.10 : 0.05)))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(amber.opacity(message.verdict == .open ? 0.6 : 0.25), style: StrokeStyle(lineWidth: 1, dash: [5, 4])))
        .padding(.leading, 28)
        .opacity(message.verdict == .dismissed ? 0.7 : 1)
    }

    private func verdictLabel(_ text: String, _ icon: String, _ color: Color) -> some View {
        Label(text, systemImage: icon).font(.system(size: 11.5, weight: .medium)).foregroundColor(color).transition(.opacity)
    }
}

/// The owner's bubble: round except the corner under the sender.
struct UnevenBubble: Shape {
    func path(in r: CGRect) -> Path {
        let big: CGFloat = 14, small: CGFloat = 4
        var p = Path()
        p.move(to: CGPoint(x: r.minX + big, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX - big, y: r.minY))
        p.addQuadCurve(to: CGPoint(x: r.maxX, y: r.minY + big), control: CGPoint(x: r.maxX, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.maxY - small))
        p.addQuadCurve(to: CGPoint(x: r.maxX - small, y: r.maxY), control: CGPoint(x: r.maxX, y: r.maxY))
        p.addLine(to: CGPoint(x: r.minX + big, y: r.maxY))
        p.addQuadCurve(to: CGPoint(x: r.minX, y: r.maxY - big), control: CGPoint(x: r.minX, y: r.maxY))
        p.addLine(to: CGPoint(x: r.minX, y: r.minY + big))
        p.addQuadCurve(to: CGPoint(x: r.minX + big, y: r.minY), control: CGPoint(x: r.minX, y: r.minY))
        return p
    }
}

/// Wraps its children onto new lines (answer choices).
struct FlowRow: Layout {
    var spacing: CGFloat = 8
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0, widest: CGFloat = 0
        for s in subviews {
            let size = s.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > width { y += line + spacing; x = 0; line = 0 }
            x += size.width + spacing
            line = max(line, size.height)
            widest = max(widest, x - spacing)
        }
        return CGSize(width: min(widest, width), height: y + line)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, line: CGFloat = 0
        for s in subviews {
            let size = s.sizeThatFits(.unspecified)
            if x > bounds.minX && x + size.width > bounds.maxX { y += line + spacing; x = bounds.minX; line = 0 }
            s.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            line = max(line, size.height)
        }
    }
}

// MARK: - The blueprint (right column of «Bàn»)

struct IdeaBlueprintPanel: View {
    @Environment(\.colorScheme) private var scheme
    @ObservedObject var room: IdeaRoomStore
    @Binding var tab: String
    @State private var answers: [String: String] = [:]
    @Namespace private var tabs

    var body: some View {
        let b = room.draft?.blueprint ?? IdeaBlueprint()
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4) {
                IdeaLabel(text: "BẢN THIẾT KẾ").padding(.trailing, 8)
                tabButton("idea", "Ý tưởng")
                tabButton("features", "Chức năng · \(b.features.count)")
                tabButton("plan", "Kế hoạch · \(b.milestones.count)")
                tabButton("questions", "Câu hỏi mở · \(b.openQuestions.count)")
                Spacer()
            }
            .padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 8)

            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    switch tab {
                    case "idea": ideaCard(b)
                    case "plan": planCard(b)
                    case "questions": questionsCard(b)
                    default: featuresCard(b)
                    }
                }
                .padding(4)
                .animation(.spring(response: 0.42, dampingFraction: 0.85), value: b)
            }
            .liquidGlassCard(cornerRadius: 14)
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(LiquidPalette.accentBlue.opacity(room.flash.contains(tab) ? 0.9 : 0), lineWidth: 2)
                    .shadow(color: LiquidPalette.accentBlue.opacity(room.flash.contains(tab) ? 0.6 : 0), radius: 8)
                    .animation(.easeOut(duration: 0.5), value: room.flash)
            )
            .padding(.horizontal, 16).padding(.bottom, 14)
        }
    }

    private func tabButton(_ key: String, _ title: String) -> some View {
        Button {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { tab = key }
        } label: {
            HStack(spacing: 5) {
                Text(title).font(.system(size: 12.5, weight: .semibold))
                if room.flash.contains(key) {
                    PulsingDot(color: LiquidPalette.accentBlue, size: 5).transition(.scale)
                }
            }
            .padding(.horizontal, 11).padding(.vertical, 6)
            .foregroundColor(tab == key ? LiquidPalette.textPrimary(scheme) : LiquidPalette.textSecondary(scheme))
            .background {
                if tab == key { Capsule().fill(Color.primary.opacity(0.10)).matchedGeometryEffect(id: "tab", in: tabs) }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private func empty(_ text: String) -> some View {
        Text(text).font(.system(size: 12.5)).foregroundColor(LiquidPalette.textMuted(scheme)).padding(16)
    }

    private func row<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 10) { content() }.padding(.horizontal, 12).padding(.vertical, 10)
            Divider().opacity(0.35)
        }
        .transition(.asymmetric(insertion: .scale(scale: 0.97, anchor: .top).combined(with: .opacity), removal: .opacity))
    }

    @ViewBuilder
    private func ideaCard(_ b: IdeaBlueprint) -> some View {
        if b.facts.isEmpty { empty("Người dẫn sẽ điền phần này sau lượt đầu.") }
        ForEach(IdeaBlueprint.factKeys, id: \.key) { k in
            if let f = b.fact(k.key) {
                row {
                    IdeaLabel(text: k.label).frame(width: 118, alignment: .leading).padding(.top, 2)
                    Text(f.text).font(.system(size: 13)).foregroundColor(LiquidPalette.textPrimary(scheme))
                        .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
                    MarkPill(mark: f.mark) { withAnimation(.spring(response: 0.3)) { room.toggleFact(k.key) } }
                }
                .id(f.key + f.text)
            }
        }
    }

    @ViewBuilder
    private func featuresCard(_ b: IdeaBlueprint) -> some View {
        if b.features.isEmpty { empty("Chưa có chức năng nào. Kể thêm cho người dẫn, hoặc bấm «Hỏi tôi tiếp».") }
        ForEach(FeaturePhase.allCases) { phase in
            let list = b.features.filter { $0.phase == phase }
            if !list.isEmpty {
                IdeaLabel(text: phase.label.uppercased()).padding(.horizontal, 12).padding(.top, 12).padding(.bottom, 2)
                ForEach(list) { f in
                    row {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(f.title).font(.system(size: 13, weight: .semibold)).foregroundColor(LiquidPalette.textPrimary(scheme))
                            if !f.detail.isEmpty {
                                Text(f.detail).font(.system(size: 12)).foregroundColor(LiquidPalette.textSecondary(scheme)).fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        Menu {
                            ForEach(FeaturePhase.allCases) { p in
                                Button(p.label) { withAnimation(.spring(response: 0.4)) { room.setPhase(f.title, p) } }
                            }
                        } label: { Image(systemName: "arrow.up.arrow.down").font(.system(size: 11)) }
                            .menuStyle(.borderlessButton).frame(width: 26).help("Chuyển sang đợt khác")
                        MarkPill(mark: f.mark) { withAnimation(.spring(response: 0.3)) { room.toggleFeature(f.title) } }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func planCard(_ b: IdeaBlueprint) -> some View {
        if b.milestones.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                empty("Chưa có kế hoạch. Khi chức năng đợt đầu đã rõ, nhờ người dẫn soạn các mốc.")
                Button { room.quick(.plan) } label: { Label("Soạn kế hoạch", systemImage: "list.number") }
                    .buttonStyle(LiquidGlassButtonStyle(prominent: true)).disabled(room.busy).padding(.horizontal, 16).padding(.bottom, 14)
            }
        }
        IdeaLabel(text: b.milestones.isEmpty ? "" : "CÁC MỐC · MỖI MỐC THÀNH MỘT TICKET TRONG LAB CẢI TIẾN").padding(.horizontal, 12).padding(.top, 12)
        ForEach(Array(b.milestones.enumerated()), id: \.element.id) { i, m in
            row {
                Text("\(i + 1)").font(.system(size: 12, weight: .bold)).foregroundColor(LiquidPalette.accentBlue)
                    .frame(width: 26, height: 26).background(Circle().fill(LiquidPalette.accentBlue.opacity(0.18)))
                VStack(alignment: .leading, spacing: 4) {
                    Text(m.title).font(.system(size: 13, weight: .semibold)).foregroundColor(LiquidPalette.textPrimary(scheme))
                    if !m.doneWhen.isEmpty {
                        Text("Xong khi: \(m.doneWhen)").font(.system(size: 12)).foregroundColor(LiquidPalette.textSecondary(scheme)).fixedSize(horizontal: false, vertical: true)
                    }
                    ForEach(m.tasks) { t in
                        HStack(spacing: 6) {
                            Image(systemName: t.manual ? "hand.tap" : "circle").font(.system(size: 9.5)).foregroundColor(LiquidPalette.textMuted(scheme))
                            Text(t.title).font(.system(size: 12)).foregroundColor(LiquidPalette.textPrimary(scheme))
                            if t.manual { Text("sếp dùng thử").font(.system(size: 10.5)).foregroundColor(LiquidPalette.accentAmber) }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    @ViewBuilder
    private func questionsCard(_ b: IdeaBlueprint) -> some View {
        if b.questions.isEmpty { empty("Không có câu hỏi mở.") }
        ForEach(b.questions) { q in
            row {
                Image(systemName: q.answer.isEmpty ? "questionmark.circle" : "checkmark.circle.fill")
                    .foregroundColor(q.answer.isEmpty ? LiquidPalette.accentAmber : LiquidPalette.accentEmerald).font(.system(size: 14))
                VStack(alignment: .leading, spacing: 5) {
                    Text(q.question).font(.system(size: 13, weight: .semibold)).foregroundColor(LiquidPalette.textPrimary(scheme))
                    if !q.note.isEmpty { Text(q.note).font(.system(size: 12)).foregroundColor(LiquidPalette.textSecondary(scheme)) }
                    if q.answer.isEmpty {
                        HStack(spacing: 6) {
                            TextField("Câu trả lời của sếp", text: Binding(get: { answers[q.question] ?? "" }, set: { answers[q.question] = $0 }))
                                .textFieldStyle(.roundedBorder).font(.system(size: 12))
                                .onSubmit { save(q) }
                            Button("Lưu") { save(q) }.buttonStyle(LiquidGlassButtonStyle())
                                .disabled((answers[q.question] ?? "").trimmingCharacters(in: .whitespaces).isEmpty)
                        }
                    } else {
                        Text("Sếp: \(q.answer)").font(.system(size: 12, weight: .medium)).foregroundColor(LiquidPalette.accentEmerald)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func save(_ q: OpenQuestion) {
        let a = (answers[q.question] ?? "").trimmingCharacters(in: .whitespaces)
        guard !a.isEmpty else { return }
        withAnimation(.spring(response: 0.35)) { room.answer(q.question, a) }
        answers[q.question] = nil
    }
}

// MARK: - 3 · Settle and create

struct IdeaFinalizeStage: View {
    @Environment(\.colorScheme) private var scheme
    @EnvironmentObject var store: LabStore
    @ObservedObject var room: IdeaRoomStore
    @State private var createGitHub = true
    @State private var aiBootstrap = true
    @State private var skillPath = ProjectBirth.defaultSkillPath
    @State private var disabled: Set<BirthStepID> = []
    @State private var preview: String?

    private var eco: EcosystemStore { store.eco }
    private var started: Bool { eco.birthSteps.contains { $0.status != .pending } }
    private var skills: [(name: String, path: String)] {
        let dir = NSHomeDirectory() + "/.claude/skills"
        return ((try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []).sorted()
            .map { (name: $0, path: "\(dir)/\($0)/SKILL.md") }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    var body: some View {
        if let d = room.draft {
            VStack(spacing: 0) {
                HStack(alignment: .top, spacing: 16) {
                    ScrollView { left(d).padding(.trailing, 4) }.frame(maxWidth: .infinity)
                    ScrollView { right(d) }.frame(maxWidth: .infinity)
                }
                .padding(.horizontal, 20).padding(.top, 16)
                Divider().opacity(0.4)
                IdeaLogDrawer(title: eco.birthRunning ? "khởi tạo · \(d.slug)" : (room.busy ? "trợ lý góp ý" : "khởi tạo"),
                              text: eco.birthRunning || room.logText.isEmpty ? store.liveLogText : room.logText,
                              running: eco.birthRunning || room.busy, since: room.thinkingSince,
                              placeholder: "Bấm «Khởi tạo»: từng bước và lượt AI dựng nền hiện ở đây.")
                Divider().opacity(0.4)
                footer(d)
            }
            .onAppear { replan() }
            .onChange(of: createGitHub) { _ in replan() }
            .onChange(of: aiBootstrap) { _ in replan() }
            .onChange(of: skillPath) { _ in replan() }
            .sheet(item: Binding(get: { preview.map(PreviewDoc.init) }, set: { preview = $0?.text })) { doc in
                VStack(alignment: .leading, spacing: 10) {
                    ScrollView { Text(doc.text).font(.system(size: 12.5, design: .monospaced)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
                    HStack { Spacer(); Button("Đóng") { preview = nil }.keyboardShortcut(.cancelAction) }
                }
                .padding(18).frame(width: 720, height: 560)
                .tweakablePopup("idea-preview", "Cả hộp xem bản thảo")
            }
        }
    }

    private struct PreviewDoc: Identifiable { let text: String; var id: String { text } }

    private func replan() {
        guard !started, !eco.birthRunning, let spec = room.spec(createGitHub: createGitHub, aiBootstrap: aiBootstrap, skillPath: skillPath) else { return }
        eco.planBirth(spec)
        disabled = Set(eco.birthSteps.filter { !$0.enabled }.map(\.id))
    }

    private func left(_ d: IdeaDraft) -> some View {
        let docs = IdeaRoom.docs(d)
        let notes: [(String, String)] = [
            ("docs/idea.md", d.blueprint.fact("one_liner")?.text ?? d.idea),
            ("docs/features.md", "Đợt đầu \(d.blueprint.features.filter { $0.phase == .first }.count) · đợt sau \(d.blueprint.features.filter { $0.phase == .later }.count) · không làm \(d.blueprint.features.filter { $0.phase == .never }.count)"),
            ("docs/plan.md", "\(d.blueprint.milestones.count) mốc, \(d.blueprint.taskCount) việc\(d.blueprint.openQuestions.isEmpty ? "" : " · \(d.blueprint.openQuestions.count) câu hỏi còn mở")"),
            ("docs/ban-bac.md", "Biên bản \(d.messages.count) lượt: sếp quyết gì, góp ý nào nhận, nào bỏ"),
        ]
        let advice = d.messages.filter { $0.speaker == .advisor && $0.verdict == .open }
        return VStack(alignment: .leading, spacing: 12) {
            IdeaLabel(text: "BẢN THIẾT KẾ SẼ GHI VÀO REPO")
            VStack(spacing: 0) {
                ForEach(Array(notes.enumerated()), id: \.offset) { i, n in
                    HStack(alignment: .top, spacing: 10) {
                        Text(n.0).font(.system(size: 12, design: .monospaced)).foregroundColor(LiquidPalette.accentBlue).frame(width: 140, alignment: .leading)
                        Text(n.1).font(.system(size: 12.5)).foregroundColor(LiquidPalette.textPrimary(scheme)).frame(maxWidth: .infinity, alignment: .leading)
                            .lineLimit(3)
                        Button("Xem") { preview = docs[n.0] }.buttonStyle(LiquidGlassButtonStyle())
                    }
                    .padding(.horizontal, 12).padding(.vertical, 10)
                    if i < notes.count - 1 { Divider().opacity(0.35) }
                }
            }
            .liquidGlassCard(cornerRadius: 14)

            if !d.blueprint.milestones.isEmpty {
                IdeaLabel(text: "TICKET ĐẦU TIÊN TRONG LAB CẢI TIẾN").padding(.top, 4)
                VStack(spacing: 0) {
                    ForEach(Array(d.blueprint.milestones.enumerated()), id: \.offset) { i, m in
                        HStack(alignment: .top, spacing: 10) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Mốc \(i + 1) · \(m.title)").font(.system(size: 13, weight: .semibold)).foregroundColor(LiquidPalette.textPrimary(scheme))
                                Text("Xong khi: \(m.doneWhen)").font(.system(size: 12)).foregroundColor(LiquidPalette.textSecondary(scheme))
                            }
                            Spacer()
                            LiquidPill(text: "\(m.tasks.count) việc", tint: LiquidPalette.accentBlue)
                        }
                        .padding(.horizontal, 12).padding(.vertical, 10)
                        if i < d.blueprint.milestones.count - 1 { Divider().opacity(0.35) }
                    }
                }
                .liquidGlassCard(cornerRadius: 14)
            } else {
                Label("Chưa có kế hoạch: project vẫn tạo được, nhưng sẽ không có ticket và checklist. Quay lại bàn và bấm «Soạn kế hoạch» nếu cần.",
                      systemImage: "exclamationmark.triangle").font(.system(size: 12)).foregroundColor(LiquidPalette.accentAmber)
            }

            if d.advisorOn {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Trợ lý góp ý rà lần cuối").font(.system(size: 12.5, weight: .semibold)).foregroundColor(LiquidPalette.accentAmber)
                        Spacer()
                        if room.thinking == .advisor { TypingDots(color: LiquidPalette.accentAmber) }
                        Button("Nhờ rà") { room.quick(.advisor) }.buttonStyle(LiquidGlassButtonStyle(tint: LiquidPalette.accentAmber))
                            .disabled(room.busy || started)
                    }
                    ForEach(advice) { m in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(m.text).font(.system(size: 12.5)).foregroundColor(LiquidPalette.textPrimary(scheme)).fixedSize(horizontal: false, vertical: true)
                            HStack(spacing: 7) {
                                Button("Thêm vào câu hỏi mở") {
                                    withAnimation {
                                        room.update { $0.blueprint.questions.append(OpenQuestion(question: m.about.isEmpty ? String(m.text.prefix(90)) : m.about, note: m.text)) }
                                        room.dismiss(m.id)
                                    }
                                }
                                Button("Quay lại bàn") { room.update { $0.stage = .discuss } }
                                Button("Bỏ qua") { withAnimation { room.dismiss(m.id) } }
                            }
                            .buttonStyle(LiquidGlassButtonStyle())
                        }
                        .transition(.opacity.combined(with: .move(edge: .top)))
                    }
                }
                .padding(12)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(LiquidPalette.accentAmber.opacity(0.08)))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(LiquidPalette.accentAmber.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [5, 4])))
                .animation(.spring(response: 0.4), value: advice.count)
            }
        }
        .padding(.bottom, 16)
    }

    private func right(_ d: IdeaDraft) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            IdeaLabel(text: "VIỆC LAB SẼ LÀM · BẤM VÀO DÒNG ĐỂ BỎ HOẶC BẬT")
            HStack(spacing: 14) {
                Toggle("AI dựng nền theo skill", isOn: $aiBootstrap)
                Toggle("Tạo repo GitHub riêng tư và push", isOn: $createGitHub)
            }
            .font(.system(size: 12.5)).disabled(started)
            if aiBootstrap {
                Picker("Skill:", selection: $skillPath) {
                    ForEach(skills, id: \.path) { s in Text(s.name).tag(s.path) }
                }
                .frame(maxWidth: 360).disabled(started)
            }
            VStack(spacing: 0) {
                ForEach(eco.birthSteps) { step in
                    HStack(alignment: .top, spacing: 10) {
                        BirthMark(step: step, on: isOn(step))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(step.title).font(.system(size: 13, weight: .semibold))
                                .foregroundColor(isOn(step) ? LiquidPalette.textPrimary(scheme) : LiquidPalette.textMuted(scheme))
                                .strikethrough(!isOn(step))
                            Text(step.message.isEmpty ? step.detail : step.message).font(.system(size: 11.5))
                                .foregroundColor(step.status == .failed ? LiquidPalette.accentCoral : LiquidPalette.textSecondary(scheme))
                                .lineLimit(3).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                        }
                        Spacer()
                    }
                    .padding(.horizontal, 12).padding(.vertical, 9)
                    .background(step.status == .running ? LiquidPalette.accentBlue.opacity(0.08) : Color.clear)
                    .contentShape(Rectangle())
                    .onTapGesture { toggle(step) }
                    .animation(.easeOut(duration: 0.25), value: step.status)
                }
                if eco.birthSteps.isEmpty {
                    Text(d.slug.isEmpty ? "Project cần có tên." : "Đang lập danh sách…").font(.system(size: 12)).foregroundColor(LiquidPalette.textMuted(scheme)).padding(12)
                }
            }
            .liquidGlassCard(cornerRadius: 14)
            if FileManager.default.fileExists(atPath: (Portfolio.defaultRoot as NSString).appendingPathComponent(d.slug)) && !started && !d.slug.isEmpty {
                Text("Thư mục \(d.slug) đã có: lab giữ nguyên file đang có và chỉ làm các bước còn thiếu.")
                    .font(.system(size: 11.5)).foregroundColor(LiquidPalette.accentAmber)
            }
        }
        .padding(.bottom, 16)
    }

    private func isOn(_ step: BirthStep) -> Bool { step.status == .done || !disabled.contains(step.id) }

    private func toggle(_ step: BirthStep) {
        guard !eco.birthRunning, step.status != .done, [.ports, .docker, .manifest, .tickets, .ai, .github].contains(step.id) else { return }
        withAnimation(.easeOut(duration: 0.2)) {
            if disabled.contains(step.id) { disabled.remove(step.id) } else { disabled.insert(step.id) }
        }
        if step.id == .ai { aiBootstrap = !disabled.contains(.ai) }
        if step.id == .github { createGitHub = !disabled.contains(.github) }
    }

    private func footer(_ d: IdeaDraft) -> some View {
        let done = eco.birthSteps.filter { $0.status == .done || $0.status == .skipped }.count
        let total = max(1, eco.birthSteps.count)
        let failed = eco.birthSteps.contains { $0.status == .failed }
        return HStack(spacing: 12) {
            if started {
                GrowBar(value: Double(done) / Double(total), color: failed ? LiquidPalette.accentCoral : LiquidPalette.accentEmerald).frame(width: 180)
                Text(failed ? "Dừng ở một bước lỗi. Sửa xong bấm «Chạy tiếp», các bước đã xong không chạy lại." : "\(done)/\(eco.birthSteps.count) bước")
                    .font(.system(size: 12)).foregroundColor(failed ? LiquidPalette.accentCoral : LiquidPalette.textSecondary(scheme))
            } else {
                Text("Đến lúc bấm «Khởi tạo» lab mới ghi lên đĩa. Bước nào lỗi thì «Chạy tiếp» làm lại từ bước đó.")
                    .font(.system(size: 12)).foregroundColor(LiquidPalette.textMuted(scheme))
            }
            Spacer()
            Button("Quay lại bàn tiếp") {
                eco.clearBirth()
                room.update { $0.stage = .discuss }
            }
            .buttonStyle(LiquidGlassButtonStyle()).disabled(eco.birthRunning || started)
            Button {
                eco.runBirth(enabled: Set(eco.birthSteps.map(\.id)).subtracting(disabled)) { steps in room.born(steps: steps) }
            } label: {
                if eco.birthRunning { HStack(spacing: 6) { ProgressView().controlSize(.small); Text("Đang khởi tạo…") } }
                else { Label(failed ? "Chạy tiếp" : "Khởi tạo", systemImage: "sparkles") }
            }
            .buttonStyle(LiquidGlassButtonStyle(prominent: true))
            .disabled(eco.birthRunning || room.busy || d.slug.isEmpty || eco.birthSteps.isEmpty || (store.isBusy && !eco.birthRunning))
        }
        .padding(.horizontal, 20).padding(.vertical, 12)
    }
}

/// The mark in front of a birth step: empty, spinning, ticked, failed or skipped.
struct BirthMark: View {
    @Environment(\.colorScheme) private var scheme
    let step: BirthStep
    let on: Bool
    var body: some View {
        ZStack {
            if !on || step.status == .skipped {
                Image(systemName: "minus.circle").foregroundColor(LiquidPalette.textMuted(scheme))
            } else {
                switch step.status {
                case .pending: Image(systemName: "circle").foregroundColor(LiquidPalette.textMuted(scheme))
                case .running: ProgressView().controlSize(.small)
                case .done: Image(systemName: "checkmark.circle.fill").foregroundColor(LiquidPalette.accentEmerald).transition(.scale(scale: 0.4).combined(with: .opacity))
                case .failed: Image(systemName: "xmark.circle.fill").foregroundColor(LiquidPalette.accentCoral).transition(.scale(scale: 0.4).combined(with: .opacity))
                case .skipped: Image(systemName: "minus.circle").foregroundColor(LiquidPalette.textMuted(scheme))
                }
            }
        }
        .font(.system(size: 15)).frame(width: 20, height: 20)
        .animation(.spring(response: 0.35, dampingFraction: 0.55), value: step.status)
    }
}

// MARK: - 4 · Build

struct IdeaBuildStage: View {
    @Environment(\.colorScheme) private var scheme
    @EnvironmentObject var store: LabStore
    @ObservedObject var room: IdeaRoomStore
    let close: () -> Void
    @State private var untick: (milestone: String, task: String)?
    @State private var untickNote = ""
    @State private var answers: [String: String] = [:]

    private let timer = Timer.publish(every: 3, on: .main, in: .common).autoconnect()

    var body: some View {
        if let d = room.draft {
            let b = d.blueprint
            VStack(spacing: 0) {
                progressHeader(d)
                Divider().opacity(0.4)
                HStack(alignment: .top, spacing: 16) {
                    ScrollView {
                        VStack(spacing: 12) {
                            ForEach(Array(b.milestones.enumerated()), id: \.element.id) { i, m in milestoneCard(i, m) }
                            if b.milestones.isEmpty {
                                Text("Kế hoạch chưa có mốc nào.").font(.system(size: 12.5)).foregroundColor(LiquidPalette.textMuted(scheme)).padding(20)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                    .frame(maxWidth: .infinity)
                    ScrollView { side(d) }.frame(width: 420)
                }
                .padding(.horizontal, 20).padding(.top, 14)
                Divider().opacity(0.4)
                IdeaLogDrawer(title: activeTicket.map { "ticket #\($0.id) · \($0.state.label)" } ?? "lab cải tiến",
                              text: store.liveLogText, running: store.isBusy,
                              placeholder: "Khi một ticket của kế hoạch chạy trong Lab cải tiến, log của nó hiện ở đây.")
            }
            .onAppear { room.refreshBuild() }
            .onReceive(timer) { _ in room.refreshBuild() }
            .alert("Bỏ tick việc này?", isPresented: Binding(get: { untick != nil }, set: { if !$0 { untick = nil } })) {
                TextField("Vì sao chưa đạt (ghi chú cho lần làm lại)", text: $untickNote)
                Button("Bỏ tick", role: .destructive) {
                    if let u = untick { room.setTask(milestone: u.milestone, task: u.task, done: false, note: untickNote.isEmpty ? "Sếp thấy chưa đạt" : untickNote) }
                    untick = nil; untickNote = ""
                }
                Button("Thôi", role: .cancel) { untick = nil }
            } message: {
                Text(untick?.task ?? "")
            }
        }
    }

    private var activeTicket: ImprovementItem? {
        room.tickets.values.first { [.planning, .working, .measuring].contains($0.state) }
    }

    private func progressHeader(_ d: IdeaDraft) -> some View {
        let done = d.blueprint.doneTaskCount, total = d.blueprint.taskCount
        let current = d.blueprint.milestones.firstIndex { !$0.isDone }
        return HStack(spacing: 18) {
            Text("\(done)/\(total)").font(.system(size: 28, weight: .bold, design: .rounded)).monospacedDigit()
                .foregroundColor(LiquidPalette.textPrimary(scheme)).frame(minWidth: 90, alignment: .leading)
                .animation(.spring(response: 0.4), value: done)
            VStack(alignment: .leading, spacing: 7) {
                GrowBar(value: total == 0 ? 0 : Double(done) / Double(total), height: 9)
                Text(current.map { "Đang ở Mốc \($0 + 1) · \(d.blueprint.milestones[$0].title). AI tick khi ticket của mốc được gộp; việc cần mắt người thì sếp tick." }
                     ?? (total == 0 ? "Chưa có việc nào." : "Xong cả kế hoạch."))
                    .font(.system(size: 12.5)).foregroundColor(LiquidPalette.textSecondary(scheme))
            }
            if let t = activeTicket {
                HStack(spacing: 6) {
                    PulsingDot(color: LiquidPalette.accentBlue, size: 6)
                    Text("Ticket #\(t.id) · \(t.state.label)").font(.system(size: 12, weight: .semibold))
                }
                .foregroundColor(LiquidPalette.accentBlue)
                .padding(.horizontal, 10).padding(.vertical, 5).background(Capsule().fill(LiquidPalette.accentBlue.opacity(0.14)))
            }
        }
        .padding(.horizontal, 20).padding(.vertical, 14)
        .background(Color.primary.opacity(scheme == .dark ? 0.03 : 0.02))
    }

    private func status(_ m: PlanMilestone) -> (String, Color) {
        if m.isDone { return ("Xong", LiquidPalette.accentEmerald) }
        if let id = m.ticketId, let t = room.tickets[id] {
            switch t.state {
            case .planning, .working, .measuring: return ("Đang làm", LiquidPalette.accentBlue)
            case .planReady, .resultReady: return ("Chờ sếp duyệt", LiquidPalette.accentAmber)
            case .merged: return ("Đã gộp · chờ sếp thử", LiquidPalette.accentAmber)
            case .failed, .pausedLimit: return (t.state.label, LiquidPalette.accentCoral)
            default: break
            }
        }
        return m.doneCount > 0 ? ("Đang làm", LiquidPalette.accentBlue) : ("Chờ", LiquidPalette.textMuted(scheme))
    }

    private func milestoneCard(_ i: Int, _ m: PlanMilestone) -> some View {
        let st = status(m)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                ZStack {
                    Circle().stroke(Color.primary.opacity(0.12), lineWidth: 3)
                    Circle().trim(from: 0, to: m.tasks.isEmpty ? 0 : CGFloat(m.doneCount) / CGFloat(m.tasks.count))
                        .stroke(st.1, style: StrokeStyle(lineWidth: 3, lineCap: .round)).rotationEffect(.degrees(-90))
                        .animation(.spring(response: 0.6, dampingFraction: 0.8), value: m.doneCount)
                    if m.isDone { Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundColor(st.1).transition(.scale) }
                    else { Text("\(i + 1)").font(.system(size: 11.5, weight: .bold)).foregroundColor(st.1) }
                }
                .frame(width: 28, height: 28)
                VStack(alignment: .leading, spacing: 1) {
                    Text(m.title).font(.system(size: 14.5, weight: .bold)).foregroundColor(LiquidPalette.textPrimary(scheme))
                    if !m.doneWhen.isEmpty { Text("Xong khi: \(m.doneWhen)").font(.system(size: 11.5)).foregroundColor(LiquidPalette.textSecondary(scheme)) }
                }
                Spacer()
                Text("\(m.doneCount)/\(m.tasks.count)").font(.system(size: 12, design: .monospaced)).foregroundColor(LiquidPalette.textSecondary(scheme))
                Text(st.0).font(.system(size: 11.5, weight: .semibold)).foregroundColor(st.1)
                    .padding(.horizontal, 9).padding(.vertical, 3).background(Capsule().fill(st.1.opacity(0.15)))
                    .animation(.easeOut, value: st.0)
                if let id = m.ticketId {
                    Button("#\(id)") { openTicket(id) }.buttonStyle(LiquidGlassButtonStyle()).help("Mở ticket trong Lab cải tiến")
                } else {
                    Button("Tạo ticket") { room.createTicket(milestone: m.title) }.buttonStyle(LiquidGlassButtonStyle(prominent: true))
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 11)
            Divider().opacity(0.35)
            ForEach(m.tasks) { t in
                Button {
                    if t.done { untick = (m.title, t.title) } else { room.setTask(milestone: m.title, task: t.title, done: true) }
                } label: {
                    HStack(alignment: .top, spacing: 10) {
                        TickMark(done: t.done, manual: t.manual)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(t.title).font(.system(size: 13, weight: .medium))
                                .foregroundColor(t.done ? LiquidPalette.textSecondary(scheme) : LiquidPalette.textPrimary(scheme))
                                .strikethrough(t.done, color: LiquidPalette.textMuted(scheme))
                            Text(t.done ? t.doneBy : (t.note.isEmpty ? (t.manual ? "Chờ sếp dùng thử rồi tick" : "AI tick khi ticket được gộp; sếp tick tay cũng được") : "Chưa đạt: \(t.note)"))
                                .font(.system(size: 11.5))
                                .foregroundColor(t.note.isEmpty || t.done ? LiquidPalette.textMuted(scheme) : LiquidPalette.accentAmber)
                        }
                        Spacer()
                    }
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .pointerCursor()
            }
        }
        .liquidGlassCard(cornerRadius: 14, highlighted: st.0 == "Đang làm")
        .appearAnimation(index: i)
    }

    private func side(_ d: IdeaDraft) -> some View {
        let waiting = room.tickets.values.filter { [.planReady, .resultReady].contains($0.state) }.sorted { $0.id < $1.id }
        let open = d.blueprint.openQuestions
        return VStack(alignment: .leading, spacing: 12) {
            IdeaLabel(text: "CẦN SẾP")
            if waiting.isEmpty && open.isEmpty {
                Text("Không có gì chờ sếp lúc này.").font(.system(size: 12.5)).foregroundColor(LiquidPalette.textMuted(scheme))
            }
            ForEach(waiting) { t in
                HStack(spacing: 10) {
                    Image(systemName: "bell.badge.fill").foregroundColor(LiquidPalette.accentAmber)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(t.title).font(.system(size: 12.5, weight: .semibold)).foregroundColor(LiquidPalette.textPrimary(scheme))
                        Text(t.state.label).font(.system(size: 11.5)).foregroundColor(LiquidPalette.accentAmber)
                    }
                    Spacer()
                    Button("Mở") { openTicket(t.id) }.buttonStyle(LiquidGlassButtonStyle(prominent: true, tint: LiquidPalette.accentAmber))
                }
                .padding(12)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(LiquidPalette.accentAmber.opacity(0.09)))
            }
            ForEach(open) { q in
                VStack(alignment: .leading, spacing: 6) {
                    Text(q.question).font(.system(size: 12.5, weight: .semibold)).foregroundColor(LiquidPalette.textPrimary(scheme))
                    if !q.note.isEmpty { Text(q.note).font(.system(size: 11.5)).foregroundColor(LiquidPalette.textSecondary(scheme)) }
                    HStack(spacing: 6) {
                        TextField("Câu trả lời", text: Binding(get: { answers[q.question] ?? "" }, set: { answers[q.question] = $0 }))
                            .textFieldStyle(.roundedBorder).font(.system(size: 12))
                        Button("Lưu") {
                            withAnimation { room.answer(q.question, (answers[q.question] ?? "").trimmingCharacters(in: .whitespaces)) }
                            answers[q.question] = nil
                        }
                        .buttonStyle(LiquidGlassButtonStyle())
                        .disabled((answers[q.question] ?? "").trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
                .padding(12)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(LiquidPalette.accentAmber.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [5, 4])))
            }

            IdeaLabel(text: "CÁCH TICK").padding(.top, 6)
            VStack(alignment: .leading, spacing: 7) {
                legend("AI tự tick", "khi ticket của mốc qua kiểm tra và được gộp.", LiquidPalette.accentEmerald)
                legend("Sếp tick tay", "việc cần mắt người, như dùng thử trên điện thoại.", LiquidPalette.accentBlue)
                legend("Bỏ tick", "bấm lại vào việc đã xong, kèm ghi chú vì sao chưa đạt.", LiquidPalette.accentAmber)
            }
            .padding(12)
            .liquidGlassCard(cornerRadius: 12)

            if let pid = d.projectId {
                Button {
                    store.selectProject(pid)
                    store.destination = .improvement
                    close()
                } label: { Label("Mở Lab cải tiến của project", systemImage: "arrow.up.right.square") }
                    .buttonStyle(LiquidGlassButtonStyle()).padding(.top, 4)
            }
        }
        .padding(.bottom, 16)
    }

    private func legend(_ title: String, _ text: String, _ color: Color) -> some View {
        (Text(title + ": ").foregroundColor(color).fontWeight(.semibold) + Text(text).foregroundColor(LiquidPalette.textSecondary(scheme)))
            .font(.system(size: 12))
    }

    /// Opens that ticket (not just the project's first one) in its project's «Lab cải tiến» (#44).
    private func openTicket(_ id: Int64) {
        // The room's project first: it also reloads the tickets, so one the room just made is found.
        if let pid = room.draft?.projectId { store.selectProject(pid) }
        store.openItem(id)
        close()
    }
}

/// The checkbox of a plan task: pops in with a spring when ticked.
struct TickMark: View {
    @Environment(\.colorScheme) private var scheme
    let done: Bool
    let manual: Bool
    var body: some View {
        ZStack {
            Circle().strokeBorder(done ? LiquidPalette.accentEmerald : LiquidPalette.textMuted(scheme), lineWidth: 1.5)
            if done {
                Circle().fill(LiquidPalette.accentEmerald)
                    .transition(.scale(scale: 0.2).combined(with: .opacity))
                Image(systemName: "checkmark").font(.system(size: 9.5, weight: .heavy)).foregroundColor(.white)
                    .transition(.scale(scale: 0.2))
            } else if manual {
                Image(systemName: "hand.tap").font(.system(size: 8.5)).foregroundColor(LiquidPalette.textMuted(scheme))
            }
        }
        .frame(width: 18, height: 18)
        .padding(.top, 1)
        .animation(.spring(response: 0.32, dampingFraction: 0.5), value: done)
    }
}
