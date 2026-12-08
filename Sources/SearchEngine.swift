import AppKit
import CoreServices
import Darwin
import Foundation

enum SearchItemKind {
    case app(URL)
    case file(URL)
    case googleSearch(String)
    case translation(copyText: String, speakText: String)
    case copyText(String)
    case openSettings
    case status
}

struct SearchItem {
    let title: String
    let subtitle: String
    let icon: NSImage
    let kind: SearchItemKind
}

struct AppEntry {
    let name: String
    let lowerName: String
    let searchTerms: [(lower: String, initials: String)]
    let url: URL
}

final class SearchEngine: NSObject {
    private var apps: [AppEntry] = []
    private var usage: [String: Int] = ConfigStore.loadUsage()
    private var fileQuery: NSMetadataQuery?
    private var fileObserverTokens: [NSObjectProtocol] = []
    private let appDirectories: [String]
    private var dirWatchers: [String: DispatchSourceFileSystemObject] = [:]
    private let watchQueue = DispatchQueue(label: "me.vancats.quickbar.appwatch", qos: .utility)
    private var reloadDebounceWork: DispatchWorkItem?
    private var lastDirMtimes: [String: Date] = [:]
    private var lastAppScanAt: Date = .distantPast
    var onAppsReloaded: (() -> Void)?
    let currency = CurrencyConverter()

    static let chromeURL = URL(fileURLWithPath: "/Applications/Google Chrome.app")

    lazy var chromeIcon: NSImage = {
        if FileManager.default.fileExists(atPath: Self.chromeURL.path) {
            return NSWorkspace.shared.icon(forFile: Self.chromeURL.path)
        }
        return NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: nil) ?? NSImage()
    }()

    lazy var translateIcon: NSImage = {
        NSImage(systemSymbolName: "character.book.closed", accessibilityDescription: nil) ?? NSImage()
    }()

    lazy var settingsIcon: NSImage = {
        NSImage(systemSymbolName: "gearshape", accessibilityDescription: nil) ?? NSImage()
    }()

    lazy var calcIcon: NSImage = {
        NSImage(systemSymbolName: "equal.square", accessibilityDescription: nil) ?? NSImage()
    }()

    lazy var currencyIcon: NSImage = {
        NSImage(systemSymbolName: "banknote", accessibilityDescription: nil)
            ?? NSImage(systemSymbolName: "dollarsign.circle", accessibilityDescription: nil)
            ?? NSImage()
    }()

    init(appDirectories: [String]? = nil) {
        self.appDirectories = appDirectories ?? [
            "/Applications",
            "/System/Applications",
            "/System/Applications/Utilities",
            "/System/Library/CoreServices/Applications",
            (NSHomeDirectory() as NSString).appendingPathComponent("Applications"),
        ]
        super.init()
        reloadApps()
        startWatchingAppDirectories()
    }

    deinit {
        reloadDebounceWork?.cancel()
        for source in dirWatchers.values {
            source.cancel()
        }
        dirWatchers.removeAll()
    }

    func reloadApps() {
        let found = Self.scanApps(in: appDirectories)
        self.apps = found
        self.lastDirMtimes = Self.snapshotMtimes(for: appDirectories)
        self.lastAppScanAt = Date()
        startWatchingAppDirectories()
    }

    func reloadAppsIfNeeded() {
        let currentMtimes = Self.snapshotMtimes(for: appDirectories)
        let mtimeChanged = currentMtimes != lastDirMtimes
        let expired = Date().timeIntervalSince(lastAppScanAt) >= 60
        guard mtimeChanged || expired else { return }
        scheduleAppReload(delay: 0)
    }

    private func startWatchingAppDirectories() {
        for dir in appDirectories where dirWatchers[dir] == nil {
            let fd = open(dir, O_EVTONLY)
            guard fd >= 0 else { continue }
            let source = DispatchSource.makeFileSystemObjectSource(
                fileDescriptor: fd,
                eventMask: [.write, .rename, .delete],
                queue: watchQueue
            )
            source.setEventHandler { [weak self] in
                self?.scheduleAppReload(delay: 0.3)
            }
            source.setCancelHandler {
                close(fd)
            }
            dirWatchers[dir] = source
            source.resume()
        }
    }

    private func scheduleAppReload(delay: TimeInterval) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.reloadDebounceWork?.cancel()
            let dirs = self.appDirectories
            let work = DispatchWorkItem { [weak self] in
                self?.watchQueue.async {
                    let found = Self.scanApps(in: dirs)
                    let mtimes = Self.snapshotMtimes(for: dirs)
                    DispatchQueue.main.async { [weak self] in
                        guard let self else { return }
                        self.apps = found
                        self.lastDirMtimes = mtimes
                        self.lastAppScanAt = Date()
                        self.startWatchingAppDirectories()
                        self.onAppsReloaded?()
                    }
                }
            }
            self.reloadDebounceWork = work
            if delay > 0 {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
            } else {
                work.perform()
            }
        }
    }

    private static func snapshotMtimes(for dirs: [String]) -> [String: Date] {
        let fm = FileManager.default
        var map: [String: Date] = [:]
        for dir in dirs {
            if let attrs = try? fm.attributesOfItem(atPath: dir),
               let mtime = attrs[.modificationDate] as? Date {
                map[dir] = mtime
            }
        }
        return map
    }

    private static func scanApps(in dirs: [String]) -> [AppEntry] {
        let fm = FileManager.default
        var seen = Set<String>()
        var found: [AppEntry] = []

        for dir in dirs {
            guard let items = try? fm.contentsOfDirectory(atPath: dir) else { continue }
            for name in items {
                let fullPath = (dir as NSString).appendingPathComponent(name)
                if name.hasSuffix(".app") {
                    let url = URL(fileURLWithPath: fullPath)
                    let display = (name as NSString).deletingPathExtension
                    if seen.insert(url.path).inserted {
                        found.append(makeAppEntry(display: display, url: url))
                    }
                } else {
                    // Check one level deep (e.g. /Applications/Utilities or app suites)
                    var isDir: ObjCBool = false
                    if fm.fileExists(atPath: fullPath, isDirectory: &isDir), isDir.boolValue,
                       let subItems = try? fm.contentsOfDirectory(atPath: fullPath) {
                        for sub in subItems where sub.hasSuffix(".app") {
                            let subPath = (fullPath as NSString).appendingPathComponent(sub)
                            let url = URL(fileURLWithPath: subPath)
                            let display = (sub as NSString).deletingPathExtension
                            if seen.insert(url.path).inserted {
                                found.append(makeAppEntry(display: display, url: url))
                            }
                        }
                    }
                }
            }
        }
        return found
    }

    private static func localizedDisplayName(at path: String, fallback: String) -> String {
        if let md = MDItemCreate(nil, path as CFString),
           let raw = MDItemCopyAttribute(md, kMDItemDisplayName) as? String {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                return trimmed.hasSuffix(".app") ? String(trimmed.dropLast(4)) : trimmed
            }
        }
        return fallback
    }

    private static func pinyinTerms(for text: String) -> (joined: String, initials: String)? {
        guard text.range(of: "\\p{Han}", options: .regularExpression) != nil else { return nil }
        let mutable = NSMutableString(string: text) as CFMutableString
        guard CFStringTransform(mutable, nil, kCFStringTransformToLatin, false) else { return nil }
        CFStringTransform(mutable, nil, kCFStringTransformStripDiacritics, false)
        let latin = (mutable as String).lowercased()
        let syllables = latin.split { !$0.isLetter && !$0.isNumber }.map(String.init)
        guard !syllables.isEmpty else { return nil }
        let joined = syllables.joined()
        let initials = syllables.compactMap { $0.first }.map(String.init).joined()
        return (joined, initials)
    }

    private static func makeAppEntry(display fileStem: String, url: URL) -> AppEntry {
        let localized = localizedDisplayName(at: url.path, fallback: fileStem)
        var terms: [(lower: String, initials: String)] = []
        var seenTerms = Set<String>()

        func addTerm(_ raw: String) {
            let lower = raw.lowercased()
            guard !lower.isEmpty, seenTerms.insert(lower).inserted else { return }
            let parts = lower.split { !$0.isLetter && !$0.isNumber }
            let initials = parts.compactMap { $0.first }.map(String.init).joined()
            terms.append((lower, initials))
            if let py = pinyinTerms(for: raw), seenTerms.insert(py.joined).inserted {
                terms.append((py.joined, py.initials))
            }
        }

        addTerm(localized)
        addTerm(fileStem)
        return AppEntry(name: localized, lowerName: localized.lowercased(), searchTerms: terms, url: url)
    }

    func mathItemIfMatched(query: String) -> SearchItem? {
        guard let res = MathCalculator.evaluate(query) else { return nil }
        return SearchItem(
            title: "= \(res.formattedValue)",
            subtitle: "\(res.expression)  ·  Enter 复制 \(res.copyValue)",
            icon: calcIcon,
            kind: .copyText(res.copyValue)
        )
    }

    func currencyItemIfMatched(query: String, onRatesReady: @escaping () -> Void) -> SearchItem? {
        if let conv = currency.convert(query) {
            let fromName = CurrencyConverter.displayName(for: conv.fromCode)
            let toName = CurrencyConverter.displayName(for: conv.toCode)
            return SearchItem(
                title: "≈ \(conv.formattedResult) \(toName)",
                subtitle: "\(conv.formattedAmount) \(fromName)  ·  1 \(conv.fromCode) ≈ \(conv.formattedRate) \(conv.toCode)  ·  Enter 复制 \(conv.copyValue)",
                icon: currencyIcon,
                kind: .copyText(conv.copyValue)
            )
        }
        if !currency.hasRates && currency.looksLikeCurrencyQuery(query) {
            currency.refreshIfNeeded(force: true, completion: onRatesReady)
            return SearchItem(
                title: "正在获取最新汇率…",
                subtitle: query,
                icon: currencyIcon,
                kind: .status
            )
        }
        return nil
    }

    func quickToolItems(for query: String) -> [SearchItem] {
        QuickTools.match(query: query)
    }

    func settingsItemIfMatched(query: String) -> SearchItem? {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let triggers = ["设置", "偏好", "quickbar", "settings", "prefs", "preferences", "config"]
        guard triggers.contains(where: { $0.hasPrefix(q) || q == $0 }), q.count >= 2 else {
            return nil
        }
        return SearchItem(
            title: "打开 QuickBar 设置",
            subtitle: "调整翻译来源、快捷键与菜单栏图标显示 (⌘,)",
            icon: settingsIcon,
            kind: .openSettings
        )
    }

    func searchApps(query: String, limit: Int = 5) -> [SearchItem] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return [] }

        var scored: [(Int, AppEntry)] = []
        for app in apps {
            var bestScore: Int?
            for term in app.searchTerms {
                let s: Int?
                if term.lower == q {
                    s = 1000
                } else if term.lower.hasPrefix(q) {
                    s = 800 - term.lower.count
                } else if !term.initials.isEmpty && term.initials.hasPrefix(q) {
                    s = 700 - term.lower.count
                } else if term.lower.contains(q) {
                    s = 500 - term.lower.count
                } else if isSubsequence(q, of: term.lower) {
                    s = 300 - term.lower.count
                } else {
                    s = nil
                }
                if let s, bestScore == nil || s > bestScore! {
                    bestScore = s
                }
            }
            guard let matchScore = bestScore else { continue }
            let freqBonus = min((usage[app.url.path] ?? 0) * 25, 250)
            scored.append((matchScore + freqBonus, app))
        }

        scored.sort {
            if $0.0 != $1.0 { return $0.0 > $1.0 }
            return $0.1.lowerName < $1.1.lowerName
        }

        return scored.prefix(limit).map { _, app in
            SearchItem(
                title: app.name,
                subtitle: app.url.path,
                icon: NSWorkspace.shared.icon(forFile: app.url.path),
                kind: .app(app.url)
            )
        }
    }

    func googleSearchItem(for query: String) -> SearchItem {
        SearchItem(
            title: "用 Chrome 搜索 “\(query)”",
            subtitle: "Google 搜索",
            icon: chromeIcon,
            kind: .googleSearch(query)
        )
    }

    func stopFileSearch() {
        for token in fileObserverTokens {
            NotificationCenter.default.removeObserver(token)
        }
        fileObserverTokens.removeAll()
        if let q = fileQuery {
            q.stop()
            fileQuery = nil
        }
    }

    func searchFiles(query: String, limit: Int = 5, completion: @escaping ([SearchItem]) -> Void) {
        stopFileSearch()
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2 else {
            completion([])
            return
        }

        let mdq = NSMetadataQuery()
        mdq.searchScopes = [NSMetadataQueryUserHomeScope]
        mdq.predicate = NSPredicate(
            format: "kMDItemDisplayName LIKE[cd] %@ AND kMDItemContentType != 'com.apple.application-bundle'",
            "*\(trimmed)*"
        )
        mdq.sortDescriptors = [NSSortDescriptor(key: kMDItemContentModificationDate as String, ascending: false)]

        let home = NSHomeDirectory()
        let collect: () -> Void = { [weak self, weak mdq] in
            guard let self, let mdq else { return }
            mdq.disableUpdates()
            var items: [SearchItem] = []
            let count = min(mdq.resultCount, 40)
            for i in 0..<count {
                guard let mdItem = mdq.result(at: i) as? NSMetadataItem,
                      let path = mdItem.value(forAttribute: kMDItemPath as String) as? String else {
                    continue
                }
                if path.contains("/Library/") || path.contains("/.") || path.hasSuffix(".app") {
                    continue
                }
                let url = URL(fileURLWithPath: path)
                let displayName = (mdItem.value(forAttribute: kMDItemDisplayName as String) as? String) ?? url.lastPathComponent
                let shortPath = path.hasPrefix(home) ? "~" + path.dropFirst(home.count) : path
                items.append(SearchItem(
                    title: displayName,
                    subtitle: shortPath,
                    icon: NSWorkspace.shared.icon(forFile: path),
                    kind: .file(url)
                ))
                if items.count >= limit { break }
            }
            self.stopFileSearch()
            completion(items)
        }

        let finishToken = NotificationCenter.default.addObserver(
            forName: .NSMetadataQueryDidFinishGathering,
            object: mdq,
            queue: .main
        ) { _ in collect() }

        fileObserverTokens = [finishToken]
        fileQuery = mdq
        mdq.start()
    }

    func recordAppLaunch(_ url: URL) {
        usage[url.path, default: 0] += 1
        ConfigStore.bumpUsage(for: url.path)
    }

    static func googleSearchURL(for query: String) -> URL? {
        var comps = URLComponents(string: "https://www.google.com/search")
        comps?.queryItems = [URLQueryItem(name: "q", value: query)]
        return comps?.url
    }

    func openGoogleInChrome(_ query: String) {
        guard let url = Self.googleSearchURL(for: query) else { return }
        if FileManager.default.fileExists(atPath: Self.chromeURL.path) {
            NSWorkspace.shared.open([url], withApplicationAt: Self.chromeURL, configuration: NSWorkspace.OpenConfiguration())
        } else {
            NSWorkspace.shared.open(url)
        }
    }

    private func isSubsequence(_ needle: String, of haystack: String) -> Bool {
        var idx = haystack.startIndex
        for ch in needle {
            guard let found = haystack[idx...].firstIndex(of: ch) else { return false }
            idx = haystack.index(after: found)
        }
        return true
    }
}
