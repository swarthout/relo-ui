import XCTest

final class SmokeAppUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testSwiftUIHostsInteractiveUIKitContent() throws {
        let app = XCUIApplication()
        app.launch()

        XCTAssertTrue(app.staticTexts["smoke-title"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["UIKit count: 0"].exists)

        app.buttons["increment-button"].tap()

        XCTAssertTrue(app.staticTexts["UIKit count: 1"].waitForExistence(timeout: 2))
    }
}

