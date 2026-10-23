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
    @MainActor func testSingleLineMetricsRefreshAfterContentFontAndWidthChanges() throws {
        let wasEnabled = ReloPerformance.enabled
        ReloPerformance.enabled = true; ReloPerformance.reset()
        defer { ReloPerformance.enabled = wasEnabled }
        let source = #"<Column><Text bind-text="data.label" bind-class="data.large ? 'font-title' : 'font-body'" maxLines="1"/><Text text="After" maxLines="1"/></Column>"#
        let session = try ReloRuntime().session(document: RemoteDocument(source: source, data: ["label": .string("Short"), "large": .bool(false)]))
        let controller = RemoteViewController(session: session, sizing: .content)
        controller.loadViewIfNeeded(); controller.view.frame = CGRect(x: 0, y: 0, width: 240, height: 500)
        controller.view.layoutIfNeeded()
        defer { controller.detach(); session.close() }
        let label = try XCTUnwrap(descendants(controller.view).compactMap { $0 as? UILabel }.first { $0.text == "Short" })
        let height = label.bounds.height
        try session.updateData(["label": .string("ALongSingleLineLabelRemainsOneLine"), "large": .bool(false)])
        controller.view.frame.size.width = 60; controller.view.setNeedsLayout(); controller.view.layoutIfNeeded()
        XCTAssertEqual(label.bounds.height, height, accuracy: 0.5)
        try session.updateData(["label": .string("Larger"), "large": .bool(true)]); controller.view.layoutIfNeeded()
        XCTAssertGreaterThan(label.bounds.height, height)
        XCTAssertEqual(label.numberOfLines, 1)
        XCTAssertEqual(ReloPerformance.counters["layout.measure", default: 0], 0)
    }

    @MainActor func testMinContentMeasuresLineBreakSegmentsInsteadOfAParagraph() {
        let label = UILabel(); label.font = .systemFont(ofSize: 17); label.numberOfLines = 0
        label.text = "Short longestword tail"
        let word = ("longestword" as NSString).size(withAttributes: [.font: label.font!]).width
        XCTAssertEqual(minContentWidth(label), word, accuracy: 0.01)
        label.text = "word\u{00a0}"
        XCTAssertEqual(minContentWidth(label), (label.text! as NSString).size(withAttributes: [.font: label.font!]).width, accuracy: 0.01)
        label.text = "東京旅行"
        XCTAssertGreaterThan(minContentWidth(label), 0)
        XCTAssertLessThan(minContentWidth(label), label.intrinsicContentSize.width)
    }

    @MainActor func testFlattenedWrappersKeepAncestorOffsetsAndEditors() throws {
        let source = #"<Column class="p-4"><Row class="p-3"><Column class="p-2"><Text text="Flattened leaf"/></Column></Row><TextField label="Editor" value="draft"/></Column>"#
        let session = try ReloRuntime().session(document: RemoteDocument(source: source))
        let controller = RemoteViewController(session: session, sizing: .content)
        controller.loadViewIfNeeded(); controller.view.frame = CGRect(x: 0, y: 0, width: 320, height: 500)
        controller.view.layoutIfNeeded()
        defer { controller.detach(); session.close() }
        let label = try XCTUnwrap(descendants(controller.view).compactMap { $0 as? UILabel }.first { $0.text == "Flattened leaf" })
        XCTAssertEqual(label.convert(label.bounds, to: controller.view).minX, 36, accuracy: 0.5)
        XCTAssertTrue(label.superview?.superview === controller.view.subviews.first)
        XCTAssertEqual(descendants(controller.view).compactMap { $0 as? UITextField }.first?.text, "draft")
    }

    #if canImport(ReloUIComponents)
    @MainActor func testComponentButtonsCenterContentAcrossSizesAndHeightOverrides() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let files = try FileManager.default.subpathsOfDirectory(atPath: root.appendingPathComponent("components/xml").path)
        let buttonFiles = try files.filter { $0.hasSuffix(".xml") }.filter {
            try String(contentsOf: root.appendingPathComponent("components/xml/" + $0), encoding: .utf8).contains("[props.size]")
        }
        XCTAssertGreaterThan(buttonFiles.count, 50)
        for file in buttonFiles {
            let name = URL(fileURLWithPath: file).deletingPathExtension().lastPathComponent
            let button = try String(contentsOf: root.appendingPathComponent("components/xml/" + file), encoding: .utf8)
            let theme = try String(contentsOf: root.appendingPathComponent("components/xml/theme/RcTheme.xml"), encoding: .utf8)
            let sizes = ["xs", "sm", "default", "lg"]
            let buttons = sizes.map { "<RcButton label=\"Size \($0)\" size=\"\($0)\"/>" }.joined()
            let content = (buttons + #"<RcButton label="Tall" class="h-14"/><RcButton label="A label that wraps onto multiple lines" class="h-auto min-h-12 py-2 w-36"/><RcButton label="With icon" size="lg"><Icon name="heart" class="w-4 h-4"/><Text text="Icon label" class="font-rc-small"/></RcButton>"#).replacingOccurrences(of: "RcButton", with: name)
            let runtime = ReloRuntime(); ReloUIComponents.install(into: runtime)
            let session = try runtime.session(document: RemoteDocument(source: "<UI>" + theme + button + "<RcTheme><Column class=\"gap-3\">" + content + "</Column></RcTheme></UI>"))
            let controller = RemoteViewController(session: session, sizing: .content)
            controller.loadViewIfNeeded()
            defer { controller.detach(); session.close() }
            for width in [240.0, 402.0] {
                controller.view.frame = CGRect(x: 0, y: 0, width: width, height: 600)
                controller.view.setNeedsLayout(); controller.view.layoutIfNeeded()
                for (name, text) in sizes.map({ ("Size \($0)", "Size \($0)") }) + [("Tall", "Tall"), ("A label that wraps onto multiple lines", "A label that wraps onto multiple lines"), ("With icon", "Icon label")] {
                    let target = try XCTUnwrap(descendants(controller.view).first { $0.isAccessibilityElement && $0.accessibilityLabel == name && !($0 is UILabel) })
                    let label = try XCTUnwrap(descendants(target).compactMap { $0 as? UILabel }.first { $0.text == text })
                    let frame = label.convert(label.bounds, to: target)
                    XCTAssertEqual(frame.midY, target.bounds.midY, accuracy: 1, "\(file): \(name) at \(width)pt")
                    XCTAssertGreaterThan(frame.height, 0)
                    XCTAssertLessThanOrEqual(label.sizeThatFits(CGSize(width: label.bounds.width, height: .greatestFiniteMagnitude)).height, frame.height + 1)
                    XCTAssertGreaterThanOrEqual(frame.minY, -1)
                    XCTAssertLessThanOrEqual(frame.maxY, target.bounds.height + 1)
                }
            }
        }
    }
    @MainActor func testComponentChoiceAndItemContentCentersAtDefaultAndCustomHeights() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let directory = root.appendingPathComponent("components/xml")
        let files = try FileManager.default.subpathsOfDirectory(atPath: directory.path).filter { $0.hasSuffix(".xml") }
        let definitions = try Dictionary(uniqueKeysWithValues: files.map {
            (URL(fileURLWithPath: $0).deletingPathExtension().lastPathComponent,
             try String(contentsOf: directory.appendingPathComponent($0), encoding: .utf8))
        })
        let references = try NSRegularExpression(pattern: "<(Rc[A-Za-z0-9]+)")
        func bundle(_ names: [String]) throws -> String {
            var included = Set<String>(); var source = ""
            func include(_ name: String) throws {
                guard included.insert(name).inserted else { return }
                let definition = try XCTUnwrap(definitions[name], name)
                source += definition
                for match in references.matches(in: definition, range: NSRange(definition.startIndex..., in: definition)) {
                    try include(String(definition[Range(match.range(at: 1), in: definition)!]))
                }
            }
            for name in names { try include(name) }
            return source
        }
        let items = ["RcDropdownMenuItem", "RcContextMenuItem", "RcNavigationMenuItem", "RcTabsTrigger", "RcToggleGroupItem", "RcCalendarDayButton"]
        for (name, invocation, expected) in items.map({ ($0, "<\($0) label=\"Centered\" value=\"example\"/>", "Centered") }) + [
            ("RcCollapsibleTrigger", #"<RcCollapsibleTrigger label="Centered"/>"#, "Centered"),
            ("RcToggle", #"<RcToggle label="Centered"/>"#, "Centered"),
            ("RcSelect", #"<RcSelect label="Choice" placeholder="Placeholder"/>"#, "Placeholder"),
            ("RcSelect", #"<RcSelect label="Choice" value="one" bind-items="[{id:'one',label:'Selected'}]"/>"#, "Selected"),
            ("RcCombobox", #"<RcCombobox label="Choice" placeholder="Placeholder"/>"#, "Placeholder"),
            ("RcCombobox", #"<RcCombobox label="Choice" value="one" valueLabel="External value" bind-enabled="false"/>"#, "External value")
        ] {
            let runtime = ReloRuntime(); ReloUIComponents.install(into: runtime)
            // Select/combobox expose a compound root: override their actual
            // trigger in the copied template, as application authors can do.
            for tall in [false, true] {
                var definitions = try bundle(["RcTheme", name])
                var content = invocation
                if tall {
                    if name == "RcSelect" || name == "RcCombobox" {
                        definitions = definitions.replacingOccurrences(of: "rc-button-outline px-3 h-8", with: "rc-button-outline px-3 h-14")
                    } else {
                        content = invocation.replacingOccurrences(of: "/>", with: " class=\"h-14\"/>")
                    }
                }
                let session = try runtime.session(document: RemoteDocument(source: "<UI>" + definitions + "<RcTheme>" + content + "</RcTheme></UI>"))
                let controller = RemoteViewController(session: session, sizing: .content)
                controller.loadViewIfNeeded()
                defer { controller.detach(); session.close() }
                for width in [160.0, 402.0] {
                    controller.view.frame = CGRect(x: 0, y: 0, width: width, height: 600)
                    controller.view.setNeedsLayout(); controller.view.layoutIfNeeded()
                    let label = try XCTUnwrap(descendants(controller.view).compactMap { $0 as? UILabel }.first { $0.text == expected })
                    var target = label.superview
                    while target != nil && target?.isAccessibilityElement != true { target = target?.superview }
                    let control = try XCTUnwrap(target)
                    let frame = label.convert(label.bounds, to: control)
                    XCTAssertEqual(frame.midY, control.bounds.midY, accuracy: 1, "\(name), tall=\(tall), width=\(width)")
                    XCTAssertGreaterThan(frame.height, 0)
                    if tall { XCTAssertEqual(control.bounds.height, 56, accuracy: 1) }
                }
            }
        }
        for (name, markWidth, markHeight) in [("RcCheckbox", 16.0, 16.0), ("RcRadioGroupItem", 16.0, 16.0), ("RcSwitch", 32.0, 20.0)] {
            for height in ["", "h-14"] {
                let runtime = ReloRuntime(); ReloUIComponents.install(into: runtime)
                let source = "<UI>" + (try bundle(["RcTheme", name])) + "<RcTheme><" + name + (name == "RcRadioGroupItem" ? " value=\"example\"" : "") + " label=\"Choice mark\" class=\"" + height + "\"/></RcTheme></UI>"
                let session = try runtime.session(document: RemoteDocument(source: source))
                let controller = RemoteViewController(session: session, sizing: .content)
                controller.loadViewIfNeeded()
                defer { controller.detach(); session.close() }
                controller.view.frame = CGRect(x: 0, y: 0, width: 240, height: 600)
                controller.view.layoutIfNeeded()
                let control = try XCTUnwrap(descendants(controller.view).first { $0.isAccessibilityElement && $0.accessibilityLabel == "Choice mark" })
                let mark = try XCTUnwrap(descendants(control).first { abs($0.bounds.width - markWidth) < 0.5 && abs($0.bounds.height - markHeight) < 0.5 })
                XCTAssertEqual(mark.convert(mark.bounds, to: control).midY, control.bounds.midY, accuracy: 1, "\(name), \(height)")
            }
        }
    }
    #endif

    @MainActor func testCenteredActionLabelsWrapAtTheirPixelAlignedWidth() throws {
        let source = #"<Theme bind-tokens="{fonts:{'rc-small':14}}"><Column class="p-4"><Row class="gap-3 items-center"><View class="w-24 h-24"/><Column class="flex-1"><Pressable label="Details" class="h-8 px-2.5"><Row class="items-center justify-center"><Text text="Details: Juniper Kitchen" class="font-rc-small font-medium"/></Row></Pressable></Column></Row></Column></Theme>"#
        let session = try ReloRuntime().session(document: RemoteDocument(source: source))
        let controller = RemoteViewController(session: session, sizing: .content)
        controller.loadViewIfNeeded()
        for width in [318.0, 320.0, 320.25, 402.0] {
            controller.view.frame = CGRect(x: 0, y: 0, width: width, height: 500); controller.view.layoutIfNeeded()
            let label = try XCTUnwrap(descendants(controller.view).compactMap { $0 as? UILabel }.first)
            let needed = label.sizeThatFits(CGSize(width: label.bounds.width, height: .greatestFiniteMagnitude)).height
            XCTAssertLessThanOrEqual(needed, label.bounds.height + 1, "Clipped at \(width)pt")
        }
        controller.detach(); session.close()
    }
    @MainActor func testNewCardsInheritDarkWindowAndUpdateWhenAppearanceChanges() async throws {
        let source = #"<Theme bind-tokens="{colors:{'rc-edge':{light:'#E5E5E5',dark:'#FFFFFF1A'},'rc-surface':{light:'#FFFFFF',dark:'#171717'}}}"><Column class="p-4 border border-rc-edge bg-rc-surface"><Text text="Appended card"/></Column></Theme>"#
        let parent = UIViewController()
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 500))
        window.overrideUserInterfaceStyle = .dark; window.rootViewController = parent; window.isHidden = false
        let session = try ReloRuntime().session(document: RemoteDocument(source: source))
        let controller = RemoteViewController(session: session, sizing: .content)
        // Match a chat append: inherit controller traits before loading/adding
        // its view, with no appearance override on the card itself.
        parent.addChild(controller); parent.view.addSubview(controller.view); controller.didMove(toParent: parent)
        controller.view.frame = parent.view.bounds; parent.view.layoutIfNeeded()
        let border = try XCTUnwrap(descendants(controller.view).first { $0.layer.borderWidth == 1 })
        XCTAssertEqual(try XCTUnwrap(border.layer.borderColor).alpha, 26.0 / 255.0, accuracy: 0.001)
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        XCTAssertTrue(try XCTUnwrap(border.backgroundColor).getRed(&red, green: &green, blue: &blue, alpha: &alpha))
        XCTAssertEqual(red, 23.0 / 255.0, accuracy: 0.001)
        window.overrideUserInterfaceStyle = .light
        // UIKit propagates a changed window appearance on the next run-loop
        // turn. The initial append above is deliberately checked immediately.
        try await Task.sleep(for: .milliseconds(30))
        parent.view.layoutIfNeeded()
        XCTAssertEqual(try XCTUnwrap(border.layer.borderColor).alpha, 1, accuracy: 0.001)
        XCTAssertTrue(try XCTUnwrap(border.backgroundColor).getRed(&red, green: &green, blue: &blue, alpha: &alpha))
        XCTAssertEqual(red, 1, accuracy: 0.001)
        controller.detach(); session.close(); window.isHidden = true; window.rootViewController = nil
    }
    @MainActor func testScopedColorsResolveForDarkAppearanceBeforeLayerConversion() throws {
        let source = #"<Theme bind-tokens="{colors:{'rc-edge':{light:'#E5E5E5',dark:'#FFFFFF1A'},'rc-surface':{light:'#FFFFFF',dark:'#171717'}}}"><Column class="p-4 border border-rc-edge bg-rc-surface"><Text text="Dark mode card"/></Column></Theme>"#
        let session = try ReloRuntime().session(document: RemoteDocument(source: source))
        let controller = RemoteViewController(session: session)
        controller.overrideUserInterfaceStyle = .dark
        controller.loadViewIfNeeded(); controller.view.frame = CGRect(x: 0, y: 0, width: 320, height: 200)
        controller.view.layoutIfNeeded()
        let border = try XCTUnwrap(descendants(controller.view).first { $0.layer.borderWidth == 1 })
        XCTAssertEqual(try XCTUnwrap(border.layer.borderColor).alpha, 26.0 / 255.0, accuracy: 0.001)
        var white: CGFloat = 0, alpha: CGFloat = 0
        XCTAssertTrue(try XCTUnwrap(border.backgroundColor).getWhite(&white, alpha: &alpha))
        XCTAssertEqual(white, 23.0 / 255.0, accuracy: 0.001)
        controller.detach(); session.close()
        let light = RemoteViewController(session: try ReloRuntime().session(document: RemoteDocument(source: source)))
        light.overrideUserInterfaceStyle = .light
        light.loadViewIfNeeded(); light.view.frame = CGRect(x: 0, y: 0, width: 320, height: 200); light.view.layoutIfNeeded()
        let lightBorder = try XCTUnwrap(descendants(light.view).first { $0.layer.borderWidth == 1 })
        XCTAssertEqual(try XCTUnwrap(lightBorder.layer.borderColor).alpha, 1, accuracy: 0.001)
        light.detach(); light.session.close()
    }
    @MainActor func testContentHostRemeasuresWrappedTextWhenStackWidthChanges() throws {
        let source = #"<Column class="p-4 gap-3"><Text text="Washable carryall for coffee stops and essentials."/><Text text="Another description that wraps to multiple lines on narrow screens."/></Column>"#
        let session = try ReloRuntime().session(document: RemoteDocument(source: source))
        let controller = RemoteViewController(session: session, sizing: .content)
        let parent = UIViewController()
        parent.view.frame = CGRect(x: 0, y: 0, width: 768, height: 1000)
        let stack = UIStackView(); stack.axis = .vertical; stack.translatesAutoresizingMaskIntoConstraints = false
        parent.view.addSubview(stack)
        NSLayoutConstraint.activate([stack.topAnchor.constraint(equalTo: parent.view.topAnchor), stack.leadingAnchor.constraint(equalTo: parent.view.leadingAnchor), stack.trailingAnchor.constraint(equalTo: parent.view.trailingAnchor)])
        parent.addChild(controller); stack.addArrangedSubview(controller.view); controller.didMove(toParent: parent)
        parent.view.layoutIfNeeded()
        let wideHeight = controller.view.bounds.height
        parent.view.frame.size.width = 240
        parent.view.setNeedsLayout(); parent.view.layoutIfNeeded(); parent.view.layoutIfNeeded()
        XCTAssertGreaterThan(controller.view.bounds.height, wideHeight)
        for label in descendants(controller.view).compactMap({ $0 as? UILabel }) {
            let needed = label.sizeThatFits(CGSize(width: label.bounds.width, height: .greatestFiniteMagnitude)).height
            XCTAssertLessThanOrEqual(needed, label.bounds.height + 1)
        }
        XCTAssertEqual(controller.view.subviews.first?.frame.height ?? 0, controller.view.bounds.height, accuracy: 1)
        controller.detach(); session.close()
    }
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
        var reportedSecondPage = false
        session.onEvent = { name, value in
            if name == "changed" {
                pages.append(value)
                if value.object?["index"] == .number(1), !reportedSecondPage {
                    reportedSecondPage = true
                    changed.fulfill()
                }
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
