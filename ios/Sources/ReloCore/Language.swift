import Foundation
#if !RELO_LEGACY_CORE
import ReloRustInternal
#endif

struct Budget {
    private(set) var work = 0
    private var start = ContinuousClock.now
    mutating func excludeCallbackTime(_ duration: Duration) { start = start.advanced(by: duration) }
    mutating func tick(_ amount: Int = 1) throws {
        work += amount
        if work > 100_000 || start.duration(to: .now) > .milliseconds(100) {
            try fail("Evaluation budget exceeded", "limitExceeded")
        }
    }
}

enum TokenKind: Equatable { case word(String), string(String), number(Double), symbol(String), eof }
struct Token: Equatable { let kind: TokenKind; let offset: Int }

private let keywords: Set<String> = ["let","be","set","to","toggle","call","with","into","emit","navigate","present","dismiss","if","then","else","try","catch","finally","end","return","true","false","null","not","and","or"]
let reserved: Set<String> = ["data", "props", "host", "event", "refs"]
func validIdentifier(_ value: String) -> Bool {
    guard let first = value.unicodeScalars.first, (first == "_" || CharacterSet.letters.contains(first)) else { return false }
    return value.unicodeScalars.dropFirst().allSatisfy { $0 == "_" || CharacterSet.alphanumerics.contains($0) } && !keywords.contains(value)
}

struct Lexer {
    static func tokens(_ source: String) throws -> [Token] {
        let scalars = Array(source.unicodeScalars)
        var result: [Token] = [], index = 0
        while index < scalars.count {
            let c = scalars[index], start = index
            if c.properties.isWhitespace { index += 1; continue }
            if c == "'" || c == "\"" {
                let quote = c; index += 1
                var text = String.UnicodeScalarView(), closed = false
                while index < scalars.count {
                    let x = scalars[index]; index += 1
                    if x == quote { closed = true; break }
                    guard x.value >= 0x20 else { try fail("Control character in string") }
                    if x != "\\" { text.append(x); continue }
                    guard index < scalars.count else { try fail("Unfinished escape") }
                    let e = scalars[index]; index += 1
                    switch e {
                    case "\"", "'", "\\", "/": text.append(e)
                    case "b": text.append("\u{8}")
                    case "f": text.append("\u{c}")
                    case "n": text.append("\n")
                    case "r": text.append("\r")
                    case "t": text.append("\t")
                    case "u":
                        guard index + 4 <= scalars.count else { try fail("Unfinished Unicode escape") }
                        let hex = String(String.UnicodeScalarView(scalars[index..<index+4])); index += 4
                        guard let first = UInt32(hex, radix: 16) else { try fail("Invalid Unicode escape") }
                        if (0xD800...0xDBFF).contains(first) {
                            guard index + 6 <= scalars.count, scalars[index] == "\\", scalars[index + 1] == "u" else { try fail("Unpaired surrogate") }
                            index += 2
                            let lowHex = String(String.UnicodeScalarView(scalars[index..<index+4])); index += 4
                            guard let second = UInt32(lowHex, radix: 16), (0xDC00...0xDFFF).contains(second),
                                  let scalar = Unicode.Scalar(0x10000 + ((first - 0xD800) << 10) + second - 0xDC00) else { try fail("Unpaired surrogate") }
                            text.append(scalar)
                        } else {
                            guard !(0xDC00...0xDFFF).contains(first), let scalar = Unicode.Scalar(first) else { try fail("Unpaired surrogate") }
                            text.append(scalar)
                        }
                    default: try fail("Invalid escape")
                    }
                }
                guard closed else { try fail("Unterminated string") }
                result.append(Token(kind: .string(String(text)), offset: start))
            } else if (48...57).contains(c.value) {
                var end = index
                while end < scalars.count, (48...57).contains(scalars[end].value) { end += 1 }
                if end < scalars.count, scalars[end] == "." {
                    end += 1; let fraction = end
                    while end < scalars.count, (48...57).contains(scalars[end].value) { end += 1 }
                    guard end > fraction else { try fail("Invalid number") }
                }
                if end < scalars.count, (scalars[end] == "e" || scalars[end] == "E") {
                    end += 1
                    if end < scalars.count, (scalars[end] == "+" || scalars[end] == "-") { end += 1 }
                    let exponent = end
                    while end < scalars.count, (48...57).contains(scalars[end].value) { end += 1 }
                    guard end > exponent else { try fail("Invalid number") }
                }
                let raw = String(String.UnicodeScalarView(scalars[index..<end]))
                guard raw.range(of: #"^(0|[1-9][0-9]*)(\.[0-9]+)?([eE][+-]?[0-9]+)?$"#, options: .regularExpression) != nil,
                      let value = Double(raw), value.isFinite else { try fail("Invalid number") }
                result.append(Token(kind: .number(value), offset: start)); index = end
            } else if c == "_" || CharacterSet.letters.contains(c) {
                index += 1
                while index < scalars.count, scalars[index] == "_" || CharacterSet.alphanumerics.contains(scalars[index]) { index += 1 }
                let word = String(String.UnicodeScalarView(scalars[start..<index]))
                result.append(Token(kind: .word(word), offset: start))
            } else {
                let two = index + 1 < scalars.count ? String(String.UnicodeScalarView(scalars[index...index+1])) : ""
                let symbol = ["??","==","!=","<=",">="].contains(two) ? two : String(c)
                guard ["?","??","==","!=","<=",">=","<",">","+","-","*","/","(",")","[","]","{","}",".",",",":",";","="].contains(symbol) else { try fail("Unknown token at \(index)") }
                result.append(Token(kind: .symbol(symbol), offset: start)); index += symbol.unicodeScalars.count
            }
            guard result.count <= 100_000 else { try fail("Too many tokens", "limitExceeded") }
        }
        result.append(Token(kind: .eof, offset: scalars.count)); return result
    }
}

struct ExpressionDependency: Hashable, Sendable { let name: String, field: String? }

indirect enum Expression: Sendable {
    case value(JSONValue), name(String), access(Expression, Expression), array([Expression]), object([(String, Expression)])
    case unary(String, Expression), binary(String, Expression, Expression)
    case conditional(Expression, Expression, Expression)

    /// Conservative top-level dependencies. Dynamic indices retain their base dependency.
    var dependencies: Set<ExpressionDependency> {
        switch self {
        case .value: return []
        case .name(let name): return [.init(name: name, field: nil)]
        case .access(.name(let name), .value(.string(let field))) where ["data", "props", "host"].contains(name):
            return [.init(name: name, field: field)]
        case .access(let base, let key), .binary(_, let base, let key): return base.dependencies.union(key.dependencies)
        case .unary(_, let value): return value.dependencies
        case .conditional(let condition, let yes, let no): return condition.dependencies.union(yes.dependencies).union(no.dependencies)
        case .array(let values): return values.reduce(into: []) { $0.formUnion($1.dependencies) }
        case .object(let values): return values.reduce(into: []) { $0.formUnion($1.1.dependencies) }
        }
    }

    func evaluate(read: (String) throws -> JSONValue, budget: inout Budget) throws -> JSONValue {
        try budget.tick()
        switch self {
        case .value(let value): return value
        case .name(let name): return try read(name)
        case .conditional(let condition, let yes, let no):
            guard let value = try condition.evaluate(read: read, budget: &budget).bool else { try fail("Expected boolean condition", "expressionError") }
            return try (value ? yes : no).evaluate(read: read, budget: &budget)
        case .array(let entries): return .array(try entries.map { try $0.evaluate(read: read, budget: &budget) })
        case .object(let entries):
            var value = JSONRecord()
            for (key, expression) in entries { value[key] = try expression.evaluate(read: read, budget: &budget) }
            return .object(value)
        case .access(let base, let key):
            let value = try base.evaluate(read: read, budget: &budget), index = try key.evaluate(read: read, budget: &budget)
            switch (value, index) {
            case (.object(let object), .string(let key)): return object[key] ?? .null
            case (.array(let array), .number(let number)) where number.rounded() == number && number >= 0 && number < Double(array.count): return array[Int(number)]
            case (.array, .number): try fail("Index out of range", "expressionError")
            default: try fail("Cannot access this value", "expressionError")
            }
        case .unary(let op, let expression):
            let value = try expression.evaluate(read: read, budget: &budget)
            if op == "not", case .bool(let bool) = value { return .bool(!bool) }
            if op == "-", case .number(let number) = value { let result = -number; guard result.isFinite else { try fail("Nonfinite number", "expressionError") }; return .number(result) }
            try fail("Invalid unary operand", "expressionError")
        case .binary(let op, let lhs, let rhs):
            let a = try lhs.evaluate(read: read, budget: &budget)
            if op == "??", a != .null { return a }
            if op == "and", a == .bool(false) { return .bool(false) }
            if op == "or", a == .bool(true) { return .bool(true) }
            let b = try rhs.evaluate(read: read, budget: &budget)
            switch op {
            case "??": return b
            case "and", "or": guard case .bool(let value) = b else { try fail("Expected boolean", "expressionError") }; return .bool(value)
            case "==", "!=": return .bool(JSONValue.exactEqual(a, b) == (op == "=="))
            case "in":
                if let values = b.array { for value in values { try budget.tick(); if JSONValue.exactEqual(a, value) { return .bool(true) } }; return .bool(false) }
                if let object = b.object, let key = a.string { return .bool(object[key] != nil) }
                try fail("Membership requires a list or string-keyed record", "expressionError")
            case "+":
                if let x = a.array, let y = b.array { guard x.count + y.count <= 1024 else { try fail("List concatenation limit", "limitExceeded") }; try budget.tick(x.count + y.count); return .array(x + y) }
                if case .string(let x) = a, case .string(let y) = b { return .string(x + y) }
                return try numeric(a, b, +)
            case "-": return try numeric(a, b, -)
            case "*": return try numeric(a, b, *)
            case "/":
                guard b.number != 0 else { try fail("Division by zero", "expressionError") }
                return try numeric(a, b, /)
            default:
                let comparison: Int
                if case .string(let x) = a, case .string(let y) = b { comparison = scalarCompare(x, y) }
                else if let x = a.number, let y = b.number { comparison = x == y ? 0 : (x < y ? -1 : 1) }
                else { try fail("Invalid comparison", "expressionError") }
                return .bool(op == "<" ? comparison < 0 : op == "<=" ? comparison <= 0 : op == ">" ? comparison > 0 : comparison >= 0)
            }
        }
    }

    private func numeric(_ a: JSONValue, _ b: JSONValue, _ operation: (Double, Double) -> Double) throws -> JSONValue {
        guard let x = a.number, let y = b.number else { try fail("Expected number", "expressionError") }
        let value = operation(x, y); guard value.isFinite else { try fail("Nonfinite number", "expressionError") }
        return .number(value)
    }
}

struct ExpressionParser {
    let tokens: [Token]; var index = 0
    private var depth = 0
    init(_ source: String) throws { tokens = try Lexer.tokens(source) }
    init(tokens: [Token], index: Int = 0) { self.tokens = tokens; self.index = index }

    mutating func parse() throws -> Expression {
        depth += 1; defer { depth -= 1 }
        guard depth <= 64 else { try fail("Expression nesting limit", "limitExceeded") }
        let condition = try coalesce()
        guard takeSymbol("?") else { return condition }
        let yes = try parse(); try expectSymbol(":")
        return .conditional(condition, yes, try parse())
    }
    mutating func finish() throws { guard case .eof = tokens[index].kind else { try fail("Unexpected expression token") } }

    private mutating func coalesce() throws -> Expression { try binary(next: { try $0.logicalOr() }, operators: ["??"]) }
    private mutating func logicalOr() throws -> Expression { try binary(next: { try $0.logicalAnd() }, words: ["or"]) }
    private mutating func logicalAnd() throws -> Expression { try binary(next: { try $0.equality() }, words: ["and"]) }
    private mutating func equality() throws -> Expression { try binary(next: { try $0.comparison() }, operators: ["==", "!="]) }
    private mutating func comparison() throws -> Expression { try binary(next: { try $0.sum() }, operators: ["<", "<=", ">", ">="], words: ["in"]) }
    private mutating func sum() throws -> Expression { try binary(next: { try $0.product() }, operators: ["+", "-"]) }
    private mutating func product() throws -> Expression { try binary(next: { try $0.unary() }, operators: ["*", "/"]) }

    private mutating func unary() throws -> Expression {
        if takeWord("not") { return .unary("not", try unary()) }
        if takeSymbol("-") { return .unary("-", try unary()) }
        return try access()
    }
    private mutating func access() throws -> Expression {
        var expression = try primary()
        while true {
            if takeSymbol(".") { expression = .access(expression, .value(.string(try name()))) }
            else if takeSymbol("[") { let key = try parse(); try expectSymbol("]"); expression = .access(expression, key) }
            else { return expression }
        }
    }
    private mutating func primary() throws -> Expression {
        switch tokens[index].kind {
        case .string(let value): index += 1; return .value(.string(value))
        case .number(let value): index += 1; return .value(.number(value))
        case .word("true"): index += 1; return .value(.bool(true))
        case .word("false"): index += 1; return .value(.bool(false))
        case .word("null"): index += 1; return .value(.null)
        case .word(let value): guard validIdentifier(value) else { try fail("Invalid identifier: \(value)") }; index += 1; return .name(value)
        case .symbol("("): index += 1; let value = try parse(); try expectSymbol(")"); return value
        case .symbol("["):
            index += 1; var values: [Expression] = []
            if !takeSymbol("]") { repeat { values.append(try parse()) } while takeSymbol(","); try expectSymbol("]") }
            return .array(values)
        case .symbol("{"):
            index += 1; var values: [(String, Expression)] = []
            if !takeSymbol("}") {
                repeat {
                    let key: String
                    if case .string(let value) = tokens[index].kind { key = value; index += 1 } else { key = try name() }
                    guard !values.contains(where: { scalarCompare($0.0, key) == 0 }) else { try fail("Duplicate record key") }
                    try expectSymbol(":"); values.append((key, try parse()))
                } while takeSymbol(",")
                try expectSymbol("}")
            }
            return .object(values)
        default: try fail("Expected expression")
        }
    }

    private mutating func binary(next: (inout ExpressionParser) throws -> Expression, operators: Set<String> = [], words: Set<String> = []) throws -> Expression {
        var value = try next(&self)
        while true {
            let op: String?
            if case .symbol(let symbol) = tokens[index].kind, operators.contains(symbol) { op = symbol }
            else if case .word(let word) = tokens[index].kind, words.contains(word) { op = word }
            else { op = nil }
            guard let op else { return value }
            index += 1; value = .binary(op, value, try next(&self))
        }
    }
    mutating func name() throws -> String { guard case .word(let value) = tokens[index].kind, validIdentifier(value) else { try fail("Expected identifier") }; index += 1; return value }
    mutating func takeWord(_ word: String) -> Bool { guard tokens[index].kind == .word(word) else { return false }; index += 1; return true }
    mutating func takeSymbol(_ value: String) -> Bool { guard tokens[index].kind == .symbol(value) else { return false }; index += 1; return true }
    mutating func expectSymbol(_ value: String) throws { guard takeSymbol(value) else { try fail("Expected \(value)") } }
}

public func evaluateExpression(_ source: String, values: [String: JSONValue] = [:]) throws -> JSONValue {
#if RELO_LEGACY_CORE
    var parser = try ExpressionParser(source), budget = Budget()
    let expression = try parser.parse(); try parser.finish()
    return try expression.evaluate(read: { name in guard let value = values[name] else { try fail("Unknown identifier: \(name)", "expressionError") }; return value }, budget: &budget)
#else
    let input=try rustString(.object(JSONRecord(values)))
    return try StrictJSON.decode(Data(rustCall {try ReloRustInternal.evaluateExpression(source:source,valuesJson:input)}.utf8))
#endif
}

enum StatementKind { case letValue, set, toggle, call, emit, navigate, present, dismiss, ifValue, tryValue, returnValue }
indirect enum Statement {
    case simple(StatementKind, name: String = "", value: Expression? = nil, into: String? = nil)
    case conditional(Expression, [Statement], [Statement])
    case attempt([Statement], catchName: String?, catchBody: [Statement], finallyBody: [Statement])
}

struct ScriptParser {
    var parser: ExpressionParser
    init(_ source: String) throws { parser = try ExpressionParser(source) }
    mutating func parse() throws -> [Statement] { let value = try block(stops: []); try parser.finish(); return value }

    private mutating func block(stops: Set<String>) throws -> [Statement] {
        var result: [Statement] = []
        while case .word(let word) = parser.tokens[parser.index].kind, !stops.contains(word) {
            let compound = word == "if" || word == "try"
            result.append(try statement())
            if parser.takeSymbol(";") { continue }
            if !compound, !isStop(stops) { try fail("Commands require semicolons") }
        }
        return result
    }
    private mutating func isStop(_ stops: Set<String>) -> Bool {
        if case .eof = parser.tokens[parser.index].kind { return true }
        if case .word(let word) = parser.tokens[parser.index].kind { return stops.contains(word) }
        return false
    }
    private mutating func statement() throws -> Statement {
        if parser.takeWord("let") { let name = try parser.name(); guard parser.takeWord("be") else { try fail("Expected be") }; return .simple(.letValue, name: name, value: try parser.parse()) }
        if parser.takeWord("set") { let path = try writablePath(); guard parser.takeWord("to") else { try fail("Expected to") }; return .simple(.set, name: path, value: try parser.parse()) }
        if parser.takeWord("toggle") { return .simple(.toggle, name: try writablePath()) }
        if parser.takeWord("call") {
            let callable = try callable(); let value = parser.takeWord("with") ? try parser.parse() : .value(.object([:])); var into: String?
            if parser.takeWord("into") { into = try parser.name() }
            return .simple(.call, name: callable, value: value, into: into)
        }
        if parser.takeWord("emit") { let name = try parser.name(); let value = parser.takeWord("with") ? try parser.parse() : .value(.null); return .simple(.emit, name: name, value: value) }
        for (word, kind) in [("navigate", StatementKind.navigate), ("present", .present)] where parser.takeWord(word) {
            guard case .string(let route) = parser.tokens[parser.index].kind, !route.isEmpty else { try fail("Expected route string") }; parser.index += 1
            let value = parser.takeWord("with") ? try parser.parse() : .value(.object([:])); return .simple(kind, name: route, value: value)
        }
        if parser.takeWord("dismiss") { return .simple(.dismiss) }
        if parser.takeWord("return") { return .simple(.returnValue) }
        if parser.takeWord("if") {
            let condition = try parser.parse(); guard parser.takeWord("then") else { try fail("Expected then") }
            let body = try block(stops: ["else", "end"]), alternative = parser.takeWord("else") ? try block(stops: ["end"]) : []
            guard parser.takeWord("end") else { try fail("Expected end") }; return .conditional(condition, body, alternative)
        }
        if parser.takeWord("try") {
            let body = try block(stops: ["catch", "finally", "end"]); var name: String?, caught: [Statement] = [], cleanup: [Statement] = []
            if parser.takeWord("catch") { name = try parser.name(); caught = try block(stops: ["finally", "end"]) }
            if parser.takeWord("finally") { cleanup = try block(stops: ["end"]) }
            guard name != nil || !cleanup.isEmpty, parser.takeWord("end") else { try fail("try requires catch or finally") }
            return .attempt(body, catchName: name, catchBody: caught, finallyBody: cleanup)
        }
        try fail("Expected command")
    }
    private mutating func writablePath() throws -> String {
        var value: String
        if parser.takeWord("host") { value = "host" } else { value = try parser.name() }
        while parser.takeSymbol(".") { value += "." + (try parser.name()) }
        return value
    }
    private mutating func callable() throws -> String {
        var value: String
        if parser.takeWord("refs") { value = "refs" } else { value = try parser.name() }
        try parser.expectSymbol("."); value += "." + (try parser.name())
        if value.hasPrefix("refs.") { try parser.expectSymbol("."); value += "." + (try parser.name()) }
        return value
    }
}
