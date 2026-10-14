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
    func testNativeMeasurementAndLegacyDifferential() {
        for count in [0,1,2,8,32] {for reverse in [false,true] {for wrap in [false,true] {
            let items: [FlexLayout.Item] = (0..<count).map { i in
                let basis: Double = Double(20 + (i % 5) * 5)
                let grow: Double = Double(i % 3)
                let minimum: Double = Double((i % 2) * 5)
                let maximum: Double = Double(40 + (i % 5) * 10)
                let alignment: FlexAlign? = i % 2 == 0 ? .center : nil
                return FlexLayout.Item(basis: basis, grow: grow, shrink: 1, minMain: minimum, maxMain: maximum, align: alignment)
            }
            var c=FlexLayout.Config();c.mainLimit=120;c.exactMain=true;c.crossLimit=180;c.exactCross=true;c.mainGap=3;c.crossGap=4;c.wrap=wrap;c.reverseMain=reverse;c.reverseCross=reverse
            let measure:(Int,Double)->Double={i,size in Double(10+i%3)*100/max(1,size)}
            let native=FlexLayout.legacyLayout(items:items,config:c,measureCross:measure)
            var measurements:[Double]=[]
            let shared=SharedLayout.layout(items:items,config:c) {i,size in measurements.append(size);return measure(i,size)}
            XCTAssertEqual(measurements.count,count);XCTAssertEqual(shared.mainSize,native.mainSize,accuracy:0.0001);XCTAssertEqual(shared.crossSize,native.crossSize,accuracy:0.0001)
            for (a,b) in zip(shared.boxes,native.boxes) {XCTAssertEqual(a.main,b.main,accuracy:0.0001);XCTAssertEqual(a.cross,b.cross,accuracy:0.0001);XCTAssertEqual(a.mainSize,b.mainSize,accuracy:0.0001);XCTAssertEqual(a.crossSize,b.crossSize,accuracy:0.0001)}
        }}}
    }
    func testCrossingProfile() {
        let items=(0..<20).map {_ in FlexLayout.Item(basis:20,grow:1)}
        var c=FlexLayout.Config();c.mainLimit=400;c.exactMain=true
        for _ in 0..<20 {_ = SharedLayout.layout(items:items,config:c) {_,_ in 20}}
        let start=ProcessInfo.processInfo.systemUptime
        for _ in 0..<200 {_ = SharedLayout.layout(items:items,config:c) {_,_ in 20}}
        let shared=(ProcessInfo.processInfo.systemUptime-start)*1000/200
        let oldStart=ProcessInfo.processInfo.systemUptime
        for _ in 0..<200 {_ = FlexLayout.legacyLayout(items:items,config:c,measureCross:{_,_ in 20})}
#if DEBUG
        let mode="debug"
#else
        let mode="release"
#endif
        print("LAYOUT_PROFILE swift \(mode) 20 items: shared=\(shared)ms native=\((ProcessInfo.processInfo.systemUptime-oldStart)*1000/200)ms; two batched FFI calls, 20 native measurements")
    }
    func testPublicPrimitivePolicyMatchesLegacy() throws {
        let paths=["M0 0h10v10z","M0 0 A10 10 0 0 1 20 0"]
        let a=try IconGeometry.parse(paths),b=try IconGeometry.legacyParse(paths)
        XCTAssertEqual(a.commands.count,b.commands.count)
        for (x,y) in zip(a.commands,b.commands) {XCTAssertEqual(x.kind,y.kind);for (u,v) in zip(x.values,y.values) {XCTAssertEqual(u,v,accuracy:0.0001)}}
        let tokens:JSONRecord=["colors":.object(["rc-accent":.string("#123456")]),"recipes":.object(["rc-button":.object(["base":.object(["foreground":.string("rc-accent")])])])]
        let theme=try DocumentTheme().merging(tokens),legacy=try DocumentTheme().legacyMerging(tokens)
        XCTAssertEqual(theme,legacy);XCTAssertEqual(try theme.expand("rc-button font-bold"),try legacy.legacyExpand("rc-button font-bold"))
    }
}
