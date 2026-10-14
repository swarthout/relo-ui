#if RELO_LEGACY_CORE
import Foundation

private struct Environment: Equatable {
    var values: [String: JSONValue]
    var scopes: [String]
    var boundary: String
    var refScope: String
    var theme = DocumentTheme()
    var parentRefScope: String?
    var gridColumns: JSONValue?
}
private struct Target { let element: Element; let environment: Environment }
private struct Boundary { let caller: String?; let root: Bool }
private struct FillContent { let children: [Element]; let environment: Environment; let inheritedFills: [String: FillContent] }
private struct ExpressionKey: Hashable { let element: ObjectIdentifier, scope: String, attribute: String }
private struct CachedExpression { let inputs: [ExpressionDependency: JSONValue?], result: JSONValue, work: Int }
private struct CachedProps { let raw: [String: PropValue], values: [String: JSONValue], decoded: Any? }
private struct CachedClasses { let authored: String, theme: DocumentTheme, result: String }
private struct StateDependency: Hashable { let scope: String, field: String }
private struct ExpansionKey: Hashable { let element: ObjectIdentifier, parent: String, extraClass: String, root: Bool }
private final class ExpansionReads { var values: [StateDependency: JSONValue] = [:] }
private struct CachedExpansion {
    let outer: Environment, fills: [String: FillContent], prefix: String, nodes: [RenderNode]
    var cost: Int { outer.values.values.reduce(0) { $0 + $1.estimatedBytes } + states.values.reduce(0) { $0 + $1.estimatedBytes } + reads.values.reduce(0) { $0 + $1.estimatedBytes } + targets.count * 256 }
    let reads: [StateDependency: JSONValue], states: [String: JSONRecord], targets: [String: Target]
    let boundaries: [String: Boundary], refs: [String: String], busy: [String: String]
    let work: Int, count: Int, iconSegments: Int, iconBytes: Int
}
private struct ExpansionCandidate {
    let key: ExpansionKey, outer: Environment, fills: [String: FillContent], prefix: String, nodes: [RenderNode], reads: [StateDependency: JSONValue]
    let work: Int, count: Int, iconSegments: Int, iconBytes: Int
}
private struct Stage {
    let expansions: [ExpansionKey: CachedExpansion]
    let expressions: [ExpressionKey: CachedExpression], props: [String: CachedProps], classes: [String: CachedClasses]

    let graph: RenderNode, states: [String: JSONRecord], targets: [String: Target], boundaries: [String: Boundary], refs: [String: String], busy: [String: String]
}
private struct Invocation: Hashable { let id: String, event: String }
private struct QueuedEvent { let id: String, event: String, payload: JSONValue }
private enum Flow: Error { case returned }
private final class ExecutionBudget {
    var value = Budget()
    var accountedCallbackTime: Duration
    init(callbackTime: Duration) { accountedCallbackTime = callbackTime }
    func reconcile(callbackTime: Duration) {
        value.excludeCallbackTime(callbackTime - accountedCallbackTime)
        accountedCallbackTime = callbackTime
    }
    func resume(callbackTime: Duration) { value = Budget(); accountedCallbackTime = callbackTime }
}

@MainActor public final class RemoteSession {
    public private(set) var motionEpoch: UInt64 = 0
    public private(set) var hasPresented = false
    public var motionPolicy: MotionPolicy = .system { didSet { if oldValue != motionPolicy { renderCallback?(graph) } } }
    public private(set) var data: JSONRecord
    public private(set) var graph: RenderNode
    public var onEvent: ((String, JSONValue) -> Void)?
    public var onError: ((ReloError) -> Void)?
    public private(set) var isClosed = false

    let actions: [String: ReloRuntime.Action], components: [String: NativeRegistration], bindings: [String: HostBinding]
    weak var navigation: (any RemoteNavigation)?
    private var document: RemoteDocument, states: [String: JSONRecord] = [:], targets: [String: Target] = [:], boundaries: [String: Boundary] = [:], refs: [String: String] = [:], busy: [String: String] = [:]
    private var tasks: [Invocation: Task<Void, Never>] = [:], generations: [Invocation: Int] = [:], queue: [QueuedEvent] = [], draining = false
    private var outputs: [@MainActor () -> Void] = [], outputDrainScheduled = false
    private var attachmentInvocations = Set<Invocation>()
    private var expansionCache: [ExpansionKey: CachedExpansion] = [:]
    private var expressionCache: [ExpressionKey: CachedExpression] = [:]
    private var propsCache: [String: CachedProps] = [:], classesCache: [String: CachedClasses] = [:]
    private var renderDirty = false
    private var nextRevision: UInt64 = 0
    private var rendererCallbackTime: Duration = .zero
    private weak var attachment: AnyObject?
    private var detachCallback: (() -> Void)?, renderCallback: ((RenderNode) -> Void)?, command: (@MainActor @Sendable (String, String, JSONValue) async throws -> JSONValue)?
    private var bindingCancels: [@MainActor () -> Void] = []

    init(runtime: ReloRuntime, document: RemoteDocument) throws {
        motionPolicy = runtime.motionPolicy
        self.document = document; data = document.data; actions = runtime.actions
        components = runtime.components.mapValues { registration in
            var copy = registration
            if let snapshotting = registration.platform as? any RegistrationSnapshotting { copy.platform = snapshotting.registrationSnapshot() }
            return copy
        }
        bindings = runtime.bindings; navigation = runtime.navigation
        graph = RenderNode(id: "pending", type: "View", props: [:], decoded: nil, classes: "", shown: true, children: [])
        try validateDocument(document)
        let stage = try prepare(document: document, data: data, oldStates: [:]); commit(stage)
        for binding in bindings.values { bindingCancels.append(binding.observe { [weak self] in self?.bindingChanged() }) }
    }

    public func updateData(_ data: JSONRecord) throws { try checkOpen(); guard data != self.data || renderDirty else { return }; let stage = try prepare(document: document, data: data, oldStates: states); self.data = data; commit(stage) }
    public func reset(data: JSONRecord? = nil) throws { try replace(document: RemoteDocument(source: document.source, data: data ?? self.data, format: document.format)) }
    public func replace(document: RemoteDocument) throws {
        try checkOpen(); try validateDocument(document); let stage = try prepare(document: document, data: document.data, oldStates: [:])
        cancelTasks(); self.document = document; data = document.data; motionEpoch &+= 1; commit(stage, forcePublish: true)
    }
    public func close() {
        guard !isClosed else { return }; isClosed = true; cancelTasks(); bindingCancels.forEach { $0() }; bindingCancels.removeAll(); detachCallback?(); attachment = nil; detachCallback = nil; renderCallback = nil; command = nil; onEvent = nil; onError = nil
    }

    public func attach(owner: AnyObject, onGraph: @escaping (RenderNode) -> Void, command: @escaping @MainActor @Sendable (String, String, JSONValue) async throws -> JSONValue, onClose: @escaping () -> Void) throws {
        try checkOpen(); if let attachment, attachment !== owner { try fail("Session already attached", "attachmentConflict") }
        attachment = owner; self.command = command; detachCallback = onClose; renderCallback = onGraph; onGraph(graph); hasPresented = true
    }
    public func detach(owner: AnyObject) { if attachment === owner { for key in attachmentInvocations { generations[key, default: 0] += 1; tasks[key]?.cancel() }; attachmentInvocations.removeAll(); attachment = nil; command = nil; detachCallback = nil; renderCallback = nil } }

    public func dispatch(id: String, event: String, payload: JSONValue = .object([:])) {
        guard !isClosed else { return }; guard queue.count < 64 else { report(ReloError(code: "limitExceeded", message: "Event queue limit")); return }; queue.append(.init(id: id, event: event, payload: payload)); drain()
    }

    /// Applies a user edit to a model before its explicit change handler is queued.
    /// Renderer-driven patches do not use this entry point and therefore never synthesize events.
    public func input(id: String, value: JSONValue, event: String = "change") {
        dispatch(id: id, event: event, payload: .object(["value": value]))
    }

    private func drain() {
        guard !draining else { return }; draining = true; defer { draining = false }
        var count = 0
        while !queue.isEmpty && !isClosed {
            count += 1; if count > 64 { queue.removeAll(); report(ReloError(code: "limitExceeded", message: "Event cycle limit")); break }
            let event = queue.removeFirst(); start(event)
        }
    }
    private func start(_ event: QueuedEvent) {
        guard let target = targets[event.id] else { return }
        if let contract = builtinContracts[target.element.tag], !contract.events.contains(event.event) { report(ReloError(message: "Unsupported event: \(event.event)")); return }
        if event.event == "change", let model = target.element.attributes["model"] {
            do {
                guard let value = event.payload.object?["value"] else { try fail("change requires value") }
                if ["TextField", "TextArea"].contains(target.element.tag), value.string == nil { try fail("Editor change requires a string") }
                if target.element.tag == "Toggle", value.bool == nil { try fail("Toggle change requires a boolean") }
                try assignAndFlush(path: model, value: value, environment: target.environment)
            } catch { report(error); return }
        }
        guard let handler = target.element.handlers[event.event] else { return }
        // A transparent controlled-value forwarding boundary must not queue stale edits behind
        // an asynchronous task. Preserve the same model-before-handler order across XML wrappers.
        if event.event == "change", handler.busy == nil, handler.statements.count == 1,
           case .simple(.emit, "change", .some(.name("event")), nil) = handler.statements[0],
           let boundary = boundaries[target.environment.boundary], !boundary.root, let caller = boundary.caller {
            dispatch(id: caller, event: "change", payload: event.payload); return
        }
        let key = Invocation(id: event.id, event: event.event)
        if tasks[key] != nil {
            guard handler.latest else { return }
            generations[key, default: 0] += 1; tasks[key]?.cancel(); tasks[key] = nil
        }
        guard tasks.count < 64 else { report(ReloError(code: "limitExceeded", message: "Pending invocation limit")); return }
        let generation = generations[key, default: 0] + 1; generations[key] = generation
        if let field = handler.busy { do { try assign(path: field, value: .bool(true), environment: target.environment, allowBusy: true); try flush() } catch { report(error) } }
        tasks[key] = Task { [weak self] in
            guard let self else { return }
            do {
                try await self.execute(handler.statements, environment: target.environment, event: event.payload, locals: [:], key: key, generation: generation, cleanup: false, evaluationBudget: ExecutionBudget(callbackTime: self.rendererCallbackTime))
            } catch is CancellationError {} catch Flow.returned {} catch { self.report(error) }
            guard !self.isClosed else { return }
            if self.generations[key] == generation {
                self.tasks[key] = nil
                if let target = self.targets[event.id], let field = handler.busy {
                    do { try self.assign(path: field, value: .bool(false), environment: target.environment, allowBusy: true) } catch { self.report(error) }
                }
            }
            // A superseded invocation can still have synchronous finally writes.
            // Publish that cleanup, and batch normal completion with the busy clear.
            do { try self.flush() } catch { self.report(error) }
        }
    }

    private func execute(_ statements: [Statement], environment: Environment, event: JSONValue, locals initial: [String: JSONValue], key: Invocation, generation: Int, cleanup: Bool, evaluationBudget: ExecutionBudget) async throws {
        var locals = initial
        func current() throws { if Task.isCancelled || isClosed || generations[key] != generation || targets[key.id] == nil { throw CancellationError() } }
        func evaluate(_ expression: Expression) throws -> JSONValue { evaluationBudget.reconcile(callbackTime: rendererCallbackTime); return try expression.evaluate(read: { name in if name == "event" { return event }; if let value = locals[name] { return value }; return try self.read(name: name, environment: self.targets[key.id]?.environment ?? environment) }, budget: &evaluationBudget.value) }
        func bind(_ name: String, _ value: JSONValue) throws { guard locals[name] == nil, environment.values[name] == nil, !environment.scopes.contains(where: { states[$0]?[name] != nil }) else { try fail("Local shadows scope: \(name)") }; locals[name] = value }
        for statement in statements {
            if !cleanup { try current() }
            evaluationBudget.reconcile(callbackTime: rendererCallbackTime)
            try evaluationBudget.value.tick()
            switch statement {
            case .simple(let kind, let name, let expression, let into):
                switch kind {
                case .letValue: try bind(name, try evaluate(expression!))
                case .set: try assign(path: name, value: try evaluate(expression!), environment: environment, cleanup: cleanup)
                case .toggle: guard case .bool(let value) = try readPath(name, environment: environment) else { try fail("Expected boolean") }; try assign(path: name, value: .bool(!value), environment: environment, cleanup: cleanup)
                case .call:
                    guard !cleanup else { try fail("Call forbidden during cancellation") }
                    let payload = try evaluate(expression!); try flush()
                    let result: JSONValue
                    do {
                    if name.hasPrefix("refs.") {
                        let pieces = name.split(separator: ".").map(String.init), ref = "\(environment.refScope)/\(pieces[1])"
                        guard let id = refs[ref], let command else { try fail("Ref unavailable", "missingRef") }
                        attachmentInvocations.insert(key)
                        do { result = try await withTimeout { try await command(id, pieces[2], payload) }; attachmentInvocations.remove(key) }
                        catch { attachmentInvocations.remove(key); throw error }
                    } else { guard let action = actions[name] else { try fail("Missing action: \(name)") }; result = try await withTimeout { try await action(payload) } }
                    } catch {
                        evaluationBudget.resume(callbackTime: rendererCallbackTime)
                        throw error
                    }
                    try current(); evaluationBudget.resume(callbackTime: rendererCallbackTime); if let into { try bind(into, result) }
                case .emit:
                    guard !cleanup else { try fail("Emit forbidden during cancellation") }
                    let value = try evaluate(expression!), boundary = boundaries[environment.boundary]
                    if name == "change", let boundary, !boundary.root, let caller = boundary.caller {
                        // Commit controlled values before this script continues; deferred
                        // output could overwrite a later native edit or queue reduction.
                        dispatch(id: caller, event: name, payload: value)
                    } else {
                        enqueueOutput { [weak self] in guard let self, let boundary else { return }; if boundary.root { self.onEvent?(name, value) } else if let caller = boundary.caller { self.dispatch(id: caller, event: name, payload: value) } }
                    }
                case .navigate, .present:
                    guard !cleanup, let navigation else { try fail("Route unavailable", "routeUnavailable") }
                    let payload = try evaluate(expression!); try flush()
                    try await withTimeout { try await navigation.open(.init(route: name, payload: payload, presentation: kind == .navigate ? .push : .modal)) }; try current()
                case .dismiss: guard !cleanup, let navigation else { try fail("Route unavailable", "routeUnavailable") }; try flush(); try await withTimeout { try await navigation.close() }; try current()
                case .returnValue: throw Flow.returned
                case .ifValue, .tryValue: break
                }
            case .conditional(let condition, let body, let alternative):
                guard case .bool(let value) = try evaluate(condition) else { try fail("Expected boolean") }
                try await execute(value ? body : alternative, environment: environment, event: event, locals: locals, key: key, generation: generation, cleanup: cleanup, evaluationBudget: evaluationBudget)
            case .attempt(let body, let catchName, let catchBody, let finallyBody):
                do { try await execute(body, environment: environment, event: event, locals: locals, key: key, generation: generation, cleanup: cleanup, evaluationBudget: evaluationBudget) }
                catch is CancellationError { if !isClosed, targets[key.id] != nil { try await execute(finallyBody, environment: environment, event: event, locals: locals, key: key, generation: generation, cleanup: true, evaluationBudget: evaluationBudget) }; throw CancellationError() }
                catch Flow.returned { try await execute(finallyBody, environment: environment, event: event, locals: locals, key: key, generation: generation, cleanup: cleanup, evaluationBudget: evaluationBudget); throw Flow.returned }
                catch {
                    if let catchName { try bind(catchName, (error as? ReloError ?? ReloError(code: "unavailable", message: "Host operation failed")).value); try await execute(catchBody, environment: environment, event: event, locals: locals, key: key, generation: generation, cleanup: cleanup, evaluationBudget: evaluationBudget) }
                    else { try await execute(finallyBody, environment: environment, event: event, locals: locals, key: key, generation: generation, cleanup: cleanup, evaluationBudget: evaluationBudget); throw error }
                }
                try await execute(finallyBody, environment: environment, event: event, locals: locals, key: key, generation: generation, cleanup: cleanup, evaluationBudget: evaluationBudget)
            }
        }
    }

    private func prepare(document: RemoteDocument, data: JSONRecord, oldStates: [String: JSONRecord]) throws -> Stage {
        ReloPerformance.increment("core.prepare")
        let started = ReloPerformance.begin("core.prepare")
        defer { ReloPerformance.end("core.prepare", started) }
        var nextExpansions: [ExpansionKey: CachedExpansion] = [:], candidates: [ExpansionCandidate] = [], activeReads: [ExpansionReads] = []
        var nextExpressions: [ExpressionKey: CachedExpression] = [:], nextProps: [String: CachedProps] = [:], nextClasses: [String: CachedClasses] = [:]
        var nextStates: [String: JSONRecord] = [:], nextTargets: [String: Target] = [:], nextBoundaries: [String: Boundary] = [:], nextRefs: [String: String] = [:], nextBusy: [String: String] = [:], count = 0, iconSegments = 0, iconBytes = 0, budget = Budget()
        let rootEnvironment = Environment(values: ["data": .object(data)], scopes: [], boundary: "root", refScope: "root")
        nextBoundaries["root"] = Boundary(caller: nil, root: true)

        func recordRead(_ name: String, _ environment: Environment) {
            if name == "host" {
                let value = JSONValue.object(JSONRecord(bindings.mapValues(\.value)))
                for frame in activeReads { frame.values[StateDependency(scope: "$host", field: "*")] = value }
                return
            }
            guard environment.values[name] == nil, let scope = environment.scopes.reversed().first(where: { nextStates[$0]?[name] != nil }), let value = nextStates[scope]?[name] else { return }
            let dependency = StateDependency(scope: scope, field: name)
            for frame in activeReads { frame.values[dependency] = value }
        }
        func modelValue(_ path: String, _ environment: Environment) throws -> JSONValue {
            recordRead(String(path.split(separator: ".")[0]), environment)
            return try readPath(path, environment: environment, store: nextStates)
        }
        func evaluate(_ expression: Expression, _ environment: Environment, element: Element, attribute: String) throws -> JSONValue {
            let key = ExpressionKey(element: ObjectIdentifier(element), scope: environment.refScope, attribute: attribute)
            var inputs: [ExpressionDependency: JSONValue?] = [:]
            for dependency in element.dependencies[attribute] ?? expression.dependencies {
                recordRead(dependency.name, environment)
                let value = try? read(name: dependency.name, environment: environment, store: nextStates)
                inputs[dependency] = .some(dependency.field.map { value?.object?[$0] } ?? value)
            }
            if let cached = expressionCache[key], cached.inputs == inputs {
                try budget.tick(cached.work); nextExpressions[key] = cached
                ReloPerformance.increment("core.expression.hit")
                return cached.result
            }
            ReloPerformance.increment("core.expression.evaluate")
            let start = budget.work
            let result = try expression.evaluate(read: { try read(name: $0, environment: environment, store: nextStates) }, budget: &budget)
            nextExpressions[key] = CachedExpression(inputs: inputs, result: result, work: budget.work - start)
            return result
        }
        func key(_ value: JSONValue) throws -> String {
            if let string = value.string { return "s:" + string.unicodeScalars.map { String($0.value, radix: 16) }.joined(separator: ".") }
            if let number = value.number { let normalized = number == 0 ? 0.0 : number; return "n:" + String(normalized.bitPattern, radix: 16) }
            try fail("Key must be string or number")
        }
        func sameFills(_ left: [String: FillContent], _ right: [String: FillContent]) -> Bool {
            guard left.keys.count == right.keys.count else { return false }
            return left.allSatisfy { name, fill in
                guard let other = right[name], fill.environment == other.environment,
                      fill.children.map(ObjectIdentifier.init) == other.children.map(ObjectIdentifier.init) else { return false }
                return sameFills(fill.inheritedFills, other.inheritedFills)
            }
        }
        func expand(_ element: Element, _ outer: Environment, _ parent: String, fills: [String: FillContent] = [:], extraClass: String = "", root: Bool = false) throws -> [RenderNode] {
            // Cache component boundaries, retaining logical targets and state independently
            // of presentation. Lexical fill environments and every state read are included.
            guard document.definitions[element.tag] != nil else { return try expandFresh(element, outer, parent, fills: fills, extraClass: extraClass, root: root) }
            let key = ExpansionKey(element: ObjectIdentifier(element), parent: parent, extraClass: extraClass, root: root)
            if let cached = expansionCache[key], cached.outer == outer, sameFills(cached.fills, fills),
               cached.states.keys.allSatisfy({ oldStates[$0] != nil }),
               cached.reads.allSatisfy({ dependency, value in (dependency.scope == "$host" ? .object(JSONRecord(bindings.mapValues(\.value))) : (nextStates[dependency.scope] ?? oldStates[dependency.scope])?[dependency.field]) == value }) {
                try budget.tick(cached.work); count += cached.count; iconSegments += cached.iconSegments; iconBytes += cached.iconBytes
                guard count <= 10_000, iconSegments <= 16_384, iconBytes <= 524_288 else { try fail("Cached expansion resource limit", "limitExceeded") }
                for (id, state) in cached.states { nextStates[id] = oldStates[id] ?? state }
                nextTargets.merge(cached.targets) { _, new in new }; nextBoundaries.merge(cached.boundaries) { _, new in new }
                for (ref, id) in cached.refs { guard nextRefs[ref] == nil else { try fail("Duplicate ref") }; nextRefs[ref] = id }
                for (field, owner) in cached.busy { guard nextBusy[field] == nil else { try fail("Busy field has multiple owners") }; nextBusy[field] = owner }
                for frame in activeReads { frame.values.merge(cached.reads) { _, new in new } }
                for (childKey, entry) in expansionCache where entry.prefix == cached.prefix || entry.prefix.hasPrefix(cached.prefix + "/") { nextExpansions[childKey] = entry }
                ReloPerformance.increment("core.subtree.hit")
                return cached.nodes
            }
            let reads = ExpansionReads(); activeReads.append(reads)
            defer { activeReads.removeLast() }
            let workBefore = budget.work, countBefore = count, segmentsBefore = iconSegments, bytesBefore = iconBytes
            let nodes = try expandFresh(element, outer, parent, fills: fills, extraClass: extraClass, root: root)
            let callerPrefix = "\(parent)/\(element.site)"
            let prefix = nextTargets.keys.first { $0.hasPrefix(callerPrefix) && $0.hasSuffix(":\(element.tag)") && $0.dropFirst(callerPrefix.count).first.map { $0 == ":" } == true } ?? callerPrefix + ":" + element.tag
            candidates.append(ExpansionCandidate(key: key, outer: outer, fills: fills, prefix: prefix, nodes: nodes, reads: reads.values, work: budget.work - workBefore, count: count - countBefore, iconSegments: iconSegments - segmentsBefore, iconBytes: iconBytes - bytesBefore))
            return nodes
        }
        func expandFresh(_ element: Element, _ outer: Environment, _ parent: String, fills: [String: FillContent] = [:], extraClass: String = "", root: Bool = false) throws -> [RenderNode] {
            try budget.tick(); count += 1; guard count <= 10_000 else { try fail("Instance limit", "limitExceeded") }
            if element.tag == "For" {
                guard let name = element.attributes["each"], let expression = element.expressions["in"], let keyExpression = element.expressions["key"], !element.children.isEmpty else { try fail("Invalid For") }
                guard !outer.values.keys.contains(name), !outer.scopes.contains(where: { nextStates[$0]?[name] != nil }) else { try fail("Item variable shadows scope") }
                guard case .array(let items) = try evaluate(expression, outer, element: element, attribute: "in") else { try fail("For requires list") }
                var seen = Set<String>(), result: [RenderNode] = []
                for item in items { var environment = outer; environment.values[name] = item; let itemKey = try key(evaluate(keyExpression, environment, element: element, attribute: "key")); guard seen.insert(itemKey).inserted else { try fail("Duplicate repetition key") }; environment.refScope = "\(outer.refScope)/for\(element.site)/\(itemKey)"; for child in element.children { result += try expand(child, environment, "\(parent)/for\(element.site)/\(itemKey)", fills: fills) } }
                return result
            }
            if element.tag == "Slot" {
                let name = element.attributes["name"] ?? "default"; if let fill = fills[name] { var slotEnvironment = fill.environment; slotEnvironment.theme = outer.theme; slotEnvironment.gridColumns = outer.gridColumns; return try fill.children.flatMap { try expand($0, slotEnvironment, parent, fills: fill.inheritedFills) } }
                return try element.children.flatMap { try expand($0, outer, parent) }
            }
            let directiveKey: String?
            if let expression = element.expressions["bind-key"] { directiveKey = try key(evaluate(expression, outer, element: element, attribute: "bind-key")) }
            else if let literal = element.attributes["key"] { directiveKey = "s:" + literal.unicodeScalars.map { String($0.value, radix: 16) }.joined(separator: ".") }
            else { directiveKey = nil }
            let id = "\(parent)/\(element.site)\(directiveKey.map { ":\($0)" } ?? ""):\(element.tag)"
            if let condition = element.expressions["if"] { guard case .bool(let visible) = try evaluate(condition, outer, element: element, attribute: "if") else { try fail("if requires boolean") }; if !visible { return [] } }
            var environment = outer
            if let initializer = element.expressions["state"] {
                guard case .object(let initial) = try evaluate(initializer, outer, element: element, attribute: "state") else { try fail("state requires record") }
                let state = oldStates[id] ?? initial; nextStates[id] = state; environment.scopes.append(id)
                for field in state.keys { guard validIdentifier(field), !outer.values.keys.contains(field), !outer.scopes.contains(where: { nextStates[$0]?[field] != nil }) else { try fail("State shadows scope: \(field)") } }
            }
            if let definition = document.definitions[element.tag] {
                var props: [String: JSONValue] = [:]
                for (name, defaultValue) in definition.props {
                    if name == "value", let model = element.attributes["model"] { props[name] = try modelValue(model, environment) }
                    else if let bound = element.expressions["bind-\(name)"] { props[name] = try evaluate(bound, environment, element: element, attribute: "bind-\(name)") }
                    else if let literal = element.attributes[name] { props[name] = .string(literal) }
                    else if let defaultValue { var defaultBudget = Budget(); props[name] = try defaultValue.evaluate(read: { _ in try fail("Template defaults must be constant") }, budget: &defaultBudget) }
                    else { try fail("Missing required prop: \(name)") }
                }
                let supplied = Set(element.attributes.keys.filter { !$0.hasPrefix("on-") && !$0.hasPrefix("bind-") && !["class","key","if","show","state","ref","model"].contains($0) })
                guard supplied.isSubset(of: Set(definition.props.map(\.0))) else { try fail("Unknown template prop") }
                var componentFills: [String: FillContent] = [:], ordinary: [Element] = []
                for child in element.children { if child.tag == "Fill", let slot = child.attributes["slot"] { componentFills[slot] = FillContent(children: child.children, environment: environment, inheritedFills: fills) } else { ordinary.append(child) } }
                if !ordinary.isEmpty { componentFills["default"] = FillContent(children: ordinary, environment: environment, inheritedFills: fills) }
                nextTargets[id] = Target(element: element, environment: environment)
                var inner = Environment(values: ["props": .object(JSONRecord(props)), "data": outer.values["data"] ?? .object([:])], scopes: [], boundary: id, refScope: id)
                inner.gridColumns = environment.gridColumns; inner.theme = environment.theme; inner.parentRefScope = environment.refScope
                nextBoundaries[id] = Boundary(caller: id, root: root)
                let componentShown: Bool
                if let expression = element.expressions["show"] { guard case .bool(let value) = try evaluate(expression, environment, element: element, attribute: "show") else { try fail("show requires boolean") }; componentShown = value } else { componentShown = true }
                let invocationClass = try element.expressions["bind-class"].map { try evaluate($0, environment, element: element, attribute: "bind-class").string ?? { throw ReloError(message: "bind-class requires string") }() }
                let expanded = try expand(definition.root, inner, "\(id)/component", fills: componentFills, extraClass: [element.attributes["class"], invocationClass, extraClass].compactMap{$0}.joined(separator: " "), root: root).map { var node = $0; node = RenderNode(id: node.id, type: node.type, props: node.props, decoded: node.decoded, platform: node.platform, classes: node.classes, shown: componentShown && node.shown, children: node.children, ref: node.ref); node.theme = $0.theme; node.observedEvents = $0.observedEvents; return node }
                if let ref = element.attributes["ref"], let node = expanded.first { let refKey = "\(environment.refScope)/\(ref)"; guard nextRefs[refKey] == nil else { try fail("Duplicate ref") }; nextRefs[refKey] = node.id }
                return expanded
            }
            var props: [String: PropValue] = [:]
            for (attribute, literal) in element.attributes {
                if attribute.hasPrefix("bind-") && !["bind-class","bind-key"].contains(attribute) { props[String(attribute.dropFirst(5))] = PropValue(value: try evaluate(element.expressions[attribute]!, environment, element: element, attribute: attribute), literal: false) }
                else if !attribute.hasPrefix("on-") && !["class","bind-class","bind-key","state","model","if","show","ref","key","each","in"].contains(attribute) { props[attribute] = PropValue(value: .string(literal), literal: true) }
            }
            if let model = element.attributes["model"] {
                let value = try modelValue(model, environment); props["value"] = PropValue(value: value, literal: false)
            }
            if element.tag == "Grid", props["columns"] == nil { props["columns"] = PropValue(value: environment.gridColumns ?? .number(1)) }
            let values: [String: JSONValue], decoded: Any?, platform: Any?
            if builtinContracts[element.tag] != nil {
                if let cached = propsCache[id], cached.raw == props { values = cached.values; ReloPerformance.increment("core.props.hit") }
                else { values = try validateBuiltin(element.tag, props) }
                platform = nil
                if element.tag == "Icon", let paths = values["paths"]?.array {
                    let geometry = try IconGeometry.cached(paths.compactMap(\.string))
                    iconSegments += geometry.commands.count
                    iconBytes += paths.compactMap(\.string).reduce(0) { $0 + $1.utf8.count } + geometry.commands.reduce(0) { $0 + 8 + $1.values.count * 8 }
                    guard iconSegments <= 16_384, iconBytes <= 524_288 else { try fail("Document icon geometry limit", "limitExceeded") }
                    try budget.tick(geometry.commands.count); decoded = geometry
                    for _ in 0..<(geometry.commands.count + paths.reduce(0, { $0 + ($1.string?.utf8.count ?? 0) }) / 8) { try budget.tick() }
                } else { decoded = nil }
                if values["semantics"]?.string == "table" { environment.gridColumns = values["columns"] ?? .number(3) }
                if element.tag == "Theme", let tokens = values["tokens"]?.object { environment.theme = try environment.theme.merging(tokens) }
                if element.tag == "Theme", let motion = values["motion"]?.string {
                    guard let policy = MotionPolicy(rawValue: motion) else { try fail("Invalid motion policy") }
                    if environment.theme.motion != .off && (policy == .off || environment.theme.motion == .system) { environment.theme.motion = policy }
                }
            }
            else if let registration = components[element.tag] { if let cached = propsCache[id], cached.raw == props { decoded = cached.decoded } else { decoded = try registration.decode(props) }; values = props.mapValues(\.value); platform = registration.platform }
            else { try fail("Unknown component: \(element.tag)") }
            nextProps[id] = CachedProps(raw: props, values: values, decoded: decoded)
            let shown: Bool
            if let expression = element.expressions["show"] { guard case .bool(let value) = try evaluate(expression, environment, element: element, attribute: "show") else { try fail("show requires boolean") }; shown = value } else { shown = true }
            nextTargets[id] = Target(element: element, environment: environment)
            if let ref = element.attributes["ref"] { let refKey = "\(environment.refScope)/\(ref)"; guard nextRefs[refKey] == nil else { try fail("Duplicate ref") }; nextRefs[refKey] = id }
            for (event, handler) in element.handlers { if let busy = handler.busy {
                guard let owner = environment.scopes.reversed().first(where: { nextStates[$0]?[busy] != nil }), nextStates[owner]?[busy]?.bool != nil else { try fail("Missing or non-boolean busy field") }
                let ownerKey = "\(owner)/\(busy)"; guard nextBusy[ownerKey] == nil else { try fail("Busy field has multiple owners") }
                if oldStates[owner] == nil, nextStates[owner]?[busy] != .bool(false) { try fail("Busy must initialize false") }
                nextBusy[ownerKey] = "\(id)/\(event)"
            } }
            let children: [RenderNode]
            if element.tag == "List", let item = element.children.first(where: { $0.tag == "Item" }), let items = values["items"]?.array {
                guard let variable = item.attributes["name"], let keyExpression = item.expressions["key"] else { try fail("Invalid List item") }
                if items.isEmpty, let empty = element.children.first(where: { $0.tag == "Empty" }) { children = try empty.children.flatMap { try expand($0, environment, id, fills: fills) } }
                else { var seen = Set<String>(), result: [RenderNode] = []; for value in items { guard !environment.values.keys.contains(variable), !environment.scopes.contains(where: { nextStates[$0]?[variable] != nil }) else { try fail("Item variable shadows scope") }; var itemEnv = environment; itemEnv.values[variable] = value; let itemKey = try key(evaluate(keyExpression, itemEnv, element: item, attribute: "key")); guard seen.insert(itemKey).inserted else { try fail("Duplicate list key") }; itemEnv.refScope = "\(environment.refScope)/list\(element.site)/\(itemKey)"; result += try item.children.flatMap { try expand($0, itemEnv, "\(id)/item/\(itemKey)", fills: fills) } }; children = result }
            } else { children = try element.children.filter { !structural.contains($0.tag) || $0.tag == "For" || $0.tag == "Slot" }.flatMap { try expand($0, environment, id, fills: fills) } }
            if let registration = components[element.tag], children.count > registration.maximumChildren { try fail("Native child limit exceeded", "limitExceeded") }
            if element.tag == "Split", children.count != 3 { try fail("Split requires two panels and one handle") }
            if element.tag == "View", children.count > 1 { try fail("View accepts at most one subtree") }
            if ["Scroll", "Theme", "Direction", "Popup", "Checkable", "Gesture"].contains(element.tag), children.count != 1 { try fail("Scroll requires one subtree") }
            let dynamicClass: String?
            if let expression = element.expressions["bind-class"] { guard let value = try evaluate(expression, environment, element: element, attribute: "bind-class").string else { try fail("bind-class requires string") }; dynamicClass = value } else { dynamicClass = nil }
            let authoredClasses = [element.attributes["class"], dynamicClass, extraClass].compactMap{$0}.filter{!$0.isEmpty}.joined(separator: " ")
            let classes: String
            if let cached = classesCache[id], cached.authored == authoredClasses, cached.theme == environment.theme {
                classes = cached.result; ReloPerformance.increment("core.classes.hit")
            } else {
                try environment.theme.validateTokens(authoredClasses)
                classes = try environment.theme.expand(authoredClasses, control: ["Button", "Pressable", "Checkable", "TextField", "TextArea", "Toggle", "Range"].contains(element.tag))
                try environment.theme.validateTokens(classes)
                try validateClasses(classes, tag: element.tag)
            }
            nextClasses[id] = CachedClasses(authored: authoredClasses, theme: environment.theme, result: classes)
            let node = RenderNode(id: id, type: element.tag, props: values, decoded: decoded, platform: platform, classes: classes, shown: shown, children: children, ref: element.attributes["ref"])
            var themed = node; themed.theme = environment.theme; themed.observedEvents = Set(element.handlers.keys); return [themed]
        }
        let nodes = try expand(document.root, rootEnvironment, "root", root: true); guard nodes.count == 1 else { try fail("Document requires one rendered root") }
        let retained = try StrictJSON.encode(JSONValue.object([
            "data": .object(data),
            "states": .object(JSONRecord(nextStates.mapValues { .object($0) })),
        ])).count
        guard retained <= 8 * 1024 * 1024 else { try fail("Retained value limit", "limitExceeded") }
        func resolveAnchors(_ original: RenderNode) throws -> RenderNode {
            var node = RenderNode(id: original.id, type: original.type, props: original.props, decoded: original.decoded, platform: original.platform, classes: original.classes, shown: original.shown, children: try original.children.map(resolveAnchors), ref: original.ref)
            node.theme = original.theme; node.observedEvents = original.observedEvents
            if node.type == "Popup", let name = node.props["anchor"]?.string, let target = nextTargets[node.id] {
                let scopes = [target.environment.refScope, target.environment.parentRefScope].compactMap { $0 }
                node.presentationAnchor = scopes.compactMap { nextRefs[$0 + "/" + name] }.first
                if node.props["value"] == .bool(true), node.presentationAnchor == nil { try fail("Popup anchor unavailable", "missingRef") }
            }
            if node.type == "Text", let name = node.props["target"]?.string, !name.isEmpty, let target = nextTargets[node.id] {
                let scopes = [target.environment.refScope, target.environment.parentRefScope].compactMap { $0 }
                node.labelTarget = scopes.compactMap { nextRefs[$0 + "/" + name] }.first
                guard node.labelTarget != nil else { try fail("Label target unavailable", "missingRef") }
            }
            return node
        }
        for candidate in candidates {
            func inside(_ id: String) -> Bool { id == candidate.prefix || id.hasPrefix(candidate.prefix + "/") }
            nextExpansions[candidate.key] = CachedExpansion(outer: candidate.outer, fills: candidate.fills, prefix: candidate.prefix, nodes: candidate.nodes, reads: candidate.reads,
                states: nextStates.filter { inside($0.key) }, targets: nextTargets.filter { inside($0.key) }, boundaries: nextBoundaries.filter { inside($0.key) }, refs: nextRefs.filter { inside($0.value) }, busy: nextBusy.filter { $0.value.hasPrefix(candidate.prefix + "/") }, work: candidate.work, count: candidate.count, iconSegments: candidate.iconSegments, iconBytes: candidate.iconBytes)
        }
        // Bound cached snapshots in addition to the contract's live-value budget.
        // Cost deliberately counts shared JSON storage repeatedly, making this conservative.
        var cacheCost = 0, cacheTargets = 0
        for (key, entry) in nextExpansions.sorted(by: { $0.value.targets.count < $1.value.targets.count }) {
            cacheCost += entry.cost; cacheTargets += entry.targets.count
            if cacheCost > 8 * 1024 * 1024 || cacheTargets > 8_192 { nextExpansions.removeValue(forKey: key) }
        }
        return Stage(expansions: nextExpansions, expressions: nextExpressions, props: nextProps, classes: nextClasses, graph: try resolveAnchors(nodes[0]), states: nextStates, targets: nextTargets, boundaries: nextBoundaries, refs: nextRefs, busy: nextBusy)
    }

    private func commit(_ stage: Stage, forcePublish: Bool = false) {
        var previous: [String: RenderNode] = [:]
        func collect(_ node: RenderNode) { previous[node.id] = node; node.children.forEach(collect) }
        collect(graph)
        func retaining(_ node: RenderNode) -> RenderNode {
            let children = node.children.map(retaining)
            if let old = previous[node.id], old.type == node.type, old.props == node.props,
               old.classes == node.classes, old.shown == node.shown, old.ref == node.ref,
               old.theme == node.theme, old.presentationAnchor == node.presentationAnchor,
               old.labelTarget == node.labelTarget, old.observedEvents == node.observedEvents, old.children.map(\.revision) == children.map(\.revision) {
                return old
            }
            var result = RenderNode(id: node.id, type: node.type, props: node.props, decoded: node.decoded, platform: node.platform, classes: node.classes, shown: node.shown, children: children, ref: node.ref)
            result.theme = node.theme; result.observedEvents = node.observedEvents; result.presentationAnchor = node.presentationAnchor; result.labelTarget = node.labelTarget
            nextRevision += 1; result.revision = nextRevision
            return result
        }
        let nextGraph = retaining(stage.graph), presentationChanged = nextGraph.revision != graph.revision
        expansionCache = stage.expansions; expressionCache = stage.expressions; propsCache = stage.props; classesCache = stage.classes
        renderDirty = false
        let removed = Set(targets.keys).subtracting(stage.targets.keys)
        for key in Array(tasks.keys) where removed.contains(key.id) {
            generations[key, default: 0] += 1; tasks[key]?.cancel(); tasks[key] = nil
        }
        graph = nextGraph; states = stage.states; targets = stage.targets; boundaries = stage.boundaries; refs = stage.refs; busy = stage.busy
        if presentationChanged || forcePublish, let renderCallback {
            ReloPerformance.increment("core.publish")
            let start = ContinuousClock.now, previous = rendererCallbackTime
            renderCallback(graph)
            // A trusted callback may reenter the session. Count its inclusive
            // duration once, rather than charging nested callbacks twice.
            rendererCallbackTime += start.duration(to: .now) - (rendererCallbackTime - previous)
        }
    }
    private func flush() throws { guard renderDirty else { return }; let stage = try prepare(document: document, data: data, oldStates: states); commit(stage) }
    private func bindingChanged() { guard !isClosed else { return }; renderDirty = true; do { try flush() } catch { report(error) } }
    private func enqueueOutput(_ output: @escaping @MainActor () -> Void) {
        guard outputs.count < 64 else { report(ReloError(code: "limitExceeded", message: "Emission queue limit")); return }
        outputs.append(output)
        guard !outputDrainScheduled else { return }; outputDrainScheduled = true
        Task { @MainActor [weak self] in await Task.yield(); self?.drainOutputs() }
    }
    private func drainOutputs() {
        outputDrainScheduled = false; var count = 0
        while !outputs.isEmpty, !isClosed {
            count += 1
            guard count <= 64 else { outputs.removeAll(); report(ReloError(code: "limitExceeded", message: "Event cycle limit")); return }
            outputs.removeFirst()()
        }
    }
    private func cancelTasks() { for key in tasks.keys { generations[key, default: 0] += 1; tasks[key]?.cancel() }; tasks.removeAll(); attachmentInvocations.removeAll(); queue.removeAll(); outputs.removeAll(); outputDrainScheduled = false }
    private func checkOpen() throws { if isClosed { try fail("Session is closed", "closedSession") } }
    private func report(_ error: Error) { onError?(error as? ReloError ?? ReloError(code: "unavailable", message: "Host operation failed")) }
    private func read(name: String, environment: Environment, store: [String: JSONRecord]? = nil) throws -> JSONValue {
        if let value = environment.values[name] { return value }
        for scope in environment.scopes.reversed() { if let value = (store ?? states)[scope]?[name] { return value } }
        if name == "host" { return .object(JSONRecord(bindings.mapValues(\.value))) }
        try fail("Unknown identifier: \(name)", "expressionError")
    }
    private func readPath(_ path: String, environment: Environment, store: [String: JSONRecord]? = nil) throws -> JSONValue {
        let pieces = path.split(separator: ".").map(String.init); var value = try read(name: pieces[0], environment: environment, store: store)
        for piece in pieces.dropFirst() { guard case .object(let object) = value else { try fail("Invalid state path") }; value = object[piece] ?? .null }
        return value
    }
    private func assignAndFlush(path: String, value: JSONValue, environment: Environment, cleanup: Bool = false) throws {
        try assign(path: path, value: value, environment: environment, cleanup: cleanup); try flush()
    }
    private func assign(path: String, value: JSONValue, environment: Environment, allowBusy: Bool = false, cleanup: Bool = false) throws {
        let pieces = path.split(separator: ".").map(String.init); guard let first = pieces.first else { try fail("Invalid path") }
        if first == "host" { guard !cleanup else { try fail("Host writes forbidden during cancellation") }; guard pieces.count == 2, let binding = bindings[pieces[1]] else { try fail("Unknown host binding") }; try binding.write(value); return }
        guard let scope = environment.scopes.reversed().first(where: { states[$0]?[first] != nil }) else { try fail("Unknown writable state: \(first)") }
        if !allowBusy && busy["\(scope)/\(first)"] != nil { try fail("Busy state is runtime-owned") }
        func patch(_ object: JSONRecord, _ index: Int) throws -> JSONRecord { var result = object; let key = pieces[index]; guard result[key] != nil else { try fail("Cannot create state field") }; if index == pieces.count - 1 { result[key] = value } else { guard case .object(let child) = result[key]! else { try fail("Invalid state path") }; result[key] = .object(try patch(child, index + 1)) }; return result }
        let updated = try patch(states[scope]!, 0)
        if updated != states[scope] { states[scope] = updated; renderDirty = true }
    }
    private func validateDocument(_ document: RemoteDocument) throws {
        for name in document.definitions.keys where builtinContracts[name] != nil || components[name] != nil || structural.contains(name) { try fail("Component shadows registration: \(name)") }

        func syntax(_ element: Element, parent: String?, definition: Definition?) throws {
            let structuralAttributes: [String: Set<String>] = ["For":["each","in","key"], "Slot":["name"], "Fill":["slot"], "Item":["name","key"], "Empty":[]]
            if let allowed = structuralAttributes[element.tag] {
                guard Set(element.attributes.keys).isSubset(of: allowed) else { try fail("Invalid \(element.tag) directive", location: element.location) }
                switch element.tag {
                case "For": guard ["each","in","key"].allSatisfy(element.attributes.keys.contains), !element.children.isEmpty, validIdentifier(element.attributes["each"] ?? "") else { try fail("Invalid For", location: element.location) }
                case "Item": guard parent == "List", element.children.count == 1, Set(element.attributes.keys) == ["name","key"], validIdentifier(element.attributes["name"] ?? "") else { try fail("Invalid Item", location: element.location) }
                case "Empty": guard parent == "List", element.children.count == 1 else { try fail("Invalid Empty", location: element.location) }
                case "Fill": guard parent.map({ document.definitions[$0] != nil }) == true, element.attributes["slot"] != nil else { try fail("Invalid Fill", location: element.location) }
                case "Slot": guard definition != nil else { try fail("Slot outside definition", location: element.location) }
                default: break
                }
            } else {
                guard !structural.contains(element.tag) else { try fail("Invalid structural position", location: element.location) }
                var inputs = Set<String>()
                for (attribute, _) in element.attributes {
                    if attribute.hasPrefix("on-") { continue }
                    if ["state","if","show","ref","model","key","bind-key","class","bind-class"].contains(attribute) { continue }
                    let name = attribute.hasPrefix("bind-") ? String(attribute.dropFirst(5)) : attribute
                    guard validIdentifier(name), inputs.insert(name).inserted else { try fail("Duplicate or invalid prop \(attribute)", location: element.location) }
                    if let contract = builtinContracts[element.tag], contract.props[name] == nil { try fail("Unknown \(element.tag) prop \(name)", location: element.location) }
                    if let template = document.definitions[element.tag], !template.props.contains(where: { $0.0 == name }) { try fail("Unknown template prop \(name)", location: element.location) }
                }
                for pair in [("key","bind-key"),("class","bind-class")] where element.attributes[pair.0] != nil && element.attributes[pair.1] != nil { try fail("Duplicate \(pair.0)", location: element.location) }
                if element.attributes["model"] != nil, inputs.contains("value") { try fail("model conflicts with value", location: element.location) }
                if let model = element.attributes["model"] {
                    let pieces = model.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
                    guard !pieces.isEmpty, pieces.allSatisfy(validIdentifier), (pieces[0] == "host" ? pieces.count == 2 : !reserved.contains(pieces[0])) else { try fail("Invalid model path", location: element.location) }
                }
                if let ref = element.attributes["ref"], !validIdentifier(ref) { try fail("Invalid ref", location: element.location) }
                let events = builtinContracts[element.tag]?.events ?? document.definitions[element.tag]?.events
                if let events { for event in element.handlers.keys where !events.contains(event) { try fail("Unknown \(element.tag) event: \(event)", location: element.location) } }
                if element.attributes["model"] != nil, let events, (!events.contains("change") || (document.definitions[element.tag] != nil && !document.definitions[element.tag]!.props.contains(where: { $0.0 == "value" }))) { try fail("Component does not support model", location: element.location) }
                if builtinContracts[element.tag] != nil, let classes = element.attributes["class"] { try validateClasses(classes, tag: element.tag) }
                if element.tag == "List" { guard (1...2).contains(element.children.count), element.children.first?.tag == "Item", element.children.count != 2 || element.children[1].tag == "Empty" else { try fail("List requires Item and optional Empty", location: element.location) } }
                else if element.tag == "Scroll" { guard element.children.count == 1 else { try fail("Scroll requires one subtree", location: element.location) } }
                else if builtinContracts[element.tag] != nil, !["View","Row","Column","Overlay","Pressable","Theme","Direction","Grid","Split","Popup","Checkable","SelectionGroup","Gesture"].contains(element.tag), !element.children.isEmpty { try fail("\(element.tag) is a leaf", location: element.location) }
                if ["Pressable", "Theme", "Direction", "Popup", "Checkable", "Gesture"].contains(element.tag), element.children.count != 1 { try fail("Pressable requires one child", location: element.location) }
                if let template = document.definitions[element.tag] {
                    var filled = Set<String>()
                    for child in element.children where child.tag == "Fill" { guard let slot = child.attributes["slot"], filled.insert(slot).inserted else { try fail("Duplicate or missing fill", location: child.location) } }
                    if element.children.contains(where: { $0.tag != "Fill" }), !filled.insert("default").inserted { try fail("Conflicting default fill", location: element.location) }
                    guard filled.isSubset(of: template.slots) else { try fail("Unknown slot", location: element.location) }
                    let provided = inputs.union(element.attributes["model"] == nil ? [] : ["value"])
                    guard !template.props.contains(where: { $0.1 == nil && !provided.contains($0.0) }) else { try fail("Missing required \(element.tag) prop", location: element.location) }
                }
                for handler in element.handlers.values { if let busy = handler.busy, !validIdentifier(busy) { try fail("Invalid busy state", location: element.location) } }
            }
            for child in element.children { try syntax(child, parent: element.tag, definition: definition) }
        }
        for definition in document.definitions.values { try syntax(definition.root, parent: nil, definition: definition) }
        try syntax(document.root, parent: nil, definition: nil)

        var visiting = Set<String>()
        func refs(in root: Element) throws -> [String: String] { var result: [String: String] = [:]; try walk(root) { node in if let ref = node.attributes["ref"] { guard result[ref] == nil else { try fail("Duplicate ref: \(ref)") }; result[ref] = node.tag } }; return result }
        func commands(for tag: String) -> Set<String> {
            if let contract = builtinContracts[tag] { return contract.commands }
            if let component = components[tag] { return component.commands }
            var current = tag, seen = Set<String>()
            while let definition = document.definitions[current], seen.insert(current).inserted { current = definition.root.tag; if let contract = builtinContracts[current] { return contract.commands }; if let component = components[current] { return component.commands } }
            return []
        }
        func validateStatements(_ statements: [Statement], refs: [String: String]) throws {
            for statement in statements {
                switch statement {
                case .simple(.call, let name, _, _):
                    if name.hasPrefix("refs.") {
                        let parts = name.split(separator: ".").map(String.init); guard parts.count == 3, let target = refs[parts[1]] else { try fail("Unknown ref: \(name)") }
                        let available = commands(for: target)
                        guard available.contains(parts[2]) else { try fail("Unsupported command: \(name)") }
                    } else if actions[name] == nil { try fail("Missing action: \(name)") }
                case .simple(let kind, let route, _, _) where kind == .navigate || kind == .present:
                    if navigation == nil { try fail("Missing navigation") }; if navigation?.supports(route: route) == false { try fail("Unsupported route: \(route)", "routeUnavailable") }
                case .simple(.dismiss, _, _, _): if navigation == nil { try fail("Missing navigation") }
                case .conditional(_, let a, let b): try validateStatements(a, refs: refs); try validateStatements(b, refs: refs)
                case .attempt(let a, _, let b, let c): try validateStatements(a, refs: refs); try validateStatements(b, refs: refs); try validateStatements(c, refs: refs)
                default: break
                }
            }
        }
        func reachable(_ element: Element, refs availableRefs: [String: String]) throws {
            let localRefs = availableRefs
            if let definition = document.definitions[element.tag] {
                guard visiting.insert(element.tag).inserted else { try fail("Recursive component: \(element.tag)", location: element.location) }
                let definitionRefs = try refs(in: definition.root); try reachable(definition.root, refs: definitionRefs); visiting.remove(element.tag)
            } else if builtinContracts[element.tag] == nil && components[element.tag] == nil && !structural.contains(element.tag) { try fail("Missing component: \(element.tag)", location: element.location) }
            if let registration = components[element.tag] {
                for event in element.handlers.keys where !registration.events.contains(event) { try fail("Unsupported native event: \(event)", location: element.location) }
                if element.attributes["model"] != nil, !registration.events.contains("change") { try fail("Native component does not support model", location: element.location) }
                guard element.children.count <= registration.maximumChildren else { try fail("Native child contract exceeded", location: element.location) }
            }
            for handler in element.handlers.values { try validateStatements(handler.statements, refs: localRefs) }
            let pattern = try NSRegularExpression(pattern: #"\bhost\.([A-Za-z_][A-Za-z0-9_]*)"#)
            for source in element.attributes.values {
                let range = NSRange(source.startIndex..<source.endIndex, in: source)
                for match in pattern.matches(in: source, range: range) where match.numberOfRanges > 1 {
                    guard let nameRange = Range(match.range(at: 1), in: source), bindings[String(source[nameRange])] != nil else { try fail("Missing host binding", location: element.location) }
                }
            }
            for child in element.children { try reachable(child, refs: localRefs) }
        }
        try reachable(document.root, refs: try refs(in: document.root))
    }
}

private func validateDynamicClasses(_ value: String, tag: String) throws {
    try validateClasses(value, tag: tag)
}

@MainActor private final class TimeoutState<T: Sendable> {
    var continuation: CheckedContinuation<Result<T, Error>, Never>?
    var operationTask: Task<Void, Never>?, timerTask: Task<Void, Never>?
    var finished = false

    func finish(_ result: Result<T, Error>) {
        guard !finished else { return }; finished = true
        operationTask?.cancel(); timerTask?.cancel()
        continuation?.resume(returning: result); continuation = nil
    }
}

@MainActor private func withTimeout<T: Sendable>(_ operation: @escaping @MainActor @Sendable () async throws -> T) async throws -> T {
    let state = TimeoutState<T>()
    let result = await withTaskCancellationHandler {
        await withCheckedContinuation { continuation in
            state.continuation = continuation
            state.operationTask = Task { @MainActor in
                do { state.finish(.success(try await operation())) }
                catch { state.finish(.failure(error)) }
            }
            state.timerTask = Task { @MainActor in
                do {
                    try await Task.sleep(for: .seconds(30))
                    state.finish(.failure(ReloError(code: "timeout", message: "Native operation timed out")))
                } catch is CancellationError {}
                catch { state.finish(.failure(error)) }
            }
        }
    } onCancel: {
        Task { @MainActor in state.finish(.failure(CancellationError())) }
    }
    return try result.get()
}

#endif
