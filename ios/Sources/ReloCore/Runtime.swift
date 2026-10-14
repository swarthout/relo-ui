import Foundation
import ReloRustInternal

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
        if !validRegistrationName(name: name, kind: "action") || actions[name] != nil { setupErrors.append("Duplicate or invalid action: \(name)") } else { actions[name] = operation }
        return self
    }
    @discardableResult public func action<I: Decodable, O: Encodable>(_ name: String, _ operation: @escaping @MainActor @Sendable (I) async throws -> O) -> Self {
        action(name) { input in try .encode(await operation(try input.decode(I.self))) }
    }
    @discardableResult public func binding(_ name: String, _ binding: HostBinding) -> Self {
        if !validRegistrationName(name: name, kind: "binding") || bindings[name] != nil { setupErrors.append("Duplicate or invalid binding: \(name)") } else { bindings[name] = binding }
        return self
    }
    public func component(_ name: String, decode: @escaping @MainActor ([String: PropValue]) throws -> Any) -> NativeRegistrationBuilder {
        let valid = validRegistrationName(name: name, kind: "component") && components[name] == nil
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
        guard var registration = runtime.components[name], validRegistrationName(name: value, kind: "identifier") else { runtime.setupErrors.append("Invalid \(command ? "command" : "event"): \(value)"); return }
        if command ? !registration.commands.insert(value).inserted : !registration.events.insert(value).inserted { runtime.setupErrors.append("Duplicate \(command ? "command" : "event"): \(value)") }
        runtime.components[name] = registration
    }
}
