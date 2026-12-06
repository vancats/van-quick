import AppKit
import Carbon
import Foundation

final class HotkeyRecorderButton: NSButton {
    var hotkeySpec: String {
        didSet { updateTitle() }
    }
    var onRecordingChanged: ((Bool) -> Void)?
    var onHotkeyCaptured: ((String) -> Void)?

    private var isRecording = false
    private var keyMonitor: Any?
    private var mouseMonitor: Any?

    init(spec: String) {
        self.hotkeySpec = spec
        super.init(frame: .zero)
        bezelStyle = .rounded
        font = .monospacedSystemFont(ofSize: 13, weight: .medium)
        target = self
        action = #selector(toggleRecording)
        updateTitle()
    }

    required init?(coder: NSCoder) { fatalError() }

    deinit {
        stopRecording(notify: false)
    }

    func cancelRecordingIfNeeded() {
        if isRecording {
            stopRecording(notify: true)
        }
    }

    private func updateTitle() {
        if isRecording {
            title = "请按下组合键… (Esc 取消)"
        } else {
            title = HotKeyCodec.displayString(for: hotkeySpec)
        }
    }

    @objc private func toggleRecording() {
        if isRecording {
            stopRecording(notify: true)
        } else {
            startRecording()
        }
    }

    private func startRecording() {
        isRecording = true
        updateTitle()
        onRecordingChanged?(true)

        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.isRecording else { return event }
            let keyCode = UInt32(event.keyCode)
            if keyCode == UInt32(kVK_Escape) {
                self.stopRecording(notify: true)
                return nil
            }

            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            var carbonMods: UInt32 = 0
            if flags.contains(.command) { carbonMods |= UInt32(cmdKey) }
            if flags.contains(.option) { carbonMods |= UInt32(optionKey) }
            if flags.contains(.control) { carbonMods |= UInt32(controlKey) }
            if flags.contains(.shift) { carbonMods |= UInt32(shiftKey) }

            // Require at least one modifier for non-function keys to avoid blocking normal typing
            if carbonMods == 0 && !HotKeyCodec.isFunctionKey(keyCode) {
                NSSound.beep()
                return nil
            }

            guard let spec = HotKeyCodec.spec(keyCode: keyCode, carbonModifiers: carbonMods) else {
                NSSound.beep()
                return nil
            }

            self.hotkeySpec = spec
            self.stopRecording(notify: true)
            self.onHotkeyCaptured?(spec)
            return nil
        }
        mouseMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
            guard let self, self.isRecording else { return event }
            let localPt = self.convert(event.locationInWindow, from: nil)
            if !self.bounds.contains(localPt) {
                self.stopRecording(notify: true)
            }
            return event
        }
    }

    private func stopRecording(notify: Bool) {
        if let monitor = keyMonitor {
            NSEvent.removeMonitor(monitor)
            keyMonitor = nil
        }
        if let monitor = mouseMonitor {
            NSEvent.removeMonitor(monitor)
            mouseMonitor = nil
        }
        let wasRecording = isRecording
        isRecording = false
        updateTitle()
        if notify && wasRecording {
            onRecordingChanged?(false)
        }
    }
}

final class SettingsWindowController: NSWindowController, NSWindowDelegate {
    private let onSave: (AppConfig) -> String?
    private let onSuspendHotKeys: (Bool) -> Void
    private let onCheckUpdate: (AppConfig) -> Void

    private var mainRecorder: HotkeyRecorderButton!
    private var translateRecorder: HotkeyRecorderButton!
    private let prefixField = NSTextField()

    private let providerPopup = NSPopUpButton()
    private let youdaoKeyField = NSTextField()
    private let youdaoSecretField = NSSecureTextField()
    private let llmEndpointField = NSTextField()
    private let llmApiKeyField = NSSecureTextField()
    private let llmModelField = NSTextField()

    private var youdaoContainer: NSStackView!
    private var llmContainer: NSStackView!

    private let showMenuBarCheckbox = NSButton(checkboxWithTitle: "在顶部菜单栏显示图标", target: nil, action: nil)
    private let launchAtLoginCheckbox = NSButton(checkboxWithTitle: "开机自动启动 QuickBar", target: nil, action: nil)
    private let updateRepoField = NSTextField()
    private let githubTokenField = NSSecureTextField()
    private let autoUpdateCheckbox = NSButton(checkboxWithTitle: "每天自动检查一次更新", target: nil, action: nil)
    private let statusLabel = NSTextField(labelWithString: "")

    init(
        config: AppConfig,
        onSave: @escaping (AppConfig) -> String?,
        onSuspendHotKeys: @escaping (Bool) -> Void,
        onCheckUpdate: @escaping (AppConfig) -> Void
    ) {
        self.onSave = onSave
        self.onSuspendHotKeys = onSuspendHotKeys
        self.onCheckUpdate = onCheckUpdate

        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 620),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        win.title = "QuickBar 设置"
        win.isReleasedWhenClosed = false
        win.center()

        super.init(window: win)
        win.delegate = self
        buildUI(config: config)
        load(config: config)
    }

    required init?(coder: NSCoder) { fatalError() }

    func showWindow(with config: AppConfig) {
        load(config: config)
        statusLabel.stringValue = ""
        NSApp.activate(ignoringOtherApps: true)
        window?.center()
        window?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        mainRecorder.cancelRecordingIfNeeded()
        translateRecorder.cancelRecordingIfNeeded()
    }

    private func buildUI(config: AppConfig) {
        guard let contentView = window?.contentView else { return }

        let root = NSStackView()
        root.orientation = .vertical
        root.alignment = .leading
        root.spacing = 14
        root.edgeInsets = NSEdgeInsets(top: 18, left: 20, bottom: 18, right: 20)
        root.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(root)

        NSLayoutConstraint.activate([
            root.topAnchor.constraint(equalTo: contentView.topAnchor),
            root.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            root.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            root.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
        ])

        // 1. Hotkeys section
        root.addArrangedSubview(sectionHeader("快捷键"))
        mainRecorder = HotkeyRecorderButton(spec: config.mainHotkey)
        translateRecorder = HotkeyRecorderButton(spec: config.translateHotkey)

        mainRecorder.onRecordingChanged = { [weak self] recording in
            if recording { self?.translateRecorder.cancelRecordingIfNeeded() }
            self?.onSuspendHotKeys(recording)
        }
        translateRecorder.onRecordingChanged = { [weak self] recording in
            if recording { self?.mainRecorder.cancelRecordingIfNeeded() }
            self?.onSuspendHotKeys(recording)
        }

        prefixField.placeholderString = "y "
        root.addArrangedSubview(formRow("呼出搜索框：", mainRecorder))
        root.addArrangedSubview(formRow("直接呼出翻译：", translateRecorder))
        root.addArrangedSubview(formRow("翻译触发前缀：", prefixField))

        root.addArrangedSubview(makeDivider())

        // 2. Translation provider section
        root.addArrangedSubview(sectionHeader("翻译来源"))
        for provider in TranslationProvider.allCases {
            providerPopup.addItem(withTitle: provider.displayName)
        }
        providerPopup.target = self
        providerPopup.action = #selector(providerChanged)
        root.addArrangedSubview(formRow("翻译引擎：", providerPopup))

        youdaoKeyField.placeholderString = "有道应用 ID (appKey)"
        youdaoSecretField.placeholderString = "有道应用密钥 (secret)"
        youdaoContainer = NSStackView(views: [
            formRow("有道 AppKey：", youdaoKeyField),
            formRow("有道 Secret：", youdaoSecretField),
        ])
        youdaoContainer.orientation = .vertical
        youdaoContainer.alignment = .leading
        youdaoContainer.spacing = 8
        root.addArrangedSubview(youdaoContainer)

        llmEndpointField.placeholderString = "https://api.openai.com/v1/chat/completions"
        llmApiKeyField.placeholderString = "sk-... (本地模型如 Ollama 可留空)"
        llmModelField.placeholderString = "gpt-4o-mini / deepseek-chat / qwen-plus"
        llmContainer = NSStackView(views: [
            formRow("API 地址：", llmEndpointField),
            formRow("API Key：", llmApiKeyField),
            formRow("模型名称：", llmModelField),
        ])
        llmContainer.orientation = .vertical
        llmContainer.alignment = .leading
        llmContainer.spacing = 8
        root.addArrangedSubview(llmContainer)

        root.addArrangedSubview(makeDivider())

        // 3. Appearance & Startup section
        root.addArrangedSubview(sectionHeader("显示与启动"))
        root.addArrangedSubview(showMenuBarCheckbox)
        let menuHint = NSTextField(labelWithString: "应用不会显示在底部 Dock 栏；若隐藏顶部菜单栏图标，可在搜索框按 ⌘, 或输入「设置」重新打开本窗口。")
        menuHint.font = .systemFont(ofSize: 11.5)
        menuHint.textColor = .secondaryLabelColor
        menuHint.lineBreakMode = .byWordWrapping
        menuHint.maximumNumberOfLines = 2
        menuHint.preferredMaxLayoutWidth = 470
        root.addArrangedSubview(menuHint)

        root.addArrangedSubview(launchAtLoginCheckbox)

        root.addArrangedSubview(makeDivider())

        // 4. Private repository update section
        root.addArrangedSubview(sectionHeader("自动更新（GitHub 私有仓库）"))
        updateRepoField.placeholderString = "vancats/van-quick"
        githubTokenField.placeholderString = "github_pat_... (仅需 Contents: Read-only)"
        root.addArrangedSubview(formRow("更新仓库：", updateRepoField))
        root.addArrangedSubview(formRow("GitHub Token：", githubTokenField))

        let checkBtn = NSButton(title: "立即检查更新", target: self, action: #selector(checkUpdateClicked))
        let verLabel = NSTextField(labelWithString: "当前版本 v\(UpdateManager.currentVersion)")
        verLabel.font = .systemFont(ofSize: 12)
        verLabel.textColor = .secondaryLabelColor
        let updateSpacer = NSView()
        updateSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let updateRow = NSStackView(views: [autoUpdateCheckbox, updateSpacer, verLabel, checkBtn])
        updateRow.orientation = .horizontal
        updateRow.alignment = .centerY
        updateRow.spacing = 10
        updateRow.widthAnchor.constraint(equalToConstant: 480).isActive = true
        root.addArrangedSubview(updateRow)

        // Status / Error feedback
        statusLabel.font = .systemFont(ofSize: 12)
        statusLabel.textColor = .systemRed
        statusLabel.lineBreakMode = .byWordWrapping
        statusLabel.maximumNumberOfLines = 2
        statusLabel.preferredMaxLayoutWidth = 470
        root.addArrangedSubview(statusLabel)

        // Bottom buttons
        let openFileBtn = NSButton(title: "打开配置文件", target: self, action: #selector(openConfigFile))
        let cancelBtn = NSButton(title: "取消", target: self, action: #selector(cancelClicked))
        let saveBtn = NSButton(title: "保存并生效", target: self, action: #selector(saveClicked))
        saveBtn.keyEquivalent = "\r"

        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let btnRow = NSStackView(views: [openFileBtn, spacer, cancelBtn, saveBtn])
        btnRow.orientation = .horizontal
        btnRow.spacing = 8
        btnRow.widthAnchor.constraint(equalToConstant: 480).isActive = true
        root.addArrangedSubview(btnRow)
    }

    private func sectionHeader(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: 13, weight: .semibold)
        label.textColor = .labelColor
        return label
    }

    private func formRow(_ labelText: String, _ control: NSView) -> NSStackView {
        let label = NSTextField(labelWithString: labelText)
        label.alignment = .right
        label.font = .systemFont(ofSize: 13)
        label.translatesAutoresizingMaskIntoConstraints = false
        label.widthAnchor.constraint(equalToConstant: 112).isActive = true

        control.translatesAutoresizingMaskIntoConstraints = false
        control.widthAnchor.constraint(equalToConstant: 356).isActive = true

        let row = NSStackView(views: [label, control])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 10
        return row
    }

    private func makeDivider() -> NSBox {
        let box = NSBox()
        box.boxType = .separator
        box.translatesAutoresizingMaskIntoConstraints = false
        box.widthAnchor.constraint(equalToConstant: 480).isActive = true
        return box
    }

    private func load(config: AppConfig) {
        mainRecorder.cancelRecordingIfNeeded()
        translateRecorder.cancelRecordingIfNeeded()

        mainRecorder.hotkeySpec = config.mainHotkey
        translateRecorder.hotkeySpec = config.translateHotkey
        prefixField.stringValue = config.translatePrefix

        if let idx = TranslationProvider.allCases.firstIndex(of: config.translationProvider) {
            providerPopup.selectItem(at: idx)
        }
        youdaoKeyField.stringValue = config.youdaoAppKey
        youdaoSecretField.stringValue = config.youdaoSecret
        llmEndpointField.stringValue = config.llmEndpoint
        llmApiKeyField.stringValue = config.llmApiKey
        llmModelField.stringValue = config.llmModel

        showMenuBarCheckbox.state = config.showMenuBarIcon ? .on : .off
        launchAtLoginCheckbox.state = LaunchAtLoginStore.isEnabled ? .on : .off
        updateRepoField.stringValue = config.updateRepo
        githubTokenField.stringValue = config.githubToken
        autoUpdateCheckbox.state = config.autoCheckUpdates ? .on : .off
        syncProviderVisibility()
    }

    @objc private func providerChanged() {
        syncProviderVisibility()
    }

    private func syncProviderVisibility() {
        let selectedIdx = max(0, providerPopup.indexOfSelectedItem)
        let provider = TranslationProvider.allCases[selectedIdx]
        youdaoContainer.isHidden = (provider != .youdao)
        llmContainer.isHidden = (provider != .openai)
        window?.layoutIfNeeded()
        if let win = window, let content = win.contentView {
            let fitting = content.fittingSize
            var frame = win.frame
            let targetHeight = max(fitting.height, 420)
            let diff = targetHeight - content.frame.height
            frame.origin.y -= diff
            frame.size.height += diff
            win.setFrame(frame, display: true, animate: false)
        }
    }

    @objc private func openConfigFile() {
        _ = ConfigStore.loadConfig()
        NSWorkspace.shared.open(ConfigStore.configURL)
    }

    @objc private func cancelClicked() {
        window?.close()
    }

    @objc private func checkUpdateClicked() {
        onCheckUpdate(buildConfigFromFields())
    }

    private func buildConfigFromFields() -> AppConfig {
        let selectedIdx = max(0, providerPopup.indexOfSelectedItem)
        let provider = TranslationProvider.allCases[selectedIdx]
        let rawPrefix = prefixField.stringValue
        let prefix = rawPrefix.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "y " : rawPrefix
        let rawRepo = updateRepoField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let repo = rawRepo.isEmpty ? AppConfig.defaultConfig.updateRepo : rawRepo

        return AppConfig(
            translationProvider: provider,
            youdaoAppKey: youdaoKeyField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines),
            youdaoSecret: youdaoSecretField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines),
            llmEndpoint: llmEndpointField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines),
            llmApiKey: llmApiKeyField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines),
            llmModel: llmModelField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines),
            mainHotkey: mainRecorder.hotkeySpec,
            translateHotkey: translateRecorder.hotkeySpec,
            translatePrefix: prefix,
            showMenuBarIcon: showMenuBarCheckbox.state == .on,
            updateRepo: repo,
            githubToken: githubTokenField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines),
            autoCheckUpdates: autoUpdateCheckbox.state == .on
        )
    }

    @objc private func saveClicked() {
        mainRecorder.cancelRecordingIfNeeded()
        translateRecorder.cancelRecordingIfNeeded()

        let mainSpec = mainRecorder.hotkeySpec
        let transSpec = translateRecorder.hotkeySpec
        if mainSpec.lowercased() == transSpec.lowercased() {
            statusLabel.stringValue = "主搜索快捷键与翻译快捷键不能相同，请重新设置。"
            return
        }

        let updated = buildConfigFromFields()

        LaunchAtLoginStore.setEnabled(launchAtLoginCheckbox.state == .on)
        if let errorMsg = onSave(updated) {
            statusLabel.stringValue = errorMsg
            return
        }
        statusLabel.stringValue = ""
        window?.close()
    }
}
