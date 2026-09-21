import XCTest

@MainActor final class ExamplesAppUITests: XCTestCase {
    func testGalleryShowsAllExamples() {
        let app = XCUIApplication(); app.launch()
        XCTAssertTrue(app.navigationBars["ReloUI examples"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.cells["example-settings"].waitForExistence(timeout: 8))
    }

    func testEveryServerDocumentMounts() {
        let app = XCUIApplication(); app.launch()
        let ids = ["settings", "map", "social-feed", "ecommerce", "travel-hotels", "ai-chat", "shared-explore", "shared-hotel-details"]
        let sentinels = ["settings":"Save", "map":"Recenter", "social-feed":"Good company", "ecommerce":"Add to cart", "travel-hotels":"Search hotels", "ai-chat":"Send", "shared-explore":"Your next trip", "shared-hotel-details":"Recenter"]
        for id in ids {
            let cell = app.cells["example-\(id)"]; for _ in 0..<4 { if cell.isHittable { break }; app.tables.firstMatch.swipeUp() }
            XCTAssertTrue(cell.waitForExistence(timeout: 5), "Missing gallery row \(id)"); cell.tap()
            XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Unable to load'")).firstMatch.waitForExistence(timeout: 2), "\(id) did not mount")
            let rendered = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", sentinels[id]!)).firstMatch
            XCTAssertTrue(rendered.waitForExistence(timeout: 5), "\(id) rendered no expected content")
            app.navigationBars.buttons.element(boundBy: 0).tap()
        }
    }

    func testComponentSlotsAndMapOverlayMatchNativeSemantics() {
        let shop = XCUIApplication()
        shop.launchArguments = ["--screen", "ecommerce", "--session-id", "ios-ui-shop-\(UUID().uuidString)"]
        shop.launch()
        XCTAssertTrue(shop.buttons["Oat"].waitForExistence(timeout: 8))
        XCTAssertTrue(shop.buttons["Ocean"].exists)
        XCTAssertTrue(shop.buttons["2"].exists)
        shop.terminate()

        let hotel = XCUIApplication()
        hotel.launchArguments = ["--screen", "shared-hotel-details", "--session-id", "ios-ui-map-\(UUID().uuidString)"]
        hotel.launch()
        let map = hotel.otherElements.matching(NSPredicate(format: "label BEGINSWITH 'Demo map'")).firstMatch
        XCTAssertTrue(map.waitForExistence(timeout: 8))
        let recenter = hotel.buttons["Recenter"]
        XCTAssertTrue(recenter.waitForExistence(timeout: 3))
        XCTAssertLessThan(recenter.frame.height, 100)
        XCTAssertLessThan(recenter.frame.width, 240)
        XCTAssertTrue(recenter.isHittable)
    }
}
