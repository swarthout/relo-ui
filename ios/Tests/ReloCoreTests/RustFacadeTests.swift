#if !RELO_LEGACY_CORE
import Foundation
import XCTest
@testable import ReloCore
final class RustFacadeTests:XCTestCase {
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
#endif
