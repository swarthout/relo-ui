import XCTest
@testable import ReloUIKit

#if canImport(UIKit)
import UIKit

final class UIKitPerformanceTests: XCTestCase {
    @MainActor func testRepeatedMeasurementAndEqualUpdateDoNoWork() throws {
        let source = #"<Column><For each="row" in="data.rows" key="row.id"><Row class="gap-3 p-4"><View class="w-24 h-24"/><Column><Text bind-text="row.title"/><Text text="A realistic wrapping description of the accommodation."/></Column></Row></For></Column>"#
        let rows: [JSONValue] = (0..<30).map { .object(["id": .number(Double($0)), "title": .string("Stay \($0)")]) }
        let session = try ReloRuntime().session(document: RemoteDocument(source: source, data: ["rows": .array(rows)]))
        let controller = RemoteViewController(session: session, sizing: .content)
        controller.loadViewIfNeeded(); controller.view.frame = CGRect(x: 0, y: 0, width: 390, height: 844); controller.view.layoutIfNeeded()
        let root = try XCTUnwrap(controller.view.subviews.first)
        let proposal = CGSize(width: 390, height: CGFloat.greatestFiniteMagnitude)
        let initial = root.sizeThatFits(proposal)
        ReloPerformance.enabled = true; ReloPerformance.reset()
        defer { ReloPerformance.enabled = false; controller.detach(); session.close() }
        for _ in 0..<20 { XCTAssertEqual(root.sizeThatFits(proposal), initial); try session.updateData(session.data) }
        XCTAssertNil(ReloPerformance.counters["layout.measure"])
        XCTAssertNil(ReloPerformance.counters["layout.invalidate"])
        XCTAssertNil(ReloPerformance.counters["renderer.node"])
        XCTAssertEqual(ReloPerformance.counters["layout.hit"], 20)
        let narrow = root.sizeThatFits(CGSize(width: 180, height: CGFloat.greatestFiniteMagnitude))
        XCTAssertEqual(narrow.width, 180, accuracy: 0.5)
        XCTAssertGreaterThan(ReloPerformance.counters["layout.measure"] ?? 0, 0)
    }

    @MainActor func testLocalEditKeepsUnrelatedCardUnstyledAndUnmeasured() throws {
        let session = try ReloRuntime().session(document: RemoteDocument(source: #"<Column state="{value:'a'}"><TextField label="Name" model="value"/><Column><Text text="Unrelated card"/><Text text="Its description"/></Column></Column>"#))
        let controller = RemoteViewController(session: session); controller.loadViewIfNeeded(); controller.view.frame = CGRect(x: 0, y: 0, width: 390, height: 844); controller.view.layoutIfNeeded()
        ReloPerformance.enabled = true; ReloPerformance.reset()
        defer { ReloPerformance.enabled = false; controller.detach(); session.close() }
        session.input(id: session.graph.children[0].id, value: .string("changed"))
        controller.view.layoutIfNeeded()
        XCTAssertEqual(ReloPerformance.counters["renderer.node"], 2)
        XCTAssertEqual(ReloPerformance.counters["renderer.skip"], 1)
        XCTAssertLessThanOrEqual(ReloPerformance.counters["renderer.style"] ?? 0, 1)
    }

    @MainActor func testKeyedListReconfiguresOnlyChangedRowAndRetainsEditsOnReorder() async throws {
        let source = #"<List bind-items="data.rows"><Item name="row" key="row.id"><Column state="{value:row.title}"><TextField model="value" bind-label="row.id"/></Column></Item></List>"#
        let a: JSONValue = .object(["id": .string("a"), "title": .string("A")]), b: JSONValue = .object(["id": .string("b"), "title": .string("B")])
        let session = try ReloRuntime().session(document: RemoteDocument(source: source, data: ["rows": .array([a, b])]))
        let controller = RemoteViewController(session: session)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844)); window.rootViewController = controller; window.makeKeyAndVisible()
        controller.view.layoutIfNeeded(); try await Task.sleep(for: .milliseconds(30)); controller.view.layoutIfNeeded()
        func views(_ root: UIView) -> [UIView] { [root] + root.subviews.flatMap(views) }
        let field = try XCTUnwrap(views(controller.view).compactMap { $0 as? UITextField }.first { $0.accessibilityLabel == "a" })
        let node = session.graph.children[0].children[0]
        ReloPerformance.enabled = true; ReloPerformance.reset()
        defer { ReloPerformance.enabled = false; controller.detach(); session.close(); window.isHidden = true }
        session.input(id: node.id, value: .string("edited"))
        try await Task.sleep(for: .milliseconds(30)); controller.view.layoutIfNeeded()
        XCTAssertEqual(ReloPerformance.counters["list.reconfigure"], 1)
        XCTAssertTrue(views(controller.view).contains { $0 === field }); XCTAssertEqual(field.text, "edited")
        try session.updateData(["rows": .array([b, a])])
        try await Task.sleep(for: .milliseconds(30)); controller.view.layoutIfNeeded()
        XCTAssertEqual(session.graph.children[1].children[0].props["value"], .string("edited"))
        ReloPerformance.reset(); try session.updateData(session.data)
        XCTAssertNil(ReloPerformance.counters["list.diff"])
    }

    @MainActor func testDirectionChangeInvalidatesLogicalPaddingInsideRetainedSubtree() throws {
        let session = try ReloRuntime().session(document: RemoteDocument(source: #"<Direction bind-value="data.direction"><Column class="ps-4 pe-1"><Text text="Padding"/></Column></Direction>"#, data: ["direction": .string("ltr")]))
        let controller = RemoteViewController(session: session); controller.loadViewIfNeeded(); controller.view.frame = CGRect(x: 0, y: 0, width: 390, height: 844); controller.view.layoutIfNeeded()
        func views(_ root: UIView) -> [UIView] { [root] + root.subviews.flatMap(views) }
        let label = try XCTUnwrap(views(controller.view).compactMap { $0 as? UILabel }.first)
        let before = label.convert(label.bounds, to: controller.view)
        try session.updateData(["direction": .string("rtl")]); controller.view.layoutIfNeeded()
        let after = label.convert(label.bounds, to: controller.view)
        XCTAssertEqual(before.minX, 16, accuracy: 1); XCTAssertEqual(after.minX, 4, accuracy: 1)
        controller.detach(); session.close()
    }

    @MainActor func testScrollbarValuePaintDoesNotInvalidateAncestorMeasurement() throws {
        let session = try ReloRuntime().session(document: RemoteDocument(source: #"<Column><Scrollbar bind-value="data.value" thumbFraction="0.4"/></Column>"#, data: ["value": .number(0)]))
        let controller = RemoteViewController(session: session); controller.loadViewIfNeeded(); controller.view.frame = CGRect(x: 0, y: 0, width: 390, height: 844); controller.view.layoutIfNeeded()
        ReloPerformance.enabled = true; ReloPerformance.reset()
        defer { ReloPerformance.enabled = false; controller.detach(); session.close() }
        try session.updateData(["value": .number(0.5)])
        XCTAssertNil(ReloPerformance.counters["layout.invalidate"])
        XCTAssertEqual(session.graph.children[0].props["value"], .number(0.5))
    }

    @MainActor func testScopedFontTokenChangeInvalidatesRetainedTextMeasurements() throws {
        let source = #"<Theme bind-tokens="data.theme"><Column><Text text="A wrapping description for this card."/></Column></Theme>"#
        let session = try ReloRuntime().session(document: RemoteDocument(source: source, data: ["theme": .object(["fonts": .object(["body": .number(12)])])]))
        let controller = RemoteViewController(session: session, sizing: .content); controller.loadViewIfNeeded(); controller.view.frame = CGRect(x: 0, y: 0, width: 200, height: 844); controller.view.layoutIfNeeded()
        let before = controller.view.intrinsicContentSize.height
        try session.updateData(["theme": .object(["fonts": .object(["body": .number(30)])])]); controller.view.layoutIfNeeded()
        XCTAssertGreaterThan(controller.view.intrinsicContentSize.height, before)
        controller.detach(); session.close()
    }

    @MainActor func testDetachedListAndPendingPopupFocusReleaseTheirViewTree() async throws {
        let source = #"<Column><List bind-items="[{id:'a'}]"><Item name="row" key="row.id"><Text bind-text="row.id"/></Item></List><Popup value="true" label="Dialog"><TextField value="draft" label="Draft"/></Popup></Column>"#
        let session = try ReloRuntime().session(document: RemoteDocument(source: source))
        var controller: RemoteViewController? = RemoteViewController(session: session)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844)); window.rootViewController = controller; window.makeKeyAndVisible(); controller?.view.layoutIfNeeded()
        weak var oldView = controller?.view
        controller?.detach(); session.close(); window.rootViewController = nil; window.isHidden = true; controller = nil
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertNil(oldView)
    }

    func testCanceledSemaphoreWaiterDoesNotConsumeNextPermit() async throws {
        let semaphore = AsyncSemaphore(value: 1)
        try await semaphore.acquire()
        let canceled = Task { try await semaphore.acquire(); semaphore.release() }
        await Task.yield(); canceled.cancel()
        do { try await canceled.value; XCTFail("Expected cancellation") } catch is CancellationError {}
        semaphore.release()
        try await semaphore.acquire(); semaphore.release()
    }

    func testImageTargetBucketsRoundUpAndCap() {
        XCTAssertEqual(ImageTarget.pixels(CGSize(width: 101, height: 160), scale: 2), 320)
        XCTAssertEqual(ImageTarget.pixels(CGSize(width: 102, height: 159), scale: 2), 320)
        XCTAssertEqual(ImageTarget.pixels(CGSize(width: 10_000, height: 10_000), scale: 3), 2048)
        XCTAssertEqual(ImageTarget.pixels(CGSize(width: CGFloat.greatestFiniteMagnitude, height: 1), scale: 1), 2048)
    }

    func testSharedImageRequestSurvivesOneSubscribersCancellation() async throws {
        let requests = ImageRequests(), started = expectation(description: "download started")
        let gate = AsyncSemaphore(value: 0)
        let image = UIImage()
        let first = Task { try await requests.image(key: "shared") { started.fulfill(); try await gate.acquire(); return image } }
        await fulfillment(of: [started], timeout: 2)
        let second = Task { try await requests.image(key: "shared") { XCTFail("Duplicate download"); return image } }
        // Ensure the second subscription is registered before removing the first.
        for _ in 0..<30 { await Task.yield() }
        first.cancel()
        do { _ = try await first.value; XCTFail("Expected cancellation") } catch is CancellationError {}
        gate.release(); let result = try await second.value
        XCTAssertTrue(result === image)
    }
}
#endif
