import SoulLabKit
import SwiftUI

extension View {
    /// Marks a region the owner can pick in edit mode (⌥E). The compiler fills in where the view is written,
    /// so a request goes straight to the right file and line.
    func editable(_ id: String, _ title: String, file: String = #filePath, line: Int = #line) -> some View {
        modifier(EditableModifier(anchor: EditAnchor(id: id, title: title, file: EditAnchor.sourceRelative(file), line: line)))
    }

    /// Records where a region is without drawing an outline over it: for the whole window, picked from the edit-mode bar
    /// (an outline over the whole window would cover that bar and its «Thoát» button).
    func editableFrame(_ id: String, _ title: String, file: String = #filePath, line: Int = #line) -> some View {
        modifier(EditableFrameModifier(anchor: EditAnchor(id: id, title: title, file: EditAnchor.sourceRelative(file), line: line)))
    }

    /// Edit mode (⌥E) inside a popup: put on the root of the sheet's content. The popup gets its own edit bar and basket,
    /// «Chọn cả popup», pictures taken from its window, and the composer and «Sửa My Lab» open on top of it.
    func tweakablePopup(_ id: String, _ title: String, file: String = #filePath, line: Int = #line) -> some View {
        modifier(TweakablePopupModifier(
            popup: id,
            anchor: EditAnchor(id: EditAnchor.wholePopupId(id), title: title, file: EditAnchor.sourceRelative(file), line: line)))
    }
}

struct TweakablePopupModifier: ViewModifier {
    let popup: String
    let anchor: EditAnchor
    @ObservedObject private var center = TweakCenter.shared
    @ObservedObject private var mode = EditModeState.shared

    func body(content: Content) -> some View {
        content
            .modifier(EditableFrameModifier(anchor: anchor))
            .overlay(alignment: .bottom) {
                HStack(alignment: .bottom, spacing: 12) {
                    EditModeBar(popup: popup)
                    if !mode.capturing { BasketCapsule(popup: popup) }
                }
                .padding(18)
                .animation(.easeOut(duration: 0.2), value: center.basket.count)
            }
            .onAppear { center.popupOpened(popup) }
            .onDisappear { center.popupClosed(popup) }
            .sheet(item: Binding(get: { center.topPopup == popup ? center.draft : nil }, set: { center.draft = $0 })) { d in
                if let store = center.labStore {
                    TweakComposerSheet(draft: d)
                        .environmentObject(store)
                        .preferredColorScheme(store.preferredScheme)
                }
            }
            .sheet(isPresented: Binding(get: { popup != TweakCenter.centerPopupId && center.centerHost == popup && center.showCenter },
                                        set: { center.showCenter = $0 })) {
                if let store = center.labStore {
                    TweakCenterView()
                        .environmentObject(store)
                        .preferredColorScheme(store.preferredScheme)
                }
            }
    }
}

struct EditableFrameModifier: ViewModifier {
    let anchor: EditAnchor
    @State private var instance = UUID()

    func body(content: Content) -> some View {
        content
            .background(GeometryReader { geo in
                Color.clear
                    .onAppear { TweakCenter.shared.setFrame(anchor, instance, geo.frame(in: .global)) }
                    .onChange(of: geo.frame(in: .global)) { TweakCenter.shared.setFrame(anchor, instance, $0) }
                    .onDisappear { TweakCenter.shared.setFrame(anchor, instance, nil) }
            })
    }
}

struct EditableModifier: ViewModifier {
    let anchor: EditAnchor
    @ObservedObject private var mode = EditModeState.shared
    /// This copy of the region (a list repeats the same region once per row).
    @State private var instance = UUID()

    func body(content: Content) -> some View {
        content
            .background(GeometryReader { geo in
                Color.clear
                    .onAppear { TweakCenter.shared.setFrame(anchor, instance, geo.frame(in: .global)) }
                    .onChange(of: geo.frame(in: .global)) { TweakCenter.shared.setFrame(anchor, instance, $0) }
                    .onDisappear { TweakCenter.shared.setFrame(anchor, instance, nil) }
            })
            .overlay {
                if mode.on && !mode.capturing {
                    EditableOverlay(anchor: anchor, instance: instance, hovered: mode.hovered == hoverKey)
                }
            }
    }
}

extension EditableModifier {
    var hoverKey: String { "\(anchor.id)/\(instance.uuidString)" }
}

private struct EditableOverlay: View {
    let anchor: EditAnchor
    let instance: UUID
    let hovered: Bool

    var body: some View {
        RoundedRectangle(cornerRadius: 10, style: .continuous)
            .fill(LiquidPalette.accentBlue.opacity(hovered ? 0.10 : 0.001))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(LiquidPalette.accentBlue.opacity(hovered ? 0.95 : 0.28),
                            style: StrokeStyle(lineWidth: hovered ? 2 : 1, dash: hovered ? [] : [5, 4]))
            )
            .overlay(alignment: .topLeading) {
                if hovered {
                    HStack(spacing: 4) {
                        Image(systemName: "pencil")
                        Text(anchor.title)
                    }
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 7).padding(.vertical, 3)
                    .background(Capsule().fill(LiquidPalette.accentBlue))
                    .padding(5)
                    .transition(.opacity)
                }
            }
            .contentShape(Rectangle())
            .onHover { EditModeState.shared.hover("\(anchor.id)/\(instance.uuidString)", $0) }
            .onTapGesture { TweakCenter.shared.pick(anchor, instance: instance) }
            .pointerCursor()
            .animation(.easeOut(duration: 0.12), value: hovered)
    }
}

/// The strip on top of the window in edit mode, and the basket of changes waiting to go together.
struct EditModeBar: View {
    /// The popup this bar sits in (nil: the main window). Only the bar of the window in front shows.
    var popup: String? = nil
    @ObservedObject private var mode = EditModeState.shared
    @ObservedObject private var center = TweakCenter.shared

    var body: some View {
        VStack(spacing: 6) {
            // Hidden at once (no animation) while a region is photographed, so it is never in the «before» picture.
            if mode.on && !mode.capturing && center.topPopup == popup {
                let whole = popup == nil ? "Chọn cả cửa sổ" : "Chọn cả popup"
                HStack(spacing: 10) {
                    Image(systemName: "cursorarrow.rays")
                    Text(popup == nil ? "Chế độ sửa: bấm vào vùng muốn đổi, hoặc «\(whole)». Thoát: ⌥E hoặc Esc." : "Chế độ sửa: bấm vùng muốn đổi. Thoát: Esc.")
                        .font(.system(size: 12.5, weight: .semibold))
                        .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    Button {
                        center.pickWholeWindow()
                    } label: {
                        Label(whole, systemImage: popup == nil ? "macwindow" : "rectangle.on.rectangle")
                    }
                    .buttonStyle(LiquidGlassButtonStyle())
                    .help(popup == nil ? "Chọn cả cửa sổ đang mở (thanh bên và màn đang xem) làm một vùng." : "Chọn cả popup đang mở làm một vùng.")
                    if popup == TweakCenter.centerPopupId {
                        Button("Ra cửa sổ chính") { center.showCenter = false }
                            .buttonStyle(LiquidGlassButtonStyle())
                            .help("Đóng «Sửa My Lab», giữ chế độ sửa để chọn vùng ở cửa sổ chính.")
                    }
                    Button("Thoát") { mode.toggle() }
                        .buttonStyle(LiquidGlassButtonStyle())
                }
                .foregroundColor(.white)
                .padding(.horizontal, 14).padding(.vertical, 7)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(LiquidPalette.accentBlue.opacity(0.92)))
                .shadow(color: .black.opacity(0.2), radius: 12, y: 4)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeOut(duration: 0.18), value: mode.on)
    }
}

struct BasketCapsule: View {
    /// The popup this basket sits in (nil: the main window). Only the basket of the window in front shows.
    var popup: String? = nil
    @Environment(\.colorScheme) private var scheme
    @ObservedObject private var center = TweakCenter.shared

    var body: some View {
        if !center.basket.isEmpty && center.topPopup == popup {
            HStack(spacing: 10) {
                Image(systemName: "basket.fill").foregroundColor(LiquidPalette.accentBlue)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Giỏ: \(center.basket.count) chỉnh").font(.system(size: 12.5, weight: .semibold))
                    Text(center.basket.compactMap { $0.anchor?.title }.joined(separator: " · "))
                        .font(.system(size: 10.5)).foregroundColor(LiquidPalette.textMuted(scheme)).lineLimit(1)
                }
                .frame(maxWidth: 260, alignment: .leading)
                Button("Làm hết") { center.submitBasket() }
                    .buttonStyle(LiquidGlassButtonStyle(prominent: true))
                    .help("Gửi mọi chỉnh trong giỏ thành một yêu cầu: build và kiểm một lần.")
                Button { center.basket = [] } label: { Image(systemName: "xmark") }
                    .buttonStyle(LiquidGlassButtonStyle())
                    .help("Bỏ giỏ")
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .liquidGlassCard(cornerRadius: 14, highlighted: true)
            .shadow(color: .black.opacity(0.18), radius: 12, y: 4)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }
}

/// What the owner writes after picking a region (or pressing «Sửa lỗi này»).
struct TweakComposerSheet: View {
    @Environment(\.colorScheme) private var scheme
    @ObservedObject private var center = TweakCenter.shared
    @State var draft: TweakDraft
    @State private var showContext = false
    @State private var provider: WorkerProvider = .claude
    @State private var model = ""
    @State private var effort: WorkerEffort = .medium
    /// Until the owner touches the picker, it follows the default of the chosen lane.
    @State private var modelTouched = false
    @State private var settingModel = false
    @State private var checklist = TweakCenter.shared.askChecklist
    /// Applied changes with a flag whose code is in this region, and the owner's choice: refine one of them (nil = a new request).
    @State private var refineChoices: [TweakRequest] = []
    @State private var refineChoice: Int?

    private var suggestion: (lane: TweakLane, reason: String) { center.suggestedLane(for: draft) }
    /// A refinement goes on behind the change's flag: only the quick lane has flags.
    private var lane: TweakLane { refineChoice != nil ? .quick : (draft.lane ?? suggestion.lane) }
    private var canSend: Bool { draft.kind == .bug || !draft.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: draft.kind == .bug ? "ladybug.fill" : "pencil.and.outline")
                    .font(.system(size: 18)).foregroundColor(draft.kind == .bug ? LiquidPalette.accentCoral : LiquidPalette.accentBlue)
                VStack(alignment: .leading, spacing: 2) {
                    Text(draft.kind == .bug ? "Sửa lỗi này" : "Sửa vùng “\(draft.anchor?.title ?? "")”")
                        .font(.system(size: 16, weight: .bold)).foregroundColor(LiquidPalette.textPrimary(scheme))
                    if let a = draft.anchor {
                        Text("\(a.repoRelativePath):\(a.line) · \(a.id)")
                            .font(.system(size: 11, design: .monospaced)).foregroundColor(LiquidPalette.textMuted(scheme))
                    }
                }
                Spacer()
            }

            if let img = draft.beforeImage, let image = NSImage(contentsOfFile: img) {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fit)
                    .frame(maxHeight: 180)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(LiquidPalette.accentBlue.opacity(0.4)))
            }

            if let bug = draft.bug {
                VStack(alignment: .leading, spacing: 6) {
                    Text(bug.error).font(.system(size: 12.5)).foregroundColor(LiquidPalette.textPrimary(scheme)).textSelection(.enabled)
                        .lineLimit(6)
                    DisclosureGroup(isExpanded: $showContext) {
                        ScrollView {
                            Text(contextText(bug)).font(.system(size: 10.5, design: .monospaced)).textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .frame(height: 150)
                    } label: {
                        Text("Lab gửi kèm: \(bug.trail.count) thao tác cuối, \(bug.logTail.isEmpty ? "không có" : "đoạn") log\(bug.crashReport.isEmpty ? "" : ", báo cáo tự tắt"), commit \(bug.commit.prefix(8))")
                            .font(.system(size: 11.5)).foregroundColor(LiquidPalette.textSecondary(scheme))
                    }
                }
                .padding(10)
                .liquidGlassCard(cornerRadius: 10)
            }

            OwnerNoteBox(title: draft.kind == .bug ? "SẾP MÔ TẢ THÊM (KHÔNG BẮT BUỘC)" : "SẾP MUỐN ĐỔI GÌ",
                         placeholder: draft.kind == .bug ? "Ví dụ: bấm Duyệt kế hoạch thì hiện lỗi này" : "Ví dụ: thẻ to hơn, chữ đậm hơn, thêm số ticket đang mở",
                         text: $draft.text, height: 80)

            if !refineChoices.isEmpty { refineBox }

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("CÁCH XỬ LÝ").font(.system(size: 10.5, weight: .semibold)).tracking(0.8).foregroundColor(LiquidPalette.textMuted(scheme))
                    Spacer()
                    if let t = center.typicalText(lane) {
                        Text(t).font(.system(size: 11)).foregroundColor(LiquidPalette.textMuted(scheme))
                    }
                }
                Picker("", selection: Binding(get: { lane }, set: { draft.lane = $0 })) {
                    ForEach(TweakLane.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .disabled(refineChoice != nil)
                Text(refineChoice != nil ? "Tinh chỉnh luôn là sửa nhanh: nó nằm sau cờ của thay đổi cũ."
                     : draft.lane == nil || draft.lane == suggestion.lane ? "Lab gợi ý: \(suggestion.reason)" : lane.detail)
                    .font(.system(size: 11.5)).foregroundColor(LiquidPalette.textSecondary(scheme))
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("MODEL").font(.system(size: 10.5, weight: .semibold)).tracking(0.8).foregroundColor(LiquidPalette.textMuted(scheme))
                if lane == .full {
                    Text("Ticket chọn model ở từng bước (kế hoạch, code, review) như mọi ticket.")
                        .font(.system(size: 11.5)).foregroundColor(LiquidPalette.textSecondary(scheme))
                } else {
                    ModelPickerRow(provider: $provider, model: $model, effort: $effort, providerWidth: 100, modelWidth: nil, effortWidth: 96)
                    Text(modelTouched ? "Sếp chọn riêng cho yêu cầu này." : "Mặc định theo Cài đặt (\(lane == .config ? "AI mặc định" : "vai code")).")
                        .font(.system(size: 11)).foregroundColor(LiquidPalette.textMuted(scheme))
                }
            }

            if lane == .quick {
                VStack(alignment: .leading, spacing: 4) {
                    Toggle(isOn: $checklist) {
                        Text("Duyệt checklist trước khi code").font(.system(size: 12.5, weight: .semibold))
                    }
                    .toggleStyle(.checkbox)
                    Text(checklist
                         ? "AI đọc mã rồi lập checklist việc cần code. Sếp tick, sửa, thêm hoặc bỏ việc, bấm “Duyệt và làm” thì AI mới code."
                         : "AI code luôn, không hỏi trước.")
                        .font(.system(size: 11.5)).foregroundColor(LiquidPalette.textSecondary(scheme))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .liquidGlassCard(cornerRadius: 10)
            }

            HStack {
                Button("Huỷ") { center.draft = nil }.buttonStyle(LiquidGlassButtonStyle())
                    .keyboardShortcut(.cancelAction)
                Spacer()
                if draft.kind == .change, lane != .full, refineChoice == nil {
                    Button {
                        center.addToBasket(withModel(draft))
                    } label: { Label("Thêm vào giỏ", systemImage: "basket") }
                        .buttonStyle(LiquidGlassButtonStyle())
                        .disabled(!canSend)
                        .help("Chọn tiếp vùng khác, rồi “Làm hết” một lần")
                }
                Button {
                    center.submit(withModel(draft))
                } label: { Label(refineChoice.map { "Tinh chỉnh #\($0)" } ?? (lane == .full ? "Tạo ticket" : (lane == .quick && checklist ? "Lập checklist" : "Làm ngay")), systemImage: "paperplane.fill") }
                    .buttonStyle(LiquidGlassButtonStyle(prominent: true))
                    .disabled(!canSend)
                    .keyboardShortcut(.return, modifiers: .command)
            }
        }
        .padding(20)
        .frame(width: 600)
        .background(LiquidCanvasBackground())
        .onAppear {
            applyDefault()
            if draft.kind == .change {
                refineChoices = center.refineCandidates(for: draft.anchor)
                refineChoice = refineChoices.first?.id   // the lab's advice: go on with that change
            }
        }
        .onChange(of: lane) { _ in if !modelTouched { applyDefault() } }
        .onChange(of: provider) { _ in if !settingModel { modelTouched = true } }
        .onChange(of: model) { _ in if !settingModel { modelTouched = true } }
        .onChange(of: effort) { _ in if !settingModel { modelTouched = true } }
    }

    /// The picker shows the settings default of the lane (the coder for code, the AI default for panels).
    private func applyDefault() {
        settingModel = true
        let d = center.defaultModel(for: lane)
        provider = d.provider
        model = d.model
        effort = d.effort
        DispatchQueue.main.async { settingModel = false }
    }

    /// «Vùng này có mã của #15 (cờ t15 chưa dọn)»: refine it (the default) or ask anew.
    private var refineBox: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("VÙNG NÀY CÓ THAY ĐỔI CHƯA DỌN CỜ").font(.system(size: 10.5, weight: .semibold)).tracking(0.8)
                .foregroundColor(LiquidPalette.textMuted(scheme))
            Picker("", selection: $refineChoice) {
                ForEach(refineChoices) { r in
                    Text("Tinh chỉnh #\(r.id) «\(String(r.title.prefix(40)))»").tag(Optional(r.id))
                }
                Text("Tạo yêu cầu mới").tag(Int?.none)
            }
            .pickerStyle(.radioGroup)
            .labelsHidden()
            Text(refineChoice.map { "Sửa tiếp #\($0) sau chính cờ t\($0): tắt cờ là tắt cả hai, dọn cờ một lần là xong." }
                 ?? "Yêu cầu mới có cờ riêng. Nếu phải sửa bên trong mã của thay đổi kia, cờ mới sẽ lồng trong cờ cũ: tắt cờ cũ là mất luôn thay đổi mới.")
                .font(.system(size: 11.5)).foregroundColor(LiquidPalette.textSecondary(scheme))
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .liquidGlassCard(cornerRadius: 10)
    }

    private func withModel(_ d: TweakDraft) -> TweakDraft {
        var x = d
        x.lane = draft.lane
        x.refines = d.kind == .change ? refineChoice : nil
        x.askChecklist = lane == .quick ? checklist : nil
        if lane != .full, !model.isEmpty {
            x.provider = provider
            x.model = model
            x.effort = effort
        }
        return x
    }

    private func contextText(_ bug: BugContext) -> String {
        var s = ""
        if !bug.ticketState.isEmpty { s += "Ticket: \(bug.ticketState)\n" }
        if !bug.trail.isEmpty { s += "Thao tác:\n" + bug.trail.suffix(20).joined(separator: "\n") + "\n" }
        if !bug.logTail.isEmpty { s += "\nLog:\n" + String(bug.logTail.suffix(2500)) + "\n" }
        if !bug.crashReport.isEmpty { s += "\nTự tắt:\n" + String(bug.crashReport.prefix(2500)) }
        return s
    }
}
