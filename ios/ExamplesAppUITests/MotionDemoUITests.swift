import XCTest

final class MotionDemoUITests: XCTestCase {
    @MainActor func testLayoutSpacingAndStableTextResize() {
        let app=XCUIApplication()
        app.launchArguments=["--screen","animation-layout","--backend-url","http://127.0.0.1:1"]
        app.launch()
        XCTAssertTrue(app.buttons["Expand panel"].waitForExistence(timeout:5))
        app.buttons["Expand panel"].tap();app.buttons["Expand panel"].tap()
        for name in ["Change spacing","Resize tile"] {
            let button=app.buttons[name]
            for _ in 0..<7 {if button.isHittable {break};app.swipeUp()}
            XCTAssertTrue(button.isHittable,app.debugDescription)
            capture(app,"Layout \(name) initial")
            button.tap();capture(app,"Layout \(name) expanded")
            button.tap();button.tap()
            capture(app,"Layout \(name) retargeted")
            XCTAssertFalse(app.alerts.firstMatch.exists)
        }
    }
    private func capture(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name; attachment.lifetime = .keepAlways; add(attachment)
    }
    func testAllAnimationPagesWorkOffline() {
        let pages = [
            ("springs", "Retarget springs"), ("appearance", "Retarget appearance"),
            ("transforms", "Retarget transforms"), ("layout", "Expand panel"),
            ("presence", "Toggle retained"), ("components", "Retarget components"),
            ("timing", "Retarget timing")
        ]
        for (id, trigger) in pages {
            let app = XCUIApplication()
            app.launchArguments = ["--screen", "animation-" + id, "--backend-url", "http://127.0.0.1:1"]
            app.launch()
            let control = app.buttons[trigger]
            XCTAssertTrue(control.waitForExistence(timeout: 5), id)
            XCTAssertTrue(control.isHittable, id)
            capture(app, "Motion \(id) initial")
            control.tap(); control.tap()
            XCTAssertFalse(app.alerts.firstMatch.exists, app.debugDescription)
            app.navigationBars.buttons["motion-policy"].tap()
            app.buttons["Off"].firstMatch.tap()
            control.tap()
            app.navigationBars.buttons["motion-reset"].tap()
            XCTAssertTrue(control.isHittable, "\(id): controls must stay visible while scrolling")
            app.swipeUp()
            capture(app, "Motion \(id) scrolled")
            XCTAssertTrue(control.isHittable, "\(id): retarget control should remain fixed")
            app.terminate()
        }
    }
    func testNativeDialogAndSheetCanBeOpenedAndClosed() {
        let app = XCUIApplication()
        app.launchArguments = ["--screen", "animation-presence", "--backend-url", "http://127.0.0.1:1"]
        app.launch()
        func reveal(_ label: String) -> XCUIElement {
            let control = app.buttons[label]
            for _ in 0..<8 { if control.isHittable { break }; app.swipeUp() }
            return control
        }
        XCTAssertTrue(app.buttons["Toggle retained"].waitForExistence(timeout: 5))
        let dialog = reveal("Open motion dialog")
        XCTAssertTrue(dialog.isHittable); dialog.tap()
        XCTAssertTrue(app.buttons["Close motion dialog"].waitForExistence(timeout: 3))
        capture(app, "Motion native dialog")
        app.buttons["Close motion dialog"].tap()
        let sheet = reveal("Open motion sheet")
        XCTAssertTrue(sheet.isHittable); sheet.tap()
        XCTAssertTrue(app.buttons["Close motion sheet"].waitForExistence(timeout: 3))
        capture(app, "Motion native sheet")
        app.buttons["Close motion sheet"].tap()
        XCTAssertFalse(app.alerts.firstMatch.exists)
    }
    func testStudioNavigationAndNativeComponent() {
        let app = XCUIApplication()
        app.launchArguments = ["--screen", "animations", "--backend-url", "http://127.0.0.1:1"]
        app.launch()
        XCTAssertTrue(app.cells["motion-page-components"].waitForExistence(timeout: 5))
        app.cells["motion-page-components"].tap()
        let native = app.otherElements["Native motion emblem"]
        for _ in 0..<7 { if native.isHittable { break }; app.swipeUp() }
        XCTAssertTrue(native.isHittable, app.debugDescription)
        capture(app, "Motion custom UIKit and XML components")
        app.buttons["Retarget components"].tap()
        XCTAssertFalse(app.alerts.firstMatch.exists)
        app.navigationBars.buttons["examples-list"].tap()
        let studio = app.cells["example-animations"]
        XCTAssertTrue(studio.waitForExistence(timeout: 5)); studio.tap()
        XCTAssertTrue(app.navigationBars["Animation studio"].waitForExistence(timeout: 3))
    }
}
