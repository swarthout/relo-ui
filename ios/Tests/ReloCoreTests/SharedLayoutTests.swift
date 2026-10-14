import Foundation
import XCTest
@testable import ReloCore
import ReloRustInternal
final class SharedLayoutTests:XCTestCase {
    func testSharedStylePolicyAndValueCache() {
        var first=LayoutStyle.parse("w-999.5 gap-2.5 flex-row-reverse self-center")
        XCTAssertEqual(first.width,.fixed(3998));XCTAssertEqual(first.gapX,10);XCTAssertTrue(first.reverse)
        first.gapX=999
        XCTAssertEqual(LayoutStyle.parse("w-999.5 gap-2.5 flex-row-reverse self-center").gapX,10)
        XCTAssertFalse(LayoutStyle.accepts("w-01"))
    }
    func testAuthoredGeometryAndMeasuredMainSizes() throws {
        let root=URL(fileURLWithPath:#filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let cases=try StrictJSON.decode(Data(contentsOf:root.appendingPathComponent("fixtures/layout-parity.json"))).array!
        for value in cases {
            let item=value.object!,request=try rustString(item["request"]!),expected=item["expected"]!.object!
            let sizes=try flexMeasureSizes(requestJson:request)
            XCTAssertEqual(sizes,expected["boxes"]!.array!.map {$0.object!["mainSize"]!.number!},item["name"]!.string!)
            let result=try StrictJSON.decode(Data(flexFinish(requestJson:request,crossSizes:item["crosses"]!.array!.map {$0.number!}).utf8))
            XCTAssertEqual(result,item["expected"],item["name"]!.string!)
        }
    }
    func testNativeMeasurementUsesResolvedMainSize() {
        let items = [FlexLayout.Item(basis: 20, grow: 1), FlexLayout.Item(basis: 20, grow: 1)]
        var config = FlexLayout.Config(); config.mainLimit = 100; config.exactMain = true
        var measurements: [Double] = []
        let result = FlexLayout.layout(items: items, config: config) { _, size in measurements.append(size); return 15 }
        XCTAssertEqual(measurements, [50, 50]); XCTAssertEqual(result.crossSize, 15)
        XCTAssertEqual(result.boxes.map(\.mainSize), [50, 50])
    }
}
