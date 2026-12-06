import Foundation

struct MathResult {
    let expression: String
    let formattedValue: String
    let copyValue: String
}

// Pure-Swift recursive-descent evaluator (never crashes like NSExpression on partial/invalid input)
enum MathCalculator {
    private enum Token {
        case number(Double)
        case plus, minus, mul, div, pow, percent, lparen, rparen
    }

    static func evaluate(_ raw: String) -> MathResult? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let normalized = trimmed
            .replacingOccurrences(of: "×", with: "*")
            .replacingOccurrences(of: "÷", with: "/")
            .replacingOccurrences(of: "（", with: "(")
            .replacingOccurrences(of: "）", with: ")")
            .replacingOccurrences(of: "＋", with: "+")
            .replacingOccurrences(of: "－", with: "-")
            .replacingOccurrences(of: "，", with: "")
            .replacingOccurrences(of: ",", with: "")

        guard let tokens = tokenize(normalized), hasOperator(tokens) else { return nil }
        var parser = Parser(tokens: tokens)
        guard let value = parser.parseExpression(), parser.isAtEnd, value.isFinite else { return nil }

        let copyStr = formatCopyValue(value)
        let displayStr = formatDisplayValue(value, fallback: copyStr)
        return MathResult(expression: trimmed, formattedValue: displayStr, copyValue: copyStr)
    }

    private static func hasOperator(_ tokens: [Token]) -> Bool {
        tokens.contains {
            switch $0 {
            case .plus, .minus, .mul, .div, .pow, .percent: return true
            default: return false
            }
        }
    }

    private static func tokenize(_ s: String) -> [Token]? {
        var tokens: [Token] = []
        let chars = Array(s)
        var i = 0
        while i < chars.count {
            let c = chars[i]
            if c.isWhitespace {
                i += 1
                continue
            }
            if c.isNumber || c == "." {
                let start = i
                var dotCount = 0
                while i < chars.count && (chars[i].isNumber || chars[i] == ".") {
                    if chars[i] == "." { dotCount += 1 }
                    if dotCount > 1 { return nil }
                    i += 1
                }
                let slice = String(chars[start..<i])
                guard let num = Double(slice) else { return nil }
                tokens.append(.number(num))
                continue
            }
            switch c {
            case "+": tokens.append(.plus)
            case "-": tokens.append(.minus)
            case "*": tokens.append(.mul)
            case "/": tokens.append(.div)
            case "^": tokens.append(.pow)
            case "%": tokens.append(.percent)
            case "(": tokens.append(.lparen)
            case ")": tokens.append(.rparen)
            default: return nil
            }
            i += 1
        }
        return tokens.isEmpty ? nil : tokens
    }

    private struct Parser {
        let tokens: [Token]
        var index = 0

        var isAtEnd: Bool { index >= tokens.count }
        private var current: Token? { index < tokens.count ? tokens[index] : nil }

        mutating func parseExpression() -> Double? {
            guard var left = parseTerm() else { return nil }
            while let tok = current {
                switch tok {
                case .plus:
                    index += 1
                    guard let rhs = parseTerm() else { return nil }
                    left += rhs
                case .minus:
                    index += 1
                    guard let rhs = parseTerm() else { return nil }
                    left -= rhs
                default:
                    return left
                }
            }
            return left
        }

        private mutating func parseTerm() -> Double? {
            guard var left = parsePower() else { return nil }
            while let tok = current {
                switch tok {
                case .mul:
                    index += 1
                    guard let rhs = parsePower() else { return nil }
                    left *= rhs
                case .div:
                    index += 1
                    guard let rhs = parsePower(), rhs != 0 else { return nil }
                    left /= rhs
                default:
                    return left
                }
            }
            return left
        }

        private mutating func parsePower() -> Double? {
            guard let base = parseUnary() else { return nil }
            if case .pow = current {
                index += 1
                guard let exp = parsePower() else { return nil }
                return Foundation.pow(base, exp)
            }
            return base
        }

        private mutating func parseUnary() -> Double? {
            if case .plus = current {
                index += 1
                return parseUnary()
            }
            if case .minus = current {
                index += 1
                guard let v = parseUnary() else { return nil }
                return -v
            }
            return parsePostfix()
        }

        private mutating func parsePostfix() -> Double? {
            guard var val = parsePrimary() else { return nil }
            while case .percent = current {
                index += 1
                val /= 100.0
            }
            return val
        }

        private mutating func parsePrimary() -> Double? {
            guard let tok = current else { return nil }
            switch tok {
            case .number(let n):
                index += 1
                return n
            case .lparen:
                index += 1
                guard let inner = parseExpression(), case .rparen = current else { return nil }
                index += 1
                return inner
            default:
                return nil
            }
        }
    }

    private static func formatCopyValue(_ value: Double) -> String {
        let cleaned = abs(value) < 1e-12 ? 0.0 : value
        if cleaned.rounded() == cleaned && abs(cleaned) < 1e15 {
            return String(format: "%.0f", cleaned)
        }
        // Round to 10 significant digits to eliminate IEEE-754 noise like 0.1 + 0.2 = 0.30000000000000004
        let rounded = Double(String(format: "%.10g", cleaned)) ?? cleaned
        if rounded.rounded() == rounded && abs(rounded) < 1e15 {
            return String(format: "%.0f", rounded)
        }
        let f = NumberFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.numberStyle = .decimal
        f.usesGroupingSeparator = false
        f.maximumFractionDigits = 8
        f.minimumFractionDigits = 0
        return f.string(from: NSNumber(value: rounded)) ?? String(rounded)
    }

    private static func formatDisplayValue(_ value: Double, fallback: String) -> String {
        let cleaned = abs(value) < 1e-12 ? 0.0 : value
        let rounded = Double(String(format: "%.10g", cleaned)) ?? cleaned
        let f = NumberFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.numberStyle = .decimal
        f.usesGroupingSeparator = true
        f.maximumFractionDigits = 8
        f.minimumFractionDigits = 0
        return f.string(from: NSNumber(value: rounded)) ?? fallback
    }
}
