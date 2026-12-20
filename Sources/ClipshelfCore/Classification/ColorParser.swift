import Foundation
import CoreGraphics

public struct ParsedColor: Equatable, Hashable, Sendable {
    public let r: Double // 0...1
    public let g: Double // 0...1
    public let b: Double // 0...1
    public let a: Double // 0...1
    public let originalString: String

    public init(r: Double, g: Double, b: Double, a: Double = 1.0, originalString: String? = nil) {
        self.r = min(max(r, 0), 1)
        self.g = min(max(g, 0), 1)
        self.b = min(max(b, 0), 1)
        self.a = min(max(a, 0), 1)
        if let originalString {
            self.originalString = originalString
        } else {
            let ri = Int(round(self.r * 255))
            let gi = Int(round(self.g * 255))
            let bi = Int(round(self.b * 255))
            self.originalString = String(format: "#%02X%02X%02X", ri, gi, bi)
        }
    }

    public var hexString: String {
        let ri = Int(round(r * 255))
        let gi = Int(round(g * 255))
        let bi = Int(round(b * 255))
        if a < 0.999 {
            let ai = Int(round(a * 255))
            return String(format: "#%02X%02X%02X%02X", ri, gi, bi, ai)
        }
        return String(format: "#%02X%02X%02X", ri, gi, bi)
    }

    public var rgbString: String {
        let ri = Int(round(r * 255))
        let gi = Int(round(g * 255))
        let bi = Int(round(b * 255))
        if a < 0.999 {
            return String(format: "rgba(%d, %d, %d, %.2f)", ri, gi, bi, a)
        }
        return "rgb(\(ri), \(gi), \(bi))"
    }

    public var cmykString: String {
        let k = 1.0 - max(r, max(g, b))
        if k >= 0.9999 {
            return "cmyk(0%, 0%, 0%, 100%)"
        }
        let c = (1.0 - r - k) / (1.0 - k)
        let m = (1.0 - g - k) / (1.0 - k)
        let y = (1.0 - b - k) / (1.0 - k)
        return String(
            format: "cmyk(%d%%, %d%%, %d%%, %d%%)",
            Int(round(c * 100)),
            Int(round(m * 100)),
            Int(round(y * 100)),
            Int(round(k * 100))
        )
    }

    public var hslString: String {
        let maxC = max(r, max(g, b))
        let minC = min(r, min(g, b))
        let l = (maxC + minC) / 2.0
        let delta = maxC - minC

        var h: Double = 0
        var s: Double = 0
        if delta > 0.0001 {
            s = delta / (1.0 - abs(2.0 * l - 1.0))
            if maxC == r {
                h = 60.0 * (((g - b) / delta).truncatingRemainder(dividingBy: 6.0))
            } else if maxC == g {
                h = 60.0 * (((b - r) / delta) + 2.0)
            } else {
                h = 60.0 * (((r - g) / delta) + 4.0)
            }
            if h < 0 { h += 360.0 }
        }
        let hi = Int(round(h)) % 360
        let si = Int(round(s * 100))
        let li = Int(round(l * 100))
        if a < 0.999 {
            return String(format: "hsla(%d, %d%%, %d%%, %.2f)", hi, si, li, a)
        }
        return "hsl(\(hi), \(si)%, \(li)%)"
    }

    public var relativeLuminance: Double {
        func linearize(_ c: Double) -> Double {
            c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linearize(r) + 0.7152 * linearize(g) + 0.0722 * linearize(b)
    }

    public var prefersDarkForeground: Bool {
        relativeLuminance > 0.45
    }
}

public enum ColorParser {
    private static let hexRegex = try! NSRegularExpression(
        pattern: #"^#([0-9A-Fa-f]{3}|[0-9A-Fa-f]{4}|[0-9A-Fa-f]{6}|[0-9A-Fa-f]{8})$"#
    )
    private static let rgbRegex = try! NSRegularExpression(
        pattern: #"^rgba?\(\s*(\d{1,3})\s*,\s*(\d{1,3})\s*,\s*(\d{1,3})(?:\s*,\s*(\d*\.?\d+%?))?\s*\)$"#,
        options: [.caseInsensitive]
    )
    private static let hslRegex = try! NSRegularExpression(
        pattern: #"^hsla?\(\s*(\d{1,3}(?:\.\d+)?)\s*(?:deg)?\s*,\s*(\d{1,3}(?:\.\d+)?)%\s*,\s*(\d{1,3}(?:\.\d+)?)%(?:\s*,\s*(\d*\.?\d+%?))?\s*\)$"#,
        options: [.caseInsensitive]
    )

    public static func parse(_ raw: String) -> ParsedColor? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 48 else { return nil }

        if let hex = parseHex(trimmed) {
            return hex
        }
        if let rgb = parseRGB(trimmed) {
            return rgb
        }
        if let hsl = parseHSL(trimmed) {
            return hsl
        }
        return nil
    }

    private static func parseHex(_ str: String) -> ParsedColor? {
        let range = NSRange(str.startIndex..<str.endIndex, in: str)
        guard hexRegex.firstMatch(in: str, range: range) != nil else { return nil }
        let hex = String(str.dropFirst())

        func byte(_ s: Substring) -> Double {
            Double(UInt8(s, radix: 16) ?? 0) / 255.0
        }

        let chars = Array(hex)
        switch chars.count {
        case 3:
            let r = byte("\(chars[0])\(chars[0])"[...])
            let g = byte("\(chars[1])\(chars[1])"[...])
            let b = byte("\(chars[2])\(chars[2])"[...])
            return ParsedColor(r: r, g: g, b: b, a: 1.0, originalString: str)
        case 4:
            let r = byte("\(chars[0])\(chars[0])"[...])
            let g = byte("\(chars[1])\(chars[1])"[...])
            let b = byte("\(chars[2])\(chars[2])"[...])
            let a = byte("\(chars[3])\(chars[3])"[...])
            return ParsedColor(r: r, g: g, b: b, a: a, originalString: str)
        case 6:
            let r = byte("\(chars[0])\(chars[1])"[...])
            let g = byte("\(chars[2])\(chars[3])"[...])
            let b = byte("\(chars[4])\(chars[5])"[...])
            return ParsedColor(r: r, g: g, b: b, a: 1.0, originalString: str)
        case 8:
            let r = byte("\(chars[0])\(chars[1])"[...])
            let g = byte("\(chars[2])\(chars[3])"[...])
            let b = byte("\(chars[4])\(chars[5])"[...])
            let a = byte("\(chars[6])\(chars[7])"[...])
            return ParsedColor(r: r, g: g, b: b, a: a, originalString: str)
        default:
            return nil
        }
    }

    private static func parseRGB(_ str: String) -> ParsedColor? {
        let range = NSRange(str.startIndex..<str.endIndex, in: str)
        guard let match = rgbRegex.firstMatch(in: str, range: range) else { return nil }

        func groupInt(_ idx: Int) -> Int? {
            guard let r = Range(match.range(at: idx), in: str) else { return nil }
            return Int(str[r])
        }

        guard let ri = groupInt(1), let gi = groupInt(2), let bi = groupInt(3),
              ri <= 255, gi <= 255, bi <= 255 else {
            return nil
        }

        var alpha = 1.0
        if match.range(at: 4).location != NSNotFound,
           let r = Range(match.range(at: 4), in: str) {
            let aStr = String(str[r])
            if aStr.hasSuffix("%"), let val = Double(aStr.dropLast()) {
                alpha = val / 100.0
            } else if let val = Double(aStr) {
                alpha = val
            } else {
                return nil
            }
            guard alpha >= 0 && alpha <= 1.0 else { return nil }
        }

        return ParsedColor(
            r: Double(ri) / 255.0,
            g: Double(gi) / 255.0,
            b: Double(bi) / 255.0,
            a: alpha,
            originalString: str
        )
    }

    private static func parseHSL(_ str: String) -> ParsedColor? {
        let range = NSRange(str.startIndex..<str.endIndex, in: str)
        guard let match = hslRegex.firstMatch(in: str, range: range) else { return nil }

        func groupDouble(_ idx: Int) -> Double? {
            guard let r = Range(match.range(at: idx), in: str) else { return nil }
            return Double(str[r])
        }

        guard let h = groupDouble(1), let sPct = groupDouble(2), let lPct = groupDouble(3),
              h <= 360, sPct <= 100, lPct <= 100 else {
            return nil
        }

        var alpha = 1.0
        if match.range(at: 4).location != NSNotFound,
           let r = Range(match.range(at: 4), in: str) {
            let aStr = String(str[r])
            if aStr.hasSuffix("%"), let val = Double(aStr.dropLast()) {
                alpha = val / 100.0
            } else if let val = Double(aStr) {
                alpha = val
            } else {
                return nil
            }
            guard alpha >= 0 && alpha <= 1.0 else { return nil }
        }

        let s = sPct / 100.0
        let l = lPct / 100.0
        let c = (1.0 - abs(2.0 * l - 1.0)) * s
        let x = c * (1.0 - abs(((h / 60.0).truncatingRemainder(dividingBy: 2.0)) - 1.0))
        let m = l - c / 2.0

        let (r1, g1, b1): (Double, Double, Double)
        switch h {
        case 0..<60:    (r1, g1, b1) = (c, x, 0)
        case 60..<120:  (r1, g1, b1) = (x, c, 0)
        case 120..<180: (r1, g1, b1) = (0, c, x)
        case 180..<240: (r1, g1, b1) = (0, x, c)
        case 240..<300: (r1, g1, b1) = (x, 0, c)
        default:        (r1, g1, b1) = (c, 0, x)
        }

        return ParsedColor(r: r1 + m, g: g1 + m, b: b1 + m, a: alpha, originalString: str)
    }
}
