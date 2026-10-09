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
            let expectedValid = value["swiftValid"]?.bool ?? value["valid"]?.bool ?? true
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
}
