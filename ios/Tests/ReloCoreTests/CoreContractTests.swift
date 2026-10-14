import XCTest
@testable import ReloCore

final class CoreContractTests: XCTestCase {
    private func flattened(_ root: RenderNode) -> [RenderNode] { [root] + root.children.flatMap(flattened) }
    @MainActor private func texts(_ session: RemoteSession) -> [String] { flattened(session.graph).compactMap { $0.props["text"]?.string } }
    func testStrictEnvelopeDefaultsAndRejectsLegacyFields() throws {
        let document = try RemoteDocument.decode(#"{"source":"<Text text='Hello' />"}"#)
        XCTAssertEqual(document.format, 1); XCTAssertTrue(document.data.isEmpty)
        XCTAssertThrowsError(try RemoteDocument.decode(#"{"source":"<Text text='x' />","entry":"old"}"#))
        XCTAssertThrowsError(try RemoteDocument.decode(#"{"source":"<Text text='x' />","data":[]}"#))
    }
    @MainActor func testHorizontalPagingContract() throws {
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("../fixtures/horizontal-paging.json")
        let fixtureSession = try ReloRuntime().session(document: RemoteDocument.decode(Data(contentsOf: fixture)))
        fixtureSession.close()
        let source = #"<Scroll axis="horizontal" paging="true" on-pageChange="emit changed with event"><Row><Text text="A" /></Row></Scroll>"#
        let session = try ReloRuntime().session(document: RemoteDocument(source: source))
        XCTAssertEqual(session.graph.props["paging"], .bool(true))
        session.close()
        XCTAssertThrowsError(try ReloRuntime().session(document: RemoteDocument(source: #"<Scroll paging="true"><Text text="A" /></Scroll>"#)))
        XCTAssertThrowsError(try ReloRuntime().session(document: RemoteDocument(source: #"<Scroll axis="vertical" paging="true"><Text text="A" /></Scroll>"#)))
    }
    @MainActor func testComposedMediaPrimitives() throws {
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("../fixtures/composed-media-controls.json")
        let session = try ReloRuntime().session(document: RemoteDocument.decode(Data(contentsOf: fixture)))
        XCTAssertEqual(flattened(session.graph).first { $0.type == "Scroll" }?.props["page"], .number(0))
        XCTAssertNotNil(flattened(session.graph).first { $0.type == "Icon" })
        session.close()
        XCTAssertThrowsError(try ReloRuntime().session(document: RemoteDocument(source: #"<Scroll page="0"><Text text="x"/></Scroll>"#)))
        XCTAssertThrowsError(try ReloRuntime().session(document: RemoteDocument(source: #"<Icon name="unknown"/>"#)))
        XCTAssertThrowsError(try ReloRuntime().session(document: RemoteDocument(source: #"<Pressable label="x"/>"#)))
    }
    func testStrictJSONRejectsDuplicateKeysAndSurrogates() {
        XCTAssertThrowsError(try StrictJSON.decode(#"{"a":1,"a":2}"#))
        XCTAssertThrowsError(try StrictJSON.decode(#""\uD800""#))
        XCTAssertThrowsError(try StrictJSON.decode("1e999"))
    }
    func testRecordKeysUseUnicodeScalarIdentity() throws {
        let composed = "\u{00E9}", decomposed = "e\u{0301}"
        guard case .object(let record) = try StrictJSON.decode(#"{"é":1,"e\u0301":2}"#) else {
            return XCTFail("Expected record")
        }
        XCTAssertEqual(record.count, 2)
        XCTAssertEqual(record[composed], .number(1))
        XCTAssertEqual(record[decomposed], .number(2))
        XCTAssertNotEqual(JSONValue.object(record), .object([composed: .number(2)]))
        let encoded = try StrictJSON.encode(.object(record))
        XCTAssertEqual(try StrictJSON.decode(encoded).object?.count, 2)
    }
    func testExpressionSemantics() throws {
        XCTAssertEqual(try evaluateExpression("false and missing"), .bool(false))
        XCTAssertEqual(try evaluateExpression("null ?? 'fallback'"), .string("fallback"))
        XCTAssertEqual(try evaluateExpression("{value: 2 * 3}.value"), .number(6))
        XCTAssertEqual(try evaluateExpression("1+2*3"), .number(7))
        XCTAssertEqual(try evaluateExpression(#"'\uE000' < '\uD800\uDC00'"#), .bool(true))
        XCTAssertThrowsError(try evaluateExpression("[1][2]"))
    }
    func testNativePropsLiteralOriginAndUnknownKeys() throws {
        struct Props: Codable, Equatable { let count: Int; let title: String; let enabled: Bool; let optional: String? }
        let value = try decodeNativeProps(Props.self, from: ["count": .init(value: .string("3"), literal: true), "title": .init(value: .string("Card"), literal: true), "enabled": .init(value: .string("true"), literal: true), "optional": .init(value: .null)])
        XCTAssertEqual(value, Props(count: 3, title: "Card", enabled: true, optional: nil))
        XCTAssertThrowsError(try decodeNativeProps(Props.self, from: ["count": .init(value: .string("3")), "title": .init(value: .string("Card"), literal: true), "enabled": .init(value: .bool(true))]))
        XCTAssertThrowsError(try decodeNativeProps(Props.self, from: ["count": .init(value: .number(3)), "title": .init(value: .string("Card")), "enabled": .init(value: .bool(true)), "extra": .init(value: .null)]))
    }
    func testFlexDistributionAndWrappingAreDeterministic() {
        var config = FlexLayout.Config(); config.mainLimit = 100; config.exactMain = true; config.crossLimit = 40; config.exactCross = true; config.mainGap = 10
        let result = FlexLayout.layout(items: [.init(basis: 20, grow: 1), .init(basis: 20, grow: 1)], config: config) { _, _ in 10 }
        XCTAssertEqual(result.boxes, [.init(main: 0, cross: 0, mainSize: 45, crossSize: 40), .init(main: 55, cross: 0, mainSize: 45, crossSize: 40)])
    }
    @MainActor func testSessionPreservesStateAndStagesInvalidUpdate() throws {
        let document = try RemoteDocument(source: #"<Column state="{draft: data.name}"><Text bind-text="draft" /><Text bind-text="data.required" /><TextField model="draft" /></Column>"#, data: ["name": .string("A"), "required": .string("one")])
        let session = try ReloRuntime().session(document: document)
        let field = session.graph.children[2].id; session.input(id: field, value: .string("Draft"))
        try session.updateData(["name": .string("B"), "required": .string("two")]); XCTAssertEqual(session.graph.children[0].props["text"], .string("Draft"))
        XCTAssertThrowsError(try session.updateData([:]))
        XCTAssertEqual(session.graph.children[0].props["text"], .string("Draft"))
        try session.reset(); XCTAssertEqual(session.graph.children[0].props["text"], .string("B"))
    }
    @MainActor func testSingleAttachmentAndIdempotentClose() throws {
        final class Owner {}
        let session = try ReloRuntime().session(document: RemoteDocument(source: "<Text text='ok' />"))
        let a = Owner(), b = Owner(); try session.attach(owner: a, onGraph: { _ in }, command: { _,_,_ in .null }, onClose: {})
        XCTAssertThrowsError(try session.attach(owner: b, onGraph: { _ in }, command: { _,_,_ in .null }, onClose: {}))
        session.close(); session.close(); XCTAssertTrue(session.isClosed)
    }

    @MainActor func testModelAssignmentPrecedesExplicitHandler() async throws {
        let source = #"<Column state="{draft: 'old', observed: 'none'}"><TextField model="draft" on-change="set observed to draft"/><Text bind-text="observed"/></Column>"#
        let session = try ReloRuntime().session(document: RemoteDocument(source: source))
        let field = flattened(session.graph).first { $0.type == "TextField" }!
        session.dispatch(id: field.id, event: "change", payload: .object(["value": .string("new")]))
        await Task.yield()
        XCTAssertEqual(texts(session), ["new"])
    }

    @MainActor func testShowRetainsIdentityWhileIfDestroysInstance() async throws {
        let source = #"<Column state="{visible: true}"><Button title="toggle" on-press="toggle visible"/><Text show="visible" text="retained"/><Text if="visible" text="conditional"/></Column>"#
        let session = try ReloRuntime().session(document: RemoteDocument(source: source))
        let retained = flattened(session.graph).first { $0.props["text"] == .string("retained") }!.id
        let button = flattened(session.graph).first { $0.type == "Button" }!
        session.dispatch(id: button.id, event: "press")
        await Task.yield()
        let nodes = flattened(session.graph)
        XCTAssertEqual(nodes.first { $0.props["text"] == .string("retained") }?.id, retained)
        XCTAssertEqual(nodes.first { $0.id == retained }?.shown, false)
        XCTAssertNil(nodes.first { $0.props["text"] == .string("conditional") })
    }

    @MainActor func testReachablePreflightAndDuplicateRegistration() throws {
        let unused = try RemoteDocument(source: #"<UI><Component name="Unused"><MissingNative /></Component><Text text="ok" /></UI>"#)
        let runtime = ReloRuntime(); XCTAssertNoThrow(try runtime.session(document: unused))
        XCTAssertThrowsError(try runtime.session(document: RemoteDocument(source: #"<Column><MissingNative if="false" /></Column>"#)))
        runtime.action("test.run") { _ in .null }; runtime.action("test.run") { _ in .null }
        XCTAssertThrowsError(try runtime.session(document: RemoteDocument(source: #"<Text text="setup poisoned" />"#)))
    }

    @MainActor func testDefaultSlotFlowsThroughComponentContainersAndLoops() throws {
        let source = #"""
        <UI>
          <Component name="Section" props="title">
            <Column><Text bind-text="props.title"/><View><Slot/></View></Column>
          </Component>
          <Component name="Wrapper"><Section title="Forwarded"><Slot/></Section></Component>
          <Column>
            <Section title="Choices">
              <Row><For each="choice" in="data.choices" key="choice.id"><Button bind-title="choice.label"/></For></Row>
            </Section>
            <Wrapper><Button title="Nested"/></Wrapper>
          </Column>
        </UI>
        """#
        let data: JSONRecord = ["choices": .array([
            .object(["id": .string("a"), "label": .string("First")]),
            .object(["id": .string("b"), "label": .string("Second")]),
        ])]
        let session = try ReloRuntime().session(document: RemoteDocument(source: source, data: data))
        let nodes = flattened(session.graph)
        XCTAssertEqual(nodes.compactMap { $0.props["text"]?.string }, ["Choices", "Forwarded"])
        XCTAssertEqual(nodes.compactMap { $0.props["title"]?.string }, ["First", "Second", "Nested"])
    }

    @MainActor func testResourceLimitsRejectOversizedSourceDepthInstancesAndRetainedValues() throws {
        XCTAssertThrowsError(try RemoteDocument(source: String(repeating: " ", count: 1_048_577)))
        XCTAssertThrowsError(try StrictJSON.decode(String(repeating: "[", count: 65) + "0" + String(repeating: "]", count: 65)))
        XCTAssertThrowsError(try RemoteDocument(source: String(repeating: "<Column>", count: 65) + "<Text text='x'/>" + String(repeating: "</Column>", count: 65)))
        let tooMany = "<Column>" + String(repeating: "<Text text='x'/>", count: 10_000) + "</Column>"
        XCTAssertThrowsError(try RemoteDocument(source: tooMany))
        let large = String(repeating: "x", count: 8 * 1024 * 1024)
        // Rust checks the bounded transport during construction, matching Android.
        XCTAssertThrowsError(try ReloRuntime().session(document: RemoteDocument(source: "<Text text='ok'/>", data: ["large": .string(large)])))
    }

    func testAdditionalFlexParityCases() {
        var bounded = FlexLayout.Config(); bounded.mainLimit = 100; bounded.exactMain = true
        let frozen = FlexLayout.layout(items: [.init(basis: 10, grow: 1, maxMain: 30), .init(basis: 10, grow: 1)], config: bounded) { _, _ in 20 }
        XCTAssertEqual(frozen.boxes.map(\.mainSize), [30, 70])
        let shrunk = FlexLayout.layout(items: [.init(basis: 100, minMain: 80), .init(basis: 100)], config: bounded) { _, _ in 20 }
        XCTAssertEqual(shrunk.boxes.map(\.mainSize), [80, 20])
        var wrapped = bounded; wrapped.wrap = true; wrapped.mainGap = 10; wrapped.crossGap = 7
        let rows = FlexLayout.layout(items: [.init(basis: 40), .init(basis: 40), .init(basis: 40)], config: wrapped) { _, _ in 20 }
        XCTAssertEqual(rows.boxes[2].cross, 27)
    }
}
