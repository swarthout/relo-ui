import Foundation
import ReloRustInternal

/// Native scheduling/decoding facade. Rust owns the portable document and logical state.
@MainActor public final class RemoteSession {
    public private(set) var motionEpoch: UInt64 = 0
    public private(set) var hasPresented = false
    public var motionPolicy: MotionPolicy = .system { didSet { if oldValue != motionPolicy { publish(force: true) } } }
    private var nextRevision: UInt64 = 0
    private var publishedRevision: UInt64?
    private var graphIndex: [String: RenderNode] = [:]
    private var nativeInputs: JSONRecord = [:]
    private var themeCache: [(theme: DocumentTheme, bytes: Int)] = []
    private var themeCacheBytes = 0
    public private(set) var data:JSONRecord
    public private(set) var graph:RenderNode
    public private(set) var isClosed=false
    public var onEvent:((String,JSONValue)->Void)?
    public var onError:((ReloError)->Void)?
    private var document:RemoteDocument
    let actions:[String:ReloRuntime.Action], components:[String:NativeRegistration], bindings:[String:HostBinding]
    weak var navigation:(any RemoteNavigation)?
    private let engine:ReloRustInternal.RustSession
    private var tasks:[UInt64:Task<Void,Never>]=[:], deadlines:[UInt64:Task<Void,Never>]=[:]
    private var bindingCancels:[@MainActor ()->Void]=[]
    private weak var attachment:AnyObject?
    private var attachmentToken:String?
    private var render:((RenderNode)->Void)?, release:(()->Void)?
    private var command:(@MainActor @Sendable (String,String,JSONValue) async throws -> JSONValue)?
    private var drainingDeferred=false
    private var processing=false, publishing=false, mutating=false, writingBinding=false
    private var deferred:[@MainActor ()->Void]=[]

    init(runtime:ReloRuntime,document:RemoteDocument) throws {
        motionPolicy=runtime.motionPolicy
        self.document=document;data=document.data;actions=runtime.actions;bindings=runtime.bindings;navigation=runtime.navigation
        components=runtime.components.mapValues { registration in
            var copy=registration
            if let snapshotting=registration.platform as? any RegistrationSnapshotting {copy.platform=snapshotting.registrationSnapshot()}
            return copy
        }
        var native=JSONRecord()
        for (name,registration) in components {native[name] = .object(["events":.array(registration.events.sorted().map(JSONValue.string)),"commands":.array(registration.commands.sorted().map(JSONValue.string)),"maximum_children":.number(Double(registration.maximumChildren))])}
        let preflight=try StrictJSON.decodeEngine(Data(validatePortableDocument(documentJson:try document.rustEnvelope()).utf8)).object!
        let routes=preflight["requirements"]?.object?["routes"]?.array ?? []
        let unsupported=routes.filter {value in value.string.map {runtime.navigation?.supports(route:$0)==false} ?? false}
        let registrations:JSONValue = .object(["components":.object(native),"actions":.array(actions.keys.sorted().map(JSONValue.string)),"bindings":.array(bindings.keys.sorted().map(JSONValue.string)),"navigation":.bool(runtime.navigation != nil),"unsupported_routes":.array(unsupported)])
        var host=JSONRecord();for (name,binding) in bindings {host[name]=binding.value}
        engine=try rustCall {try ReloRustInternal.RustSession(documentJson:document.rustEnvelope(),registrationsJson:rustString(registrations),hostJson:rustString(.object(host)))}
        engine.enableCompactTransport()
        graph=RenderNode(id:"pending",type:"View",props:[:],decoded:nil,classes:"",shown:true,children:[])
        do {let snapshot=try StrictJSON.decodeEngine(engine.snapshot()).object!;acceptGraph(try decodeGraph(snapshot));nativeInputs=snapshot["native_inputs"]!.object!} catch {_ = engine.shutdown();throw error}
        for binding in bindings.values {bindingCancels.append(binding.observe { [weak self] in
            guard let self,!self.isClosed,!self.writingBinding else {return}
            self.perform {try self.engine.updateHost(hostJson:self.hostJSON())}
        })}
    }
    private func hostJSON() throws -> String {var value=JSONRecord();for (name,binding) in bindings {value[name]=binding.value};return try rustString(.object(value))}
    private func checkOpen() throws {if isClosed {try fail("Session is closed","closedSession")}}
    private func report(_ error:Error) {onError?(error as? ReloError ?? ReloError(code:"unavailable",message:"Host operation failed"))}
    /// Update the accepted index along changed paths. Reused revisions skip subtrees.
    private func acceptGraph(_ next: RenderNode) {
        func retire(_ node: RenderNode) {
            graphIndex.removeValue(forKey: node.id)
            node.children.forEach(retire)
        }
        func visit(_ node: RenderNode) {
            if let old = graphIndex[node.id] {
                if old.revision == node.revision { return }
                let children = Set(node.children.map(\.id))
                old.children.filter { !children.contains($0.id) }.forEach(retire)
            }
            graphIndex[node.id] = node
            node.children.forEach(visit)
        }
        if graph.id != next.id { retire(graph) }
        visit(next)
        graph = next
    }
    private func decodeGraph(_ snapshot:JSONRecord) throws -> RenderNode {
        let inputs=snapshot["native_inputs"]!.object!
        func decodeTheme(_ value: JSONRecord) -> DocumentTheme {
            var theme = DocumentTheme()
            theme.colors = value["colors"]!.object!
            theme.radii = value["radii"]!.object!
            theme.fonts = value["fonts"]!.object!
            theme.recipes = value["recipes"]!.object!
            theme.motion = MotionPolicy(rawValue: value["motion"]!.string!)!
            if let cached = themeCache.first(where: { $0.theme == theme }) { return cached.theme }
            let bytes = ((try? rustString(.object(value)).utf8.count) ?? 1_048_577) * 2
            if bytes <= 1_048_576 {
                while !themeCache.isEmpty && (themeCache.count >= 16 || themeCacheBytes + bytes > 1_048_576) {
                    themeCacheBytes -= themeCache.removeFirst().bytes
                }
                themeCache.append((theme, bytes))
                themeCacheBytes += bytes
            }
            return theme
        }
        let themes = snapshot["themes"]?.array?.map { decodeTheme($0.object!) }
        let previous = graphIndex
        func node(_ value:JSONRecord) throws -> RenderNode {
            if let retained = value["reuse"]?.string { return previous[retained]! }
            let id=value["id"]!.string!, type=value["type"]!.string!
            var decoded:Any?
            if let registration=components[type] {
                var props:[String:PropValue]=[:]
                for (name,input) in inputs[id]!.object! {let prop=input.object!;props[name]=PropValue(value:prop["value"]!,literal:prop["literal"]!.bool!)}
                do {decoded = inputs[id] == nativeInputs[id] ? previous[id]?.decoded : try registration.decode(props)} catch let error as ReloError {throw error} catch {try fail("Invalid native props")}
            } else if let geometry=value["geometry"]?.array {
                let kinds:[String:IconGeometry.Command.Kind] = ["M":.move,"L":.line,"C":.cubic,"Q":.quadratic,"Z":.close]
                decoded=IconGeometry(commands:geometry.map {item in let command=item.object!;return .init(kind:kinds[command["kind"]!.string!]!,values:command["values"]!.array!.map {$0.number!})})
            }
            var props:[String:JSONValue]=[:];for (name,prop) in value["props"]!.object! {props[name]=prop}
            var result=RenderNode(id:id,type:type,props:props,decoded:decoded,platform:components[type]?.platform,classes:value["classes"]!.string!,shown:value["shown"]!.bool!,children:try value["children"]!.array!.map {try node($0.object!)},ref:value["ref"]?.string)
            if let index = value["theme"]?.number {
                result.theme = themes![Int(index)]
            } else {
                result.theme = decodeTheme(value["theme"]!.object!)
            }
            result.observedEvents=Set(value["observed_events"]!.array!.map {$0.string!})
            result.presentationAnchor=value["presentation_anchor"]?.string;result.labelTarget=value["label_target"]?.string
            if let old=previous[id],old.revision != 0,old.type==result.type,old.props==result.props,old.classes==result.classes,old.shown==result.shown,old.ref==result.ref,old.theme==result.theme,old.presentationAnchor==result.presentationAnchor,old.labelTarget==result.labelTarget,old.observedEvents==result.observedEvents,old.children.map(\.revision)==result.children.map(\.revision),inputs[id]==nativeInputs[id] {return old}
            nextRevision &+= 1;result.revision=nextRevision
            return result
        }
        return try node(snapshot["graph"]!.object!)
    }
    private func drainDeferred() {
        guard !processing,!publishing,!mutating,!drainingDeferred else {return}
        drainingDeferred=true;defer {drainingDeferred=false}
        var count=0
        while !deferred.isEmpty && !isClosed {count+=1;if count>64 {deferred.removeAll();report(ReloError(code:"limitExceeded",message:"Deferred mutation limit"));break};deferred.removeFirst()()}
    }
    private func perform(_ operation:@escaping @MainActor () throws -> String) {
        guard !isClosed else {return}
        if processing || publishing || mutating {deferred.append { [weak self] in self?.perform(operation) };return}
        do {try accept(rustCall(operation))} catch {report(error)}
    }
    private func accept(_ raw:String) throws {
        guard !isClosed else {return}
        processing=true
        defer {processing=false;drainDeferred()}
        var turn=try StrictJSON.decodeEngine(Data(raw.utf8)).object!, count=0
        var pendingEffects: [JSONValue] = [], pendingOutputs: [JSONValue] = []
        while !isClosed {
            count+=1;if count>128 {try fail("Graph checkpoint limit","limitExceeded")}
            // Candidates and effects can share a turn. Retain the effects while
            // accepting further checkpoints, and discard any canceled offers.
            pendingEffects.append(contentsOf: turn["effects"]!.array!)
            pendingOutputs.append(contentsOf: turn["outputs"]!.array!)
            for token in turn["cancelled"]!.array! {
                pendingEffects.removeAll { $0.object?["id"] == token }
                let id=UInt64(token.number!);tasks.removeValue(forKey:id)?.cancel();deadlines.removeValue(forKey:id)?.cancel()
            }
            for diagnostic in turn["errors"]!.array! {let error=diagnostic.object!;report(ReloError(code:error["code"]!.string!,message:error["message"]!.string!,location:error["location"]?.string))}
            guard !isClosed else {return}
            if let candidate=turn["candidate"]?.object {
                let next:RenderNode
                do {next=try decodeGraph(candidate)} catch {report(error);guard !isClosed else {return};turn=try StrictJSON.decodeEngine(Data(engine.abort().utf8)).object!;continue}
                let raw=try rustCall {try engine.commit(token:UInt64(candidate["token"]!.number!))}
                acceptGraph(next);nativeInputs=candidate["native_inputs"]!.object!;publish();guard !isClosed else {return}
                turn=try StrictJSON.decodeEngine(Data(raw.utf8)).object!;continue
            }
            for output in pendingOutputs {guard !isClosed else {return};let value=output.object!;onEvent?(value["name"]!.string!,value["payload"]!)}
            for effect in pendingEffects {if !isClosed {execute(effect.object!)}}
            return
        }
    }
    private func publish(force: Bool = false) {
        guard let render,force || publishedRevision != graph.revision else {return}
        publishing=true;defer {publishing=false};publishedRevision=graph.revision;render(graph)
    }
    private func finish(_ token:UInt64,_ response:JSONValue) {
        guard !isClosed,tasks.removeValue(forKey:token) != nil else {return}
        deadlines.removeValue(forKey:token)?.cancel()
        perform {try self.engine.complete(id:token,resultJson:rustString(response))}
    }
    private func execute(_ effect:JSONRecord) {
        let token=UInt64(effect["id"]!.number!), kind=effect["kind"]!.string!, name=effect["name"]!.string!, payload=effect["payload"]!
        deadlines[token]=Task { [weak self] in
            do {try await Task.sleep(for:.milliseconds(Int(effect["timeout_ms"]!.number!)))} catch {return}
            guard let self,!self.isClosed,let task=self.tasks.removeValue(forKey:token) else {return}
            task.cancel();self.deadlines[token]=nil
            self.perform {try self.engine.timeout(id:token)}
        }
        tasks[token]=Task { [weak self] in
            guard let self,!self.isClosed else {return}
            do {
                let result:JSONValue
                switch kind {
                case "call":guard let operation=self.actions[name] else {try fail("Missing action","unavailable")};result=try await operation(payload)
                case "command":guard let command=self.command,let target=effect["target"]?.string else {try fail("Surface detached","missingRef")};result=try await command(target,name,payload)
                case "binding":guard let binding=self.bindings[name] else {try fail("Unknown binding")};self.writingBinding=true;defer {self.writingBinding=false};try binding.write(payload);result = .object([:])
                case "navigate","present":guard let navigation=self.navigation else {try fail("Route unavailable","routeUnavailable")};try await navigation.open(.init(route:name,payload:payload,presentation:kind == "present" ? .modal:.push));result = .object([:])
                case "dismiss":guard let navigation=self.navigation else {try fail("Route unavailable","routeUnavailable")};try await navigation.close();result = .object([:])
                default:try fail("Unknown effect")
                }
                self.finish(token,.object(["result":result]))
                if kind == "binding", !self.isClosed {self.perform {try self.engine.updateHost(hostJson:self.hostJSON())}}
            } catch is CancellationError {} catch {
                let diagnostic=error as? ReloError ?? ReloError(code:"unavailable",message:"Host operation failed")
                self.finish(token,.object(["error":.object(["code":.string(diagnostic.code),"message":.string(diagnostic.message),"location":diagnostic.location.map(JSONValue.string) ?? .null])]))
            }
        }
    }
    public func updateData(_ data:JSONRecord) throws {
        try checkOpen()
        if processing || publishing || mutating {deferred.append { [weak self] in do {try self?.updateData(data)} catch {self?.report(error)} };return}
        mutating=true;defer {mutating=false;drainDeferred()}
        let candidate=try StrictJSON.decodeEngine(Data(rustCall {try engine.prepareUpdate(dataJson:rustString(.object(data)),reset:false)}.utf8)).object!
        let next:RenderNode
        do {next=try decodeGraph(candidate)} catch {_ = engine.abort();throw error}
        try checkOpen();let turn=try rustCall {try engine.commit(token:UInt64(candidate["token"]!.number!))}
        self.data=data;acceptGraph(next);nativeInputs=candidate["native_inputs"]!.object!;publish();try accept(turn)
    }
    public func reset(data:JSONRecord?=nil) throws {
        try checkOpen()
        if processing || publishing || mutating {deferred.append { [weak self] in do {try self?.reset(data:data)} catch {self?.report(error)} };return}
        mutating=true;defer {mutating=false;drainDeferred()}
        let value=data ?? self.data
        let candidate=try StrictJSON.decodeEngine(Data(rustCall {try engine.prepareUpdate(dataJson:rustString(.object(value)),reset:true)}.utf8)).object!
        let next:RenderNode
        do {next=try decodeGraph(candidate)} catch {_ = engine.abort();throw error}
        try checkOpen();let turn=try rustCall {try engine.commit(token:UInt64(candidate["token"]!.number!))}
        self.data=value;acceptGraph(next);nativeInputs=candidate["native_inputs"]!.object!;motionEpoch &+= 1;publish(force:true);try accept(turn)
    }
    public func replace(document:RemoteDocument) throws {
        try checkOpen()
        if processing || publishing || mutating {deferred.append { [weak self] in do {try self?.replace(document:document)} catch {self?.report(error)} };return}
        mutating=true;defer {mutating=false;drainDeferred()}
        let candidate=try StrictJSON.decodeEngine(Data(rustCall {try engine.prepareReplace(documentJson:document.rustEnvelope())}.utf8)).object!
        let next:RenderNode
        do {next=try decodeGraph(candidate)} catch {_ = engine.abort();throw error}
        try checkOpen();let turn=try rustCall {try engine.commit(token:UInt64(candidate["token"]!.number!))}
        self.document=document;data=document.data;acceptGraph(next);nativeInputs=candidate["native_inputs"]!.object!;motionEpoch &+= 1;publish(force:true);try accept(turn)
    }
    public func attach(owner:AnyObject,onGraph:@escaping (RenderNode)->Void,command:@escaping @MainActor @Sendable (String,String,JSONValue) async throws -> JSONValue,onClose:@escaping ()->Void) throws {
        try checkOpen();if let attachment,attachment !== owner {try fail("Session already attached","attachmentConflict")}
        let token=String(describing:ObjectIdentifier(owner));try rustCall {try engine.attach(owner:token,enabled:true)}
        attachment=owner;attachmentToken=token;render=onGraph;self.command=command;release=onClose;publishedRevision=graph.revision;onGraph(graph);hasPresented=true
    }
    public func detach(owner:AnyObject) {if attachment === owner {if let token=attachmentToken {engine.detach(owner:token)};attachment=nil;attachmentToken=nil;render=nil;command=nil;release=nil;publishedRevision=nil}}
    public func dispatch(id:String,event:String,payload:JSONValue = .object([:])) {perform {try self.engine.dispatch(id:id,event:event,payloadJson:rustString(payload))}}
    @_spi(ReloRenderer) public func prepareMount(_ tree: RustMountTree, rootID: String, replace: Bool) throws -> UInt32 {
        try checkOpen()
        return try rustCall { try engine.prepareMount(tree: tree, rootId: rootID, replace: replace) }
    }
    public func input(id:String,value:JSONValue,event:String="change") {dispatch(id:id,event:event,payload:.object(["value":value]))}
    public func close() {
        guard !isClosed else {return};isClosed=true;_ = engine.shutdown()
        graphIndex.removeAll()
        themeCache.removeAll()
        themeCacheBytes = 0
        tasks.values.forEach {$0.cancel()};deadlines.values.forEach {$0.cancel()};tasks.removeAll();deadlines.removeAll();bindingCancels.forEach {$0()};bindingCancels.removeAll();deferred.removeAll()
        let callback=release;release=nil;attachment=nil;render=nil;command=nil;onEvent=nil;onError=nil;callback?()
    }
}
