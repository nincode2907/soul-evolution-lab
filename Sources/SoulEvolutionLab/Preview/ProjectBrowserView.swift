import AppKit
import SwiftUI
import WebKit
import SoulLabKit

/// The window: toolbar (project, tree, frame, start/stop, ⌥E), the page in its frame, and the side panel (the picked
/// element, what to change, where it goes, the ticket's points so far).
struct ProjectBrowserView: View {
    @EnvironmentObject var store: LabStore
    @ObservedObject var model = ProjectBrowserModel.shared
    @Environment(\.colorScheme) private var scheme
    /// The element pictures of the ticket's notes open in the slider popup (#43).
    @State private var viewing: ImageCarousel?

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider()
            HStack(spacing: 0) {
                pageArea
                Divider()
                sidePanel.frame(width: 340)
            }
        }
        .frame(minWidth: 980, minHeight: 720)
        .sheet(item: $viewing) { ImageSliderSheet(carousel: $0).preferredColorScheme(scheme) }
        .onAppear {
            model.store = store
            model.open()
        }
        // Closing the window stops the preview (its container and dev server).
        .onDisappear { model.stop() }
    }

    // MARK: Toolbar

    private var toolbar: some View {
        HStack(spacing: 10) {
            Picker("Project", selection: $model.projectId) {
                ForEach(model.projects) { Text($0.name).tag($0.id) }
            }
            .frame(width: 190)
            .onChange(of: model.projectId) { _ in model.projectChanged() }
            Picker("Bản", selection: $model.treePath) {
                ForEach(model.trees) { Text($0.label).tag($0.path) }
            }
            .frame(width: 130)
            .onChange(of: model.treePath) { _ in model.treeChanged() }
            Picker("", selection: $model.frame) {
                ForEach(ProjectBrowserModel.Frame.allCases) { Text($0.label).tag($0) }
            }
            .pickerStyle(.segmented)
            .frame(width: 280)
            Spacer()
            if model.readyURL != nil {
                Button { model.webView?.reload() } label: { Image(systemName: "arrow.clockwise") }.help("Tải lại trang")
                Button(model.picking ? "Đang chọn… (Esc để thôi)" : "Chọn phần tử  ⌥E") { model.togglePick() }
                    .buttonStyle(.borderedProminent)
                    .tint(model.picking ? .orange : .accentColor)
            }
            if model.phase.isEmpty && model.readyURL == nil {
                Button("Chạy bản xem thử") { model.start() }.disabled(model.tree == nil)
            } else {
                Button("Tắt") { model.stop() }
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
    }

    // MARK: Page

    @ViewBuilder
    private var pageArea: some View {
        if let url = model.readyURL {
            ScrollView([.horizontal, .vertical]) {
                PreviewWebView(url: url, frame: model.frame, model: model)
                    .frame(width: model.frame.size.width, height: model.frame.size.height)
                    .overlay(RoundedRectangle(cornerRadius: model.frame == .phone ? 18 : 6).stroke(Color.secondary.opacity(0.35), lineWidth: 1))
                    .clipShape(RoundedRectangle(cornerRadius: model.frame == .phone ? 18 : 6))
                    .padding(20)
                    .frame(maxWidth: .infinity)
            }
            .background(Color.secondary.opacity(0.06))
            .overlay(alignment: .top) {
                if let err = model.pageError {
                    Text(err).font(.system(size: 12, weight: .semibold)).foregroundColor(.white)
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(LiquidPalette.accentCoral).clipShape(Capsule()).padding(.top, 8)
                }
            }
        } else {
            VStack(alignment: .leading, spacing: 10) {
                if let err = model.error {
                    Text(err).foregroundColor(LiquidPalette.accentCoral).font(.system(size: 13, weight: .semibold))
                } else if !model.phase.isEmpty {
                    HStack(spacing: 8) { ProgressView().controlSize(.small); Text(model.phase).font(.system(size: 13)) }
                } else if model.projects.isEmpty {
                    Text("Chưa project nào có `scripts/preview.sh` để dựng bản xem thử.").font(.system(size: 13))
                } else {
                    Text("Chọn bản (main hoặc worktree của ticket) rồi bấm «Chạy bản xem thử».").font(.system(size: 13))
                    Text("Bản xem thử dùng bản sao dữ liệu, không đụng dữ liệu thật; tắt cửa sổ hay bấm «Tắt» thì dừng.")
                        .font(.system(size: 12)).foregroundColor(LiquidPalette.textMuted(scheme))
                }
                if !model.logTail.isEmpty {
                    ScrollView {
                        Text(model.logTail).font(.system(size: 11, design: .monospaced)).textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: 260)
                    .padding(10)
                    .background(Color.secondary.opacity(0.08))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                }
                Spacer()
            }
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    // MARK: Side panel

    private var sidePanel: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let banner = model.banner {
                    Text(banner).font(.system(size: 12)).foregroundColor(LiquidPalette.accentEmerald)
                }
                pickCard
                notesList
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private var pickCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Ý GIAO DIỆN").font(.system(size: 10.5, weight: .semibold)).tracking(0.8).foregroundColor(LiquidPalette.textMuted(scheme))
            if let p = model.pick {
                if let img = p.elementImage, let image = NSImage(contentsOfFile: img) {
                    Image(nsImage: image).resizable().scaledToFit().frame(maxHeight: 140)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                }
                Text(p.loc.isEmpty ? p.selector : p.loc).font(.system(size: 11.5, design: .monospaced)).textSelection(.enabled)
                if !p.chain.isEmpty {
                    Text("trong " + p.chain.prefix(2).joined(separator: " ← ")).font(.system(size: 10.5, design: .monospaced))
                        .foregroundColor(LiquidPalette.textMuted(scheme)).lineLimit(2)
                }
                Text("Màn \(p.route) · \(model.frame.label)").font(.system(size: 11)).foregroundColor(LiquidPalette.textMuted(scheme))
                TextEditor(text: $model.request)
                    .font(.system(size: 13))
                    .frame(minHeight: 80)
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.3)))
                Picker("Ghi vào", selection: $model.targetItemId) {
                    ForEach(model.openItems, id: \.id) { item in
                        Text("#\(item.id) · \(item.title)").lineLimit(1).tag(Optional(item.id))
                    }
                }
                .onChange(of: model.targetItemId) { _ in model.reloadNotes() }
                HStack {
                    Button("Ghi thành ý cho #\(model.targetItemId.map(String.init) ?? "?")") { model.saveToTicket() }
                        .buttonStyle(.borderedProminent)
                        .disabled(model.targetItemId == nil || model.request.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    Button("Ticket mới") { model.saveAsNewTicket() }
                        .disabled(model.request.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    Spacer()
                    Button("Bỏ") { model.pick = nil }.buttonStyle(.borderless)
                }
            } else {
                Text(model.readyURL == nil
                     ? "Chạy bản xem thử, rồi ⌥E và bấm vào chỗ muốn đổi."
                     : "⌥E rồi bấm vào chỗ muốn đổi trên trang. Lab ghi lại file và dòng của phần tử, chụp phần tử và cả màn.")
                    .font(.system(size: 12)).foregroundColor(LiquidPalette.textSecondary(scheme))
            }
        }
        .padding(12)
        .background(Color.secondary.opacity(0.06))
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    /// Every note of the ticket that has an element picture, in the list's order.
    private var noteImages: [ImageCarousel.Item] {
        model.notes.compactMap { n in
            n.elementImage.map {
                ImageCarousel.Item(id: n.id, path: $0, title: n.request,
                                   subtitle: "\(n.route) · \(n.viewport)\(n.source.isEmpty ? "" : " · \(n.source)")")
            }
        }
    }

    @ViewBuilder
    private var notesList: some View {
        if let id = model.targetItemId {
            VStack(alignment: .leading, spacing: 8) {
                Text("Ý ĐÃ GHI CHO #\(id)").font(.system(size: 10.5, weight: .semibold)).tracking(0.8).foregroundColor(LiquidPalette.textMuted(scheme))
                if model.notes.isEmpty {
                    Text("Chưa có ý nào.").font(.system(size: 12)).foregroundColor(LiquidPalette.textMuted(scheme))
                }
                ForEach(model.notes) { n in
                    HStack(alignment: .top, spacing: 8) {
                        if let img = n.elementImage, let image = NSImage(contentsOfFile: img) {
                            Image(nsImage: image).resizable().scaledToFill().frame(width: 54, height: 40).clipped()
                                .clipShape(RoundedRectangle(cornerRadius: 4))
                                .onTapGesture { viewing = ImageCarousel(items: noteImages, startingAtId: n.id) }
                                .pointerCursor()
                                .help("Bấm để xem lớn")
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text(n.request).font(.system(size: 12)).lineLimit(3)
                            Text("\(n.route) · \(n.viewport)\(n.source.isEmpty ? "" : " · \(n.source)")")
                                .font(.system(size: 10.5, design: .monospaced)).foregroundColor(LiquidPalette.textMuted(scheme)).lineLimit(1)
                            if let round = model.usedRounds[n.id] {
                                Text("đã gửi cho vòng code \(round)").font(.system(size: 10.5)).foregroundColor(LiquidPalette.accentEmerald)
                            } else {
                                Text("chờ vòng code kế tiếp").font(.system(size: 10.5)).foregroundColor(LiquidPalette.accentAmber)
                            }
                        }
                        Spacer()
                        if model.usedRounds[n.id] == nil {
                            Button { model.remove(n) } label: { Image(systemName: "xmark") }.buttonStyle(.borderless).help("Bỏ ý này")
                        }
                    }
                }
            }
        }
    }
}

/// WKWebView in a fixed frame, with the picker script and its message handler.
struct PreviewWebView: NSViewRepresentable {
    let url: URL
    let frame: ProjectBrowserModel.Frame
    let model: ProjectBrowserModel

    func makeCoordinator() -> Coordinator { Coordinator(model: model) }

    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.userContentController.add(context.coordinator, name: "labPick")
        config.userContentController.addUserScript(WKUserScript(source: Self.pickerScript, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        let web = WKWebView(frame: CGRect(origin: .zero, size: frame.size), configuration: config)
        web.navigationDelegate = context.coordinator
        web.customUserAgent = frame.userAgent
        web.load(URLRequest(url: url))
        context.coordinator.loaded = (url, frame)
        model.webView = web
        return web
    }

    func updateNSView(_ web: WKWebView, context: Context) {
        model.webView = web
        if context.coordinator.loaded?.url != url || context.coordinator.loaded?.frame != frame {
            web.customUserAgent = frame.userAgent
            if context.coordinator.loaded?.url != url { web.load(URLRequest(url: url)) } else { web.reload() }
            context.coordinator.loaded = (url, frame)
        }
    }

    static func dismantleNSView(_ web: WKWebView, coordinator: Coordinator) {
        web.configuration.userContentController.removeScriptMessageHandler(forName: "labPick")
    }

    final class Coordinator: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
        let model: ProjectBrowserModel
        var loaded: (url: URL, frame: ProjectBrowserModel.Frame)?
        init(model: ProjectBrowserModel) { self.model = model }

        private func report(_ text: String) {
            FileHandle.standardError.write(Data("[browser] \(text)\n".utf8))
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            report("loaded \(webView.url?.absoluteString ?? "")")
            MainActor.assumeIsolated { model.pageError = nil; model.pageLoads += 1 }
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            report("failed: \(error.localizedDescription)")
            MainActor.assumeIsolated { model.pageError = "Trang lỗi: \(error.localizedDescription)" }
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            report("failed to open: \(error.localizedDescription)")
            MainActor.assumeIsolated { model.pageError = "Không mở được trang: \(error.localizedDescription)" }
        }

        /// WebKit's page process died (memory, crash): reload instead of leaving a blank frame.
        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            report("content process ended, reloading")
            webView.reload()
        }

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let body = message.body as? [String: Any] else { return }
            MainActor.assumeIsolated { model.picked(body) }
        }
    }

    /// Hover outlines the element under the pointer with its source; a click in pick mode reports it instead of acting on it.
    /// Svelte 5 dev builds put `__svelte_meta.loc` ({file, line, column}) on every element; other pages give the selector.
    static let pickerScript = #"""
    (() => {
      if (window.__labPick) return;
      let on = false, box = null, tag = null, current = null;
      const ensure = () => {
        if (box) return;
        box = document.createElement('div');
        tag = document.createElement('div');
        Object.assign(box.style, { position: 'fixed', pointerEvents: 'none', zIndex: 2147483647, border: '2px solid #ff6a3d',
          background: 'rgba(255,106,61,0.12)', borderRadius: '3px', display: 'none' });
        Object.assign(tag.style, { position: 'fixed', pointerEvents: 'none', zIndex: 2147483647, background: '#ff6a3d', color: '#fff',
          font: '11px -apple-system, sans-serif', padding: '2px 5px', borderRadius: '3px', display: 'none', whiteSpace: 'nowrap' });
        document.documentElement.append(box, tag);
      };
      const owner = (el) => { for (let e = el; e; e = e.parentElement) if (e.__svelte_meta && e.__svelte_meta.loc) return e; return null; };
      const locOf = (el) => el && el.__svelte_meta && el.__svelte_meta.loc ? `${el.__svelte_meta.loc.file}:${el.__svelte_meta.loc.line}` : '';
      const chain = (el) => {
        const out = []; let p = el && el.__svelte_meta ? el.__svelte_meta.parent : null;
        while (p && out.length < 6) { if (p.file) out.push(`${p.file}:${p.line}`); p = p.parent; }
        return out;
      };
      const selectorOf = (el) => {
        const parts = [];
        for (let e = el; e && e.nodeType === 1 && parts.length < 5; e = e.parentElement) {
          let s = e.tagName.toLowerCase();
          if (e.id) { parts.unshift(`${s}#${e.id}`); break; }
          const cls = [...e.classList].filter((c) => !/^(s-|svelte-)/.test(c)).slice(0, 2);
          if (cls.length) s += '.' + cls.join('.');
          const same = e.parentElement ? [...e.parentElement.children].filter((x) => x.tagName === e.tagName) : [];
          if (same.length > 1) s += `:nth-of-type(${same.indexOf(e) + 1})`;
          parts.unshift(s);
        }
        return parts.join(' > ');
      };
      const show = (el) => {
        ensure();
        const r = el.getBoundingClientRect();
        Object.assign(box.style, { display: 'block', left: r.left + 'px', top: r.top + 'px', width: r.width + 'px', height: r.height + 'px' });
        const o = owner(el);
        tag.textContent = o ? locOf(o) : el.tagName.toLowerCase();
        Object.assign(tag.style, { display: 'block', left: Math.max(0, r.left) + 'px', top: Math.max(0, r.top - 20) + 'px' });
      };
      const hide = () => { if (box) { box.style.display = 'none'; tag.style.display = 'none'; } };
      const swallow = (e) => { if (on) { e.preventDefault(); e.stopPropagation(); } };
      addEventListener('mousemove', (e) => { if (!on) return; current = e.target; show(current); }, true);
      addEventListener('mousedown', swallow, true);
      addEventListener('mouseup', swallow, true);
      addEventListener('click', (e) => {
        if (!on) return;
        e.preventDefault(); e.stopPropagation();
        const el = current || e.target, o = owner(el), r = el.getBoundingClientRect();
        on = false; hide();
        window.webkit.messageHandlers.labPick.postMessage({
          route: location.pathname + location.search + location.hash,
          rect: { x: r.left, y: r.top, width: r.width, height: r.height },
          loc: locOf(o), chain: chain(o), selector: selectorOf(el),
          html: (el.outerHTML || '').slice(0, 800), text: (el.innerText || '').trim().slice(0, 200),
        });
      }, true);
      addEventListener('keydown', (e) => {
        if (on && e.key === 'Escape') { on = false; hide(); window.webkit.messageHandlers.labPick.postMessage({ cancel: true }); }
      }, true);
      window.__labPick = { set(v) { on = !!v; if (!on) hide(); } };
    })();
    """#
}
