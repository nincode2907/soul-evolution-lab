import SoulLabKit
import SwiftUI

/// Provider · model · effort · ✓, used wherever the owner picks a model.
/// ✓ makes one tiny real call to exactly the picked provider + model: green when it answered, red with the reason when not.
/// Changing the provider always moves the model to one that belongs to the new provider (a Codex row never keeps a Gemini id).
struct ModelPickerRow: View {
    @Environment(\.colorScheme) private var scheme
    @EnvironmentObject var store: LabStore
    @Binding var provider: WorkerProvider
    @Binding var model: String
    var effort: Binding<WorkerEffort>?
    var providerWidth: CGFloat = 100
    var modelWidth: CGFloat? = 220
    var effortWidth: CGFloat = 92
    var onVerified: (() -> Void)?
    /// Where this picker is (e.g. «worktree»): the last choice made here comes back next time, over the parent's default.
    var remember: String? = nil
    @State private var restored = false

    private var options: [ModelOption] { store.models(for: provider) }

    /// Effort is shown for Claude and Codex, and for Gemini models whose id carries no effort suffix.
    var showsEffort: Bool {
        effort != nil && (provider != .agy || (options.first { $0.id == model }?.supportsEffortFlag ?? false))
    }

    private var state: ModelCheckState? { store.checkState(provider, model) }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Picker("", selection: $provider) {
                    ForEach(store.providerOptions(including: provider)) { p in
                        Text(store.enabledProviders.contains(p) ? p.displayName : "\(p.displayName) (đã tắt)").tag(p)
                    }
                }
                .labelsHidden()
                .frame(width: providerWidth)

                Group {
                    if options.isEmpty {
                        TextField("Model ID", text: $model).textFieldStyle(.roundedBorder)
                    } else {
                        Picker("", selection: $model) {
                            ForEach(options) { o in Text(o.label).tag(o.id) }
                        }
                        .labelsHidden()
                    }
                }
                .frame(width: modelWidth)
                .frame(maxWidth: modelWidth == nil ? .infinity : nil)

                if showsEffort, let effort {
                    Picker("", selection: effort) {
                        ForEach(WorkerEffort.allCases) { e in Text(e.label).tag(e) }
                    }
                    .labelsHidden()
                    .frame(width: effortWidth)
                }

                checkButton
            }
            if case .failed(let why) = state {
                Text(why)
                    .font(.system(size: 11))
                    .foregroundColor(LiquidPalette.accentCoral)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .onChange(of: provider) { _ in fixModel(); save() }
        .onChange(of: model) { _ in save() }
        .onChange(of: effort?.wrappedValue) { _ in save() }
        .task {
            // After the parent's onAppear has set its default: bring back the last choice made here, then repair a model
            // saved for another provider.
            await Task.yield()
            if let key = remember, let c = store.rememberedChoice(key) {
                provider = c.provider
                model = c.model
                if let e = c.effort { effort?.wrappedValue = e }
            }
            fixModel()
            restored = true
            save()
        }
    }

    /// Saved only after the last choice was restored, so the parent's default never overwrites it.
    private func save() {
        guard restored, let key = remember else { return }
        store.rememberChoice(key, provider: provider, model: model, effort: effort?.wrappedValue)
    }

    private var checkButton: some View {
        let checking = state == .checking
        let ok = state?.isOK == true
        let failed: Bool = { if case .failed = state { return true } else { return false } }()
        return Button {
            let p = provider, m = model, e = showsEffort ? effort?.wrappedValue : nil
            Task {
                if await store.checkModel(provider: p, model: m, effort: e) { onVerified?() }
            }
        } label: {
            Group {
                if checking {
                    ProgressView().controlSize(.small).scaleEffect(0.65)
                } else {
                    Image(systemName: ok ? "checkmark.circle.fill" : (failed ? "xmark.circle.fill" : "checkmark"))
                        .font(.system(size: 13, weight: .bold))
                }
            }
            .frame(width: 16, height: 16)
        }
        .buttonStyle(LiquidGlassButtonStyle(prominent: ok || failed, tint: failed ? LiquidPalette.accentCoral : LiquidPalette.accentEmerald))
        .disabled(checking || store.isStopped || model.isEmpty)
        .help(helpText)
    }

    private var helpText: String {
        switch state {
        case .checking: return "Đang gọi thử…"
        case .ok(let m): return "Model trả lời được. \(m)"
        case .failed(let m): return m
        case nil: return "Gọi thử đúng model này bằng một lượt nhỏ (không gửi mã)"
        }
    }

    private func fixModel() {
        let opts = options
        guard !opts.isEmpty, !opts.contains(where: { $0.id == model }), let first = opts.first else { return }
        model = first.id
    }
}
