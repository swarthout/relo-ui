#if canImport(UIKit)
import UIKit
import ReloUIKit

extension ReloUIComponents {
    @MainActor static func installViews(into runtime: ViewRuntime) {
        runtime.viewComponent("RcNativeOTP") { OTPAdapter(emit: $0) }.hostingChildren(maximum: 1).event("change").event("complete")
        runtime.viewComponent("RcNativeTimer") { TimerAdapter(emit: $0) }.event("change")
    }
}

private struct OTPProps: Decodable {
    let value: String, label: String
    let length: Int?
    let enabled: Bool?
    let pattern: String?
    let gap: Double?
    let radius: Double?
    let validationMessage: String?
}

@MainActor private final class OTPView: UIView, UITextFieldDelegate {
    let editor = UITextField()
    let childContainer = UIView(), glyphs = OTPGlyphView()
    var emit: (String, JSONValue) -> Void
    var props: OTPProps?
    init(emit: @escaping (String, JSONValue) -> Void) {
        self.emit = emit; super.init(frame: .zero)
        addSubview(childContainer); addSubview(glyphs); addSubview(editor); glyphs.owner = self; glyphs.isUserInteractionEnabled = false; childContainer.isUserInteractionEnabled = false; editor.delegate = self; editor.keyboardType = .numberPad; editor.textContentType = .oneTimeCode
        editor.textColor = .clear; editor.backgroundColor = .clear; editor.tintColor = .clear
        editor.addTarget(self, action: #selector(changed), for: .editingChanged)
        isAccessibilityElement = true; editor.accessibilityElementsHidden = true
    }
    required init?(coder: NSCoder) { fatalError() }
    override func accessibilityActivate() -> Bool { editor.becomeFirstResponder() }
    override func layoutSubviews() { super.layoutSubviews(); childContainer.frame = bounds; childContainer.subviews.first?.frame = childContainer.bounds; glyphs.frame = bounds; editor.frame = bounds; glyphs.setNeedsDisplay() }
    override var tintColor: UIColor! { didSet { glyphs.setNeedsDisplay() } }
    func update(_ next: OTPProps) {
        props = next; editor.isEnabled = next.enabled ?? true
        editor.keyboardType = next.pattern == "alphanumeric" ? .asciiCapable : .numberPad
        if editor.markedTextRange == nil, editor.text != next.value { editor.text = next.value }
        accessibilityLabel = next.label; accessibilityValue = next.value; accessibilityHint = next.validationMessage
        glyphs.setNeedsDisplay()
    }
    func textField(_ textField: UITextField, shouldChangeCharactersIn range: NSRange, replacementString string: String) -> Bool {
        guard let props, let text = textField.text, let range = Range(range, in: text) else { return false }
        let cleaned = string.filter { $0 != " " && $0 != "-" }
        guard cleaned.unicodeScalars.allSatisfy({ scalar in (48...57).contains(scalar.value) || props.pattern == "alphanumeric" && ((65...90).contains(scalar.value) || (97...122).contains(scalar.value)) }) else { return false }
        let next = text.replacingCharacters(in: range, with: cleaned)
        if next.count > (props.length ?? 6) || cleaned != string { editor.text = String(next.prefix(props.length ?? 6)); changed(); return false }
        return true
    }
    @objc private func changed() {
        guard editor.markedTextRange == nil, let props else { return }
        let value = editor.text ?? ""; accessibilityValue = value; glyphs.setNeedsDisplay()
        emit("change", .object(["value": .string(value)]))
        if value.count == (props.length ?? 6) { emit("complete", .object(["value": .string(value)])) }
    }
    func textFieldDidChangeSelection(_ textField: UITextField) { glyphs.setNeedsDisplay() }
    func textFieldDidBeginEditing(_ textField: UITextField) { glyphs.setNeedsDisplay() }
    func textFieldDidEndEditing(_ textField: UITextField) { glyphs.setNeedsDisplay() }
    func drawGlyphs(_ rect: CGRect) {
        guard let props, let context = UIGraphicsGetCurrentContext() else { return }
        let length = props.length ?? 6, gap = CGFloat(props.gap ?? 8)
        let width = max(0, (bounds.width - CGFloat(length - 1) * gap) / CGFloat(length))
        let characters = Array(editor.text ?? ""), active = min(editor.selectedTextRange.map { editor.offset(from: editor.beginningOfDocument, to: $0.start) } ?? characters.count, length - 1)
        let slots = nativeLayoutParts(in: childContainer, named: "otp-slot")
        let font = UIFontMetrics.default.scaledFont(for: .monospacedSystemFont(ofSize: 14, weight: .medium))
        for index in 0..<length {
            let visualIndex = effectiveUserInterfaceLayoutDirection == .rightToLeft ? length - 1 - index : index
            let fallback = CGRect(x: CGFloat(visualIndex) * (width + gap), y: 6, width: width, height: max(0, bounds.height - 12))
            let box = slots.count == length ? slots[index].convert(slots[index].bounds, to: self) : fallback
            let path = UIBezierPath(roundedRect: box, cornerRadius: props.radius ?? 6)
            context.setStrokeColor((props.validationMessage?.isEmpty == false ? UIColor.systemRed : tintColor.withAlphaComponent(editor.isFirstResponder && index == active ? 1 : 0.25)).cgColor)
            if childContainer.subviews.isEmpty { context.setLineWidth(editor.isFirstResponder && index == active ? 2 : 1); context.addPath(path.cgPath); context.strokePath() }
            else if editor.isFirstResponder && index == active { context.setLineWidth(2); context.addPath(path.cgPath); context.strokePath() }
            let text = index < characters.count ? String(characters[index]) : editor.isFirstResponder && index == active ? "│" : ""
            let attributed = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: tintColor as Any])
            let size = attributed.size(); attributed.draw(at: CGPoint(x: box.midX - size.width / 2, y: box.midY - size.height / 2))
        }
    }
}

@MainActor private final class OTPGlyphView: UIView {
    weak var owner: OTPView?
    override init(frame: CGRect) { super.init(frame: frame); isOpaque = false; backgroundColor = .clear }
    required init?(coder: NSCoder) { fatalError() }
    override func draw(_ rect: CGRect) { owner?.drawGlyphs(rect) }
}

@MainActor private final class OTPAdapter: NativeContainerViewAdapter {
    typealias Props = OTPProps
    let control: OTPView
    var view: UIView { control }
    var childContainer: UIView { control.childContainer }
    init(emit: @escaping (String, JSONValue) -> Void) { control = OTPView(emit: emit) }
    static func validate(_ props: OTPProps) throws {
        guard (1...12).contains(props.length ?? 6), props.value.count <= (props.length ?? 6), ["numeric", "alphanumeric"].contains(props.pattern ?? "numeric"), (0...32).contains(props.gap ?? 8), (0...32).contains(props.radius ?? 6) else { throw ReloError(message: "Invalid OTP props") }
        guard props.value.unicodeScalars.allSatisfy({ (48...57).contains($0.value) || props.pattern == "alphanumeric" && ((65...90).contains($0.value) || (97...122).contains($0.value)) }) else { throw ReloError(message: "Invalid OTP value") }
    }
    func update(_ props: OTPProps) { control.update(props) }
    func sizeThatFits(_ proposal: CGSize) -> CGSize? { let length = control.props?.length ?? 6; return CGSize(width: CGFloat(length) * 32 + CGFloat(length - 1) * CGFloat(control.props?.gap ?? 8), height: max(44, UIFont.preferredFont(forTextStyle: .body).lineHeight + 24)) }
    func setVisible(_ visible: Bool) { if !visible { control.editor.resignFirstResponder() } }
    func dismantle() { control.editor.resignFirstResponder(); control.editor.delegate = nil; control.emit = { _, _ in } }
}

private struct TimerProps: Decodable { let value: Bool; let duration: Double; let paused: Bool? }
@MainActor private final class TimerAdapter: NativeViewAdapter {
    typealias Props = TimerProps
    let view = UIView()
    var task: Task<Void, Never>?, last: TimerProps?, deadline: ContinuousClock.Instant?, remaining: Double = 0
    var visible = true, expired = false
    var emit: (String, JSONValue) -> Void
    init(emit: @escaping (String, JSONValue) -> Void) { self.emit = emit; view.isAccessibilityElement = false }
    static func validate(_ props: TimerProps) throws { guard props.duration.isFinite, (0...60_000).contains(props.duration) else { throw ReloError(message: "Timer duration limit") } }
    func update(_ props: TimerProps) {
        defer { last = props }
        if !props.value { task?.cancel(); task = nil; deadline = nil; expired = false; return }
        if last?.value != true || last?.duration != props.duration { task?.cancel(); task = nil; deadline = nil; remaining = props.duration; expired = false }
        if props.paused == true || !visible {
            if let deadline { let duration = ContinuousClock.now.duration(to: deadline).components; remaining = max(0, Double(duration.seconds) * 1_000 + Double(duration.attoseconds) / 1e15) }
            task?.cancel(); task = nil; deadline = nil; return
        }
        guard task == nil, !expired else { return }
        deadline = .now.advanced(by: .milliseconds(remaining))
        task = Task { [weak self, remaining] in
            do { try await Task.sleep(for: .milliseconds(remaining)); guard !Task.isCancelled, let self else { return }; self.task = nil; self.deadline = nil; self.expired = true; self.emit("change", .object(["value": .bool(false)])) } catch {}
        }
    }
    func setVisible(_ visible: Bool) { guard self.visible != visible else { return }; self.visible = visible; if let last { update(last) } }
    func sizeThatFits(_ proposal: CGSize) -> CGSize? { .zero }
    func dismantle() { task?.cancel(); task = nil; emit = { _, _ in } }
}
#endif
