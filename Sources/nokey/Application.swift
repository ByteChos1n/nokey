import AppKit
import NokeyCore
import WebKit

@MainActor
final class Application: NSObject, NSApplicationDelegate {
    private let bridge = Bridge()
    private var window: NSWindow?
    private let mcp: Bool
    private var inbox: AgentChannel.Listener?

    init(mcp: Bool) { self.mcp = mcp }

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupMenus()
        if mcp {
            Task { @MainActor in await self.serve() }
            return
        }
        guard let url = Bundle.main.url(forResource: "nokey", withExtension: "html"),
            let html = try? String(contentsOf: url, encoding: .utf8)
        else {
            FileHandle.standardError.write(Data("Build the .app first with ./tools/build.sh\n".utf8))
            NSApp.terminate(nil)
            return
        }
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        config.userContentController.addScriptMessageHandler(bridge, contentWorld: .page, name: "nokey")
        let view = WKWebView(frame: .zero, configuration: config)
        bridge.view = view
        view.navigationDelegate = bridge
        view.allowsBackForwardNavigationGestures = false
        let display = NSScreen.main?.visibleFrame.size ?? NSSize(width: 1280, height: 800)
        let rect = NSRect(x: 0, y: 0, width: min(1240, display.width - 36), height: min(820, display.height - 56))
        let frame = NSWindow(
            contentRect: rect, styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered, defer: false)
        frame.contentMinSize = NSSize(width: 710, height: 540)
        frame.title = "nokey"
        frame.isReleasedWhenClosed = false
        // The page sits under a native cover that hides it whenever nokey is not in front.
        let container = NSView(frame: rect)
        view.frame = container.bounds
        view.autoresizingMask = [.width, .height]
        container.addSubview(view)
        let shade = Cover(frame: container.bounds)
        shade.retry = { [weak bridge] in bridge?.uncover() }
        shade.autoresizingMask = [.width, .height]
        shade.isHidden = true
        container.addSubview(shade)
        frame.contentView = container
        frame.center()
        window = frame
        bridge.cover = { show in
            shade.isHidden = !show
            if show { shade.window?.displayIfNeeded() }  // drawn before any Dock or switcher snapshot
        }
        view.loadHTMLString(html, baseURL: nil)
        // Agent drafts arrive over a private local socket; nothing else is accepted on it.
        inbox = AgentChannel.Listener { [weak bridge] projects in bridge?.receive(projects) ?? false }
        bridge.listening = inbox != nil
        frame.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        let workspace = NSWorkspace.shared.notificationCenter
        let system = DistributedNotificationCenter.default()
        let local = NotificationCenter.default
        let hard: [(NotificationCenter, Notification.Name, LockPolicy.Reason, Any?)] = [
            (workspace, NSWorkspace.willSleepNotification, .sleep, nil),
            (workspace, NSWorkspace.screensDidSleepNotification, .screen, nil),
            (workspace, NSWorkspace.sessionDidResignActiveNotification, .session, nil),
            (system, Notification.Name("com.apple.screenIsLocked"), .screen, nil),
            (system, Notification.Name("com.apple.screensaver.didstart"), .screen, nil),
            (local, NSApplication.willHideNotification, .hidden, nil),
            (local, NSWindow.willMiniaturizeNotification, .minimized, frame),
        ]
        for (center, name, why, object) in hard {
            center.addObserver(forName: name, object: object, queue: .main) { [weak bridge] _ in
                MainActor.assumeIsolated { bridge?.hard(why) }
            }
        }
        local.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) {
            [weak bridge] _ in MainActor.assumeIsolated { bridge?.resigned() }
        }
        // Coming back, also without an app switch (unhide, restore from the Dock, wake, screen
        // unlocked): deadlines are checked first, then the cover goes once the page is safe.
        let returns: [(NotificationCenter, Notification.Name, Any?)] = [
            (local, NSApplication.didBecomeActiveNotification, nil),
            (local, NSApplication.didUnhideNotification, nil),
            (local, NSWindow.didDeminiaturizeNotification, frame),
            (workspace, NSWorkspace.screensDidWakeNotification, nil),
            (workspace, NSWorkspace.sessionDidBecomeActiveNotification, nil),
            (system, Notification.Name("com.apple.screenIsUnlocked"), nil),
        ]
        for (center, name, object) in returns {
            center.addObserver(forName: name, object: object, queue: .main) { [weak bridge] _ in
                MainActor.assumeIsolated { if NSApp.isActive { bridge?.activated() } }
            }
        }
        NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .keyDown, .scrollWheel]) {
            [weak self] event in
            self?.bridge.activity()
            return event
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { !mcp }
    func applicationWillTerminate(_ notification: Notification) {
        guard !mcp else { return }
        inbox?.stop()
        bridge.lock(.quit)
    }

    private func setupMenus() {
        let menu = NSMenu()
        NSApp.mainMenu = menu
        let app = NSMenu()
        menu.addItem(withTitle: "nokey", action: nil, keyEquivalent: "").submenu = app
        if !mcp {
            let me = app.addItem(withTitle: "个人与安全…", action: #selector(Bridge.openSettings), keyEquivalent: ",")
            me.target = bridge
            let lock = app.addItem(withTitle: "锁定密钥库", action: #selector(Bridge.lock as (Bridge) -> () -> Void), keyEquivalent: "l")
            lock.target = bridge
            app.addItem(.separator())
            // Standard hide (⌘H) and hide others: hiding locks through willHideNotification.
            app.addItem(withTitle: "隐藏 nokey", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
            let others = app.addItem(
                withTitle: "隐藏其他", action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
            others.keyEquivalentModifierMask = [.command, .option]
            app.addItem(.separator())
        }
        app.addItem(withTitle: "退出 nokey", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        if !mcp {
            let keys = NSMenu(title: "密钥")
            menu.addItem(withTitle: "密钥", action: nil, keyEquivalent: "").submenu = keys
            let transfer = keys.addItem(
                withTitle: "临时复制真实密钥…", action: #selector(Bridge.temporaryCopy), keyEquivalent: "")
            transfer.target = bridge
        }
        let edit = NSMenu(title: "编辑")
        menu.addItem(withTitle: "编辑", action: nil, keyEquivalent: "").submenu = edit
        for (title, action, key) in [
            ("撤销", "undo:", "z"), ("剪切", "cut:", "x"), ("拷贝", "copy:", "c"),
            ("粘贴", "paste:", "v"), ("全选", "selectAll:", "a"),
        ] {
            edit.addItem(withTitle: title, action: Selector(action), keyEquivalent: key)
        }
        if !mcp {
            let windows = NSMenu(title: "窗口")
            menu.addItem(withTitle: "窗口", action: nil, keyEquivalent: "").submenu = windows
            windows.addItem(withTitle: "关闭窗口", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
            windows.addItem(
                withTitle: "最小化", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
            NSApp.windowsMenu = windows
        }
    }

    private func serve() async {
        let server = MCPServer(
            check: { handle, quota in try await Prompts.agentCheck(handle, quota: quota) },
            propose: { projects in await Task.detached { AgentChannel.send(projects) }.value })
        var line = Data()
        do {
            for try await byte in FileHandle.standardInput.bytes {
                if byte != 10 {
                    if line.count <= MCPServer.limit { line.append(byte) }
                    continue
                }
                if !line.isEmpty, var result = await server.respond(to: line) {
                    result.append(10)
                    try FileHandle.standardOutput.write(contentsOf: result)
                }
                line.removeAll(keepingCapacity: true)
            }
        } catch { /* EOF or disconnected client. Never print raw input. */  }
        NSApp.terminate(nil)
    }
}

/// Opaque cover over the page: shown at once when nokey leaves the front, so the Dock, Mission
/// Control, the app switcher and a passer-by never see keys, aliases or counts.
private final class Cover: NSView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        let icon = NSImageView(image: NSApp.applicationIconImage ?? NSImage())
        icon.translatesAutoresizingMaskIntoConstraints = false
        let label = NSTextField(labelWithString: "nokey 已遮住内容")
        label.textColor = .secondaryLabelColor
        label.font = .systemFont(ofSize: 13)
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(icon)
        addSubview(label)
        NSLayoutConstraint.activate([
            icon.widthAnchor.constraint(equalToConstant: 64), icon.heightAnchor.constraint(equalToConstant: 64),
            icon.centerXAnchor.constraint(equalTo: centerXAnchor),
            icon.centerYAnchor.constraint(equalTo: centerYAnchor, constant: -16),
            label.centerXAnchor.constraint(equalTo: centerXAnchor),
            label.topAnchor.constraint(equalTo: icon.bottomAnchor, constant: 12),
        ])
    }
    required init?(coder: NSCoder) { nil }
    override func updateLayer() { layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor }
    override var wantsUpdateLayer: Bool { true }
    var retry: () -> Void = {}
    // Swallows clicks so nothing underneath reacts while covered; a click checks again.
    override func hitTest(_ point: NSPoint) -> NSView? { isHidden ? nil : self }
    override func mouseDown(with event: NSEvent) { retry() }
}
