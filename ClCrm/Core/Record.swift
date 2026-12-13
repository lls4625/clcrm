import Foundation
import CoreFoundation

struct CRMError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

enum Cell: Equatable, Sendable {
    case null, text(String), integer(Int64)
    var string: String {
        switch self { case .null: return ""; case .text(let v): return v; case .integer(let v): return String(v) }
    }
    var number: Int64 { if case .integer(let n) = self { return n }; return 0 }
    var json: Any { switch self { case .null: return NSNull(); case .text(let s): return s; case .integer(let n): return n } }
    static func decode(_ value: Any) throws -> Cell {
        if value is NSNull { return .null }
        if let s = value as? String { return .text(s) }
        if let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(),
           !["f", "d"].contains(String(cString: n.objCType)) { return .integer(n.int64Value) }
        throw CRMError("数据字段类型无效，要求文本、整数或空值")
    }
}

typealias Row = [String: Cell]
extension Dictionary where Key == String, Value == Cell {
    func text(_ key: String) -> String { self[key]?.string ?? "" }
    func int(_ key: String) -> Int64 { self[key]?.number ?? 0 }
    func isNull(_ key: String) -> Bool { self[key] == nil || self[key] == .null }
    var jsonObject: [String: Any] { mapValues(\.json) }
}

struct Record: Identifiable, Equatable, Sendable {
    let values: Row
    let epoch: Int
    var id: String { values.text("id") }
    var version: Int64 { values.int("record_version") }
    func text(_ key: String) -> String { values.text(key) }
    func int(_ key: String) -> Int64 { values.int(key) }
    var deleted: Bool { !values.isNull("deleted_at") }
    var title: String {
        for key in ["name", "title", "item_name", "content", "summary", "phone", "tag"] {
            if !text(key).isEmpty { return text(key) }
        }
        return id
    }
}

enum CRMValue {
    static func id() -> String { UUID().uuidString.lowercased() }
    static func trim(_ s: String) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines) }
    static func nameKey(_ s: String) -> String { trim(s).lowercased() }
    static func phoneKey(_ s: String) -> String { s.replacingOccurrences(of: #"[\s()（）\-]"#, with: "", options: .regularExpression) }
    static func matches(_ s: String, _ pattern: String) -> Bool { s.range(of: pattern, options: .regularExpression) != nil }
    static func json(_ object: Any) throws -> String {
        guard JSONSerialization.isValidJSONObject(object) else { throw CRMError("JSON资料格式无效") }
        return String(decoding: try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .fragmentsAllowed]), as: UTF8.self)
    }
    static func object(_ text: String) throws -> [String: Any] {
        guard let v = try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any] else { throw CRMError("结构化资料须为JSON对象") }
        return v
    }
    static func flatObject(_ text: String) throws -> [String: Any] {
        guard text.utf8.count <= 1_048_576 else { throw CRMError("自定义字段内容过长") }
        let bytes = Array(text.utf8)
        var index = 0, depth = 0, keys = Set<String>()
        while index < bytes.count {
            let b = bytes[index]
            if b == 123 || b == 91 { depth += 1; guard depth <= 1 else { throw CRMError("自定义字段不支持嵌套结构") } }
            else if b == 125 || b == 93 { depth -= 1 }
            else if b == 34 {
                let start = index; index += 1
                while index < bytes.count {
                    if bytes[index] == 92 { index += 2; continue }
                    if bytes[index] == 34 { break }; index += 1
                }
                guard index < bytes.count else { throw CRMError("JSON文本未闭合") }
                var next = index + 1
                while next < bytes.count && [9, 10, 13, 32].contains(bytes[next]) { next += 1 }
                if depth == 1 && next < bytes.count && bytes[next] == 58 {
                    let data = Data(bytes[start...index])
                    guard let key = try JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed) as? String, keys.insert(key).inserted else { throw CRMError("自定义字段JSON包含重复键") }
                }
            }; index += 1
        }
        return try object(text)
    }
    static func newRow(_ id: String = CRMValue.id()) -> Row {
        let now = CRMTime.utc()
        return ["id": .text(id), "created_at": .text(now), "updated_at": .text(now), "deleted_at": .null, "record_version": .integer(1)]
    }
    static let languages = ["zh-Hans", "zh-Hant", "en", "ja", "ko"]
    static let countries = ["CN", "JP", "KR", "HK", "MO", "SG", "US", "CA", "MX"]
    static let currencies = ["", "CNY", "HKD", "MOP", "JPY", "KRW", "SGD", "USD", "CAD", "MXN", "EUR", "GBP", "AUD"]
    static let methods = ["电话", "微信", "上门", "视频", "邮件", "其他"]
    static let stages = ["new", "proposal", "negotiation", "won", "lost"]
    static let lifecycle = ["unclassified", "lead", "active", "dormant", "lost"]
}

/// Ordering retains arbitrary fractional precision from legacy UTC text.
struct UTCKey: Comparable, Sendable {
    let parts: [Int]
    let fraction: String
    static func < (a: Self, b: Self) -> Bool {
        if a.parts != b.parts { return a.parts.lexicographicallyPrecedes(b.parts) }
        return a.fraction < b.fraction
    }
}

enum CRMTime {
    static var calendar: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(secondsFromGMT: 0)!; return c }
    static func utc(_ date: Date = Date()) -> String {
        let micros = Int64((date.timeIntervalSince1970 * 1_000_000).rounded(.down))
        let whole = micros >= 0 ? micros / 1_000_000 : (micros - 999_999) / 1_000_000
        let d = Date(timeIntervalSince1970: Double(whole))
        let c = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: d)
        return String(format: "%04d-%02d-%02dT%02d:%02d:%02d.%06dZ", c.year!, c.month!, c.day!, c.hour!, c.minute!, c.second!, Int(micros - whole * 1_000_000))
    }
    private static let keyPattern = try! NSRegularExpression(pattern: #"^([+-]?\d{4,6})-?(\d\d)-?(\d\d)[ T](\d\d)(?::?(\d\d)(?::?(\d\d)(?:[.,](\d+))?)?)? ?Z$"#)
    static func key(_ raw: String) -> UTCKey? {
        guard let match = keyPattern.firstMatch(in: raw, range: NSRange(raw.startIndex..., in: raw)) else { return nil }
        func part(_ n: Int) -> String { guard let r = Range(match.range(at: n), in: raw) else { return "" }; return String(raw[r]) }
        let p = (1...6).map { Int(part($0)) ?? 0 }
        guard (1...12).contains(p[1]), (1...31).contains(p[2]), (0...23).contains(p[3]), (0...59).contains(p[4]), (0...59).contains(p[5]) else { return nil }
        let dc = DateComponents(year: p[0], month: p[1], day: p[2], hour: p[3], minute: p[4], second: p[5])
        guard let d = calendar.date(from: dc) else { return nil }
        let back = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: d)
        guard [back.year!, back.month!, back.day!, back.hour!, back.minute!, back.second!] == p else { return nil }
        return UTCKey(parts: p, fraction: part(7).replacingOccurrences(of: "0+$", with: "", options: .regularExpression))
    }
    // Fixed-width date parts and the original fractional precision preserve UTCKey ordering
    // for legacy times too (spaces, omitted minutes, and arbitrary fraction widths).
    static func orderedUTC(_ raw: String) -> String? {
        // All newly created rows use this normalized 27-byte spelling. Validate
        // its Gregorian components directly; imported legacy spellings still go
        // through the original exact parser.
        if raw.utf8.count == 27 {
            let bytes = Array(raw.utf8)
            let punctuation = bytes[4] == 45 && bytes[7] == 45 && bytes[10] == 84 &&
                              bytes[13] == 58 && bytes[16] == 58 && bytes[19] == 46 && bytes[26] == 90
            let date = [0,1,2,3,5,6,8,9,11,12,14,15,17,18]
            if punctuation && date.allSatisfy({ (48...57).contains(bytes[$0]) }) &&
               bytes[20..<26].allSatisfy({ (48...57).contains($0) }) {
                func pair(_ i: Int) -> Int { Int(bytes[i] - 48) * 10 + Int(bytes[i + 1] - 48) }
                let year = pair(0) * 100 + pair(2), month = pair(5), day = pair(8)
                if year >= 1583, (1...12).contains(month), pair(11) < 24, pair(14) < 60, pair(17) < 60 {
                    let leap = year % 4 == 0 && (year % 100 != 0 || year % 400 == 0)
                    let maxDay = month == 2 ? (leap ? 29 : 28) : [4,6,9,11].contains(month) ? 30 : 31
                    guard (1...maxDay).contains(day) else { return nil }
                    var output = Array(String(1_000_000 + year).utf8)
                    output.append(contentsOf: date.dropFirst(4).map { bytes[$0] })
                    output.append(46)
                    var end = 26
                    while end > 20 && bytes[end - 1] == 48 { end -= 1 }
                    output.append(contentsOf: bytes[20..<end])
                    return String(decoding: output, as: UTF8.self)
                }
            }
        }
        return key(raw).map(orderedUTC)
    }
    private static func orderedUTC(_ key: UTCKey) -> String {
        let p = key.parts
        return String(format: "%07d%02d%02d%02d%02d%02d.", 1_000_000 + p[0], p[1], p[2], p[3], p[4], p[5]) + key.fraction
    }
    static func parse(_ text: String) -> Date? {
        guard let k = key(text) else { return nil }; let p = k.parts
        return calendar.date(from: DateComponents(year: p[0], month: p[1], day: p[2], hour: p[3], minute: p[4], second: p[5]))?.addingTimeInterval(Double("0." + k.fraction) ?? 0)
    }
    static func date(_ raw: String) -> Date? {
        guard CRMValue.matches(raw, #"^\d{4}-\d{2}-\d{2}$"#) else { return nil }
        return parse(raw + "T00:00:00Z")
    }
    static func day(_ value: Date = Date()) -> String {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: value)
        return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
    }
    static func display(_ raw: String) -> String {
        guard let d = parse(raw) else { return raw }
        let f = DateFormatter(); f.dateStyle = .medium; f.timeStyle = .short; return f.string(from: d)
    }
}
