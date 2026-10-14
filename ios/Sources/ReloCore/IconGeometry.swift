import Foundation
import ReloRustInternal

/// The only vector input accepted by Icon. This is geometry, never an SVG document.
public struct IconGeometry: Sendable, Equatable {
    public struct Command: Sendable, Equatable {
        public enum Kind: String, Sendable { case move, line, cubic, quadratic, close }
        public let kind: Kind
        public let values: [Double]
    }
    public let commands: [Command]
    public static let maximumBytes = 16_384
    public static let maximumSegments = 2_048

    public static func parse(_ paths: [String]) throws -> IconGeometry {
#if RELO_LEGACY_CORE
        return try legacyParse(paths)
#else
        let commands=try StrictJSON.decode(Data(rustCall {try parseIconGeometry(paths:paths)}.utf8)).array!
        let kinds:[String:Command.Kind]=["M":.move,"L":.line,"C":.cubic,"Q":.quadratic,"Z":.close]
        return .init(commands:commands.map {value in let item=value.object!;return .init(kind:kinds[item["kind"]!.string!]!,values:item["values"]!.array!.map {$0.number!})})
#endif
    }
    static func legacyParse(_ paths:[String]) throws -> IconGeometry {
        guard !paths.isEmpty, paths.count <= 64,
              paths.reduce(0, { $0 + $1.utf8.count }) <= maximumBytes else {
            throw ReloError(code: "limitExceeded", message: "Icon path size/count limit")
        }
        var result: [Command] = []
        for path in paths {
            var parser = PathParser(path, remaining: maximumSegments - result.count)
            result += try parser.parse()
        }
        guard result.count <= maximumSegments, result.reduce(0, { $0 + 8 + $1.values.count * 8 }) <= 32_768 else {
            throw ReloError(code: "limitExceeded", message: "Icon geometry limit")
        }
        return IconGeometry(commands: result)
    }
}

extension IconGeometry {
    private struct CacheKey: Hashable { let paths: [String] }
    @MainActor private static var cache: [CacheKey: (IconGeometry, Int)] = [:]
    @MainActor private static var recent: [CacheKey] = []
    @MainActor private static var cacheBytes = 0
    /// Successful geometry only; both retained source and canonical commands count toward the cap.
    @MainActor static func cached(_ paths: [String]) throws -> IconGeometry {
        let key = CacheKey(paths: paths)
        if let entry = cache[key] { recent.removeAll { $0 == key }; recent.append(key); return entry.0 }
        let geometry = try parse(paths)
        let bytes = paths.reduce(0) { $0 + $1.utf8.count } + geometry.commands.reduce(0) { $0 + 32 + $1.values.count * 8 }
        while !recent.isEmpty && (recent.count >= 64 || cacheBytes + bytes > 524_288) { let oldest = recent.removeFirst(); cacheBytes -= cache.removeValue(forKey: oldest)!.1 }
        if bytes <= 524_288 { cache[key] = (geometry, bytes); recent.append(key); cacheBytes += bytes }
        return geometry
    }
}

private struct Point {
    var x: Double = 0, y: Double = 0
    static func + (a: Point, b: Point) -> Point { Point(x: a.x + b.x, y: a.y + b.y) }
    static func - (a: Point, b: Point) -> Point { Point(x: a.x - b.x, y: a.y - b.y) }
}

/// ASCII scanner with bounded input and progress; no permissive platform SVG parsers.
private struct PathParser {
    let bytes: [UInt8], remaining: Int
    var offset = 0, current = Point(), start = Point(), control = Point()
    var previous: UInt8 = 0, commands: [IconGeometry.Command] = []
    init(_ source: String, remaining: Int) { bytes = Array(source.utf8); self.remaining = remaining }
    mutating func parse() throws -> [IconGeometry.Command] {
        var command: UInt8 = 0
        skipWhitespace()
        guard offset < bytes.count, bytes[offset] == 77 || bytes[offset] == 109 else { try bad("Path must begin with moveto") }
        while offset < bytes.count {
            let before = offset
            if isLetter(bytes[offset]) {
                command = bytes[offset]; offset += 1
                guard Array("MmLlHhVvCcSsQqTtAaZz".utf8).contains(command) else { try bad("Unsupported path command") }
                skipWhitespace()
                guard offset == bytes.count || bytes[offset] != 44 else { try bad("Comma after command") }
            } else if command == 0 { try bad("Expected path command") }
            let upper = command >= 97 ? command - 32 : command
            let relative = command >= 97
            let origin = relative ? current : Point()
            func point(_ x: Double, _ y: Double) -> Point { origin + Point(x: x, y: y) }
            switch upper {
            case 90:
                try append(.close, []); current = start; command = 0
            case 77, 76, 84:
                let x = try number(), y = try number(), next = point(x, y)
                if upper == 84 {
                    let reflected = previous == 81 || previous == 84 ? current + (current - control) : current
                    try append(.quadratic, [reflected.x, reflected.y, next.x, next.y]); control = reflected
                } else { try append(upper == 77 ? .move : .line, [next.x, next.y]) }
                current = next
                if upper == 77 { start = next; command = relative ? 108 : 76 }
            case 72:
                let x = try number() + (relative ? current.x : 0); try append(.line, [x, current.y]); current.x = x
            case 86:
                let y = try number() + (relative ? current.y : 0); try append(.line, [current.x, y]); current.y = y
            case 67:
                let a = point(try number(), try number()), b = point(try number(), try number()), end = point(try number(), try number())
                try append(.cubic, [a.x, a.y, b.x, b.y, end.x, end.y]); control = b; current = end
            case 83:
                let a = previous == 67 || previous == 83 ? current + (current - control) : current
                let b = point(try number(), try number()), end = point(try number(), try number())
                try append(.cubic, [a.x, a.y, b.x, b.y, end.x, end.y]); control = b; current = end
            case 81:
                let a = point(try number(), try number()), end = point(try number(), try number())
                try append(.quadratic, [a.x, a.y, end.x, end.y]); control = a; current = end
            case 65:
                let rx = try number(), ry = try number(), rotation = try number()
                let large = try flag(), sweep = try flag(), end = point(try number(), try number())
                guard rx >= 0, ry >= 0 else { try bad("Negative arc radius") }
                try arc(rx: rx, ry: ry, rotation: rotation, large: large, sweep: sweep, end: end); current = end
            default: try bad("Unsupported path command")
            }
            previous = upper
            skipWhitespace()
            guard offset > before else { try bad("Path parser made no progress") }
            if offset < bytes.count, bytes[offset] == 44 {
                guard command != 0 else { try bad("Unexpected comma") }
                offset += 1; skipWhitespace()
                guard offset < bytes.count, !isLetter(bytes[offset]), bytes[offset] != 44 else { try bad("Missing argument after comma") }
            }
        }
        return commands
    }
    mutating func append(_ kind: IconGeometry.Command.Kind, _ values: [Double]) throws {
        guard commands.count < remaining else { throw ReloError(code: "limitExceeded", message: "Icon segment limit") }
        guard values.allSatisfy({ $0.isFinite && abs($0) <= 4_096 }) else { try bad("Icon coordinate out of bounds") }
        commands.append(.init(kind: kind, values: values))
    }
    func bad(_ message: String) throws -> Never { throw ReloError(message: message, location: "path byte \(offset)") }
    func isLetter(_ value: UInt8) -> Bool { (65...90).contains(value) || (97...122).contains(value) }
    func isDigit(_ value: UInt8) -> Bool { (48...57).contains(value) }
    mutating func skipWhitespace() { while offset < bytes.count, [9, 10, 13, 32].contains(bytes[offset]) { offset += 1 } }
    mutating func separator() throws {
        skipWhitespace()
        if offset < bytes.count, bytes[offset] == 44 { offset += 1; skipWhitespace(); guard offset < bytes.count, bytes[offset] != 44 else { try bad("Invalid separator") } }
    }
    mutating func number() throws -> Double {
        try separator(); let begin = offset
        if offset < bytes.count, bytes[offset] == 43 || bytes[offset] == 45 { offset += 1 }
        var digits = 0
        while offset < bytes.count, isDigit(bytes[offset]) { digits += 1; offset += 1 }
        if offset < bytes.count, bytes[offset] == 46 {
            offset += 1
            while offset < bytes.count, isDigit(bytes[offset]) { digits += 1; offset += 1 }
        }
        guard digits > 0 else { try bad("Expected path number") }
        if offset < bytes.count, bytes[offset] == 101 || bytes[offset] == 69 {
            offset += 1
            if offset < bytes.count, bytes[offset] == 43 || bytes[offset] == 45 { offset += 1 }
            let exponent = offset
            while offset < bytes.count, isDigit(bytes[offset]) { offset += 1 }
            guard offset > exponent else { try bad("Invalid exponent") }
        }
        guard let value = Double(String(decoding: bytes[begin..<offset], as: UTF8.self)), value.isFinite, abs(value) <= 4_096 else { try bad("Invalid/bounded path number") }
        return value
    }
    mutating func flag() throws -> Bool {
        try separator()
        guard offset < bytes.count, bytes[offset] == 48 || bytes[offset] == 49 else { try bad("Arc flag must be 0 or 1") }
        defer { offset += 1 }; return bytes[offset] == 49
    }
    /// SVG endpoint-to-center conversion. At most four cubic curves per arc.
    mutating func arc(rx originalX: Double, ry originalY: Double, rotation: Double, large: Bool, sweep: Bool, end: Point) throws {
        guard end != current else { return }
        guard originalX > 0, originalY > 0 else { try append(.line, [end.x, end.y]); return }
        let phi = rotation.truncatingRemainder(dividingBy: 360) * .pi / 180, c = cos(phi), s = sin(phi)
        let half = Point(x: (current.x - end.x) / 2, y: (current.y - end.y) / 2)
        let x = c * half.x + s * half.y, y = -s * half.x + c * half.y
        var rx = originalX, ry = originalY
        let correction = hypot(x / rx, y / ry)
        guard correction.isFinite else { try bad("Degenerate arc") }
        if correction > 1 { rx *= correction; ry *= correction }
        guard rx.isFinite, ry.isFinite, rx <= 4_096, ry <= 4_096 else { try bad("Arc radius out of bounds") }
        let nx = x / rx, ny = y / ry, denominator = nx * nx + ny * ny
        guard denominator.isFinite, denominator > 0 else { try bad("Degenerate arc") }
        let coefficient = (large == sweep ? -1.0 : 1.0) * sqrt(max(0, (1 - denominator) / denominator))
        let centerX = coefficient * rx * ny, centerY = -coefficient * ry * nx
        let center = Point(x: c * centerX - s * centerY + (current.x + end.x) / 2,
                           y: s * centerX + c * centerY + (current.y + end.y) / 2)
        let a = Point(x: (x - centerX) / rx, y: (y - centerY) / ry)
        let b = Point(x: (-x - centerX) / rx, y: (-y - centerY) / ry)
        var angle = atan2(a.y, a.x), delta = atan2(a.x * b.y - a.y * b.x, a.x * b.x + a.y * b.y)
        if !sweep && delta > 0 { delta -= 2 * .pi }
        if sweep && delta < 0 { delta += 2 * .pi }
        guard angle.isFinite, delta.isFinite, center.x.isFinite, center.y.isFinite else { try bad("Invalid arc") }
        let count = max(1, min(4, Int(ceil(abs(delta) / (.pi / 2)))))
        let step = delta / Double(count)
        func mapped(_ x: Double, _ y: Double) -> Point { Point(x: center.x + c * rx * x - s * ry * y, y: center.y + s * rx * x + c * ry * y) }
        for index in 0..<count {
            let next = angle + step, k = 4 / 3 * tan(step / 4)
            let p1 = mapped(cos(angle) - k * sin(angle), sin(angle) + k * cos(angle))
            let p2 = mapped(cos(next) + k * sin(next), sin(next) - k * cos(next))
            let target = index == count - 1 ? end : mapped(cos(next), sin(next))
            try append(.cubic, [p1.x, p1.y, p2.x, p2.y, target.x, target.y]); angle = next
        }
    }
}

extension Point: Equatable {}
