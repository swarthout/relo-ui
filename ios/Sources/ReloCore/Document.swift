#if RELO_LEGACY_CORE
import Foundation

private final class CachedSyntax: NSObject, @unchecked Sendable {
    let root: Element, definitions: [String: Definition]
    init(root: Element, definitions: [String: Definition]) { self.root = root; self.definitions = definitions }
}
private final class SyntaxCache: @unchecked Sendable {
    static let shared = SyntaxCache()
    let entries = NSCache<NSString, CachedSyntax>()
    private init() { entries.countLimit = 16; entries.totalCostLimit = 4 * 1024 * 1024 }
}

public struct RemoteDocument: Sendable {
    public let source: String
    public let data: JSONRecord
    public let format: Int
    let root: Element
    let definitions: [String: Definition]

    public init(source: String, data: JSONRecord = [:], format: Int = 1) throws {
        guard format == 1 else { try fail("Unsupported document format: \(format)") }
        guard source.utf8.count <= 1_048_576 else { try fail("Source size limit", "limitExceeded") }
        guard source.range(of: #"<!\s*(DOCTYPE|ENTITY)"#, options: [.regularExpression, .caseInsensitive]) == nil else { try fail("DTD and entities are forbidden") }
        if let cached = SyntaxCache.shared.entries.object(forKey: source as NSString) {
            self.source = source; self.data = data; self.format = format
            self.root = cached.root; self.definitions = cached.definitions
            return
        }
        let parsed = try XMLDocumentParser.parse(source)
        var definitions: [String: Definition] = [:]
        let root: Element
        if parsed.tag == "UI" {
            guard parsed.attributes.isEmpty, !parsed.children.isEmpty else { try fail("Invalid UI root", location: parsed.location) }
            let definitionElements = parsed.children.dropLast()
            guard definitionElements.allSatisfy({ $0.tag == "Component" }), parsed.children.last?.tag != "Component" else { try fail("UI requires definitions followed by one rendered root") }
            for element in definitionElements {
                guard Set(element.attributes.keys).isSubset(of: ["name", "props"]), element.children.count == 1,
                      let name = element.attributes["name"], validIdentifier(name), definitions[name] == nil else { try fail("Invalid Component definition", location: element.location) }
                let props = try parseProps(element.attributes["props"] ?? "")
                var slots = Set<String>(), events = Set<String>()
                try walk(element.children[0]) { node in
                    if node.tag == "Slot" {
                        let name = node.attributes["name"] ?? "default"
                        guard slots.insert(name).inserted else { try fail("Duplicate slot") }
                    }
                    for handler in node.handlers.values { collectEmits(handler.statements, into: &events) }
                }
                definitions[name] = Definition(name: name, props: props, root: element.children[0], slots: slots, events: events)
            }
            root = parsed.children.last!
        } else { root = parsed }
        guard !structural.contains(root.tag) else { try fail("A rendered root is required") }
        try walk(root) { guard $0.tag != "UI" && $0.tag != "Component" else { try fail("Nested document/definition") } }
        for definition in definitions.values {
            guard !structural.contains(definition.root.tag) else { try fail("Component needs a rendered root") }
            try walk(definition.root) { guard $0.tag != "UI" && $0.tag != "Component" else { try fail("Nested definition") } }
        }
        self.source = source; self.data = data; self.format = format; self.root = root; self.definitions = definitions
        // Source, parsed attributes and ASTs remain bounded independently of host data.
        SyntaxCache.shared.entries.setObject(CachedSyntax(root: root, definitions: definitions), forKey: source as NSString, cost: max(1, source.utf8.count * 4))
    }

    public static func decode(_ data: Data) throws -> RemoteDocument {
        guard case .object(let envelope) = try StrictJSON.decode(data) else { try fail("Envelope must be a record") }
        if envelope.keys.contains(where: { ["entry", "requires", "props"].contains($0) }) { try fail("Removed envelope fields: migrate to source/data") }
        guard let source = envelope["source"]?.string else { try fail("Missing source") }
        let format: Int
        if let number = envelope["format"]?.number, number == 1 { format = 1 }
        else if envelope["format"] == nil { format = 1 }
        else { try fail("Unsupported format") }
        let documentData: JSONRecord
        if let value = envelope["data"] { guard let object = value.object else { try fail("data must be a record") }; documentData = object }
        else { documentData = [:] }
        return try RemoteDocument(source: source, data: documentData, format: format)
    }

    public static func decode(_ source: String) throws -> RemoteDocument { try decode(Data(source.utf8)) }
    public static func compile(source: String, data: JSONRecord = [:], format: Int = 1) throws -> RemoteDocument {
        try RemoteDocument(source: source, data: data, format: format)
    }
    @MainActor public func validate(using runtime: ReloRuntime) throws {
        let session = try runtime.session(document: self); session.close()
    }
}

struct Handler { let statements: [Statement]; let latest: Bool; let busy: String? }
struct Definition { let name: String; let props: [(String, Expression?)]; let root: Element; let slots: Set<String>; let events: Set<String> }
final class Element: @unchecked Sendable {
    let tag: String, attributes: [String: String], children: [Element], location: String
    let dependencies: [String: Set<ExpressionDependency>]
    let site: Int, expressions: [String: Expression], handlers: [String: Handler]

    init(tag: String, attributes: [String: String], children: [Element], site: Int, location: String) throws {
        self.tag = tag; self.attributes = attributes; self.children = children; self.site = site; self.location = location
        var expressions: [String: Expression] = [:]
        for (key, source) in attributes where key.hasPrefix("bind-") || ["state", "if", "show", "in"].contains(key) || (key == "key" && ["For","Item"].contains(tag)) {
            do { var parser = try ExpressionParser(source); expressions[key] = try parser.parse(); try parser.finish() }
            catch let error as ReloError { throw ReloError(code: error.code, message: error.message, location: "\(location), \(tag).\(key)") }
        }
        self.expressions = expressions
        self.dependencies = expressions.mapValues(\.dependencies)
        var handlers: [String: Handler] = [:]
        for (key, source) in attributes where key.hasPrefix("on-") && !key.hasSuffix(".busy") {
            let parts = key.dropFirst(3).split(separator: ".").map(String.init)
            guard (parts.count == 1 || parts == [parts[0], "latest"]), handlers[parts[0]] == nil else { try fail("Unknown or duplicate event modifier: \(key)") }
            var parser = try ScriptParser(source)
            handlers[parts[0]] = Handler(statements: try parser.parse(), latest: parts.count == 2, busy: attributes["on-\(parts[0]).busy"])
        }
        for key in attributes.keys where key.hasPrefix("on-") && key.hasSuffix(".busy") {
            let event = String(key.dropFirst(3).dropLast(5)); guard handlers[event] != nil else { try fail("Busy requires a handler") }
        }
        self.handlers = handlers
        if let classes = attributes["class"] { try validateClasses(classes, tag: tag, enforceApplicability: false) }
    }
}

func validateClasses(_ value: String, tag: String, enforceApplicability: Bool = true) throws {
    let colors: Set<String> = ["primary","secondary","disabled","background","surface","accent","on-accent","danger","on-danger","surface-disabled","separator","foreground","muted","muted-foreground","card","card-foreground","border","input","ring","accent-foreground","primary-foreground","secondary-foreground","destructive","destructive-foreground","success","on-success","warning"]
    let controls: Set<String> = ["button-prominent","button-plain","button-bordered","input-outlined","input-filled","toggle-default","border","border-0","border-2","rounded-none","rounded-sm","rounded-md","rounded-lg","rounded-xl","rounded-2xl","rounded-card","rounded-control","rounded-full","shadow-sm","shadow-none","font-medium","font-semibold","font-bold","font-normal","text-left","text-right","text-center","line-through"]
    let fonts: Set<String> = ["large-title","title","headline","body","callout","caption","button"]
    var controlStyle: String?
    let motion = try MotionPlan.compile(value, states: 1 << 31)
    for full in value.split(whereSeparator: { $0.isWhitespace }).map(String.init) {
        if motion.recognized.contains(full) {
            let token = String(full.split(separator: ":").last!)
            if (motion.enter + motion.exit).contains(token) && !token.hasPrefix("scale-") && !token.contains("translate-") && !token.contains("rotate-") && !token.hasPrefix("origin-") {
                try validateClasses(token, tag: tag, enforceApplicability: enforceApplicability)
            } else if full.hasPrefix("motion-safe:") || full.hasPrefix("motion-reduce:") {
                let stripped = full.split(separator: ":").dropFirst().joined(separator: ":")
                if stripped != full { try validateClasses(stripped, tag: tag, enforceApplicability: enforceApplicability) }
            }
            continue
        }
        let parts = full.split(separator: ":").map(String.init); guard parts.count <= 2 else { try fail("Unknown style: \(full)") }
        let token = parts.last!
        if parts.count == 2 {
            let state = parts[0]
            guard ["disabled","invalid","focused","pressed","selected","expanded"].contains(state), (!enforceApplicability || state == "selected" || ["Button","TextField","TextArea","Toggle","Pressable","Checkable","Range"].contains(tag)), state != "invalid" || !enforceApplicability || ["TextField","TextArea","Pressable","Checkable"].contains(tag) else { try fail("Unsupported state style: \(full)") }
        }
        let color = token.split(separator: "-").dropFirst().joined(separator: "-")
        let spacing = token.range(of: #"^p(x|y|t|b|s|e|l|r)?-(0|[1-9][0-9]{0,2})(\.5)?$"#, options: .regularExpression) != nil
        let extended = token.range(of: #"^(rc-[a-z0-9-]+|(text|bg|border|rounded|font)-rc-[a-z0-9-]+|opacity-(100|[0-9]{1,2})|aspect-(square|video)|overflow-hidden|animate-(pulse|spin)|underline)$"#, options: .regularExpression) != nil
        let valid = extended || LayoutStyle.accepts(token) || controls.contains(token) || spacing || (token.hasPrefix("font-") && fonts.contains(color)) || ((token.hasPrefix("text-") || token.hasPrefix("bg-") || token.hasPrefix("border-")) && colors.contains(color))
        guard valid else { try fail("Unknown style: \(full)") }
        if token == "line-through", tag != "Text" { try fail("Line-through requires Text") }
        if parts.count == 2, LayoutStyle.accepts(token) { try fail("Layout cannot depend on control state: \(full)") }
        guard enforceApplicability else { continue }
        let containerUtility = token.hasPrefix("items-") || token.hasPrefix("justify-") || token.hasPrefix("content-") || token.hasPrefix("gap-") || ["flex-row","flex-col","flex-row-reverse","flex-col-reverse","flex-wrap","flex-wrap-reverse","flex-nowrap"].contains(token)
        if containerUtility, !(tag == "Overlay" && (token.hasPrefix("items-") || token.hasPrefix("justify-"))), !["Row", "Column", "Grid", "SelectionGroup"].contains(tag) { try fail("Flex container style requires Row or Column: \(full)") }
        if token.hasPrefix("button-") || token.hasPrefix("input-") || token.hasPrefix("toggle-") {
            let family = token.split(separator: "-").first.map(String.init)!
            if (family == "button" && tag != "Button") || (family == "input" && !["TextField","TextArea"].contains(tag)) || (family == "toggle" && tag != "Toggle") { try fail("Inapplicable control style: \(full)") }
            guard controlStyle == nil else { try fail("Multiple control styles") }; controlStyle = token
        }
    }
}

private struct MutableElement { let tag: String, attributes: [String: String], site: Int, location: String; var children: [Element] = [] }
private final class XMLDocumentParser: NSObject, XMLParserDelegate {
    var stack: [MutableElement] = [], root: Element?, error: Error?, count = 0
    static func parse(_ source: String) throws -> Element {
        let delegate = XMLDocumentParser(), parser = XMLParser(data: Data(source.utf8))
        parser.delegate = delegate; parser.shouldResolveExternalEntities = false
        guard parser.parse(), delegate.error == nil, let root = delegate.root else { throw delegate.error ?? parser.parserError ?? ReloError(message: "Invalid XML") }
        return root
    }
    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String : String] = [:]) {
        do {
            count += 1; guard count <= 10_000, stack.count < 64 else { try fail("XML complexity limit", "limitExceeded") }
            guard validIdentifier(name) else { try fail("Invalid element name: \(name)") }
            stack.append(MutableElement(tag: name, attributes: attributes, site: count, location: "line \(parser.lineNumber), column \(parser.columnNumber)"))
        } catch { self.error = error; parser.abortParsing() }
    }
    func parser(_ parser: XMLParser, foundCharacters string: String) { if !string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { error = ReloError(message: "Text must use a Text element"); parser.abortParsing() } }
    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        guard error == nil, let value = stack.popLast() else { return }
        do {
            let element = try Element(tag: value.tag, attributes: value.attributes, children: value.children, site: value.site, location: value.location)
            if stack.isEmpty { root = element } else { stack[stack.count - 1].children.append(element) }
        } catch { self.error = error; parser.abortParsing() }
    }
    func parser(_ parser: XMLParser, parseErrorOccurred parseError: Error) { if error == nil { error = ReloError(message: "Invalid XML: \(parseError.localizedDescription)") } }
    func parser(_ parser: XMLParser, resolveExternalEntityName name: String, systemID: String?) -> Data? { error = ReloError(message: "External entity forbidden"); return nil }
}

let structural: Set<String> = ["UI", "Component", "For", "Item", "Empty", "Slot", "Fill"]
func walk(_ root: Element, _ visit: (Element) throws -> Void) throws { try visit(root); for child in root.children { try walk(child, visit) } }
private func collectEmits(_ statements: [Statement], into events: inout Set<String>) {
    for statement in statements {
        switch statement {
        case .simple(.emit, let name, _, _): events.insert(name)
        case .conditional(_, let body, let alternative): collectEmits(body, into: &events); collectEmits(alternative, into: &events)
        case .attempt(let body, _, let caught, let cleanup): collectEmits(body, into: &events); collectEmits(caught, into: &events); collectEmits(cleanup, into: &events)
        default: break
        }
    }
}
private func parseProps(_ source: String) throws -> [(String, Expression?)] {
    if source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return [] }
    var parser = try ExpressionParser(source), values: [(String, Expression?)] = []
    repeat {
        let name = try parser.name(); guard name != "class", !values.contains(where: { $0.0 == name }) else { try fail("Invalid prop \(name)") }
        let defaultValue = parser.takeSymbol("=") ? try parser.parse() : nil
        values.append((name, defaultValue))
    } while parser.takeSymbol(",")
    try parser.finish(); return values
}

#endif
