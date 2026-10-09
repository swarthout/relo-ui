import XCTest

final class AssistantLiveUITests: XCTestCase {
    override func setUpWithError() throws {
        guard ProcessInfo.processInfo.environment["RELO_CHAT_LIVE_TESTS"] == "1" else { throw XCTSkip("Run scripts/ios chat-live-test") }
    }
    func testLiveGeneratedTranscriptAndEarlierCards() {
        for scenario in ["shopping", "mini-apps", "maps"] {
            let app = XCUIApplication()
            app.launchArguments = ["--screen", "ai-chat", "--backend-url", "http://127.0.0.1:8092", "--session-id", "eval-" + scenario]
            if scenario == "maps" { app.launchArguments += ["--appearance", "dark"] }
            app.launch()
            XCTAssertTrue(app.buttons["Send"].waitForExistence(timeout: 10))
            let transcript = app.scrollViews["assistant-transcript"]
            let last = XCTAttachment(screenshot: app.screenshot()); last.name = "Live " + scenario + " latest response"; last.lifetime = .keepAlways; add(last)
            for _ in 0..<10 { transcript.swipeDown() }
            XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "couldn't be displayed")).firstMatch.exists)
            let first = XCTAttachment(screenshot: app.screenshot()); first.name = "Live " + scenario + " earlier response"; first.lifetime = .keepAlways; add(first)
            XCTAssertTrue(app.buttons["Send"].exists)
            app.terminate()
        }
    }
}
