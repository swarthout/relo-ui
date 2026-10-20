import XCTest
import UIKit
import ReloRustInternal

private final class UIKitLayoutMeasurer: LayoutMeasurer, @unchecked Sendable {
    func measure(request: LayoutMeasureRequest) throws -> LayoutMetrics {
        precondition(Thread.isMainThread)
        return try MainActor.assumeIsolated {
            let label = UILabel()
            label.font = .systemFont(ofSize: 16)
            label.numberOfLines = 0
            label.text = String(repeating: "Native text wraps at its allocated width. ", count: 8)
            let available: CGFloat
            if case .definite(let value) = request.availableWidth { available = CGFloat(value) }
            else { available = .greatestFiniteMagnitude }
            let width = request.knownWidth.map(CGFloat.init) ?? available
            let measured = label.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
            return LayoutMetrics(width: Float(measured.width), height: Float(measured.height),
                                 firstBaseline: Float(min(measured.height, label.font.ascender)))
        }
    }
}

final class LayoutProbeTests: XCTestCase {
    @MainActor func testSharedLayoutUsesUIKitWrappingMeasurements() throws {
        let description = #"{"key":"root","style":{"width":{"percent":1}},"children":[{"key":"text","measurable":true}]}"#
        func layout(_ width: Float) throws -> [String: Any] {
            let result = try probeLayout(description: description, width: width, height: nil,
                                         measurer: UIKitLayoutMeasurer())
            return try JSONSerialization.jsonObject(with: Data(result.utf8)) as! [String: Any]
        }
        let narrow = try layout(160)
        let wide = try layout(320)
        let narrowFrame = (narrow["frames"] as! [String: [String: Double]])["text"]!
        let wideFrame = (wide["frames"] as! [String: [String: Double]])["text"]!
        XCTAssertEqual(narrowFrame["width"], 160)
        XCTAssertEqual(wideFrame["width"], 320)
        XCTAssertGreaterThan(narrowFrame["height"]!, wideFrame["height"]!)
        XCTAssertGreaterThan((narrow["work"] as! [String: Int])["measurements"]!, 0)
    }
}
