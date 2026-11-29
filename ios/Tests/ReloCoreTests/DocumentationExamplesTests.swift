import Foundation
import XCTest
@testable import ReloCore

final class DocumentationExamplesTests: XCTestCase {
    @MainActor func testFocusedPrimitiveExamplesPrepareAndInteract() async throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let catalog = try StrictJSON.decode(Data(contentsOf: root.appendingPathComponent("examples/docs/catalog.json"))).array!
        var checked = 0
        for item in catalog {
            let example = item.object!, name = example["id"]!.string!
            let source = try String(contentsOf: root.appendingPathComponent("examples/docs/\(name).xml"), encoding: .utf8)
            // Library XML is assembled/exported separately and checked in the browser suite.
            // These cases exercise the native facade directly without a renderer dependency.
            if source.contains("urn:relo:registry:relo") { continue }
            let runtime = ReloRuntime().action("account.save") { payload in payload }
            let session = try runtime.session(document: RemoteDocument(source: source, data: example["data"]!.object!))
            var errors: [ReloError] = []
            session.onError = { errors.append($0) }
            func nodes(_ node: RenderNode) -> [RenderNode] {
                node.shown ? [node] + node.children.flatMap(nodes) : []
            }
            if let button = nodes(session.graph).first(where: { $0.type == "Button" }) {
                session.dispatch(id: button.id, event: "press")
                for _ in 0..<12 { await Task.yield() }
                try await Task.sleep(for: .milliseconds(10))
            }
            XCTAssertTrue(errors.isEmpty, "\(name): \(errors)")
            session.close()
            checked += 1
        }
        XCTAssertGreaterThan(checked, 30)
    }
}
