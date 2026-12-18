import AppKit
import NokeyCore

/// Secrets enter exclusively through secure native fields. No callback or
/// script message returns their contents to the WebKit renderer.
@MainActor
enum Prompts {
    static func run(_ alert: NSAlert) -> NSApplication.ModalResponse {
        alert.runModal()
    }

    static func run(_ panel: NSSavePanel) -> NSApplication.ModalResponse {
        panel.runModal()
    }

    /// Asked again before turning on Touch ID; compared with the open session, never stored.
    static func confirmPassphrase() throws -> String {
        try ask(
            "开启 Touch ID 解锁", details: "请再输入一次密钥库口令。口令只用于确认，不会保存；开启后仍可随时改用口令解锁。",
            action: "继续", placeholder: "密钥库口令")
    }
    static func alert(_ title: String, details: String, action: String, destructive: Bool = false) -> NSAlert {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = details
        alert.alertStyle = destructive ? .warning : .informational
        let proceed = alert.addButton(withTitle: action)
        let cancel = alert.addButton(withTitle: "取消")
        cancel.keyEquivalent = "\u{1b}"
        if destructive {
            proceed.hasDestructiveAction = true
            proceed.keyEquivalent = ""
            cancel.keyEquivalent = "\r"
        }
        return alert
    }

    static func authorize(_ title: String, details: String, action: String, destructive: Bool = false) throws {
        let prompt = alert(title, details: details, action: action, destructive: destructive)
        guard run(prompt) == .alertFirstButtonReturn else { throw NokeyError.cancelled }
    }

    static func ask(
        _ title: String, details: String, action: String, placeholder: String,
        verify: Bool = false, timeout: TimeInterval? = nil
    ) throws -> String {
        let prompt = alert(title, details: details, action: action)
        let holder = NSView(frame: NSRect(x: 0, y: 0, width: 336, height: verify ? 76 : 34))
        func field(_ text: String, y: CGFloat) -> NSSecureTextField {
            let field = NSSecureTextField(frame: NSRect(x: 0, y: y, width: 336, height: 30))
            field.placeholderString = text
            field.font = NSFont.systemFont(ofSize: 15)
            field.bezelStyle = .roundedBezel
            holder.addSubview(field)
            return field
        }
        let first = field(placeholder, y: verify ? 44 : 2)
        let second = verify ? field("再输入一次口令", y: 2) : nil
        if let second { first.nextKeyView = second }
        prompt.accessoryView = holder
        prompt.window.initialFirstResponder = first
        let deadline = timeout.map { Date().addingTimeInterval($0) }
        let cutoff = timeout.map { seconds in
            Timer(timeInterval: seconds, repeats: false) { _ in
                MainActor.assumeIsolated { NSApp.abortModal() }
            }
        }
        if let cutoff { RunLoop.main.add(cutoff, forMode: .modalPanel) }
        defer {
            cutoff?.invalidate()
            first.stringValue = ""
            second?.stringValue = ""
        }
        NSApp.activate(ignoringOtherApps: true)
        guard run(prompt) == .alertFirstButtonReturn, deadline.map({ Date() < $0 }) ?? true else {
            throw NokeyError.cancelled
        }
        if let second, Array(first.stringValue.utf8) != Array(second.stringValue.utf8) {
            throw NokeyError.invalidPassword
        }
        return first.stringValue
    }

    static func openVault(create: Bool) throws -> Vault {
        let text =
            create
            ? "密钥库口令只在本机用于加密。请设置至少 12 个字符、不与其他地方重复的口令，并保存在可信的密码管理器里。忘记后无法恢复。"
            : "输入密钥库口令。5 分钟无操作会自动锁定。"
        let pass = try ask(
            create ? "创建密钥库" : "解锁 nokey", details: text,
            action: create ? "创建" : "解锁", placeholder: "密钥库口令", verify: create)
        return try Vault(password: pass, create: create)
    }

    static func credential(_ handle: Handle, replace: Bool) throws -> (String, String?) {
        let p = handle.provider
        let use = p.supportsQuota ? "查询\(p.title)" : "测试连接"
        let scope = p.endpoint.map { "只在你\(use)或批准 Agent 请求时发送到\nGET \($0)" } ?? "只加密保存在本机，nokey 不会用它联网。"
        let text = "\(handle.raw)\n\(scope)\n请确认这把密钥来自 \(p.name)。保存时不联网。" + (replace ? (p.endpoint == nil ? "\n统计和顺序保留。" : "\n更换后这条的 Agent 查询会关闭，统计和顺序保留。") : "")
        let prompt = alert(
            replace ? "更换 \(p.name) 密钥" : "保存 \(p.name) 密钥", details: text,
            action: replace ? "更换" : "加密保存")
        let height: CGFloat = p.ident == nil ? 34 : 76
        let holder = NSView(frame: NSRect(x: 0, y: 0, width: 336, height: height))
        let secret = NSSecureTextField(frame: NSRect(x: 0, y: 2, width: 336, height: 30))
        secret.placeholderString = "API 密钥"
        secret.font = NSFont.systemFont(ofSize: 15)
        holder.addSubview(secret)
        var ident: NSTextField?
        if let label = p.ident {
            let field = NSTextField(frame: NSRect(x: 0, y: 44, width: 336, height: 30))
            field.placeholderString = "\(label)（可选，不是密钥）"
            field.font = NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)
            holder.addSubview(field)
            field.nextKeyView = secret
            ident = field
        }
        prompt.accessoryView = holder
        prompt.window.initialFirstResponder = ident ?? secret
        defer {
            secret.stringValue = ""
            ident?.stringValue = ""
        }
        NSApp.activate(ignoringOtherApps: true)
        guard run(prompt) == .alertFirstButtonReturn else { throw NokeyError.cancelled }
        let id = ident?.stringValue.trimmingCharacters(in: .whitespaces) ?? ""
        return (secret.stringValue, id.isEmpty ? nil : id)
    }

    /// SSH records may hold connection data only, a password or passphrase,
    /// or a private key read from a file the user picks. nokey never opens
    /// an SSH connection itself.
    static func serverSecret(_ handle: Handle, server: Server?, replace: Bool) throws -> String {
        let target = server.map { "\($0.user)@\($0.host):\($0.port)" } ?? handle.raw
        let prompt = alert(
            replace ? "更换 SSH 凭据" : "保存服务器 \(target)",
            details: "\(handle.raw)\n可以留空，只保存连接信息。SSH 密码或私钥只加密保存在本机，nokey 不会连接服务器。",
            action: replace ? "更换" : "加密保存")
        prompt.addButton(withTitle: "导入私钥文件…")
        let holder = NSView(frame: NSRect(x: 0, y: 0, width: 336, height: 34))
        let field = NSSecureTextField(frame: NSRect(x: 0, y: 2, width: 336, height: 30))
        field.placeholderString = "SSH 密码（可留空）"
        field.font = NSFont.systemFont(ofSize: 15)
        holder.addSubview(field)
        prompt.accessoryView = holder
        prompt.window.initialFirstResponder = field
        defer { field.stringValue = "" }
        NSApp.activate(ignoringOtherApps: true)
        switch run(prompt) {
        case .alertFirstButtonReturn: return field.stringValue
        case .alertThirdButtonReturn:
            let panel = NSOpenPanel()
            panel.message = "选择 SSH 私钥文件。不要选择 .pub 公钥。"
            panel.canChooseDirectories = false
            panel.allowsMultipleSelection = false
            panel.showsHiddenFiles = true
            panel.directoryURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".ssh")
            guard run(panel) == .OK, let url = panel.url, url.pathExtension != "pub" else {
                throw NokeyError.cancelled
            }
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? .max
            guard size <= 16384, let data = try? Data(contentsOf: url), let text = String(data: data, encoding: .utf8)
            else { throw NokeyError.invalidKey }
            return text.trimmingCharacters(in: .whitespacesAndNewlines) + "\n"
        default: throw NokeyError.cancelled
        }
    }

    /// Native picker for an `omp stats --json` file the user exported. Regular
    /// files only; the path is used once to read and is not kept.
    static func ompSnapshot() throws -> URL {
        let panel = NSOpenPanel()
        panel.message = "选择用 omp stats --json 导出的快照。只读取平台 ID 和请求数，不保存路径和文件内容。"
        panel.prompt = "导入"
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.resolvesAliases = false
        panel.allowedContentTypes = [.json]
        panel.directoryURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads")
        guard run(panel) == .OK, let url = panel.url else { throw NokeyError.cancelled }
        let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard values?.isRegularFile == true, values?.isSymbolicLink != true, let size = values?.fileSize,
            size > 0, size <= OMPSnapshot.maxBytes
        else { throw NokeyError.invalidSnapshot }
        return url
    }

    static func agentCheck(_ handle: Handle, quota: Bool) async throws -> Receipt {
        guard let endpoint = handle.provider.endpoint, Vault.exists() else { throw NokeyError.denied }
        let goal = quota ? "查询\(handle.provider.title)" : "测试连接"
        let returned = quota ? "\(handle.provider.title)的数值、单位和时间" : "是否通过和时间"
        let text = "\(handle.raw)\nGET \(endpoint)\n批准后只向 Agent 返回\(returned)。只批准你刚发起的请求；这里输入的是密钥库口令，不是 API 密钥。45 秒后自动取消。"
        let password = try ask(
            "Agent 请求\(goal)", details: text, action: "允许本次", placeholder: "密钥库口令", timeout: 45)
        let vault = try Vault(password: password)
        return try await ProbeClient.check(handle, in: vault, agent: true, quota: quota)
    }
}
