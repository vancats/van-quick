import Foundation

struct CurrencyConversion {
    let amount: Double
    let fromCode: String
    let toCode: String
    let resultValue: Double
    let unitRate: Double
    let formattedResult: String
    let copyValue: String
    let formattedAmount: String
    let formattedRate: String
}

struct CurrencyCache: Codable {
    let fetchedAt: TimeInterval
    let rates: [String: Double] // Base: USD
}

final class CurrencyConverter {
    static let ratesURL: URL = ConfigStore.supportDir.appendingPathComponent("rates.json")
    private static let apiURL = URL(string: "https://open.er-api.com/v6/latest/USD")!
    private static let cacheTTL: TimeInterval = 12 * 60 * 60

    private var rates: [String: Double] = [:]
    private var fetchedAt: TimeInterval = 0
    private var isFetching = false
    private var pendingCallbacks: [() -> Void] = []

    // Chinese names, symbols, and common shorthands -> ISO 4217 code
    private static let aliasToCode: [String: String] = [
        // CNY
        "人民币": "CNY", "人名币": "CNY", "元": "CNY", "块": "CNY", "rmb": "CNY", "cny": "CNY",
        // USD
        "美元": "USD", "美金": "USD", "美刀": "USD", "刀": "USD", "usd": "USD", "$": "USD", "us$": "USD",
        // TRY (Turkish Lira)
        "里拉": "TRY", "土耳其里拉": "TRY", "土里拉": "TRY", "try": "TRY", "₺": "TRY",
        // EUR
        "欧元": "EUR", "欧": "EUR", "eur": "EUR", "€": "EUR",
        // JPY
        "日元": "JPY", "日币": "JPY", "円": "JPY", "jpy": "JPY",
        // HKD
        "港币": "HKD", "港元": "HKD", "hkd": "HKD", "hk$": "HKD",
        // GBP
        "英镑": "GBP", "镑": "GBP", "gbp": "GBP", "£": "GBP",
        // KRW
        "韩元": "KRW", "韩币": "KRW", "krw": "KRW", "₩": "KRW",
        // TWD
        "新台币": "TWD", "台币": "TWD", "twd": "TWD", "nt$": "TWD",
        // AUD / CAD / SGD / NZD / CHF
        "澳元": "AUD", "澳币": "AUD", "aud": "AUD",
        "加元": "CAD", "加币": "CAD", "cad": "CAD",
        "新加坡元": "SGD", "新币": "SGD", "坡币": "SGD", "sgd": "SGD",
        "新西兰元": "NZD", "纽币": "NZD", "nzd": "NZD",
        "瑞士法郎": "CHF", "瑞郎": "CHF", "chf": "CHF",
        // Asian & other common currencies
        "泰铢": "THB", "铢": "THB", "thb": "THB",
        "林吉特": "MYR", "马币": "MYR", "myr": "MYR",
        "越南盾": "VND", "vnd": "VND",
        "卢比": "INR", "印度卢比": "INR", "inr": "INR",
        "卢布": "RUB", "俄罗斯卢布": "RUB", "rub": "RUB",
        "印尼盾": "IDR", "idr": "IDR",
        "比索": "PHP", "菲律宾比索": "PHP", "php": "PHP",
        "墨西哥比索": "MXN", "mxn": "MXN",
        "迪拉姆": "AED", "aed": "AED",
        "里亚尔": "SAR", "sar": "SAR",
        "雷亚尔": "BRL", "brl": "BRL",
        "澳门元": "MOP", "澳门币": "MOP", "mop": "MOP",
        "瑞典克朗": "SEK", "sek": "SEK",
        "挪威克朗": "NOK", "nok": "NOK",
        "丹麦克朗": "DKK", "dkk": "DKK",
        "兹罗提": "PLN", "pln": "PLN",
        "福林": "HUF", "huf": "HUF",
        "捷克克朗": "CZK", "czk": "CZK",
        "谢克尔": "ILS", "ils": "ILS",
        "兰特": "ZAR", "zar": "ZAR",
        "埃及镑": "EGP", "egp": "EGP",
        "阿根廷比索": "ARS", "ars": "ARS",
    ]

    private static let codeToChineseName: [String: String] = [
        "CNY": "人民币", "USD": "美元", "TRY": "土耳其里拉", "EUR": "欧元",
        "JPY": "日元", "HKD": "港币", "GBP": "英镑", "KRW": "韩元",
        "TWD": "新台币", "AUD": "澳元", "CAD": "加元", "SGD": "新加坡元",
        "NZD": "新西兰元", "CHF": "瑞士法郎", "THB": "泰铢", "MYR": "林吉特",
        "VND": "越南盾", "INR": "印度卢比", "RUB": "卢布", "IDR": "印尼盾",
        "PHP": "菲律宾比索", "MXN": "墨西哥比索", "AED": "迪拉姆", "SAR": "里亚尔",
        "BRL": "雷亚尔", "MOP": "澳门元", "SEK": "瑞典克朗", "NOK": "挪威克朗",
        "DKK": "丹麦克朗", "PLN": "兹罗提", "HUF": "福林", "CZK": "捷克克朗",
        "ILS": "谢克尔", "ZAR": "兰特", "EGP": "埃及镑", "ARS": "阿根廷比索",
    ]

    init() {
        loadCache()
        refreshIfNeeded(completion: nil)
    }

    var hasRates: Bool { !rates.isEmpty }

    static func displayName(for code: String) -> String {
        if let zh = codeToChineseName[code] {
            return "\(zh) (\(code))"
        }
        return code
    }

    static func parseQuery(_ raw: String, knownCodes: Set<String> = []) -> (amount: Double, from: String, to: String)? {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return nil }

        // Handle leading currency symbol like "$100" or "€50 to cny"
        var working = s
        var leadingSymbolCode: String?
        let leadingSymbols: [(String, String)] = [
            ("US$", "USD"), ("us$", "USD"), ("HK$", "HKD"), ("hk$", "HKD"), ("NT$", "TWD"), ("nt$", "TWD"),
            ("$", "USD"), ("€", "EUR"), ("£", "GBP"), ("₩", "KRW"), ("₺", "TRY"),
        ]
        for (sym, code) in leadingSymbols {
            if working.hasPrefix(sym) {
                let rest = String(working.dropFirst(sym.count)).trimmingCharacters(in: .whitespaces)
                if let first = rest.first, first.isNumber {
                    leadingSymbolCode = code
                    working = rest
                    break
                }
            }
        }

        // Extract leading numeric amount (supports decimals and commas)
        let chars = Array(working)
        var i = 0
        var dotCount = 0
        while i < chars.count && (chars[i].isNumber || chars[i] == "." || chars[i] == ",") {
            if chars[i] == "." { dotCount += 1 }
            if dotCount > 1 { return nil }
            i += 1
        }
        guard i > 0 else { return nil }
        let numStr = String(chars[0..<i]).replacingOccurrences(of: ",", with: "")
        guard let amount = Double(numStr), amount.isFinite, amount >= 0 else { return nil }

        let tail = String(chars[i...]).trimmingCharacters(in: .whitespacesAndNewlines)

        if let symCode = leadingSymbolCode {
            if tail.isEmpty {
                let target = symCode == "CNY" ? "USD" : "CNY"
                return (amount, symCode, target)
            }
            let cleanedTarget = stripLeadingConnector(tail)
            guard let targetCode = resolveCode(cleanedTarget, knownCodes: knownCodes) else { return nil }
            return (amount, symCode, targetCode)
        }

        guard !tail.isEmpty else { return nil }

        // Direct single-currency match: e.g. "100美元", "100里拉", "100 usd"
        if let fromCode = resolveCode(tail, knownCodes: knownCodes) {
            let target = fromCode == "CNY" ? "USD" : "CNY"
            return (amount, fromCode, target)
        }

        // Two-currency match with connector: e.g. "100 usd to jpy", "100美元换日元", "100里拉转美元", "500 港币 人民币"
        let separators = [" to ", " in ", " -> ", " => ", "=", "换算成", "换成", "转为", "转成", "兑", "换", "转", "到"]
        let lowerTail = tail.lowercased()
        for sep in separators {
            if let range = lowerTail.range(of: sep) {
                let leftPart = String(tail[..<range.lowerBound]).trimmingCharacters(in: .whitespaces)
                let rightPart = String(tail[range.upperBound...]).trimmingCharacters(in: .whitespaces)
                if let fromCode = resolveCode(leftPart, knownCodes: knownCodes),
                   let toCode = resolveCode(rightPart, knownCodes: knownCodes) {
                    return (amount, fromCode, toCode)
                }
            }
        }

        // Space-separated pair: e.g. "100 usd jpy" or "100 美元 日元"
        let parts = tail.split { $0.isWhitespace }.map(String.init)
        if parts.count == 2,
           let fromCode = resolveCode(parts[0], knownCodes: knownCodes),
           let toCode = resolveCode(parts[1], knownCodes: knownCodes) {
            return (amount, fromCode, toCode)
        }

        return nil
    }

    private static func stripLeadingConnector(_ s: String) -> String {
        var text = s.trimmingCharacters(in: .whitespaces)
        let prefixes = ["to ", "in ", "->", "=>", "=", "换算成", "换成", "转为", "转成", "兑", "换", "转", "到"]
        let lower = text.lowercased()
        for p in prefixes {
            if lower.hasPrefix(p) {
                text = String(text.dropFirst(p.count)).trimmingCharacters(in: .whitespaces)
                break
            }
        }
        return text
    }

    private static func resolveCode(_ raw: String, knownCodes: Set<String>) -> String? {
        let key = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !key.isEmpty else { return nil }
        if let mapped = aliasToCode[key] {
            return mapped
        }
        let upper = key.uppercased()
        if upper.count == 3 && upper.allSatisfy({ $0.isASCII && $0.isLetter }) {
            if knownCodes.isEmpty || knownCodes.contains(upper) {
                return upper
            }
        }
        return nil
    }

    func convert(_ raw: String) -> CurrencyConversion? {
        let known = Set(rates.keys)
        guard let parsed = Self.parseQuery(raw, knownCodes: known) else { return nil }
        guard let fromRate = rates[parsed.from], let toRate = rates[parsed.to], fromRate > 0 else {
            return nil
        }
        let unitRate = toRate / fromRate
        let resultValue = parsed.amount * unitRate
        let copyVal = formatNumber(resultValue, grouped: false)
        let displayVal = formatNumber(resultValue, grouped: true)
        let amountStr = formatAmount(parsed.amount)
        let rateStr = formatRate(unitRate)

        return CurrencyConversion(
            amount: parsed.amount,
            fromCode: parsed.from,
            toCode: parsed.to,
            resultValue: resultValue,
            unitRate: unitRate,
            formattedResult: displayVal,
            copyValue: copyVal,
            formattedAmount: amountStr,
            formattedRate: rateStr
        )
    }

    func looksLikeCurrencyQuery(_ raw: String) -> Bool {
        Self.parseQuery(raw, knownCodes: Set(rates.keys)) != nil
    }

    func refreshIfNeeded(force: Bool = false, completion: (() -> Void)?) {
        let now = Date().timeIntervalSince1970
        if !force && !rates.isEmpty && (now - fetchedAt) < Self.cacheTTL {
            completion?()
            return
        }
        if let completion {
            pendingCallbacks.append(completion)
        }
        guard !isFetching else { return }
        isFetching = true

        var req = URLRequest(url: Self.apiURL, timeoutInterval: 10)
        req.setValue("QuickBar/\(UpdateManager.currentVersion)", forHTTPHeaderField: "User-Agent")

        URLSession.shared.dataTask(with: req) { [weak self] data, response, _ in
            guard let self else { return }
            var newRates: [String: Double]?
            if (response as? HTTPURLResponse)?.statusCode == 200,
               let data,
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let rawRates = json["rates"] as? [String: Any] {
                var parsed: [String: Double] = [:]
                for (k, v) in rawRates {
                    if let d = v as? Double {
                        parsed[k.uppercased()] = d
                    } else if let n = v as? NSNumber {
                        parsed[k.uppercased()] = n.doubleValue
                    }
                }
                if !parsed.isEmpty {
                    newRates = parsed
                }
            }

            DispatchQueue.main.async {
                if let newRates {
                    self.rates = newRates
                    self.fetchedAt = Date().timeIntervalSince1970
                    self.saveCache()
                }
                self.isFetching = false
                let callbacks = self.pendingCallbacks
                self.pendingCallbacks.removeAll()
                callbacks.forEach { $0() }
            }
        }.resume()
    }

    private func loadCache() {
        guard let data = try? Data(contentsOf: Self.ratesURL),
              let cache = try? JSONDecoder().decode(CurrencyCache.self, from: data) else {
            return
        }
        rates = cache.rates
        fetchedAt = cache.fetchedAt
    }

    private func saveCache() {
        ConfigStore.ensureDir()
        let cache = CurrencyCache(fetchedAt: fetchedAt, rates: rates)
        if let data = try? JSONEncoder().encode(cache) {
            try? data.write(to: Self.ratesURL, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: Self.ratesURL.path)
        }
    }

    private func formatNumber(_ value: Double, grouped: Bool) -> String {
        let f = NumberFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.numberStyle = .decimal
        f.usesGroupingSeparator = grouped
        if abs(value) > 0 && abs(value) < 0.01 {
            f.minimumFractionDigits = 4
            f.maximumFractionDigits = 4
        } else {
            f.minimumFractionDigits = 2
            f.maximumFractionDigits = 2
        }
        return f.string(from: NSNumber(value: value)) ?? String(format: "%.2f", value)
    }

    private func formatAmount(_ value: Double) -> String {
        let f = NumberFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.numberStyle = .decimal
        f.usesGroupingSeparator = true
        f.minimumFractionDigits = 0
        f.maximumFractionDigits = 4
        return f.string(from: NSNumber(value: value)) ?? String(value)
    }

    private func formatRate(_ rate: Double) -> String {
        let digits = rate < 0.1 ? 4 : (rate < 10 ? 4 : 2)
        return String(format: "%.\(digits)f", rate)
    }
}
