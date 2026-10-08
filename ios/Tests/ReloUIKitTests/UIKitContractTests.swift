import XCTest
@testable import ReloUIKit

#if canImport(UIKit)

import UIKit
#if canImport(ReloUIComponents)
import ReloUIComponents
#endif
#endif

final class UIKitContractTests: XCTestCase {
    func testLayoutUtilityParsing() {
        let style = LayoutStyle.parse("flex-row flex-wrap gap-x-2 gap-y-3 flex-1")
        XCTAssertEqual(style.horizontal, true); XCTAssertTrue(style.wrap); XCTAssertEqual(style.gapX, 8); XCTAssertEqual(style.gapY, 12); XCTAssertEqual(style.grow, 1)
    }

#if canImport(UIKit)
    @MainActor func testStretchPreservesExplicitCrossSizeInBothAxes() throws {
        for source in [
            #"<Row class="w-100 h-40"><View class="w-10 h-10 bg-accent"/></Row>"#,
            #"<Column class="w-100 h-40"><View class="w-10 h-10 bg-accent"/></Column>"#
        ] {
            let session = try ReloRuntime().session(document: RemoteDocument(source: source))
            let controller = RemoteViewController(session: session, sizing: .viewport)
            controller.loadViewIfNeeded(); controller.view.frame = CGRect(x: 0, y: 0, width: 400, height: 160); controller.view.layoutIfNeeded()
            let node = try XCTUnwrap(session.graph.children.first)
            let child = try XCTUnwrap(descendants(controller.view).first { $0.accessibilityIdentifier == "relo:" + node.id })
            XCTAssertEqual(child.frame.width, 40, accuracy: 1)
            XCTAssertEqual(child.frame.height, 40, accuracy: 1)
        }
    }
    @MainActor func testPercentageWidthChildFillsHorizontalGroup() throws {
        let source = #"<SelectionGroup bind-value="null" orientation="horizontal" class="w-100"><Row class="w-full"><Pressable label="First" class="flex-1"><Text text="First"/></Pressable><Pressable label="Second" class="flex-1"><Text text="Second"/></Pressable></Row></SelectionGroup>"#
        let session = try ReloRuntime().session(document: RemoteDocument(source: source))
        let controller = RemoteViewController(session: session, sizing: .viewport)
        controller.loadViewIfNeeded(); controller.view.frame = CGRect(x: 0, y: 0, width: 400, height: 120); controller.view.layoutIfNeeded()
        let first = try XCTUnwrap(descendants(controller.view).first { $0.isAccessibilityElement && $0.accessibilityLabel == "First" })
        let second = try XCTUnwrap(descendants(controller.view).first { $0.isAccessibilityElement && $0.accessibilityLabel == "Second" })
        XCTAssertEqual(first.frame.width, 200, accuracy: 1); XCTAssertEqual(second.frame.width, 200, accuracy: 1)
        XCTAssertEqual(second.frame.maxX, 400, accuracy: 1)
    }

    @MainActor func testDecorativeOverlayPassesTouchesToScrollAndKeepsButtonTarget() throws {
        let source = #"<Overlay class="w-100 h-60"><Scroll axis="horizontal" class="h-60"><Row><View class="w-200 h-60"/></Row></Scroll><Column class="w-100 h-60 justify-between"><Pressable label="Overlay action" class="w-12 h-12"><Text text="Action"/></Pressable><Text text="Counter"/></Column></Overlay>"#
        let session = try ReloRuntime().session(document: RemoteDocument(source: source))
        let controller = RemoteViewController(session: session, sizing: .viewport)
        controller.loadViewIfNeeded(); controller.view.frame = CGRect(x: 0, y: 0, width: 400, height: 240); controller.view.layoutIfNeeded()
        let hit = try XCTUnwrap(controller.view.hitTest(CGPoint(x: 200, y: 120), with: nil))
        var ancestors: [UIView] = []; var current: UIView? = hit
        while let view = current { ancestors.append(view); current = view.superview }
        XCTAssertTrue(ancestors.contains { $0 is UIScrollView })
        let action = try XCTUnwrap(controller.view.hitTest(CGPoint(x: 20, y: 20), with: nil))
        var owner: UIView? = action
        while owner != nil && owner?.accessibilityLabel != "Overlay action" { owner = owner?.superview }
        XCTAssertNotNil(owner)
    }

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

    @MainActor func testSecureGeometryPatchesStableIcon() throws {
        let source = #"<Icon if="data.visible" bind-paths="data.paths" class="w-6 h-6"/>"#
        let session = try ReloRuntime().session(document: RemoteDocument(source: source, data: ["visible": .bool(true), "paths": .array([.string("M0 0L24 24")])]))
        let controller = RemoteViewController(session: session); controller.loadViewIfNeeded()
        XCTAssertEqual(descendants(controller.view).compactMap { $0 as? PathIconView }.count, 1)
        let old = session.graph.id
        try session.updateData(["visible": .bool(true), "paths": .array([.string("M24 0L0 24")])])
        XCTAssertEqual(old, session.graph.id)
        XCTAssertEqual(descendants(controller.view).compactMap { $0 as? PathIconView }.first?.geometry, try IconGeometry.parse(["M24 0L0 24"]))
        controller.detach(); session.close()
    }

    @MainActor func testPopupRetainsEditorAndReturnsFocusThroughTemplateAnchor() throws {
        let source = #"<UI><Component name="Action"><Pressable label="Open"><Text text="Open"/></Pressable></Component><Component name="Surface" props="value, anchor"><Popup mode="anchored" bind-anchor="props.anchor" bind-value="props.value"><TextField value="draft" label="Draft"/></Popup></Component><Column><Action ref="anchor"/><Surface bind-value="data.open" anchor="anchor"/></Column></UI>"#
        let session = try ReloRuntime().session(document: RemoteDocument(source: source, data: ["open": .bool(false)]))
        let controller = RemoteViewController(session: session); controller.loadViewIfNeeded(); controller.view.frame = CGRect(x: 0, y: 0, width: 400, height: 800)
        try session.updateData(["open": .bool(true)])
        controller.view.layoutIfNeeded()
        let editor = try XCTUnwrap(descendants(controller.view).compactMap { $0 as? UITextField }.first)
        XCTAssertEqual(controller.children.count, 1)
        try session.updateData(["open": .bool(false)])
        XCTAssertTrue(controller.children.isEmpty)
        try session.updateData(["open": .bool(true)])
        let reopened = try XCTUnwrap(descendants(controller.view).compactMap { $0 as? UITextField }.first)
        XCTAssertTrue(editor === reopened)
        controller.detach(); session.close(); XCTAssertTrue(controller.children.isEmpty)
    }

    @MainActor func testSplitAndRangeExposeControlledAdjustment() async throws {
        let source = #"<Column state="{size:50}"><Split model="size" label="Panel size" class="h-40"><Text text="First"/><Column/><Text text="Second"/></Split><Range label="Range" bind-value="[20,80]"/></Column>"#
        let session = try ReloRuntime().session(document: RemoteDocument(source: source))
        let controller = RemoteViewController(session: session); controller.loadViewIfNeeded(); controller.view.frame = CGRect(x: 0, y: 0, width: 400, height: 400); controller.view.layoutIfNeeded()
        let handle = try XCTUnwrap(descendants(controller.view).first { $0.accessibilityLabel == "Panel size" })
        XCTAssertTrue(handle.accessibilityTraits.contains(.adjustable)); handle.accessibilityIncrement()
        XCTAssertEqual(session.graph.children.first?.props["value"], .number(51))
        let range = try XCTUnwrap(descendants(controller.view).compactMap { $0 as? RangeControl }.first)
        range.layoutIfNeeded(); XCTAssertEqual(range.first.frame, range.second.frame)
        XCTAssertEqual(range.sizeThatFits(CGSize(width: 300, height: 100)).height, 44)
        controller.detach(); session.close()
    }

    @MainActor func testRadioSelectionPropagatesToXMLIndicatorAndGroupOrientation() throws {
        let source = #"<Column state="{choice:'a'}"><SelectionGroup model="choice" orientation="horizontal"><Pressable itemValue="a" role="radio" label="Alpha"><View class="w-2 h-2 opacity-0 selected:opacity-100"/></Pressable><Pressable itemValue="b" role="radio" label="Beta"><View class="w-2 h-2 opacity-0 selected:opacity-100"/></Pressable></SelectionGroup></Column>"#
        let session = try ReloRuntime().session(document: RemoteDocument(source: source))
        let controller = RemoteViewController(session: session); controller.loadViewIfNeeded(); controller.view.frame = CGRect(x: 0, y: 0, width: 400, height: 200); controller.view.layoutIfNeeded()
        let alpha = try XCTUnwrap(descendants(controller.view).first { $0.accessibilityLabel == "Alpha" })
        let beta = try XCTUnwrap(descendants(controller.view).first { $0.accessibilityLabel == "Beta" })
        XCTAssertTrue(alpha.accessibilityTraits.contains(.selected)); XCTAssertFalse(beta.accessibilityTraits.contains(.selected))
        XCTAssertEqual(alpha.frame.minY, beta.frame.minY, accuracy: 1)
        XCTAssertTrue(beta.accessibilityActivate())
        XCTAssertEqual(session.graph.children[0].props["value"], .string("b"))
        XCTAssertFalse(alpha.accessibilityTraits.contains(.selected)); XCTAssertTrue(beta.accessibilityTraits.contains(.selected))
        XCTAssertEqual(beta.subviews.last?.alpha, 1)
        controller.detach(); session.close()
    }

    @MainActor func testTableTracksLabelReferencesAndViewportPages() throws {
        let source = #"<Column class="fill"><Column semantics="table" columns="3" class="w-full"><Grid semantics="row"><Text semantics="columnHeader" text="Name"/><Text semantics="columnHeader" text="Email"/><Text semantics="columnHeader" text="Role"/></Grid><Grid semantics="row"><Text semantics="rowHeader" text="Ada"/><Text semantics="cell" text="ada@example.com"/><Text semantics="cell" text="Admin"/></Grid></Column><Text text="Account name" target="editor"/><TextField ref="editor" value="Ada" presentation="editor"/><Scroll axis="horizontal" paging="true" pageExtent="viewport" page="1" class="h-32"><Row><Column label="Page one" class="h-32"><Text text="One"/></Column><Column label="Page two" class="h-32"><Text text="Two"/></Column></Row></Scroll></Column>"#
        let session = try ReloRuntime().session(document: RemoteDocument(source: source))
        let controller = RemoteViewController(session: session); controller.loadViewIfNeeded(); controller.view.frame = CGRect(x: 0, y: 0, width: 390, height: 600); controller.view.layoutIfNeeded()
        let table = try XCTUnwrap(descendants(controller.view).first { $0.accessibilityContainerType == .dataTable } as? UIAccessibilityContainerDataTable)
        XCTAssertEqual(table.accessibilityRowCount(), 2); XCTAssertEqual(table.accessibilityColumnCount(), 3)
        let cell = try XCTUnwrap(table.accessibilityDataTableCellElement(forRow: 1, column: 2))
        XCTAssertEqual(cell.accessibilityColumnRange().location, 2)
        XCTAssertEqual(table.accessibilityHeaderElements?(forColumn: 2)?.count, 1)
        let editor = try XCTUnwrap(descendants(controller.view).compactMap { $0 as? UITextField }.first)
        XCTAssertEqual(editor.accessibilityLabel, "Account name")
        let scroll = try XCTUnwrap(descendants(controller.view).compactMap { $0 as? UIScrollView }.first)
        XCTAssertEqual(scroll.contentSize.width, scroll.bounds.width * 2, accuracy: 1)
        XCTAssertEqual(scroll.contentOffset.x, scroll.bounds.width, accuracy: 1)
        controller.detach(); session.close()
    }

    @MainActor func testScrollbarAndRichTextFallbackAreControlled() throws {
        let session = try ReloRuntime().session(document: RemoteDocument(source: #"<Column state="{position:0.5}"><Scrollbar model="position" thumbFraction="0.25" label="Position" class="w-11 h-40"/><RichText text="Plain message" bind-runs="[]"/></Column>"#))
        let controller = RemoteViewController(session: session); controller.loadViewIfNeeded()
        let control = try XCTUnwrap(descendants(controller.view).compactMap { $0 as? ScrollbarView }.first)
        control.accessibilityIncrement(); XCTAssertEqual(session.graph.children[0].props["value"]?.number ?? 0, 0.55, accuracy: 0.001)
        XCTAssertEqual(descendants(controller.view).compactMap { $0 as? RichTextView }.first?.text, "Plain message")
        controller.detach(); session.close()
    }

    #if canImport(ReloUIComponents)
    @MainActor func testOTPUsesOneNativeBufferAndTimerExpiresOnlyOnce() async throws {
        let runtime = ViewRuntime(); ReloUIComponents.install(into: runtime)
        let source = #"<Column state="{code:''}"><RcNativeOTP model="code" label="Code" bind-length="4"><Row><View part="otp-slot" class="w-8 h-8"/><View part="otp-slot" class="w-8 h-8"/><View part="otp-slot" class="w-8 h-8"/><View part="otp-slot" class="w-8 h-8"/></Row></RcNativeOTP><RcNativeTimer bind-value="true" bind-duration="100" bind-paused="data.paused" on-change="emit expired"/></Column>"#
        let session = try runtime.session(document: RemoteDocument(source: source, data: ["paused": .bool(true)]))
        var expirations = 0; session.onEvent = { name, _ in if name == "expired" { expirations += 1 } }
        let controller = RemoteViewController(session: session); controller.loadViewIfNeeded(); controller.view.frame = CGRect(x: 0, y: 0, width: 400, height: 200); controller.view.layoutIfNeeded()
        let buffer = try XCTUnwrap(descendants(controller.view).compactMap { $0 as? UITextField }.first)
        XCTAssertEqual(descendants(controller.view).compactMap { $0 as? UITextField }.count, 1)
        XCTAssertEqual(buffer.textContentType, .oneTimeCode)
        XCTAssertEqual(nativeLayoutParts(in: controller.view, named: "otp-slot").count, 4)
        XCTAssertEqual(buffer.delegate?.textField?(buffer, shouldChangeCharactersIn: NSRange(location: 0, length: 0), replacementString: "12-34"), false)
        XCTAssertEqual(buffer.text, "1234"); XCTAssertEqual(session.graph.children[0].props["value"], .string("1234"))
        try await Task.sleep(for: .milliseconds(150)); XCTAssertEqual(expirations, 0)
        try session.updateData(["paused": .bool(false)])
        try await Task.sleep(for: .milliseconds(200)); XCTAssertEqual(expirations, 1)
        try session.updateData(["paused": .bool(false)])
        try await Task.sleep(for: .milliseconds(150)); XCTAssertEqual(expirations, 1)
        controller.detach(); session.close()
    }

    #endif

    @MainActor private func descendants(_ root: UIView) -> [UIView] {
        [root] + root.subviews.flatMap(descendants)
    }
#endif
}
