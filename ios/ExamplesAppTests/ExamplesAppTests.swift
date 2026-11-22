import XCTest
import ReloCore
import ReloUIKit
@testable import ExamplesApp

final class ExamplesAppTests: XCTestCase {
    @MainActor func testReferenceCardsAndTabContentsStayAlignedAtDifferentWidths() async throws {
        for slug in ["airbnb-explore", "steam-home"] {
            let repository = DemoRepository(sessionID: "ios-alignment-\(UUID().uuidString)")
            let owner = FeatureViewController(screen: slug, title: slug, repository: repository)
            let model = FeatureModel(screen: slug, repository: repository)
            let session = try await model.load(owner: owner)
            let controller = RemoteViewController(session: session, sizing: .viewport)
            controller.loadViewIfNeeded()
            func nodes(_ node: RenderNode) -> [RenderNode] { [node] + node.children.flatMap(nodes) }
            func views(_ view: UIView) -> [UIView] { [view] + view.subviews.flatMap(views) }
            func rect(_ node: RenderNode) throws -> CGRect {
                let view = try XCTUnwrap(views(controller.view).first { $0.accessibilityIdentifier == "relo:" + node.id })
                return view.convert(view.bounds, to: controller.view)
            }
            for width in [320.0, 402.0, 768.0] {
                controller.view.frame = CGRect(x: 0, y: 0, width: width, height: 874); controller.view.setNeedsLayout(); controller.view.layoutIfNeeded()
                let graph = nodes(session.graph)
                for tab in graph.filter({ $0.type == "Pressable" && $0.props["role"] == .string("tab") }) {
                    let tabRect = try rect(tab)
                    let icon = try XCTUnwrap(nodes(tab).first { $0.type == "Icon" })
                    let text = try XCTUnwrap(nodes(tab).first { $0.type == "Text" })
                    XCTAssertEqual(try rect(icon).midX, tabRect.midX, accuracy: 1, "\(slug), \(width): icon")
                    XCTAssertEqual(try rect(text).midX, tabRect.midX, accuracy: 1, "\(slug), \(width): label")
                }
                for card in graph.filter({ $0.type == "Overlay" && $0.classes.contains("w-46 h-64") }) {
                    let children = nodes(card)
                    let save = try XCTUnwrap(children.first { $0.type == "Pressable" && $0.props["label"]?.string?.hasPrefix("Save ") == true })
                    let image = try XCTUnwrap(children.first { $0.type == "Image" })
                    let imageRect = try rect(image), saveRect = try rect(save)
                    XCTAssertTrue(imageRect.contains(saveRect), "Heart must sit inside its photo: \(imageRect), \(saveRect)")
                    XCTAssertEqual(saveRect.minY, imageRect.minY + 8, accuracy: 1)
                    XCTAssertEqual(saveRect.maxX, imageRect.maxX - 8, accuracy: 1)
                    if let badge = children.first(where: { $0.type == "Row" && $0.classes.contains("bg-rc-photo-button") }) {
                        let badgeRect = try rect(badge)
                        XCTAssertTrue(imageRect.contains(badgeRect), "Badge must sit inside its photo: \(imageRect), \(badgeRect)")
                        XCTAssertEqual(badgeRect.minY, imageRect.minY + 8, accuracy: 1)
                    }
                    let heart = try XCTUnwrap(nodes(save).first { $0.type == "Icon" })
                    XCTAssertEqual(try rect(heart).midX, saveRect.midX, accuracy: 1)
                    XCTAssertEqual(try rect(heart).midY, saveRect.midY, accuracy: 1)
                }
            }
            controller.detach(); model.close()
        }
    }

    @MainActor func testComponentSearchSubmitsToServiceWithoutHostEvents() async throws {
        let repository = DemoRepository(sessionID: "ios-search-submit-\(UUID().uuidString)")
        let owner = FeatureViewController(screen: "airbnb-explore", title: "Explore", repository: repository)
        let model = FeatureModel(screen: "airbnb-explore", repository: repository)
        let session = try await model.load(owner: owner)
        var errors: [String] = [], events: [String] = []
        session.onError = { errors.append($0.message) }; session.onEvent = { name, _ in events.append(name) }
        func nodes(_ node: RenderNode) -> [RenderNode] { [node] + node.children.flatMap(nodes) }
        let open = try XCTUnwrap(nodes(session.graph).first { $0.type == "Pressable" && $0.props["label"] == .string("Start your search") })
        session.dispatch(id: open.id, event: "press"); try await Task.sleep(for: .milliseconds(100))
        let input = try XCTUnwrap(nodes(session.graph).first { $0.type == "TextField" && $0.props["label"] == .string("Where to?") })
        session.input(id: input.id, value: .string("Tahoe")); try await Task.sleep(for: .milliseconds(100))
        session.dispatch(id: input.id, event: "submit"); try await Task.sleep(for: .milliseconds(500))
        XCTAssertEqual(errors, []); XCTAssertEqual(events, [])
        XCTAssertTrue(nodes(session.graph).contains { $0.props["label"] == .string("View Granlibakken Tahoe") }, "\(errors)")
        model.close()
    }

    func testCatalogAndETagReuse() async throws {
        let repository = DemoRepository(sessionID: "ios-catalog-\(UUID().uuidString)")
        let first = try await repository.get("/examples"), second = try await repository.get("/examples")
        XCTAssertEqual(first, second); XCTAssertEqual(first.object?["examples"]?.array?.count, 17)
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
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, searchAlpha: CGFloat = 0
        search.backgroundColor?.resolvedColor(with: controller.traitCollection).getRed(&red, green: &green, blue: &blue, alpha: &searchAlpha)
        XCTAssertEqual(red, 1); XCTAssertEqual(green, 1); XCTAssertEqual(blue, 1); XCTAssertEqual(searchAlpha, 1)
        var alpha: CGFloat = 0
        save.backgroundColor?.resolvedColor(with: controller.traitCollection).getRed(nil, green: nil, blue: nil, alpha: &alpha)
        XCTAssertEqual(alpha, 179.0 / 255.0, accuracy: 0.01)
        XCTAssertEqual(save.alpha, 1, "Theme alpha belongs to the background, not its icon")
        XCTAssertGreaterThan(search.frame.width, 300)
        XCTAssertGreaterThanOrEqual(save.frame.width, 48)
        XCTAssertEqual(search.layer.cornerRadius, search.frame.height / 2)
        XCTAssertEqual(save.layer.cornerRadius, save.frame.height / 2)
        XCTAssertTrue(save.superview?.superview?.subviews.last === save.superview)
        model.close()
    }

    @MainActor func testGalleryAcceptsFullyTransparentThemePaint() async throws {
        let repository = DemoRepository(sessionID: "ios-transparent-gallery-\(UUID().uuidString)")
        let owner = FeatureViewController(screen: "airbnb-stay", title: "Stay", repository: repository)
        let model = FeatureModel(screen: "airbnb-stay", repository: repository)
        let session = try await model.load(owner: owner)
        func nodes(_ node: RenderNode) -> [RenderNode] { [node] + node.children.flatMap(nodes) }
        let clearNode = try XCTUnwrap(nodes(session.graph).first { $0.classes.contains("bg-rc-photo-tint") })
        let controller = RemoteViewController(session: session, sizing: .viewport)
        controller.loadViewIfNeeded(); controller.view.frame = CGRect(x: 0, y: 0, width: 402, height: 874); controller.view.layoutIfNeeded()
        func views(_ view: UIView) -> [UIView] { [view] + view.subviews.flatMap(views) }
        let clearLayer = try XCTUnwrap(views(controller.view).first { $0.accessibilityIdentifier == "relo:" + clearNode.id })
        var alpha: CGFloat = 1
        clearLayer.backgroundColor?.resolvedColor(with: controller.traitCollection).getRed(nil, green: nil, blue: nil, alpha: &alpha)
        XCTAssertEqual(alpha, 0); XCTAssertEqual(clearLayer.alpha, 1)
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
