import XCTest
import ReloUI
@testable import ExamplesApp

@MainActor final class AssistantTests: XCTestCase {
    override func setUpWithError() throws {
        guard ProcessInfo.processInfo.environment["RELO_CHAT_TESTS"] == "1" else { throw XCTSkip("Run scripts/ios chat-test") }
    }
    private func makeModel(_ identity: String) -> AssistantModel {
        AssistantModel(repository: DemoRepository(baseURL: URL(string: "http://127.0.0.1:8091")!, sessionID: identity), identity: identity)
    }
    private func nodes(_ node: RenderNode) -> [RenderNode] { node.shown ? [node] + node.children.flatMap(nodes) : [] }
    private func texts(_ session: RemoteSession) -> [String] { nodes(session.graph).compactMap { $0.props["text"]?.string } }
    private func control(_ label: String, _ session: RemoteSession) throws -> RenderNode {
        try XCTUnwrap(nodes(session.graph).first { $0.props["label"]?.string == label || $0.props["title"]?.string == label })
    }
    private func waitFor(_ predicate: () -> Bool) async throws {
        for _ in 0..<100 {
            if predicate() { return }
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTFail("Timed out waiting for the interaction result")
    }

    func testShoppingActionsCheckoutAndReopeningUsePersistedCardState() async throws {
        let identity = "ios-chat-shop-" + UUID().uuidString
        let model = makeModel(identity)
        try await model.load(fixture: "shopping")
        let chat = try XCTUnwrap(model.conversationID)
        let message = try XCTUnwrap(model.messages.last)
        let session = try model.cardSession(for: message)
        var errors: [String] = []; session.onError = { errors.append($0.message) }
        session.dispatch(id: try control("Charcoal", session).id, event: "press")
        try await waitFor { self.texts(session).contains("Selected: Charcoal") }
        session.dispatch(id: try control("Add to cart", session).id, event: "press")
        try await waitFor { self.texts(session).contains("Cart total: $48.00") }
        session.input(id: try control("Confirm simulated checkout", session).id, value: .bool(true))
        session.dispatch(id: try control("Complete demo checkout", session).id, event: "press")
        try await waitFor { self.texts(session).contains("Demo order confirmed. No payment was taken.") }
        // Wait for the final explicit save, not just the local text change.
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual([], errors)
        let originalSource = message["document"]?.object?["source"]
        model.close()
        let reopened = makeModel(identity)
        try await reopened.load(conversationID: chat)
        let restored = try XCTUnwrap(reopened.messages.last)
        XCTAssertEqual(originalSource, restored["document"]?.object?["source"])
        let next = try reopened.cardSession(for: restored)
        XCTAssertTrue(texts(next).contains("Selected: Charcoal"))
        XCTAssertTrue(texts(next).contains("Demo order confirmed. No payment was taken."))
        reopened.close()
    }

    func testMiniAppAddsChecksRemovesAndRetainsSessionWhileSwitchingChats() async throws {
        let identity = "ios-chat-list-" + UUID().uuidString
        let model = makeModel(identity)
        try await model.load(fixture: "shopping-list")
        let chat = try XCTUnwrap(model.conversationID)
        let session = try model.cardSession(for: XCTUnwrap(model.messages.last))
        session.input(id: try control("New item", session).id, value: .string("Tea"))
        session.dispatch(id: try control("Add item", session).id, event: "press")
        try await waitFor { self.texts(session).contains("Tea") }
        session.input(id: try control("Milk", session).id, value: .bool(true))
        try await waitFor { self.texts(session).contains("1 of 5 completed") }
        session.dispatch(id: try control("Remove Eggs", session).id, event: "press")
        try await waitFor { !self.texts(session).contains("Eggs") }
        try await model.newChat()
        try await model.open(chat)
        XCTAssertTrue(session === (try model.cardSession(for: XCTUnwrap(model.messages.last))))
        XCTAssertTrue(texts(session).contains("Tea"))
        model.close()
        let restored = makeModel(identity)
        try await restored.load(conversationID: chat)
        let next = try restored.cardSession(for: XCTUnwrap(restored.messages.last))
        XCTAssertTrue(texts(next).contains("Tea")); XCTAssertFalse(texts(next).contains("Eggs"))
        XCTAssertTrue(texts(next).contains("1 of 4 completed"))
        restored.close()
    }

    func testMapSelectionAndCardLayoutsAtNarrowAndWideWidths() async throws {
        let identity = "ios-chat-maps-" + UUID().uuidString
        let model = makeModel(identity)
        try await model.load(fixture: "restaurants")
        let chat = try XCTUnwrap(model.conversationID)
        let session = try model.cardSession(for: XCTUnwrap(model.messages.last))
        let controller = RemoteViewController(session: session, sizing: .content)
        controller.loadViewIfNeeded()
        for width in [320.0, 402.0, 768.0] {
            controller.view.frame = CGRect(x: 0, y: 0, width: width, height: 1600)
            controller.view.layoutIfNeeded()
            XCTAssertGreaterThan(controller.view.intrinsicContentSize.height, 300)
            func views(_ view: UIView) -> [UIView] { [view] + view.subviews.flatMap(views) }
            let map = try XCTUnwrap(views(controller.view).first { $0.accessibilityIdentifier == "assistant-map" })
            XCTAssertEqual(map.bounds.height, 224, accuracy: 1)
            XCTAssertLessThan(map.bounds.width, width)
        }
        session.dispatch(id: try control("Explore demo places",session).id, event: "select", payload: .object(["id": .string("cedar")]))
        try await waitFor { self.texts(session).contains("Demo · Japanese bowls and small plates · $$") }
        try await Task.sleep(for: .milliseconds(200))
        controller.detach(); model.close()
        let reopened = makeModel(identity); try await reopened.load(conversationID: chat)
        XCTAssertEqual(.string("cedar"), reopened.messages.last?["document"]?.object?["data"]?.object?["app"]?.object?["selectedId"])
        reopened.close()
    }
}
