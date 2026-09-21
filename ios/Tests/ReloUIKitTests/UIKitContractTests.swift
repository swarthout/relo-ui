import XCTest
@testable import ReloUIKit

#if canImport(UIKit)
import UIKit
#endif

final class UIKitContractTests: XCTestCase {
    func testLayoutUtilityParsing() {
        let style = LayoutStyle.parse("flex-row flex-wrap gap-x-2 gap-y-3 flex-1")
        XCTAssertEqual(style.horizontal, true); XCTAssertTrue(style.wrap); XCTAssertEqual(style.gapX, 8); XCTAssertEqual(style.gapY, 12); XCTAssertEqual(style.grow, 1)
    }

#if canImport(UIKit)
    @MainActor func testRendererPatchesStableEditorAndPreservesSelection() throws {
        let document = try RemoteDocument(source: #"<Column state="{draft: data.name}"><TextField model="draft"/><Text bind-text="data.status"/></Column>"#, data: ["name": .string("Ada"), "status": .string("one")])
        let session = try ReloRuntime().session(document: document)
        let controller = RemoteViewController(session: session)
        controller.loadViewIfNeeded()
        let first = descendants(controller.view).compactMap { $0 as? UITextField }.first!
        first.selectedTextRange = first.textRange(from: first.beginningOfDocument, to: first.beginningOfDocument)
        try session.updateData(["name": .string("server"), "status": .string("two")])
        let second = descendants(controller.view).compactMap { $0 as? UITextField }.first!
        XCTAssertTrue(first === second)
        XCTAssertEqual(second.text, "Ada")
        XCTAssertEqual(second.offset(from: second.beginningOfDocument, to: second.selectedTextRange!.start), 0)
        controller.detach()
    }

    @MainActor func testDetachAllowsNewControllerWithoutClosingSession() throws {
        let session = try ReloRuntime().session(document: RemoteDocument(source: #"<Text text="retained"/>"#))
        var first: RemoteViewController? = RemoteViewController(session: session); first?.loadViewIfNeeded(); first?.detach(); first = nil
        let second = RemoteViewController(session: session); second.loadViewIfNeeded()
        XCTAssertFalse(session.isClosed)
        XCTAssertTrue(descendants(second.view).contains { ($0 as? UILabel)?.text == "retained" })
        second.detach(); session.close()
    }

    @MainActor private func descendants(_ root: UIView) -> [UIView] {
        [root] + root.subviews.flatMap(descendants)
    }
#endif
}
