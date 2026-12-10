import Foundation
import SoulLabKit

/// The lab on the owner's phone: a Telegram bot run by the app itself (long polling, no server, no open port).
/// Only the owner's account is heard; everything it does goes through the same LabStore actions as the buttons on screen,
/// and every command is written to `~/.soul-lab/logs/telegram.log`. Stale commands sent while the app was closed are dropped.
@MainActor
final class TelegramBridge: ObservableObject {
    static let shared = TelegramBridge()

    @Published private(set) var config = TelegramConfig()
    /// One line for Settings: off, listening, or the last error.
    @Published private(set) var status = "Tắt"

    private weak var store: LabStore?
    private var pollTask: Task<Void, Never>?
    private var watchTask: Task<Void, Never>?
    private var offset: Int64 = 0
    private var snapshot: [Int64: ItemState]?
    /// Code rounds done whose message waits for their review: the event and when it was seen.
    private var waitingReview: [Int64: (event: ItemWatch.Event, since: Date)] = [:]
    /// Telegram message → ticket, so a reply to a ticket's message becomes the owner's words for that ticket.
    private var ticketOfMessage: [Int64: Int64] = [:]
    /// «📋 Các ý» messages: the ticket they list the points of (a reply «3 5 lý do» decides them).
    private var pointsOfMessage: [Int64: Int64] = [:]
    /// Permission question → its message (to close it once answered) and its text.
    private var permissionMessages: [UUID: (id: Int64, html: String)] = [:]
    private var answeredBeforeSent: Set<UUID> = []
    private var mirrorInstalled = false

    private var api: TelegramAPI { TelegramAPI(token: config.token) }
    private var paths: LabPaths? { store?.paths }

    func start(store: LabStore) {
        self.store = store
        config = TelegramConfig.load(store.paths)
        if !mirrorInstalled {
            mirrorInstalled = true
            PermissionCenter.shared.mirrors.append((
                show: { [weak self] r in self?.showPermission(r) },
                dismiss: { [weak self] id in self?.closePermission(id) }
            ))
        }
        restart()
    }

    func save(_ c: TelegramConfig) throws {
        guard let paths else { return }
        try c.save(paths)
        config = c
        restart()
    }

    /// «Kiểm tra»: who the token is, and a hello in the owner's chat (the owner must have pressed Start in the bot once).
    func check(_ c: TelegramConfig) async -> String {
        let api = TelegramAPI(token: c.token)
        do {
            let name = try await api.botName()
            guard c.ownerId != 0 else { return "Bot \(name) dùng được. Điền user id của sếp để bot biết nghe ai." }
            try await api.sendKeys(chatId: c.ownerId, html: "My Lab đã nối với bot \(TelegramText.html(name)).\n\n" + TelegramText.html(TelegramCommand.helpText))
            return "Bot \(name) đã gửi tin chào tới sếp."
        } catch {
            return "Không được: \(error.localizedDescription). Nếu là «chat not found», hãy mở bot trên Telegram và bấm Start trước."
        }
    }

    private func restart() {
        pollTask?.cancel(); watchTask?.cancel()
        pollTask = nil; watchTask = nil
        snapshot = nil
        guard config.isUsable else {
            status = config.enabled ? "Thiếu token hoặc user id" : "Tắt"
            return
        }
        status = "Đang kết nối…"
        pollTask = Task { [weak self] in await self?.pollLoop() }
        watchTask = Task { [weak self] in await self?.watchLoop() }
    }

    private func audit(_ text: String) {
        if let paths { TelegramAudit.append(text, paths: paths) }
    }

    private func send(_ html: String, buttons: [[(String, TelegramAction)]] = [], replyTo: Int64? = nil) async -> Int64? {
        do {
            return try await api.send(chatId: config.ownerId, html: html, buttons: buttons, replyTo: replyTo)
        } catch {
            status = "Gửi tin lỗi: \(error.localizedDescription)"
            return nil
        }
    }

    // MARK: - Listening

    private func pollLoop() async {
        // Commands queued while the app was closed are not run: a /stop or a merge from an hour ago is not what the owner wants now.
        let menu = TelegramCommand.menu.map { ["command": $0.command, "description": $0.description] }
        _ = try? await api.call("setMyCommands", ["commands": menu])
        do {
            let backlog = try await api.updates(offset: -1, wait: 0)
            offset = (backlog.last?.updateId ?? -1) + 1
            if !backlog.isEmpty { audit("Bỏ qua tin cũ gửi lúc My Lab đang tắt") }
        } catch {
            status = "Lỗi kết nối: \(error.localizedDescription)"
        }
        while !Task.isCancelled {
            do {
                let updates = try await api.updates(offset: offset)
                status = "Đang nghe"
                for u in updates {
                    offset = max(offset, u.updateId + 1)
                    await handle(u)
                }
            } catch {
                if Task.isCancelled { return }
                status = "Lỗi kết nối: \(error.localizedDescription)"
                try? await Task.sleep(nanoseconds: 8_000_000_000)
            }
        }
    }

    private func handle(_ u: TelegramUpdate) async {
        guard let from = u.fromId else { return }
        guard from == config.ownerId else {
            audit("Người lạ \(from) nhắn bot: bỏ qua")
            return
        }
        switch u {
        case .message(_, _, _, let messageId, let text, let replyTo):
            if let cmd = TelegramCommand.parse(text) {
                audit("Lệnh \(text)")
                await run(cmd, replyTo: messageId)
            } else if let r = replyTo, let projectId = askTicketOfMessage[r] {
                // The answer to «➕ Ticket mới»: the draft, with its kind and «✅ Tạo».
                audit("Ticket mới cho \(projectId): \(text)")
                guard let d = TicketDraft.parse(text, projectId: projectId) else { return }
                await sendDraft(d, replyTo: messageId)
            } else if let r = replyTo, let n = draftOfMessage[r], var d = drafts[n] {
                // A reply to a draft writes it again (the kind chosen stays).
                audit("Viết lại ticket nháp: \(text)")
                guard let again = TicketDraft.parse(text, projectId: d.projectId) else { return }
                d.title = again.title
                d.summary = again.summary
                drafts[n] = d
                await show(draftScreen(n), in: r)
                _ = await send("✏️ Đã viết lại bản nháp ở tin trên.", replyTo: messageId)
            } else if let r = replyTo, let itemId = pointsOfMessage[r], let decision = PointDecision.parse(text) {
                audit("Quyết ý review #\(itemId): \(text)")
                let reply = decide(itemId, decision)
                if let s = pointsScreen(itemId) { await show(s, in: r) }
                _ = await send(TelegramText.html(reply), replyTo: messageId)
            } else if let r = replyTo, let itemId = ticketOfMessage[r] {
                audit("Ý của sếp cho #\(itemId): \(text)")
                let old = store?.ownerNote(itemId) ?? ""
                store?.setOwnerNote(itemId, old.isEmpty ? text : old + "\n" + text)
                // The note is saved; the moves that use it come right under, so «lập kế hoạch đi» is one tap away.
                var buttons: [[(String, TelegramAction)]] = []
                if let store, let it = item(itemId) { buttons = ticketActions(store, it) }
                buttons.append([("📂 Mở ticket", .ticket(itemId))])
                let html = "📝 Đã ghi ý của sếp cho #\(itemId)." + (buttons.count > 1 ? " Bấm bước sau để dùng ý này:" : "")
                if let mid = await send(html, buttons: buttons, replyTo: messageId) { ticketOfMessage[mid] = itemId }
            } else if replyTo != nil {
                // A reply to a message the bot no longer knows (it forgets them when My Lab reopens): not a new ticket by mistake.
                _ = await send("Lab không còn nhớ tin này thuộc ticket nào (My Lab đã mở lại). Mở ticket bằng /t &lt;số&gt; rồi reply tin mới. "
                               + "Muốn tạo ticket thì gửi tin thường, không reply.", replyTo: messageId)
            } else if text.trimmingCharacters(in: .whitespacesAndNewlines).count >= 8, let store {
                // Words not for a ticket already: offer to make them one (the owner picks the project, or says no).
                pendingTicketText = text
                await askProject(store, for: text, replyTo: messageId)
            } else {
                try? await api.sendKeys(chatId: config.ownerId, html: TelegramText.html(TelegramCommand.helpText))
            }
        case .callback(_, let queryId, _, _, let messageId, let data):
            guard let action = TelegramAction.parse(data) else { await api.answerButton(queryId); return }
            audit("Bấm \(data)")
            let reply = await perform(action, messageId: messageId)
            await api.answerButton(queryId, text: String(reply.prefix(190)))
        case .other:
            break
        }
    }

    // MARK: - Commands

    private func run(_ cmd: TelegramCommand, replyTo: Int64) async {
        guard let store else { return }
        switch cmd {
        case .help, .unknown:
            try? await api.sendKeys(chatId: config.ownerId, html: TelegramText.html(TelegramCommand.helpText))
        case .status:
            _ = await send(statusText(store), replyTo: replyTo)
        case .stop:
            if !store.isStopped { store.toggleStop() }
            _ = await send(store.isStopped ? "⛔️ Đã DỪNG KHẨN: mọi tiến trình con đã dừng. /resume để gỡ." : "Không dừng được: \(TelegramText.html(store.bannerError ?? "?"))", replyTo: replyTo)
        case .resume:
            if store.isStopped { store.toggleStop() }
            _ = await send(store.isStopped ? "Vẫn đang DỪNG: \(TelegramText.html(store.bannerError ?? "?"))" : "▶️ Đã gỡ DỪNG. Lab chạy lại được.", replyTo: replyTo)
        case .log(let itemId, let lines):
            _ = await send(logText(store, itemId: itemId, lines: lines), replyTo: replyTo)
        case .projects:
            let s = projectsScreen(store)
            _ = await send(s.html, buttons: s.buttons)
        case .waiting:
            let s = waitingScreen(store)
            _ = await send(s.html, buttons: s.buttons)
        case .ticket(let id):
            let s = ticketScreen(store, id: id)
            if let mid = await send(s.html, buttons: s.buttons) { ticketOfMessage[mid] = id }
        case .more:
            guard let last = lastPage else {
                _ = await send("Chưa có văn bản dài nào đang đọc. Bấm 📋 Kế hoạch hoặc 📄 Review đầy đủ trước.", replyTo: replyTo)
                return
            }
            let reply = await sendPage(last.doc, last.id, last.page + 1, replyTo: replyTo)
            if !reply.isEmpty { _ = await send(TelegramText.html(reply), replyTo: replyTo) }
        case .newTicket(let text):
            if text.isEmpty {
                let s = newTicketScreen(store)
                _ = await send(s.html, buttons: s.buttons, replyTo: replyTo)
            } else {
                pendingTicketText = text
                await askProject(store, for: text, replyTo: replyTo)
            }
        case .points(let id, let decision):
            let reply = decide(id, decision)
            _ = await send(TelegramText.html(reply), replyTo: replyTo)
            if let s = pointsScreen(id), let mid = await send(s.html, buttons: s.buttons) { pointsOfMessage[mid] = id; ticketOfMessage[mid] = id }
        }
    }

    private func statusText(_ store: LabStore) -> String {
        let items = (try? store.db.listItems()) ?? []
        var out: [String] = []
        if store.isStopped { out.append("⛔️ Lab đang DỪNG (/resume để gỡ)") }
        if store.isRunningSomething {
            var line = "⚙️ " + TelegramText.html(store.busyMessage.isEmpty ? "Đang chạy" : store.busyMessage)
            if !store.liveRunLabel.isEmpty { line += "\n   " + TelegramText.html(store.liveRunLabel) }
            if let c = store.priceBook.cost(model: store.liveRunModel, usage: store.liveRunUsage), c > 0 { line += " · \(c.usdText)" }
            out.append(line)
        } else {
            out.append("💤 Không có việc nào đang chạy")
        }
        let waiting = PermissionBroker.shared.openRequestCount
        if waiting > 0 { out.append("🔐 \(waiting) lệnh đang chờ sếp cho phép") }
        let active = items.filter { $0.state.isActive }
        let owner = items.filter { $0.state.needsOwnerAttention }
        let broken = items.filter { $0.state == .failed || $0.state == .pausedLimit }
        func row(_ i: ImprovementItem) -> String { "\(TelegramMenu.mark(i.state)) #\(i.id) \(TelegramText.html(projectName(store, i.projectId))) · \(TelegramText.html(TelegramText.head(i.title, max: 40))) · <i>\(TelegramMenu.need(i.state))</i>" }
        if !active.isEmpty { out.append("\n<b>Đang làm</b>\n" + active.map(row).joined(separator: "\n")) }
        if !owner.isEmpty { out.append("\n<b>Chờ sếp</b>\n" + owner.prefix(10).map(row).joined(separator: "\n")) }
        if !broken.isEmpty { out.append("\n<b>Lỗi / tạm dừng</b>\n" + broken.prefix(5).map(row).joined(separator: "\n")) }
        out.append("\nQuyền khi code: \(store.workerPermissionMode.label)")
        return out.joined(separator: "\n")
    }

    private func logText(_ store: LabStore, itemId: Int64?, lines: Int) -> String {
        var path = store.activeLogPath
        var projectId = store.selectedProjectId
        if let itemId {
            guard let item = ((try? store.db.listItems()) ?? []).first(where: { $0.id == itemId }) else { return "Không có ticket #\(itemId)." }
            projectId = item.projectId
            path = ((try? store.db.listJobs(projectId: item.projectId, limit: 500)) ?? []).first { $0.itemId == itemId }?.logPath
        }
        guard let path else { return "Chưa có lượt nào đang chạy. Gõ /log &lt;số ticket&gt;." }
        guard config.mayShowDetails(of: store.projects.first { $0.id == projectId }) else {
            return "Dự án \(TelegramText.html(projectId)) không cho gửi log ra ngoài (deny_all hoặc sếp tắt «gửi chi tiết»)."
        }
        guard let data = FileManager.default.contents(atPath: path) else { return "Không đọc được log." }
        let raw = String(decoding: data.suffix(400_000), as: UTF8.self)
        let readable = WorkerAdapter.readableLog(raw).split(separator: "\n", omittingEmptySubsequences: true).suffix(lines).joined(separator: "\n")
        let name = (path as NSString).lastPathComponent
        return "<b>\(TelegramText.html(name))</b>\n<pre>\(TelegramText.html(TelegramText.tail(readable)))</pre>"
    }

    // MARK: - Buttons

    private func item(_ id: Int64) -> ImprovementItem? {
        ((try? store?.db.listItems()) ?? []).first { $0.id == id }
    }

    /// Runs a store action and returns what it reported (its banner).
    private func act(_ body: () -> Void) -> String {
        guard let store else { return "" }
        store.bannerError = nil
        store.bannerSuccess = nil
        body()
        if store.pendingApproval != nil { return "Dự án đang ở «hỏi trước lần đầu»: mở My Lab trên máy để cho phép gửi mã tới model này." }
        return store.bannerError ?? store.bannerSuccess ?? "Đã làm."
    }

    private func perform(_ action: TelegramAction, messageId: Int64) async -> String {
        guard let store else { return "" }
        switch action {
        case .cancel:
            if let n = draftOfMessage.removeValue(forKey: messageId) { drafts[n] = nil }
            try? await api.edit(chatId: config.ownerId, messageId: messageId, html: "Đã huỷ.")
            return "Đã huỷ"
        case .newTicket(let projectId):
            guard let p = store.projects.first(where: { $0.id == projectId }) else { return "Không có dự án này." }
            let html = "✍️ <b>Ticket mới · \(TelegramText.html(p.name))</b>\n💬 <b>Reply tin này</b> bằng nội dung: dòng đầu là tiêu đề, các dòng sau là mô tả."
            if let mid = await send(html, buttons: [[("Huỷ", .cancel)]], replyTo: messageId) { askTicketOfMessage[mid] = projectId }
            return "Reply tin vừa gửi bằng nội dung ticket"
        case .draftIn(let projectId):
            guard let text = pendingTicketText, let d = TicketDraft.parse(text, projectId: projectId) else {
                return "Tin đã cũ: gửi lại nội dung."
            }
            pendingTicketText = nil
            let n = addDraft(d)
            draftOfMessage[messageId] = n
            await show(draftScreen(n), in: messageId)
            return ""
        case .draftKind(let n, let kind):
            guard drafts[n] != nil else { return "Bản nháp đã cũ." }
            drafts[n]?.kind = kind
            await show(draftScreen(n), in: messageId)
            return kind.label
        case .draftCreate(let n, let plan):
            return await createDraft(store, n, plan: plan, messageId: messageId)

        case .projects:
            await show(projectsScreen(store), in: messageId)
            return ""
        case .waiting:
            await show(waitingScreen(store), in: messageId)
            return ""
        case .project(let id):
            await show(projectScreen(store, id: id), in: messageId)
            return ""
        case .ticket(let id):
            await show(ticketScreen(store, id: id), in: messageId)
            ticketOfMessage[messageId] = id
            return ""
        case .log(let id):
            _ = await send(logText(store, itemId: id, lines: 30), replyTo: messageId)
            return ""
        case .planText(let id):
            return await sendPage(.plan, id, 1, replyTo: messageId)
        case .planPrepare(let id):
            return await preparePlan(store, id: id, messageId: messageId)
        case .planRun(let id):
            return await runPlan(store, id: id, messageId: messageId)
        case .packetText(let id):
            return await sendPage(.packet, id, 1, replyTo: messageId)
        case .page(let doc, let id, let page):
            return await sendPage(doc, id, page, replyTo: messageId)
        case .codeContinue(let id):
            guard let it = item(id), it.state == .planApproved || it.state == .failed else { return "Ticket #\(id) không ở bước code tiếp." }
            guard !store.isBusy, !store.isStopped else { return "Lab đang bận hoặc đang DỪNG, thử lại sau." }
            let coder = store.ticketCoder(it)
            let msg = act { store.continueTicketRemotely(it, coder: coder) }
            let started = store.isBusy && store.bannerError == nil && store.pendingApproval == nil
            _ = await send(started ? "▶️ #\(id): đang code bằng \(TelegramText.html(coder.model)) · \(coder.effort.rawValue). Xong sẽ báo." : "#\(id): \(TelegramText.html(msg))", replyTo: messageId)
            return started ? "Đã bắt đầu" : msg
        case .reviewText(let id):
            guard let it = item(id), config.mayShowDetails(of: store.projects.first(where: { $0.id == it.projectId })),
                  (try? store.db.listReviews(itemId: id))?.isEmpty == false else { return "Chưa có review, hoặc dự án không cho gửi chi tiết." }
            var buttons = ticketActions(store, it)
            buttons.append([("📄 Bản đầy đủ", .reviewFull(id)), ("📂 Mở ticket", .ticket(id))])
            let html = "🔎 <b>Review #\(id)</b> · \(TelegramText.html(TelegramText.head(it.title, max: 60)))\n\n" + reviewDigest(store, itemId: id)
            if let mid = await send(html, buttons: buttons, replyTo: messageId) { ticketOfMessage[mid] = id }
            return ""
        case .points(let id):
            guard let s = pointsScreen(id) else { return "Chưa có ý review nào, hoặc dự án không cho gửi chi tiết." }
            if pointsOfMessage[messageId] == id {
                await show(s, in: messageId)
            } else if let mid = await send(s.html, buttons: s.buttons, replyTo: messageId) {
                pointsOfMessage[mid] = id
                ticketOfMessage[mid] = id
            }
            return ""
        case .point(let id, let reviewId, let index, let reject):
            guard let current = currentReview(id), current.id == reviewId else { return "Review đã sang vòng khác: bấm «📋 Các ý» lại." }
            let reply = decide(id, PointDecision(indexes: [index], reject: reject))
            if let s = pointsScreen(id) { await show(s, in: messageId) }
            pointsOfMessage[messageId] = id
            return reply
        case .reviewFull(let id):
            return await sendPage(.review, id, 1, replyTo: messageId)
        case .coder(let id):
            let s = coderScreen(store, id: id)
            if coderMessages.contains(messageId) {
                await show(s, in: messageId)
            } else if let mid = await send(s.html, buttons: s.buttons, replyTo: messageId) {
                coderMessages.insert(mid)
                ticketOfMessage[mid] = id
            }
            return ""
        case .setCoder(let id, let p, let m):
            guard let provider = WorkerProvider(rawValue: p), store.enabledProviders.contains(provider),
                  store.models(for: provider).contains(where: { $0.id == m }) else { return "Model này không còn trong danh sách." }
            store.setTicketCoder(provider: provider, model: m, effort: store.ticketCoder().effort)
            audit("Đổi model code: \(p) · \(m)")
            await show(coderScreen(store, id: id), in: messageId)
            return "Code bằng \(m)"
        case .setEffort(let id, let e):
            guard let effort = WorkerEffort(rawValue: e) else { return "" }
            let c = store.ticketCoder()
            store.setTicketCoder(provider: c.provider, model: c.model, effort: effort)
            audit("Đổi effort code: \(e)")
            await show(coderScreen(store, id: id), in: messageId)
            return "Effort \(e)"

        case .permission(let id, let kind):
            switch kind {
            case .allow: PermissionBroker.shared.answer(id, .allow)
            case .similar: PermissionBroker.shared.answer(id, .allowSimilar)
            case .deny: PermissionBroker.shared.answer(id, .deny("Sếp không cho phép lệnh này (từ điện thoại)."))
            case .full:
                // Full mode is switched on at the Mac only (a lost or borrowed phone must not unlock every command).
                return "Toàn quyền chỉ bật được trên máy (Cài đặt hoặc hộp xin quyền)."
            }
            return kind == .deny ? "Đã từ chối" : "Đã cho phép"

        case .approvePlanAndCode(let id):
            guard let it = item(id), it.state == .planReady, let plan = try? store.db.latestPlan(itemId: id) else {
                return "Ticket #\(id) không còn chờ duyệt kế hoạch."
            }
            guard !store.isBusy, !store.isStopped else { return "Lab đang bận hoặc đang DỪNG, thử lại sau." }
            store.selectProject(it.projectId)
            var msg = act { store.approvePlan(item: it, plan: plan) }
            if let approved = item(id), approved.state == .planApproved {
                let coder = store.ticketCoder(approved)
                msg = act {
                    store.executeItemAsync(item: approved, plan: plan, provider: coder.provider, model: coder.model, effort: coder.effort)
                }
            }
            _ = await send("▶️ #\(id): \(TelegramText.html(msg))", replyTo: messageId)
            return msg

        case .nextRound(let id):
            guard let it = item(id), it.state == .resultReady else { return "Ticket #\(id) không ở bước chờ duyệt kết quả." }
            guard !store.isBusy, !store.isStopped else { return "Lab đang bận hoặc đang DỪNG, thử lại sau." }
            store.selectProject(it.projectId)
            let notes = store.ownerNote(id)
            // The model that coded the last round, not the settings default: the owner chose it for this ticket.
            let coder = store.ticketCoder(it)
            let msg = act {
                store.approveNextRound(item: it, notes: notes, provider: coder.provider, model: coder.model, effort: coder.effort)
            }
            if !notes.isEmpty, store.bannerError == nil { store.setOwnerNote(id, "") }
            _ = await send("🔁 #\(id) · \(TelegramText.html(coder.model)) · \(coder.effort.rawValue): \(TelegramText.html(msg))", replyTo: messageId)
            return msg

        case .mergeAsk(let id):
            if let why = mergeBlocker(id) { return why }
            let html = "Merge #\(id) vào nhánh chính? Các cửa Merge vẫn được kiểm như trên máy."
            _ = await send(html, buttons: [[("✅ Merge thật", .mergeConfirm(id)), ("Huỷ", .cancel)]], replyTo: messageId)
            return "Bấm «Merge thật» để xác nhận"

        case .mergeConfirm(let id):
            if let why = mergeBlocker(id) { return why }
            guard let it = item(id), let card = try? store.db.latestResultCard(itemId: id) else { return "Không có kết quả để merge." }
            store.selectProject(it.projectId)
            let msg = act { store.approveDone(item: it, card: card) }
            try? await api.edit(chatId: config.ownerId, messageId: messageId, html: "🔀 #\(id): \(TelegramText.html(msg))")
            return msg
        }
    }

    /// The same conditions as «Duyệt xong (Merge)» on screen; the engine's Merge gates apply after that.
    private func mergeBlocker(_ id: Int64) -> String? {
        guard let store, let it = item(id) else { return "Không có ticket #\(id)." }
        guard it.state == .resultReady else { return "Ticket #\(id) không ở bước chờ duyệt kết quả." }
        guard !store.isBusy else { return "Lab đang bận, thử lại sau." }
        guard let card = try? store.db.latestResultCard(itemId: id), card.verdict == "offer" else { return "Kết quả chưa đủ điều kiện merge." }
        if case .blocked(let why) = mergeReview(store, it) { return why }
        return nil
    }

    /// The screen's rule for «Duyệt xong»: the reviewer accepted the current round, or none of its points is left open.
    private func mergeReview(_ store: LabStore, _ it: ImprovementItem) -> OwnerMergeReview {
        let current = (try? store.db.listReviews(itemId: it.id))?.last.flatMap { $0.subRound == it.subRound ? $0 : nil }
        let findings = current.map { RoundLedger(db: store.db).findings(itemId: it.id, reviewId: $0.id) } ?? []
        return OwnerMergeReview.evaluate(review: current, findings: findings)
    }

    // MARK: - Menu screens (one message, edited in place)

    typealias Screen = (html: String, buttons: [[(String, TelegramAction)]])

    private func show(_ screen: Screen, in messageId: Int64) async {
        // «message is not modified» when nothing changed since the last press: nothing to do.
        try? await api.edit(chatId: config.ownerId, messageId: messageId, html: screen.html, buttons: screen.buttons)
    }

    private func projectsScreen(_ store: LabStore) -> Screen {
        let items = (try? store.db.listItems()) ?? []
        var lines = ["<b>Dự án</b>"]
        var buttons: [[(String, TelegramAction)]] = []
        var row: [(String, TelegramAction)] = []
        for p in store.projects {
            let mine = items.filter { $0.projectId == p.id }
            let waiting = mine.filter { $0.state.needsOwnerAttention }.count
            let active = mine.filter { $0.state.isActive }.count
            let broken = mine.filter { $0.state == .failed || $0.state == .pausedLimit }.count
            let open = mine.filter { !$0.state.isTerminal }.count
            let mark = waiting > 0 ? "🟡" : (broken > 0 ? "🔴" : (active > 0 ? "⚙️" : "⚪️"))
            var parts: [String] = []
            if waiting > 0 { parts.append("\(waiting) chờ sếp") }
            if active > 0 { parts.append("\(active) đang làm") }
            if broken > 0 { parts.append("\(broken) lỗi") }
            if parts.isEmpty { parts.append(open > 0 ? "\(open) ticket mở" : "rảnh") }
            lines.append("\(mark) <b>\(TelegramText.html(p.name))</b> · \(parts.joined(separator: ", "))")
            guard TelegramMenu.fitsButton(projectId: p.id) else { continue }
            row.append(("\(mark) \(p.name)", .project(p.id)))
            if row.count == 2 { buttons.append(row); row = [] }
        }
        if !row.isEmpty { buttons.append(row) }
        let waitingAll = items.filter { $0.state.needsOwnerAttention }.count
        buttons.append([("🟡 Chờ sếp (\(waitingAll))", .waiting), ("🔄 Làm mới", .projects)])
        if store.isStopped { lines.insert("⛔️ Lab đang DỪNG", at: 1) }
        return (lines.joined(separator: "\n"), buttons)
    }

    private func projectScreen(_ store: LabStore, id: String) -> Screen {
        guard let p = store.projects.first(where: { $0.id == id }) else { return ("Không có dự án \(TelegramText.html(id)).", [[("⬅️ Dự án", .projects)]]) }
        let mine = ((try? store.db.listItems()) ?? []).filter { $0.projectId == id }
        let open = TelegramMenu.openTickets(mine)
        let merged = mine.filter { $0.state == .merged }.count
        let cost = ((try? store.db.listJobs(projectId: id, limit: 5000)) ?? []).reduce(0) { $0 + $1.costUSD }
        var html = "<b>\(TelegramText.html(p.name))</b> · nhánh \(TelegramText.html(p.defaultBranch))"
        html += "\n\(open.count) ticket mở · \(merged) đã merge" + (cost > 0 ? " · tổng chi phí AI \(cost.usdText)" : "")
        if open.isEmpty { html += "\n\nKhông có ticket nào đang mở." }
        var buttons: [[(String, TelegramAction)]] = open.prefix(15).map { [(TelegramMenu.ticketTitle($0), .ticket($0.id))] }
        if open.count > 15 { html += "\n(hiện 15 ticket đầu; /t &lt;số&gt; để mở ticket khác)" }
        buttons.append([("➕ Ticket mới", .newTicket(id))])
        buttons.append([("⬅️ Dự án", .projects), ("🔄 Làm mới", .project(id))])
        return (html, buttons)
    }

    private func projectName(_ store: LabStore, _ id: String) -> String {
        store.projects.first { $0.id == id }?.name ?? id
    }

    /// Grouped by project in the text, one short button per ticket.
    private func waitingScreen(_ store: LabStore) -> Screen {
        let items = (try? store.db.listItems()) ?? []
        let list = TelegramMenu.openTickets(items.filter { $0.state.needsOwnerAttention || $0.state == .failed || $0.state == .pausedLimit })
        guard !list.isEmpty else { return ("🎉 Không có ticket nào chờ sếp.", [[("📂 Dự án", .projects), ("🔄 Làm mới", .waiting)]]) }
        var lines = ["<b>🟡 Chờ sếp · \(list.count) ticket</b>"]
        for p in store.projects {
            let mine = list.filter { $0.projectId == p.id }
            guard !mine.isEmpty else { continue }
            lines.append("\n<b>\(TelegramText.html(p.name))</b>")
            for i in mine { lines.append("\(TelegramMenu.mark(i.state)) #\(i.id) · \(TelegramMenu.need(i.state))") }
        }
        var buttons: [[(String, TelegramAction)]] = list.prefix(20).map { [(TelegramMenu.ticketTitle($0, max: 32), .ticket($0.id))] }
        buttons.append([("📂 Dự án", .projects), ("🔄 Làm mới", .waiting)])
        return (lines.joined(separator: "\n"), buttons)
    }

    private func ticketActions(_ store: LabStore, _ it: ImprovementItem) -> [[(String, TelegramAction)]] {
        let card = try? store.db.latestResultCard(itemId: it.id)
        let details = config.mayShowDetails(of: store.projects.first { $0.id == it.projectId })
        let points = it.state == .resultReady && details
            ? currentReview(it.id).map { r in RoundLedger(db: store.db).findings(itemId: it.id, reviewId: r.id).count } ?? 0 : 0
        var rows = TelegramMenu.actions(for: it.id, state: it.state, reviewAccepted: mergeReview(store, it).allowed, resultOffered: card?.verdict == "offer",
                                        coder: store.ticketCoder(it).model, points: points)
        // The code buttons say their model; this one changes it.
        if [.planReady, .planApproved, .resultReady, .failed].contains(it.state) { rows.append([("🤖 Đổi model", .coder(it.id))]) }
        return rows
    }

    // MARK: - New tickets from the phone

    /// «➕ Ticket mới» questions → their project (the reply is the ticket's text).
    private var askTicketOfMessage: [Int64: String] = [:]
    /// Text sent without a ticket to go to, waiting for the owner to pick its project.
    private var pendingTicketText: String?
    private var drafts: [Int: TicketDraft] = [:]
    private var draftOfMessage: [Int64: Int] = [:]
    private var draftCounter = 0

    private func addDraft(_ d: TicketDraft) -> Int {
        draftCounter += 1
        drafts[draftCounter] = d
        return draftCounter
    }

    /// The projects a ticket can go to: those of the lab whose id fits in a button.
    private func ticketProjects(_ store: LabStore) -> [Project] {
        store.projects.filter { TelegramMenu.fitsButton(projectId: $0.id) }
    }

    private func projectButtons(_ store: LabStore, _ action: (String) -> TelegramAction) -> [[(String, TelegramAction)]] {
        var rows: [[(String, TelegramAction)]] = []
        var row: [(String, TelegramAction)] = []
        for p in ticketProjects(store) {
            row.append((p.name, action(p.id)))
            if row.count == 2 { rows.append(row); row = [] }
        }
        if !row.isEmpty { rows.append(row) }
        return rows
    }

    /// `/tao` alone: which project, then the bot asks for the text.
    private func newTicketScreen(_ store: LabStore) -> Screen {
        ("➕ <b>Ticket mới</b> cho dự án nào?", projectButtons(store) { .newTicket($0) } + [[("Huỷ", .cancel)]])
    }

    /// Text first: the draft goes straight to the one project there is, else the owner picks.
    private func askProject(_ store: LabStore, for text: String, replyTo: Int64) async {
        let projects = ticketProjects(store)
        if projects.count == 1, let d = TicketDraft.parse(text, projectId: projects[0].id) {
            pendingTicketText = nil
            await sendDraft(d, replyTo: replyTo)
            return
        }
        guard !projects.isEmpty else {
            _ = await send("Lab chưa có dự án nào để tạo ticket.", replyTo: replyTo)
            return
        }
        let html = "➕ Tạo ticket từ tin này? Chọn dự án:\n<i>\(TelegramText.html(TelegramText.head(text, max: 120)))</i>"
        _ = await send(html, buttons: projectButtons(store) { .draftIn($0) } + [[("Không", .cancel)]], replyTo: replyTo)
    }

    private func sendDraft(_ d: TicketDraft, replyTo: Int64) async {
        let n = addDraft(d)
        let s = draftScreen(n)
        if let mid = await send(s.html, buttons: s.buttons, replyTo: replyTo) { draftOfMessage[mid] = n }
    }

    private func draftScreen(_ n: Int) -> Screen {
        guard let d = drafts[n], let store else { return ("Bản nháp đã cũ.", []) }
        var html = "📝 <b>Ticket mới · \(TelegramText.html(projectName(store, d.projectId)))</b>"
        html += "\n<b>\(TelegramText.html(d.title))</b>"
        if d.summary != d.title { html += "\n<i>\(TelegramText.html(TelegramText.head(d.summary, max: 400)))</i>" }
        html += "\nLoại: <b>\(d.kind.label)</b>"
        html += "\n\n<i>💬 Reply tin này để viết lại</i>"
        let kinds = ItemKind.allCases.map { k in ((k == d.kind ? "✓ " : "") + k.label, TelegramAction.draftKind(n, k)) }
        return (html, [Array(kinds.prefix(3)), Array(kinds.dropFirst(3)),
                       [("✅ Tạo", .draftCreate(n, plan: false)), ("✅ Tạo & 🧠 Lập kế hoạch", .draftCreate(n, plan: true))],
                       [("Huỷ", .cancel)]])
    }

    /// «✅ Tạo»: the same ticket as «Tạo mục» on the Mac, in the draft's project; then its card, or straight to planning.
    private func createDraft(_ store: LabStore, _ n: Int, plan: Bool, messageId: Int64) async -> String {
        guard let d = drafts[n] else { return "Bản nháp đã cũ." }
        guard let project = store.projects.first(where: { $0.id == d.projectId }) else { return "Không thấy dự án." }
        let head = project.repoPath.isEmpty ? "" : TweakRunner.headCommit(repo: project.repoPath)
        let item: ImprovementItem
        do {
            item = try store.db.createItem(projectId: project.id, title: d.title, summary: d.summary, kind: d.kind,
                                           baseCommit: head.count == 40 ? head : nil)
        } catch {
            return "Không tạo được: \(error.localizedDescription)"
        }
        drafts[n] = nil
        draftOfMessage[messageId] = nil
        store.allItems = (try? store.db.listItems()) ?? store.allItems
        audit("Tạo ticket #\(item.id) cho \(project.id) từ điện thoại")
        try? await api.edit(chatId: config.ownerId, messageId: messageId,
                            html: "✅ Đã tạo <b>#\(item.id)</b> · \(TelegramText.html(project.name))\n\(TelegramText.html(item.title))")
        let s = ticketScreen(store, id: item.id)
        if let mid = await send(s.html, buttons: s.buttons) { ticketOfMessage[mid] = item.id }
        if plan { return await preparePlan(store, id: item.id, messageId: messageId) }
        return "Đã tạo #\(item.id)"
    }

    // MARK: - Choosing the model from the phone

    /// Messages showing the model choice: pressing a model edits them in place.
    private var coderMessages: Set<Int64> = []

    private func coderScreen(_ store: LabStore, id: Int64) -> Screen {
        let c = store.ticketCoder()
        var html = "🤖 <b>Model code · #\(id)</b>\nĐang dùng: <b>\(TelegramText.html(c.provider.displayName)) · \(TelegramText.html(c.model))</b> · \(c.effort.rawValue)"
        html += "\n<i>Chung với ô chọn model code trên máy: chọn ở đây là đổi cả trên máy.</i>"
        var buttons: [[(String, TelegramAction)]] = []
        var row: [(String, TelegramAction)] = []
        for p in WorkerProvider.allCases where store.enabledProviders.contains(p) {
            for o in store.models(for: p) {
                let action = TelegramAction.setCoder(id, provider: p.rawValue, model: o.id)
                guard action.data.utf8.count <= 64 else { continue }
                let on = p == c.provider && o.id == c.model
                row.append(((on ? "✓ " : "") + TelegramText.shortModel(o.id), action))
                if row.count == 2 { buttons.append(row); row = [] }
            }
        }
        if !row.isEmpty { buttons.append(row) }
        buttons.append([WorkerEffort.low, .medium, .high, .xhigh].map { e in ((e == c.effort ? "✓ " : "") + e.rawValue, .setEffort(id, e.rawValue)) })
        if let it = item(id) { buttons += ticketActions(store, it).filter { !$0.contains { if case .coder = $0.1 { return true } else { return false } } } }
        buttons.append([("📂 Mở ticket", .ticket(id))])
        return (html, buttons)
    }

    // MARK: - Long texts, a page at a time

    /// The last page sent of a long text: `/tiep` sends the one after it.
    private var lastPage: (doc: TelegramDoc, id: Int64, page: Int)?

    /// The title and the whole text of a long text, read again from the lab's records (nil: none, or the project keeps its details home).
    private func docText(_ doc: TelegramDoc, _ id: Int64) -> (title: String, text: String)? {
        guard let store, let it = item(id), config.mayShowDetails(of: store.projects.first(where: { $0.id == it.projectId })) else { return nil }
        switch doc {
        case .plan:
            guard let plan = try? store.db.latestPlan(itemId: id) else { return nil }
            return ("📋 <b>Kế hoạch v\(plan.version) · #\(id)</b>" + (plan.approvedAt != nil ? " · đã duyệt" : ""), plan.cardText)
        case .review:
            guard let review = (try? store.db.listReviews(itemId: id))?.last else { return nil }
            return ("📄 <b>Review #\(id) · vòng \(review.subRound + 1)</b> · \(TelegramText.html(review.model)) · \(TelegramText.verdict(review.verdict))", review.text)
        case .packet:
            guard let p = preparedPlans[id] else { return nil }
            return ("📦 <b>Gói gửi AI · #\(id)</b>", p.content)
        }
    }

    /// Page `page` of a long text, as a new message: «trang 2/4», the text, «➡️ Xem tiếp (3/4)». Returns what the button answers.
    @discardableResult
    private func sendPage(_ doc: TelegramDoc, _ id: Int64, _ page: Int, replyTo: Int64?) async -> String {
        guard let d = docText(doc, id) else {
            return doc == .packet ? "Gói đã cũ, bấm 🧠 Lập kế hoạch lại." : "Không có nội dung, hoặc dự án không cho gửi chi tiết."
        }
        let pages = TelegramText.pages(d.text)
        guard page <= pages.count else {
            lastPage = nil
            return "Đã hết: \(pages.count) trang."
        }
        var html = d.title + (pages.count > 1 ? " · trang \(page)/\(pages.count)" : "") + "\n\n" + TelegramText.readable(pages[page - 1], max: .max)
        var buttons: [[(String, TelegramAction)]] = []
        if page < pages.count {
            buttons.append([("➡️ Xem tiếp (\(page + 1)/\(pages.count))", .page(doc, id, page + 1))])
            html += "\n\n<i>Còn \(pages.count - page) trang · /tiep</i>"
        }
        lastPage = page < pages.count ? (doc, id, page) : nil
        // The moves the text leads to («✅ Duyệt & code» after the plan), under its last page.
        if page == pages.count, let store, let it = item(id) { buttons += ticketActions(store, it) }
        if let mid = await send(html, buttons: buttons, replyTo: replyTo) { ticketOfMessage[mid] = id }
        return ""
    }

    // MARK: - Points of the review

    /// The review of the ticket's current round (an older round's review is not what the next round fixes).
    private func currentReview(_ id: Int64) -> ReviewRecord? {
        guard let store, let it = item(id) else { return nil }
        return (try? store.db.listReviews(itemId: id))?.last { $0.subRound == it.subRound }
    }

    private func pointsScreen(_ id: Int64) -> Screen? {
        guard let store, let it = item(id), config.mayShowDetails(of: store.projects.first(where: { $0.id == it.projectId })),
              let review = currentReview(id) else { return nil }
        let findings = RoundLedger(db: store.db).findings(itemId: id)
        let mine = findings.filter { $0.reviewId == review.id }.sorted { $0.index < $1.index }
        guard !mine.isEmpty else { return nil }
        let html = ReviewDigest.points(itemId: id, review: review, reviews: (try? store.db.listReviews(itemId: id)) ?? [], findings: findings)
        // One button per point: ✋ to set it aside, ↩️ to keep it again. Four to a row.
        var buttons: [[(String, TelegramAction)]] = []
        var row: [(String, TelegramAction)] = []
        for f in mine where f.disposition != .fixed {
            let reject = f.disposition == .open
            row.append(((reject ? "✋ " : "↩️ ") + "\(f.index)", .point(itemId: id, reviewId: review.id, index: f.index, reject: reject)))
            if row.count == 4 { buttons.append(row); row = [] }
        }
        if !row.isEmpty { buttons.append(row) }
        if it.state == .resultReady { buttons += ticketActions(store, it).filter { !$0.contains { if case .points = $0.1 { return true } else { return false } } } }
        buttons.append([("📄 Review đầy đủ", .reviewFull(id)), ("📂 Mở", .ticket(id))])
        return (html, buttons)
    }

    /// The owner's ✋ / ↩️ on points of the current review: the same record as «Bác» / «Mở lại» on the Mac.
    private func decide(_ id: Int64, _ d: PointDecision) -> String {
        guard let store, let it = item(id), let project = store.projects.first(where: { $0.id == it.projectId }) else { return "Không có ticket #\(id)." }
        guard it.state == .resultReady else { return "Ticket #\(id) không ở bước chờ duyệt kết quả." }
        guard let review = currentReview(id) else { return "Ticket #\(id) chưa có review vòng này." }
        let mine = RoundLedger(db: store.db).findings(itemId: id, reviewId: review.id)
        var done: [Int] = []
        var missing: [Int] = []
        for n in d.indexes {
            guard let f = mine.first(where: { $0.index == n }) else { missing.append(n); continue }
            let why = d.reject ? (d.reason.isEmpty ? "Sếp bác từ điện thoại." : d.reason) : ""
            store.round.disposition(project: project, item: it, findingId: f.id, d.reject ? .rejected : .open, reason: why)
            done.append(n)
        }
        var out = done.isEmpty ? "" : (d.reject ? "✋ Đã bác ý " : "↩️ Giữ lại ý ") + done.map(String.init).joined(separator: ", ")
        if d.reject, !d.reason.isEmpty, !done.isEmpty { out += ": " + d.reason }
        if !missing.isEmpty { out += (out.isEmpty ? "" : ". ") + "Không có ý " + missing.map(String.init).joined(separator: ", ") + " trong review vòng này" }
        if mergeReview(store, it).allowed, d.reject, !done.isEmpty { out += ". Không còn ý nào phải sửa: Merge được." }
        return out
    }

    private func ticketScreen(_ store: LabStore, id: Int64) -> Screen {
        guard let it = item(id) else { return ("Không có ticket #\(id).", [[("📂 Dự án", .projects)]]) }
        let project = store.projects.first { $0.id == it.projectId }
        let details = config.mayShowDetails(of: project)
        let plan = try? store.db.latestPlan(itemId: id)
        let review = (try? store.db.listReviews(itemId: id))?.last
        let jobs = ((try? store.db.listJobs(projectId: it.projectId, limit: 5000)) ?? []).filter { $0.itemId == id }
        let cost = jobs.reduce(0) { $0 + $1.costUSD }

        var html = "\(TelegramMenu.mark(it.state)) #\(id) · \(TelegramText.html(project?.name ?? it.projectId))"
        html += "\n<b>\(TelegramText.html(TelegramText.head(it.title, max: 90)))</b>"
        html += "\n\n📍 <b>\(TelegramText.html(it.state.label))</b> · \(it.cycleLabel) · \(it.codeRoundLabel)"
        if let plan { html += "\n📋 Kế hoạch v\(plan.version)" + (plan.approvedAt != nil ? " · đã duyệt" : " · chưa duyệt") }
        if let review { html += "\n🔎 " + reviewSummary(store, itemId: id, review: review).replacingOccurrences(of: "\n", with: "\n     ") }
        if it.state == .resultReady, let blocked = TelegramMenu.mergeBlocked(reviewAllows: mergeReview(store, it).allowed, card: try? store.db.latestResultCard(itemId: id)) {
            html += "\n" + blocked
        }
        if cost > 0 { html += "\n💵 \(cost.usdText)" }
        let note = store.ownerNote(id)
        if !note.isEmpty { html += "\n📝 Ý sếp: <i>\(TelegramText.html(TelegramText.head(note, max: 200)))</i>" }
        html += "\n\n<i>💬 Reply tin này để ghi ý của sếp</i>"

        var buttons = ticketActions(store, it)
        var more: [(String, TelegramAction)] = []
        if details, plan != nil { more.append(("📋 Kế hoạch", .planText(id))) }
        if details, review != nil { more.append(("🔎 Review", .reviewText(id))) }
        if details, !jobs.isEmpty { more.append(("📜 Log", .log(id))) }
        if !more.isEmpty { buttons.append(more) }
        var nav: [(String, TelegramAction)] = []
        if TelegramMenu.fitsButton(projectId: it.projectId) { nav.append(("⬅️ \(project?.name ?? it.projectId)", .project(it.projectId))) }
        nav.append(("🔄", .ticket(id)))
        buttons.append(nav)
        return (html, buttons)
    }

    // MARK: - Planning and coding from the phone

    /// Packets built for «🧠 Lập kế hoạch», waiting for «▶️ Chạy».
    private var preparedPlans: [Int64: (packet: PacketRecord, content: String, note: String)] = [:]

    private func preparePlan(_ store: LabStore, id: Int64, messageId: Int64) async -> String {
        guard let it = item(id), [.draft, .failed, .planReady].contains(it.state) else { return "Ticket #\(id) không ở bước lập kế hoạch." }
        guard !store.isBusy, !store.isStopped else { return "Lab đang bận hoặc đang DỪNG, thử lại sau." }
        guard let project = store.projects.first(where: { $0.id == it.projectId }) else { return "Không thấy dự án." }
        let note = store.ownerNote(id)
        do {
            let res = try store.engine.preparePlanPacket(project: project, item: it, provider: store.defaultProposerProvider,
                                                         model: store.defaultProposerModel, ownerNote: note)
            preparedPlans[id] = (res.packet, res.content, note)
            let kb = max(1, res.content.utf8.count / 1024)
            let critic = store.defaultPlanMode == .threeRound ? " · phản biện \(TelegramText.html(store.defaultCriticModel))" : ""
            var html = "🧠 <b>Lập kế hoạch #\(id)</b> · \(TelegramText.html(project.name))"
            html += "\n\(TelegramText.html(store.defaultPlanMode.label)): đề xuất \(TelegramText.html(store.defaultProposerModel))\(critic)"
            html += "\nGói gửi AI: \(kb) KB"
            html += note.isEmpty ? "\nKhông kèm ý của sếp" : "\n📝 Kèm ý sếp: <i>\(TelegramText.html(TelegramText.head(note, max: 200)))</i>"
            var buttons: [[(String, TelegramAction)]] = [[("▶️ Chạy", .planRun(id)), ("Huỷ", .cancel)]]
            if config.mayShowDetails(of: project) { buttons.insert([("📄 Xem gói", .packetText(id))], at: 1) }
            _ = await send(html, buttons: buttons, replyTo: messageId)
            return "Kiểm tra rồi bấm ▶️ Chạy"
        } catch {
            return "Không tạo được gói: \(error.localizedDescription)"
        }
    }

    private func runPlan(_ store: LabStore, id: Int64, messageId: Int64) async -> String {
        guard var prepared = preparedPlans[id] else { return "Gói đã cũ, bấm 🧠 Lập kế hoạch lại." }
        guard let it = item(id), [.draft, .failed, .planReady].contains(it.state) else { return "Ticket #\(id) không còn ở bước lập kế hoạch." }
        guard !store.isBusy, !store.isStopped else { return "Lab đang bận hoặc đang DỪNG, thử lại sau." }
        guard store.ownerNote(id) == prepared.note else {
            preparedPlans[id] = nil
            return "Ý của sếp đã đổi sau khi tạo gói: bấm 🧠 Lập kế hoạch lại."
        }
        store.selectProject(it.projectId)
        do {
            try store.db.acknowledgePacket(id: prepared.packet.id)
            prepared.packet.previewAckAt = ISO8601DateFormatter().string(from: Date())
        } catch {
            return error.localizedDescription
        }
        preparedPlans[id] = nil
        let msg = act {
            store.runPlanAsync(item: it, packet: prepared.packet, packetContent: prepared.content, mode: store.defaultPlanMode,
                               proposerProvider: store.defaultProposerProvider, proposerModel: store.defaultProposerModel,
                               proposerEffort: store.defaultProposerEffort, criticProvider: store.defaultCriticProvider,
                               criticModel: store.defaultCriticModel, criticEffort: store.defaultCriticEffort, ownerNote: prepared.note)
        }
        let started = store.isBusy && store.bannerError == nil
        try? await api.edit(chatId: config.ownerId, messageId: messageId,
                            html: started ? "🧠 Đang lập kế hoạch #\(id). Xong sẽ báo kèm nút duyệt." : "🧠 #\(id): \(TelegramText.html(msg))")
        return started ? "Đã bắt đầu" : msg
    }

    // MARK: - Ticket messages

    private func watchLoop() async {
        while !Task.isCancelled {
            if let store {
                let items = (try? store.db.listItems()) ?? []
                if let previous = snapshot {
                    for e in ItemWatch.changes(previous: previous, items: items) {
                        // A finished code round waits for its own review (see `ItemWatch.roundDone`).
                        if e.item.state == .resultReady {
                            waitingReview[e.item.id] = (e, Date())
                            await notifyCodeDone(e.item, store: store)
                        } else {
                            await notify(e, store: store)
                        }
                    }
                }
                snapshot = ItemWatch.snapshot(items)
                for (id, pending) in waitingReview {
                    guard let fresh = items.first(where: { $0.id == id }) else { waitingReview[id] = nil; continue }
                    let reviews = (try? store.db.listReviews(itemId: id)) ?? []
                    let busy = store.pipelineStep[id] != nil || store.round.runningItemId == id || (store.isBusy && store.activeItemId == id)
                    switch ItemWatch.roundDone(item: fresh, reviews: reviews, pipelineBusy: busy, waited: Date().timeIntervalSince(pending.since)) {
                    case .wait: continue
                    case .drop: waitingReview[id] = nil
                    case .withReview, .withoutReview:
                        waitingReview[id] = nil
                        await notify(ItemWatch.Event(item: fresh, from: pending.event.from), store: store)
                    }
                }
            }
            try? await Task.sleep(nanoseconds: 8_000_000_000)
        }
    }

    /// «Review GPT-6.2-Sol: 🟡 cần sửa tiếp · ý vòng trước ✅ 3 🟡 4 · còn 6 ý cần sửa»: the review in one or two lines.
    private func reviewSummary(_ store: LabStore, itemId: Int64, review: ReviewRecord) -> String {
        var out = "Review \(TelegramText.html(review.model)): <b>\(TelegramText.verdict(review.verdict))</b>"
        let t = TelegramText.tally(review.text)
        if t.fixed + t.partial + t.notFixed > 0 {
            var parts: [String] = []
            if t.fixed > 0 { parts.append("✅ \(t.fixed) đã sửa") }
            if t.partial > 0 { parts.append("🟡 \(t.partial) một phần") }
            if t.notFixed > 0 { parts.append("🔴 \(t.notFixed) chưa sửa") }
            out += "\nÝ vòng trước: " + parts.joined(separator: " · ")
        }
        let open = RoundLedger(db: store.db).findings(itemId: itemId, reviewId: review.id).filter { $0.disposition == .open }.count
        if open > 0 { out += "\nCòn <b>\(open)</b> ý cần sửa" }
        return out
    }

    /// The review as the «SẾP CẦN QUYẾT» box shows it: rounds, then the open points with weight and gist.
    private func reviewDigest(_ store: LabStore, itemId: Int64, maxPoints: Int = 6) -> String {
        let reviews = (try? store.db.listReviews(itemId: itemId)) ?? []
        return ReviewDigest.render(reviews: reviews, findings: RoundLedger(db: store.db).findings(itemId: itemId), maxPoints: maxPoints)
    }

    private func itemCost(_ store: LabStore, _ it: ImprovementItem) -> Double {
        ((try? store.db.listJobs(projectId: it.projectId, limit: 5000)) ?? []).filter { $0.itemId == it.id }.reduce(0) { $0 + $1.costUSD }
    }

    /// «Claude Opus 5.5 code xong vòng 2 … Đang chạy test rồi review bằng gpt-6.2-sol»: the round ended, the lab goes on by itself.
    /// The message with the review and the buttons comes when the review is in (a new message, so the phone rings again).
    private func notifyCodeDone(_ it: ImprovementItem, store: LabStore) async {
        let title = "#\(it.id) · \(TelegramText.html(projectName(store, it.projectId)))\n<b>\(TelegramText.html(TelegramText.head(it.title, max: 70)))</b>"
        let jobs = ((try? store.db.listJobs(projectId: it.projectId, limit: 5000)) ?? []).filter { $0.itemId == it.id }
        let code = jobs.filter { $0.kind == "implement" }.max { $0.id < $1.id }
        let card = try? store.db.latestResultCard(itemId: it.id)
        let reviewer = store.ticketReviewer
        var next: String
        if card?.diffStat == "(không có thay đổi)" {
            next = "Không có thay đổi nên không review. Xem trên máy."
        } else if let code, code.provider == reviewer.provider.rawValue, code.model == reviewer.model {
            next = "Chưa review: người review (\(reviewer.model)) trùng model vừa code. Chọn model review khác trên máy."
        } else {
            let project = store.projects.first { $0.id == it.projectId }
            let command = project.map { store.engine.roundConfig(for: $0).testCommand } ?? ""
            let tests = project.map { RoundConfig.testLabel(project: $0, command: command) } ?? "test"
            next = (command.isEmpty ? "Đang review" : "Đang chạy \(tests) rồi review") + " bằng \(reviewer.model). Xong sẽ báo kèm nút duyệt."
        }
        let coder = code.map { job in WorkerProvider(rawValue: job.provider).map { "\($0.displayName) · \(job.model)" } ?? job.model } ?? "AI"
        let html = TelegramText.codeDone(title: title, round: it.codeRoundLabel, coder: coder,
                                         minutes: code.map { $0.durationMs / 60_000 }, diffStat: card?.diffStat,
                                         cost: code?.costUSD, next: next)
        if let mid = await send(html, buttons: []) { ticketOfMessage[mid] = it.id }
    }

    /// Short on purpose (owner 08/12/2026: the phone is for watching and quick decisions): what happened, what it needs,
    /// buttons. Plan, review and log open on a button.
    private func notify(_ e: ItemWatch.Event, store: LabStore) async {
        let it = e.item
        let details = config.mayShowDetails(of: store.projects.first { $0.id == it.projectId })
        let title = "#\(it.id) · \(TelegramText.html(projectName(store, it.projectId)))\n<b>\(TelegramText.html(TelegramText.head(it.title, max: 70)))</b>"
        let cost = itemCost(store, it)
        let costText = cost > 0 ? "\n💵 \(cost.usdText)" : ""
        var html = ""
        var buttons: [[(String, TelegramAction)]] = []
        switch it.state {
        case .planReady:
            let plan = try? store.db.latestPlan(itemId: it.id)
            html = "📋 \(title)\nKế hoạch v\(plan?.version ?? 0) chờ sếp duyệt"
            let coder = store.ticketCoder(it)
            html += "\nCode bằng \(TelegramText.html(coder.model)) · \(coder.effort.rawValue)"
            buttons = ticketActions(store, it)
            if details, plan != nil { buttons.append([("📋 Xem kế hoạch", .planText(it.id)), ("📂 Mở", .ticket(it.id))]) }
        case .resultReady:
            // Only this round's review: an older one would read as the verdict on the new code.
            let review = (try? store.db.listReviews(itemId: it.id))?.last { $0.subRound == it.subRound }
            html = "\(review?.verdict == "accept" ? "✅" : "🟡") \(title) · \(it.codeRoundLabel) xong"
            if review != nil {
                html += "\n\n" + reviewDigest(store, itemId: it.id, maxPoints: 4)
                if let blocked = TelegramMenu.mergeBlocked(reviewAllows: mergeReview(store, it).allowed, card: try? store.db.latestResultCard(itemId: it.id)) {
                    html += "\n\n" + blocked
                }
            } else {
                html += "\nChưa có review \(it.codeRoundLabel.lowercased()): xem trên máy (review bị bỏ qua, chờ sếp cho phép, hoặc chạy quá lâu)."
            }
            html += "\n" + costText
            buttons = ticketActions(store, it)
            var more: [(String, TelegramAction)] = []
            if details, review != nil { more.append(("📄 Review đầy đủ", .reviewFull(it.id))) }
            more.append(("📂 Mở", .ticket(it.id)))
            buttons.append(more)
        case .failed:
            html = "🔴 \(title)\nBị lỗi lúc «\(e.from.label)»" + costText
            buttons = ticketActions(store, it) + [[("📜 Xem log", .log(it.id)), ("📂 Mở", .ticket(it.id))]]
        case .pausedLimit:
            html = "⏸ \(title)\nTạm dừng: chạm hạn mức model" + costText
            buttons = [[("📂 Mở", .ticket(it.id))]]
        case .merged:
            html = "✅ \(title)\nĐã merge" + costText
        default:
            return
        }
        if let mid = await send(html, buttons: buttons) { ticketOfMessage[mid] = it.id }
    }

    // MARK: - Permission questions

    private func showPermission(_ r: PermissionRequest) {
        guard config.isUsable, let store else { return }
        let project = store.projects.first { $0.id == r.projectId }
        let what = config.mayShowDetails(of: project)
            ? "<pre>\(TelegramText.html(TelegramText.head(r.summary, max: 700)))</pre>"
            : "(chương trình: \(TelegramText.html(r.similarKey.isEmpty ? r.toolName : r.similarKey)), chi tiết xem trên máy)"
        var html = "🔐 <b>#\(r.itemId) · \(TelegramText.html(r.projectId))</b> xin chạy \(TelegramText.html(r.toolName))\n\(what)"
        if !r.description.isEmpty { html += "\n\(TelegramText.html(r.description))" }
        var buttons: [[(String, TelegramAction)]] = [[("✅ Cho phép", .permission(r.id, .allow)), ("✋ Từ chối", .permission(r.id, .deny))]]
        if !r.similarKey.isEmpty { buttons.append([("Cho phép «\(r.similarKey)» tới hết lượt", .permission(r.id, .similar))]) }
        Task {
            guard let mid = await send(html, buttons: buttons) else { return }
            permissionMessages[r.id] = (mid, html)
            if answeredBeforeSent.remove(r.id) != nil { closePermission(r.id) }
        }
    }

    private func closePermission(_ id: UUID) {
        guard let m = permissionMessages.removeValue(forKey: id) else {
            if config.isUsable { answeredBeforeSent.insert(id) }
            return
        }
        let chat = config.ownerId
        Task { try? await api.edit(chatId: chat, messageId: m.id, html: m.html + "\n\n☑️ Đã trả lời") }
    }
}
