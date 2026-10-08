@_exported import ReloCore

#if canImport(UIKit)
import UIKit

/// Geometry markers for child-hosting native adapters. Parts contain no behavior.
@MainActor public protocol NativeLayoutPart { var layoutPart: String? { get } }
@MainActor public func nativeLayoutParts(in root: UIView, named name: String) -> [UIView] {
    var result: [UIView] = []
    func visit(_ view: UIView) {
        guard !view.isHidden, result.count < 64 else { return }
        if (view as? NativeLayoutPart)?.layoutPart == name { result.append(view) }
        else { view.subviews.forEach(visit) }
    }
    visit(root); return result
}

public enum RemoteSizing: Sendable, Equatable { case content, viewport }

@MainActor public protocol NativeViewAdapter: AnyObject {
    associatedtype Props: Decodable
    var view: UIView { get }
    static func validate(_ props: Props) throws
    func update(_ props: Props)
    func sizeThatFits(_ proposal: CGSize) -> CGSize?
    func dismantle()
    func setVisible(_ visible: Bool)
}
public extension NativeViewAdapter {
    static func validate(_ props: Props) throws {}
    func sizeThatFits(_ proposal: CGSize) -> CGSize? { nil }
    func dismantle() {}
    func setVisible(_ visible: Bool) {}
}

/// Explicit opt-in: the renderer owns child identity/lifecycle; the adapter lays out its child host.
@MainActor public protocol NativeContainerViewAdapter: NativeViewAdapter {
    var childContainer: UIView { get }
}

@MainActor protocol AnyViewFactory: AnyObject {
    func make(emit: @escaping (String, JSONValue) -> Void) throws -> AnyNativeAdapter
    func command(_ adapter: AnyNativeAdapter, name: String, payload: JSONValue) async throws -> JSONValue
}

@MainActor final class AnyNativeAdapter {
    let base: AnyObject, view: UIView
    let childContainer: UIView?
    private let updateValue: (Any) -> Void, measureValue: (CGSize) -> CGSize?, dismantleValue: () -> Void, visibilityValue: (Bool) -> Void
    init<A: NativeViewAdapter>(_ adapter: A) { base = adapter; view = adapter.view; childContainer = (adapter as? any NativeContainerViewAdapter)?.childContainer; updateValue = { adapter.update($0 as! A.Props) }; measureValue = adapter.sizeThatFits; dismantleValue = adapter.dismantle; visibilityValue = adapter.setVisible }
    func update(_ props: Any) { updateValue(props) }
    func sizeThatFits(_ proposal: CGSize) -> CGSize? { measureValue(proposal) }
    func dismantle() { dismantleValue() }
    func setVisible(_ visible: Bool) { visibilityValue(visible) }
}

@MainActor final class ViewFactory<A: NativeViewAdapter>: AnyViewFactory, RegistrationSnapshotting {
    typealias Command = @MainActor (A, JSONValue) async throws -> JSONValue
    let create: (@escaping (String, JSONValue) -> Void) -> A
    var commands: [String: Command] = [:]
    init(create: @escaping (@escaping (String, JSONValue) -> Void) -> A) { self.create = create }
    private init(create: @escaping (@escaping (String, JSONValue) -> Void) -> A, commands: [String: Command]) { self.create = create; self.commands = commands }
    func registrationSnapshot() -> Any { ViewFactory(create: create, commands: commands) }
    func make(emit: @escaping (String, JSONValue) -> Void) throws -> AnyNativeAdapter { AnyNativeAdapter(create(emit)) }
    func command(_ adapter: AnyNativeAdapter, name: String, payload: JSONValue) async throws -> JSONValue {
        guard let operation = commands[name], let typed = adapter.base as? A else { throw ReloError(code: "missingRef", message: "Unsupported command") }
        return try await operation(typed, payload)
    }
}

@MainActor public final class ViewComponent<A: NativeViewAdapter> {
    private let builder: NativeRegistrationBuilder, factory: ViewFactory<A>
    init(builder: NativeRegistrationBuilder, factory: ViewFactory<A>) { self.builder = builder; self.factory = factory; builder.platform(factory) }
    @discardableResult public func event(_ name: String) -> Self { builder.event(name); return self }
    @discardableResult public func command<I: Decodable, O: Encodable>(_ name: String, _ operation: @escaping @MainActor (A, I) async throws -> O) -> Self {
        builder.command(name); factory.commands[name] = { adapter, payload in try .encode(try await operation(adapter, try payload.decode(I.self))) }; return self
    }
}

public extension ViewComponent where A: NativeContainerViewAdapter {
    @discardableResult func hostingChildren(maximum: Int = 64) -> Self { builder.children(maximum: maximum); return self }
}

@MainActor open class ViewRuntime: ReloRuntime {
    public override init() { super.init() }
    public func viewComponent<A: NativeViewAdapter>(_ name: String, factory: @escaping (@escaping (String, JSONValue) -> Void) -> A) -> ViewComponent<A> {
        let native = ViewFactory(create: factory)
        let builder = component(name) { props in
            let decoded = try decodeNativeProps(A.Props.self, from: props); try A.validate(decoded); return decoded
        }
        return ViewComponent(builder: builder, factory: native)
    }
}

#endif
