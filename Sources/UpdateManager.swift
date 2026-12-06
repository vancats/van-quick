import AppKit
import CryptoKit
import Foundation

struct ReleaseAssetInfo {
    let name: String
    let apiURL: URL
}

struct ReleaseInfo {
    let version: String
    let tagName: String
    let notes: String
    let zipAsset: ReleaseAssetInfo
    let sha256Asset: ReleaseAssetInfo?
}

enum UpdateCheckOutcome {
    case updateAvailable(ReleaseInfo)
    case upToDate(current: String, latest: String)
    case missingToken
    case error(String)
}

// Strips Authorization header when GitHub redirects private asset downloads to signed S3 URLs
private final class GitHubRedirectDelegate: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        var next = request
        if next.url?.host != "api.github.com" {
            next.setValue(nil, forHTTPHeaderField: "Authorization")
        }
        completionHandler(next)
    }
}

final class UpdateManager {
    private static let lastCheckKey = "QuickBar.lastUpdateCheckTimestamp"
    private static let checkInterval: TimeInterval = 24 * 60 * 60

    private let redirectDelegate = GitHubRedirectDelegate()
    private lazy var session: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 20
        cfg.timeoutIntervalForResource = 120
        return URLSession(configuration: cfg, delegate: redirectDelegate, delegateQueue: nil)
    }()

    private var schedulerTimer: Timer?
    private var isChecking = false
    private var isInstalling = false

    static var currentVersion: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "0.0.0"
    }

    static func compareVersions(_ lhs: String, _ rhs: String) -> ComparisonResult {
        func parts(_ v: String) -> [Int] {
            let clean = v.trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: "^[vV]", with: "", options: .regularExpression)
            return clean.split(separator: ".").map { Int($0) ?? 0 }
        }
        let a = parts(lhs)
        let b = parts(rhs)
        let count = max(a.count, b.count)
        for i in 0..<count {
            let va = i < a.count ? a[i] : 0
            let vb = i < b.count ? b[i] : 0
            if va < vb { return .orderedAscending }
            if va > vb { return .orderedDescending }
        }
        return .orderedSame
    }

    static func sha256Hex(of fileURL: URL) throws -> String {
        let data = try Data(contentsOf: fileURL)
        let digest = SHA256.hash(data: data)
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    func startDailySchedule(configProvider: @escaping () -> AppConfig, onUpdateFound: @escaping (ReleaseInfo) -> Void) {
        schedulerTimer?.invalidate()

        // Slight delay after launch so startup stays instant
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in
            self?.runScheduledCheckIfDue(configProvider: configProvider, onUpdateFound: onUpdateFound)
        }

        // Check hourly whether 24h have elapsed since last check (handles Mac sleep/wake)
        schedulerTimer = Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { [weak self] _ in
            self?.runScheduledCheckIfDue(configProvider: configProvider, onUpdateFound: onUpdateFound)
        }
    }

    private func runScheduledCheckIfDue(configProvider: () -> AppConfig, onUpdateFound: @escaping (ReleaseInfo) -> Void) {
        let cfg = configProvider()
        guard cfg.autoCheckUpdates else { return }
        guard !cfg.githubToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }

        let last = UserDefaults.standard.double(forKey: Self.lastCheckKey)
        let now = Date().timeIntervalSince1970
        guard now - last >= Self.checkInterval else { return }

        checkForUpdates(config: cfg, recordTimestamp: true) { outcome in
            if case .updateAvailable(let release) = outcome {
                onUpdateFound(release)
            }
        }
    }

    func checkForUpdates(
        config: AppConfig,
        recordTimestamp: Bool = true,
        completion: @escaping (UpdateCheckOutcome) -> Void
    ) {
        guard !isChecking else { return }

        let repo = config.updateRepo.trimmingCharacters(in: .whitespacesAndNewlines)
        let token = config.githubToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !repo.isEmpty, repo.contains("/") else {
            DispatchQueue.main.async { completion(.error("更新仓库格式无效，应为 owner/repo")) }
            return
        }
        guard !token.isEmpty else {
            DispatchQueue.main.async { completion(.missingToken) }
            return
        }
        guard let url = URL(string: "https://api.github.com/repos/\(repo)/releases/latest") else {
            DispatchQueue.main.async { completion(.error("无法构造 GitHub Releases URL")) }
            return
        }

        isChecking = true
        var req = URLRequest(url: url)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("QuickBar/\(Self.currentVersion)", forHTTPHeaderField: "User-Agent")

        session.dataTask(with: req) { [weak self] data, response, error in
            defer { self?.isChecking = false }

            if let error {
                DispatchQueue.main.async { completion(.error("网络请求失败：\(error.localizedDescription)")) }
                return
            }
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard let data else {
                DispatchQueue.main.async { completion(.error("空响应 (HTTP \(status))")) }
                return
            }
            if status == 401 || status == 403 {
                DispatchQueue.main.async { completion(.error("GitHub Token 无效或权限不足 (HTTP \(status))，请确认包含 Contents: Read-only")) }
                return
            }
            if status == 404 {
                DispatchQueue.main.async { completion(.error("未找到 Release 或仓库无权访问 (HTTP 404)")) }
                return
            }
            guard status == 200,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let tagName = json["tag_name"] as? String else {
                DispatchQueue.main.async { completion(.error("解析最新版本信息失败 (HTTP \(status))")) }
                return
            }

            if recordTimestamp {
                UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: Self.lastCheckKey)
            }

            let assets = (json["assets"] as? [[String: Any]]) ?? []
            var zipAsset: ReleaseAssetInfo?
            var shaAsset: ReleaseAssetInfo?
            for item in assets {
                guard let name = item["name"] as? String,
                      let urlStr = item["url"] as? String,
                      let assetURL = URL(string: urlStr) else { continue }
                if name.lowercased().hasSuffix(".zip") && zipAsset == nil {
                    zipAsset = ReleaseAssetInfo(name: name, apiURL: assetURL)
                } else if name.lowercased().hasSuffix(".sha256") && shaAsset == nil {
                    shaAsset = ReleaseAssetInfo(name: name, apiURL: assetURL)
                }
            }

            let remoteVer = tagName.replacingOccurrences(of: "^[vV]", with: "", options: .regularExpression)
            let localVer = Self.currentVersion
            let notes = (json["body"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

            if Self.compareVersions(localVer, remoteVer) == .orderedAscending {
                guard let zip = zipAsset else {
                    DispatchQueue.main.async { completion(.error("发现新版本 \(tagName)，但该 Release 缺少 QuickBar.zip 安装包")) }
                    return
                }
                let info = ReleaseInfo(version: remoteVer, tagName: tagName, notes: notes, zipAsset: zip, sha256Asset: shaAsset)
                DispatchQueue.main.async { completion(.updateAvailable(info)) }
            } else {
                DispatchQueue.main.async { completion(.upToDate(current: localVer, latest: remoteVer)) }
            }
        }.resume()
    }

    func downloadAndVerifyAsset(
        release: ReleaseInfo,
        token: String,
        completion: @escaping (Result<URL, Error>) -> Void
    ) {
        let stageDir = FileManager.default.temporaryDirectory.appendingPathComponent("QuickBarUpdate-\(UUID().uuidString)")
        do {
            try FileManager.default.createDirectory(at: stageDir, withIntermediateDirectories: true)
        } catch {
            completion(.failure(error))
            return
        }

        let zipDest = stageDir.appendingPathComponent(release.zipAsset.name)
        downloadAsset(release.zipAsset.apiURL, token: token, to: zipDest) { [weak self] zipRes in
            guard let self else { return }
            switch zipRes {
            case .failure(let err):
                try? FileManager.default.removeItem(at: stageDir)
                completion(.failure(err))
            case .success:
                guard let shaAsset = release.sha256Asset else {
                    completion(.success(zipDest))
                    return
                }
                let shaDest = stageDir.appendingPathComponent(shaAsset.name)
                self.downloadAsset(shaAsset.apiURL, token: token, to: shaDest) { shaRes in
                    switch shaRes {
                    case .failure(let err):
                        try? FileManager.default.removeItem(at: stageDir)
                        completion(.failure(err))
                    case .success:
                        do {
                            let expectedRaw = try String(contentsOf: shaDest, encoding: .utf8)
                            let expected = expectedRaw.split { $0.isWhitespace }.first.map(String.init)?.lowercased() ?? ""
                            let actual = try Self.sha256Hex(of: zipDest).lowercased()
                            guard !expected.isEmpty, expected == actual else {
                                try? FileManager.default.removeItem(at: stageDir)
                                completion(.failure(NSError(domain: "QuickBarUpdate", code: 2, userInfo: [
                                    NSLocalizedDescriptionKey: "安装包 SHA256 校验失败，已中止更新"
                                ])))
                                return
                            }
                            completion(.success(zipDest))
                        } catch {
                            try? FileManager.default.removeItem(at: stageDir)
                            completion(.failure(error))
                        }
                    }
                }
            }
        }
    }

    func installUpdate(release: ReleaseInfo, token: String, onError: @escaping (String) -> Void) {
        guard !isInstalling else { return }
        isInstalling = true

        downloadAndVerifyAsset(release: release, token: token) { [weak self] result in
            guard let self else { return }
            switch result {
            case .failure(let err):
                self.isInstalling = false
                DispatchQueue.main.async { onError(err.localizedDescription) }
            case .success(let zipURL):
                let stageDir = zipURL.deletingLastPathComponent()
                let extractDir = stageDir.appendingPathComponent("extracted")
                do {
                    try FileManager.default.createDirectory(at: extractDir, withIntermediateDirectories: true)
                    try self.runProcess("/usr/bin/ditto", ["-xk", zipURL.path, extractDir.path])

                    let newAppURL = extractDir.appendingPathComponent("QuickBar.app")
                    guard FileManager.default.fileExists(atPath: newAppURL.path) else {
                        throw NSError(domain: "QuickBarUpdate", code: 3, userInfo: [
                            NSLocalizedDescriptionKey: "压缩包中未找到 QuickBar.app"
                        ])
                    }

                    // Verify signature and bundle ID before replacing current app
                    try self.runProcess("/usr/bin/codesign", ["--verify", "--deep", "--strict", newAppURL.path])
                    let newBundle = Bundle(url: newAppURL)
                    guard newBundle?.bundleIdentifier == "me.vancats.quickbar" else {
                        throw NSError(domain: "QuickBarUpdate", code: 4, userInfo: [
                            NSLocalizedDescriptionKey: "安装包 Bundle ID 不匹配，已中止更新"
                        ])
                    }

                    let targetPath = Bundle.main.bundlePath.hasSuffix(".app")
                        ? Bundle.main.bundlePath
                        : "/Applications/QuickBar.app"
                    try self.launchReplacementScript(newAppPath: newAppURL.path, targetAppPath: targetPath, stageDir: stageDir.path)

                    DispatchQueue.main.async {
                        NSApp.terminate(nil)
                    }
                } catch {
                    self.isInstalling = false
                    try? FileManager.default.removeItem(at: stageDir)
                    DispatchQueue.main.async { onError(error.localizedDescription) }
                }
            }
        }
    }

    private func downloadAsset(_ url: URL, token: String, to destination: URL, completion: @escaping (Result<Void, Error>) -> Void) {
        var req = URLRequest(url: url)
        req.setValue("application/octet-stream", forHTTPHeaderField: "Accept")
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("QuickBar/\(Self.currentVersion)", forHTTPHeaderField: "User-Agent")

        session.downloadTask(with: req) { tempURL, response, error in
            if let error {
                completion(.failure(error))
                return
            }
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard status == 200, let tempURL else {
                completion(.failure(NSError(domain: "QuickBarUpdate", code: status, userInfo: [
                    NSLocalizedDescriptionKey: "下载更新资源失败 (HTTP \(status))"
                ])))
                return
            }
            do {
                try? FileManager.default.removeItem(at: destination)
                try FileManager.default.moveItem(at: tempURL, to: destination)
                completion(.success(()))
            } catch {
                completion(.failure(error))
            }
        }.resume()
    }

    private func runProcess(_ executable: String, _ arguments: [String]) throws {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: executable)
        proc.arguments = arguments
        let errPipe = Pipe()
        proc.standardError = errPipe
        try proc.run()
        proc.waitUntilExit()
        if proc.terminationStatus != 0 {
            let errText = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            throw NSError(domain: "QuickBarUpdate", code: Int(proc.terminationStatus), userInfo: [
                NSLocalizedDescriptionKey: "\(URL(fileURLWithPath: executable).lastPathComponent) 执行失败：\(errText.trimmingCharacters(in: .whitespacesAndNewlines))"
            ])
        }
    }

    private func launchReplacementScript(newAppPath: String, targetAppPath: String, stageDir: String) throws {
        let scriptURL = FileManager.default.temporaryDirectory.appendingPathComponent("quickbar-apply-\(UUID().uuidString).sh")
        let pid = ProcessInfo.processInfo.processIdentifier
        let backupPath = "\(stageDir)/QuickBar.old.app"
        let plistPath = LaunchAtLoginStore.plistURL.path

        let script = """
        #!/bin/bash
        set -euo pipefail
        PID=\(pid)
        NEW_APP="\(newAppPath)"
        TARGET_APP="\(targetAppPath)"
        BACKUP_APP="\(backupPath)"
        STAGE_DIR="\(stageDir)"
        PLIST="\(plistPath)"
        UID_NUM="$(id -u)"

        for _ in $(seq 1 50); do
          if ! kill -0 "$PID" 2>/dev/null; then break; fi
          sleep 0.1
        done

        if [ -e "$TARGET_APP" ]; then
          mv "$TARGET_APP" "$BACKUP_APP"
        fi

        if ! mv "$NEW_APP" "$TARGET_APP"; then
          [ -e "$BACKUP_APP" ] && mv "$BACKUP_APP" "$TARGET_APP"
          exit 1
        fi

        xattr -cr "$TARGET_APP" 2>/dev/null || true
        /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$TARGET_APP" 2>/dev/null || true

        if [ -f "$PLIST" ]; then
          launchctl bootout "gui/$UID_NUM/me.vancats.quickbar" 2>/dev/null || true
          sleep 0.5
          launchctl bootstrap "gui/$UID_NUM" "$PLIST" 2>/dev/null || open "$TARGET_APP"
        else
          open "$TARGET_APP"
        fi

        rm -rf "$STAGE_DIR" "$0"
        """
        try script.write(to: scriptURL, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: scriptURL.path)

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/bash")
        proc.arguments = ["-c", "nohup \"\(scriptURL.path)\" >/dev/null 2>&1 &"]
        try proc.run()
    }
}
