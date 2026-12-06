import CryptoKit
import Foundation

struct TranslationEntry {
    let title: String
    let subtitle: String
    let copyText: String
    let speakText: String
}

final class YoudaoTranslator {
    private var currentTask: URLSessionDataTask?

    func cancel() {
        currentTask?.cancel()
        currentTask = nil
    }

    func translate(_ rawQuery: String, appKey: String, secret: String, completion: @escaping ([TranslationEntry]) -> Void) {
        cancel()
        let query = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else {
            completion([])
            return
        }
        guard !appKey.isEmpty, !secret.isEmpty else {
            completion([TranslationEntry(
                title: "未配置有道 API Key / Secret",
                subtitle: "点击菜单栏 QuickBar → 编辑配置文件，填入后点击「重载配置」",
                copyText: "",
                speakText: ""
            )])
            return
        }

        let isChinese = query.range(of: "\\p{Han}", options: .regularExpression) != nil
        let fromLang = isChinese ? "zh-CHS" : "auto"
        let toLang = isChinese ? "en" : "zh-CHS"
        let salt = String(Int.random(in: 1000...999999))
        let sign = md5Hex("\(appKey)\(query)\(salt)\(secret)")

        var comps = URLComponents(string: "https://openapi.youdao.com/api")!
        comps.queryItems = [
            URLQueryItem(name: "q", value: query),
            URLQueryItem(name: "from", value: fromLang),
            URLQueryItem(name: "to", value: toLang),
            URLQueryItem(name: "appKey", value: appKey),
            URLQueryItem(name: "salt", value: salt),
            URLQueryItem(name: "sign", value: sign),
        ]

        guard let url = comps.url else {
            completion([])
            return
        }

        let task = URLSession.shared.dataTask(with: url) { data, _, error in
            if let nsErr = error as NSError?, nsErr.code == NSURLErrorCancelled {
                return
            }
            guard let data else {
                let msg = error?.localizedDescription ?? "网络请求失败"
                DispatchQueue.main.async {
                    completion([TranslationEntry(title: "翻译请求失败", subtitle: msg, copyText: "", speakText: "")])
                }
                return
            }
            let entries = Self.parseResponse(data: data, original: query, isChinese: isChinese)
            DispatchQueue.main.async {
                completion(entries)
            }
        }
        currentTask = task
        task.resume()
    }

    private func md5Hex(_ string: String) -> String {
        let digest = Insecure.MD5.hash(data: Data(string.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private static func parseResponse(data: Data, original: String, isChinese: Bool) -> [TranslationEntry] {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return [TranslationEntry(title: "翻译解析失败", subtitle: "接口返回非 JSON 数据", copyText: "", speakText: "")]
        }
        if let errCode = json["errorCode"] as? String, errCode != "0" {
            return [TranslationEntry(title: "有道翻译出错 (码: \(errCode))", subtitle: errorMessage(for: errCode), copyText: "", speakText: "")]
        }

        var results: [TranslationEntry] = []

        if let translations = json["translation"] as? [String], let first = translations.first, !first.isEmpty {
            let speak = isChinese ? first : original
            results.append(TranslationEntry(title: first, subtitle: original, copyText: first, speakText: speak))
        }

        if let basic = json["basic"] as? [String: Any] {
            var phoneticParts: [String] = []
            if let us = basic["us-phonetic"] as? String, !us.isEmpty { phoneticParts.append("美 /\(us)/") }
            if let uk = basic["uk-phonetic"] as? String, !uk.isEmpty { phoneticParts.append("英 /\(uk)/") }
            if phoneticParts.isEmpty, let p = basic["phonetic"] as? String, !p.isEmpty {
                phoneticParts.append("/\(p)/")
            }
            if !phoneticParts.isEmpty {
                let speak = isChinese ? (results.first?.copyText ?? original) : original
                results.append(TranslationEntry(
                    title: phoneticParts.joined(separator: "  "),
                    subtitle: "⌘+Enter 朗读发音",
                    copyText: phoneticParts.joined(separator: " "),
                    speakText: speak
                ))
            }
            if let explains = basic["explains"] as? [String] {
                for exp in explains.prefix(4) {
                    let speak = isChinese ? exp : original
                    results.append(TranslationEntry(title: exp, subtitle: "基本释义", copyText: exp, speakText: speak))
                }
            }
        }

        if let webs = json["web"] as? [[String: Any]] {
            for w in webs.prefix(3) {
                guard let key = w["key"] as? String,
                      let vals = w["value"] as? [String],
                      !vals.isEmpty else { continue }
                let joined = vals.joined(separator: ", ")
                let speak = isChinese ? vals[0] : key
                results.append(TranslationEntry(title: joined, subtitle: "网络释义 · \(key)", copyText: vals[0], speakText: speak))
            }
        }

        if results.isEmpty {
            results.append(TranslationEntry(title: "未找到翻译结果", subtitle: original, copyText: original, speakText: original))
        }
        return results
    }

    private static func errorMessage(for code: String) -> String {
        switch code {
        case "108": return "应用 ID (appKey) 无效"
        case "110": return "无相关服务的有效实例"
        case "202": return "签名校验失败，请检查 appKey / secret"
        case "401": return "账户已欠费"
        case "411": return "访问频率受限"
        default: return "请检查有道智云控制台错误码 \(code)"
        }
    }
}
