import AppKit
import Darwin
import Foundation

enum QuickTools {
    private static let clockIcon = NSImage(systemSymbolName: "clock", accessibilityDescription: nil) ?? NSImage()
    private static let networkIcon = NSImage(systemSymbolName: "network", accessibilityDescription: nil) ?? NSImage()
    private static let toolIcon = NSImage(systemSymbolName: "wrench.and.screwdriver", accessibilityDescription: nil) ?? NSImage()
    private static let unitIcon = NSImage(systemSymbolName: "ruler", accessibilityDescription: nil) ?? NSImage()

    static func match(query raw: String) -> [SearchItem] {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        if let ipItems = matchLocalIP(trimmed) { return ipItems }
        if let tsItems = matchTimestamp(trimmed) { return tsItems }
        if let colorItems = matchColor(trimmed) { return colorItems }
        if let utilItems = matchDevUtility(trimmed) { return utilItems }
        if let unitItems = matchUnit(trimmed) { return unitItems }
        return []
    }

    // MARK: - 1. Local LAN IP ("ip")

    private static func matchLocalIP(_ q: String) -> [SearchItem]? {
        guard q.lowercased() == "ip" else { return nil }
        let ips = localIPv4Addresses()
        if ips.isEmpty {
            return [SearchItem(title: "未检测到局域网 IPv4 地址", subtitle: "请检查网络连接", icon: networkIcon, kind: .status)]
        }
        return ips.prefix(4).map { iface, addr in
            SearchItem(
                title: addr,
                subtitle: "本机局域网 IP (\(iface))  ·  Enter 复制",
                icon: networkIcon,
                kind: .copyText(addr)
            )
        }
    }

    static func localIPv4Addresses() -> [(iface: String, address: String)] {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return [] }
        defer { freeifaddrs(ifaddr) }

        var results: [(String, String)] = []
        var seen = Set<String>()
        var ptr: UnsafeMutablePointer<ifaddrs>? = first
        while let current = ptr {
            let flags = Int32(current.pointee.ifa_flags)
            let isUp = (flags & IFF_UP) != 0
            let isLoopback = (flags & IFF_LOOPBACK) != 0
            if isUp && !isLoopback,
               let addr = current.pointee.ifa_addr,
               addr.pointee.sa_family == UInt8(AF_INET) {
                var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                if getnameinfo(addr, socklen_t(addr.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 {
                    let ip = String(cString: host)
                    let name = String(cString: current.pointee.ifa_name)
                    if !ip.hasPrefix("169.254.") && seen.insert(ip).inserted {
                        results.append((name, ip))
                    }
                }
            }
            ptr = current.pointee.ifa_next
        }
        // Prefer en0 / en1 (Wi-Fi / Ethernet) first
        results.sort { a, b in
            let pa = a.0.hasPrefix("en") ? 0 : 1
            let pb = b.0.hasPrefix("en") ? 0 : 1
            if pa != pb { return pa < pb }
            return a.0 < b.0
        }
        return results
    }

    // MARK: - 2. Timestamp <-> Date

    private static func matchTimestamp(_ q: String) -> [SearchItem]? {
        let lower = q.lowercased()
        let localFmt = makeDateFormatter("yyyy-MM-dd HH:mm:ss", timeZone: .current)
        let isoFmt = makeDateFormatter("yyyy-MM-dd'T'HH:mm:ss'Z'", timeZone: TimeZone(secondsFromGMT: 0)!)

        if lower == "now" || lower == "ts" || lower == "timestamp" {
            let now = Date()
            let sec = String(Int64(now.timeIntervalSince1970))
            let ms = String(Int64(now.timeIntervalSince1970 * 1000))
            let formatted = localFmt.string(from: now)
            return [
                SearchItem(title: formatted, subtitle: "当前本地时间  ·  Enter 复制", icon: clockIcon, kind: .copyText(formatted)),
                SearchItem(title: sec, subtitle: "当前秒级时间戳 (10 位)  ·  Enter 复制", icon: clockIcon, kind: .copyText(sec)),
                SearchItem(title: ms, subtitle: "当前毫秒级时间戳 (13 位)  ·  Enter 复制", icon: clockIcon, kind: .copyText(ms)),
            ]
        }

        // 10-digit seconds or 13-digit milliseconds Unix timestamp
        if (q.count == 10 || q.count == 13) && q.allSatisfy({ $0.isASCII && $0.isNumber }),
           let rawNum = Double(q) {
            let seconds = q.count == 13 ? rawNum / 1000.0 : rawNum
            // Guard reasonable range (1970 ~ 2286)
            guard seconds >= 0 && seconds <= 9_999_999_999 else { return nil }
            let date = Date(timeIntervalSince1970: seconds)
            let localStr = localFmt.string(from: date)
            let utcStr = isoFmt.string(from: date)
            let unitLabel = q.count == 13 ? "毫秒时间戳" : "秒级时间戳"
            return [
                SearchItem(title: localStr, subtitle: "\(unitLabel) → 本地时间  ·  Enter 复制", icon: clockIcon, kind: .copyText(localStr)),
                SearchItem(title: utcStr, subtitle: "\(unitLabel) → UTC (ISO 8601)  ·  Enter 复制", icon: clockIcon, kind: .copyText(utcStr)),
            ]
        }

        // Date string -> Unix timestamp
        let datePatterns = [
            "yyyy-MM-dd HH:mm:ss",
            "yyyy/MM/dd HH:mm:ss",
            "yyyy-MM-dd HH:mm",
            "yyyy/MM/dd HH:mm",
            "yyyy-MM-dd",
            "yyyy/MM/dd",
        ]
        for pattern in datePatterns {
            let df = makeDateFormatter(pattern, timeZone: .current)
            if let date = df.date(from: q) {
                let sec = String(Int64(date.timeIntervalSince1970))
                let ms = String(Int64(date.timeIntervalSince1970 * 1000))
                return [
                    SearchItem(title: sec, subtitle: "\(q) → 秒级时间戳  ·  Enter 复制", icon: clockIcon, kind: .copyText(sec)),
                    SearchItem(title: ms, subtitle: "\(q) → 毫秒级时间戳  ·  Enter 复制", icon: clockIcon, kind: .copyText(ms)),
                ]
            }
        }
        return nil
    }

    private static func makeDateFormatter(_ format: String, timeZone: TimeZone) -> DateFormatter {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.timeZone = timeZone
        df.dateFormat = format
        return df
    }

    // MARK: - 3. Color Swatch Preview & Conversion

    static func parseColor(_ q: String) -> (r: Int, g: Int, b: Int, a: Double)? {
        let s = q.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("#") {
            let hex = String(s.dropFirst())
            guard hex.allSatisfy({ $0.isHexDigit }) else { return nil }
            if hex.count == 3 {
                let chars = Array(hex)
                let r = Int(String([chars[0], chars[0]]), radix: 16)!
                let g = Int(String([chars[1], chars[1]]), radix: 16)!
                let b = Int(String([chars[2], chars[2]]), radix: 16)!
                return (r, g, b, 1.0)
            } else if hex.count == 6, let val = UInt32(hex, radix: 16) {
                return (Int((val >> 16) & 0xFF), Int((val >> 8) & 0xFF), Int(val & 0xFF), 1.0)
            } else if hex.count == 8, let val = UInt32(hex, radix: 16) {
                let a = Double(val & 0xFF) / 255.0
                return (Int((val >> 24) & 0xFF), Int((val >> 16) & 0xFF), Int((val >> 8) & 0xFF), a)
            }
            return nil
        }

        let lower = s.lowercased()
        if (lower.hasPrefix("rgb(") || lower.hasPrefix("rgba(")) && lower.hasSuffix(")") {
            let openIdx = lower.firstIndex(of: "(")!
            let inner = String(lower[lower.index(after: openIdx)..<lower.index(before: lower.endIndex)])
            let parts = inner.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            guard (parts.count == 3 && lower.hasPrefix("rgb(")) || (parts.count == 4 && lower.hasPrefix("rgba(")) else {
                return nil
            }
            guard let r = Int(parts[0]), let g = Int(parts[1]), let b = Int(parts[2]),
                  (0...255).contains(r), (0...255).contains(g), (0...255).contains(b) else {
                return nil
            }
            let a: Double
            if parts.count == 4 {
                guard let parsedA = Double(parts[3]), parsedA >= 0, parsedA <= 1 else { return nil }
                a = parsedA
            } else {
                a = 1.0
            }
            return (r, g, b, a)
        }
        return nil
    }

    private static func matchColor(_ q: String) -> [SearchItem]? {
        guard let c = parseColor(q) else { return nil }
        let nsColor = NSColor(
            srgbRed: CGFloat(c.r) / 255.0,
            green: CGFloat(c.g) / 255.0,
            blue: CGFloat(c.b) / 255.0,
            alpha: CGFloat(c.a)
        )
        let swatch = makeColorSwatch(nsColor)

        let hasAlpha = c.a < 0.999
        let hexStr = hasAlpha
            ? String(format: "#%02X%02X%02X%02X", c.r, c.g, c.b, Int((c.a * 255.0).rounded()))
            : String(format: "#%02X%02X%02X", c.r, c.g, c.b)
        let rgbStr = hasAlpha
            ? String(format: "rgba(%d, %d, %d, %.2f)", c.r, c.g, c.b, c.a)
            : "rgb(\(c.r), \(c.g), \(c.b))"
        let hsl = rgbToHSL(r: c.r, g: c.g, b: c.b)
        let hslStr = hasAlpha
            ? String(format: "hsla(%d, %d%%, %d%%, %.2f)", hsl.h, hsl.s, hsl.l, c.a)
            : "hsl(\(hsl.h), \(hsl.s)%, \(hsl.l)%)"

        let inputIsHex = q.trimmingCharacters(in: .whitespaces).hasPrefix("#")
        var items: [SearchItem] = []
        if inputIsHex {
            items.append(SearchItem(title: rgbStr, subtitle: "RGB · \(hexStr)  ·  Enter 复制", icon: swatch, kind: .copyText(rgbStr)))
            items.append(SearchItem(title: hslStr, subtitle: "HSL · \(hexStr)  ·  Enter 复制", icon: swatch, kind: .copyText(hslStr)))
            items.append(SearchItem(title: hexStr, subtitle: "HEX 标准格式  ·  Enter 复制", icon: swatch, kind: .copyText(hexStr)))
        } else {
            items.append(SearchItem(title: hexStr, subtitle: "HEX · \(rgbStr)  ·  Enter 复制", icon: swatch, kind: .copyText(hexStr)))
            items.append(SearchItem(title: hslStr, subtitle: "HSL · \(rgbStr)  ·  Enter 复制", icon: swatch, kind: .copyText(hslStr)))
            items.append(SearchItem(title: rgbStr, subtitle: "RGB 标准格式  ·  Enter 复制", icon: swatch, kind: .copyText(rgbStr)))
        }
        return items
    }

    private static func rgbToHSL(r: Int, g: Int, b: Int) -> (h: Int, s: Int, l: Int) {
        let rf = Double(r) / 255.0
        let gf = Double(g) / 255.0
        let bf = Double(b) / 255.0
        let maxV = max(rf, gf, bf)
        let minV = min(rf, gf, bf)
        let l = (maxV + minV) / 2.0
        var h = 0.0
        var s = 0.0
        if maxV != minV {
            let d = maxV - minV
            s = l > 0.5 ? d / (2.0 - maxV - minV) : d / (maxV + minV)
            if maxV == rf {
                h = (gf - bf) / d + (gf < bf ? 6.0 : 0.0)
            } else if maxV == gf {
                h = (bf - rf) / d + 2.0
            } else {
                h = (rf - gf) / d + 4.0
            }
            h /= 6.0
        }
        return (Int((h * 360.0).rounded()) % 360, Int((s * 100.0).rounded()), Int((l * 100.0).rounded()))
    }

    private static func makeColorSwatch(_ color: NSColor) -> NSImage {
        let size = NSSize(width: 32, height: 32)
        let img = NSImage(size: size)
        img.lockFocus()
        let rect = NSRect(x: 2, y: 2, width: 28, height: 28)
        let path = NSBezierPath(roundedRect: rect, xRadius: 7, yRadius: 7)
        color.setFill()
        path.fill()
        NSColor(calibratedWhite: 0.5, alpha: 0.45).setStroke()
        path.lineWidth = 1.0
        path.stroke()
        img.unlockFocus()
        return img
    }

    // MARK: - 4. Dev Utilities (uuid, b64, url)

    private static func matchDevUtility(_ q: String) -> [SearchItem]? {
        let lower = q.lowercased()
        if lower == "uuid" {
            let lowerUUID = UUID().uuidString.lowercased()
            let upperUUID = lowerUUID.uppercased()
            return [
                SearchItem(title: lowerUUID, subtitle: "生成 UUID (小写)  ·  Enter 复制", icon: toolIcon, kind: .copyText(lowerUUID)),
                SearchItem(title: upperUUID, subtitle: "生成 UUID (大写)  ·  Enter 复制", icon: toolIcon, kind: .copyText(upperUUID)),
            ]
        }

        if lower.hasPrefix("b64 ") || lower.hasPrefix("base64 ") {
            let prefixLen = lower.hasPrefix("b64 ") ? 4 : 7
            let body = String(q.dropFirst(prefixLen))
            guard !body.isEmpty else { return nil }
            var items: [SearchItem] = []

            // If input looks like valid UTF-8 Base64, show decoded result first
            let trimmedBody = body.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmedBody.count >= 4,
               let decodedData = Data(base64Encoded: trimmedBody),
               let decodedStr = String(data: decodedData, encoding: .utf8),
               !decodedStr.isEmpty,
               decodedStr.unicodeScalars.allSatisfy({ $0.value >= 9 }) {
                items.append(SearchItem(
                    title: decodedStr,
                    subtitle: "Base64 解码  ·  Enter 复制",
                    icon: toolIcon,
                    kind: .copyText(decodedStr)
                ))
            }

            let encoded = Data(body.utf8).base64EncodedString()
            items.append(SearchItem(
                title: encoded,
                subtitle: "Base64 编码  ·  Enter 复制",
                icon: toolIcon,
                kind: .copyText(encoded)
            ))
            return items
        }

        if lower.hasPrefix("url ") {
            let body = String(q.dropFirst(4))
            guard !body.isEmpty else { return nil }
            var items: [SearchItem] = []

            if body.contains("%"), let decoded = body.removingPercentEncoding, decoded != body {
                items.append(SearchItem(
                    title: decoded,
                    subtitle: "URL 解码  ·  Enter 复制",
                    icon: toolIcon,
                    kind: .copyText(decoded)
                ))
            }
            var allowed = CharacterSet.urlQueryAllowed
            allowed.remove(charactersIn: "!*'();:@&=+$,/?%#[]")
            if let encoded = body.addingPercentEncoding(withAllowedCharacters: allowed) {
                items.append(SearchItem(
                    title: encoded,
                    subtitle: "URL 编码  ·  Enter 复制",
                    icon: toolIcon,
                    kind: .copyText(encoded)
                ))
            }
            return items.isEmpty ? nil : items
        }

        return nil
    }

    // MARK: - 5. Common Unit Conversions (temp, data size, length, weight)

    private static func matchUnit(_ q: String) -> [SearchItem]? {
        let s = q.trimmingCharacters(in: .whitespacesAndNewlines)
        let chars = Array(s)
        var i = 0
        if i < chars.count && (chars[i] == "-" || chars[i] == "+") { i += 1 }
        let numStart = i
        var dotCount = 0
        while i < chars.count && (chars[i].isNumber || chars[i] == ".") {
            if chars[i] == "." { dotCount += 1 }
            if dotCount > 1 { return nil }
            i += 1
        }
        guard i > numStart else { return nil }
        guard let val = Double(String(chars[0..<i])), val.isFinite else { return nil }
        let unit = String(chars[i...]).trimmingCharacters(in: .whitespaces).lowercased()
        guard !unit.isEmpty else { return nil }

        func fmt(_ v: Double, decimals: Int = 2) -> String {
            let rounded = Double(String(format: "%.\(decimals)f", v)) ?? v
            let f = NumberFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.numberStyle = .decimal
            f.usesGroupingSeparator = false
            f.maximumFractionDigits = decimals
            f.minimumFractionDigits = 0
            return f.string(from: NSNumber(value: rounded)) ?? String(rounded)
        }

        switch unit {
        case "c", "°c", "℃", "摄氏度":
            let fVal = val * 9.0 / 5.0 + 32.0
            let out = fmt(fVal)
            return [SearchItem(title: "\(out) °F", subtitle: "\(fmt(val)) °C → 华氏度  ·  Enter 复制 \(out)", icon: unitIcon, kind: .copyText(out))]
        case "f", "°f", "℉", "华氏度":
            let cVal = (val - 32.0) * 5.0 / 9.0
            let out = fmt(cVal)
            return [SearchItem(title: "\(out) °C", subtitle: "\(fmt(val)) °F → 摄氏度  ·  Enter 复制 \(out)", icon: unitIcon, kind: .copyText(out))]
        case "kb":
            let mb = fmt(val / 1024.0, decimals: 4)
            let bytes = fmt(val * 1024.0, decimals: 0)
            return [
                SearchItem(title: "\(mb) MB", subtitle: "\(fmt(val)) KB → MB  ·  Enter 复制 \(mb)", icon: unitIcon, kind: .copyText(mb)),
                SearchItem(title: "\(bytes) B", subtitle: "\(fmt(val)) KB → Bytes  ·  Enter 复制 \(bytes)", icon: unitIcon, kind: .copyText(bytes)),
            ]
        case "mb":
            let gb = fmt(val / 1024.0, decimals: 4)
            let kb = fmt(val * 1024.0, decimals: 0)
            return [
                SearchItem(title: "\(gb) GB", subtitle: "\(fmt(val)) MB → GB  ·  Enter 复制 \(gb)", icon: unitIcon, kind: .copyText(gb)),
                SearchItem(title: "\(kb) KB", subtitle: "\(fmt(val)) MB → KB  ·  Enter 复制 \(kb)", icon: unitIcon, kind: .copyText(kb)),
            ]
        case "gb":
            let mb = fmt(val * 1024.0, decimals: 2)
            let tb = fmt(val / 1024.0, decimals: 4)
            return [
                SearchItem(title: "\(mb) MB", subtitle: "\(fmt(val)) GB → MB  ·  Enter 复制 \(mb)", icon: unitIcon, kind: .copyText(mb)),
                SearchItem(title: "\(tb) TB", subtitle: "\(fmt(val)) GB → TB  ·  Enter 复制 \(tb)", icon: unitIcon, kind: .copyText(tb)),
            ]
        case "tb":
            let gb = fmt(val * 1024.0, decimals: 2)
            return [SearchItem(title: "\(gb) GB", subtitle: "\(fmt(val)) TB → GB  ·  Enter 复制 \(gb)", icon: unitIcon, kind: .copyText(gb))]
        case "km", "公里", "千米":
            let mi = fmt(val * 0.621371, decimals: 3)
            return [SearchItem(title: "\(mi) mi", subtitle: "\(fmt(val)) km → 英里  ·  Enter 复制 \(mi)", icon: unitIcon, kind: .copyText(mi))]
        case "mi", "mile", "英里":
            let km = fmt(val * 1.609344, decimals: 3)
            return [SearchItem(title: "\(km) km", subtitle: "\(fmt(val)) mi → 公里  ·  Enter 复制 \(km)", icon: unitIcon, kind: .copyText(km))]
        case "cm", "厘米":
            let inch = fmt(val / 2.54, decimals: 2)
            return [SearchItem(title: "\(inch) in", subtitle: "\(fmt(val)) cm → 英寸  ·  Enter 复制 \(inch)", icon: unitIcon, kind: .copyText(inch))]
        case "in", "inch", "英寸":
            let cm = fmt(val * 2.54, decimals: 2)
            return [SearchItem(title: "\(cm) cm", subtitle: "\(fmt(val)) in → 厘米  ·  Enter 复制 \(cm)", icon: unitIcon, kind: .copyText(cm))]
        case "kg", "公斤", "千克":
            let lb = fmt(val * 2.2046226, decimals: 2)
            return [SearchItem(title: "\(lb) lb", subtitle: "\(fmt(val)) kg → 磅  ·  Enter 复制 \(lb)", icon: unitIcon, kind: .copyText(lb))]
        case "lb", "lbs", "磅":
            let kg = fmt(val * 0.4535924, decimals: 2)
            return [SearchItem(title: "\(kg) kg", subtitle: "\(fmt(val)) lb → 千克  ·  Enter 复制 \(kg)", icon: unitIcon, kind: .copyText(kg))]
        default:
            return nil
        }
    }
}
