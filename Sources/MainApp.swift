import AppKit
import Carbon
import Foundation

final class LauncherPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

final class ResultRowView: NSView {
    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let subtitleLabel = NSTextField(labelWithString: "")
    private let shortcutLabel = NSTextField(labelWithString: "")

    var isSelected: Bool = false {
        didSet {
            layer?.backgroundColor = isSelected
                ? NSColor.controlAccentColor.withAlphaComponent(0.28).cgColor
                : NSColor.clear.cgColor
        }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 8

        iconView.imageScaling = .scaleProportionallyUpOrDown
        iconView.translatesAutoresizingMaskIntoConstraints = false

        titleLabel.font = .systemFont(ofSize: 15, weight: .medium)
        titleLabel.textColor = .labelColor
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        subtitleLabel.font = .systemFont(ofSize: 11.5)
        subtitleLabel.textColor = .secondaryLabelColor
        subtitleLabel.lineBreakMode = .byTruncatingMiddle
        subtitleLabel.translatesAutoresizingMaskIntoConstraints = false

        shortcutLabel.font = .monospacedSystemFont(ofSize: 11.5, weight: .regular)
        shortcutLabel.textColor = .tertiaryLabelColor
        shortcutLabel.alignment = .right
        shortcutLabel.translatesAutoresizingMaskIntoConstraints = false

        addSubview(iconView)
        addSubview(titleLabel)
        addSubview(subtitleLabel)
        addSubview(shortcutLabel)

        NSLayoutConstraint.activate([
            iconView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 32),
            iconView.heightAnchor.constraint(equalToConstant: 32),

            shortcutLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            shortcutLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            shortcutLabel.widthAnchor.constraint(equalToConstant: 34),

            titleLabel.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 10),
            titleLabel.trailingAnchor.constraint(equalTo: shortcutLabel.leadingAnchor, constant: -8),
            titleLabel.topAnchor.constraint(equalTo: topAnchor, constant: 7),

            subtitleLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            subtitleLabel.trailingAnchor.constraint(equalTo: titleLabel.trailingAnchor),
            subtitleLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 2),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    func configure(item: SearchItem, index: Int, selected: Bool) {
        iconView.image = item.icon
        titleLabel.stringValue = item.title
        subtitleLabel.stringValue = item.subtitle
        shortcutLabel.stringValue = index < 9 ? "⌘\(index + 1)" : ""
        isSelected = selected
    }
}

final class LauncherController: NSObject, NSTextFieldDelegate, NSWindowDelegate {
    private let panel: LauncherPanel
    private let searchField = NSTextField()
    private let listStack = NSStackView()
    private let separator = NSBox()
    private var rowViews: [ResultRowView] = []

    private let engine = SearchEngine()
    private let translator = YoudaoTranslator()
    private var config: AppConfig

    private var currentItems: [SearchItem] = []
    private var appItems: [SearchItem] = []
    private var fileItems: [SearchItem] = []
    private var selectedIndex: Int = 0
    private var debounceWork: DispatchWorkItem?
    private var fileDebounceWork: DispatchWorkItem?
    private var localKeyMonitor: Any?

    private let panelWidth: CGFloat = 640
    private let headerHeight: CGFloat = 56
    private let rowHeight: CGFloat = 50
    private let maxVisibleRows = 8

    init(config: AppConfig) {
        self.config = config
        self.panel = LauncherPanel(
            contentRect: NSRect(x: 0, y: 0, width: 640, height: 56),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        super.init()
        setupUI()
        setupLocalKeyMonitor()
    }

    func updateConfig(_ newConfig: AppConfig) {
        config = newConfig
    }

    func reloadApps() {
        engine.reloadApps()
    }

    private func setupUI() {
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.delegate = self

        let visualEffect = NSVisualEffectView(frame: panel.contentView!.bounds)
        visualEffect.autoresizingMask = [.width, .height]
        visualEffect.material = .hudWindow
        visualEffect.blendingMode = .behindWindow
        visualEffect.state = .active
        visualEffect.wantsLayer = true
        visualEffect.layer?.cornerRadius = 14
        visualEffect.layer?.masksToBounds = true
        visualEffect.layer?.borderWidth = 0.5
        visualEffect.layer?.borderColor = NSColor.separatorColor.cgColor

        searchField.isBordered = false
        searchField.isBezeled = false
        searchField.drawsBackground = false
        searchField.focusRingType = .none
        searchField.font = .systemFont(ofSize: 22, weight: .regular)
        searchField.textColor = .labelColor
        searchField.placeholderString = "搜索应用、文件、Google，或输入 y 翻译…"
        searchField.delegate = self
        searchField.translatesAutoresizingMaskIntoConstraints = false

        separator.boxType = .separator
        separator.translatesAutoresizingMaskIntoConstraints = false
        separator.isHidden = true

        listStack.orientation = .vertical
        listStack.alignment = .leading
        listStack.spacing = 2
        listStack.edgeInsets = NSEdgeInsets(top: 6, left: 8, bottom: 8, right: 8)
        listStack.translatesAutoresizingMaskIntoConstraints = false

        visualEffect.addSubview(searchField)
        visualEffect.addSubview(separator)
        visualEffect.addSubview(listStack)
        panel.contentView = visualEffect

        NSLayoutConstraint.activate([
            searchField.topAnchor.constraint(equalTo: visualEffect.topAnchor, constant: 13),
            searchField.leadingAnchor.constraint(equalTo: visualEffect.leadingAnchor, constant: 18),
            searchField.trailingAnchor.constraint(equalTo: visualEffect.trailingAnchor, constant: -18),
            searchField.heightAnchor.constraint(equalToConstant: 30),

            separator.topAnchor.constraint(equalTo: visualEffect.topAnchor, constant: headerHeight),
            separator.leadingAnchor.constraint(equalTo: visualEffect.leadingAnchor, constant: 12),
            separator.trailingAnchor.constraint(equalTo: visualEffect.trailingAnchor, constant: -12),

            listStack.topAnchor.constraint(equalTo: separator.bottomAnchor),
            listStack.leadingAnchor.constraint(equalTo: visualEffect.leadingAnchor),
            listStack.trailingAnchor.constraint(equalTo: visualEffect.trailingAnchor),
        ])
    }

    private func setupLocalKeyMonitor() {
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.panel.isVisible else { return event }
            let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            if mods == .command, let chars = event.charactersIgnoringModifiers, let num = Int(chars), num >= 1, num <= 9 {
                let idx = num - 1
                if idx < self.currentItems.count {
                    self.selectedIndex = idx
                    self.executeSelected(cmdPressed: false)
                    return nil
                }
            }
            if mods == .control, let chars = event.charactersIgnoringModifiers {
                if chars == "n" {
                    self.moveSelection(delta: 1)
                    return nil
                } else if chars == "p" {
                    self.moveSelection(delta: -1)
                    return nil
                }
            }
            return event
        }
    }

    func show(prefill: String? = nil) {
        if panel.isVisible && prefill == nil {
            hide()
            return
        }

        let initial = prefill ?? ""
        searchField.stringValue = initial
        currentItems = []
        appItems = []
        fileItems = []
        selectedIndex = 0
        updateListUI()

        positionPanel()
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(searchField)

        if !initial.isEmpty {
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                if let editor = self.searchField.currentEditor() {
                    editor.selectedRange = NSRange(location: (initial as NSString).length, length: 0)
                }
            }
            handleQueryChange(initial)
        }
    }

    func hide() {
        debounceWork?.cancel()
        fileDebounceWork?.cancel()
        translator.cancel()
        engine.stopFileSearch()
        panel.orderOut(nil)
    }

    func windowDidResignKey(_ notification: Notification) {
        hide()
    }

    private func positionPanel() {
        let screen = NSScreen.screens.first(where: { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) }) ?? NSScreen.main
        let frame = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let x = frame.midX - panelWidth / 2
        let topY = frame.minY + frame.height * 0.76
        let h = panel.frame.height
        panel.setFrame(NSRect(x: x, y: topY - h, width: panelWidth, height: h), display: true)
    }

    private func resizePanel(rowCount: Int) {
        let visible = min(rowCount, maxVisibleRows)
        let newHeight = visible == 0 ? headerHeight : headerHeight + 1 + 14 + CGFloat(visible) * (rowHeight + 2)
        let topY = panel.frame.maxY
        panel.setFrame(NSRect(x: panel.frame.minX, y: topY - newHeight, width: panelWidth, height: newHeight), display: true)
    }

    func controlTextDidChange(_ obj: Notification) {
        handleQueryChange(searchField.stringValue)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        switch commandSelector {
        case #selector(NSResponder.moveDown(_:)):
            moveSelection(delta: 1)
            return true
        case #selector(NSResponder.moveUp(_:)):
            moveSelection(delta: -1)
            return true
        case #selector(NSResponder.insertNewline(_:)):
            let cmd = NSApp.currentEvent?.modifierFlags.contains(.command) ?? false
            executeSelected(cmdPressed: cmd)
            return true
        case #selector(NSResponder.cancelOperation(_:)):
            hide()
            return true
        default:
            return false
        }
    }

    private func handleQueryChange(_ text: String) {
        debounceWork?.cancel()
        fileDebounceWork?.cancel()
        translator.cancel()
        engine.stopFileSearch()

        let prefix = config.translatePrefix
        if text.lowercased().hasPrefix(prefix.lowercased()) {
            let body = String(text.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            if body.isEmpty {
                currentItems = [SearchItem(
                    title: "有道翻译",
                    subtitle: "请输入要翻译的中文或英文内容",
                    icon: engine.translateIcon,
                    kind: .status
                )]
                selectedIndex = 0
                updateListUI()
                return
            }

            currentItems = [SearchItem(
                title: "正在翻译 “\(body)”…",
                subtitle: "有道智云",
                icon: engine.translateIcon,
                kind: .status
            )]
            selectedIndex = 0
            updateListUI()

            let work = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.translator.translate(body, appKey: self.config.youdaoAppKey, secret: self.config.youdaoSecret) { entries in
                    self.currentItems = entries.map {
                        SearchItem(
                            title: $0.title,
                            subtitle: $0.subtitle,
                            icon: self.engine.translateIcon,
                            kind: .translation(copyText: $0.copyText, speakText: $0.speakText)
                        )
                    }
                    self.selectedIndex = 0
                    self.updateListUI()
                }
            }
            debounceWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.22, execute: work)
            return
        }

        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            appItems = []
            fileItems = []
            currentItems = []
            selectedIndex = 0
            updateListUI()
            return
        }

        // 1. Apps first (instant), 2. Files (async Spotlight), 3. Chrome Google Search last
        appItems = engine.searchApps(query: trimmed, limit: 5)
        fileItems = []
        rebuildCombinedList(query: trimmed)

        let fileWork = DispatchWorkItem { [weak self] in
            guard let self else { return }
            let remaining = max(1, self.maxVisibleRows - self.appItems.count - 1)
            self.engine.searchFiles(query: trimmed, limit: remaining) { files in
                guard self.searchField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines) == trimmed else { return }
                self.fileItems = files
                self.rebuildCombinedList(query: trimmed)
            }
        }
        fileDebounceWork = fileWork
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: fileWork)
    }

    private func rebuildCombinedList(query: String) {
        var combined: [SearchItem] = []
        combined.append(contentsOf: appItems)
        let fileQuota = max(0, maxVisibleRows - combined.count - 1)
        combined.append(contentsOf: fileItems.prefix(fileQuota))
        combined.append(engine.googleSearchItem(for: query))
        currentItems = combined
        selectedIndex = min(selectedIndex, max(0, currentItems.count - 1))
        updateListUI()
    }

    private func moveSelection(delta: Int) {
        guard !currentItems.isEmpty else { return }
        selectedIndex = (selectedIndex + delta + currentItems.count) % currentItems.count
        for (i, row) in rowViews.enumerated() {
            row.isSelected = (i == selectedIndex)
        }
    }

    private func updateListUI() {
        for view in listStack.arrangedSubviews {
            listStack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        rowViews.removeAll()

        let visibleItems = Array(currentItems.prefix(maxVisibleRows))
        separator.isHidden = visibleItems.isEmpty

        for (i, item) in visibleItems.enumerated() {
            let row = ResultRowView()
            row.translatesAutoresizingMaskIntoConstraints = false
            row.configure(item: item, index: i, selected: i == selectedIndex)
            let click = NSClickGestureRecognizer(target: self, action: #selector(rowClicked(_:)))
            row.addGestureRecognizer(click)
            row.tag = i
            listStack.addArrangedSubview(row)
            NSLayoutConstraint.activate([
                row.widthAnchor.constraint(equalToConstant: panelWidth - 16),
                row.heightAnchor.constraint(equalToConstant: rowHeight),
            ])
            rowViews.append(row)
        }

        resizePanel(rowCount: visibleItems.count)
    }

    @objc private func rowClicked(_ gesture: NSClickGestureRecognizer) {
        guard let view = gesture.view else { return }
        selectedIndex = view.tag
        let cmd = NSApp.currentEvent?.modifierFlags.contains(.command) ?? false
        executeSelected(cmdPressed: cmd)
    }

    private func executeSelected(cmdPressed: Bool) {
        guard selectedIndex >= 0, selectedIndex < currentItems.count else { return }
        let item = currentItems[selectedIndex]
        switch item.kind {
        case .app(let url):
            engine.recordAppLaunch(url)
            if cmdPressed {
                NSWorkspace.shared.activateFileViewerSelecting([url])
            } else {
                NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
            }
            hide()
        case .file(let url):
            if cmdPressed {
                NSWorkspace.shared.activateFileViewerSelecting([url])
            } else {
                NSWorkspace.shared.open(url)
            }
            hide()
        case .googleSearch(let query):
            engine.openGoogleInChrome(query)
            hide()
        case .translation(let copyText, let speakText):
            if cmdPressed, !speakText.isEmpty {
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: "/usr/bin/say")
                proc.arguments = [speakText]
                try? proc.run()
            } else if !copyText.isEmpty {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(copyText, forType: .string)
                hide()
            }
        case .status:
            break
        }
    }
}

private extension NSView {
    private static var tagKey: UInt8 = 0
    var tag: Int {
        get { objc_getAssociatedObject(self, &Self.tagKey) as? Int ?? 0 }
        set { objc_setAssociatedObject(self, &Self.tagKey, newValue, .OBJC_ASSOCIATION_RETAIN_NONATOMIC) }
    }
}

enum LaunchAtLoginStore {
    static let label = "me.vancats.quickbar"
    static var plistURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents/\(label).plist")
    }

    static var isEnabled: Bool {
        FileManager.default.fileExists(atPath: plistURL.path)
    }

    // shortcut: manages a user LaunchAgent plist so ad-hoc signed builds work reliably without Developer ID notarization
    static func setEnabled(_ enabled: Bool) {
        let fm = FileManager.default
        if enabled {
            let dir = plistURL.deletingLastPathComponent()
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
            let execPath = Bundle.main.executablePath ?? "/Applications/QuickBar.app/Contents/MacOS/QuickBar"
            let home = NSHomeDirectory()
            let plist: [String: Any] = [
                "Label": label,
                "ProgramArguments": [execPath],
                "RunAtLoad": true,
                "KeepAlive": true,
                "StandardOutPath": "\(home)/Library/Logs/quickbar.log",
                "StandardErrorPath": "\(home)/Library/Logs/quickbar.err.log",
            ]
            if let data = try? PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0) {
                try? data.write(to: plistURL, options: .atomic)
            }
        } else {
            try? fm.removeItem(at: plistURL)
        }
    }
}

func parseHotKeySpec(_ spec: String) -> (UInt32, UInt32) {
    let parts = spec.lowercased().split(separator: "+").map { $0.trimmingCharacters(in: .whitespaces) }
    var mods: UInt32 = 0
    var keyCode: UInt32 = UInt32(kVK_Space)
    for p in parts {
        switch p {
        case "cmd", "command": mods |= UInt32(cmdKey)
        case "opt", "option", "alt": mods |= UInt32(optionKey)
        case "ctrl", "control": mods |= UInt32(controlKey)
        case "shift": mods |= UInt32(shiftKey)
        case "space": keyCode = UInt32(kVK_Space)
        default: break
        }
    }
    return (keyCode, mods)
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private static let showNotification = Notification.Name("me.vancats.quickbar.show")

    private var statusItem: NSStatusItem!
    private var searchMenuItem: NSMenuItem?
    private var translateMenuItem: NSMenuItem?
    private var launchAtLoginMenuItem: NSMenuItem?
    private var controller: LauncherController!
    private var hotKeyRefs: [EventHotKeyRef?] = []
    private var eventHandlerInstalled = false
    private var config = ConfigStore.loadConfig()

    static weak var shared: AppDelegate?

    func applicationDidFinishLaunching(_ notification: Notification) {
        if terminateIfAlreadyRunning() {
            return
        }
        Self.shared = self
        controller = LauncherController(config: config)
        setupMenuBar()
        installHotKeyHandlerIfNeeded()
        registerHotKeys()

        DistributedNotificationCenter.default().addObserver(
            self,
            selector: #selector(handleExternalShow),
            name: Self.showNotification,
            object: nil
        )
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        controller?.show(prefill: nil)
        return false
    }

    private func terminateIfAlreadyRunning() -> Bool {
        let bundleID = Bundle.main.bundleIdentifier ?? "me.vancats.quickbar"
        let selfPID = ProcessInfo.processInfo.processIdentifier
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
            .filter { $0.processIdentifier != selfPID }
        if !others.isEmpty {
            DistributedNotificationCenter.default().post(name: Self.showNotification, object: nil)
            NSApp.terminate(nil)
            return true
        }
        return false
    }

    @objc private func handleExternalShow() {
        DispatchQueue.main.async { [weak self] in
            self?.controller?.show(prefill: nil)
        }
    }

    private func setupMenuBar() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: "QuickBar")
        let menu = NSMenu()

        let searchItem = NSMenuItem(title: "打开搜索 (\(config.mainHotkey))", action: #selector(openSearch), keyEquivalent: "")
        let transItem = NSMenuItem(title: "打开翻译 (\(config.translateHotkey))", action: #selector(openTranslate), keyEquivalent: "")
        searchMenuItem = searchItem
        translateMenuItem = transItem

        menu.addItem(searchItem)
        menu.addItem(transItem)
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "重新扫描应用", action: #selector(rescanApps), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "编辑配置文件", action: #selector(openConfig), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "重载配置", action: #selector(reloadConfigAction), keyEquivalent: "r"))
        menu.addItem(.separator())

        let loginItem = NSMenuItem(title: "开机自动启动", action: #selector(toggleLaunchAtLogin), keyEquivalent: "")
        loginItem.state = LaunchAtLoginStore.isEnabled ? .on : .off
        launchAtLoginMenuItem = loginItem
        menu.addItem(loginItem)

        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "退出 QuickBar", action: #selector(quitApp), keyEquivalent: "q"))
        statusItem.menu = menu
    }

    @objc private func openSearch() {
        controller.show(prefill: nil)
    }

    @objc private func openTranslate() {
        controller.show(prefill: config.translatePrefix)
    }

    @objc private func rescanApps() {
        controller.reloadApps()
    }

    @objc private func openConfig() {
        _ = ConfigStore.loadConfig()
        NSWorkspace.shared.open(ConfigStore.configURL)
    }

    @objc private func reloadConfigAction() {
        config = ConfigStore.loadConfig()
        controller.updateConfig(config)
        searchMenuItem?.title = "打开搜索 (\(config.mainHotkey))"
        translateMenuItem?.title = "打开翻译 (\(config.translateHotkey))"
        unregisterHotKeys()
        registerHotKeys()
    }

    @objc private func toggleLaunchAtLogin() {
        let next = !LaunchAtLoginStore.isEnabled
        LaunchAtLoginStore.setEnabled(next)
        launchAtLoginMenuItem?.state = LaunchAtLoginStore.isEnabled ? .on : .off
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }

    private func installHotKeyHandlerIfNeeded() {
        guard !eventHandlerInstalled else { return }
        eventHandlerInstalled = true
        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, _ -> OSStatus in
                var hotKeyID = EventHotKeyID()
                let err = GetEventParameter(
                    event,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &hotKeyID
                )
                if err == noErr {
                    DispatchQueue.main.async {
                        if hotKeyID.id == 1 {
                            AppDelegate.shared?.openSearch()
                        } else if hotKeyID.id == 2 {
                            AppDelegate.shared?.openTranslate()
                        }
                    }
                }
                return noErr
            },
            1,
            &eventType,
            nil,
            nil
        )
    }

    private func unregisterHotKeys() {
        for ref in hotKeyRefs {
            if let ref {
                UnregisterEventHotKey(ref)
            }
        }
        hotKeyRefs.removeAll()
    }

    private func registerHotKeys() {
        let sig: OSType = 0x51424152 // 'QBAR'
        let mainKey = parseHotKeySpec(config.mainHotkey)
        let transKey = parseHotKeySpec(config.translateHotkey)

        for (id, pair, label) in [(UInt32(1), mainKey, config.mainHotkey), (UInt32(2), transKey, config.translateHotkey)] {
            var ref: EventHotKeyRef?
            let status = RegisterEventHotKey(
                pair.0,
                pair.1,
                EventHotKeyID(signature: sig, id: id),
                GetApplicationEventTarget(),
                0,
                &ref
            )
            if status == noErr {
                hotKeyRefs.append(ref)
                print("Registered hotkey \(id): \(label)")
            } else {
                fputs("Failed to register hotkey \(label): \(status)\n", stderr)
            }
        }
        fflush(stdout)
    }
}

func runSelfTest() {
    let parsedMain = parseHotKeySpec("cmd+space")
    assert(parsedMain.0 == UInt32(kVK_Space) && parsedMain.1 == UInt32(cmdKey), "Expected cmd+space parse")
    let parsedTrans = parseHotKeySpec("opt+cmd+space")
    assert(parsedTrans.0 == UInt32(kVK_Space) && parsedTrans.1 == UInt32(optionKey | cmdKey), "Expected opt+cmd+space parse")
    print("[PASS] Hotkey parser verified")

    let cfg = ConfigStore.loadConfig()
    let engine = SearchEngine()

    let appResults = engine.searchApps(query: "safari")
    assert(!appResults.isEmpty, "Expected to find Safari app")
    print("[PASS] App search found \(appResults.count) match(es), top: \(appResults[0].title)")

    var transDone = false
    var transOK = false
    let translator = YoudaoTranslator()
    let hasCreds = !cfg.youdaoAppKey.isEmpty && !cfg.youdaoSecret.isEmpty
    translator.translate("hello", appKey: cfg.youdaoAppKey, secret: cfg.youdaoSecret) { entries in
        print("[PASS] Translate returned \(entries.count) item(s), top: \(entries.first?.title ?? "none")")
        if hasCreds {
            transOK = entries.first?.title.contains("你好") ?? false
        } else {
            transOK = entries.first?.title.contains("未配置") ?? false
        }
        transDone = true
    }

    var fileDone = false
    var fileCount = 0
    engine.searchFiles(query: "QuickBar", limit: 3) { files in
        fileCount = files.count
        print("[PASS] File search completed with \(files.count) match(es)")
        fileDone = true
    }

    let deadline = Date().addingTimeInterval(8)
    while (!transDone || !fileDone) && Date() < deadline {
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
    }
    assert(transDone && transOK, "Expected translation check to pass")
    assert(fileDone, "Expected Spotlight file search to complete (got \(fileCount))")
    print("[PASS] All self-tests succeeded")
    exit(0)
}

@main
enum QuickBarEntry {
    static func main() {
        if CommandLine.arguments.contains("--self-test") {
            runSelfTest()
        }
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let delegate = AppDelegate()
        app.delegate = delegate
        app.run()
    }
}
