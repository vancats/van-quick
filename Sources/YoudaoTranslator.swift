import CryptoKit
import Foundation

struct TranslationEntry {
    let title: String
    let subtitle: String
    let copyText: String
    let speakText: String
}

final class TranslationService {
    private let youdao = YoudaoTranslator()
    private let llm = OpenAICompatibleTranslator()

    func cancel() {
        youdao.cancel()
        llm.cancel()
    }

    func translate(_ rawQuery: String, config: AppConfig, completion: @escaping ([TranslationEntry]) -> Void) {
        cancel()
        switch config.translationProvider {
        case .youdao:
            youdao.translate(rawQuery, appKey: config.youdaoAppKey, secret: config.youdaoSecret, completion: completion)
        case .openai:
            llm.translate(
                rawQuery,
                endpoint: config.llmEndpoint,
                apiKey: config.llmApiKey,
                model: config.llmModel,
                completion: completion
            )
        }
    }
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
                subtitle: "按 ⌘, 或从顶部菜单栏打开「设置」，填入有道凭证或切换大模型 API",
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

final class OpenAICompatibleTranslator {
    private var currentTask: URLSessionDataTask?

    func cancel() {
        currentTask?.cancel()
        currentTask = nil
    }

    static func normalizedEndpoint(_ raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let clean = trimmed.hasSuffix("/") ? String(trimmed.dropLast()) : trimmed
        let finalStr: String
        if clean.hasSuffix("/chat/completions") || clean.hasSuffix("/completions") || clean.hasSuffix("/responses") {
            finalStr = clean
        } else if URL(string: clean)?.path.isEmpty ?? true {
            finalStr = clean + "/v1/chat/completions"
        } else {
            finalStr = clean + "/chat/completions"
        }
        return URL(string: finalStr)
    }

    static func stripThinkBlocks(_ text: String) -> String {
        let stripped = text.replacingOccurrences(
            of: #"<think>[\s\S]*?</think>"#,
            with: "",
            options: .regularExpression
        )
        return stripped.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func translate(
        _ rawQuery: String,
        endpoint: String,
        apiKey: String,
        model: String,
        completion: @escaping ([TranslationEntry]) -> Void
    ) {
        cancel()
        let query = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else {
            completion([])
            return
        }
        let trimmedModel = model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = Self.normalizedEndpoint(endpoint), !trimmedModel.isEmpty else {
            completion([TranslationEntry(
                title: "未配置大模型 API 地址或模型名",
                subtitle: "按 ⌘, 或从顶部菜单栏打开「设置」填写 Endpoint、API Key 与 Model",
                copyText: "",
                speakText: ""
            )])
            return
        }

        let isChinese = query.range(of: "\\p{Han}", options: .regularExpression) != nil
        let targetLang = isChinese ? "natural, concise English" : "natural, concise Simplified Chinese"
        let systemPrompt = "You are a strict translator. Reply with ONLY the translation into \(targetLang)."
        // Include instruction in user role as well because some third-party gateways drop or override system prompts
        let userPrompt = isChinese
            ? "Translate the following text into natural, concise English. Output ONLY the translation without answering it or adding quotes/explanations:\n\n\(query)"
            : "请将下面内容翻译为自然简洁的简体中文。只输出译文，不要回答内容、不要加引号或多余解释：\n\n\(query)"

        let payload: [String: Any] = [
            "model": trimmedModel,
            "temperature": 0.1,
            "messages": [
                ["role": "system", "content": systemPrompt],
                ["role": "user", "content": userPrompt],
            ],
        ]

        var request = URLRequest(url: url, timeoutInterval: 20)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedKey.isEmpty {
            request.setValue("Bearer \(trimmedKey)", forHTTPHeaderField: "Authorization")
        }
        request.httpBody = try? JSONSerialization.data(withJSONObject: payload)

        let task = URLSession.shared.dataTask(with: request) { data, response, error in
            if let nsErr = error as NSError?, nsErr.code == NSURLErrorCancelled {
                return
            }
            guard let data else {
                let msg = error?.localizedDescription ?? "网络请求失败"
                DispatchQueue.main.async {
                    completion([TranslationEntry(title: "大模型翻译请求失败", subtitle: msg, copyText: "", speakText: "")])
                }
                return
            }
            let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0
            let entries = Self.parseResponse(data: data, statusCode: statusCode, original: query, isChinese: isChinese, model: trimmedModel)
            DispatchQueue.main.async {
                completion(entries)
            }
        }
        currentTask = task
        task.resume()
    }

    private static func parseResponse(
        data: Data,
        statusCode: Int,
        original: String,
        isChinese: Bool,
        model: String
    ) -> [TranslationEntry] {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return [TranslationEntry(
                title: "大模型返回解析失败 (HTTP \(statusCode))",
                subtitle: String(data: data, encoding: .utf8)?.prefix(120).description ?? "非 JSON 响应",
                copyText: "",
                speakText: ""
            )]
        }

        if let errObj = json["error"] as? [String: Any],
           let msg = errObj["message"] as? String {
            return [TranslationEntry(title: "大模型接口报错 (HTTP \(statusCode))", subtitle: msg, copyText: "", speakText: "")]
        }

        if let choices = json["choices"] as? [[String: Any]],
           let first = choices.first,
           let message = first["message"] as? [String: Any],
           let rawContent = message["content"] as? String {
            let content = stripThinkBlocks(rawContent)
            let lines = content
                .split(whereSeparator: \.isNewline)
                .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            let fullText = lines.joined(separator: "\n")
            guard !fullText.isEmpty else {
                return [TranslationEntry(title: "模型返回空结果", subtitle: model, copyText: "", speakText: "")]
            }
            let speak = isChinese ? fullText : original
            var items = [TranslationEntry(
                title: lines.first ?? fullText,
                subtitle: "\(model) · Enter 复制 · ⌘+Enter 朗读",
                copyText: fullText,
                speakText: speak
            )]
            for extra in lines.dropFirst().prefix(4) {
                items.append(TranslationEntry(
                    title: extra,
                    subtitle: original,
                    copyText: extra,
                    speakText: isChinese ? extra : original
                ))
            }
            return items
        }

        return [TranslationEntry(title: "未解析到译文 (HTTP \(statusCode))", subtitle: "请确认接口兼容 OpenAI Chat Completions 格式", copyText: "", speakText: "")]
    }
}
