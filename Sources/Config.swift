import Foundation

struct AppConfig: Codable {
    var youdaoAppKey: String
    var youdaoSecret: String
    var mainHotkey: String       // e.g. "cmd+space" or "opt+space"
    var translateHotkey: String  // e.g. "opt+cmd+space"
    var translatePrefix: String  // e.g. "y "

    static let defaultConfig = AppConfig(
        youdaoAppKey: "",
        youdaoSecret: "",
        mainHotkey: "cmd+space",
        translateHotkey: "opt+cmd+space",
        translatePrefix: "y "
    )
}

final class ConfigStore {
    static let supportDir: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return base.appendingPathComponent("QuickBar", isDirectory: true)
    }()

    static var configURL: URL { supportDir.appendingPathComponent("config.json") }
    static var usageURL: URL { supportDir.appendingPathComponent("usage.json") }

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
}
