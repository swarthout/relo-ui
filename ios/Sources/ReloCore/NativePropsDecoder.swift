import Foundation

/// Decodes registered native props while retaining XML literal origin. Bound values are never
/// string-coerced; primitive XML literals are converted only when the requested Codable type asks.
public func decodeNativeProps<T: Decodable>(_ type: T.Type, from props: [String: PropValue]) throws -> T {
    let tracker = PropTracker()
    do {
        let value = try T(from: NativePropsDecoder(props: props, tracker: tracker))
        let unread = Set(props.keys).subtracting(tracker.read)
        guard unread.isEmpty else { throw ReloError(message: "Unknown or unread native props: \(unread.sorted().joined(separator: ", "))") }
        return value
    } catch let error as ReloError { throw error }
    catch { throw ReloError(message: "Invalid native props: \(error.localizedDescription)") }
}

private final class PropTracker { var read = Set<String>() }
private struct NativePropsDecoder: Decoder {
    let props: [String: PropValue], tracker: PropTracker
    var codingPath: [any CodingKey] = []; var userInfo: [CodingUserInfoKey: Any] = [:]
    func container<Key: CodingKey>(keyedBy type: Key.Type) throws -> KeyedDecodingContainer<Key> { .init(NativePropsContainer(props: props, tracker: tracker)) }
    func unkeyedContainer() throws -> any UnkeyedDecodingContainer { throw DecodingError.typeMismatch([JSONValue].self, .init(codingPath: codingPath, debugDescription: "Native props must decode as a keyed type")) }
    func singleValueContainer() throws -> any SingleValueDecodingContainer { throw DecodingError.typeMismatch([String: JSONValue].self, .init(codingPath: codingPath, debugDescription: "Native props must decode as a keyed type")) }
}

private struct NativePropsContainer<Key: CodingKey>: KeyedDecodingContainerProtocol {
    let props: [String: PropValue], tracker: PropTracker
    var codingPath: [any CodingKey] = []
    var allKeys: [Key] { props.keys.compactMap(Key.init(stringValue:)) }
    func contains(_ key: Key) -> Bool { props[key.stringValue] != nil }
    func decodeNil(forKey key: Key) throws -> Bool { let prop = try take(key); return prop.value == .null }
    private func take(_ key: Key) throws -> PropValue {
        guard let value = props[key.stringValue] else { throw DecodingError.keyNotFound(key, .init(codingPath: codingPath, debugDescription: "Missing native prop")) }
        tracker.read.insert(key.stringValue); return value
    }
    func decode(_ type: Bool.Type, forKey key: Key) throws -> Bool { let prop = try take(key); if prop.literal { guard let raw = prop.value.string, raw == "true" || raw == "false" else { throw mismatch(type, key) }; return raw == "true" }; guard let value = prop.value.bool else { throw mismatch(type, key) }; return value }
    func decode(_ type: String.Type, forKey key: Key) throws -> String { let prop = try take(key); guard let value = prop.value.string else { throw mismatch(type, key) }; return value }
    func decode(_ type: Double.Type, forKey key: Key) throws -> Double { let prop = try take(key); if prop.literal, let raw = prop.value.string, let value = Double(raw), value.isFinite { return value }; guard !prop.literal, let value = prop.value.number else { throw mismatch(type, key) }; return value }
    func decode(_ type: Float.Type, forKey key: Key) throws -> Float { Float(try decode(Double.self, forKey: key)) }
    func decode(_ type: Int.Type, forKey key: Key) throws -> Int { try integer(type, key, Int.init(exactly:)) }
    func decode(_ type: Int8.Type, forKey key: Key) throws -> Int8 { try integer(type, key, Int8.init(exactly:)) }
    func decode(_ type: Int16.Type, forKey key: Key) throws -> Int16 { try integer(type, key, Int16.init(exactly:)) }
    func decode(_ type: Int32.Type, forKey key: Key) throws -> Int32 { try integer(type, key, Int32.init(exactly:)) }
    func decode(_ type: Int64.Type, forKey key: Key) throws -> Int64 { try integer(type, key, Int64.init(exactly:)) }
    func decode(_ type: UInt.Type, forKey key: Key) throws -> UInt { try integer(type, key, UInt.init(exactly:)) }
    func decode(_ type: UInt8.Type, forKey key: Key) throws -> UInt8 { try integer(type, key, UInt8.init(exactly:)) }
    func decode(_ type: UInt16.Type, forKey key: Key) throws -> UInt16 { try integer(type, key, UInt16.init(exactly:)) }
    func decode(_ type: UInt32.Type, forKey key: Key) throws -> UInt32 { try integer(type, key, UInt32.init(exactly:)) }
    func decode(_ type: UInt64.Type, forKey key: Key) throws -> UInt64 { try integer(type, key, UInt64.init(exactly:)) }
    private func integer<T>(_ type: T.Type, _ key: Key, _ convert: (Double) -> T?) throws -> T { let value = try decode(Double.self, forKey: key); guard value.rounded() == value, let result = convert(value) else { throw mismatch(type, key) }; return result }
    func decode<T: Decodable>(_ type: T.Type, forKey key: Key) throws -> T {
        let prop = try take(key)
        if prop.literal { guard prop.value.string != nil else { throw mismatch(type, key) } }
        return try prop.value.decode(type)
    }
    func nestedContainer<NestedKey: CodingKey>(keyedBy type: NestedKey.Type, forKey key: Key) throws -> KeyedDecodingContainer<NestedKey> { throw mismatch([String: JSONValue].self, key) }
    func nestedUnkeyedContainer(forKey key: Key) throws -> any UnkeyedDecodingContainer { throw mismatch([JSONValue].self, key) }
    func superDecoder() throws -> any Decoder { throw DecodingError.dataCorrupted(.init(codingPath: codingPath, debugDescription: "Class inheritance is unsupported for native props")) }
    func superDecoder(forKey key: Key) throws -> any Decoder { throw mismatch(JSONValue.self, key) }
    private func mismatch<T>(_ type: T.Type, _ key: Key) -> DecodingError { .typeMismatch(type, .init(codingPath: codingPath + [key], debugDescription: "Invalid value for native prop \(key.stringValue)")) }
}
