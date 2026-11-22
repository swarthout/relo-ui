#if canImport(UIKit)
import UIKit
import ReloCore

@MainActor final class PathIconView: UIView {
    var geometry: IconGeometry? { didSet { if geometry != oldValue { setNeedsDisplay() } } }
    var viewBox: [Double] = [0, 0, 24, 24]
    var strokeWidth: CGFloat = 2, drawsFill = false, drawsStroke = true, evenOdd = false
    var lineCap: CGLineCap = .round, lineJoin: CGLineJoin = .round
    override var tintColor: UIColor! { didSet { setNeedsDisplay() } }
    override init(frame: CGRect) { super.init(frame: frame); isOpaque = false; contentMode = .redraw; clipsToBounds = true }
    required init?(coder: NSCoder) { fatalError() }
    override func sizeThatFits(_ size: CGSize) -> CGSize { CGSize(width: 24, height: 24) }
    override func draw(_ rect: CGRect) {
        guard let context = UIGraphicsGetCurrentContext(), let geometry, bounds.width > 0, bounds.height > 0 else { return }
        context.saveGState(); defer { context.restoreGState() }
        context.clip(to: bounds)
        let scale = min(bounds.width / viewBox[2], bounds.height / viewBox[3])
        context.translateBy(x: (bounds.width - viewBox[2] * scale) / 2, y: (bounds.height - viewBox[3] * scale) / 2)
        context.scaleBy(x: scale, y: scale); context.translateBy(x: -viewBox[0], y: -viewBox[1])
        let path = CGMutablePath()
        for command in geometry.commands {
            let a = command.values
            switch command.kind {
            case .move: path.move(to: CGPoint(x: a[0], y: a[1]))
            case .line: path.addLine(to: CGPoint(x: a[0], y: a[1]))
            case .cubic: path.addCurve(to: CGPoint(x: a[4], y: a[5]), control1: CGPoint(x: a[0], y: a[1]), control2: CGPoint(x: a[2], y: a[3]))
            case .quadratic: path.addQuadCurve(to: CGPoint(x: a[2], y: a[3]), control: CGPoint(x: a[0], y: a[1]))
            case .close: path.closeSubpath()
            }
        }
        context.setStrokeColor(tintColor.cgColor); context.setFillColor(tintColor.cgColor)
        context.setLineWidth(strokeWidth); context.setLineCap(lineCap); context.setLineJoin(lineJoin); context.setMiterLimit(4)
        context.addPath(path)
        if drawsFill && drawsStroke { context.drawPath(using: evenOdd ? .eoFillStroke : .fillStroke) }
        else if drawsFill { context.drawPath(using: evenOdd ? .eoFill : .fill) }
        else if drawsStroke { context.strokePath() }
    }
}

@MainActor private final class SteppedSlider: UISlider {
    var adjust: ((Double) -> Void)?
    override func accessibilityIncrement() { adjust?(1) }
    override func accessibilityDecrement() { adjust?(-1) }
}

@MainActor final class RangeControl: UIControl {
    let first: UISlider = SteppedSlider(), second: UISlider = SteppedSlider()
    var onChange: ((JSONValue) -> Void)?
    var step: Double = 1, multiple = false
    override init(frame: CGRect) {
        super.init(frame: frame); addSubview(first); addSubview(second)
        isOpaque = false
        for slider in [first, second] { slider.minimumTrackTintColor = .clear; slider.maximumTrackTintColor = .clear }
        first.addTarget(self, action: #selector(changed(_:)), for: .valueChanged)
        second.addTarget(self, action: #selector(changed(_:)), for: .valueChanged)
    }
    required init?(coder: NSCoder) { fatalError() }
    func update(_ props: [String: JSONValue]) {
        let min = Float(props["min"]?.number ?? 0), max = Float(props["max"]?.number ?? 100)
        step = props["step"]?.number ?? 1
        let values = props["value"]?.array ?? [props["value"] ?? .number(Double(min))]
        multiple = values.count == 2; second.isHidden = !multiple
        for slider in [first, second] { slider.minimumValue = min; slider.maximumValue = max; slider.isEnabled = props["enabled"]?.bool != false }
        for slider in [first, second] { (slider as? SteppedSlider)?.adjust = { [weak self, weak slider] sign in guard let self, let slider else { return }; slider.value += Float(self.step * sign); self.changed(slider) } }
        first.value = Float(values[0].number ?? Double(min)); second.value = Float(values.last?.number ?? Double(max))
        first.accessibilityValue=String(values[0].number ?? Double(min));second.accessibilityValue=String(values.last?.number ?? Double(max))
        first.accessibilityLabel = (props["label"]?.string ?? "Value") + (multiple ? ", minimum" : "")
        second.accessibilityLabel = (props["label"]?.string ?? "Value") + ", maximum"
        setNeedsDisplay()
    }
    func setThumb(background: UIColor, border: UIColor) {
        let image = UIGraphicsImageRenderer(size: CGSize(width: 18, height: 18)).image { _ in
            let circle = UIBezierPath(ovalIn: CGRect(x: 1, y: 1, width: 16, height: 16)); background.setFill(); circle.fill(); border.setStroke(); circle.lineWidth = 1; circle.stroke()
        }
        for slider in [first, second] { slider.setThumbImage(image, for: .normal); slider.setThumbImage(image, for: .highlighted) }
    }
    @objc private func changed(_ slider: UISlider) {
        let minimum = Double(slider.minimumValue)
        var value = minimum + ((Double(slider.value) - minimum) / step).rounded() * step
        value = min(Double(slider.maximumValue), max(minimum, value))
        if multiple { value = slider === first ? min(value, Double(second.value)) : max(value, Double(first.value)) }
        slider.value = Float(value)
        setNeedsDisplay()
        onChange?(multiple ? .array([.number(Double(first.value)), .number(Double(second.value))]) : .number(value))
    }
    override func sizeThatFits(_ size: CGSize) -> CGSize { CGSize(width: size.width.isFinite && size.width < 1e9 ? size.width : 200, height: 44) }
    override func layoutSubviews() { super.layoutSubviews(); first.frame = bounds; second.frame = bounds; setNeedsDisplay() }
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard isUserInteractionEnabled, bounds.contains(point), first.isEnabled else { return nil }
        if !multiple { return first }
        func center(_ slider: UISlider) -> CGFloat { slider.thumbRect(forBounds: slider.bounds, trackRect: slider.trackRect(forBounds: slider.bounds), value: slider.value).midX }
        return abs(point.x - center(first)) <= abs(point.x - center(second)) ? first : second
    }
    override func draw(_ rect: CGRect) {
        let track = first.trackRect(forBounds: bounds)
        let base = CGRect(x: track.minX, y: bounds.midY - 2, width: track.width, height: 4)
        tintColor.withAlphaComponent(0.15).setFill(); UIBezierPath(roundedRect: base, cornerRadius: 2).fill()
        let low = multiple ? first.thumbRect(forBounds: bounds, trackRect: track, value: first.value).midX : track.minX
        let high = (multiple ? second : first).thumbRect(forBounds: bounds, trackRect: track, value: multiple ? second.value : first.value).midX
        tintColor.setFill(); UIBezierPath(roundedRect: CGRect(x: low, y: bounds.midY - 2, width: max(0, high - low), height: 4), cornerRadius: 2).fill()
    }
}

@MainActor final class ScrollbarView: UIControl {
    var logicalValue: Double = 0
    var value: Double = 0, fraction: Double = 1, horizontal = false
    var change: ((Double) -> Void)?
    override init(frame: CGRect) { super.init(frame: frame); isOpaque = false; isAccessibilityElement = true; accessibilityTraits = .adjustable; addGestureRecognizer(UIPanGestureRecognizer(target: self, action: #selector(drag(_:)))) }
    required init?(coder: NSCoder) { fatalError() }
    func update(_ props: [String: JSONValue]) { value = props["value"]?.number ?? 0;logicalValue=value; fraction = props["thumbFraction"]?.number ?? 1; horizontal = props["axis"]?.string == "horizontal"; isEnabled = props["enabled"]?.bool != false; accessibilityValue = "\(Int(value * 100))%"; setNeedsDisplay() }
    private func adjusted(_ value: Double) { guard isEnabled else { return }; change?(max(0, min(1, value))) }
    override func accessibilityIncrement() { adjusted(logicalValue + 0.05) }
    override func accessibilityDecrement() { adjusted(logicalValue - 0.05) }
    @objc private func drag(_ recognizer: UIPanGestureRecognizer) { let location = recognizer.location(in: self), extent = horizontal ? bounds.width : bounds.height; let thumb = max(16, extent * fraction); adjusted(Double(((horizontal ? location.x : location.y) - thumb / 2) / max(1, extent - thumb))) }
    override func sizeThatFits(_ size: CGSize) -> CGSize { horizontal ? CGSize(width: size.width.isFinite && size.width < 1e9 ? size.width : 200, height: 4) : CGSize(width: 4, height: size.height.isFinite && size.height < 1e9 ? size.height : 200) }
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool { bounds.insetBy(dx: horizontal ? 0 : -20, dy: horizontal ? -20 : 0).contains(point) }
    override func draw(_ rect: CGRect) { let extent = horizontal ? bounds.width : bounds.height, thumb = max(16, extent * fraction), offset = CGFloat(value) * max(0, extent - thumb); let rect = horizontal ? CGRect(x: offset, y: max(0, bounds.height - 4), width: min(extent, thumb), height: 4) : CGRect(x: max(0, bounds.width - 4), y: offset, width: 4, height: min(extent, thumb)); tintColor.setFill(); UIBezierPath(roundedRect: rect, cornerRadius: 2).fill() }
}

@MainActor final class MeterView: UIView {
    let progress = UIProgressView(progressViewStyle: .default), spinner = UIActivityIndicatorView(style: .medium)
    override init(frame: CGRect) { super.init(frame: frame); addSubview(progress); addSubview(spinner); isAccessibilityElement = true }
    required init?(coder: NSCoder) { fatalError() }
    func update(_ props: [String: JSONValue]) {
        let value = props["value"]?.number, minimum = props["min"]?.number ?? 0, maximum = props["max"]?.number ?? 100
        progress.isHidden = value == nil; spinner.isHidden = value != nil
        if let value { spinner.stopAnimating(); progress.progress = Float((value - minimum) / (maximum - minimum)); accessibilityValue = "\(Int(progress.progress * 100))%" }
        else { if UIAccessibility.isReduceMotionEnabled { spinner.stopAnimating(); spinner.isHidden = true; progress.isHidden = false; progress.progress = 0.5 } else { spinner.startAnimating() }; accessibilityValue = "In progress" }
        accessibilityLabel = props["label"]?.string
    }
    override func sizeThatFits(_ size: CGSize) -> CGSize { CGSize(width: size.width.isFinite && size.width < 1e9 ? size.width : 200, height: spinner.isHidden ? 8 : 24) }
    override func layoutSubviews() { super.layoutSubviews(); progress.frame = CGRect(x: 0, y: (bounds.height - 4) / 2, width: bounds.width, height: 4); spinner.center = CGPoint(x: bounds.midX, y: bounds.midY) }
}

@MainActor final class RichTextView: UITextView, UITextViewDelegate {
    var onLink: ((String) -> Void)?
    override init(frame: CGRect, textContainer: NSTextContainer?) {
        super.init(frame: frame, textContainer: textContainer); delegate = self; isEditable = false; isScrollEnabled = false; backgroundColor = .clear; textContainerInset = .zero; self.textContainer.lineFragmentPadding = 0; adjustsFontForContentSizeCategory = true
    }
    required init?(coder: NSCoder) { fatalError() }
    func update(_ props: [String: JSONValue], font: UIFont, color: UIColor) {
        let text = NSMutableAttributedString()
        let runs = props["runs"]?.array.flatMap { $0.isEmpty ? nil : $0 } ?? [.object(["text": props["text"] ?? .string("")])]
        for run in runs {
            guard let object = run.object else { continue }
            var runFont = font
            if object["code"]?.bool == true { runFont = UIFont.monospacedSystemFont(ofSize: font.pointSize, weight: .regular) }
            else {
                var traits: UIFontDescriptor.SymbolicTraits = []
                if object["bold"]?.bool == true { traits.insert(.traitBold) }; if object["italic"]?.bool == true { traits.insert(.traitItalic) }
                if let descriptor = font.fontDescriptor.withSymbolicTraits(traits) { runFont = UIFont(descriptor: descriptor, size: font.pointSize) }
            }
            var attributes: [NSAttributedString.Key: Any] = [.font: runFont, .foregroundColor: color]
            if let link = object["url"]?.string { attributes[.link] = link }
            text.append(NSAttributedString(string: object["text"]?.string ?? "", attributes: attributes))
        }
        if attributedText != text { attributedText = text }
    }
    func textView(_ textView: UITextView, shouldInteractWith URL: URL, in characterRange: NSRange, interaction: UITextItemInteraction) -> Bool { onLink?(URL.absoluteString); return false }
}

@MainActor protocol FocusGroupProviding { var preferredFocusTarget: UIView? { get } }

@MainActor private final class PresentationView: UIView {
    weak var panel: UIView?
    var passthrough = false
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool { !passthrough || panel?.frame.contains(point) == true }
}

/// Child-controller containment with an attachment-owned presentation surface.
@MainActor final class PopupSurface: UIViewController, UIGestureRecognizerDelegate {
    var motionGeometry:(()->Void)?
    let panel = UIView(), backdrop = UIControl()
    let scroll = UIScrollView()
    weak var returnFocus: UIView?
    var keyboardFrame: CGRect = .null
    var keyboardObserver: NSObjectProtocol?
    var body: UIView?, mode = "modal", side = "bottom", anchor: UIView?, dismissible = true
    private var layoutBody: ((CGFloat) -> CGFloat)?
    var requestClose: (() -> Void)?
    var detents: [Double] = [], detent = 0, dragFrame = CGRect.zero, availableHeight: CGFloat = 1
    var requestDetent: ((Int) -> Void)?
    private var focusLink: CADisplayLink?
    private var focusFrames = 0
    private var dismissing = false
    func beginDismissal() {
        guard !dismissing else { return }; dismissing = true; cancelInitialFocus()
        view.endEditing(true); body?.isUserInteractionEnabled = false; body?.accessibilityElementsHidden = true
        backdrop.isEnabled = false
        if mode != "notification" { (anchor ?? returnFocus)?.becomeFirstResponder() }
    }
    private weak var focusBody: UIView?
    func cancelInitialFocus() { focusLink?.invalidate(); focusLink = nil; focusBody = nil }
    @objc private func focusAfterFrame(_ link: CADisplayLink) {
        focusFrames -= 1; guard focusFrames <= 0 else { return }
        let expected = focusBody; cancelInitialFocus()
        guard parent != nil, let body, body === expected, mode != "notification", firstResponder(view) == nil else { return }
        view.layoutIfNeeded()
        let started = ReloPerformance.begin("popup.initialFocus")
        firstFocusable(body)?.becomeFirstResponder()
        ReloPerformance.end("popup.initialFocus", started)
    }

    override func loadView() {
        let surface = PresentationView(); surface.panel = panel; view = surface; view.accessibilityViewIsModal = true
        backdrop.backgroundColor = UIColor.black.withAlphaComponent(0.1); view.addSubview(backdrop); view.addSubview(panel)
        backdrop.addTarget(self, action: #selector(close), for: .touchUpInside)
        panel.backgroundColor = .clear
        panel.addSubview(scroll)
        let pan = UIPanGestureRecognizer(target: self, action: #selector(drag(_:))); pan.delegate = self; panel.addGestureRecognizer(pan)
    }
    @objc func close() { if dismissible { requestClose?() } }
    override func accessibilityPerformEscape() -> Bool { guard dismissible else { return false }; close(); return true }
    override var keyCommands: [UIKeyCommand]? { mode == "notification" ? nil : [UIKeyCommand(title: "Close", action: #selector(close), input: UIKeyCommand.inputEscape), UIKeyCommand(input: "\t", modifierFlags: [], action: #selector(nextFocus(_:))), UIKeyCommand(input: "\t", modifierFlags: [.shift], action: #selector(nextFocus(_:)))] }
    private func focusable(_ root: UIView) -> [UIView] { guard !root.isHidden, root.alpha > 0.01, root.isUserInteractionEnabled, (root as? UIControl)?.isEnabled != false else { return [] }; if let preferred = (root as? any FocusGroupProviding)?.preferredFocusTarget { return [preferred] }; return (root.canBecomeFirstResponder ? [root] : []) + root.subviews.flatMap(focusable) }
    private func firstResponder(_ root: UIView) -> UIView? {
        if root.isFirstResponder { return root }
        for child in root.subviews { if let responder = firstResponder(child) { return responder } }
        return nil
    }
    private func firstFocusable(_ root: UIView) -> UIView? {
        guard !root.isHidden, root.alpha > 0.01, root.isUserInteractionEnabled, (root as? UIControl)?.isEnabled != false else { return nil }
        if let preferred = (root as? any FocusGroupProviding)?.preferredFocusTarget { return preferred }
        if root.canBecomeFirstResponder { return root }
        for child in root.subviews { if let target = firstFocusable(child) { return target } }
        return nil
    }
    @objc private func nextFocus(_ command: UIKeyCommand) {
        guard let body else { return }; let targets = focusable(body); guard !targets.isEmpty else { return }
        let index = targets.firstIndex(where: \.isFirstResponder) ?? -1
        let next = command.modifierFlags.contains(.shift) ? (index + targets.count - 1) % targets.count : (index + 1) % targets.count
        targets[next].becomeFirstResponder()
    }
    func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool { guard mode == "edge", dismissible || !detents.isEmpty, let pan = recognizer as? UIPanGestureRecognizer else { return false }; let v = pan.velocity(in: panel); if side == "left" || side == "right" { return abs(v.x) > abs(v.y) }; return abs(v.y) > abs(v.x) && scroll.contentOffset.y <= 0 }
    @objc private func drag(_ recognizer: UIPanGestureRecognizer) {
        let delta = recognizer.translation(in: panel), velocity = recognizer.velocity(in: panel)
        let distance = side == "bottom" ? delta.y : side == "top" ? -delta.y : side == "right" ? delta.x : -delta.x
        let speed = side == "bottom" ? velocity.y : side == "top" ? -velocity.y : side == "right" ? velocity.x : -velocity.x
        if recognizer.state == .began { dragFrame = panel.frame }
        if !detents.isEmpty, ["top", "bottom"].contains(side) {
            if recognizer.state == .changed {
                let height = max(44, min(availableHeight, dragFrame.height - distance))
                panel.frame = CGRect(x: dragFrame.minX, y: side == "bottom" ? dragFrame.maxY - height : dragFrame.minY, width: dragFrame.width, height: height); scroll.frame = panel.bounds
            } else if recognizer.state == .ended {
                if detent == 0, dismissible, distance > 80 || speed > 800 { close() }
                else {
                    let fraction = Double(panel.frame.height / availableHeight)
                    var target = detents.indices.min(by: { abs(detents[$0] - fraction) < abs(detents[$1] - fraction) }) ?? detent
                    if abs(speed) > 800 { target = min(detents.count - 1, max(0, detent + (speed < 0 ? 1 : -1))) }
                    if target != detent { requestDetent?(target) }
                }
                view.setNeedsLayout()
            } else if recognizer.state == .cancelled { view.setNeedsLayout() }
        } else if recognizer.state == .ended, distance > 80 || speed > 800 { close() }
    }
    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews(); backdrop.frame = view.bounds
        guard let body, let layoutBody else { return }
        var safe = view.bounds.inset(by: view.safeAreaInsets)
        if !keyboardFrame.isNull { let local = view.convert(keyboardFrame, from: nil); if local.intersects(safe) { safe.size.height = max(1, local.minY - safe.minY - 8) } }
        availableHeight = max(1, safe.height - 16)
        let sideEdge = (mode == "edge" || mode == "notification") && (side == "left" || side == "right")
        let width = sideEdge ? min(320, safe.width * 0.85) : min(mode == "anchored" ? 320 : 512, max(1, safe.width - 32))
        var contentHeight = layoutBody(width)
        var measured = CGSize(width: width, height: min(max(1, contentHeight), max(1, safe.height - 32)))
        var origin = CGPoint(x: safe.midX - measured.width / 2, y: safe.midY - measured.height / 2)
        if mode == "edge", !detents.isEmpty, detents.indices.contains(detent) { measured.height = availableHeight * detents[detent]; contentHeight = max(contentHeight, measured.height) }
        if mode == "edge" || mode == "notification" {
            if side == "top" { origin.y = safe.minY } else if side == "bottom" { origin.y = safe.maxY - measured.height }
            else { measured.height = safe.height; origin.x = side == "left" ? safe.minX : safe.maxX - measured.width; origin.y = safe.minY }
        } else if mode == "anchored", let anchor, anchor.window === view.window {
            let rect = anchor.convert(anchor.bounds, to: view)
            origin = CGPoint(x: rect.minX, y: rect.maxY + 8)
            if side == "top" { origin.y = rect.minY - measured.height - 8 }
            if side == "left" { origin = CGPoint(x: rect.minX - measured.width - 8, y: rect.minY) }
            if side == "right" { origin = CGPoint(x: rect.maxX + 8, y: rect.minY) }
            if origin.y + measured.height > safe.maxY { origin.y = rect.minY - measured.height - 8 }
            if origin.y < safe.minY { origin.y = rect.maxY + 8 }
            if origin.x + measured.width > safe.maxX { origin.x = rect.minX - measured.width - 8 }
            if origin.x < safe.minX { origin.x = rect.maxX + 8 }
            origin.x = min(max(safe.minX + 8, origin.x), safe.maxX - measured.width - 8); origin.y = min(max(safe.minY + 8, origin.y), safe.maxY - measured.height - 8)
        }
        panel.bounds=CGRect(origin:.zero,size:measured);panel.center=CGPoint(x:origin.x+measured.width/2,y:origin.y+measured.height/2); scroll.frame = panel.bounds; scroll.contentSize = CGSize(width: measured.width, height: max(measured.height, contentHeight)); body.frame = CGRect(x: 0, y: 0, width: measured.width, height: max(measured.height, contentHeight))
        backdrop.isHidden = mode == "notification"; (view as? PresentationView)?.passthrough = mode == "notification"; view.accessibilityViewIsModal = mode != "notification"
        backdrop.backgroundColor = mode == "anchored" ? .clear : UIColor.black.withAlphaComponent(0.1)
        motionGeometry?()
    }
    func mount(_ body: UIView, in owner: UIViewController, layout: @escaping (CGFloat) -> CGFloat) {
        loadViewIfNeeded(); layoutBody = layout
        if self.body !== body { self.body?.removeFromSuperview(); self.body = body; scroll.addSubview(body) }
        if parent == nil {
            let captureStart = ReloPerformance.begin("popup.captureFocus")
            returnFocus = firstResponder(owner.view)
            ReloPerformance.end("popup.captureFocus", captureStart)
            owner.addChild(self); owner.view.addSubview(view); view.frame = owner.view.bounds; view.autoresizingMask = [.flexibleWidth, .flexibleHeight]; didMove(toParent: owner)
            keyboardObserver = NotificationCenter.default.addObserver(forName: UIResponder.keyboardWillChangeFrameNotification, object: nil, queue: .main) { [weak self] notice in let frame = (notice.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect) ?? .null; MainActor.assumeIsolated { self?.keyboardFrame = frame; self?.view.setNeedsLayout() } }
            if mode != "notification" {
                // Commit the panel before first-responder/keyboard startup. A native
                // cold keyboard must not hold the initial visible response in this patch.
                cancelInitialFocus(); focusBody = body; focusFrames = 2
                let link = CADisplayLink(target: self, selector: #selector(focusAfterFrame(_:)))
                link.preferredFramesPerSecond = 60; link.add(to: .main, forMode: .common); focusLink = link
                UIAccessibility.post(notification: .screenChanged, argument: body)
            }
        }
        owner.view.bringSubviewToFront(view); view.setNeedsLayout()
    }
    func resumeInteraction() { dismissing=false; body?.isUserInteractionEnabled=true;body?.accessibilityElementsHidden=false;backdrop.isEnabled=true }
    func unmount() {
        cancelInitialFocus()
        guard parent != nil else { return }; let returnTarget = anchor ?? returnFocus
        if let keyboardObserver { NotificationCenter.default.removeObserver(keyboardObserver); self.keyboardObserver = nil }
        view.endEditing(true); if mode != "notification" { returnTarget?.becomeFirstResponder() }
        willMove(toParent: nil); view.removeFromSuperview(); removeFromParent()
        if mode != "notification" { UIAccessibility.post(notification: .screenChanged, argument: returnTarget) }
    }
}
#endif
