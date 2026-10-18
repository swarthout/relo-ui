import Foundation
import XCTest
@testable import ReloCore

@MainActor private final class CheckpointNavigation: RemoteNavigation {
    var onOpen: (() -> Void)?
    func open(_ request: NavigationRequest) async throws { onOpen?() }
    func close() async throws {}
}

final class RustFacadeTests:XCTestCase {
    @MainActor func testNavigationAndOutputsSurviveCallerGraphCheckpoint() async throws {
        let runtime = ReloRuntime(), navigation = CheckpointNavigation()
        runtime.navigation = navigation
        let session = try runtime.session(document: RemoteDocument(source: """
            <UI><Component name="Launcher"><Button title="Go" on-press="emit change with {value:false}; navigate 'next'"/></Component>
              <Column state="{open:true}"><Launcher on-change="emit closing with {}; set open to event.value"/><Text bind-text="open ? 'open' : 'closed'"/></Column>
            </UI>
            """))
        var observed: [String] = []
        session.onEvent = { name, _ in observed.append(name) }
        navigation.onOpen = { [weak session] in
            guard let session else { return }
            observed.append(session.graph.children[1].props["text"]!.string!)
        }
        session.dispatch(id: session.graph.children[0].id, event: "press")
        for _ in 0..<100 where observed.count < 2 { await Task.yield() }
        XCTAssertEqual(observed, ["closing", "closed"])
        session.close()
    }
    @MainActor func testRejectedCustomUpdateKeepsGraphDataAndDecodedObjects() throws {
        let runtime=ReloRuntime()
        runtime.component("Custom") {props in guard props["value"]?.value == .string("ok") else {try fail("Rejected custom input")};return NSObject()}
        let session=try runtime.session(document:RemoteDocument(source:"<Custom bind-value='data.value'/>",data:["value":.string("ok")]))
        let old=session.graph.decoded as! NSObject
        XCTAssertThrowsError(try session.updateData(["value":.string("bad")]))
        XCTAssertTrue(session.graph.decoded as! NSObject === old);XCTAssertEqual(session.data["value"],.string("ok"));session.close()
    }
    @MainActor func testRendererMutationIsDeferredUntilCandidateAcknowledgement() throws {
        let session=try ReloRuntime().session(document:RemoteDocument(source:"<Text bind-text='data.value'/>",data:["value":.string("initial")]))
        let owner=NSObject();var renders=0
        try session.attach(owner:owner,onGraph:{graph in renders+=1;if graph.props["text"] == .string("first") {try! session.updateData(["value":.string("second")])}},command:{_,_,_ in .null},onClose:{})
        try session.updateData(["value":.string("first")]);XCTAssertEqual(session.graph.props["text"],.string("second"));XCTAssertEqual(renders,3);session.close()
    }
    @MainActor func testCanonicalEquivalentKeysProduceDistinctOpaqueRenderIdentifiers() throws {
        let session=try ReloRuntime().session(document:RemoteDocument(source:"<Column><For each='item' in='data.items' key='item'><Text bind-text='item'/></For></Column>",data:["items":.array([.string("é"),.string("e\u{301}")])]))
        XCTAssertNotEqual(session.graph.children[0].id,session.graph.children[1].id);session.close()
    }
}
