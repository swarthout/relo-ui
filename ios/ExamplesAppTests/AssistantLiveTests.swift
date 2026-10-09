import XCTest
import ReloUI
@testable import ExamplesApp

// Run with scripts/ios chat-live-test after chat-eval. This uses generated assets
// and an isolated copy of the evaluation database, never additional model calls.
@MainActor final class AssistantLiveTests: XCTestCase {
    override func setUpWithError() throws {
        guard ProcessInfo.processInfo.environment["RELO_CHAT_LIVE_TESTS"] == "1" else { throw XCTSkip("Run scripts/ios chat-live-test") }
    }
    func testLiveGeneratedCardsMountAndFitNarrowWideAndLargeTextLayouts() async throws {
        var total = 0
        for scenario in ["shopping", "mini-apps", "maps", "general"] {
            let repository = DemoRepository(baseURL: URL(string: "http://127.0.0.1:8092")!, sessionID: "eval-" + scenario)
            let model = AssistantModel(repository: repository, identity: "live-eval-" + scenario)
            try await model.load()
            for message in model.messages where message["document"]?.object != nil {
                total += 1
                let session = try model.cardSession(for: message)
                let controller = RemoteViewController(session: session, sizing: .content)
                let parent = UIViewController(); parent.addChild(controller); parent.view.addSubview(controller.view); controller.didMove(toParent: parent)
                var errors: [String] = []; session.onError = { errors.append($0.message) }
                for width in [320.0, 402.0, 768.0] {
                    for category in [UIContentSizeCategory.large, .accessibilityExtraLarge] {
                        parent.setOverrideTraitCollection(UITraitCollection(preferredContentSizeCategory: category), forChild: controller)
                        try await Task.sleep(for: .milliseconds(20))
                        XCTAssertEqual(controller.traitCollection.preferredContentSizeCategory, category)
                        controller.view.frame = CGRect(x: 0, y: 0, width: width, height: 3000)
                        controller.view.layoutIfNeeded()
                        XCTAssertGreaterThan(controller.view.intrinsicContentSize.height, 0)
                        func views(_ view: UIView) -> [UIView] { [view] + view.subviews.flatMap(views) }
                        for control in views(controller.view).filter({ $0.isAccessibilityElement && !$0.isHidden && ($0 is UIControl) }) {
                            let rect = control.convert(control.bounds, to: controller.view)
                            XCTAssertGreaterThan(rect.width, 0)
                            XCTAssertGreaterThanOrEqual(rect.minX, -1, "\(scenario): \(control.accessibilityLabel ?? "control")")
                            XCTAssertLessThanOrEqual(rect.maxX, width + 1, "\(scenario): \(control.accessibilityLabel ?? "control")")
                        }
                        for label in views(controller.view).compactMap({ $0 as? UILabel }).filter({ !$0.isHidden && $0.numberOfLines == 0 && $0.bounds.width > 0 }) {
                            let needed = label.sizeThatFits(CGSize(width: label.bounds.width, height: .greatestFiniteMagnitude)).height
                            XCTAssertLessThanOrEqual(needed, label.bounds.height + 1, "\(scenario): clipped text: \(label.text ?? "") at \(width)pt / \(category.rawValue)")
                        }
                        XCTAssertEqual([], errors)
                    }
                }
                controller.detach(); controller.willMove(toParent: nil); controller.view.removeFromSuperview(); controller.removeFromParent()
            }
            model.close()
        }
        XCTAssertGreaterThanOrEqual(total, 10, "Expected shopping, mini-app and map cards from the evaluation")
    }
}
