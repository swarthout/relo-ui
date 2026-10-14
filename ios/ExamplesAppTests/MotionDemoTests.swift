import XCTest
import ReloCore
import ReloUIKit
@testable import ExamplesApp

final class MotionDemoTests: XCTestCase {
    @MainActor private func nodes(_ node: RenderNode) -> [RenderNode] { [node] + node.children.flatMap(nodes) }
    @MainActor private func views(_ view: UIView) -> [UIView] { [view] + view.subviews.flatMap(views) }
    @MainActor private func press(_ label: String, in session: RemoteSession) async throws {
        let target = try XCTUnwrap(nodes(session.graph).first { $0.type == "Pressable" && $0.props["label"]?.string == label }, label)
        session.dispatch(id: target.id, event: "press")
        try await Task.sleep(for: .milliseconds(40))
    }

    @MainActor func testEveryBundledPageMountsAndRetargetsWithoutServices() async throws {
        let triggers = ["springs":"Retarget springs", "appearance":"Retarget appearance", "transforms":"Retarget transforms", "layout":"Expand panel", "presence":"Toggle retained", "components":"Retarget components", "timing":"Retarget timing"]
        for page in MotionDemoPage.all {
            let document = try page.document()
            let runtime = MotionDemoViewController.runtime()
            let session: RemoteSession
            do { session = try runtime.session(document: document) }
            catch { XCTFail("\(page.id): \(String(describing: error))"); return }
            var errors: [String] = []; session.onError = { errors.append($0.message) }
            let remote = RemoteViewController(session: session, sizing: .viewport)
            remote.loadViewIfNeeded()
            for width in [320.0, 402.0, 768.0] {
                remote.view.frame = CGRect(x: 0, y: 0, width: width, height: 760)
                remote.view.setNeedsLayout(); remote.view.layoutIfNeeded()
                let scroll = try XCTUnwrap(views(remote.view).compactMap { $0 as? UIScrollView }.first, page.id)
                XCTAssertGreaterThan(scroll.bounds.height, 100, page.id)
                XCTAssertGreaterThan(scroll.contentSize.height, 0, page.id)
                XCTAssertLessThanOrEqual(scroll.frame.maxX, width + 1, page.id)
            }
            try await press(try XCTUnwrap(triggers[page.id]), in: session)
            if page.id == "springs" { try await press("Change tuning", in: session); try await press("Same target", in: session) }
            if page.id == "transforms" { try await press("Toggle RTL", in: session) }
            if page.id == "layout" {
                try await press("Reverse order", in: session); try await press("Change spacing", in: session); try await press("Resize tile", in: session)
                XCTAssertEqual(nodes(session.graph).filter { $0.type == "Text" && ["Sketch","Build","Ship"].contains($0.props["text"]?.string ?? "") }.map { $0.props["text"]?.string }, ["Ship","Build","Sketch"])
            }
            if page.id == "presence" { try await press("Remove / reinsert", in: session); try await press("Remove / reinsert", in: session) }
            if page.id == "components" {
                XCTAssertTrue(views(remote.view).contains { $0 is MotionEmblemView })
                let meter = try XCTUnwrap(nodes(session.graph).first { $0.type == "Meter" })
                XCTAssertEqual(meter.props["value"]?.number, 85)
                try await press("Cycle checkbox state", in: session)
                XCTAssertTrue(nodes(session.graph).contains { $0.type == "Checkable" && $0.props["label"]?.string == "Motion checkbox" && $0.props["value"] == .null })
                try await press("Toggle disabled", in: session)
                try await press("Expand library panel", in: session)
                try await press("Accordion item", in: session)
                XCTAssertTrue(nodes(session.graph).contains { $0.props["label"]?.string == "Accordion item" && $0.props["expanded"]?.bool == true })
            }
            if page.id == "timing" {
                for label in ["Select state","Expand state","Disable state","Reduced","Off","System","Pause loops"] { try await press(label, in: session) }
            }
            session.motionPolicy = .reduced; session.motionPolicy = .off; session.motionPolicy = .system
            try session.reset(); remote.view.layoutIfNeeded()
            XCTAssertTrue(errors.isEmpty, "\(page.id): \(errors)")
            remote.detach(); session.close()
        }
    }

    @MainActor func testRetainedAndRemovedDemoStateHaveDifferentLifetimes() async throws {
        let page = try XCTUnwrap(MotionDemoPage.all.first { $0.id == "presence" })
        let session = try MotionDemoViewController.runtime().session(document: page.document())
        defer { session.close() }
        try await press("Increment retained count", in: session)
        try await press("Increment fresh count", in: session)
        try await press("Toggle retained", in: session); try await press("Toggle retained", in: session)
        XCTAssertTrue(nodes(session.graph).contains { $0.props["text"]?.string == "Count: clicked" })
        try await press("Remove / reinsert", in: session); try await press("Remove / reinsert", in: session)
        XCTAssertTrue(nodes(session.graph).contains { $0.props["text"]?.string == "Fresh count: zero" })
    }
}
