import AppKit
import Carbon
import Foundation

final class LauncherPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

final class LauncherSurfaceView: NSVisualEffectView {
    private let tintLayer = CALayer()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        material = .popover
        blendingMode = .behindWindow
        state = .active
        wantsLayer = true
        layer?.cornerRadius = 14
        layer?.masksToBounds = true
        layer?.borderWidth = 1.0
        layer?.addSublayer(tintLayer)
        applyColors()
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        tintLayer.frame = bounds
        CATransaction.commit()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors()
    }

    private func applyColors() {
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        // High-opacity surface keeps text crisp even over bright or busy full-screen video
        tintLayer.backgroundColor = isDark
            ? NSColor(calibratedWhite: 0.11, alpha: 0.94).cgColor
            : NSColor(calibratedWhite: 0.98, alpha: 0.95).cgColor
        layer?.borderColor = isDark
            ? NSColor(calibratedWhite: 1.0, alpha: 0.18).cgColor
            : NSColor(calibratedWhite: 0.0, alpha: 0.14).cgColor
    }
}

final class ResultRowView: NSView {
    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let subtitleLabel = NSTextField(labelWithString: "")
    private let shortcutLabel = NSTextField(labelWithString: "")
    private var baseSubtitle: String = ""

    var isSelected: Bool = false {
        didSet {
            layer?.backgroundColor = isSelected
                ? NSColor.controlAccentColor.withAlphaComponent(0.36).cgColor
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
        baseSubtitle = item.subtitle
        subtitleLabel.stringValue = item.subtitle
        shortcutLabel.stringValue = index < 9 ? "⌘\(index + 1)" : ""
        isSelected = selected
    }

    func setSubtitleOverride(_ overrideText: String?) {
        subtitleLabel.stringValue = overrideText ?? baseSubtitle
    }
}

final class LauncherController: NSObject, NSTextFieldDelegate, NSWindowDelegate {
    private let panel: LauncherPanel
    private let searchField = NSTextField()
    private let listStack = NSStackView()
    private let separator = NSBox()
    private var rowViews: [ResultRowView] = []

    private let engine = SearchEngine()
    private let translator = TranslationService()
    private var config: AppConfig
    var onOpenSettings: (() -> Void)?

    private var currentItems: [SearchItem] = []
    private var appItems: [SearchItem] = []
    private var fileItems: [SearchItem] = []
    private var selectedIndex: Int = 0
    private var history: [String] = ConfigStore.loadHistory()
    private var historyIndex: Int = -1
    private var isBrowsingHistory: Bool = false
    private var draftBeforeHistory: String = ""
    private var debounceWork: DispatchWorkItem?
    private var fileDebounceWork: DispatchWorkItem?
    private var localKeyMonitor: Any?
    private var localFlagsMonitor: Any?
    private var isOptionHeld: Bool = false
    private var speakProcess: Process?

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
        engine.onAppsReloaded = { [weak self] in
            guard let self, self.panel.isVisible else { return }
            let raw = self.searchField.stringValue
            let prefix = self.config.translatePrefix
            if !prefix.isEmpty && raw.lowercased().hasPrefix(prefix.lowercased()) { return }
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return }
            self.appItems = self.engine.searchApps(query: trimmed, limit: 5)
            self.rebuildCombinedList(query: trimmed)
        }
    }

    func updateConfig(_ newConfig: AppConfig) {
        config = newConfig
        updateSearchPlaceholder()
    }

    static func placeholderText(for translatePrefix: String) -> String {
        let token = translatePrefix.trimmingCharacters(in: .whitespacesAndNewlines)
        let shown = token.isEmpty ? "y" : token
        return "搜索应用、文件、Google，输入 \(shown) 翻译…"
    }

    private func updateSearchPlaceholder() {
        searchField.placeholderAttributedString = NSAttributedString(
            string: Self.placeholderText(for: config.translatePrefix),
            attributes: [
                .font: NSFont.systemFont(ofSize: 21, weight: .regular),
                .foregroundColor: NSColor.secondaryLabelColor,
            ]
        )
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

        let visualEffect = LauncherSurfaceView(frame: panel.contentView!.bounds)
        visualEffect.autoresizingMask = [.width, .height]

        searchField.isBordered = false
        searchField.isBezeled = false
        searchField.drawsBackground = false
        searchField.focusRingType = .none
        searchField.font = .systemFont(ofSize: 22, weight: .regular)
        searchField.textColor = .labelColor
        updateSearchPlaceholder()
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
            if mods == .command, event.charactersIgnoringModifiers == "," {
                self.hide()
                self.onOpenSettings?()
                return nil
            }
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
            // Option + Up/Down navigates input history at any time without clashing with result selection
            let navMods = mods.subtracting([.numericPad, .function])
            if navMods == .option {
                if event.keyCode == UInt16(kVK_UpArrow) {
                    self.stepHistory(older: true)
                    return nil
                } else if event.keyCode == UInt16(kVK_DownArrow) {
                    self.stepHistory(older: false)
                    return nil
                }
            }
            return event
        }

        localFlagsMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            guard let self, self.panel.isVisible else { return event }
            let opt = event.modifierFlags.contains(.option)
            if opt != self.isOptionHeld {
                self.isOptionHeld = opt
                self.refreshOptionSpeakHints()
            }
            return event
        }
    }

    private func refreshOptionSpeakHints() {
        for (i, row) in rowViews.enumerated() where i < currentItems.count {
            if isOptionHeld, case .translation(_, let speakText) = currentItems[i].kind, !speakText.isEmpty {
                row.setSubtitleOverride("🔊 语音播报：\(speakText)")
            } else {
                row.setSubtitleOverride(nil)
            }
        }
    }

    private func speak(_ text: String) {
        if let prev = speakProcess, prev.isRunning {
            prev.terminate()
        }
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/say")
        proc.arguments = [text]
        do {
            try proc.run()
            speakProcess = proc
        } catch {
            speakProcess = nil
        }
    }

    func show(prefill: String? = nil) {
        if panel.isVisible && prefill == nil {
            hide()
            return
        }

        engine.reloadAppsIfNeeded()

        let initial = prefill ?? ""
        searchField.stringValue = initial
        currentItems = []
        appItems = []
        fileItems = []
        selectedIndex = 0
        historyIndex = -1
        isBrowsingHistory = false
        draftBeforeHistory = ""
        isOptionHeld = NSEvent.modifierFlags.contains(.option)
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
        isOptionHeld = false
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
        isBrowsingHistory = false
        historyIndex = -1
        handleQueryChange(searchField.stringValue)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        switch commandSelector {
        case #selector(NSResponder.moveDown(_:)):
            if isBrowsingHistory {
                stepHistory(older: false)
            } else {
                moveSelection(delta: 1)
            }
            return true
        case #selector(NSResponder.moveUp(_:)):
            let rawText = searchField.stringValue
            let emptyOrTranslatePrefixOnly = rawText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                || rawText.lowercased() == config.translatePrefix.lowercased()
            if emptyOrTranslatePrefixOnly || isBrowsingHistory {
                stepHistory(older: true)
            } else {
                moveSelection(delta: -1)
            }
            return true
        case #selector(NSResponder.insertNewline(_:)),
             #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)):
            let flags = NSApp.currentEvent?.modifierFlags ?? NSEvent.modifierFlags
            executeSelected(cmdPressed: flags.contains(.command), optPressed: flags.contains(.option))
            return true
        case #selector(NSResponder.cancelOperation(_:)):
            hide()
            return true
        default:
            return false
        }
    }

    private func stepHistory(older: Bool) {
        guard !history.isEmpty else { return }
        if !isBrowsingHistory {
            guard older else { return }
            draftBeforeHistory = searchField.stringValue
            isBrowsingHistory = true
            historyIndex = 0
        } else if older {
            if historyIndex + 1 < history.count {
                historyIndex += 1
            } else {
                return
            }
        } else {
            if historyIndex > 0 {
                historyIndex -= 1
            } else {
                isBrowsingHistory = false
                historyIndex = -1
                applyProgrammaticQuery(draftBeforeHistory)
                return
            }
        }
        applyProgrammaticQuery(history[historyIndex])
    }

    private func applyProgrammaticQuery(_ text: String) {
        searchField.stringValue = text
        if let editor = searchField.currentEditor() {
            editor.selectedRange = NSRange(location: (text as NSString).length, length: 0)
        }
        handleQueryChange(text)
    }

    private func recordCurrentQueryToHistory() {
        recordQueryToHistory(searchField.stringValue)
    }

    private func recordQueryToHistory(_ query: String) {
        let updated = ConfigStore.mergeHistory(query, into: history)
        if updated != history {
            history = updated
            ConfigStore.saveHistory(history)
        }
    }

    private func handleQueryChange(_ text: String) {
        debounceWork?.cancel()
        fileDebounceWork?.cancel()
        translator.cancel()
        engine.stopFileSearch()

        let prefix = config.translatePrefix
        if !prefix.isEmpty && text.lowercased().hasPrefix(prefix.lowercased()) {
            let body = String(text.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            if body.isEmpty {
                currentItems = [SearchItem(
                    title: "实时翻译",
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
                subtitle: "请稍候…",
                icon: engine.translateIcon,
                kind: .status
            )]
            selectedIndex = 0
            updateListUI()

            let work = DispatchWorkItem { [weak self] in
                guard let self else { return }
                let capturedText = text
                self.translator.translate(body, config: self.config) { entries in
                    guard self.searchField.stringValue == capturedText else { return }
                    self.currentItems = entries.map {
                        SearchItem(
                            title: $0.title,
                            subtitle: $0.subtitle,
                            icon: self.engine.translateIcon,
                            kind: .translation(copyText: $0.copyText, speakText: $0.speakText)
                        )
                    }
                    // Automatically remember completed translations even if the user closes with Esc
                    if !self.isBrowsingHistory && entries.contains(where: { !$0.copyText.isEmpty }) {
                        self.recordQueryToHistory(capturedText)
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

        // 1. Apps first (instant), 2. Files (async Spotlight), 3. Optional QuickBar Settings, 4. Chrome Google Search last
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
        if let currencyItem = engine.currencyItemIfMatched(query: query, onRatesReady: { [weak self] in
            guard let self else { return }
            let currentTrimmed = self.searchField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if currentTrimmed == query {
                self.rebuildCombinedList(query: query)
            }
        }) {
            combined.append(currencyItem)
        }
        if let mathItem = engine.mathItemIfMatched(query: query) {
            combined.append(mathItem)
        }
        let toolItems = engine.quickToolItems(for: query)
        if !toolItems.isEmpty {
            combined.append(contentsOf: toolItems)
        }
        if let settingsItem = engine.settingsItemIfMatched(query: query) {
            combined.append(settingsItem)
        }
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

        refreshOptionSpeakHints()
        resizePanel(rowCount: visibleItems.count)
    }

    @objc private func rowClicked(_ gesture: NSClickGestureRecognizer) {
        guard let view = gesture.view else { return }
        selectedIndex = view.tag
        for (i, row) in rowViews.enumerated() {
            row.isSelected = (i == selectedIndex)
        }
        let flags = NSApp.currentEvent?.modifierFlags ?? NSEvent.modifierFlags
        executeSelected(cmdPressed: flags.contains(.command), optPressed: flags.contains(.option))
    }

    private func executeSelected(cmdPressed: Bool, optPressed: Bool = false) {
        guard selectedIndex >= 0, selectedIndex < currentItems.count else { return }
        let item = currentItems[selectedIndex]
        switch item.kind {
        case .app(let url):
            recordCurrentQueryToHistory()
            engine.recordAppLaunch(url)
            if cmdPressed {
                NSWorkspace.shared.activateFileViewerSelecting([url])
            } else {
                NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
            }
            hide()
        case .file(let url):
            recordCurrentQueryToHistory()
            if cmdPressed {
                NSWorkspace.shared.activateFileViewerSelecting([url])
            } else {
                NSWorkspace.shared.open(url)
            }
            hide()
        case .googleSearch(let query):
            recordCurrentQueryToHistory()
            engine.openGoogleInChrome(query)
            hide()
        case .translation(let copyText, let speakText):
            if (optPressed || cmdPressed), !speakText.isEmpty {
                recordCurrentQueryToHistory()
                speak(speakText)
            } else if !copyText.isEmpty {
                recordCurrentQueryToHistory()
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(copyText, forType: .string)
                hide()
            }
        case .copyText(let text):
            if !text.isEmpty {
                recordCurrentQueryToHistory()
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
                hide()
            }
        case .openSettings:
            hide()
            onOpenSettings?()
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
                "KeepAlive": ["SuccessfulExit": false],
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

final class AppDelegate: NSObject, NSApplicationDelegate {
    private static let showNotification = Notification.Name("me.vancats.quickbar.show")
    private static let launchPromptKey = "QuickBar.hasPromptedLaunchAtLogin"

    private var statusItem: NSStatusItem?
    private var searchMenuItem: NSMenuItem?
    private var translateMenuItem: NSMenuItem?
    private var controller: LauncherController!
    private var settingsController: SettingsWindowController?
    private let updateManager = UpdateManager()
    private var hotKeyRefs: [EventHotKeyRef?] = []
    private var eventHandlerInstalled = false
    private var config = ConfigStore.loadConfig()

    static weak var shared: AppDelegate?

    func applicationDidFinishLaunching(_ notification: Notification) {
        if terminateIfAlreadyRunning() {
            return
        }
        Self.shared = self
        setupMainMenuForEditing()

        controller = LauncherController(config: config)
        controller.onOpenSettings = { [weak self] in
            self?.openSettings()
        }

        syncMenuBarVisibility()
        installHotKeyHandlerIfNeeded()
        _ = registerHotKeys()

        DistributedNotificationCenter.default().addObserver(
            self,
            selector: #selector(handleExternalShow),
            name: Self.showNotification,
            object: nil
        )

        promptLaunchAtLoginIfFirstRun()
        updateManager.startDailySchedule(
            configProvider: { [weak self] in self?.config ?? ConfigStore.loadConfig() },
            onUpdateFound: { [weak self] release in
                self?.presentUpdateAvailableAlert(release: release)
            }
        )
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        controller?.show(prefill: nil)
        return false
    }

    private func setupMainMenuForEditing() {
        let mainMenu = NSMenu()

        let fileMenuItem = NSMenuItem()
        mainMenu.addItem(fileMenuItem)
        let fileMenu = NSMenu(title: "File")
        fileMenu.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        fileMenuItem.submenu = fileMenu

        let editMenuItem = NSMenuItem()
        mainMenu.addItem(editMenuItem)
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenuItem.submenu = editMenu
        NSApp.mainMenu = mainMenu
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

    private func syncMenuBarVisibility() {
        if config.showMenuBarIcon {
            if statusItem == nil {
                let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
                item.button?.image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: "QuickBar")
                let menu = NSMenu()

                let searchItem = NSMenuItem(title: "", action: #selector(openSearch), keyEquivalent: "")
                let transItem = NSMenuItem(title: "", action: #selector(openTranslate), keyEquivalent: "")
                searchMenuItem = searchItem
                translateMenuItem = transItem

                menu.addItem(searchItem)
                menu.addItem(transItem)
                menu.addItem(.separator())
                menu.addItem(NSMenuItem(title: "设置…", action: #selector(openSettings), keyEquivalent: ","))
                menu.addItem(NSMenuItem(title: "检查更新…", action: #selector(checkUpdatesFromMenu), keyEquivalent: ""))
                menu.addItem(NSMenuItem(title: "重新扫描应用", action: #selector(rescanApps), keyEquivalent: ""))
                menu.addItem(.separator())
                menu.addItem(NSMenuItem(title: "退出 QuickBar", action: #selector(quitApp), keyEquivalent: "q"))
                item.menu = menu
                statusItem = item
            }
            updateMenuTitles()
        } else if let existing = statusItem {
            NSStatusBar.system.removeStatusItem(existing)
            statusItem = nil
            searchMenuItem = nil
            translateMenuItem = nil
        }
    }

    private func updateMenuTitles() {
        searchMenuItem?.title = "打开搜索 (\(HotKeyCodec.displayString(for: config.mainHotkey)))"
        translateMenuItem?.title = "打开翻译 (\(HotKeyCodec.displayString(for: config.translateHotkey)))"
    }

    @objc private func openSearch() {
        controller.show(prefill: nil)
    }

    @objc private func openTranslate() {
        controller.show(prefill: config.translatePrefix)
    }

    @objc private func openSettings() {
        if settingsController == nil {
            settingsController = SettingsWindowController(
                config: config,
                onSave: { [weak self] updated in
                    self?.applyUpdatedConfig(updated)
                },
                onSuspendHotKeys: { [weak self] suspended in
                    guard let self else { return }
                    if suspended {
                        self.unregisterHotKeys()
                    } else {
                        _ = self.registerHotKeys()
                    }
                },
                onCheckUpdate: { [weak self] previewConfig in
                    self?.performManualUpdateCheck(using: previewConfig)
                }
            )
        }
        settingsController?.showWindow(with: config)
    }

    @objc private func checkUpdatesFromMenu() {
        performManualUpdateCheck(using: config)
    }

    private func promptLaunchAtLoginIfFirstRun() {
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: Self.launchPromptKey) else { return }
        if LaunchAtLoginStore.isEnabled {
            defaults.set(true, forKey: Self.launchPromptKey)
            return
        }
        defaults.set(true, forKey: Self.launchPromptKey)

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
            NSApp.activate(ignoringOtherApps: true)
            let alert = NSAlert()
            alert.alertStyle = .informational
            let inApplications = Bundle.main.bundlePath.hasPrefix("/Applications/")
            if inApplications {
                alert.messageText = "是否开启 QuickBar 开机自动启动？"
                alert.informativeText = "开启后，每次登录 macOS 会自动在后台启动 QuickBar（随时可在设置中关闭）。"
                alert.addButton(withTitle: "开启开机自启")
                alert.addButton(withTitle: "暂不开启")
                if alert.runModal() == .alertFirstButtonReturn {
                    LaunchAtLoginStore.setEnabled(true)
                }
            } else {
                alert.messageText = "建议先将 QuickBar 移入「应用程序」文件夹"
                alert.informativeText = "当前从 \(Bundle.main.bundlePath) 运行。请将 QuickBar.app 拖入 /Applications 后再打开设置开启「开机自动启动」，避免路径失效。"
                alert.addButton(withTitle: "知道了")
                alert.runModal()
            }
        }
    }

    private func performManualUpdateCheck(using checkConfig: AppConfig) {
        updateManager.checkForUpdates(config: checkConfig, recordTimestamp: true) { [weak self] outcome in
            guard let self else { return }
            switch outcome {
            case .updateAvailable(let release):
                self.presentUpdateAvailableAlert(release: release)
            case .upToDate(let current, let latest):
                self.showInfoAlert(
                    title: "当前已是最新版本",
                    message: "当前版本 v\(current)（远端最新 v\(latest)）。"
                )
            case .error(let msg):
                self.showInfoAlert(title: "检查更新失败", message: msg, style: .warning)
            }
        }
    }

    private func presentUpdateAvailableAlert(release: ReleaseInfo) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = "发现 QuickBar 新版本 v\(release.version)"
        let notesText = release.notes.isEmpty ? "无更新说明" : release.notes
        alert.informativeText = "当前版本：v\(UpdateManager.currentVersion)\n最新版本：v\(release.version)\n\n更新内容：\n\(notesText)"
        alert.addButton(withTitle: "立即更新")
        alert.addButton(withTitle: "稍后提醒")

        if alert.runModal() == .alertFirstButtonReturn {
            updateManager.installUpdate(release: release) { [weak self] errMsg in
                self?.showInfoAlert(title: "安装更新失败", message: errMsg, style: .warning)
            }
        }
    }

    private func showInfoAlert(title: String, message: String, style: NSAlert.Style = .informational) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = style
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: "好")
        alert.runModal()
    }

    private func applyUpdatedConfig(_ updated: AppConfig) -> String? {
        let previous = config
        config = updated
        unregisterHotKeys()
        let failures = registerHotKeys()
        if !failures.isEmpty {
            // Roll back hotkeys if registration failed so user is never left without a working shortcut
            config = previous
            unregisterHotKeys()
            _ = registerHotKeys()
            return "快捷键注册失败（可能被系统或其他应用占用）：\(failures.joined(separator: "、"))"
        }
        ConfigStore.saveConfig(config)
        controller.updateConfig(config)
        syncMenuBarVisibility()
        return nil
    }

    @objc private func rescanApps() {
        controller.reloadApps()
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

    @discardableResult
    private func registerHotKeys() -> [String] {
        let sig: OSType = 0x51424152 // 'QBAR'
        let bindings: [(UInt32, String)] = [
            (1, config.mainHotkey),
            (2, config.translateHotkey),
        ]
        var failures: [String] = []

        for (id, label) in bindings {
            guard let pair = HotKeyCodec.parse(label) else {
                failures.append(label)
                fputs("Invalid hotkey spec: \(label)\n", stderr)
                continue
            }
            var ref: EventHotKeyRef?
            let status = RegisterEventHotKey(
                pair.keyCode,
                pair.modifiers,
                EventHotKeyID(signature: sig, id: id),
                GetApplicationEventTarget(),
                0,
                &ref
            )
            if status == noErr {
                hotKeyRefs.append(ref)
                print("Registered hotkey \(id): \(label)")
            } else {
                failures.append(HotKeyCodec.displayString(for: label))
                fputs("Failed to register hotkey \(label): \(status)\n", stderr)
            }
        }
        fflush(stdout)
        return failures
    }
}

func runSelfTest() {
    // 1. Hotkey codec tests
    let p1 = HotKeyCodec.parse("cmd+space")
    assert(p1?.keyCode == UInt32(kVK_Space) && p1?.modifiers == UInt32(cmdKey), "cmd+space parse failed")
    let p2 = HotKeyCodec.parse("opt+cmd+k")
    assert(p2?.keyCode == UInt32(kVK_ANSI_K) && p2?.modifiers == UInt32(optionKey | cmdKey), "opt+cmd+k parse failed")
    assert(HotKeyCodec.displayString(for: "opt+cmd+space") == "⌥⌘Space", "displayString failed")
    print("[PASS] HotKeyCodec verified")

    // 2. Legacy config backward-compatibility test
    let legacyJSON = #"{"mainHotkey":"cmd+space","translateHotkey":"opt+cmd+space","translatePrefix":"y ","youdaoAppKey":"k","youdaoSecret":"s"}"#
    let decoded = try! JSONDecoder().decode(AppConfig.self, from: Data(legacyJSON.utf8))
    assert(decoded.translationProvider == .youdao && decoded.showMenuBarIcon == true && decoded.youdaoAppKey == "k", "Legacy config decode failed")
    print("[PASS] Legacy config compatibility verified")

    // 3. LLM endpoint normalization & think-block strip & Google URL encoding tests
    assert(OpenAICompatibleTranslator.normalizedEndpoint("https://api.deepseek.com/v1")?.absoluteString == "https://api.deepseek.com/v1/chat/completions")
    assert(OpenAICompatibleTranslator.normalizedEndpoint("https://generativelanguage.googleapis.com/v1beta/openai")?.absoluteString == "https://generativelanguage.googleapis.com/v1beta/openai/chat/completions")
    assert(OpenAICompatibleTranslator.normalizedEndpoint("https://api.openai.com/v1/chat/completions")?.absoluteString == "https://api.openai.com/v1/chat/completions")
    assert(OpenAICompatibleTranslator.stripThinkBlocks("<think>reasoning</think>\n你好") == "你好")
    let gURL = SearchEngine.googleSearchURL(for: "C++ & Swift")?.absoluteString ?? ""
    assert(gURL.contains("C%2B%2B") && gURL.contains("%26"), "Google URL query encoding failed: \(gURL)")
    print("[PASS] LLM helpers & Google URL encoding verified")

    // 3b. UpdateManager manifest, version compare & SHA256 verification
    assert(UpdateManager.manifestURL(for: "vancats/van-quick-bar")?.absoluteString == "https://github.com/vancats/van-quick-bar/releases/latest/download/latest.json")
    let sampleManifest = #"{"version":"1.0.2","tag":"v1.0.2","notes":"test","zipUrl":"https://github.com/vancats/van-quick-bar/releases/download/v1.0.2/QuickBar.zip","sha256":"abc123"}"#
    let parsedManifest = UpdateManager.parseManifest(data: Data(sampleManifest.utf8))
    assert(parsedManifest?.version == "1.0.2" && parsedManifest?.sha256 == "abc123")
    assert(UpdateManager.compareVersions("1.0.0", "1.0.1") == .orderedAscending)
    assert(UpdateManager.compareVersions("v1.2.0", "1.1.9") == .orderedDescending)
    assert(UpdateManager.compareVersions("v1.0.0", "1.0.0") == .orderedSame)
    let shaProbeURL = FileManager.default.temporaryDirectory.appendingPathComponent("qb-sha-test-\(UUID().uuidString)")
    try! Data("abc".utf8).write(to: shaProbeURL)
    defer { try? FileManager.default.removeItem(at: shaProbeURL) }
    assert((try? UpdateManager.sha256Hex(of: shaProbeURL)) == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    print("[PASS] UpdateManager manifest, version compare & SHA256 verified")

    // 3c. MathCalculator & history merge verification
    assert(MathCalculator.evaluate("12+13*123")?.copyValue == "1611")
    assert(MathCalculator.evaluate("(100 - 25) / 3")?.copyValue == "25")
    assert(MathCalculator.evaluate("0.1 + 0.2")?.copyValue == "0.3")
    assert(MathCalculator.evaluate("2^10")?.copyValue == "1024")
    assert(MathCalculator.evaluate("50% * 200")?.copyValue == "100")
    assert(MathCalculator.evaluate("123") == nil)
    assert(MathCalculator.evaluate("12+") == nil)
    assert(MathCalculator.evaluate("1/0") == nil)
    assert(MathCalculator.evaluate("(1+2") == nil)
    let h1 = ConfigStore.mergeHistory("b", into: ConfigStore.mergeHistory("a", into: []))
    let h2 = ConfigStore.mergeHistory("a", into: h1)
    assert(h2 == ["a", "b"], "History dedupe/order failed: \(h2)")
    print("[PASS] MathCalculator & history memory verified")

    // 3d. CurrencyConverter parse & live conversion verification
    let c1 = CurrencyConverter.parseQuery("100美元")
    assert(c1?.amount == 100 && c1?.from == "USD" && c1?.to == "CNY", "100美元 parse failed")
    let c2 = CurrencyConverter.parseQuery("100里拉")
    assert(c2?.amount == 100 && c2?.from == "TRY" && c2?.to == "CNY", "100里拉 parse failed")
    let c3 = CurrencyConverter.parseQuery("100美元换日元")
    assert(c3?.amount == 100 && c3?.from == "USD" && c3?.to == "JPY", "100美元换日元 parse failed")
    let c4 = CurrencyConverter.parseQuery("$50")
    assert(c4?.amount == 50 && c4?.from == "USD" && c4?.to == "CNY", "$50 parse failed")
    let c5 = CurrencyConverter.parseQuery("500人民币")
    assert(c5?.amount == 500 && c5?.from == "CNY" && c5?.to == "USD", "500人民币 parse failed")
    let curr = CurrencyConverter()
    var ratesDone = curr.hasRates
    if !ratesDone {
        curr.refreshIfNeeded(force: true) { ratesDone = true }
        let rDeadline = Date().addingTimeInterval(10)
        while !ratesDone && Date() < rDeadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
    }
    let usdConv = curr.convert("100美元")
    let tryConv = curr.convert("100里拉")
    assert(usdConv != nil && tryConv != nil, "Live currency conversion failed")
    print("[PASS] CurrencyConverter verified (100美元 ≈ \(usdConv!.formattedResult) CNY, 100里拉 ≈ \(tryConv!.formattedResult) CNY)")

    // 3e. QuickTools (timestamp, IP, color, uuid/b64/url, units) & placeholder sync
    assert(AppConfig.normalizeTranslatePrefix("t") == "t ")
    assert(AppConfig.normalizeTranslatePrefix(" y  ") == "y ")
    assert(AppConfig.normalizeTranslatePrefix("") == "y ")
    assert(LauncherController.placeholderText(for: "tr ").contains("输入 tr 翻译"))
    assert(QuickTools.match(query: "ip").first != nil)
    assert(QuickTools.match(query: "now").count == 3)
    assert(QuickTools.match(query: "1700000000").count == 2)
    assert(QuickTools.match(query: "2026-12-06").count == 2)
    let hexItems = QuickTools.match(query: "#ff6600")
    assert(hexItems.first?.title == "rgb(255, 102, 0)")
    let rgbItems = QuickTools.match(query: "rgb(255, 102, 0)")
    assert(rgbItems.first?.title == "#FF6600")
    assert(QuickTools.match(query: "uuid").count == 2)
    assert(QuickTools.match(query: "b64 hello").first?.title == "aGVsbG8=")
    assert(QuickTools.match(query: "b64 aGVsbG8=").first?.title == "hello")
    assert(QuickTools.match(query: "url hello world").first?.title == "hello%20world")
    assert(QuickTools.match(query: "url hello%20world").first?.title == "hello world")
    assert(QuickTools.match(query: "30c").first?.title == "86 °F")
    assert(QuickTools.match(query: "2gb").first?.title == "2048 MB")
    assert(QuickTools.match(query: "10km").first?.title == "6.214 mi")
    assert(QuickTools.match(query: "70kg").first?.title == "154.32 lb")
    print("[PASS] QuickTools (timestamp, IP, color, dev utils, units) & placeholder sync verified")

    // 4. App search (English, Chinese localized name, Pinyin) + dynamic directory watcher + Settings trigger
    let engine = SearchEngine()
    let appResults = engine.searchApps(query: "safari")
    assert(!appResults.isEmpty, "Expected to find Safari app")
    let keychainZh = engine.searchApps(query: "钥匙串访问")
    let keychainEn = engine.searchApps(query: "keychain")
    let keychainPy = engine.searchApps(query: "ysc")
    assert(!keychainZh.isEmpty && !keychainEn.isEmpty && !keychainPy.isEmpty, "Expected Keychain Access via Chinese/English/Pinyin")
    assert(!engine.searchApps(query: "终端").isEmpty, "Expected Terminal via Chinese name")
    assert(engine.settingsItemIfMatched(query: "设置") != nil && engine.settingsItemIfMatched(query: "settings") != nil)

    // Verify newly installed .app triggers automatic in-memory refresh via DispatchSource
    let tmpAppsDir = FileManager.default.temporaryDirectory.appendingPathComponent("qb-appwatch-\(UUID().uuidString)")
    try! FileManager.default.createDirectory(at: tmpAppsDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tmpAppsDir) }
    let watchEngine = SearchEngine(appDirectories: [tmpAppsDir.path])
    assert(watchEngine.searchApps(query: "FreshDemo").isEmpty, "Expected empty before install")
    var watchedReloaded = false
    watchEngine.onAppsReloaded = { watchedReloaded = true }
    let fakeApp = tmpAppsDir.appendingPathComponent("FreshDemo.app")
    try! FileManager.default.createDirectory(at: fakeApp, withIntermediateDirectories: true)
    let wDeadline = Date().addingTimeInterval(3)
    while !watchedReloaded && Date() < wDeadline {
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
    }
    assert(watchedReloaded && !watchEngine.searchApps(query: "FreshDemo").isEmpty, "Expected auto-reload to detect newly added .app")
    print("[PASS] App search, auto-watch refresh & settings trigger verified (top app: \(appResults[0].title))")

    // 5. Translation + Spotlight file search
    let cfg = ConfigStore.loadConfig()
    var transDone = false
    var transOK = false
    let translator = TranslationService()
    let hasYoudao = cfg.translationProvider == .youdao && !cfg.youdaoAppKey.isEmpty && !cfg.youdaoSecret.isEmpty
    translator.translate("hello", config: cfg) { entries in
        print("[PASS] Translate (\(cfg.translationProvider.rawValue)) returned \(entries.count) item(s), top: \(entries.first?.title ?? "none")")
        if hasYoudao {
            transOK = entries.first?.title.contains("你好") ?? false
        } else {
            transOK = !entries.isEmpty
        }
        transDone = true
    }

    var fileDone = false
    engine.searchFiles(query: "QuickBar", limit: 3) { files in
        print("[PASS] File search completed with \(files.count) match(es)")
        fileDone = true
    }

    let deadline = Date().addingTimeInterval(8)
    while (!transDone || !fileDone) && Date() < deadline {
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
    }
    assert(transDone && transOK, "Expected translation check to pass")
    assert(fileDone, "Expected Spotlight file search to complete")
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
