import XCTest
import UIKit
import ReloRustInternal

private final class UIKitLayoutMeasurer: LayoutProbeMeasurer, @unchecked Sendable {
    func measure(request: String) throws -> String {
        precondition(Thread.isMainThread)
        return try MainActor.assumeIsolated {
            let value = try JSONSerialization.jsonObject(with: Data(request.utf8)) as! [String: Any]
            let label = UILabel()
            label.font = .systemFont(ofSize: 16)
            label.numberOfLines = 0
            label.text = String(repeating: "Native text wraps at its allocated width. ", count: 8)
            let available = (value["availableWidth"] as? [String: Any])?["definite"] as? Double
            let width = (value["knownWidth"] as? Double) ?? available ?? Double.greatestFiniteMagnitude
            let measured = label.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
            let metrics: [String: Any] = ["width": measured.width, "height": measured.height,
                                         "firstBaseline": min(measured.height, label.font.ascender)]
            return String(data: try JSONSerialization.data(withJSONObject: metrics), encoding: .utf8)!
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
