import Foundation
import ReloRustInternal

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
        try decodeNodes(data, limit: limit, engineTransport: false)
    }

    @_spi(ReloRenderer) public static func decodeEngine(_ data: Data, limit: Int = 8 * 1024 * 1024) throws -> JSONValue {
        try decodeNodes(data, limit: limit, engineTransport: true)
    }
    @_spi(ReloRenderer) public static func decodeEngine(_ source: String, limit: Int = 8 * 1024 * 1024) throws -> JSONValue {
        try decodeEngine(Data(source.utf8), limit: limit)
    }
    private static func decodeNodes(_ data: Data, limit: Int, engineTransport: Bool) throws -> JSONValue {
        guard data.count <= limit else { try fail("JSON size limit", "limitExceeded") }
        guard let source = String(data: data, encoding: .utf8) else { try fail("Invalid UTF-8 JSON") }
        let nodes = try rustCall { try engineTransport ? decodeEngineJsonNodes(valueJson: source) : decodeJsonNodes(valueJson: source) }
        var index = 0
        func value() -> JSONValue {
            let node = nodes[index]; index += 1
            switch node {
            case .null: return .null
            case .boolean(let value): return .bool(value)
            case .number(let value): return .number(value)
            case .string(let value): return .string(value)
            case .array(let length): return .array((0..<length).map { _ in value() })
            case .object(let keys):
                var record = JSONRecord()
                for key in keys { record[key] = value() }
                return .object(record)
            }
        }
        return value()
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
