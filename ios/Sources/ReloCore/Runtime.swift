import Foundation

public struct PropValue: Sendable, Equatable {
    public let value: JSONValue; public let literal: Bool
    public init(value: JSONValue, literal: Bool = false) { self.value = value; self.literal = literal }
}

public struct NavigationRequest: Sendable {
    public enum Presentation: Sendable, Equatable { case push, modal }
    public let route: String, payload: JSONValue, presentation: Presentation
}

@MainActor public protocol RemoteNavigation: AnyObject {
    func supports(route: String) -> Bool?
    func open(_ request: NavigationRequest) async throws
    func close() async throws
}
public extension RemoteNavigation { func supports(route: String) -> Bool? { nil } }

@MainActor public final class HostBinding {
    public private(set) var value: JSONValue
    private let setter: ((JSONValue) throws -> Void)?
    private var observers: [UUID: () -> Void] = [:]
    public init(_ initial: JSONValue, setter: ((JSONValue) throws -> Void)? = nil) { value = initial; self.setter = setter }
    public func update(_ value: JSONValue) { guard self.value != value else { return }; self.value = value; for callback in observers.values { callback() } }
    func write(_ value: JSONValue) throws { guard let setter else { try fail("Read-only host binding") }; try setter(value); update(value) }
    func observe(_ callback: @escaping () -> Void) -> @MainActor () -> Void { let id = UUID(); observers[id] = callback; return { [weak self] in self?.observers.removeValue(forKey: id) } }
}

public struct NativeRegistration: @unchecked Sendable {
    public let name: String
    let decode: @MainActor ([String: PropValue]) throws -> Any
    var events: Set<String> = [], commands: Set<String> = [], platform: Any?
    var maximumChildren: Int = 0
}

@MainActor public protocol RegistrationSnapshotting: AnyObject {
    func registrationSnapshot() -> Any
}

public struct RenderNode: @unchecked Sendable {
    public let id: String, type: String, props: [String: JSONValue], classes: String, shown: Bool, children: [RenderNode], ref: String?
    public let decoded: Any?, platform: Any?
    /// Session-local presentation revision. Zero denotes a manually constructed node.
    /// Retained revisions allow renderers to skip unchanged subtrees without losing logical targets.
    public internal(set) var revision: UInt64 = 0
    public var theme: DocumentTheme = .init()
    public internal(set) var observedEvents: Set<String> = []
    public var presentationAnchor: String?
    public var labelTarget: String?
    public init(id: String, type: String, props: [String: JSONValue], decoded: Any?, platform: Any? = nil, classes: String, shown: Bool, children: [RenderNode], ref: String? = nil) {
        self.id = id; self.type = type; self.props = props; self.decoded = decoded; self.platform = platform; self.classes = classes; self.shown = shown; self.children = children; self.ref = ref
    }
}

@MainActor open class ReloRuntime {
    /// Default captured by new sessions; update an existing session directly.
    public var motionPolicy: MotionPolicy = .system
    public typealias Action = @MainActor @Sendable (JSONValue) async throws -> JSONValue
    var actions: [String: Action] = [:], components: [String: NativeRegistration] = [:], bindings: [String: HostBinding] = [:]
    var setupErrors: [String] = []
    public weak var navigation: (any RemoteNavigation)?

    public init() {}

    @discardableResult public func action(_ name: String, _ operation: @escaping Action) -> Self {
        if !validAction(name) || actions[name] != nil { setupErrors.append("Duplicate or invalid action: \(name)") } else { actions[name] = operation }
        return self
    }
    @discardableResult public func action<I: Decodable, O: Encodable>(_ name: String, _ operation: @escaping @MainActor @Sendable (I) async throws -> O) -> Self {
        action(name) { input in try .encode(await operation(try input.decode(I.self))) }
    }
    @discardableResult public func binding(_ name: String, _ binding: HostBinding) -> Self {
        if !validIdentifier(name) || reserved.contains(name) || bindings[name] != nil { setupErrors.append("Duplicate or invalid binding: \(name)") } else { bindings[name] = binding }
        return self
    }
    public func component(_ name: String, decode: @escaping @MainActor ([String: PropValue]) throws -> Any) -> NativeRegistrationBuilder {
        let valid = validIdentifier(name) && builtinContracts[name] == nil && !structural.contains(name) && components[name] == nil
        if !valid { setupErrors.append("Duplicate or invalid component: \(name)") }
        else { components[name] = NativeRegistration(name: name, decode: decode) }
        return NativeRegistrationBuilder(runtime: self, name: name, active: valid)
    }
    public func session(document: RemoteDocument) throws -> RemoteSession {
        if !setupErrors.isEmpty { try fail(setupErrors.joined(separator: "; ")) }
        return try RemoteSession(runtime: self, document: document)
    }
}

@MainActor public final class NativeRegistrationBuilder {
    unowned let runtime: ReloRuntime; let name: String, active: Bool
    init(runtime: ReloRuntime, name: String, active: Bool) { self.runtime = runtime; self.name = name; self.active = active }
    @discardableResult public func event(_ event: String) -> Self { mutate(event, command: false); return self }
    @discardableResult public func command(_ command: String) -> Self { mutate(command, command: true); return self }
    @discardableResult public func children(maximum: Int) -> Self {
        guard active, var registration = runtime.components[name] else { return self }
        guard (1...64).contains(maximum) else { runtime.setupErrors.append("Native child limit must be 1...64"); return self }
        registration.maximumChildren = maximum; runtime.components[name] = registration; return self
    }
    public func platform(_ value: Any) { guard active, var registration = runtime.components[name] else { return }; registration.platform = value; runtime.components[name] = registration }
    private func mutate(_ value: String, command: Bool) {
        guard active else { return }
        guard var registration = runtime.components[name], validIdentifier(value) else { runtime.setupErrors.append("Invalid \(command ? "command" : "event"): \(value)"); return }
        if command ? !registration.commands.insert(value).inserted : !registration.events.insert(value).inserted { runtime.setupErrors.append("Duplicate \(command ? "command" : "event"): \(value)") }
        runtime.components[name] = registration
    }
}

private func validAction(_ name: String) -> Bool { let pieces = name.split(separator: "."); return pieces.count == 2 && pieces.allSatisfy { validIdentifier(String($0)) && !reserved.contains(String($0)) } }

struct BuiltinContract { let props: [String: String], required: Set<String>, events: Set<String>, commands: Set<String> }
private let commonProps = ["label": "string", "accessibilityHint": "string", "enabled": "boolean", "semantics":"string"]
private let editingProps = commonProps.merging(["autocorrect":"boolean", "placeholder":"string", "presentation":"string", "description":"nullableString", "value":"string","keyboard":"string","contentType":"string","validationMessage":"nullableString"], uniquingKeysWith: { _, b in b })
let builtinContracts: [String: BuiltinContract] = [
    "View": .init(props: commonProps.merging(["part":"string"], uniquingKeysWith: { _, b in b }), required: [], events: [], commands: []),
    "Row": .init(props: commonProps, required: [], events: [], commands: []),
    "Column": .init(props: commonProps.merging(["columns":"integer"], uniquingKeysWith: { _, b in b }), required: [], events: [], commands: []),
    "Overlay": .init(props: commonProps, required: [], events: [], commands: []),
    "Pressable": .init(props: commonProps.merging(["role":"string", "selected":"boolean", "expanded":"boolean", "itemValue":"any", "validationMessage":"nullableString"], uniquingKeysWith: { _, b in b }), required: ["label"], events: ["press"], commands: []),
    "Scroll": .init(props: commonProps.merging(["axis":"string","paging":"boolean","page":"nonnegativeInteger", "follow":"string", "indicators":"boolean", "pageExtent":"string"], uniquingKeysWith: {_,b in b}), required: [], events: ["pageChange", "scroll"], commands: ["scrollTo"]),
    "List": .init(props: commonProps.merging(["items":"list"], uniquingKeysWith: {_,b in b}), required: ["items"], events: [], commands: []),
    "Text": .init(props: commonProps.merging(["text":"string","maxLines":"integer", "target":"string", "live":"string"], uniquingKeysWith: {_,b in b}), required: ["text"], events: [], commands: []),
    "Button": .init(props: commonProps.merging(["title":"string"], uniquingKeysWith: {_,b in b}), required: ["title"], events: ["press"], commands: []),
    "TextField": .init(props: editingProps.merging(["secure":"boolean"], uniquingKeysWith: {_,b in b}), required: [], events: ["change","submit"], commands: ["focus","blur"]),
    "TextArea": .init(props: editingProps, required: [], events: ["change"], commands: ["focus","blur"]),
    "Toggle": .init(props: commonProps.merging(["value":"boolean"], uniquingKeysWith: {_,b in b}), required: [], events: ["change"], commands: []),
    "Progress": .init(props: commonProps, required: [], events: [], commands: []),
    "Divider": .init(props: commonProps.merging(["orientation":"string", "decorative":"boolean"], uniquingKeysWith: { _, b in b }), required: [], events: [], commands: []),
    "Image": .init(props: commonProps.merging(["source":"string","fit":"string", "placeholder":"string"], uniquingKeysWith: {_,b in b}), required: ["source"], events: ["load"], commands: []),
    "Icon": .init(props: commonProps.merging(["label":"nullableString", "name":"string", "paths":"list", "viewBox":"list", "strokeWidth":"number", "fill":"string", "stroke":"string", "lineCap":"string", "lineJoin":"string", "fillRule":"string"], uniquingKeysWith: {_,b in b}), required: [], events: [], commands: []),
    "Theme": .init(props: ["tokens":"record", "motion":"string"], required: ["tokens"], events: [], commands: []),
    "Direction": .init(props: ["value":"string"], required: ["value"], events: [], commands: []),
    "Grid": .init(props: commonProps.merging(["columns":"integer", "gap":"number"], uniquingKeysWith: {_,b in b}), required: [], events: [], commands: []),
    "Popup": .init(props: commonProps.merging(["value":"boolean", "mode":"string", "side":"string", "anchor":"string", "description":"string", "dismissible":"boolean", "detents":"list", "detent":"nonnegativeInteger"], uniquingKeysWith: {_,b in b}), required: ["value"], events: ["change", "detentChange"], commands: []),
    "Checkable": .init(props: commonProps.merging(["value":"any", "role":"string", "validationMessage":"nullableString"], uniquingKeysWith: {_,b in b}), required: ["label", "value"], events: ["change"], commands: ["focus"]),
    "SelectionGroup": .init(props: commonProps.merging(["value":"any", "mode":"string", "orientation":"string", "activation":"string", "columns":"integer"], uniquingKeysWith: {_,b in b}), required: ["value"], events: ["change", "activate"], commands: []),
    "Range": .init(props: commonProps.merging(["value":"any", "min":"number", "max":"number", "step":"number"], uniquingKeysWith: {_,b in b}), required: ["value", "label"], events: ["change"], commands: []),
    "Meter": .init(props: commonProps.merging(["value":"any", "min":"number", "max":"number"], uniquingKeysWith: {_,b in b}), required: [], events: [], commands: []),
    "Gesture": .init(props: commonProps.merging(["kind":"string", "duration":"number"], uniquingKeysWith: {_,b in b}), required: ["kind"], events: ["gesture"], commands: []),
    "Split": .init(props: commonProps.merging(["value":"number", "min":"number", "max":"number", "orientation":"string"], uniquingKeysWith: {_,b in b}), required: ["value", "label"], events: ["change"], commands: []),
    "Scrollbar": .init(props: commonProps.merging(["value":"number", "thumbFraction":"number", "axis":"string"], uniquingKeysWith: {_,b in b}), required: ["value", "thumbFraction"], events: ["change"], commands: []),
    "RichText": .init(props: commonProps.merging(["runs":"list", "text":"string"], uniquingKeysWith: {_,b in b}), required: [], events: ["link"], commands: []),

]

@MainActor func validateBuiltin(_ tag: String, _ props: [String: PropValue]) throws -> [String: JSONValue] {
    guard let contract = builtinContracts[tag] else { try fail("Unknown component: \(tag)") }
    guard contract.required.isSubset(of: props.keys) else { try fail("Missing required \(tag) prop") }
    var values: [String: JSONValue] = [:]
    for (name, prop) in props {
        guard let type = contract.props[name] else { try fail("Unknown \(tag) prop: \(name)") }
        var value = prop.value
        if prop.literal, type == "boolean" {
            guard let string = value.string, string == "true" || string == "false" else { try fail("Expected literal boolean: \(name)") }; value = .bool(string == "true")
        } else if prop.literal, ["integer", "nonnegativeInteger", "number"].contains(type) {
            guard let string = value.string, let number = Double(string), number.isFinite, type == "number" || number.rounded() == number else { try fail("Expected integer") }; value = .number(number)
        }
        switch type {
        case "string": guard value.string != nil else { try fail("Expected string") }
        case "boolean": guard value.bool != nil else { try fail("Expected boolean") }
        case "integer": guard let number = value.number, number >= 1, number <= Double(Int32.max), number.rounded() == number else { try fail("Expected positive integer") }
        case "nonnegativeInteger": guard let number = value.number, number >= 0, number <= Double(Int32.max), number.rounded() == number else { try fail("Expected nonnegative integer") }
        case "number": guard value.number?.isFinite == true else { try fail("Expected finite number") }
        case "record": guard value.object != nil else { try fail("Expected record") }
        case "list": guard value.array != nil else { try fail("Expected list") }
        case "nullableString": guard value == .null || value.string != nil else { try fail("Expected nullable string") }
        default: break
        }
        values[name] = value
    }
    if let keyboard = values["keyboard"]?.string, !["default","email","number","decimal","phone"].contains(keyboard) { try fail("Unknown keyboard") }
    if let type = values["contentType"]?.string, !["none","name","email","username","password","newPassword","oneTimeCode"].contains(type) { try fail("Unknown content type") }
    if ["password","newPassword"].contains(values["contentType"]?.string), values["secure"] != .bool(true) { try fail("Password fields require secure=true") }
    if let axis = values["axis"]?.string, !["vertical","horizontal"].contains(axis) { try fail("Unknown scroll axis") }
    if tag == "Scroll", values["paging"] == .bool(true), values["axis"]?.string != "horizontal" { try fail("Paging requires horizontal Scroll") }
    if tag == "Scroll", values["page"] != nil, values["paging"] != .bool(true) { try fail("Page requires paged Scroll") }
    if let fit = values["fit"]?.string, !["contain","cover"].contains(fit) { try fail("Unknown image fit") }
    try validatePrimitive(tag, values)
    if tag == "Icon", let name = values["name"]?.string, !["search","heart","heart.fill","suitcase","ski","gift","tag","news","shield","bell","menu","back","more","check","star","circle","person"].contains(name) { try fail("Unknown icon") }
    return values
}
