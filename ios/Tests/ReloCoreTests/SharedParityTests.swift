import Foundation
import XCTest
@testable import ReloCore

final class SharedParityTests: XCTestCase {
    @MainActor func testSharedPortableContract() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let corpus = try StrictJSON.decode(Data(contentsOf: root.appendingPathComponent("fixtures/core-parity.json"))).array!
        for item in corpus {
            let value = item.object!, source = value["source"]!.string!, name = value["name"]!.string!
#if RELO_LEGACY_CORE
            let expectedValid = value["swiftValid"]?.bool ?? value["valid"]?.bool ?? true
#else
            let expectedValid = value["valid"]?.bool ?? true
#endif
            do {
                if value["kind"]?.string == "expression" {
                    let result = try evaluateExpression(source)
                    if expectedValid { XCTAssertEqual(result, value["swiftExpected"] ?? value["expected"], name) }
                } else {
                    let session = try ReloRuntime().session(document: RemoteDocument(source: source))
                    session.close()
                }
                XCTAssertTrue(expectedValid, "\(name) should fail")
            } catch {
                XCTAssertFalse(expectedValid, "\(name): \(error)")
            }
        }
    }

    @MainActor func testSharedRuntimeTraces() async throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let fixtures = try StrictJSON.decode(Data(contentsOf: root.appendingPathComponent("fixtures/runtime-traces.json"))).array!
        for value in fixtures {
            let fixture=value.object!
            let runtime=ReloRuntime().action("assistant.save") { payload in payload.object?["value"] ?? .object([:]) }
            let session=try runtime.session(document: RemoteDocument.decode(StrictJSON.encode(fixture["document"]!)))
            var errors:[ReloError]=[], outputs:[String]=[]
            session.onError={errors.append($0)};session.onEvent={name,_ in outputs.append(name)}
            func nodes(_ node:RenderNode)->[RenderNode] {node.shown ? [node]+node.children.flatMap(nodes) : []}
            for item in fixture["steps"]!.array! {
                let step=item.object!, label=step["label"]!
                let candidates=nodes(session.graph).filter {$0.props["label"]==label || $0.props["title"]==label}
                XCTAssertEqual(candidates.count,1)
                let target=candidates[0]
                if let edit=step["value"] {session.input(id:target.id,value:edit,event:step["event"]?.string ?? "change")}
                else {session.dispatch(id:target.id,event:step["event"]?.string ?? "press")}
                for _ in 0..<12 {await Task.yield()}
                try await Task.sleep(for:.milliseconds(10))
            }
            XCTAssertTrue(errors.isEmpty,"\(errors)")
            XCTAssertEqual(nodes(session.graph).compactMap {$0.props["text"]},fixture["expectedTexts"]!.array!)
            if let output=fixture["expectedOutput"]?.string {XCTAssertTrue(outputs.contains(output))}
            session.close()
        }
    }
}
