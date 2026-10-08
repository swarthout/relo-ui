import XCTest
@testable import ReloCore

final class ComponentPrimitiveTests: XCTestCase {
    func testPathNormalizationAndArcs() throws {
        let geometry = try IconGeometry.parse(["M1 2h3v4l-2-1z", "M 2 12 A 10 10 0 1 0 22 12 A 10 10 0 1 0 2 12"])
        XCTAssertEqual(geometry.commands[1].values, [4, 2])
        XCTAssertEqual(geometry.commands[2].values, [4, 6])
        XCTAssertEqual(geometry.commands.last?.values.suffix(2), [2, 12])
        XCTAssertTrue(geometry.commands.allSatisfy { $0.values.allSatisfy(\.isFinite) })
    }
    @MainActor func testFailedAwaitDoesNotConsumeCatchDeadline() async throws {
        let runtime = ReloRuntime()
        runtime.action("slow.fail") { _ in
            try await Task.sleep(for: .milliseconds(150))
            throw ReloError(code: "unavailable", message: "Expected failure")
        }
        let session = try runtime.session(document: RemoteDocument(source: #"<Button title="Run" on-press="try call slow.fail with {} catch failure emit recovered with true end"/>"#))
        let recovered = expectation(description: "Catch runs after a failed await")
        var errors: [String] = []
        session.onError = { errors.append($0.message) }
        session.onEvent = { name, _ in if name == "recovered" { recovered.fulfill() } }
        session.dispatch(id: session.graph.id, event: "press")
        await fulfillment(of: [recovered], timeout: 2)
        XCTAssertEqual(errors, [])
        session.close()
    }

    @MainActor func testNativeGraphCallbackTimeDoesNotConsumeInterpreterDeadline() async throws {
        let session = try ReloRuntime().session(document: RemoteDocument(source: #"<Column state="{step:0}"><Button title="Run" on-press="set step to 1; set step to 2; emit finished with step"/><Text text="Result"/></Column>"#))
        let owner = NSObject()
        try session.attach(owner: owner, onGraph: { _ in Thread.sleep(forTimeInterval: 0.12) }, command: { _, _, _ in .null }, onClose: {})
        let finished = expectation(description: "Script finishes after slow native callbacks")
        var errors: [String] = []
        session.onError = { errors.append($0.message) }
        session.onEvent = { name, value in if name == "finished" { XCTAssertEqual(value, .number(2)); finished.fulfill() } }
        session.dispatch(id: session.graph.children[0].id, event: "press")
        await fulfillment(of: [finished], timeout: 2)
        XCTAssertEqual(errors, [])
        session.close()
    }

    @MainActor func testDocumentGeometryBudgetCountsRepeatedCachedIcons() throws {
        let source = #"<Column><For each="i" in="data.items" key="i"><Icon bind-paths="data.paths"/></For></Column>"#
        let paths: JSONValue = .array([.string("M0 0" + String(repeating: "L1 1", count: 1023))])
        let data: JSONRecord = ["paths": paths, "items": .array((0..<16).map { .number(Double($0)) })]
        let session = try ReloRuntime().session(document: RemoteDocument(source: source, data: data))
        XCTAssertEqual(session.graph.children.count, 16)
        XCTAssertThrowsError(try session.updateData(["paths": paths, "items": .array((0..<17).map { .number(Double($0)) })]))
        XCTAssertEqual(session.graph.children.count, 16)
        session.close()
    }
    func testBoundedListConcatenation() throws {
        XCTAssertEqual(try evaluateExpression("[1,2]+[3]"), .array([.number(1), .number(2), .number(3)]))
        XCTAssertThrowsError(try evaluateExpression("rows + [1]", values: ["rows": .array(Array(repeating: .number(0), count: 1024))]))
    }
    func testHostilePathsAndLimits() {
        for source in ["", "<svg/>", "M0 0<script>", "M0 0 L1e309 2", "M0 0 A1 1 0 2 0 1 1", "M0 0 A-1 1 0 0 0 2 2", "M4096 0l1 0", "M0 0,,,1 1", "M0 0Z1 1", "M0 0L1", "M0 0,"] {
            XCTAssertThrowsError(try IconGeometry.parse([source]), source)
        }
        XCTAssertThrowsError(try IconGeometry.parse(Array(repeating: "M0 0", count: 65)))
        XCTAssertThrowsError(try IconGeometry.parse(["M0 0 " + String(repeating: "L1 1 ", count: 3_000)]))
    }
    func testBoundedParserFuzz() {
        var seed: UInt64 = 918273
        let alphabet = Array("MmLlHhVvCcSsQqTtAaZz0123456789.,+-eE <>&;é".utf8)
        for _ in 0..<2_000 {
            var bytes: [UInt8] = []
            for _ in 0..<64 { seed = seed &* 6364136223846793005 &+ 1; bytes.append(alphabet[Int(seed >> 32) % alphabet.count]) }
            if let parsed = try? IconGeometry.parse([String(decoding: bytes, as: UTF8.self)]) { XCTAssertLessThanOrEqual(parsed.commands.count, IconGeometry.maximumSegments) }
        }
    }
    @MainActor func testTemplateModelAndDynamicRootClasses() async throws {
        let source = #"<UI><Component name="Picker" props="value"><Checkable label="toggle" bind-value="props.value" on-change="emit change with event"><Text text="toggle"/></Checkable></Component><Column state="{selected: false}"><Picker model="selected" bind-class="'rounded-lg'" on-change="emit observed with {value:selected}"/></Column></UI>"#
        let session = try ReloRuntime().session(document: RemoteDocument(source: source))
        let node = session.graph.children[0]
        XCTAssertTrue(node.classes.contains("rounded-lg"))
        var observed: JSONValue?
        session.onEvent = { _, payload in observed = payload }
        session.input(id: node.id, value: .bool(true))
        for _ in 0..<100 { await Task.yield() }
        XCTAssertEqual(session.graph.children[0].props["value"], .bool(true))
        XCTAssertEqual(observed?.object?["value"], .bool(true))
        session.input(id: node.id, value: .string("invalid"))
        for _ in 0..<100 { await Task.yield() }
        XCTAssertEqual(session.graph.children[0].props["value"], .bool(true))
        session.close()
    }
    @MainActor func testScopedThemeAndInvalidUpdateRetention() throws {
        let source = #"<Theme bind-tokens="data.theme"><Column><Text text="hello" class="text-rc-brand"/><Icon bind-paths="data.paths"/></Column></Theme>"#
        let theme: JSONValue = .object(["colors": .object(["rc-brand": .string("#123456")])])
        let session = try ReloRuntime().session(document: RemoteDocument(source: source, data: ["theme": theme, "paths": .array([.string("M0 0L1 1")])]))
        XCTAssertNotNil(session.graph.children[0].children[0].theme.colors["rc-brand"])
        let old = session.graph.children[0].children[1].decoded as? IconGeometry
        XCTAssertThrowsError(try session.updateData(["theme": theme, "paths": .array([.string("M0 0X1")])]))
        XCTAssertEqual(old, session.graph.children[0].children[1].decoded as? IconGeometry)
        XCTAssertThrowsError(try ReloRuntime().session(document: RemoteDocument(source: #"<Icon name="heart" bind-paths="['M0 0']"/>"#)))
        session.close()
    }
}
