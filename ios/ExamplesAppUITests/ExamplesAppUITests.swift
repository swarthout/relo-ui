import XCTest

@MainActor final class ExamplesAppUITests: XCTestCase {
    func testComponentsControlsEditAndPresent() {
        let app = XCUIApplication(); app.launchArguments = ["--screen", "components-controls"]; app.launch()
        XCTAssertTrue(app.staticTexts["Create an account"].waitForExistence(timeout: 8))
        let input = app.textFields["Name"]; XCTAssertTrue(input.exists); input.tap(); input.typeText("Ada\n")
        let proceed = app.buttons["Continue"]; XCTAssertTrue(proceed.waitForExistence(timeout: 3)); proceed.tap()
        XCTAssertTrue(app.staticTexts["Welcome"].waitForExistence(timeout: 3))
        XCTAssertEqual(app.textFields["Name in dialog"].value as? String, "Ada")
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "Relo components dialog"; shot.lifetime = .keepAlways; add(shot)
        app.buttons["Done"].tap(); XCTAssertFalse(app.staticTexts["Welcome"].exists)
    }

    func testGalleryShowsAllExamples() {
        let app = XCUIApplication(); app.launch()
        XCTAssertTrue(app.navigationBars["ReloUI examples"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.cells["example-settings"].waitForExistence(timeout: 8))
    }

    func testEveryServerDocumentMounts() {
        let ids = ["settings", "map", "social-feed", "ecommerce", "travel-hotels", "ai-chat", "shared-explore", "shared-hotel-details", "airbnb-explore", "airbnb-stay", "airbnb-activity", "airbnb-saved", "steam-home", "steam-game"]
        let sentinels = ["settings":"Save", "map":"Recenter", "social-feed":"Good company", "ecommerce":"Add to cart", "travel-hotels":"Search hotels", "ai-chat":"Send", "shared-explore":"Your next trip", "shared-hotel-details":"Recenter", "airbnb-explore":"Your next trip", "airbnb-stay":"Granlibakken Tahoe", "airbnb-activity":"Top of the Rock tickets", "airbnb-saved":"Wishlists", "steam-home":"Featured Deep Discounts", "steam-game":"Forza Horizon 6"]
        for id in ids {
            let app = XCUIApplication()
            app.launchArguments = ["--screen", id]
            app.launch()
            XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Unable to load'")).firstMatch.waitForExistence(timeout: 2), "\(id) did not mount")
            let rendered = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", sentinels[id]!)).firstMatch
            XCTAssertTrue(rendered.waitForExistence(timeout: 5), "\(id) rendered no expected content")
            app.terminate()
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

    func testAirbnbPhotoPagingAndBookingControls() {
        let app = XCUIApplication()
        app.launchArguments = ["--screen", "airbnb-stay", "--session-id", "ios-airbnb-\(UUID().uuidString)"]
        app.launch()
        let firstPage = app.staticTexts["1 / 4"]
        XCTAssertTrue(firstPage.waitForExistence(timeout: 8))
        let hero = app.images["Pool"]
        XCTAssertTrue(hero.exists)
        hero.swipeLeft()
        XCTAssertTrue(app.staticTexts["2 / 4"].waitForExistence(timeout: 3))
        let booking = app.buttons["Choose room"]
        XCTAssertTrue(booking.exists)
        XCTAssertTrue(booking.isHittable, "Booking action must remain tappable above the scroll view: \(booking.frame)")
        XCTAssertLessThan(booking.frame.maxX, app.frame.maxX, "Booking action must fit the visible footer: \(booking.frame)")
    }

    func testAirbnbWishlistPersistsThroughBackendNavigation() {
        let app = XCUIApplication()
        app.launchArguments = ["--screen", "airbnb-explore", "--session-id", "ios-airbnb-save-\(UUID().uuidString)"]
        app.launch()
        let save = app.buttons["Save Step onto Edge sky deck"]
        XCTAssertTrue(save.waitForExistence(timeout: 8))
        save.tap()
        XCTAssertTrue(app.buttons["Remove Step onto Edge sky deck from wishlists"].waitForExistence(timeout: 5))
        app.buttons["Wishlists"].tap()
        XCTAssertTrue(app.staticTexts["Saved experiences"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["Step onto Edge sky deck"].waitForExistence(timeout: 5))
    }

    func testAirbnbExploreOpensActivityAndStay() {
        let app = XCUIApplication()
        app.launchArguments = ["--screen", "airbnb-explore"]
        app.launch()
        app.buttons["Experiences"].tap()
        XCTAssertTrue(app.staticTexts["Top of the Rock tickets"].waitForExistence(timeout: 5))
        app.navigationBars.buttons.element(boundBy: 0).tap()
        let stay = app.buttons["Granlibakken Tahoe"]
        XCTAssertTrue(stay.waitForExistence(timeout: 5))
        stay.tap()
        XCTAssertTrue(app.staticTexts["Granlibakken Tahoe"].waitForExistence(timeout: 5))
    }

    func testSteamStoreOpensGameAndMediaCanBeBrowsed() {
        let app = XCUIApplication()
        app.launchArguments = ["--screen", "steam-home", "--session-id", "ios-steam-\(UUID().uuidString)"]
        app.launch()
        let card = app.buttons["Forza Horizon 6"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 8))
        card.tap()
        XCTAssertTrue(app.staticTexts["Forza Horizon 6"].waitForExistence(timeout: 5))
        let hero = app.images["Game screenshot cover"]
        XCTAssertTrue(hero.waitForExistence(timeout: 5))
        hero.swipeLeft()
        let afterSwipe = XCTAttachment(screenshot: app.screenshot()); afterSwipe.name = "Steam media after swipe"; afterSwipe.lifetime = .keepAlways; add(afterSwipe)
        XCTAssertTrue(app.staticTexts["2 / 3"].waitForExistence(timeout: 3))
        app.buttons["Screenshot landscape"].tap()
        let afterThumb = XCTAttachment(screenshot: app.screenshot()); afterThumb.name = "Steam media after thumbnail"; afterThumb.lifetime = .keepAlways; add(afterThumb)
        XCTAssertTrue(app.staticTexts["3 / 3"].waitForExistence(timeout: 3))
        let wishlist = app.buttons["Add to your wishlist"]
        XCTAssertTrue(wishlist.waitForExistence(timeout: 5))
        wishlist.tap()
        XCTAssertTrue(app.buttons["On your wishlist ✓"].waitForExistence(timeout: 4))
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Steam game wishlist and purchase"
        screenshot.lifetime = .keepAlways
        add(screenshot)
        app.buttons["Back"].tap()
        XCTAssertTrue(app.buttons["Forza Horizon 6"].firstMatch.waitForExistence(timeout: 5))
    }
}
