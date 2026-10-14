import XCTest
@testable import ReloCore

final class PerformanceContractTests: XCTestCase {
    @MainActor func testEqualUpdatesAndUnchangedPresentationDoNotPublish() async throws {
        let binding = HostBinding(.object(["flag": .bool(false)]))
        let runtime = ReloRuntime().binding("favorites", binding)
        let document = try RemoteDocument(source: #"<Column state="{counter:0}"><Text text="Fixed"/></Column>"#, data: ["unused": .number(0)])
        let session = try runtime.session(document: document), owner = NSObject()
        var publications = 0
        try session.attach(owner: owner, onGraph: { _ in publications += 1 }, command: { _,_,_ in .null }, onClose: {})
        let revision = session.graph.revision
        ReloPerformance.enabled = true; ReloPerformance.reset()
        defer { ReloPerformance.enabled = false; session.close() }
        for _ in 0..<20 { binding.update(binding.value); try session.updateData(session.data) }
        XCTAssertNil(ReloPerformance.counters["core.prepare"])
        try session.updateData(["unused": .number(1)])
        XCTAssertEqual(session.graph.revision, revision); XCTAssertEqual(publications, 1)
    }

    @MainActor func testStateWritesBatchBeforeEffectAndKeepSiblingRevision() async throws {
        let runtime = ReloRuntime()
        var observations: [String] = []
        var session: RemoteSession!
        runtime.action("test.observe") { _ in observations.append(session.graph.children[0].props["text"]?.string ?? "missing"); return .null }
        session = try runtime.session(document: RemoteDocument(source: #"<Column state="{value:'a'}"><Text bind-text="value"/><Text text="Sibling"/><Button title="Update" on-press="set value to 'b'; set value to 'c'; call test.observe with {}; set value to 'd'"/></Column>"#))
        let owner = NSObject(); var values: [String] = []
        try session.attach(owner: owner, onGraph: { values.append($0.children[0].props["text"]!.string!) }, command: { _,_,_ in .null }, onClose: {})
        let sibling = session.graph.children[1].revision
        session.dispatch(id: session.graph.children[2].id, event: "press")
        for _ in 0..<100 { if values.last == "d" { break }; await Task.yield() }
        XCTAssertEqual(values, ["a", "c", "d"]); XCTAssertEqual(observations, ["c"])
        XCTAssertEqual(session.graph.children[1].revision, sibling)
        session.close()
    }

    @MainActor func testFailedBatchRetainsRenderAndRecoversOnLaterChange() async throws {
        let session = try ReloRuntime().session(document: RemoteDocument(source: #"<Column state="{value:'a'}"><Text bind-text="value"/><Button title="Bad" on-press="set value to 7"/><Button title="Good" on-press="set value to 'recovered'"/></Column>"#))
        var errors = 0; session.onError = { _ in errors += 1 }
        session.dispatch(id: session.graph.children[1].id, event: "press")
        for _ in 0..<100 { if errors > 0 { break }; await Task.yield() }
        XCTAssertEqual(errors, 1); XCTAssertEqual(session.graph.children[0].props["text"], .string("a"))
        session.dispatch(id: session.graph.children[2].id, event: "press")
        for _ in 0..<100 { if session.graph.children[0].props["text"] == .string("recovered") { break }; await Task.yield() }
        XCTAssertEqual(session.graph.children[0].props["text"], .string("recovered")); session.close()
    }
    func testIndexedRecordsPreserveScalarKeysRemovalAndCopyIsolation() throws {
        var value: JSONRecord = ["é": .number(1), "e\u{301}": .number(2), "tail": .bool(true)]
        var copy = value
        value["é"] = nil
        XCTAssertEqual(value.count, 2); XCTAssertEqual(value["e\u{301}"], .number(2)); XCTAssertEqual(value["tail"], .bool(true))
        copy["tail"] = .bool(false)
        XCTAssertEqual(value["tail"], .bool(true)); XCTAssertEqual(copy["é"], .number(1))
        XCTAssertEqual(try StrictJSON.decode(StrictJSON.encode(.object(copy))), .object(copy))
        XCTAssertNotEqual(JSONValue.string("é"), .string("e\u{301}"))
    }

    @MainActor func testScalarDistinctBindingValuesPublishAndDynamicDependenciesRefresh() throws {
        let binding = HostBinding(.string("é"))
        let runtime = ReloRuntime().binding("name", binding)
        let session = try runtime.session(document: RemoteDocument(source: #"<Column><Text bind-text="host.name"/><Text bind-text="data.values[data.key]"/></Column>"#, data: ["key": .string("a"), "values": .object(["a": .string("A"), "b": .string("B")])]))
        binding.update(.string("e\u{301}"))
        XCTAssertEqual(session.graph.children[0].props["text"]?.string?.unicodeScalars.count, 2)
        var data = session.data; data["key"] = .string("b"); try session.updateData(data)
        XCTAssertEqual(session.graph.children[1].props["text"], .string("B")); session.close()
    }

    @MainActor func testCachedComponentObservesHostChangesAndPreservesUnusedState() async throws {
        let name = HostBinding(.string("first")), runtime = ReloRuntime().binding("name", name)
        let source = #"<UI><Component name="Card"><Column state="{draft:'initial'}"><Text bind-text="host.name"/><Button title="Write" on-press="set draft to 'retained'"/><Button title="Read" on-press="emit result with draft"/></Column></Component><Column state="{outside:0}"><Card/><Button title="Outside" on-press="set outside to 1"/></Column></UI>"#
        let session = try runtime.session(document: RemoteDocument(source: source))
        session.dispatch(id: session.graph.children[0].children[1].id, event: "press")
        for _ in 0..<30 { await Task.yield() }
        session.dispatch(id: session.graph.children[1].id, event: "press")
        for _ in 0..<30 { await Task.yield() }
        name.update(.string("second"))
        XCTAssertEqual(session.graph.children[0].children[0].props["text"], .string("second"))
        var output: JSONValue?; session.onEvent = { _, value in output = value }
        // The nested component's output is forwarded explicitly by its caller.
        session.close()
        let root = try runtime.session(document: RemoteDocument(source: source.replacingOccurrences(of: "<Card/>", with: #"<Card on-result="emit result with event"/>"#)))
        root.onEvent = { _, value in output = value }
        root.dispatch(id: root.graph.children[0].children[1].id, event: "press")
        for _ in 0..<30 { await Task.yield() }
        root.dispatch(id: root.graph.children[1].id, event: "press")
        for _ in 0..<30 { await Task.yield() }
        root.dispatch(id: root.graph.children[0].children[2].id, event: "press")
        for _ in 0..<100 { if output != nil { break }; await Task.yield() }
        XCTAssertEqual(output, .string("retained")); root.close()
    }

    @MainActor func testAwaitReadsCurrentDataAndComponentProps() async throws {
        let runtime = ReloRuntime(); var continuation: CheckedContinuation<JSONValue, Never>?
        runtime.action("test.wait") { _ in await withCheckedContinuation { continuation = $0 } }
        let source = #"<UI><Component name="Child" props="label,suffix"><Column state="{result:'initial'}"><Text bind-text="result"/><Button title="Run" on-press="call test.wait with {}; set result to props.suffix + props.label"/></Column></Component><Child bind-label="data.label" bind-suffix="data.suffix"/></UI>"#
        let session = try runtime.session(document: RemoteDocument(source: source, data: ["label": .string("A"), "suffix": .string("old")]))
        session.dispatch(id: session.graph.children[1].id, event: "press")
        for _ in 0..<100 { if continuation != nil { break }; await Task.yield() }
        XCTAssertNotNil(continuation)
        try session.updateData(["label": .string("B"), "suffix": .string("new")]); continuation?.resume(returning: .null)
        for _ in 0..<100 { if session.graph.children[0].props["text"] == .string("newB") { break }; await Task.yield() }
        XCTAssertEqual(session.graph.children[0].props["text"], .string("newB")); session.close()
    }

    @MainActor func testSupersededInvocationPublishesFinallyCleanup() async throws {
        let runtime = ReloRuntime(); var waits: [CheckedContinuation<JSONValue, Never>] = []
        runtime.action("test.wait") { _ in await withCheckedContinuation { waits.append($0) } }
        let source = #"<Column state="{cleaned:false}"><Toggle bind-value="cleaned"/><Button title="Run" on-press.latest="try call test.wait with {} finally set cleaned to true end"/></Column>"#
        let session = try runtime.session(document: RemoteDocument(source: source))
        session.dispatch(id: session.graph.children[1].id, event: "press")
        for _ in 0..<100 { if waits.count == 1 { break }; await Task.yield() }
        session.dispatch(id: session.graph.children[1].id, event: "press")
        for _ in 0..<100 { if waits.count == 2 { break }; await Task.yield() }
        guard waits.count == 2 else { XCTFail("Both invocations must start"); waits.forEach { $0.resume(returning: .null) }; session.close(); return }
        waits[0].resume(returning: .null)
        for _ in 0..<100 { if session.graph.children[0].props["value"] == .bool(true) { break }; await Task.yield() }
        XCTAssertEqual(session.graph.children[0].props["value"], .bool(true))
        waits[1].resume(returning: .null); session.close()
    }

    @MainActor func testSyntaxCacheKeepsScalarDistinctSourceLiteralsSeparate() throws {
        _ = try RemoteDocument(source: "<Text text='é'/>")
        let second = try RemoteDocument(source: "<Text text='e\u{301}'/>")
        XCTAssertEqual(try ReloRuntime().session(document: second).graph.props["text"]?.string?.unicodeScalars.count, 2)
    }

}
