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

    @MainActor func testHorizontalScrollReportsSettledPage() async throws {
        let source = #"<Scroll axis="horizontal" paging="true" class="fill" on-pageChange.latest="emit changed with event"><Row class="w-50 h-25"><View class="w-25 h-25"/><View class="w-25 h-25"/></Row></Scroll>"#
        let session = try ReloRuntime().session(document: RemoteDocument(source: source))
        var pages: [JSONValue] = []
        var errors: [String] = []
        session.onError = { errors.append($0.message) }
        let changed = expectation(description: "second page reported")
        session.onEvent = { name, value in
            if name == "changed" {
                pages.append(value)
                if value.object?["index"] == .number(1) { changed.fulfill() }
            }
        }
        let controller = RemoteViewController(session: session, sizing: .viewport)
        controller.loadViewIfNeeded()
        controller.view.frame = CGRect(x: 0, y: 0, width: 100, height: 100)
        controller.view.layoutIfNeeded()
        let scroll = try XCTUnwrap(descendants(controller.view).compactMap { $0 as? UIScrollView }.first)
        XCTAssertTrue(scroll.isPagingEnabled, "Expected a paged scroll view: \(type(of: scroll))")
        XCTAssertNotNil(scroll.delegate)
        XCTAssertEqual(scroll.bounds.width, 100, accuracy: 1)
        XCTAssertEqual(scroll.contentSize.width, 200, accuracy: 1)
        scroll.setContentOffset(CGPoint(x: 100, y: 0), animated: false)
        XCTAssertEqual(scroll.contentOffset.x, 100, accuracy: 1)
        scroll.delegate?.scrollViewDidEndDecelerating?(scroll)
        await fulfillment(of: [changed], timeout: 2)
        XCTAssertTrue(pages.contains { $0.object?["index"] == .number(1) && $0.object?["count"] == .number(2) }, "pages=\(pages), errors=\(errors)")
        XCTAssertTrue(scroll.accessibilityScroll(.right))
        XCTAssertEqual(scroll.contentOffset.x, 0, accuracy: 1)
        XCTAssertTrue(scroll.accessibilityScroll(.left))
        XCTAssertEqual(scroll.contentOffset.x, 100, accuracy: 1)
        controller.detach(); session.close()
    }

    @MainActor func testProminentButtonInBookingRowIsVisible() throws {
        let source = #"<Column class="fill"><Row class="items-center justify-between px-5 py-3"><Column><Text text="From $268" class="font-headline"/><Text text="For 2 nights"/></Column><Button title="Choose room" class="button-prominent rounded-full"/></Row></Column>"#
        let session = try ReloRuntime().session(document: RemoteDocument(source: source))
        let controller = RemoteViewController(session: session, sizing: .viewport)
        controller.loadViewIfNeeded()
        controller.view.frame = CGRect(x: 0, y: 0, width: 402, height: 120)
        controller.view.layoutIfNeeded()
        let button = try XCTUnwrap(descendants(controller.view).compactMap { $0 as? UIButton }.first)
        let frame = button.convert(button.bounds, to: controller.view)
        XCTAssertGreaterThan(frame.width, 80, "Prominent action must have visible width: \(frame)")
        XCTAssertGreaterThan(frame.height, 40, "Prominent action must have visible height: \(frame)")
        XCTAssertLessThan(frame.maxX, controller.view.bounds.maxX)
        let expected = RemoteTheme().color("accent", traits: controller.traitCollection)
        XCTAssertEqual(button.superview?.backgroundColor, expected)
        controller.detach(); session.close()
    }

    @MainActor func testPressableChromeAndOverlayActionAreVisible() throws {
        let source = #"<Column class="bg-muted"><Pressable label="Search" class="w-full bg-surface rounded-full px-4 py-3" on-press="emit search"><Row><Icon name="search" class="w-5 h-5"/><Text text="Search stays"/></Row></Pressable><Overlay class="w-46 h-46"><View class="w-46 h-46 bg-muted"/><Row class="w-46 h-12 justify-end"><Pressable label="Save" class="w-12 h-12 bg-surface rounded-full" on-press="emit save"><Icon name="heart" class="w-6 h-6"/></Pressable></Row></Overlay></Column>"#
        let session = try ReloRuntime().session(document: RemoteDocument(source: source))
        let controller = RemoteViewController(session: session, sizing: .viewport)
        controller.loadViewIfNeeded(); controller.view.frame = CGRect(x: 0, y: 0, width: 402, height: 400); controller.view.layoutIfNeeded()
        let pressables = descendants(controller.view).filter { $0.isAccessibilityElement && ["Search", "Save"].contains($0.accessibilityLabel) }
        XCTAssertEqual(pressables.count, 2)
        let surface = RemoteTheme().color("surface", traits: controller.traitCollection)
        for pressable in pressables { XCTAssertEqual(pressable.backgroundColor, surface); XCTAssertGreaterThanOrEqual(pressable.frame.height, 48) }
        controller.detach(); session.close()
    }

    @MainActor private func descendants(_ root: UIView) -> [UIView] {
        [root] + root.subviews.flatMap(descendants)
    }
#endif
}
