import UIKit
import ReloUIComponents
import ReloUI

struct MapProps: Codable, Equatable { let latitude, longitude, latitudeDelta, longitudeDelta: Double }
struct MapFit: Codable { let latitude, longitude, span: Double }
struct RatingProps: Codable { let value: Double; let label: String }

@MainActor final class MapAdapter: NativeViewAdapter {
    typealias Props = MapProps
    let map = IllustratedMapView(); var view: UIView { map }
    static func validate(_ props: Props) throws {
        guard (-90...90).contains(props.latitude), (-180...180).contains(props.longitude), props.latitudeDelta > 0, props.latitudeDelta <= 180, props.longitudeDelta > 0, props.longitudeDelta <= 360 else { throw ReloError(code: "invalidArguments", message: "Invalid map region") }
    }
    func update(_ props: Props) { map.update(props) }
    func sizeThatFits(_ proposal: CGSize) -> CGSize? {
        CGSize(width: proposal.width.isFinite && proposal.width < 1_000_000_000 ? proposal.width : 320,
               height: proposal.height.isFinite && proposal.height < 1_000_000_000 ? proposal.height : 240)
    }
    func fit(_ value: MapFit) throws { guard (-90...90).contains(value.latitude), (-180...180).contains(value.longitude), value.span > 0, value.span <= 180 else { throw ReloError(code: "invalidArguments", message: "Invalid map region") }; map.fit(value) }
}

@MainActor final class RatingAdapter: NativeViewAdapter {
    typealias Props = RatingProps
    let label = UILabel(); var view: UIView { label }
    init() { label.textColor = UIColor(red: 0.68, green: 0.44, blue: 0, alpha: 1); label.font = .preferredFont(forTextStyle: .title3); label.adjustsFontForContentSizeCategory = true }
    static func validate(_ props: Props) throws { guard (0...5).contains(props.value) else { throw ReloError(code: "invalidArguments", message: "Rating outside range") } }
    func update(_ props: Props) { label.text = String(repeating: "★", count: Int(props.value.rounded())); label.accessibilityLabel = props.label }
}

final class IllustratedMapView: UIView {
    private var props: MapProps?, offset = CGPoint.zero, previous = CGPoint.zero
    override init(frame: CGRect) { super.init(frame: frame); isAccessibilityElement = true; backgroundColor = UIColor(red: 0.94, green: 0.93, blue: 0.91, alpha: 1) }
    required init?(coder: NSCoder) { fatalError() }
    func update(_ props: MapProps) { if self.props != props { self.props = props; offset = .zero; refreshAccessibility(); setNeedsDisplay() } }
    func fit(_ value: MapFit) { props = MapProps(latitude: value.latitude, longitude: value.longitude, latitudeDelta: value.span, longitudeDelta: value.span); offset = .zero; refreshAccessibility(); setNeedsDisplay() }
    private func refreshAccessibility() { accessibilityLabel = "Demo map, \(props?.latitude ?? 0), \(props?.longitude ?? 0). Drag to pan; Recenter resets the view."; accessibilityTraits = .allowsDirectInteraction }
    override func draw(_ rect: CGRect) {
        guard let context = UIGraphicsGetCurrentContext() else { return }
        UIColor(red: 0.94, green: 0.93, blue: 0.91, alpha: 1).setFill(); context.fill(rect)
        context.saveGState(); context.translateBy(x: offset.x.truncatingRemainder(dividingBy: 100), y: offset.y.truncatingRemainder(dividingBy: 120))
        for column in -2...6 { for row in -2...10 { ((column + row) % 3 == 0 ? UIColor(red: 0.85, green: 0.89, blue: 0.81, alpha: 1) : UIColor(red: 0.89, green: 0.87, blue: 0.83, alpha: 1)).setFill(); UIBezierPath(roundedRect: CGRect(x: CGFloat(column) * 100 + 8, y: CGFloat(row) * 120 + 8, width: 78, height: 92), cornerRadius: 8).fill() } }
        UIColor.white.setStroke(); for row in -2...10 { let path = UIBezierPath(); path.lineWidth = 12; path.move(to: CGPoint(x: -200, y: CGFloat(row)*120)); path.addLine(to: CGPoint(x: bounds.width+200, y: CGFloat(row)*120)); path.stroke() }; for column in -2...6 { let path = UIBezierPath(); path.lineWidth = 8; path.move(to: CGPoint(x: CGFloat(column)*100, y: -200)); path.addLine(to: CGPoint(x: CGFloat(column)*100, y: bounds.height+200)); path.stroke() }; context.restoreGState()
        UIColor(red: 0.8, green: 0.87, blue: 0.86, alpha: 1).setFill(); let river = UIBezierPath(); river.move(to: CGPoint(x: bounds.width*0.78, y: 0)); river.addCurve(to: CGPoint(x: bounds.width*0.62, y: bounds.height), controlPoint1: CGPoint(x: bounds.width*0.45, y: bounds.height*0.3), controlPoint2: CGPoint(x: bounds.width*0.95, y: bounds.height*0.65)); river.addLine(to: CGPoint(x: bounds.width, y: bounds.height)); river.addLine(to: CGPoint(x: bounds.width, y: 0)); river.close(); river.fill()
        let marker = CGPoint(x: bounds.width*0.42 + offset.x, y: bounds.height*0.48 + offset.y); UIColor(red: 0.08, green: 0.42, blue: 0.32, alpha: 0.2).setFill(); UIBezierPath(ovalIn: CGRect(x: marker.x-28, y: marker.y-28, width: 56, height: 56)).fill(); UIColor.white.setFill(); UIBezierPath(ovalIn: CGRect(x: marker.x-13, y: marker.y-13, width: 26, height: 26)).fill(); UIColor(red: 0.08, green: 0.42, blue: 0.32, alpha: 1).setFill(); UIBezierPath(ovalIn: CGRect(x: marker.x-9, y: marker.y-9, width: 18, height: 18)).fill()
    }
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) { previous = touches.first?.location(in: self) ?? .zero }
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) { guard let point = touches.first?.location(in: self) else { return }; offset.x += point.x - previous.x; offset.y += point.y - previous.y; previous = point; setNeedsDisplay() }
}

@MainActor func registerDemoComponents(_ runtime: ReloUI, screen: String) {
    if screen.hasPrefix("components-") { ReloUIComponents.install(into: runtime) }
    if screen == "map" || screen == "shared-hotel-details" { runtime.viewComponent("Map") { _ in MapAdapter() }.command("fit") { adapter, value in try adapter.fit(value); return [String: String]() } }
    if screen == "shared-explore" || screen == "shared-hotel-details" { _ = runtime.viewComponent("NativeRating") { _ in RatingAdapter() } }
    if screen.hasPrefix("steam-") {
        _ = runtime.viewComponent("SteamChrome") { emit in SteamChromeAdapter(emit: emit) }
            .event("back").event("search").event("menu").event("store").event("community")
    }
}
