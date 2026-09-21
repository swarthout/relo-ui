import XCTest
@testable import SmokeApp

@MainActor
final class SmokeAppTests: XCTestCase {
    func testUIKitCounterIncrements() {
        let controller = UIKitCounterViewController()
        controller.loadViewIfNeeded()

        XCTAssertEqual(controller.count, 0)
        XCTAssertEqual(controller.countLabel.text, "UIKit count: 0")

        controller.incrementButton.sendActions(for: .touchUpInside)

        XCTAssertEqual(controller.count, 1)
        XCTAssertEqual(controller.countLabel.text, "UIKit count: 1")
    }
}

