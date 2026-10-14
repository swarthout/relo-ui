import XCTest
@testable import ReloCore

final class MotionTests: XCTestCase {
    func testRustContractFixtures() throws {
        let root=URL(fileURLWithPath:#filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let cases=try JSONSerialization.jsonObject(with:Data(contentsOf:root.appendingPathComponent("fixtures/motion/contract.json"))) as! [[String:Any]]
        for row in cases {
            let classes=row["classes"] as! String
            if row["error"] as? Bool == true {XCTAssertThrowsError(try MotionPlan.compile(classes),classes);continue}
            let plan=try MotionPlan.compile(classes)
            XCTAssertEqual(plan.mask,UInt32(row["mask"] as! Int));XCTAssertEqual(plan.settings.engine,UInt32(row["engine"] as! Int))
            XCTAssertEqual(plan.transform,row["transform"] as! [Double])
            if let ratio=row["ratio"] as? Double {XCTAssertEqual(plan.settings.damping/(2*sqrt(plan.settings.mass*plan.settings.stiffness)),ratio,accuracy:1e-9)}
        }
    }
    func testNativeBufferPreservesMomentumAndReleasesCapacity() throws {
        let settings=try MotionPlan.compile("spring-fast").settings,buffer=MotionBuffer()
        let slot=try XCTUnwrap(buffer.allocate([0]))
        buffer.set(slot,target:100,settings:settings,now:0,animated:true);buffer.sample(0.08)
        let x=buffer.value(slot),v=buffer.velocity(slot)
        XCTAssertGreaterThan(v,0);XCTAssertLessThan(x,100)
        buffer.set(slot,target:20,settings:settings,now:0.08,animated:true)
        XCTAssertEqual(buffer.value(slot),x);XCTAssertEqual(buffer.velocity(slot),v)
        buffer.rebase(slot,delta:10,settings:settings,now:0.08,animated:true)
        XCTAssertEqual(buffer.value(slot),x+10);XCTAssertEqual(buffer.velocity(slot),v)
        buffer.sample(6);XCTAssertEqual(buffer.value(slot),20);XCTAssertEqual(buffer.velocity(slot),0)
        buffer.free(slot);XCTAssertNotNil(buffer.allocate(Array(repeating:0,count:MotionBuffer.capacity)))
    }
    func testConditionalIsLazyStrictAndKeepsStableNode() async throws {
        XCTAssertEqual(try evaluateExpression("true ? 'yes' : 1 / 0"),.string("yes"))
        XCTAssertThrowsError(try evaluateExpression("1 ? true : false"))
        XCTAssertEqual(try evaluateExpression("false ? 1 : true ? 2 : 3"),.number(2))
        try await MainActor.run {
            let runtime=ReloRuntime();runtime.motionPolicy = .off
            let session=try runtime.session(document:RemoteDocument(source:#"<View bind-class="data.value ? 'translate-x-3 transition-transform' : 'translate-x-0 transition-transform'"/>"#,data:["value":.bool(false)]))
            XCTAssertEqual(session.motionPolicy,.off)
            let id=session.graph.id
            try session.updateData(["value":.bool(true)])
            XCTAssertEqual(session.graph.id,id);XCTAssertTrue(session.graph.classes.contains("translate-x-3"));session.close()
        }
    }
}
