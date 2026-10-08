import XCTest
import ReloCore
import ReloUIKit
@testable import ExamplesApp

final class ExamplesAppTests: XCTestCase {
    func testCatalogAndETagReuse() async throws {
        let repository = DemoRepository(sessionID: "ios-catalog-\(UUID().uuidString)")
        let first = try await repository.get("/examples"), second = try await repository.get("/examples")
        XCTAssertEqual(first, second); XCTAssertEqual(first.object?["examples"]?.array?.count, 15)
    }

    @MainActor func testAllUnmodifiedEnvelopesCreateSessions() async throws {
        let repository = DemoRepository(sessionID: "ios-mount-\(UUID().uuidString)")
        let screens = ["settings", "map", "social-feed", "ecommerce", "travel-hotels", "ai-chat", "shared-explore", "shared-hotel-details", "airbnb-explore", "airbnb-stay", "airbnb-activity", "airbnb-saved", "steam-home", "steam-game", "components-controls"]
        for screen in screens {
            let owner = FeatureViewController(screen: screen, title: screen, repository: repository)
            let model = FeatureModel(screen: screen, repository: repository)
            let session = try await model.load(owner: owner)
            XCTAssertFalse(session.graph.id.isEmpty, "\(screen) did not produce a graph")
            if screen == "steam-game" {
                func descendants(_ node: RenderNode) -> [RenderNode] { [node] + node.children.flatMap(descendants) }
                XCTAssertTrue(descendants(session.graph).contains { $0.type == "Text" && $0.props["text"] == .string("1 / 3") })
            }
            model.close()
        }
    }

    @MainActor func testAirbnbComposedControlsRenderAbovePhotos() async throws {
        let repository = DemoRepository(sessionID: "ios-airbnb-chrome-\(UUID().uuidString)")
        let model = FeatureModel(screen: "airbnb-explore", repository: repository)
        let session = try await model.load(owner: FeatureViewController(screen: "airbnb-explore", title: "Explore", repository: repository))
        let controller = RemoteViewController(session: session, sizing: .viewport)
        controller.loadViewIfNeeded()
        controller.view.frame = CGRect(x: 0, y: 0, width: 402, height: 874)
        controller.view.layoutIfNeeded()
        func descendants(_ view: UIView) -> [UIView] { [view] + view.subviews.flatMap(descendants) }
        let views = descendants(controller.view)
        let search = try XCTUnwrap(views.first { $0.isAccessibilityElement && $0.accessibilityLabel == "Start your search" })
        let save = try XCTUnwrap(views.first { $0.isAccessibilityElement && $0.accessibilityLabel?.hasPrefix("Save ") == true })
        XCTAssertEqual(search.backgroundColor, .white)
        XCTAssertEqual(save.backgroundColor, .white)
        XCTAssertGreaterThan(search.frame.width, 300)
        XCTAssertGreaterThanOrEqual(save.frame.width, 48)
        XCTAssertEqual(search.layer.cornerRadius, search.frame.height / 2)
        XCTAssertEqual(save.layer.cornerRadius, save.frame.height / 2)
        XCTAssertTrue(save.superview?.superview?.subviews.last === save.superview)
        model.close()
    }

    func testTransportAndBackendEffectsAreSessionScoped() async throws {
        let repository = DemoRepository(sessionID: "ios-effects-\(UUID().uuidString)")
        let saved = try await repository.post("/api/settings.save", .object(["name": .string("  River Guest "), "notifications": .bool(false)]))
        XCTAssertEqual(saved.object?["name"], .string("River Guest"))
        let liked = try await repository.post("/api/feed.like", .object(["id": .string("post-1"), "liked": .bool(true)]))
        XCTAssertEqual(liked.object?["liked"], .bool(true))
        let favorite = try await repository.post("/api/favorites.save", .object(["id": .string("riverside"), "saved": .bool(true)]))
        XCTAssertEqual(favorite.object?["saved"], .bool(true))
        let state = try await repository.get("/api/host-state")
        XCTAssertEqual(state.object?["favorites"]?.object?["riverside"]?["saved"], .bool(true))
        let isolated = DemoRepository(sessionID: "ios-isolated-\(UUID().uuidString)")
        let other = try await isolated.get("/api/host-state")
        XCTAssertNotEqual(other.object?["favorites"]?.object?["riverside"]?["saved"], .bool(true))
    }

    func testCartSearchImagesAndChatLifecycle() async throws {
        let repository = DemoRepository(sessionID: "ios-workflow-\(UUID().uuidString)")

        let cart = try await repository.post("/api/cart.add", .object([
            "productId": .string("mug-1"), "variantId": .string("mug-oat"), "quantity": .number(2),
        ]))
        XCTAssertTrue(cart.object?["message"]?.string?.contains("2") == true)
        let hostState = try await repository.get("/api/host-state")
        XCTAssertEqual(hostState.object?["cart"]?.array?.count, 1)

        let trip: JSONValue = .object(["start": .string("2026-10-16"), "end": .string("2026-10-19"), "guests": .number(2)])
        let search = try await repository.post("/api/hotels.search", .object([
            "destination": .string("Lisbon"), "breakfast": .bool(true), "trip": trip,
        ]))
        XCTAssertFalse(search.object?["hotels"]?.array?.isEmpty ?? true)
        let empty = try await repository.post("/api/hotels.search", .object([
            "destination": .string("Atlantis"), "breakfast": .bool(false), "trip": trip,
        ]))
        XCTAssertEqual(empty.object?["hotels"]?.array?.count, 0)

        let image = try await repository.getData("/images/mug.png")
        XCTAssertEqual(Array(image.prefix(8)), [137, 80, 78, 71, 13, 10, 26, 10])

        let initial = try await repository.get("/ui/ai-chat")
        let conversationID = try XCTUnwrap(initial.object?["data"]?.object?["conversationId"]?.string)
        let accepted = try await repository.post("/api/chat.send", .object([
            "conversationId": .string(conversationID), "text": .string("Plan a Lisbon afternoon"),
        ]))
        XCTAssertEqual(accepted.object?["data"]?.object?["responding"], .bool(true))
        do {
            _ = try await repository.post("/api/chat.send", .object([
                "conversationId": .string(conversationID), "text": .string("Duplicate"),
            ]))
            XCTFail("A duplicate send while responding must be rejected")
        } catch let error as ReloError {
            XCTAssertEqual(error.code, "invalidArguments")
        }

        var sawPartial = false, completed: JSONValue?
        for _ in 0..<60 {
            try await Task.sleep(for: .milliseconds(150))
            let snapshot = try await repository.get("/api/chat-state")
            let data = snapshot.object ?? [:]
            let messages = data["messages"]?.array ?? []
            let text = messages.last?.object?["blocks"]?.array?.first?.object?["text"]?.string ?? ""
            if data["responding"] == .bool(true), !text.isEmpty { sawPartial = true }
            if data["responding"] == .bool(false) { completed = snapshot; break }
        }
        XCTAssertTrue(sawPartial)
        XCTAssertNotNil(completed)

        do {
            _ = try await repository.post("/api/settings.save", .object(["name": .string("   "), "notifications": .bool(true)]))
            XCTFail("An empty normalized name must be rejected")
        } catch let error as ReloError {
            XCTAssertEqual(error.code, "invalidArguments")
        }
    }
}
