import AppKit
import NokeyCore
import WebKit

@MainActor
final class Bridge: NSObject, WKScriptMessageHandlerWithReply, WKNavigationDelegate {
    weak var view: WKWebView?
    private var vault: Vault?
    private var busy = false
    private var loaded = false
    private var timer: Timer?
    private var generation = 0
    private let transfer = ClipboardLease()
    /// Cleaned OMP snapshot: catalog ids and request counts only. Memory only;
    /// replaced by the next import, dropped on clear and on lock.
    private var calls: OMPSnapshot?
    /// Cover and lock rules; see LockPolicy. Preferences hold only the two durations.
    private var policy = LockPolicy(
        idle: UserDefaults.standard.double(forKey: "idle"), away: UserDefaults.standard.object(forKey: "away") as? Double ?? 60)
    private let quick = QuickUnlock()
    private var reason: LockPolicy.Reason?
    /// Counts covers, so a delayed uncover never undoes a newer cover.
    private var shade = 0
    /// Shows or hides the native privacy cover above the page. Set by the application.
    var cover: (Bool) -> Void = { _ in }
    /// One agent draft at a time, in memory only, plus the user's optional test window.
    private var slot = DraftSlot()
    private var expiry: Timer?
    /// Whether the local agent channel is listening. Set by the application.
    var listening = false

    /// Called on the main thread by the agent channel. True when the draft was taken; false when
    /// an unreviewed draft is already waiting. Never opens a dialog or takes focus.
    func receive(_ projects: [Project]) -> Bool {
        switch slot.offer(projects, at: clock()) {
        case .busy: return false
        case .test: break
        case .pending: NSApp.requestUserAttention(.informationalRequest)
        }
        agentChanged()
        return true
    }

    /// Tells the page that the draft or test state changed. The page asks for state; no content here.
    private func agentChanged() {
        expiry?.invalidate()
        expiry = nil
        let now = clock()
        if let next = [slot.draft?.expires, slot.testUntil].compactMap({ $0 }).min() {
            let t = Timer(timeInterval: max(0.05, next - now), repeats: false) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    if self.slot.expire(at: self.clock()) { self.agentChanged() }
                }
            }
            RunLoop.main.add(t, forMode: .common)
            expiry = t
        }
        view?.evaluateJavaScript("window.dispatchEvent(new Event('nokey-agent'))")
    }

    private func agentState() -> [String: Any] {
        let now = clock()
        slot.expire(at: now)
        var out: [String: Any] = ["pending": slot.draft != nil, "channel": listening]
        if let until = slot.testUntil { out["test"] = max(1, Int((until - now).rounded(.up))) }
        if let count = slot.testCount { out["received"] = count }
        return out
    }

    // The app loads one locally bundled HTML document. All external links go
    // to the default browser through the compiled provider table.
    func webView(
        _ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
    ) {
        if !loaded, navigationAction.targetFrame?.isMainFrame == true,
            navigationAction.request.url?.absoluteString == "about:blank"
        {
            loaded = true
            decisionHandler(.allow)
        } else {
            decisionHandler(.cancel)
        }
    }

    /// Real input in this window. Programmatic events never reach here.
    func activity() { perform(policy.input(at: clock())) }

    /// Monotonic seconds; a changed wall clock never moves a lock.
    private func clock() -> TimeInterval { ProcessInfo.processInfo.systemUptime }

    /// Really leaving for another app. A native form left open (a passphrase half typed, an
    /// alias list) is cancelled; only the system Touch ID sheet nokey asked for is exempt.
    func resigned() {
        if NSApp.modalWindow != nil, !policy.authenticating { NSApp.abortModal() }
        perform(policy.resignActive(at: clock()))
    }
    func activated() { perform(policy.becomeActive(at: clock())) }
    /// Hard events also end an unlock in progress: its sheet closes and its result is dropped.
    func hard(_ reason: LockPolicy.Reason) {
        if vault == nil { return lock(reason) }
        perform(policy.hardLock(reason))
    }

    private func perform(_ actions: [LockPolicy.Action]) {
        for action in actions {
            switch action {
            case .cover:
                shade += 1
                cover(true)
            case .lock(let why): lock(why)
            case .uncover: uncover()
            }
        }
        schedule()
    }

    /// Removes the cover. While locked, only after the page confirms it shows the lock screen,
    /// and only if no newer cover came in between; otherwise the cover stays (a click retries).
    func uncover() {
        let token = shade
        guard vault == nil else { return cover(false) }
        view?.evaluateJavaScript("document.body.classList.contains('locked-view')") { [weak self] result, _ in
            MainActor.assumeIsolated {
                guard let self, result as? Bool == true else { return }
                Timer.scheduledTimer(withTimeInterval: 0.06, repeats: false) { [weak self] _ in
                    MainActor.assumeIsolated {
                        guard let self, self.shade == token, NSApp.isActive else { return }
                        self.cover(false)
                    }
                }
            }
        }
    }

    /// One timer at the earliest deadline, firing also during menus, drags and native sheets.
    /// It is checked again whenever the app returns.
    private func schedule() {
        timer?.invalidate()
        timer = nil
        guard let when = policy.deadline() else { return }
        let next = Timer(timeInterval: max(0.05, when - clock()), repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.perform(self.policy.tick(at: self.clock()))
            }
        }
        RunLoop.main.add(next, forMode: .common)
        RunLoop.main.add(next, forMode: .modalPanel)
        timer = next
    }

    /// Brackets the system Touch ID sheets nokey asks for: losing focus to them is not leaving.
    /// In-app forms are not bracketed; leaving with one open covers and locks as usual.
    private func authenticating<T>(_ body: () async throws -> T) async rethrows -> T {
        policy.beginAuthentication()
        schedule()
        defer { perform(policy.endAuthentication(at: clock(), active: NSApp.isActive)) }
        return try await body()
    }

    @objc func lock() { lock(.manual) }

    /// Menu: opens the personal page when the vault is open.
    @objc func openSettings() {
        view?.evaluateJavaScript("window.dispatchEvent(new Event('nokey-settings'))")
    }

    func lock(_ why: LockPolicy.Reason) {
        let wasOpen = vault != nil
        transfer.clear()
        quick.cancel()
        generation += 1
        if NSApp.modalWindow != nil { NSApp.abortModal() }
        vault = nil
        calls = nil
        // An old draft and the test window go with the lock; a draft arriving later waits for unlock.
        if slot.draft != nil || slot.testUntil != nil || slot.testCount != nil {
            slot.clear()
            agentChanged()
        }
        policy.locked()
        schedule()
        if wasOpen || reason == nil { reason = why }
        view?.evaluateJavaScript("window.dispatchEvent(new CustomEvent('nokey-lock', {detail: '\(reason?.rawValue ?? "manual")'}))")
    }

    // Native menu only. Deliberately absent from execute(_:_:), which is the
    // set of requests the unprivileged renderer can make.
    @objc func temporaryCopy() {
        guard !busy, let vault, let rows = try? vault.list().filter(\.stored), !rows.isEmpty else {
            let alert = NSAlert()
            alert.messageText = "请先解锁密钥库并添加密钥"
            alert.informativeText = "演示里没有真实密钥。只保存了连接信息的服务器条目也没有可复制的值。"
            _ = Prompts.run(alert)
            return
        }
        busy = true
        let stamp = generation
        let alert = Prompts.alert(
            "临时复制真实密钥？",
            details: "只粘贴到可信的工具里，不要粘贴到聊天。复制后，本机其他程序和剪贴板管理器可能读取或保留它。15 秒后会尝试清除这次复制的内容。",
            action: "验证身份并复制", destructive: true)
        let picker = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 340, height: 30), pullsDown: false)
        picker.addItems(withTitles: rows.map(\.handle))
        alert.accessoryView = picker
        guard Prompts.run(alert) == .alertFirstButtonReturn, stamp == generation,
            let raw = picker.titleOfSelectedItem, let handle = try? Handle(raw)
        else {
            busy = false
            return
        }
        Task { @MainActor in
            defer { busy = false }
            do {
                try await authenticating { try await vault.copyForHuman(handle, lease: transfer) }
                guard stamp == generation else {
                    transfer.clear()
                    return
                }
                _ = try? await view?.evaluateJavaScript("window.dispatchEvent(new Event('nokey-transferred'))")
            } catch {
                _ = try? await view?.evaluateJavaScript(
                    "window.dispatchEvent(new Event('nokey-transfer-cancelled'))")
            }
        }
    }

    func userContentController(
        _ userContentController: WKUserContentController,
        didReceive message: WKScriptMessage,
        replyHandler: @escaping (Any?, String?) -> Void
    ) {
        guard message.frameInfo.isMainFrame, message.webView === view,
            let request = message.body as? [String: Any], let operation = request["op"] as? String
        else {
            replyHandler(["error": NokeyError.denied.rawValue], nil)
            return
        }
        if operation == "lock" {
            lock(.manual)
            replyHandler(["locked": true], nil)
            return
        }
        guard !busy else {
            replyHandler(["error": NokeyError.busy.rawValue], nil)
            return
        }
        busy = true
        Task { @MainActor in
            defer { busy = false }
            do {
                let reply = try await execute(operation, request)
                replyHandler(reply, nil)
            } catch {
                let code = error as? NokeyError ?? .storage
                if [.conflict, .damaged, .storage].contains(code), vault != nil { lock(.storage) }
                replyHandler(["error": code.rawValue], nil)
            }
        }
    }

    private static let themes = ["system", "light", "dark"]
    private static let sorts = ["custom", "recent", "human", "business", "checks", "name"]

    private func prefs() -> [String: Any] {
        let store = UserDefaults.standard
        let theme = store.string(forKey: "theme").flatMap { Self.themes.contains($0) ? $0 : nil } ?? "system"
        let sort = store.string(forKey: "sort").flatMap { Self.sorts.contains($0) ? $0 : nil } ?? "custom"
        return ["theme": theme, "sort": sort, "idle": Int(policy.idle), "away": Int(policy.away)]
    }

    private func state() throws -> [String: Any] {
        [
            "locked": vault == nil, "exists": Vault.exists(),
            "rows": try JSONValue.object(vault?.list() ?? []),
            "binary": Bundle.main.executableURL?.path ?? "",
            "prefs": prefs(),
            "touchid": quick.status().rawValue,
            "reason": reason?.rawValue ?? NSNull(),
            "calls": vault == nil ? NSNull() : (try calls.map { try JSONValue.object($0) } ?? NSNull()),
            "agent": agentState(),
        ]
    }

    private func server(_ params: [String: Any]) throws -> Server {
        guard let s = params["server"] as? [String: Any], let host = s["host"] as? String,
            let user = s["user"] as? String
        else { throw NokeyError.invalidServer }
        let port = (s["port"] as? NSNumber)?.intValue ?? 22
        func optional(_ key: String) -> String? {
            (s[key] as? String).flatMap { $0.isEmpty ? nil : $0 }
        }
        return try Server(host: host, port: port, user: user, identity: optional("identity"), jump: optional("jump"))
    }

    private func execute(_ op: String, _ params: [String: Any]) async throws -> [String: Any] {
        let stamp = generation
        switch op {
        case "state": return try state()
        case "prefs":
            let store = UserDefaults.standard
            if let theme = params["theme"] as? String {
                guard Self.themes.contains(theme) else { throw NokeyError.denied }
                store.set(theme, forKey: "theme")
            }
            if let sort = params["sort"] as? String {
                guard Self.sorts.contains(sort) else { throw NokeyError.denied }
                store.set(sort, forKey: "sort")
            }
            // Lock timing changes only from an unlocked session.
            if (params["idle"] != nil || params["away"] != nil) && vault == nil { throw NokeyError.locked }
            if let idle = (params["idle"] as? NSNumber)?.doubleValue {
                guard LockPolicy.idleChoices.contains(idle) else { throw NokeyError.denied }
                store.set(idle, forKey: "idle")
                policy.idle = idle
            }
            if let away = (params["away"] as? NSNumber)?.doubleValue {
                guard LockPolicy.awayChoices.contains(away) else { throw NokeyError.denied }
                store.set(away, forKey: "away")
                policy.away = away
            }
            schedule()
            return ["prefs": prefs()]
        case "unlock":
            guard vault == nil else { throw NokeyError.conflict }
            let next: Vault
            if params["method"] as? String == "touchid" {
                // Only when this Mac's binding is usable. Cancelling leaves the lock screen as it was.
                guard quick.status() == .on else { throw NokeyError.touchIDInvalid }
                let q = quick
                let ticket = q.ticket()
                next = try await authenticating {
                    try await Task.detached(priority: .userInitiated) { try q.unlock(reason: "解锁 nokey", ticket: ticket) }.value
                }
            } else {
                next = try Prompts.openVault(create: !Vault.exists())
            }
            guard generation == stamp else { throw NokeyError.locked }
            vault = next
            reason = nil
            perform(policy.unlock(at: clock()))
            if !NSApp.isActive { resigned() }
            return try state()
        case "browse":
            if let raw = params["provider"] as? String, raw.hasPrefix("kv://custom/") {
                guard let vault, params["item"] as? String == "docs",
                    let bookmark = try vault.list().first(where: { $0.handle == raw })?.bookmark,
                    let url = URL(string: bookmark.docs)
                else { throw NokeyError.unsupported }
                try Prompts.authorize("打开自定义文档？", details: bookmark.docs + "\n仅打开网页，不附带密钥。", action: "打开")
                guard generation == stamp, NSWorkspace.shared.open(url) else { throw NokeyError.cancelled }
                return [:]
            }
            guard let id = params["provider"] as? String, let p = Provider.named(id),
                let item = params["item"] as? String,
                let dest = ["docs": p.docs, "console": p.console ?? p.docs, "keys": p.keys ?? p.console ?? p.docs][item],
                !dest.isEmpty, let url = URL(string: dest), url.scheme == "https", NSWorkspace.shared.open(url)
            else { throw NokeyError.unsupported }
            return [:]
        case "agent-test":
            // The user's own test of the agent setup: the next draft only shows its item count.
            if params["on"] as? Bool == true { slot.arm(at: clock()) } else { slot.disarm() }
            agentChanged()
            return try state()
        case "agent-drop":
            // Rejecting needs no unlock and says nothing back to the agent.
            slot.drop(params["id"] as? String)
            agentChanged()
            return try state()
        case "copy":
            guard let text = params["text"] as? String, text.utf8.count < 4096 else { throw NokeyError.denied }
            let clipboard = NSPasteboard.general
            clipboard.clearContents()
            guard clipboard.setString(text, forType: .string) else { throw NokeyError.storage }
            // Count a manual copy only after the pasteboard accepted it, and only
            // for text that is the reference itself or a card that names it.
            guard let vault, let kind = params["kind"] as? String, let raw = params["handle"] as? String,
                let handle = try? Handle(raw), try vault.list().contains(where: { $0.handle == raw }),
                kind == "ref" ? text == raw : (kind == "card" && text.contains(raw))
            else { return [:] }
            var reply = try state()
            do { try vault.record(handle, .human) } catch { reply["counted"] = false }
            reply["rows"] = try JSONValue.object(vault.list())
            return reply
        default: break
        }
        guard let vault else { throw NokeyError.locked }
        switch op {
        case "calls-import":
            // The user picks the file. nokey runs no command and never looks for OMP data itself.
            // Snapshot problems never lock the vault and never drop the previous snapshot.
            let url = try Prompts.ompSnapshot()
            guard generation == stamp else { throw NokeyError.locked }
            let next = try OMPSnapshot.read(url)
            guard generation == stamp else { throw NokeyError.locked }
            calls = next
            return try state()
        case "touchid-enable":
            let pass = try Prompts.confirmPassphrase()
            guard generation == stamp else { throw NokeyError.locked }
            guard vault.confirms(pass) else { throw NokeyError.invalidPassword }
            // Prepared and proved in the background; written here only if nothing locked meanwhile.
            let q = quick
            let ticket = q.ticket()
            let prepared = try await authenticating {
                try await Task.detached(priority: .userInitiated) {
                    try q.prepare(vault, reason: "开启 Touch ID 解锁 nokey", ticket: ticket)
                }.value
            }
            guard generation == stamp, self.vault === vault else { throw NokeyError.locked }
            try q.save(prepared)
            return try state()
        case "touchid-disable":
            try Prompts.authorize(
                "关闭 Touch ID 解锁？",
                details: "将删除这台 Mac 上的 Touch ID 解锁绑定。密钥库口令不受影响，之后用口令解锁。旧备份里若有绑定文件，不会因此失效。",
                action: "关闭", destructive: true)
            guard generation == stamp else { throw NokeyError.locked }
            try quick.disable()
            return try state()
        case "calls-clear":
            calls = nil
            return try state()
        case "agent-draft":
            // Content reaches the page only unlocked, and only after the stored-secret check.
            slot.expire(at: clock())
            guard let draft = slot.draft else { throw NokeyError.expired }
            do {
                try vault.screen(draft.projects)
            } catch {
                // The draft goes either way. A stored secret reports invalidServer; a conflict, a
                // damaged file or an IO failure keeps its own code, so the usual lock still follows.
                slot.drop(draft.id)
                agentChanged()
                throw error
            }
            var reply = try state()
            reply["draft"] = [
                "id": draft.id, "projects": draft.projects.map(\.plain),
                "left": max(1, Int((draft.expires - clock()).rounded(.up))),
            ] as [String: Any]
            return reply
        case "order":
            guard let handles = params["handles"] as? [String], handles.count <= 2000 else { throw NokeyError.denied }
            try vault.setOrder(handles)
            return try state()
        case "clear-usage":
            try Prompts.authorize(
                "清除统计？", details: params["handle"] == nil ? "清除所有条目的复制、检查和手动记录。密钥和顺序不变。" : "只清除这一条的复制、检查和手动记录。",
                action: "清除", destructive: true)
            guard generation == stamp else { throw NokeyError.locked }
            try vault.clearUsage((params["handle"] as? String).map(Handle.init))
            return try state()
        default: break
        }
        guard let raw = params["handle"] as? String else { throw NokeyError.invalidHandle }
        let handle = try Handle(raw)
        switch op {
        case "add", "replace":
            var bookmark: Bookmark?
            var host: Server?
            if handle.provider.id == "custom" && op == "add" {
                guard let b = params["bookmark"] as? [String: String], let docs = b["docs"], let base = b["base"],
                    let variable = b["env"]
                else { throw NokeyError.invalidBookmark }
                bookmark = try Bookmark(docs: docs, base: base, env: variable)
            }
            if handle.provider.kind == .server {
                // A new SSH record may bring its first project name; checked before any prompt.
                var first: [Project]?
                if op == "add" {
                    host = try server(params)
                    if params["projects"] != nil { first = try Project.list(from: params["projects"]) }
                }
                let secret = try Prompts.serverSecret(handle, server: host, replace: op == "replace")
                guard generation == stamp else { throw NokeyError.locked }
                try vault.save(handle, secret: secret, replacing: op == "replace", server: host, projects: first)
            } else {
                let (secret, ident) = try Prompts.credential(handle, replace: op == "replace")
                guard generation == stamp else { throw NokeyError.locked }
                try vault.save(handle, secret: secret, replacing: op == "replace", bookmark: bookmark, ident: ident)
            }
        case "remove":
            try Prompts.authorize(
                "从本机移除 \(raw)？",
                details: handle.provider.kind == .server
                    ? "只移除这台 Mac 上的连接信息、凭据、运行项目记录和统计，服务器不受影响。"
                    : "只移除这台 Mac 上保存的密钥和统计，不会撤销服务商处的密钥。",
                action: "移除", destructive: true)
            guard generation == stamp else { throw NokeyError.locked }
            try vault.remove(handle)
        case "permit":
            guard let allowed = params["allowed"] as? Bool, let endpoint = handle.provider.endpoint else {
                throw NokeyError.unsupported
            }
            if allowed {
                try Prompts.authorize(
                    "允许 Agent 查询？", details: "\(raw)\nAgent 只能发起这一个只读请求：GET \(endpoint)\n每次执行前都要你在本机输入密钥库口令批准。公开资料不需要这个许可。", action: "允许")
            }
            guard generation == stamp else { throw NokeyError.locked }
            try vault.setAgentAccess(handle, allowed: allowed)
        case "agent-save":
            // The user's reviewed choice. The draft must still be the one shown, and unexpired.
            guard let id = params["id"] as? String, let draft = slot.valid(id, at: clock()) else {
                throw NokeyError.expired
            }
            try vault.applyAgentDraft(handle, draft: draft.projects, result: try Project.list(from: params["projects"]))
            guard generation == stamp else { throw NokeyError.locked }
            slot.drop(id)
            agentChanged()
        case "projects":
            // Only what the user recorded about this SSH host. No prompt, no network, no other field.
            try vault.setProjects(handle, try Project.list(from: params["projects"]))
        case "business":
            guard let count = (params["count"] as? NSNumber)?.intValue else { throw NokeyError.invalidCount }
            try vault.setBusinessCalls(handle, count: count)
        case "probe":
            let (receipt, counted) = try await ProbeClient.checkCounting(
                handle, in: vault, quota: handle.provider.supportsQuota)
            guard generation == stamp else { throw NokeyError.locked }
            var reply = try state()
            reply["receipt"] = try JSONValue.object(receipt)
            if !counted { reply["counted"] = false }
            return reply
        default: throw NokeyError.denied
        }
        guard generation == stamp else { throw NokeyError.locked }
        return try state()
    }
}
