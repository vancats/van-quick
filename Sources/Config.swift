import Carbon
import Foundation

enum TranslationProvider: String, Codable, CaseIterable {
    case youdao
    case openai

    var displayName: String {
        switch self {
        case .youdao: return "有道智云 (Youdao)"
        case .openai: return "大模型 API (OpenAI 兼容)"
        }
    }
}

struct AppConfig: Codable {
    var translationProvider: TranslationProvider
    var youdaoAppKey: String
    var youdaoSecret: String
    var llmEndpoint: String
    var llmApiKey: String
    var llmModel: String
    var mainHotkey: String       // e.g. "cmd+space"
    var translateHotkey: String  // e.g. "opt+cmd+space"
    var translatePrefix: String  // e.g. "y "
    var showMenuBarIcon: Bool
    var updateRepo: String       // e.g. "vancats/van-quick-bar"
    var autoCheckUpdates: Bool

    static let defaultConfig = AppConfig(
        translationProvider: .youdao,
        youdaoAppKey: "",
        youdaoSecret: "",
        llmEndpoint: "https://api.openai.com/v1/chat/completions",
        llmApiKey: "",
        llmModel: "gpt-4o-mini",
        mainHotkey: "cmd+space",
        translateHotkey: "opt+cmd+space",
        translatePrefix: "y ",
        showMenuBarIcon: true,
        updateRepo: "vancats/van-quick-bar",
        autoCheckUpdates: true
    )

    init(
        translationProvider: TranslationProvider = .youdao,
        youdaoAppKey: String = "",
        youdaoSecret: String = "",
        llmEndpoint: String = "https://api.openai.com/v1/chat/completions",
        llmApiKey: String = "",
        llmModel: String = "gpt-4o-mini",
        mainHotkey: String = "cmd+space",
        translateHotkey: String = "opt+cmd+space",
        translatePrefix: String = "y ",
        showMenuBarIcon: Bool = true,
        updateRepo: String = "vancats/van-quick-bar",
        autoCheckUpdates: Bool = true
    ) {
        self.translationProvider = translationProvider
        self.youdaoAppKey = youdaoAppKey
        self.youdaoSecret = youdaoSecret
        self.llmEndpoint = llmEndpoint
        self.llmApiKey = llmApiKey
        self.llmModel = llmModel
        self.mainHotkey = mainHotkey
        self.translateHotkey = translateHotkey
        self.translatePrefix = translatePrefix
        self.showMenuBarIcon = showMenuBarIcon
        self.updateRepo = updateRepo
        self.autoCheckUpdates = autoCheckUpdates
    }

    static func normalizeTranslatePrefix(_ raw: String) -> String {
        let token = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return (token.isEmpty ? "y" : token) + " "
    }

    // Backward-compatible decode so older config.json files preserve existing keys
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let def = AppConfig.defaultConfig
        translationProvider = try c.decodeIfPresent(TranslationProvider.self, forKey: .translationProvider) ?? def.translationProvider
        youdaoAppKey = try c.decodeIfPresent(String.self, forKey: .youdaoAppKey) ?? def.youdaoAppKey
        youdaoSecret = try c.decodeIfPresent(String.self, forKey: .youdaoSecret) ?? def.youdaoSecret
        llmEndpoint = try c.decodeIfPresent(String.self, forKey: .llmEndpoint) ?? def.llmEndpoint
        llmApiKey = try c.decodeIfPresent(String.self, forKey: .llmApiKey) ?? def.llmApiKey
        llmModel = try c.decodeIfPresent(String.self, forKey: .llmModel) ?? def.llmModel
        mainHotkey = try c.decodeIfPresent(String.self, forKey: .mainHotkey) ?? def.mainHotkey
        translateHotkey = try c.decodeIfPresent(String.self, forKey: .translateHotkey) ?? def.translateHotkey
        let rawPrefix = try c.decodeIfPresent(String.self, forKey: .translatePrefix) ?? def.translatePrefix
        translatePrefix = Self.normalizeTranslatePrefix(rawPrefix)
        showMenuBarIcon = try c.decodeIfPresent(Bool.self, forKey: .showMenuBarIcon) ?? def.showMenuBarIcon
        let rawRepo = try c.decodeIfPresent(String.self, forKey: .updateRepo) ?? def.updateRepo
        updateRepo = rawRepo == "vancats/van-quick" ? def.updateRepo : rawRepo
        autoCheckUpdates = try c.decodeIfPresent(Bool.self, forKey: .autoCheckUpdates) ?? def.autoCheckUpdates
    }
}

enum HotKeyCodec {
    private static let keyNameToCode: [String: UInt32] = [
        "space": UInt32(kVK_Space),
        "return": UInt32(kVK_Return),
        "enter": UInt32(kVK_Return),
        "tab": UInt32(kVK_Tab),
        "delete": UInt32(kVK_Delete),
        "a": UInt32(kVK_ANSI_A), "b": UInt32(kVK_ANSI_B), "c": UInt32(kVK_ANSI_C),
        "d": UInt32(kVK_ANSI_D), "e": UInt32(kVK_ANSI_E), "f": UInt32(kVK_ANSI_F),
        "g": UInt32(kVK_ANSI_G), "h": UInt32(kVK_ANSI_H), "i": UInt32(kVK_ANSI_I),
        "j": UInt32(kVK_ANSI_J), "k": UInt32(kVK_ANSI_K), "l": UInt32(kVK_ANSI_L),
        "m": UInt32(kVK_ANSI_M), "n": UInt32(kVK_ANSI_N), "o": UInt32(kVK_ANSI_O),
        "p": UInt32(kVK_ANSI_P), "q": UInt32(kVK_ANSI_Q), "r": UInt32(kVK_ANSI_R),
        "s": UInt32(kVK_ANSI_S), "t": UInt32(kVK_ANSI_T), "u": UInt32(kVK_ANSI_U),
        "v": UInt32(kVK_ANSI_V), "w": UInt32(kVK_ANSI_W), "x": UInt32(kVK_ANSI_X),
        "y": UInt32(kVK_ANSI_Y), "z": UInt32(kVK_ANSI_Z),
        "0": UInt32(kVK_ANSI_0), "1": UInt32(kVK_ANSI_1), "2": UInt32(kVK_ANSI_2),
        "3": UInt32(kVK_ANSI_3), "4": UInt32(kVK_ANSI_4), "5": UInt32(kVK_ANSI_5),
        "6": UInt32(kVK_ANSI_6), "7": UInt32(kVK_ANSI_7), "8": UInt32(kVK_ANSI_8),
        "9": UInt32(kVK_ANSI_9),
        "minus": UInt32(kVK_ANSI_Minus), "equal": UInt32(kVK_ANSI_Equal),
        "leftbracket": UInt32(kVK_ANSI_LeftBracket), "rightbracket": UInt32(kVK_ANSI_RightBracket),
        "semicolon": UInt32(kVK_ANSI_Semicolon), "quote": UInt32(kVK_ANSI_Quote),
        "comma": UInt32(kVK_ANSI_Comma), "period": UInt32(kVK_ANSI_Period),
        "slash": UInt32(kVK_ANSI_Slash), "backslash": UInt32(kVK_ANSI_Backslash),
        "grave": UInt32(kVK_ANSI_Grave),
        "f1": UInt32(kVK_F1), "f2": UInt32(kVK_F2), "f3": UInt32(kVK_F3), "f4": UInt32(kVK_F4),
        "f5": UInt32(kVK_F5), "f6": UInt32(kVK_F6), "f7": UInt32(kVK_F7), "f8": UInt32(kVK_F8),
        "f9": UInt32(kVK_F9), "f10": UInt32(kVK_F10), "f11": UInt32(kVK_F11), "f12": UInt32(kVK_F12),
    ]

    private static let keyCodeToName: [UInt32: String] = {
        var map: [UInt32: String] = [:]
        for (name, code) in keyNameToCode where name != "enter" {
            map[code] = name
        }
        return map
    }()

    private static let keyCodeToDisplay: [UInt32: String] = [
        UInt32(kVK_Space): "Space",
        UInt32(kVK_Return): "↩",
        UInt32(kVK_Tab): "⇥",
        UInt32(kVK_Delete): "⌫",
        UInt32(kVK_ANSI_Minus): "-",
        UInt32(kVK_ANSI_Equal): "=",
        UInt32(kVK_ANSI_LeftBracket): "[",
        UInt32(kVK_ANSI_RightBracket): "]",
        UInt32(kVK_ANSI_Semicolon): ";",
        UInt32(kVK_ANSI_Quote): "'",
        UInt32(kVK_ANSI_Comma): ",",
        UInt32(kVK_ANSI_Period): ".",
        UInt32(kVK_ANSI_Slash): "/",
        UInt32(kVK_ANSI_Backslash): "\\",
        UInt32(kVK_ANSI_Grave): "`",
    ]

    static func parse(_ spec: String) -> (keyCode: UInt32, modifiers: UInt32)? {
        let parts = spec.lowercased().split(separator: "+").map { $0.trimmingCharacters(in: .whitespaces) }
        var mods: UInt32 = 0
        var keyCode: UInt32?
        for p in parts where !p.isEmpty {
            switch p {
            case "cmd", "command": mods |= UInt32(cmdKey)
            case "opt", "option", "alt": mods |= UInt32(optionKey)
            case "ctrl", "control": mods |= UInt32(controlKey)
            case "shift": mods |= UInt32(shiftKey)
            default:
                if let code = keyNameToCode[p] {
                    keyCode = code
                }
            }
        }
        guard let code = keyCode else { return nil }
        return (code, mods)
    }

    static func spec(keyCode: UInt32, carbonModifiers: UInt32) -> String? {
        guard let keyName = keyCodeToName[keyCode] else { return nil }
        var parts: [String] = []
        if (carbonModifiers & UInt32(controlKey)) != 0 { parts.append("ctrl") }
        if (carbonModifiers & UInt32(optionKey)) != 0 { parts.append("opt") }
        if (carbonModifiers & UInt32(shiftKey)) != 0 { parts.append("shift") }
        if (carbonModifiers & UInt32(cmdKey)) != 0 { parts.append("cmd") }
        parts.append(keyName)
        return parts.joined(separator: "+")
    }

    static func displayString(for spec: String) -> String {
        guard let parsed = parse(spec) else { return spec }
        var s = ""
        if (parsed.modifiers & UInt32(controlKey)) != 0 { s += "⌃" }
        if (parsed.modifiers & UInt32(optionKey)) != 0 { s += "⌥" }
        if (parsed.modifiers & UInt32(shiftKey)) != 0 { s += "⇧" }
        if (parsed.modifiers & UInt32(cmdKey)) != 0 { s += "⌘" }
        if let nice = keyCodeToDisplay[parsed.keyCode] {
            s += nice
        } else if let raw = keyCodeToName[parsed.keyCode] {
            s += raw.uppercased()
        }
        return s
    }

    static func isFunctionKey(_ keyCode: UInt32) -> Bool {
        let fKeys: Set<UInt32> = [
            UInt32(kVK_F1), UInt32(kVK_F2), UInt32(kVK_F3), UInt32(kVK_F4),
            UInt32(kVK_F5), UInt32(kVK_F6), UInt32(kVK_F7), UInt32(kVK_F8),
            UInt32(kVK_F9), UInt32(kVK_F10), UInt32(kVK_F11), UInt32(kVK_F12),
        ]
        return fKeys.contains(keyCode)
    }
}

final class ConfigStore {
    static let supportDir: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return base.appendingPathComponent("QuickBar", isDirectory: true)
    }()

    static var configURL: URL { supportDir.appendingPathComponent("config.json") }
    static var usageURL: URL { supportDir.appendingPathComponent("usage.json") }
    static var historyURL: URL { supportDir.appendingPathComponent("history.json") }

    static func ensureDir() {
        try? FileManager.default.createDirectory(at: supportDir, withIntermediateDirectories: true)
    }

    static func loadConfig() -> AppConfig {
        ensureDir()
        if let data = try? Data(contentsOf: configURL),
           let cfg = try? JSONDecoder().decode(AppConfig.self, from: data) {
            return cfg
        }
        saveConfig(.defaultConfig)
        return .defaultConfig
    }

    static func saveConfig(_ cfg: AppConfig) {
        ensureDir()
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? enc.encode(cfg) {
            try? data.write(to: configURL, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: configURL.path)
        }
    }

    static func loadUsage() -> [String: Int] {
        guard let data = try? Data(contentsOf: usageURL),
              let map = try? JSONDecoder().decode([String: Int].self, from: data) else {
            return [:]
        }
        return map
    }

    static func bumpUsage(for key: String) {
        ensureDir()
        var map = loadUsage()
        map[key, default: 0] += 1
        if let data = try? JSONEncoder().encode(map) {
            try? data.write(to: usageURL, options: .atomic)
        }
    }

    static func loadHistory() -> [String] {
        guard let data = try? Data(contentsOf: historyURL),
              let list = try? JSONDecoder().decode([String].self, from: data) else {
            return []
        }
        return list
    }

    static func mergeHistory(_ query: String, into existing: [String], limit: Int = 30) -> [String] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return existing }
        var next = existing.filter { $0 != trimmed }
        next.insert(trimmed, at: 0)
        if next.count > limit {
            next = Array(next.prefix(limit))
        }
        return next
    }

    static func saveHistory(_ list: [String]) {
        ensureDir()
        if let data = try? JSONEncoder().encode(list) {
            try? data.write(to: historyURL, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: historyURL.path)
        }
    }
}
