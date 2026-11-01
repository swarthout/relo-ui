import XCTest
@testable import ReloUIKit
#if canImport(UIKit)
import UIKit

final class MotionIntegrationTests: XCTestCase {
    @MainActor func testCapsuleEnterEndpointUsesMeasuredRadius() async throws {
        let (session, controller, window) = try mount(#"<Column><View class="w-16 h-16 bg-accent rounded-none enter:rounded-full tween duration-1000 ease-linear"/></Column>"#, [:])
        defer { controller.detach(); session.close(); window.isHidden = true }
        let shape = try XCTUnwrap(views(controller.view).first {
            ($0 as? any PresentationWidget)?.presentationNode.type == "View"
        })
        try await Task.sleep(for: .milliseconds(250)); controller.view.layoutIfNeeded()
        XCTAssertGreaterThan(shape.layer.cornerRadius, 12)
        XCTAssertLessThan(shape.layer.cornerRadius, 30)
    }
    @MainActor func testRetainedOpacityExitPreservesSubtreeFrames() async throws {
        let (session, controller, window) = try mount(#"<Column class="p-4 gap-3"><Text text="Heading"/><Column show="data.open" class="exit:opacity-0 tween duration-1000 ease-linear"><Text text="Retained message"/><TextField label="Retained draft" value="draft"/></Column><Text text="Following"/></Column>"#, ["open": .bool(true)])
        defer { controller.detach(); session.close(); window.isHidden = true }
        let label = try XCTUnwrap(views(controller.view).compactMap { $0 as? UILabel }.first { $0.text == "Retained message" })
        let before = label.convert(label.bounds, to: controller.view)
        try session.updateData(["open": .bool(false)]); controller.view.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(200)); controller.view.layoutIfNeeded()
        let during = label.convert(label.bounds, to: controller.view)
        XCTAssertEqual(during.minX, before.minX, accuracy: 0.5)
        XCTAssertEqual(during.minY, before.minY, accuracy: 0.5)
        XCTAssertEqual(during.width, before.width, accuracy: 0.5)
        XCTAssertEqual(during.height, before.height, accuracy: 0.5)
    }
    @MainActor func testPaddedCollapseAllocatesBelowInsetsAndRetainsEditor() async throws {
        let (session, controller, window) = try mount(#"<Column><Column show="data.open" class="h-40 p-6 border transition-size exit:h-0 tween duration-600 overflow-hidden"><TextField label="Padded" value="draft"/></Column><Text text="Following"/></Column>"#, ["open": .bool(true)])
        defer { controller.detach(); session.close(); window.isHidden = true }
        let editor = try XCTUnwrap(views(controller.view).compactMap { $0 as? UITextField }.first)
        let following = try XCTUnwrap(views(controller.view).compactMap { $0 as? UILabel }.first { $0.text == "Following" })
        let start = following.convert(following.bounds, to: controller.view).minY
        try session.updateData(["open": .bool(false)])
        try await Task.sleep(for: .milliseconds(500)); controller.view.layoutIfNeeded()
        let collapsed = following.convert(following.bounds, to: controller.view).minY
        XCTAssertLessThan(collapsed, start - 110)
        try session.updateData(["open": .bool(true)])
        try await Task.sleep(for: .milliseconds(700)); controller.view.layoutIfNeeded()
        XCTAssertTrue(views(controller.view).contains { $0 === editor })
        XCTAssertEqual(editor.text, "draft")
        XCTAssertEqual(following.convert(following.bounds, to: controller.view).minY, start, accuracy: 1)
    }
    @MainActor func testTextOutsideScrollViewportDoesNotCreateCrossfadeSnapshots() throws {
        let (session,controller,window)=try mount(#"<Column><Scroll class="h-25"><Column bind-class="data.roomy ? 'p-8 transition-spacing spring-soft' : 'p-2 transition-spacing spring-soft'"><View class="h-100"/><Text text="Outside the viewport"/></Column></Scroll></Column>"#,["roomy":.bool(false)])
        defer {controller.detach();session.close();window.isHidden=true}
        try session.updateData(["roomy":.bool(true)]);controller.view.layoutIfNeeded()
        XCTAssertFalse(views(controller.view).contains {$0.accessibilityIdentifier=="relo-text-layout-crossfade"})
    }
    @MainActor func testTextDestinationMeasurementPreservesScrollOffset() async throws {
        let (session,controller,window)=try mount(#"<Scroll class="h-25"><Column><View class="h-100"/><Column bind-class="data.wide ? 'w-70 transition-size spring-soft' : 'w-30 transition-size spring-soft'"><Text text="A long paragraph changes its line wrapping as the container grows, but measuring the destination must never scroll the current content before the animation begins."/></Column></Column></Scroll>"#,["wide":.bool(false)])
        defer {controller.detach();session.close();window.isHidden=true}
        let scroll=try XCTUnwrap(views(controller.view).compactMap {$0 as? UIScrollView}.first)
        scroll.setContentOffset(CGPoint(x:0,y:scroll.contentSize.height-scroll.bounds.height),animated:false)
        let offset=scroll.contentOffset,content=scroll.contentSize
        try session.updateData(["wide":.bool(true)]);controller.view.layoutIfNeeded()
        XCTAssertEqual(scroll.contentOffset.y,offset.y,accuracy:1)
        let layouts = views(controller.view).compactMap { view -> String? in
            guard let widget = view as? any PresentationWidget else { return nil }
            let style = String(describing: try? widget.presentationStyleSource(paging: nil))
            return "\(widget.presentationNode.type): \(view.bounds), \(style)"
        }.joined(separator: "\n")
        XCTAssertEqual(scroll.contentSize.height,content.height,accuracy:1, layouts)
        XCTAssertTrue(views(controller.view).contains {$0.accessibilityIdentifier=="relo-text-layout-crossfade"})
    }
    @MainActor func testTextLayoutsCrossfadeStayStableAndRetargetWithoutAccumulatingSnapshots() async throws {
        let (session,controller,window)=try mount(#"<Column><Column bind-class="data.narrow ? 'w-30 h-40 transition-size spring-soft' : 'w-70 h-24 transition-size spring-soft'"><Text text="Text wrapping follows its current allocated width."/></Column></Column>"#,["narrow":.bool(false)])
        defer {controller.detach();session.close();window.isHidden=true}
        let label=try XCTUnwrap(views(controller.view).compactMap {$0 as? UILabel}.first)
        try session.updateData(["narrow":.bool(true)]);controller.view.layoutIfNeeded()
        func surfaces()->[UIView] {views(controller.view).filter {$0.accessibilityIdentifier=="relo-text-layout-crossfade"}}
        let surface=try XCTUnwrap(surfaces().first)
        let destination=try XCTUnwrap(surface.subviews.compactMap {$0 as? UILabel}.first)
        XCTAssertEqual(label.alpha,0);XCTAssertEqual(destination.bounds.width,120,accuracy:1)
        let fixed=destination.bounds
        try await Task.sleep(for:.milliseconds(70));controller.view.layoutIfNeeded()
        XCTAssertEqual(destination.bounds,fixed);XCTAssertGreaterThan(destination.alpha,0);XCTAssertLessThan(destination.alpha,1)
        XCTAssertGreaterThan(label.bounds.width,120)
        try session.updateData(["narrow":.bool(false)]);controller.view.layoutIfNeeded()
        XCTAssertEqual(surfaces().count,1);XCTAssertFalse(surfaces().first===surface)
        try await Task.sleep(for:.milliseconds(1000));controller.view.layoutIfNeeded()
        XCTAssertTrue(surfaces().isEmpty);XCTAssertEqual(label.alpha,1)
        try session.updateData(["narrow":.bool(true)]);controller.view.layoutIfNeeded()
        XCTAssertEqual(surfaces().count,1)
        session.motionPolicy = .off;controller.view.layoutIfNeeded()
        XCTAssertTrue(surfaces().isEmpty);XCTAssertEqual(label.alpha,1)
        session.motionPolicy = .system
        try session.updateData(["narrow":.bool(false)]);controller.view.layoutIfNeeded()
        XCTAssertEqual(surfaces().count,1)
        try session.reset();controller.view.layoutIfNeeded()
        XCTAssertTrue(surfaces().isEmpty);XCTAssertEqual(label.alpha,1)
        try session.updateData(["narrow":.bool(true)]);controller.view.layoutIfNeeded()
        XCTAssertEqual(surfaces().count,1)
        controller.detach()
        XCTAssertTrue(surfaces().isEmpty);XCTAssertEqual(label.alpha,1)
    }
    @MainActor func testSpacingUsesPresentedConstraintsFromFirstFrameThroughReversal() async throws {
        let (session,controller,window)=try mount(#"<Column bind-class="data.roomy ? 'p-8 gap-8 transition-spacing spring-soft' : 'p-2 gap-2 transition-spacing spring-soft'"><Text text="First row"/><Text text="Second row"/></Column>"#,["roomy":.bool(false)])
        defer {controller.detach();session.close();window.isHidden=true;ReloPerformance.enabled=false}
        let labels=views(controller.view).compactMap {$0 as? UILabel}
        let first=try XCTUnwrap(labels.first {$0.text=="First row"}), second=try XCTUnwrap(labels.first {$0.text=="Second row"})
        func geometry()->(CGFloat,CGFloat,CGFloat) {
            let a=first.convert(first.bounds,to:controller.view), b=second.convert(second.bounds,to:controller.view)
            return (a.minX,a.width,b.minY-a.maxY)
        }
        let before=geometry()
        try session.updateData(["roomy":.bool(true)]);controller.view.layoutIfNeeded()
        let initial=geometry()
        XCTAssertEqual(initial.0,before.0,accuracy:1);XCTAssertEqual(initial.2,before.2,accuracy:1)
        ReloPerformance.enabled=true;ReloPerformance.reset()
        var previous=initial
        for _ in 0..<6 {
            try await Task.sleep(for:.milliseconds(30));controller.view.layoutIfNeeded()
            let next=geometry()
            XCTAssertGreaterThanOrEqual(next.0,previous.0-0.5)
            XCTAssertGreaterThanOrEqual(next.2,previous.2-0.5)
            XCTAssertLessThanOrEqual(next.1,previous.1+0.5)
            previous=next
        }
        XCTAssertGreaterThan(previous.0,before.0+2);XCTAssertGreaterThan(previous.2,before.2+2)
        XCTAssertNil(ReloPerformance.counters["core.prepare"]);XCTAssertNil(ReloPerformance.counters["renderer.style"])
        try session.updateData(["roomy":.bool(false)]);controller.view.layoutIfNeeded()
        XCTAssertEqual(geometry().0,previous.0,accuracy:1)
        try await Task.sleep(for:.milliseconds(900));controller.view.layoutIfNeeded()
        XCTAssertEqual(geometry().0,before.0,accuracy:0.5);XCTAssertEqual(geometry().2,before.2,accuracy:0.5)
    }
    @MainActor func testExplicitSizeMeasuresAndPlacesTextAtAnimatedWidthAndHeight() async throws {
        let (session,controller,window)=try mount(#"<Column><Column bind-class="data.wide ? 'w-70 h-40 transition-size spring-soft justify-center' : 'w-30 h-24 transition-size spring-soft justify-center'"><Text text="Text wrapping follows its current allocated width."/></Column></Column>"#,["wide":.bool(false)])
        defer {controller.detach();session.close();window.isHidden=true}
        let label=try XCTUnwrap(views(controller.view).compactMap {$0 as? UILabel}.first)
        let tile=try XCTUnwrap(label.superview?.superview)
        XCTAssertEqual(tile.bounds.width,120,accuracy:0.5)
        try session.updateData(["wide":.bool(true)]);controller.view.layoutIfNeeded()
        XCTAssertEqual(tile.bounds.width,120,accuracy:1);XCTAssertEqual(tile.bounds.height,96,accuracy:1)
        for _ in 0..<12 {
            try await Task.sleep(for:.milliseconds(25));controller.view.layoutIfNeeded()
            let natural=label.sizeThatFits(CGSize(width:label.bounds.width,height:CGFloat.greatestFiniteMagnitude)).height
            XCTAssertEqual(label.bounds.width,tile.bounds.width,accuracy:1)
            XCTAssertEqual(label.bounds.height,natural,accuracy:1)
            let rect=label.convert(label.bounds,to:tile)
            XCTAssertEqual(rect.midY,tile.bounds.midY,accuracy:1)
        }
        try await Task.sleep(for:.milliseconds(700));controller.view.layoutIfNeeded()
        XCTAssertEqual(tile.bounds.width,280,accuracy:0.5);XCTAssertEqual(tile.bounds.height,160,accuracy:0.5)
    }
    @MainActor func testMeasuredExpansionUsesActualContainerWidth() async throws {
        let (session,controller,window)=try mount(#"<Column class="w-40"><Column show="data.open" class="p-3 transition-size spring-fast overflow-hidden"><Text text="Measured expansion must wrap this paragraph at the narrow container width, including its padding."/></Column><Text text="Following"/></Column>"#,["open":.bool(false)])
        defer {controller.detach();session.close();window.isHidden=true}
        try session.updateData(["open":.bool(true)]);controller.view.layoutIfNeeded()
        try await Task.sleep(for:.milliseconds(750));controller.view.layoutIfNeeded()
        let label=try XCTUnwrap(views(controller.view).compactMap {$0 as? UILabel}.first {$0.text?.hasPrefix("Measured expansion")==true})
        let panel=try XCTUnwrap(label.superview?.superview)
        let natural=label.sizeThatFits(CGSize(width:136,height:CGFloat.greatestFiniteMagnitude)).height
        XCTAssertEqual(label.bounds.width,136,accuracy:0.5)
        XCTAssertEqual(panel.bounds.height,natural+24,accuracy:1)
    }
    @MainActor func testKeyedReorderProjectsFromPreviousPosition() async throws {
        let rows:[JSONValue]=[.object(["id":.string("a"),"label":.string("A")]),.object(["id":.string("b"),"label":.string("B")])]
        let (session,controller,window)=try mount(#"<Column><For each="item" in="data.rows" key="item.id"><Row class="h-10 layout-position spring-fast"><Text bind-text="item.label"/></Row></For></Column>"#,["rows":.array(rows)])
        defer {controller.detach();session.close();window.isHidden=true}
        let label=try XCTUnwrap(views(controller.view).compactMap {$0 as? UILabel}.first {$0.text=="A"})
        let row=try XCTUnwrap(label.superview?.superview),before=row.convert(row.bounds,to:controller.view).minY
        try session.updateData(["rows":.array(rows.reversed())]);controller.view.layoutIfNeeded()
        XCTAssertEqual(row.convert(row.bounds,to:controller.view).minY,before,accuracy:1)
        try await Task.sleep(for:.milliseconds(700))
        XCTAssertEqual(row.convert(row.bounds,to:controller.view).minY,before+40,accuracy:1)
        try session.updateData(["rows":.array(rows)]);controller.view.layoutIfNeeded()
        session.motionPolicy = .off;controller.view.layoutIfNeeded()
        XCTAssertEqual(row.transform.ty,0,accuracy:0.001)
        XCTAssertEqual(row.convert(row.bounds,to:controller.view).minY,before,accuracy:1)
    }
    @MainActor func testResetAndReattachSnapWithoutReplayingEntry() async throws {
        let (session,controller,window)=try mount(#"<View bind-class="data.right ? 'w-8 h-8 transition-transform translate-x-10 enter:opacity-0' : 'w-8 h-8 transition-transform enter:opacity-0'"/>"# ,["right":.bool(false)])
        defer {controller.detach();session.close();window.isHidden=true}
        try session.updateData(["right":.bool(true)])
        try await Task.sleep(for:.milliseconds(30))
        try session.reset();controller.view.layoutIfNeeded()
        let view=try XCTUnwrap(controller.view.subviews.first)
        XCTAssertEqual(view.transform.tx,40,accuracy:0.1);XCTAssertEqual(view.alpha,1,accuracy:0.001)
        controller.detach()
        let next=RemoteViewController(session:session,sizing:.content);window.rootViewController=next;next.view.layoutIfNeeded()
        defer {next.detach()}
        let attached=try XCTUnwrap(next.view.subviews.first)
        XCTAssertEqual(attached.transform.tx,40,accuracy:0.1);XCTAssertEqual(attached.alpha,1,accuracy:0.001)
    }
    @MainActor func testRemovalGhostIsInertAndReinsertionCreatesFreshNativeNode() async throws {
        let (session,controller,window)=try mount(#"<Column><View if="data.exists" class="w-8 h-8 enter:opacity-0 exit:opacity-0 spring-soft"/></Column>"#,["exists":.bool(true)])
        defer {controller.detach();session.close();window.isHidden=true}
        try await Task.sleep(for:.milliseconds(500))
        let old=try XCTUnwrap(controller.view.subviews.first?.subviews.first)
        try session.updateData(["exists":.bool(false)])
        XCTAssertFalse(old.isDescendant(of:controller.view))
        XCTAssertTrue(controller.view.subviews.contains {!$0.isUserInteractionEnabled})
        try session.updateData(["exists":.bool(true)])
        let next=try XCTUnwrap(controller.view.subviews.first?.subviews.first)
        XCTAssertFalse(next===old)
        session.motionPolicy = .off
        XCTAssertEqual(controller.view.subviews.count,1)
    }
    @MainActor func testInheritedForegroundUsesPresentationColor() async throws {
        let (session,controller,window)=try mount(#"<Column bind-class="data.danger ? 'transition-colors text-danger' : 'transition-colors text-accent'"><Text text="Inherited"/></Column>"#,["danger":.bool(false)])
        defer {controller.detach();session.close();window.isHidden=true}
        let label=try XCTUnwrap(views(controller.view).compactMap {$0 as? UILabel}.first {$0.text=="Inherited"})
        let before=try XCTUnwrap(label.textColor)
        try session.updateData(["danger":.bool(true)])
        var br:CGFloat=0,bg:CGFloat=0,bb:CGFloat=0,ba:CGFloat=0,ar:CGFloat=0,ag:CGFloat=0,ab:CGFloat=0,aa:CGFloat=0
        before.getRed(&br,green:&bg,blue:&bb,alpha:&ba);label.textColor.getRed(&ar,green:&ag,blue:&ab,alpha:&aa)
        XCTAssertEqual(ar,br,accuracy:0.05);XCTAssertEqual(ag,bg,accuracy:0.05)
        try await Task.sleep(for:.milliseconds(700))
        label.textColor.getRed(&ar,green:&ag,blue:&ab,alpha:&aa)
        XCTAssertGreaterThan(ar,br+0.1)
    }
    @MainActor func testPresenceClassesDoNotEnableOrdinaryTransitions() async throws {
        let (session,controller,window)=try mount(#"<View bind-class="data.dim ? 'w-8 h-8 enter:opacity-0 exit:opacity-0 opacity-50' : 'w-8 h-8 enter:opacity-0 exit:opacity-0'"/>"#,["dim":.bool(false)])
        defer {controller.detach();session.close();window.isHidden=true}
        try await Task.sleep(for:.milliseconds(700))
        try session.updateData(["dim":.bool(true)])
        XCTAssertEqual(try XCTUnwrap(controller.view.subviews.first).alpha,0.5,accuracy:0.001)
    }
    @MainActor func testRemovalExitStopsItsLoopAndReleasesSnapshot() async throws {
        let (session,controller,window)=try mount(#"<Column><View if="data.exists" class="w-8 h-8 bg-accent animate-pulse exit:opacity-0 spring-fast"/></Column>"#,["exists":.bool(true)])
        defer {controller.detach();session.close();window.isHidden=true}
        try session.updateData(["exists":.bool(false)])
        try await Task.sleep(for:.milliseconds(700))
        XCTAssertEqual(controller.view.subviews.count,1)
    }
    @MainActor func testLoopsPauseOutsideScrollViewportAndResume() async throws {
        let (session,controller,window)=try mount(#"<Scroll class="h-25"><Column><View class="h-100"/><Text text="Spinner" class="w-8 h-8 animate-spin"/></Column></Scroll>"#,[:])
        defer {controller.detach();session.close();window.isHidden=true}
        let label=try XCTUnwrap(views(controller.view).compactMap {$0 as? UILabel}.first {$0.text=="Spinner"})
        let spinner=try XCTUnwrap(label.superview),scroll=try XCTUnwrap(views(controller.view).compactMap {$0 as? UIScrollView}.first)
        try await Task.sleep(for:.milliseconds(100))
        XCTAssertEqual(spinner.transform,.identity)
        scroll.setContentOffset(CGPoint(x:0,y:scroll.contentSize.height-scroll.bounds.height),animated:false)
        try await Task.sleep(for:.milliseconds(100))
        XCTAssertNotEqual(spinner.transform,.identity)
        scroll.setContentOffset(.zero,animated:false)
        try await Task.sleep(for:.milliseconds(50))
        let paused=spinner.transform
        try await Task.sleep(for:.milliseconds(100))
        XCTAssertEqual(spinner.transform,paused)
    }
    @MainActor private func mount(_ source:String,_ data:JSONRecord) throws -> (RemoteSession,RemoteViewController,UIWindow) {
        let session=try ReloRuntime().session(document:RemoteDocument(source:source,data:data))
        let controller=RemoteViewController(session:session,sizing:.content)
        let window=UIWindow(frame:CGRect(x:0,y:0,width:320,height:600));window.rootViewController=controller;window.makeKeyAndVisible();controller.view.layoutIfNeeded()
        return (session,controller,window)
    }
    @MainActor private func views(_ root:UIView)->[UIView] {[root]+root.subviews.flatMap(views)}
    @MainActor func testRetargetingKeepsNativeIdentityAndDoesNoDocumentWorkPerFrame() async throws {
        let (session,controller,window)=try mount(#"<View bind-class="data.right ? 'w-8 h-8 transition-transform translate-x-10' : 'w-8 h-8 transition-transform translate-x-0'"/>"#,["right":.bool(false)])
        defer {controller.detach();session.close();window.isHidden=true;ReloPerformance.enabled=false}
        let view=try XCTUnwrap(controller.view.subviews.first)
        try session.updateData(["right":.bool(true)])
        XCTAssertEqual(view.transform.tx,0,accuracy:1)
        ReloPerformance.enabled=true;ReloPerformance.reset()
        try await Task.sleep(for:.milliseconds(80))
        XCTAssertGreaterThan(view.transform.tx,0);XCTAssertLessThan(view.transform.tx,40)
        XCTAssertNil(ReloPerformance.counters["core.prepare"]);XCTAssertNil(ReloPerformance.counters["renderer.style"])
        let position=view.transform.tx
        try session.updateData(["right":.bool(false)])
        XCTAssertTrue(controller.view.subviews.first===view);XCTAssertGreaterThanOrEqual(view.transform.tx,position-0.1);XCTAssertLessThan(view.transform.tx,40)
        try await Task.sleep(for:.milliseconds(900));XCTAssertEqual(view.transform.tx,0,accuracy:0.1)
    }
    @MainActor func testPanelHeightReversalAndReducedMotion() async throws {
        let (session,controller,window)=try mount(#"<Column><Column show="data.open" class="h-40 transition-size spring-fast overflow-hidden"><Text text="Panel"/></Column><Text text="Following"/></Column>"#,["open":.bool(false)])
        defer {controller.detach();session.close();window.isHidden=true}
        let label=try XCTUnwrap(views(controller.view).compactMap {$0 as? UILabel}.first {$0.text=="Following"})
        let before=label.convert(label.bounds,to:controller.view).minY
        try session.updateData(["open":.bool(true)]);controller.view.layoutIfNeeded()
        try await Task.sleep(for:.milliseconds(70));controller.view.layoutIfNeeded()
        let during=label.convert(label.bounds,to:controller.view).minY
        XCTAssertGreaterThan(during,before);XCTAssertLessThan(during,before+160)
        try session.updateData(["open":.bool(false)]);controller.view.layoutIfNeeded()
        XCTAssertGreaterThan(label.convert(label.bounds,to:controller.view).minY,before)
        session.motionPolicy = .off;controller.view.layoutIfNeeded()
        XCTAssertEqual(label.convert(label.bounds,to:controller.view).minY,before,accuracy:0.5)
    }
    @MainActor func testPopupCanReopenBeforeExitCompletion() async throws {
        let (session,controller,window)=try mount(#"<Popup bind-value="data.open" class="enter:opacity-0 exit:opacity-0 enter:scale-95 exit:scale-95 spring-fast"><Text text="Presented"/></Popup>"#,["open":.bool(true)])
        defer {controller.detach();session.close();window.isHidden=true}
        try await Task.sleep(for:.milliseconds(250))
        try session.updateData(["open":.bool(false)])
        XCTAssertEqual(controller.children.count,1)
        try await Task.sleep(for:.milliseconds(30));try session.updateData(["open":.bool(true)])
        try await Task.sleep(for:.milliseconds(700))
        XCTAssertEqual(controller.children.count,1);XCTAssertTrue(views(controller.view).contains {($0 as? UILabel)?.text=="Presented"})
    }
}
#endif
