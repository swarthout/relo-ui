import XCTest

final class DocumentationDemoUITests: XCTestCase {
    @MainActor func testFieldtripCollectionAndItinerary() {
        let app = XCUIApplication()
        app.launchArguments = ["--screen", "components-fieldtrip", "--appearance", "light"]
        app.launch()
        XCTAssertTrue(app.buttons["Your itinerary"].waitForExistence(timeout: 10), app.debugDescription)
        capture(app, "Fieldtrip native discovery")
        let save = app.buttons["Save The Cove House"]
        reveal(save, in: app)
        save.tap()
        XCTAssertTrue(app.buttons["Unsave The Cove House"].waitForExistence(timeout: 3))
        let details = app.buttons["View The Cove House"].firstMatch
        details.tap()
        XCTAssertTrue(app.buttons["Add to itinerary"].waitForExistence(timeout: 3), app.debugDescription)
        reveal(app.buttons["Add to itinerary"], in: app)
        capture(app, "Fieldtrip native stay details")
        app.buttons["Add to itinerary"].tap()
        if app.alerts.firstMatch.waitForExistence(timeout: 2) {
            app.alerts.firstMatch.buttons.firstMatch.tap()
        }
        XCTAssertTrue(app.buttons["Added to itinerary"].waitForExistence(timeout: 3))
        capture(app, "Fieldtrip native itinerary choice")
        app.buttons["Keep exploring"].tap()
        let collection = app.buttons["Your collection"]
        for _ in 0..<6 { if collection.isHittable { break }; app.swipeDown() }
        collection.tap()
        XCTAssertTrue(app.staticTexts["Good places, kept close."].waitForExistence(timeout: 3))
        capture(app, "Fieldtrip native saved collection")
    }

    @MainActor func testSidequestBagAndSimulatedCheckout() {
        let app = XCUIApplication()
        app.launchArguments = ["--screen", "components-sidequest", "--appearance", "light"]
        app.launch()
        XCTAssertTrue(app.buttons["Enter this world"].waitForExistence(timeout: 10), app.debugDescription)
        capture(app, "Sidequest native discovery")
        app.buttons["Enter this world"].tap()
        XCTAssertTrue(app.buttons["Add to bag"].waitForExistence(timeout: 3), app.debugDescription)
        reveal(app.buttons["Add to bag"], in: app)
        app.buttons["Add to bag"].tap()
        XCTAssertTrue(app.buttons["Remove from bag"].waitForExistence(timeout: 3))
        app.buttons["View bag"].tap()
        let checkout = app.buttons["Complete demo checkout"]
        XCTAssertTrue(checkout.waitForExistence(timeout: 3))
        XCTAssertTrue(checkout.isEnabled)
        capture(app, "Sidequest native bag")
        checkout.tap()
        if app.alerts.firstMatch.waitForExistence(timeout: 2) {
            app.alerts.firstMatch.buttons.firstMatch.tap()
        }
        XCTAssertFalse(checkout.isEnabled)
        capture(app, "Sidequest native simulated checkout")
    }

    @MainActor private func reveal(_ element: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<7 { if element.isHittable { return }; app.swipeUp() }
        XCTAssertTrue(element.isHittable, app.debugDescription)
    }

    private func capture(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
