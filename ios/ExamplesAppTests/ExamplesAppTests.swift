import XCTest
import ReloCore
@testable import ExamplesApp

final class ExamplesAppTests: XCTestCase {
    func testCatalogAndETagReuse() async throws {
        let repository = DemoRepository(sessionID: "ios-catalog-\(UUID().uuidString)")
        let first = try await repository.get("/examples"), second = try await repository.get("/examples")
        XCTAssertEqual(first, second); XCTAssertEqual(first.object?["examples"]?.array?.count, 8)
    }

    @MainActor func testAllEightUnmodifiedEnvelopesCreateSessions() async throws {
        let repository = DemoRepository(sessionID: "ios-mount-\(UUID().uuidString)")
        let screens = ["settings", "map", "social-feed", "ecommerce", "travel-hotels", "ai-chat", "shared-explore", "shared-hotel-details"]
        for screen in screens {
            let owner = FeatureViewController(screen: screen, title: screen, repository: repository)
            let model = FeatureModel(screen: screen, repository: repository)
            let session = try await model.load(owner: owner)
            XCTAssertFalse(session.graph.id.isEmpty, "\(screen) did not produce a graph")
            model.close()
        }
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
