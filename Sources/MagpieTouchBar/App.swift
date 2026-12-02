import AppKit
import Darwin
import MagpieStatus
import TouchBarBridge

@MainActor
enum MagpieArtwork {
    static func icon(size: CGFloat) -> NSImage {
        let resource = Bundle.main.url(forResource: "MagpieTray", withExtension: "png")
            ?? Bundle.module.url(forResource: "MagpieTray", withExtension: "png")
        guard let resource, let image = NSImage(contentsOf: resource) else {
            preconditionFailure("Bundled Magpie tray icon is missing")
        }
        image.size = NSSize(width: size, height: size)
        // This is Magpie's own transparent menu-bar glyph. AppKit supplies
        // the foreground color for the menu bar and Touch Bar.
        image.isTemplate = true
        return image
    }
}

final class PreviewCanvas: NSView {
    override func draw(_ dirtyRect: NSRect) {
        NSColor(calibratedWhite: 0.075, alpha: 1).setFill()
        dirtyRect.fill()
    }
}

@MainActor
private final class StatusTextField: NSTextField {
    override var intrinsicContentSize: NSSize {
        // The status string must not influence AppKit's allocation of item widths.
        NSSize(width: NSView.noIntrinsicMetric, height: super.intrinsicContentSize.height)
    }
}

@MainActor
final class StatusStrip: NSView {
    let dot = NSView()
    let provider = NSTextField(labelWithString: "MAGPIE")
    let model = NSTextField(labelWithString: "路由会话")
    let status: NSTextField = StatusTextField(labelWithString: "正在连接 Magpie…")
    let counter = NSButton(title: "0/0", target: nil, action: nil)
    let previous = NSButton(title: "", target: nil, action: nil)
    let next = NSButton(title: "", target: nil, action: nil)
    let open = NSButton(title: "M", target: nil, action: nil)
    private let identityArea = NSStackView()
    private let statusArea = NSView()
    private let navigationArea = NSStackView()

    init(controller: AppController, touchBar: Bool) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        layer?.masksToBounds = true
        translatesAutoresizingMaskIntoConstraints = false
        heightAnchor.constraint(equalToConstant: 30).isActive = true

        for button in [open, previous, counter, next] {
            button.bezelStyle = .rounded
            button.isBordered = false
            button.font = .systemFont(ofSize: 13, weight: .medium)
            button.contentTintColor = .white
            button.target = controller
            button.setContentHuggingPriority(.required, for: .horizontal)
            button.setContentCompressionResistancePriority(.required, for: .horizontal)
        }
        open.image = MagpieArtwork.icon(size: 28)
        open.title = ""
        open.imagePosition = .imageOnly
        open.imageScaling = .scaleProportionallyDown
        open.widthAnchor.constraint(equalToConstant: 28).isActive = true
        open.action = #selector(AppController.openMagpie)
        open.toolTip = "打开 Magpie"
        previous.image = NSImage(named: NSImage.touchBarGoBackTemplateName)
        next.image = NSImage(named: NSImage.touchBarGoForwardTemplateName)
        for button in [previous, next] {
            button.isBordered = true
            button.setButtonType(.momentaryPushIn)
            button.imagePosition = .imageOnly
            button.imageScaling = .scaleProportionallyDown
            button.widthAnchor.constraint(equalToConstant: 40).isActive = true
            button.setAccessibilityLabel(button === previous ? "上一个会话" : "下一个会话")
        }
        previous.action = #selector(AppController.previousSession)
        next.action = #selector(AppController.nextSession)
        counter.action = #selector(AppController.followActiveSession)
        counter.toolTip = "点击恢复自动跟随正在回答的会话"
        previous.toolTip = "上一个会话"
        next.toolTip = "下一个会话"
        counter.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        counter.widthAnchor.constraint(equalToConstant: 40).isActive = true

        dot.wantsLayer = true
        dot.layer?.cornerRadius = 3
        dot.widthAnchor.constraint(equalToConstant: 6).isActive = true
        dot.heightAnchor.constraint(equalToConstant: 6).isActive = true
        let identity = NSStackView(views: [provider, model])
        identity.orientation = .vertical
        identity.alignment = .leading
        identity.spacing = 0
        identity.widthAnchor.constraint(equalToConstant: 86).isActive = true
        provider.font = .systemFont(ofSize: 9, weight: .semibold)
        provider.textColor = NSColor(calibratedWhite: 0.58, alpha: 1)
        model.font = .monospacedSystemFont(ofSize: 10, weight: .medium)
        model.textColor = .white
        for label in [provider, model] {
            label.lineBreakMode = .byTruncatingTail
            label.maximumNumberOfLines = 1
            label.widthAnchor.constraint(lessThanOrEqualToConstant: 86).isActive = true
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        }
        status.font = .monospacedDigitSystemFont(ofSize: 15, weight: .medium)
        status.textColor = .white
        status.lineBreakMode = .byTruncatingMiddle
        status.maximumNumberOfLines = 1
        status.alignment = .center
        for view in [open, dot, identity] { identityArea.addArrangedSubview(view) }
        for view in [counter, previous, next] { navigationArea.addArrangedSubview(view) }
        for group in [identityArea, navigationArea] {
            group.orientation = .horizontal
            group.alignment = .centerY
            group.distribution = .fill
            group.spacing = 6
            group.detachesHiddenViews = false
        }
        for view in [identityArea, statusArea, navigationArea, status] {
            view.translatesAutoresizingMaskIntoConstraints = false
        }
        // AppKit gives the freely expanding item the width left by both controls.
        statusArea.setContentHuggingPriority(NSLayoutConstraint.Priority(1), for: .horizontal)
        statusArea.addSubview(status)
        NSLayoutConstraint.activate([
            identityArea.widthAnchor.constraint(equalToConstant: 132),
            identityArea.heightAnchor.constraint(equalToConstant: 30),
            navigationArea.widthAnchor.constraint(equalToConstant: 132),
            navigationArea.heightAnchor.constraint(equalToConstant: 30),
            statusArea.heightAnchor.constraint(equalToConstant: 30),
            status.leadingAnchor.constraint(equalTo: statusArea.leadingAnchor),
            status.trailingAnchor.constraint(equalTo: statusArea.trailingAnchor),
            status.centerYAnchor.constraint(equalTo: statusArea.centerYAnchor)
        ])
        if touchBar {
            statusArea.widthAnchor.constraint(greaterThanOrEqualToConstant: 120).isActive = true
        } else {
            for area in [identityArea, statusArea, navigationArea] { addSubview(area) }
            NSLayoutConstraint.activate([
                identityArea.leadingAnchor.constraint(equalTo: leadingAnchor),
                identityArea.centerYAnchor.constraint(equalTo: centerYAnchor),
                navigationArea.trailingAnchor.constraint(equalTo: trailingAnchor),
                navigationArea.centerYAnchor.constraint(equalTo: centerYAnchor),
                statusArea.leadingAnchor.constraint(equalTo: identityArea.trailingAnchor, constant: 8),
                statusArea.trailingAnchor.constraint(equalTo: navigationArea.leadingAnchor, constant: -8),
                statusArea.centerYAnchor.constraint(equalTo: centerYAnchor)
            ])
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func installItems(on bar: NSTouchBar) {
        let identity = NSCustomTouchBarItem(identifier: .init("com.magpie.touchbar.identity"))
        let status = NSCustomTouchBarItem(identifier: .init("com.magpie.touchbar.status"))
        let navigation = NSCustomTouchBarItem(identifier: .init("com.magpie.touchbar.navigation"))
        identity.view = identityArea
        status.view = statusArea
        navigation.view = navigationArea
        identity.visibilityPriority = .low
        status.visibilityPriority = .high
        navigation.visibilityPriority = .high
        bar.templateItems = [identity, status, navigation]
        bar.defaultItemIdentifiers = [identity.identifier, status.identifier, navigation.identifier]
    }

    func update(route: Route?, now: Date, options: Options, index: Int, count: Int,
                connectionError: String?) {
        counter.title = count > 0 ? "\(index + 1)/\(count)" : "0/0"
        previous.isEnabled = count > 1
        next.isEnabled = count > 1
        let color: NSColor
        if let connectionError {
            status.stringValue = connectionError
            color = .systemOrange
        } else if let route {
            status.stringValue = route.statusLine(now: now)
            if route.canceled == true { color = .systemGray }
            else if route.done && ((route.status ?? 0) >= 400 || !(route.error ?? "").isEmpty) {
                color = .systemRed
            } else if route.quiet(now: now, options: options) { color = .systemYellow }
            else if !route.done { color = .systemGreen }
            else { color = .systemGray }
        } else {
            status.stringValue = "等待会话请求…"
            color = .systemGray
        }
        provider.stringValue = route.map { "\($0.providerLabel) · \($0.agent)" } ?? "MAGPIE"
        model.stringValue = route?.modelLabel ?? "路由会话"
        dot.layer?.backgroundColor = color.cgColor
        status.toolTip = status.stringValue
        model.toolTip = route.map { "\($0.providerLabel) / \($0.modelLabel)" }
    }
}

@MainActor
final class AppController: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let client = GatewayClient()
    private var options: Options
    private var store = TraceStore()
    private var sessions: [Route] = []
    private var followsActiveSession = true
    private var selectedSession: String?
    private var connectionError: String? = "正在连接 Magpie…"
    private var menuItem: NSStatusItem?
    private var followMenuItem: NSMenuItem?
    private var window: NSWindow?
    private var previewStrip: StatusStrip?
    private var nativeStrip: StatusStrip?
    private var details: NSTextField?
    private let touchBar = NSTouchBar()
    private let tray = NSCustomTouchBarItem(identifier: .init("com.magpie.touchbar.tray"))
    private var timer: Timer?
    private var trayInstalled = false
    private var autoShown = false
    private var lockFD: Int32 = -1
    private let managed: Bool
    private let demo: Bool
    private let snapshot: String?
    private let previewContentWidth: CGFloat
    private var lastHeartbeat = Date()
    private lazy var instanceControl = InstanceControl { [weak self] request in
        guard let self else { return ["ok": false] }
        self.showPreview()
        if let path = request["snapshot"] as? String { self.saveSnapshot(path: path) }
        return ["ok": true, "pid": getpid(), "previewVisible": self.window?.isVisible == true]
    }

    init(options: Options, managed: Bool, demo: Bool, snapshot: String?, previewContentWidth: CGFloat = 685) {
        self.options = options
        self.managed = managed
        self.demo = demo
        self.snapshot = snapshot
        self.previewContentWidth = previewContentWidth
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        // Demos/snapshots are isolated and never claim the real Touch Bar.
        if !demo {
            let lockURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("magpie-touchbar-\(getuid()).lock")
            lockFD = Darwin.open(lockURL.path, O_CREAT | O_RDWR | O_NOFOLLOW | O_CLOEXEC, S_IRUSR | S_IWUSR)
            guard lockFD >= 0 else { Darwin.exit(1) }
            if flock(lockFD, LOCK_EX | LOCK_NB) != 0 {
                if !managed, options.preview == true,
                   InstanceControl.openExistingPreview(snapshot: snapshot) {
                    print("已打开正在运行的 Magpie Touch Bar 预览。")
                    Darwin.exit(0)
                }
                Darwin.exit(73)
            }
            instanceControl.start()
        }
        setupMenu()
        setupTouchBar()
        if managed { watchHost() }
        if demo {
            loadDemo()
        } else {
            client.onTrace = { [weak self] trace, changed in
                guard let self else { return }
                if changed { self.store.reset() }
                self.store.apply(trace)
                self.connectionError = nil
                self.refresh()
                if !self.autoShown, self.options.autoShow != false,
                   self.sessions.contains(where: { !$0.done }), MPTBHasHardware() {
                    self.autoShown = true
                    self.showTouchBar()
                }
            }
            client.onError = { [weak self] message in
                self?.connectionError = message
                self?.refresh()
            }
            client.start(options: options)
        }
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                if self.managed && Date().timeIntervalSince(self.lastHeartbeat) > 10 {
                    NSApp.terminate(nil)
                    return
                }
                self.refresh()
            }
        }
        if demo || options.preview == true || !MPTBHasHardware() { showPreview() }
        if let snapshot {
            showPreview()
            // Render the actual AppKit preview instead of a separate mockup.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                self?.saveSnapshot(path: snapshot)
                NSApp.terminate(nil)
            }
        }
    }

    private func setupMenu() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.image = MagpieArtwork.icon(size: 18)
        let menu = NSMenu()
        for (title, action) in [
            ("显示 Touch Bar", #selector(showTouchBar)),
            ("收起 Touch Bar", #selector(hideTouchBar)),
            ("显示状态预览", #selector(showPreview)),
            ("跟随正在回答的会话", #selector(toggleFollowActiveSession)),
            ("打开 Magpie", #selector(openMagpie)),
            ("退出", #selector(quit))
        ] {
            let entry = NSMenuItem(title: title, action: action, keyEquivalent: "")
            entry.target = self
            if action == #selector(toggleFollowActiveSession) {
                entry.state = followsActiveSession ? .on : .off
                followMenuItem = entry
            }
            menu.addItem(entry)
        }
        item.menu = menu
        menuItem = item
    }

    private func setupTouchBar() {
        let strip = StatusStrip(controller: self, touchBar: true)
        nativeStrip = strip
        strip.installItems(on: touchBar)
        if !demo {
            let button = NSButton(image: MagpieArtwork.icon(size: 28),
                                  target: self, action: #selector(showTouchBar))
            button.bezelStyle = .rounded
            button.contentTintColor = .white
            tray.view = button
            trayInstalled = MPTBInstallControlStripItem(tray)
        }
    }

    @objc func showTouchBar() {
        if demo || !MPTBPresent(touchBar, tray.identifier.rawValue) { showPreview() }
    }

    @objc func hideTouchBar() {
        MPTBDismiss(touchBar)
        // Explicitly closing the bar must not reopen it on the next update.
        autoShown = true
    }

    @objc func showPreview() {
        if let window {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        let windowWidth = previewContentWidth + 40
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: windowWidth, height: 164),
                              styleMask: [.titled, .closable, .miniaturizable],
                              backing: .buffered, defer: false)
        window.title = demo ? "Magpie Touch Bar · 演示" : "Magpie Touch Bar · 实时状态"
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = NSColor(calibratedWhite: 0.075, alpha: 1)
        window.touchBar = touchBar
        window.contentView = PreviewCanvas(frame: NSRect(x: 0, y: 0, width: windowWidth, height: 164))
        let content = window.contentView!
        let title = NSTextField(labelWithString: "MAGPIE  /  TOUCH BAR")
        title.font = .monospacedSystemFont(ofSize: 10, weight: .semibold)
        title.textColor = NSColor(calibratedWhite: 0.48, alpha: 1)
        let strip = StatusStrip(controller: self, touchBar: false)
        strip.layer?.cornerRadius = 8
        let detail = NSTextField(labelWithString: "")
        detail.font = .systemFont(ofSize: 11)
        detail.textColor = .secondaryLabelColor
        detail.lineBreakMode = .byTruncatingTail
        for view in [title, strip, detail] {
            view.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(view)
        }
        NSLayoutConstraint.activate([
            title.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            title.topAnchor.constraint(equalTo: content.topAnchor, constant: 20),
            strip.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            strip.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            strip.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 18),
            detail.leadingAnchor.constraint(equalTo: strip.leadingAnchor),
            detail.trailingAnchor.constraint(equalTo: strip.trailingAnchor),
            detail.topAnchor.constraint(equalTo: strip.bottomAnchor, constant: 18)
        ])
        previewStrip = strip
        details = detail
        self.window = window
        refresh()
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func refresh() {
        let now = Date().addingTimeInterval(store.clockOffset)
        let pinnedSession = followsActiveSession ? nil : selectedSession
        sessions = store.sessions(options: options, now: now, pinnedSession: pinnedSession)
        let pinnedIndex = pinnedSession.flatMap { key in
            sessions.firstIndex { $0.sessionKey == key }
        }
        let index = pinnedIndex ?? 0
        let route = sessions.indices.contains(index) ? sessions[index] : nil
        selectedSession = followsActiveSession ? nil : route?.sessionKey
        followMenuItem?.state = followsActiveSession ? .on : .off
        for strip in [nativeStrip, previewStrip].compactMap({ $0 }) {
            strip.update(route: route, now: now, options: options, index: index,
                         count: sessions.count, connectionError: connectionError)
        }
        let active = sessions.filter { !$0.done }.count
        menuItem?.button?.title = active > 0 ? " \(active)" : ""
        menuItem?.button?.toolTip = route?.statusLine(now: now) ?? connectionError ?? "等待会话请求"
        let mode = demo ? "演示数据" : (connectionError == nil ? "已连接本机 Magpie" : "连接中")
        details?.stringValue = "\(mode)  ·  \(active) 个会话正在请求  ·  箭头按钮切换会话，点击计数恢复自动跟随"
            + (route?.quiet(now: now, options: options) == true ? "  ·  暂未收到新内容" : "")
    }

    @objc func previousSession() { selectSession(delta: -1) }
    @objc func nextSession() { selectSession(delta: 1) }
    private func selectSession(delta: Int) {
        guard !sessions.isEmpty else { return }
        let current = selectedSession.flatMap { key in sessions.firstIndex { $0.sessionKey == key } } ?? 0
        let index = (current + delta + sessions.count) % sessions.count
        followsActiveSession = false
        selectedSession = sessions[index].sessionKey
        refresh()
    }

    @objc private func toggleFollowActiveSession() {
        followsActiveSession.toggle()
        refresh()
    }

    @objc func followActiveSession() {
        followsActiveSession = true
        refresh()
    }

    @objc func openMagpie() {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.yetone.magpie") else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }

    @objc func quit() { NSApp.terminate(nil) }

    private func watchHost() {
        // The parent owns this pipe. EOF handles host off/reload/crash without
        // finding or signaling unrelated processes; a watchdog handles stalls.
        DispatchQueue.global(qos: .utility).async { [weak self] in
            while let line = readLine() {
                guard let data = line.data(using: .utf8),
                      let message = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
                let config = message["options"].flatMap {
                    try? JSONSerialization.data(withJSONObject: $0)
                }.flatMap { try? JSONDecoder().decode(Options.self, from: $0) }
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    self.lastHeartbeat = Date()
                    if let config {
                        self.options = config
                        self.client.start(options: config)
                        if config.preview == true { self.showPreview() }
                        self.refresh()
                    }
                }
            }
            DispatchQueue.main.async { NSApp.terminate(nil) }
        }
    }

    private func loadDemo() {
        let now = Date()
        let iso = ISO8601DateFormatter().string(from: now)
        let rows: [[String: Any]] = [
            ["id": 3, "seq": 3, "time": iso, "agent": "codex", "provider": "botcf",
             "model": "botcf/gpt-6.2-sol", "done": false, "session": "demo-answer",
             "bytes": 373453, "estTok": 2700, "contentAt": Int64(now.timeIntervalSince1970 * 1000) - 1000],
            ["id": 2, "seq": 2, "time": iso, "agent": "claude", "provider": "anthropic",
             "model": "anthropic/claude-sonnet-4-6", "done": false, "session": "demo-wait",
             "tries": [["id": "demo-account", "done": false]]],
            ["id": 1, "seq": 1, "time": iso, "agent": "codex", "provider": "botcf",
             "model": "botcf/gpt-6.2-sol", "done": true, "session": "demo-complete", "status": 200, "out": 4800]
        ]
        let object: [String: Any] = ["object": "trace", "seq": 3, "pid": 1, "now": iso,
                                     "routes": rows, "ids": [1, 2, 3]]
        if let data = try? JSONSerialization.data(withJSONObject: object),
           let trace = try? Trace.decode(data) { store.apply(trace) }
        connectionError = nil
        refresh()
    }

    private func saveSnapshot(path: String) {
        guard let view = window?.contentView else { return }
        view.layoutSubtreeIfNeeded()
        guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        if let png = bitmap.representation(using: .png, properties: [:]) {
            try? png.write(to: URL(fileURLWithPath: path))
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        client.stop()
        timer?.invalidate()
        if !demo {
            instanceControl.stop()
            MPTBDismiss(touchBar)
            if trayInstalled { MPTBRemoveControlStripItem(tray) }
        }
        if lockFD >= 0 { Darwin.close(lockFD) }
    }
}
