import XCTest

final class AssistantUITests: XCTestCase {
    override func setUpWithError() throws {
        guard ProcessInfo.processInfo.environment["RELO_CHAT_TESTS"] == "1" else { throw XCTSkip("Run scripts/ios chat-test") }
    }
    private func launch(_ fixture: String, identity: String = UUID().uuidString, dark: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["--screen", "ai-chat", "--backend-url", "http://127.0.0.1:8091", "--session-id", "ui-chat-" + identity, "--chat-fixture", fixture]
        if dark { app.launchArguments += ["--appearance", "dark"] }
        app.launch()
        XCTAssertTrue(app.buttons["Send"].waitForExistence(timeout: 10))
        return app
    }
    private func reveal(_ element: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<10 {
            if element.exists && element.isHittable { return }
            app.scrollViews["assistant-transcript"].swipeUp()
        }
    }
    private func capture(_ app: XCUIApplication, _ name: String) {
        let image = XCTAttachment(screenshot: app.screenshot()); image.name = name; image.lifetime = .keepAlways; add(image)
    }

    func testShoppingVariantCartAndSimulatedCheckout() {
        let app = launch("shopping")
        capture(app,"Chat Shopping")
        let charcoal = app.buttons["Charcoal"]; reveal(charcoal,in:app); charcoal.tap()
        XCTAssertTrue(app.staticTexts["Selected: Charcoal"].waitForExistence(timeout: 3))
        let add = app.buttons["Add to cart"]; reveal(add,in:app); add.tap()
        XCTAssertTrue(app.staticTexts["Cart total: $48.00"].waitForExistence(timeout: 5))
        let confirm = app.descendants(matching:.any).matching(NSPredicate(format:"label == %@","Confirm simulated checkout")).firstMatch
        reveal(confirm,in:app); confirm.tap()
        let checkout = app.buttons["Complete demo checkout"]; reveal(checkout,in:app); checkout.tap()
        XCTAssertTrue(app.staticTexts["Demo order confirmed. No payment was taken."].waitForExistence(timeout: 5))
        capture(app,"Chat Checkout")
    }

    func testShoppingListEditsAndChatHistory() {
        let app = launch("shopping-list")
        let milk = app.descendants(matching:.any).matching(NSPredicate(format:"label == %@","Milk")).firstMatch
        reveal(milk,in:app); milk.tap()
        XCTAssertTrue(app.staticTexts["1 of 4 completed"].waitForExistence(timeout: 5))
        let field = app.textFields["New item"]; reveal(field,in:app); field.tap(); field.typeText("Tea\n")
        let add = app.buttons["Add item"]; reveal(add,in:app); add.tap()
        XCTAssertTrue(app.staticTexts["Tea"].waitForExistence(timeout: 5))
        capture(app,"Chat Shopping List")
        app.buttons["New chat"].tap()
        XCTAssertTrue(app.staticTexts["What can we make together?"].waitForExistence(timeout: 5))
        app.buttons["Chats"].tap()
        let history = app.cells.containing(.staticText,identifier:"Build an interactive shopping-list example.").firstMatch
        XCTAssertTrue(history.waitForExistence(timeout: 5)); history.tap()
        XCTAssertTrue(app.staticTexts["Tea"].waitForExistence(timeout: 5))
    }

    func testRestaurantAndTravelMapSelectionWithDarkTravelAppearance() {
        for fixture in ["restaurants","travel"] {
            let app = launch(fixture, dark: fixture == "travel")
            let map = app.otherElements["assistant-map"]
            reveal(map,in:app)
            XCTAssertTrue(map.waitForExistence(timeout: 8))
            let button = app.buttons[fixture == "restaurants" ? "Explore Cedar & Rice" : "Explore Riverside Rooms"]
            reveal(button,in:app); button.tap()
            let detail = fixture == "restaurants" ? "Demo · Japanese bowls and small plates · $$" : "Demo · Riverside guesthouse · $96/night"
            XCTAssertTrue(app.staticTexts[detail].waitForExistence(timeout: 5))
            capture(app,"Chat Map " + fixture)
            app.terminate()
        }
    }
}
