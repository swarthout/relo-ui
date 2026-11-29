import XCTest
import ReloCore
@testable import ReloUIComponents

final class CatalogTests: XCTestCase {
    static var root: URL { URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent() }
    private func build(_ kind: String, source: String = "") throws -> Data {
        #if os(macOS) || os(Linux)
        let command = Process()
        command.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        command.arguments = ["python3", Self.root.appendingPathComponent("components/tools/test_documents.py").path, kind]
        let input = Pipe(), output = Pipe()
        command.standardInput = input
        command.standardOutput = output
        try command.run()
        try input.fileHandleForWriting.write(contentsOf: Data(source.utf8))
        try input.fileHandleForWriting.close()
        let result = output.fileHandleForReading.readDataToEndOfFile()
        command.waitUntilExit()
        XCTAssertEqual(command.terminationStatus, 0)
        return result
        #else
        throw XCTSkip("Catalog authoring fixtures are built by the host test runner")
        #endif
    }
    @MainActor func testEveryExportPreflights() throws {
        let directory = Self.root.appendingPathComponent("components")
        let files = FileManager.default.enumerator(at: directory.appendingPathComponent("xml"), includingPropertiesForKeys: nil)!.allObjects.compactMap { $0 as? URL }.filter { $0.pathExtension == "xml" }.sorted { $0.path < $1.path }
        let documents = try JSONDecoder().decode([String].self, from: build("catalog"))
        let runtime = ReloRuntime()
        ReloUIComponents.install(into: runtime)
        runtime.component("RcNativeOTP") { _ in () }.children(maximum: 1).event("change").event("complete")
        runtime.component("RcNativeTimer") { _ in () }.event("change")
        // Exercise every part in realistic bounded documents, preserving the SDK's
        // evaluation limit instead of lifting it for a synthetic 400-part screen.
        for source in documents {
            let document = try RemoteDocument(source: source)
            let session = try runtime.session(document: document)
            XCTAssertEqual(session.graph.type, "Theme"); session.close()
        }
        XCTAssertGreaterThan(files.count, 400)
    }
    @MainActor func testSelectAndCalendarForwardControlledValuesThroughXML() async throws {
        let directory = Self.root.appendingPathComponent("components")
        let samples = try JSONSerialization.jsonObject(with: Data(contentsOf: directory.appendingPathComponent("examples/exports.json"))) as! [String]
        let calendar = try XCTUnwrap(samples.first { $0.hasPrefix("<ui:Calendar ") }).replacingOccurrences(of: "<ui:Calendar ", with: "<ui:Calendar model=\"date\" ")
        let root = "<ui:Theme xmlns:ui=\"urn:relo:registry:relo\"><Column state=\"{choice:'a',date:null}\"><ui:Select model=\"choice\" bind-items=\"[{id:'a',label:'Alpha'},{id:'b',label:'Beta'}]\"/>" + calendar + "</Column></ui:Theme>"
        let runtime = ReloRuntime(); ReloUIComponents.install(into: runtime)
        let session = try runtime.session(document: RemoteDocument(source: String(decoding: build("source", source: root), as: UTF8.self)))
        func nodes(_ node: RenderNode) -> [RenderNode] { [node] + node.children.flatMap(nodes) }
        let choice = try XCTUnwrap(nodes(session.graph).first { $0.type == "SelectionGroup" && $0.props["mode"] == .string("single") })
        session.input(id: choice.id, value: .string("b"))
        for _ in 0..<100 { await Task.yield() }
        XCTAssertEqual(nodes(session.graph).first { $0.id == choice.id }?.props["value"], .string("b"))
        XCTAssertTrue(nodes(session.graph).contains { $0.type == "Text" && $0.props["text"] == .string("Beta") && $0.shown })
        let dates = try XCTUnwrap(nodes(session.graph).first { $0.type == "SelectionGroup" && $0.props["orientation"] == .string("grid") })
        session.dispatch(id: dates.id, event: "activate", payload: .object(["value": .string("2026-10-08"), "label": .string("October 8")]))
        for _ in 0..<100 { await Task.yield() }
        XCTAssertTrue(nodes(session.graph).contains { $0.props["itemValue"] == .string("2026-10-08") && $0.props["selected"] == .bool(true) })
        session.close()
    }

    @MainActor func testConcurrentToastExpirationsDoNotRestoreRemovedRows() async throws {
        let runtime = ReloRuntime(), gate = ToastReducerGate()
        runtime.action("uiToast.remove") { input in try await gate.remove(input) }
        runtime.component("RcNativeTimer") { _ in () }.event("change")
        let source = #"<ui:Theme xmlns:ui="urn:relo:registry:relo"><Column state="{queue:[{id:'a',title:'Alpha',description:'',duration:5000,active:true},{id:'b',title:'Beta',description:'',duration:5000,active:true},{id:'c',title:'Gamma',description:'',duration:5000,active:true}]}"><ui:Toaster model="queue"/></Column></ui:Theme>"#
        let session = try runtime.session(document: RemoteDocument(source: String(decoding: build("source", source: source), as: UTF8.self)))
        func nodes(_ node: RenderNode) -> [RenderNode] { [node] + node.children.flatMap(nodes) }
        let timers = nodes(session.graph).filter { $0.type == "RcNativeTimer" }
        XCTAssertEqual(timers.count, 3)
        session.input(id: timers[0].id, value: .bool(false)); session.input(id: timers[1].id, value: .bool(false))
        for _ in 0..<200 where gate.pending.count < 2 { await Task.yield() }
        XCTAssertEqual(gate.pending.count, 2)
        guard gate.pending.count == 2 else { gate.completeAll(); session.close(); return }
        gate.complete(1)
        for _ in 0..<100 { await Task.yield() }
        gate.complete(0)
        for _ in 0..<100 { await Task.yield() }
        XCTAssertEqual(nodes(session.graph).filter { $0.type == "RcNativeTimer" }.count, 1)
        XCTAssertFalse(nodes(session.graph).contains { $0.props["text"] == .string("Alpha") || $0.props["text"] == .string("Beta") })
        session.close()
    }

    func testEntireLucideCatalogParsesWithBoundedRuntimeParser() throws {
        let source = try Data(contentsOf: Self.root.appendingPathComponent("components/registry/lucide.json"))
        let object = try JSONSerialization.jsonObject(with: source) as! [String: Any]
        let icons = object["icons"] as! [String: [String: Any]]
        XCTAssertGreaterThan(icons.count, 1_800)
        for (name, icon) in icons {
            for layer in icon["layers"] as! [[String: Any]] {
                do { _ = try IconGeometry.parse(layer["paths"] as! [String]) }
                catch { XCTFail("\(name): \(error)") }
            }
        }
    }
}

@MainActor private final class ToastReducerGate {
    var pending: [(JSONValue, CheckedContinuation<JSONValue, Never>?)] = []
    func remove(_ input: JSONValue) async throws -> JSONValue {
        let value = try ComponentServices.toastRemove(input)
        return await withCheckedContinuation { pending.append((value, $0)) }
    }
    func complete(_ index: Int) { let (value, continuation) = pending[index]; pending[index].1 = nil; continuation?.resume(returning: value) }
    func completeAll() { for index in pending.indices { complete(index) } }
}
