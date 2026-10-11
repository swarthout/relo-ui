import Foundation

public struct ReloError: Error, Sendable, Equatable, CustomStringConvertible {
    public let code: String
    public let message: String
    public let location: String?

    public init(code: String = "invalidArguments", message: String, location: String? = nil) {
        self.code = code
        self.message = message
        self.location = location
    }

    public var description: String { location.map { "\(message) (\($0))" } ?? message }
    public var value: JSONValue { .object(["code": .string(code), "message": .string(message)]) }
}

@inline(__always) func fail(_ message: String, _ code: String = "invalidArguments", location: String? = nil) throws -> Never {
    throw ReloError(code: code, message: message, location: location)
}

/// A JSON object whose keys use Unicode-scalar identity instead of Swift's
/// canonical-equivalence `String` hashing. This is the protocol's record type;
/// both `"é"` and `"e\u{301}"` may therefore exist in the same record.
public struct JSONRecord: Sendable, Equatable, Codable, ExpressibleByDictionaryLiteral, Sequence {
    public typealias Element = (key: String, value: JSONValue)
    public typealias DictionaryLiteralElement = (String, JSONValue)

    private struct Entry: Sendable {
        var key: String
        var value: JSONValue
    }

    private var entries: [Entry]
    // UTF-8 keys preserve scalar identity; Swift String keys normalize equality.
    private var positions: [[UInt8]: Int] = [:]
    private(set) var estimatedBytes = 0

    public init() { entries = [] }

    public init(_ dictionary: [String: JSONValue]) {
        entries = []
        for (key, value) in dictionary { self[key] = value }
    }

    public init(dictionaryLiteral elements: DictionaryLiteralElement...) {
        entries = []
        for (key, value) in elements { self[key] = value }
    }

    public var count: Int { entries.count }
    public var isEmpty: Bool { entries.isEmpty }
    public var keys: [String] { entries.map(\.key) }
    public var values: [JSONValue] { entries.map(\.value) }

    public subscript(key: String) -> JSONValue? {
        get { positions[Array(key.utf8)].map { entries[$0].value } }
        set {
            let identity = Array(key.utf8)
            if let index = positions[identity] {
                if let newValue { estimatedBytes += newValue.estimatedBytes - entries[index].value.estimatedBytes; entries[index].value = newValue }
                else {
                    estimatedBytes -= key.utf8.count + entries[index].value.estimatedBytes + 64
                    entries.remove(at: index); positions.removeValue(forKey: identity)
                    for offset in index..<entries.count { positions[Array(entries[offset].key.utf8)] = offset }
                }
            } else if let newValue {
                estimatedBytes += key.utf8.count + newValue.estimatedBytes + 64
                positions[identity] = entries.count; entries.append(Entry(key: key, value: newValue))
            }
        }
    }

    public func makeIterator() -> AnyIterator<Element> {
        var index = 0
        return AnyIterator {
            guard index < entries.count else { return nil }
            defer { index += 1 }
            let entry = entries[index]
            return (entry.key, entry.value)
        }
    }

    public func mapValues(_ transform: (JSONValue) throws -> JSONValue) rethrows -> JSONRecord {
        var result = JSONRecord()
        for entry in entries { result[entry.key] = try transform(entry.value) }
        return result
    }

    public static func == (lhs: JSONRecord, rhs: JSONRecord) -> Bool {
        guard lhs.count == rhs.count else { return false }
        // Copy-on-write storage identity makes equal snapshots constant-time.
        if lhs.entries.withUnsafeBufferPointer({ left in rhs.entries.withUnsafeBufferPointer { left.baseAddress == $0.baseAddress } }) { return true }
        return lhs.entries.allSatisfy { entry in rhs[entry.key].map { JSONValue.exactEqual(entry.value, $0) } ?? false }
    }

    private struct CodingKeyValue: CodingKey {
        let stringValue: String
        let intValue: Int? = nil
        init?(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { return nil }
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeyValue.self)
        entries = []
        for key in container.allKeys { self[key.stringValue] = try container.decode(JSONValue.self, forKey: key) }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeyValue.self)
        for entry in entries { try container.encode(entry.value, forKey: CodingKeyValue(stringValue: entry.key)!) }
    }
}

public enum JSONValue: Sendable, Equatable, Codable, CustomStringConvertible {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([JSONValue])
    case object(JSONRecord)

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() { self = .null }
        else if let value = try? container.decode(Bool.self) { self = .bool(value) }
        else if let value = try? container.decode(Double.self), value.isFinite { self = .number(value) }
        else if let value = try? container.decode(String.self) { self = .string(value) }
        else if let value = try? container.decode([JSONValue].self) { self = .array(value) }
        else { self = .object(try container.decode(JSONRecord.self)) }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null: try container.encodeNil()
        case .bool(let value): try container.encode(value)
        case .number(let value):
            guard value.isFinite else { throw ReloError(message: "Nonfinite number") }
            try container.encode(value)
        case .string(let value): try container.encode(value)
        case .array(let value): try container.encode(value)
        case .object(let value): try container.encode(value)
        }
    }

    public var description: String {
        (try? String(data: StrictJSON.encode(self), encoding: .utf8)) ?? "null"
    }

    public var string: String? { if case .string(let value) = self { value } else { nil } }
    public var bool: Bool? { if case .bool(let value) = self { value } else { nil } }
    public var number: Double? { if case .number(let value) = self { value } else { nil } }
    public var array: [JSONValue]? { if case .array(let value) = self { value } else { nil } }
    public var object: JSONRecord? { if case .object(let value) = self { value } else { nil } }

    public subscript(key: String) -> JSONValue? { object?[key] }

    var estimatedBytes: Int {
        switch self {
        case .null, .bool, .number: return 16
        case .string(let value): return value.utf8.count + 32
        case .object(let value): return value.estimatedBytes + 32
        case .array(let values): return values.reduce(32) { $0 + $1.estimatedBytes + 16 }
        }
    }

    public static func == (lhs: JSONValue, rhs: JSONValue) -> Bool { exactEqual(lhs, rhs) }

    static func exactEqual(_ lhs: JSONValue, _ rhs: JSONValue) -> Bool {
        switch (lhs, rhs) {
        case (.null, .null): true
        case (.bool(let a), .bool(let b)): a == b
        case (.number(let a), .number(let b)): a == b
        case (.string(let a), .string(let b)): scalarCompare(a, b) == 0
        case (.array(let a), .array(let b)): a.count == b.count && (a.withUnsafeBufferPointer { left in b.withUnsafeBufferPointer { left.baseAddress == $0.baseAddress } } || zip(a, b).allSatisfy(exactEqual))
        case (.object(let a), .object(let b)): a == b
        default: false
        }
    }
}

extension JSONEncoder {
    static var relo: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return encoder
    }
}

extension JSONDecoder {
    static var relo: JSONDecoder { JSONDecoder() }
}

public enum StrictJSON {
    public static func decode(_ data: Data, limit: Int = 8 * 1024 * 1024) throws -> JSONValue {
        guard data.count <= limit else { try fail("JSON size limit", "limitExceeded") }
        guard let source = String(data: data, encoding: .utf8) else { try fail("Invalid UTF-8 JSON") }
        var parser = JSONParser(source)
        return try parser.parse()
    }

    public static func decode(_ source: String, limit: Int = 8 * 1024 * 1024) throws -> JSONValue {
        try decode(Data(source.utf8), limit: limit)
    }

    /// Encodes without routing object keys through Swift Dictionary hashing,
    /// so scalar-distinct protocol keys survive the round trip.
    public static func encode(_ value: JSONValue) throws -> Data {
        func string(_ value: String) -> String {
            var result = "\""
            for scalar in value.unicodeScalars {
                switch scalar.value {
                case 0x22: result += "\\\""
                case 0x5C: result += "\\\\"
                case 0x08: result += "\\b"
                case 0x0C: result += "\\f"
                case 0x0A: result += "\\n"
                case 0x0D: result += "\\r"
                case 0x09: result += "\\t"
                case 0x00...0x1F: result += String(format: "\\u%04X", scalar.value)
                default: result.unicodeScalars.append(scalar)
                }
            }
            return result + "\""
        }
        func render(_ value: JSONValue) throws -> String {
            switch value {
            case .null: return "null"
            case .bool(let value): return value ? "true" : "false"
            case .number(let value):
                guard value.isFinite else { throw ReloError(message: "Nonfinite number") }
                return String(value)
            case .string(let value): return string(value)
            case .array(let values): return "[" + (try values.map(render)).joined(separator: ",") + "]"
            case .object(let record):
                return "{" + (try record.map { string($0.key) + ":" + (try render($0.value)) }).joined(separator: ",") + "}"
            }
        }
        return Data(try render(value).utf8)
    }
}

private struct JSONParser {
    let scalars: [Unicode.Scalar]
    var index = 0
    var depth = 0

    init(_ source: String) { scalars = Array(source.unicodeScalars) }

    mutating func parse() throws -> JSONValue {
        let value = try parseValue()
        skipSpace()
        guard index == scalars.count else { try fail("Trailing JSON content") }
        return value
    }

    mutating func parseValue() throws -> JSONValue {
        depth += 1; defer { depth -= 1 }
        guard depth <= 64 else { try fail("JSON nesting limit", "limitExceeded") }
        skipSpace()
        guard index < scalars.count else { try fail("Expected JSON value") }
        switch scalars[index] {
        case "{": return try parseObject()
        case "[": return try parseArray()
        case "\"": return .string(try parseString())
        case "t": try consume("true"); return .bool(true)
        case "f": try consume("false"); return .bool(false)
        case "n": try consume("null"); return .null
        default: return .number(try parseNumber())
        }
    }

    mutating func parseObject() throws -> JSONValue {
        index += 1; skipSpace()
        var entries = JSONRecord()
        if accept("}") { return .object(entries) }
        while true {
            guard accept("\"") else { try fail("JSON object keys must be quoted") }
            index -= 1
            let key = try parseString()
            guard entries[key] == nil else { try fail("Duplicate JSON key: \(key)") }
            skipSpace(); try expect(":")
            entries[key] = try parseValue()
            skipSpace()
            if accept("}") { return .object(entries) }
            try expect(","); skipSpace()
        }
    }

    mutating func parseArray() throws -> JSONValue {
        index += 1; skipSpace()
        var entries: [JSONValue] = []
        if accept("]") { return .array(entries) }
        while true {
            entries.append(try parseValue()); skipSpace()
            if accept("]") { return .array(entries) }
            try expect(","); skipSpace()
        }
    }

    mutating func parseString() throws -> String {
        try expect("\"")
        var result = String.UnicodeScalarView()
        while index < scalars.count {
            let scalar = scalars[index]; index += 1
            if scalar == "\"" { return String(result) }
            guard scalar.value >= 0x20 else { try fail("Control character in string") }
            if scalar != "\\" { result.append(scalar); continue }
            guard index < scalars.count else { try fail("Unfinished escape") }
            let escape = scalars[index]; index += 1
            switch escape {
            case "\"", "\\", "/": result.append(escape)
            case "b": result.append("\u{8}")
            case "f": result.append("\u{c}")
            case "n": result.append("\n")
            case "r": result.append("\r")
            case "t": result.append("\t")
            case "u":
                let first = try hex4()
                if (0xD800...0xDBFF).contains(first) {
                    try expect("\\"); try expect("u")
                    let second = try hex4()
                    guard (0xDC00...0xDFFF).contains(second), let scalar = Unicode.Scalar(0x10000 + ((first - 0xD800) << 10) + second - 0xDC00) else { try fail("Unpaired surrogate") }
                    result.append(scalar)
                } else {
                    guard !(0xDC00...0xDFFF).contains(first), let scalar = Unicode.Scalar(first) else { try fail("Unpaired surrogate") }
                    result.append(scalar)
                }
            default: try fail("Invalid escape")
            }
        }
        try fail("Unterminated string")
    }

    mutating func hex4() throws -> UInt32 {
        guard index + 4 <= scalars.count else { try fail("Unfinished Unicode escape") }
        var value: UInt32 = 0
        for _ in 0..<4 {
            let c = scalars[index]; index += 1
            let digit: UInt32
            switch c.value {
            case 48...57: digit = c.value - 48
            case 65...70: digit = c.value - 55
            case 97...102: digit = c.value - 87
            default: try fail("Invalid Unicode escape")
            }
            value = value * 16 + digit
        }
        return value
    }

    mutating func parseNumber() throws -> Double {
        let start = index
        if accept("-") {}
        guard index < scalars.count else { try fail("Invalid number") }
        if accept("0") {
            if index < scalars.count, scalars[index].properties.numericType != nil { try fail("Invalid leading zero") }
        } else {
            guard acceptDigit(allowZero: false) else { try fail("Invalid number") }
            while acceptDigit() {}
        }
        if accept(".") { guard acceptDigit() else { try fail("Invalid number") }; while acceptDigit() {} }
        if accept("e") || accept("E") {
            _ = accept("+") || accept("-")
            guard acceptDigit() else { try fail("Invalid number") }
            while acceptDigit() {}
        }
        let text = String(String.UnicodeScalarView(scalars[start..<index]))
        guard let value = Double(text), value.isFinite else { try fail("Expected finite number") }
        return value
    }

    mutating func skipSpace() {
        // JSON permits exactly space, horizontal tab, line feed, and carriage return.
        // Accepting the broader Unicode whitespace set makes otherwise-invalid payloads
        // platform-dependent and diverges from the Android parser.
        while index < scalars.count, [" ", "\t", "\n", "\r"].contains(scalars[index]) { index += 1 }
    }
    mutating func accept(_ scalar: Unicode.Scalar) -> Bool { guard index < scalars.count, scalars[index] == scalar else { return false }; index += 1; return true }
    mutating func acceptDigit(allowZero: Bool = true) -> Bool {
        guard index < scalars.count, scalars[index].value >= (allowZero ? 48 : 49), scalars[index].value <= 57 else { return false }
        index += 1; return true
    }
    mutating func expect(_ scalar: Unicode.Scalar) throws { guard accept(scalar) else { try fail("Expected JSON \(scalar)") } }
    mutating func consume(_ word: String) throws { for scalar in word.unicodeScalars { try expect(scalar) } }
}

func scalarCompare(_ lhs: String, _ rhs: String) -> Int {
    // Valid UTF-8 has the same lexicographic order as Unicode scalars, without
    // allocating two scalar arrays for every field access/equality comparison.
    if lhs.utf8.elementsEqual(rhs.utf8) { return 0 }
    return lhs.utf8.lexicographicallyPrecedes(rhs.utf8) ? -1 : 1
}

public extension JSONValue {
    static func encode<T: Encodable>(_ value: T) throws -> JSONValue { try StrictJSON.decode(JSONEncoder.relo.encode(value)) }
    func decode<T: Decodable>(_ type: T.Type = T.self) throws -> T { try JSONDecoder.relo.decode(type, from: StrictJSON.encode(self)) }
}
