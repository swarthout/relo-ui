#if canImport(UIKit)
import UIKit
import ReloCore
import ReloRustInternal

private struct StyleInput: Equatable {
    let classes: String, props: [String: JSONValue], theme: RemoteTheme
    let foreground: UIColor?, font: String, weight: UIFont.Weight?
    let appearance: UIUserInterfaceStyle, category: UIContentSizeCategory
    let selected: Bool, pressed: Bool, focused: Bool, disabled: Bool, visible: Bool, reduceMotion: Bool
}

private struct MeasurementProposal: Hashable {
    let width: CGFloat, height: CGFloat, scale: CGFloat
    let allocationWidth: CGFloat?
}

private struct Insets {
    var top: CGFloat = 0, left: CGFloat = 0, bottom: CGFloat = 0, right: CGFloat = 0
}

/// One frame clock and one Rust batch for the entire attached surface.
@MainActor private final class MotionCoordinator: NSObject {
    weak var scene: UIView?
    let buffer = MotionBuffer()
    private var active: [MotionPresentation] = []
    private var loops: [MotionPresentation] = []
    private var textTransitions: [TextLayoutCrossfade] = []
    var targetLayout = false
    var preparingText = false
    private var hasWork: Bool { !active.isEmpty || !textTransitions.isEmpty }
    private var link: CADisplayLink?
    private var realtime = CACurrentMediaTime()
    private var clock = CACurrentMediaTime()
    func now() -> Double { let next=CACurrentMediaTime();if !paused {clock += next-realtime};realtime=next;return clock }
    var paused = false { didSet { realtime=CACurrentMediaTime(); if paused { stop() } else if hasWork { wake() } } }
    func canLoop(_ value:MotionPresentation) -> Bool {active.reduce(0) { $0 + ($1 !== value && $1.loop != 0 ? 1 : 0) } < 64}
    func activate(_ value: MotionPresentation) {
        if !active.contains(where: { $0 === value }) { active.append(value) }
        wake()
    }
    private func wake() {
        guard !paused, link == nil, hasWork else { return }
        let next = CADisplayLink(target: self, selector: #selector(frame(_:)))
        next.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 120, preferred: 120)
        next.add(to: .main, forMode: .common); link = next
    }
    func trackLoop(_ value: MotionPresentation) {
        if value.plan?.looping != 0 && !value.ghost {
            if !loops.contains(where: { $0 === value }) { loops.append(value) }
        } else { loops.removeAll { $0 === value } }
    }
    func refreshLoopViewports() { let time = now(); for value in loops { value.refreshLoopViewport(time) } }
    func remove(_ value: MotionPresentation) { loops.removeAll { $0 === value }; deactivate(value) }
    func deactivate(_ value: MotionPresentation) { active.removeAll { $0 === value }; if !hasWork { stop() } }
    func textSurface(_ label: UILabel) -> UIView { textTransitions.first { $0.label === label }?.surface ?? label }
    func crossfade(_ capture: TextLayoutCapture) {
        guard let host=capture.host, let label=capture.label, host.effectivelyVisible, host.motionAllowed else { return }
        guard abs(capture.width-label.bounds.width)>0.5 || capture.text != label.text || capture.font != label.font else { return }
        if let old=textTransitions.firstIndex(where:{$0.label === label}) { textTransitions.remove(at:old).release() }
        let pixels=capture.image.size.width*capture.image.size.height*capture.image.scale*capture.image.scale
        guard textTransitions.count<64,textTransitions.reduce(pixels,{$0+$1.pixels})<=4_000_000,
              let next=TextLayoutCrossfade(capture,coordinator:self) else {return}
        textTransitions.append(next); wake()
    }
    func cancelTextTransitions() { textTransitions.forEach {$0.release()}; textTransitions.removeAll() }
    func stop() { link?.invalidate(); link = nil }
    @objc private func frame(_ link: CADisplayLink) {
        let now = now()
        let start = ReloPerformance.begin("motion.frame")
        buffer.sample(now)
        CATransaction.begin(); CATransaction.setDisableActions(true)
        var i = 0
        while i < active.count {
            let presentation = active[i]
            presentation.paint(now)
            if !presentation.running { active.remove(at: i); presentation.completed?() } else { i += 1 }
        }
        scene?.layoutIfNeeded()
        var j=0
        while j<textTransitions.count {
            let text=textTransitions[j]
            if !text.paint() { textTransitions.remove(at:j).release() } else { j += 1 }
        }
        CATransaction.commit()
        ReloPerformance.end("motion.frame", start)
        if !hasWork { stop() }
    }
}

@MainActor private final class MotionForeground {
    weak var view: UIView?
    init(_ view:UIView) {self.view=view}
}
private struct TextLayoutCapture {
    weak var host: MountedNode?, label: UILabel?
    let image: UIImage, frame: CGRect, width: CGFloat, text: String?, font: UIFont?
}
/// Two stable native text layouts. Only opacity is sampled per frame, by Rust.
@MainActor private final class TextLayoutCrossfade {
    weak var host: MountedNode?, label: UILabel?
    let surface=UIView(), old=UIImageView(), next=UILabel()
    let pixels: CGFloat
    private let coordinator: MotionCoordinator, slot: Int
    init?(_ capture:TextLayoutCapture,coordinator:MotionCoordinator) {
        guard let host=capture.host,let label=capture.label,
              let settings=try? MotionPlan.compile("tween").settings,
              let slot=coordinator.buffer.allocate([0],normalized:true) else {return nil}
        self.host=host;self.label=label;self.coordinator=coordinator;self.slot=slot
        pixels=capture.image.size.width*capture.image.size.height*capture.image.scale*capture.image.scale
        surface.frame=capture.frame.union(label.frame);surface.isUserInteractionEnabled=false;surface.accessibilityElementsHidden=true
        surface.accessibilityIdentifier="relo-text-layout-crossfade"
        old.image=capture.image;old.frame=capture.frame.offsetBy(dx:-surface.frame.minX,dy:-surface.frame.minY)
        next.text=label.text;next.font=label.font;next.textColor=host.logicalForeground ?? label.textColor
        if let value=label.attributedText {
            let attributed=NSMutableAttributedString(attributedString:value)
            if let color=host.logicalForeground {attributed.addAttribute(.foregroundColor,value:color,range:NSRange(location:0,length:attributed.length))}
            next.attributedText=attributed
        }
        next.numberOfLines=label.numberOfLines;next.textAlignment=label.textAlignment;next.lineBreakMode=label.lineBreakMode
        next.frame=label.frame.offsetBy(dx:-surface.frame.minX,dy:-surface.frame.minY);next.alpha=0
        surface.addSubview(old);surface.addSubview(next);host.addSubview(surface);label.alpha=0
        coordinator.buffer.set(slot,target:1,settings:settings,now:coordinator.now(),animated:true)
    }
    func paint()->Bool {
        guard let host,let label,host.window != nil,host.motionAllowed,host.effectivelyVisible,label.superview === host else {return false}
        let progress=coordinator.buffer.value(slot);old.alpha=1-progress;next.alpha=progress
        var node:MountedNode?=host
        while let ancestor=node {
            if ancestor.motion?.layoutRunning == true { return true }
            node=ancestor.layoutParent
        }
        return coordinator.buffer.active(slot)
    }
    func release() { label?.alpha=1;surface.removeFromSuperview();coordinator.buffer.free(slot) }
}
@MainActor private final class MotionPresentation {
    weak var host: MountedNode?
    let coordinator: MotionCoordinator
    var plan: MotionPlan?
    var slots = [Int](repeating: -1, count: 34)
    var values = [Double](repeating: 0, count: 34)
    var targets = [Double](repeating: 0, count: 34)
    var initialized = false, shown = true, enabled = true, ghost = false
    var pendingVelocities: [Double]?
    var loop: UInt32 = 0, loopStart = 0.0, loopPhase = 0.0
    var foregroundRecipients: [MotionForeground] = []
    var foregroundRevision: UInt64?
    var foregroundDirty = true
    var lastPaint = [Double](repeating: .nan, count: 34)
    var layoutPending = false, oldCenter = CGPoint.zero
    var globalLayout = false
    var phaseSizePending = false, phaseActive = false
    var heightReveal = false, measuredSize = false
    var completed: (() -> Void)?
    init(_ host: MountedNode, _ coordinator: MotionCoordinator) { self.host = host; self.coordinator = coordinator;loopStart=coordinator.now() }
    var running: Bool { loop != 0 || slots.contains { $0 >= 0 && coordinator.buffer.active($0) } }
    var layoutRunning: Bool { slots[21..<29].contains { $0 >= 0 && coordinator.buffer.active($0) } }
    func release() { coordinator.remove(self); for i in slots where i >= 0 { coordinator.buffer.free(i) }; slots = Array(repeating: -1, count: 34); completed = nil }
    static func color(_ color: UIColor) -> [Double] {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        color.getRed(&r, green: &g, blue: &b, alpha: &a)
        return MotionBuffer.color([Double(r), Double(g), Double(b), Double(a)])
    }
    func endpoint(_ endpoint: MotionEndpoint, base: [Double]) -> [Double] {
        guard let host else { return base }; var target = base
        for i in 0..<5 { if let value = endpoint.transform[i] { target[i+1] = value * (i < 2 && endpoint.full[i] ? Double(i == 0 ? (host.popup?.panel.bounds.width ?? host.bounds.width) : (host.popup?.panel.bounds.height ?? host.bounds.height)) : 1) } }
        if endpoint.logical_x, host.renderDirection == .rightToLeft {target[1] = -target[1]}
        if let value = endpoint.opacity { target[0] = value }
        if let value = endpoint.border_width { target[7] = value }
        if let value = endpoint.shadow { target[8] = value }
        if let value = endpoint.radius { target[6] = Double(host.theme.radii[value] ?? ["none":0,"sm":4,"md":6,"lg":8,"xl":12,"2xl":16,"full":999][value] ?? 0) }
        for (offset, name) in [(9,endpoint.background),(13,endpoint.border),(17,endpoint.foreground)] { if let name { target.replaceSubrange(offset..<offset+4, with: Self.color(host.theme.color(name, traits: host.traitCollection))) } }
        if let value = endpoint.width { target[27] = value }; if let value = endpoint.height { target[28] = value }
        return target
    }
    func commit(_ plan: MotionPlan, target: [Double], allow: Bool) {
        guard let host else { return }
        let now = coordinator.now(); coordinator.buffer.sample(now)
        enabled = allow && !plan.disabled
        let requested = host.node.shown && (host.node.type != "Popup" || host.node.props["value"]?.bool == true)
        let first = !initialized, changedVisibility = initialized && shown != requested
        if first && !requested || changedVisibility { heightReveal = true }
        if enabled && requested && (first || changedVisibility && host.bounds.width == 0) && plan.enter_target.full.contains(true) {phaseSizePending=true}
        self.plan = plan; targets = target;foregroundDirty=true;lastPaint = [Double](repeating:.nan,count:34)
        let lifecycle = !plan.enter.isEmpty || !plan.exit.isEmpty
        if first && requested && !plan.enter.isEmpty || changedVisibility && lifecycle {phaseActive=true}
        var initial = target
        if first && requested && enabled && !plan.enter.isEmpty { initial = endpoint(plan.enter_target, base: target) }
        if first { values = initial; initialized = true }
        if changedVisibility && requested && enabled && !running && !plan.enter.isEmpty {values=endpoint(plan.enter_target,base:target);pendingVelocities=[Double](repeating:0,count:34)}
        let final = !requested && !plan.exit.isEmpty ? endpoint(plan.exit_target, base: target) : target
        let settings = !requested ? plan.exit_settings : first || changedVisibility || phaseActive ? plan.enter_settings : plan.settings
        for i in 0..<30 {
            let bit: UInt32 = i == 0 ? 2 : i <= 5 ? 4 : i == 6 ? 8 : i == 7 ? 16 : i == 8 ? 32 : i <= 20 ? (i >= 13 && i <= 16 ? 17 : 1) : i <= 26 ? 128 : i <= 28 ? 64 : 256
            let eligible = plan.mask & bit != 0 || lifecycle && i <= 20 || lifecycle && (i == 27 && (plan.enter_target.width != nil || plan.exit_target.width != nil) || i == 28 && (plan.enter_target.height != nil || plan.exit_target.height != nil))
            if eligible && slots[i] < 0 {
                if [9,13,17].contains(i), let slot = coordinator.buffer.allocate(Array(values[i..<i+4]), normalized: true, color: true) { for j in 0..<4 { slots[i+j] = slot+j } }
                else if ![10,11,12,14,15,16,18,19,20].contains(i) { slots[i] = coordinator.buffer.allocate([values[i]], normalized: i == 0 || i == 8) ?? -1 }
            }
            let shouldAnimate = enabled && eligible && (plan.mask & bit != 0 || phaseActive) && (!first || lifecycle) && (host.effectivelyVisible || changedVisibility || phaseActive && !requested)
            if slots[i] >= 0 {
                if let pendingVelocities { coordinator.buffer.seed(slots[i],value:values[i],velocity:pendingVelocities[i]) }
                coordinator.buffer.set(slots[i], target: final[i], settings: settings, now: now, animated: shouldAnimate, lower: i == 6 || i == 7 || i >= 21 && i <= 28 ? 0 : nil)
                values[i] = coordinator.buffer.value(slots[i])
            } else { values[i] = final[i] }
        }
        if !enabled || !plan.layout {
            for i in 30..<32 where slots[i] >= 0 {
                coordinator.buffer.set(slots[i],target:0,settings:plan.settings,now:now,animated:false)
                values[i]=0
            }
        }
        shown = requested
        pendingVelocities = nil
        coordinator.trackLoop(self)
        refreshLoopViewport(now)
        host.motionVisible = requested || running
        host.isHidden = !host.motionVisible
        coordinator.buffer.sample(now)
        paint(now)
        if running { coordinator.activate(self) }
    }
    func refreshLoopViewport(_ now: Double) {
        guard let host, let plan, plan.looping != 0 || loop != 0 else { return }
        var visible = host.window != nil && host.bounds.width > 0 && host.bounds.height > 0
        var ancestor = host.superview
        while visible, let view = ancestor {
            if view.isHidden || (view.clipsToBounds || view === coordinator.scene) && !host.convert(host.bounds, to: view).intersects(view.bounds) { visible = false }
            ancestor = view.superview
        }
        let next: UInt32 = enabled && shown && !ghost && host.effectivelyVisible && visible && coordinator.canLoop(self) ? plan.looping : 0
        guard next != loop else { return }
        if loop != 0 { loopPhase = now-loopStart }
        if next != 0 { loopStart = now-loopPhase }
        loop = next
        if loop != 0 && slots[33] < 0 { slots[33] = coordinator.buffer.allocate([loop == 1 ? 0 : 1]) ?? -1 }
        if slots[33] >= 0 { coordinator.buffer.loop(slots[33], mode: loop, start: loopStart) } else { loop = 0 }
        if running { coordinator.activate(self) } else { coordinator.deactivate(self) }
    }
    func geometry() {
        guard !coordinator.targetLayout else {return}
        guard let host, let plan else { return }
        refreshLoopViewport(coordinator.now())
        if values[6]>=999 && host.bounds.width>0 && host.bounds.height>0 {values[6]=Double(min(host.bounds.width,host.bounds.height)/2);if slots[6]>=0 {coordinator.buffer.set(slots[6],target:values[6],settings:plan.settings,now:coordinator.now(),animated:false)};paint(coordinator.now())}
        guard layoutPending || plan.full.contains(true) || phaseSizePending else { return }
        let size=host.popup?.panel.bounds.size ?? host.bounds.size
        if phaseSizePending {
            var ready=true
            for i in 0..<2 where plan.enter_target.full[i] {
                let extent=Double(i==0 ? size.width:size.height)
                guard extent>0,let fraction=plan.enter_target.transform[i],slots[i+1]>=0 else {ready=false;continue}
                let sign=i==0 && plan.enter_target.logical_x && host.renderDirection == .rightToLeft ? -1.0 : 1.0
                coordinator.buffer.seed(slots[i+1],value:fraction*extent*sign,velocity:0)
                coordinator.buffer.set(slots[i+1],target:plan.transform[i],settings:plan.enter_settings,now:coordinator.now(),animated:enabled)
            }
            phaseSizePending = !ready
            if running {coordinator.activate(self)}
        }
        if layoutPending {
            layoutPending = false; let now = coordinator.now();coordinator.buffer.sample(now)
            let center = globalLayout ? host.superview?.convert(host.center,to:coordinator.scene) ?? host.center : host.center
            for (i, delta) in [(30,Double(oldCenter.x-center.x)),(31,Double(oldCenter.y-center.y))] where abs(delta) > 0.1 {
                if slots[i] < 0 { slots[i] = coordinator.buffer.allocate([0]) ?? -1 }
                if slots[i] >= 0 { coordinator.buffer.rebase(slots[i],delta:delta,settings:plan.settings,now:now,animated:enabled) }
            }
            if running { coordinator.activate(self) }
        }
        for i in 0..<2 where plan.full[i] {
            let value=plan.transform[i] * Double(i == 0 ? size.width : size.height) * (i==0 && plan.logical_x && host.renderDirection == .rightToLeft ? -1:1)
            if slots[i+1]>=0 {coordinator.buffer.set(slots[i+1],target:value,settings:plan.settings,now:coordinator.now(),animated:false)}
            values[i+1] = value
        }
        paint(coordinator.now())
    }
    func prepareLayout() {
        guard let host,plan?.layout == true,enabled else {return}
        globalLayout=host.layoutParent?.node.type=="List"
        oldCenter=globalLayout ? host.superview?.convert(host.center,to:coordinator.scene) ?? host.center : host.center
        layoutPending=true
    }
    /// Resolve targets under the actual parent constraint, not the old native bounds.
    /// Native measurement owns text layout; Rust continues to own every scalar trajectory.
    func measured(width: CGFloat, height: CGFloat) {
        guard let host, let plan, plan.mask & 64 != 0 || plan.enter_target.width != nil || plan.enter_target.height != nil || plan.exit_target.width != nil || plan.exit_target.height != nil else { return }
        let now = coordinator.now()
        let settings = !shown ? plan.exit_settings : phaseActive ? plan.enter_settings : plan.settings
        let endpoint: MotionEndpoint? = !shown ? plan.exit_target : nil
        let final = [endpoint?.width ?? Double(width), !shown ? endpoint?.height ?? 0 : Double(height)]
        let snap = !measuredSize && host.bounds.width == 0 && !heightReveal && !phaseActive
        measuredSize = true
        for (i, value) in zip(27..<29, final) where slots[i] >= 0 && (targets[i] != value || snap) {
            targets[i] = value
            let revealWidth = i == 27 && heightReveal && plan.enter_target.width == nil && plan.exit_target.width == nil
            coordinator.buffer.set(slots[i],target:value,settings:settings,now:now,animated:enabled && !snap && !revealWidth,lower:0)
            if snap { values[i] = value }
        }
        if running { coordinator.activate(self) }
    }
    func numeric(_ node: RenderNode) {
        guard let host,let plan,plan.mask & 256 != 0,slots[29]>=0 else { return }
        let now=coordinator.now();coordinator.buffer.sample(now)
        var target:Double?
        var direct=false
        if let meter=host.content as? MeterView, node.props["value"]?.number != nil { target=Double(meter.progress.progress) }
        if let scroll=host.content as? ScrollbarView { target=node.props["value"]?.number;direct=scroll.gestureRecognizers?.contains { $0.state == .began || $0.state == .changed } == true }
        if let range=host.content as? RangeControl { target=node.props["value"]?.number ?? node.props["value"]?.array?.first?.number;direct=range.first.isTracking || range.second.isTracking }
        if let target { coordinator.buffer.set(slots[29],target:target,settings:plan.settings,now:now,animated:enabled && !direct,lower:node.type=="Range" ? node.props["min"]?.number ?? 0 : 0,upper:node.type=="Range" ? node.props["max"]?.number ?? 100 : 1) }
        else { coordinator.buffer.set(slots[29],target:coordinator.buffer.value(slots[29]),settings:plan.settings,now:now,animated:false) }
        if node.type=="Range",let value=node.props["value"]?.array?.last?.number {
            if slots[32]<0 { slots[32]=coordinator.buffer.allocate([value]) ?? -1 }
            if slots[32]>=0 { coordinator.buffer.set(slots[32],target:value,settings:plan.settings,now:now,animated:enabled && !direct) }
        }
        paint(now);if running { coordinator.activate(self) }
    }
    func handoff(to next: MotionPresentation) {
        coordinator.buffer.sample(coordinator.now())
        for i in slots.indices where slots[i]>=0 {values[i]=coordinator.buffer.value(slots[i])}
        next.values=values;next.initialized=true;next.shown=shown
        next.pendingVelocities=slots.map { $0 >= 0 ? coordinator.buffer.velocity($0) : 0 }
        if let plan {for i in 30..<32 where slots[i]>=0 {if let slot=coordinator.buffer.allocate([values[i]]) {next.slots[i]=slot;coordinator.buffer.seed(slot,value:values[i],velocity:coordinator.buffer.velocity(slots[i]));coordinator.buffer.set(slot,target:0,settings:plan.settings,now:coordinator.now(),animated:enabled)} else {next.values[i]=0}}}
    }
    func leave() {
        guard let host, let plan else { return }
        ghost=true;shown=false;loop=0
        if slots[33]>=0 {coordinator.buffer.loop(slots[33],mode:0,start:coordinator.now())}
        let final=endpoint(plan.exit_target,base:targets),now=coordinator.now()
        for i in 0..<21 where slots[i]>=0 { coordinator.buffer.set(slots[i],target:final[i],settings:plan.exit_settings,now:now,animated:enabled) }
        coordinator.activate(self)
        host.isUserInteractionEnabled=false;host.accessibilityElementsHidden=true
    }
    func refreshForeground() {
        guard let host,slots[17]>=0,foregroundDirty || foregroundRevision != host.node.revision else {return}
        if foregroundRevision != host.node.revision {
            var recipients:[MotionForeground]=[]
            func collect(_ child:MountedNode,first:Bool) {
                if !first && child.node.classes.split(separator:" ").contains(where:{let token=$0.split(separator:":").last ?? $0;return token.hasPrefix("text-") && !["text-left","text-center","text-right"].contains(String(token))}) {return}
                if let content=child.content {recipients.append(MotionForeground(content))}
                child.children.forEach {collect($0,first:false)}
            }
            collect(host,first:true);foregroundRecipients=recipients;foregroundRevision=host.node.revision
        }
        foregroundDirty=false
        for i in 17..<21 {lastPaint[i] = .nan}
        paint(coordinator.now())
    }
    func paint(_ now: Double) {
        guard let host else { return }
        for i in 0..<34 where slots[i] >= 0 { values[i] = coordinator.buffer.value(slots[i]) }
        var alpha = values[0], rotation = values[5]
        if loop == 1 && slots[33]>=0 {rotation += values[33]};if loop == 2 && slots[33]>=0 {alpha *= values[33]}
        let visual = host.popup?.panel ?? host
        visual.alpha = alpha
        if let popup = host.popup { popup.backdrop.alpha = alpha }
        let anchor = plan?.origin ?? [0.5,0.5]
        let ax = (anchor[0]-0.5)*Double(visual.bounds.width), ay = (anchor[1]-0.5)*Double(visual.bounds.height)
        visual.transform = CGAffineTransform(translationX: values[1]+values[30]+ax, y: values[2]+values[31]+ay).rotated(by: rotation * .pi/180).scaledBy(x: values[3], y: values[4]).translatedBy(x: -ax, y: -ay)
        let chrome = host.chrome ?? host
        host.desiredCornerRadius = values[6]; chrome.layer.cornerRadius = min(values[6], Double(chrome.bounds.width/2), Double(chrome.bounds.height/2))
        chrome.layer.borderWidth = values[7]
        host.layer.shadowOpacity = Float(values[8]*0.14); host.layer.shadowRadius = values[8]*4; host.layer.shadowOffset = CGSize(width: 0, height: values[8]*2)
        func color(_ i: Int) -> UIColor {
            if slots[i] >= 0 { return UIColor(red:coordinator.buffer.display(slots[i]),green:coordinator.buffer.display(slots[i+1]),blue:coordinator.buffer.display(slots[i+2]),alpha:coordinator.buffer.display(slots[i+3])) }
            // Nonanimated colors are already applied by the ordinary style adapter.
            return .clear
        }
        if slots[9] >= 0 && (9..<13).contains(where:{values[$0] != lastPaint[$0]}) { chrome.backgroundColor = color(9) }
        if slots[13] >= 0 && (13..<17).contains(where:{values[$0] != lastPaint[$0]}) { chrome.layer.borderColor = color(13).cgColor }
        if slots[17] >= 0 && (17..<21).contains(where:{values[$0] != lastPaint[$0]}) {
            let foreground = color(17); host.tintColor=foreground
            for recipient in foregroundRecipients {
                guard let view=recipient.view else {continue}
                view.tintColor=foreground
                if let label=view as? UILabel {label.textColor=foreground}
                if let button=view as? UIButton {button.setTitleColor(foreground,for:.normal)}
                if let box=view as? InputBox {box.label.textColor=foreground;(box.editor as? UITextField)?.textColor=foreground;(box.editor as? UITextView)?.textColor=foreground}
            }
        }
        let spacingChanged = slots[21] >= 0 && (host.padding.left != values[21] || host.padding.top != values[22] || host.padding.right != values[23] || host.padding.bottom != values[24] || host.style.gapX != values[25] || host.style.gapY != values[26])
        if slots[21] >= 0 { host.padding = Insets(top:values[22],left:values[21],bottom:values[24],right:values[23]); host.style.gapX=values[25]; host.style.gapY=values[26] }
        let revealWidth = heightReveal && plan?.enter_target.width == nil && plan?.exit_target.width == nil
        let width: CGFloat? = !revealWidth && slots[27] >= 0 && coordinator.buffer.active(slots[27]) ? values[27] : nil
        let height: CGFloat? = slots[28] >= 0 && coordinator.buffer.active(slots[28]) ? values[28] : nil
        if shown && height == nil { heightReveal = false }
        if host.motionWidth != width || host.motionHeight != height || spacingChanged {
            host.motionWidth=width; host.motionHeight=height; host.invalidateMeasurement(presentationOnly: true)
            host.superview?.setNeedsLayout(); host.superview?.invalidateIntrinsicContentSize()
        }
        if slots[29] >= 0 {
            if let meter = host.content as? MeterView, !meter.progress.isHidden { meter.progress.progress=Float(values[29]) }
            if let scroll = host.content as? ScrollbarView { scroll.value=values[29]; scroll.setNeedsDisplay() }
            if let range = host.content as? RangeControl, !range.first.isTracking, !range.second.isTracking { range.first.value=Float(values[29]);if slots[32]>=0 {range.second.value=Float(values[32])}; range.setNeedsDisplay() }
        }
        if !phaseSizePending && !slots[0..<30].contains(where:{$0>=0 && coordinator.buffer.active($0)}) {phaseActive=false}
        for i in 0..<34 {lastPaint[i]=values[i]}
        if !shown && !running && !ghost && (host.motionVisible || !host.isHidden) { host.motionVisible=false;host.isHidden=true;host.layoutParent?.invalidateMeasurement(presentationOnly: true) }
    }
}
private func measurementProps(_ node: RenderNode) -> [String: JSONValue] {
    var props = node.props
    // These controls have a stable native footprint while their painted value changes.
    let paintOnly: Set<String>
    switch node.type {
    case "Scrollbar": paintOnly = ["value", "thumbFraction", "enabled", "label", "accessibilityHint"]
    case "Range": paintOnly = ["value", "min", "max", "step", "enabled", "label", "accessibilityHint"]
    default: return props
    }
    for key in paintOnly { props.removeValue(forKey: key) }
    return props
}

private func isBounded(_ value: CGFloat) -> Bool { value.isFinite && value < 1_000_000_000 }
private func physicalRect(_ rect: CGRect, scale: CGFloat) -> CGRect {
    let minX = (rect.minX * scale).rounded() / scale, minY = (rect.minY * scale).rounded() / scale
    let maxX = (rect.maxX * scale).rounded() / scale, maxY = (rect.maxY * scale).rounded() / scale
    return CGRect(x: minX, y: minY, width: max(0, maxX - minX), height: max(0, maxY - minY))
}
/// UIView.frame is undefined while a transform is applied. Layout writes the
/// untransformed box so scale/rotation never feed back into native measurement.
@MainActor private func place(_ view:UIView,_ rect:CGRect) {
    view.bounds=CGRect(origin:view.bounds.origin,size:rect.size)
    view.center=CGPoint(x:rect.midX,y:rect.midY)
    (view as? MountedNode)?.motion?.geometry()
}

@MainActor private final class StyledButton: UIButton {
    var stateChanged: (() -> Void)?
    override var isHighlighted: Bool { didSet { stateChanged?() } }
    override var isEnabled: Bool { didSet { stateChanged?() } }
}

@MainActor private final class InputBox: UIView {
    let label = UILabel(), editor: UIView, message = UILabel()
    var editorOnly = false
    init(editor: UIView) { self.editor = editor; super.init(frame: .zero); addSubview(label); addSubview(editor); addSubview(message); label.font = .preferredFont(forTextStyle: .caption1); message.font = .preferredFont(forTextStyle: .caption1); message.textColor = .systemRed; message.numberOfLines = 0 }
    required init?(coder: NSCoder) { fatalError() }
    override func sizeThatFits(_ size: CGSize) -> CGSize {
        let labelSize = editorOnly || label.isHidden ? CGSize.zero : label.sizeThatFits(CGSize(width: size.width, height: .greatestFiniteMagnitude))
        let messageSize = message.isHidden ? .zero : message.sizeThatFits(CGSize(width: size.width, height: .greatestFiniteMagnitude))
        let editorHeight: CGFloat = editor is UITextView ? 104 : editorOnly ? 32 : 48
        return CGSize(width: isBounded(size.width) ? size.width : max(160, labelSize.width), height: labelSize.height + (labelSize.height > 0 ? 6 : 0) + editorHeight + (message.isHidden ? 0 : 5 + messageSize.height))
    }
    override func layoutSubviews() {
        super.layoutSubviews(); let labelHeight = editorOnly || label.isHidden ? 0 : label.sizeThatFits(bounds.size).height
        let labelGap: CGFloat = labelHeight > 0 ? 6 : 0
        label.frame = CGRect(x: 0, y: 0, width: bounds.width, height: labelHeight)
        let messageHeight = message.isHidden ? 0 : message.sizeThatFits(bounds.size).height
        editor.frame = CGRect(x: 0, y: labelHeight + labelGap, width: bounds.width, height: max(editorOnly ? 0 : 48, bounds.height - labelHeight - labelGap - (message.isHidden ? 0 : messageHeight + 5)))
        message.frame = CGRect(x: 0, y: bounds.height - messageHeight, width: bounds.width, height: messageHeight)
    }
}

@MainActor private final class ReloTextField: UITextField, UITextFieldDelegate {
    var changed: ((String) -> Void)?, submitted: (() -> Void)?, focusChanged: ((Bool) -> Void)?
    private var applying = false
    override init(frame: CGRect) { super.init(frame: frame); delegate = self; addTarget(self, action: #selector(editingChanged), for: .editingChanged) }
    required init?(coder: NSCoder) { fatalError() }
    @objc private func editingChanged() { if !applying { changed?(text ?? "") } }
    func setRemoteText(_ value: String) { guard markedTextRange == nil, text != value else { return }; applying = true; text = value; applying = false }
    func textFieldShouldReturn(_ textField: UITextField) -> Bool { textField.resignFirstResponder(); submitted?(); return true }
    func textFieldDidBeginEditing(_ textField: UITextField) { focusChanged?(true) }
    func textFieldDidEndEditing(_ textField: UITextField) { focusChanged?(false) }
}

@MainActor private final class ReloTextView: UITextView, UITextViewDelegate {
    var changed: ((String) -> Void)?, focusChanged: ((Bool) -> Void)?; private var applying = false
    override init(frame: CGRect, textContainer: NSTextContainer?) { super.init(frame: frame, textContainer: textContainer); delegate = self; font = .preferredFont(forTextStyle: .body) }
    required init?(coder: NSCoder) { fatalError() }
    func setRemoteText(_ value: String) { guard markedTextRange == nil, text != value else { return }; applying = true; text = value; applying = false }
    func textViewDidChange(_ textView: UITextView) { if !applying { changed?(text) } }
    func textViewDidBeginEditing(_ textView: UITextView) { focusChanged?(true) }
    func textViewDidEndEditing(_ textView: UITextView) { focusChanged?(false) }
}

@MainActor private final class ReloImageView: UIImageView {
    var task: Task<Void, Never>?, requestKey = "", displayedSource: String?
    var requestLayoutReload: (() -> Void)?
    override func sizeThatFits(_ size: CGSize) -> CGSize {
        CGSize(width: isBounded(size.width) ? size.width : 96, height: isBounded(size.height) ? size.height : 160)
    }
    override func layoutSubviews() { super.layoutSubviews(); requestLayoutReload?() }
    deinit { task?.cancel() }
}

@MainActor private final class PagedScrollView: UIScrollView, UIScrollViewDelegate {
    var paging = false { didSet { isPagingEnabled = paging; if !paging { lastReported = nil } } }
    var boundPage: Int? { didSet { if oldValue != boundPage { pendingPage = boundPage } } }
    var pendingPage: Int?
    var logicalPages = false
    private var reversedPages: Bool { logicalPages && effectiveUserInterfaceLayoutDirection == .rightToLeft }
    func scrollToPage(_ page: Int) { let bounded = min(max(0, page), max(0, pageCount - 1)); scrollToNearest(x: CGFloat(reversedPages ? pageCount - 1 - bounded : bounded) * bounds.width) }
    var viewportChanged: (() -> Void)?
    var onPageChange: ((Int, Int) -> Void)?
    var onScroll: ((Double, Bool, Double, Double) -> Void)?
    var horizontalAxis = false, lastMetrics: [Double] = []
    var preparingTextLayout = false
    func reportMetrics() {
        guard !preparingTextLayout else {return}
        let viewport = Double(horizontalAxis ? bounds.width : bounds.height), content = Double(horizontalAxis ? contentSize.width : contentSize.height)
        let offset = min(max(0, content - viewport), max(0, Double(horizontalAxis ? contentOffset.x : contentOffset.y)))
        let metrics = [offset, content, viewport]; guard viewport > 0, metrics != lastMetrics else { return }; lastMetrics = metrics
        guard let callback = onScroll else { return }; Task { @MainActor in callback(offset, offset >= max(0, content - viewport) - 2, max(1, content), viewport) }
    }
    var anchorPending = false
    var followsEnd = false, wasAtEnd = true, savedAnchor: (String, CGFloat)?, savedOffset: CGFloat = 0
    func captureAnchor() {
        guard !paging, !anchorPending else { return }; anchorPending = true
        wasAtEnd = contentOffset.y >= max(0, contentSize.height - bounds.height) - 24; savedOffset = contentOffset.y
        if let column = subviews.compactMap({ $0 as? MountedNode }).first, let item = column.children.first(where: { $0.frame.maxY > contentOffset.y }) { savedAnchor = (item.node.id, item.frame.minY - contentOffset.y) }
    }
    func restoreAnchor() {
        guard anchorPending else { return }; defer { savedAnchor = nil; anchorPending = false }
        guard !paging, !isTracking, !isDragging, !isDecelerating else { return }
        let limit = max(0, contentSize.height - bounds.height)
        var y = savedOffset
        if followsEnd && wasAtEnd { y = limit }
        else if let (id, delta) = savedAnchor, let column = subviews.compactMap({ $0 as? MountedNode }).first, let item = column.children.first(where: { $0.node.id == id }) { y = item.frame.minY - delta }
        if abs(contentOffset.y - y) > 0.5 { setContentOffset(CGPoint(x: contentOffset.x, y: min(limit, max(0, y))), animated: false) }
    }
    func scrollViewDidScroll(_ scrollView: UIScrollView) { viewportChanged?(); if isTracking || isDragging || isDecelerating { reportMetrics() } }
    private var lastReported: (Int, Int)?
    private var pageCount: Int {
        guard bounds.width > 0, contentSize.width > 0 else { return 0 }
        return max(1, Int(ceil(contentSize.width / bounds.width)))
    }
    private var pageIndex: Int {
        guard bounds.width > 0 else { return 0 }
        let physical = min(max(0, Int((contentOffset.x / bounds.width).rounded())), max(0, pageCount - 1))
        return reversedPages ? pageCount - 1 - physical : physical
    }
    override init(frame: CGRect) { super.init(frame: frame); delegate = self }
    required init?(coder: NSCoder) { fatalError() }
    func reportPage() {
        guard !preparingTextLayout,paging, pageCount > 0 else { return }
        let next = (pageIndex, pageCount)
        guard lastReported?.0 != next.0 || lastReported?.1 != next.1 else { return }
        lastReported = next
        onPageChange?(next.0, next.1)
    }
    func scrollToNearest(x: CGFloat) {
        guard paging, bounds.width > 0 else { return }
        let index = min(max(0, Int((x / bounds.width).rounded())), max(0, pageCount - 1))
        let maximum = max(0, contentSize.width - bounds.width)
        setContentOffset(CGPoint(x: min(CGFloat(index) * bounds.width, maximum), y: 0), animated: false)
        reportPage()
    }
    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) { reportPage() }
    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) { if !decelerate { reportPage() } }
    func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) { reportPage() }
    override func accessibilityScroll(_ direction: UIAccessibilityScrollDirection) -> Bool {
        guard paging, pageCount > 0 else { return super.accessibilityScroll(direction) }
        let delta: Int
        switch direction {
        case .left, .next: delta = 1
        case .right, .previous: delta = -1
        default: return super.accessibilityScroll(direction)
        }
        let target = pageIndex + delta
        guard target >= 0, target < pageCount else { return false }
        scrollToPage(target)
        return true
    }
}

@MainActor private final class ReloCollectionCell: UICollectionViewCell {
    var representedID: String?, recycle: ((String) -> Void)?
    override func prepareForReuse() { super.prepareForReuse(); if let representedID { recycle?(representedID) }; representedID = nil; recycle = nil; contentView.subviews.forEach { $0.removeFromSuperview() } }
    override func layoutSubviews() { super.layoutSubviews(); if let child=contentView.subviews.first {place(child,contentView.bounds)}; (contentView.subviews.first as? MountedNode)?.motion?.geometry() }
    override func preferredLayoutAttributesFitting(_ layoutAttributes: UICollectionViewLayoutAttributes) -> UICollectionViewLayoutAttributes {
        let attributes = layoutAttributes.copy() as! UICollectionViewLayoutAttributes
        if let row = contentView.subviews.first { attributes.frame.size.height = max(1, row.sizeThatFits(CGSize(width: attributes.frame.width, height: .greatestFiniteMagnitude)).height) }
        return attributes
    }
}

@MainActor private final class ReloCollectionView: UICollectionView {
    private var nodes: [RenderNode] = []
    private var byID: [String: RenderNode] = [:]
    private var measuredWidth: CGFloat = -1
    var mount: ((RenderNode) -> MountedNode)?, unmount: ((String) -> Void)?
    var viewportChanged: (() -> Void)?
    private lazy var keyedSource: UICollectionViewDiffableDataSource<Int, String>? = UICollectionViewDiffableDataSource<Int, String>(collectionView: self) { [weak self] collection, path, id in
        guard let self, let node = self.byID[id] else { return nil }
        let cell = collection.dequeueReusableCell(withReuseIdentifier: "node", for: path) as! ReloCollectionCell
        if let old = cell.representedID, old != node.id { self.unmount?(old) }
        cell.representedID = node.id; cell.recycle = self.unmount
        if let item = self.mount?(node), item.superview !== cell.contentView {
            item.removeFromSuperview(); cell.contentView.subviews.forEach { $0.removeFromSuperview() }; cell.contentView.addSubview(item)
        }
        return cell
    }
    init() { let layout = UICollectionViewFlowLayout(); layout.minimumLineSpacing = 0; layout.estimatedItemSize = CGSize(width: 1, height: 120); super.init(frame: .zero, collectionViewLayout: layout); register(ReloCollectionCell.self, forCellWithReuseIdentifier: "node"); backgroundColor = .clear; alwaysBounceVertical = true }
    required init?(coder: NSCoder) { fatalError() }
    func update(_ nodes: [RenderNode]) {
        let changed = nodes.filter { node in
            guard let old = byID[node.id] else { return false }
            return node.revision == 0 || old.revision != node.revision
        }.map(\.id)
        let structureChanged = self.nodes.map(\.id) != nodes.map(\.id)
        self.nodes = nodes; byID = Dictionary(uniqueKeysWithValues: nodes.map { ($0.id, $0) })
        guard structureChanged || !changed.isEmpty else { return }
        var snapshot = NSDiffableDataSourceSnapshot<Int, String>()
        snapshot.appendSections([0]); snapshot.appendItems(nodes.map(\.id))
        snapshot.reconfigureItems(changed)
        ReloPerformance.increment("list.diff"); ReloPerformance.increment("list.reconfigure", by: changed.count)
        keyedSource?.apply(snapshot, animatingDifferences: false)
    }
    override func sizeThatFits(_ size: CGSize) -> CGSize {
        let width = isBounded(size.width) ? size.width : 320
        return CGSize(width: width, height: min(isBounded(size.height) ? size.height : .greatestFiniteMagnitude, CGFloat(nodes.count) * 120))
    }
    override func layoutSubviews() {
        if bounds.width != measuredWidth, let layout = collectionViewLayout as? UICollectionViewFlowLayout {
            measuredWidth = bounds.width; layout.estimatedItemSize = CGSize(width: max(1, bounds.width), height: 120); layout.invalidateLayout()
        }
        super.layoutSubviews(); viewportChanged?()
    }
    func release() {
        for case let cell as ReloCollectionCell in visibleCells { if let id = cell.representedID { unmount?(id) }; cell.representedID = nil; cell.recycle = nil }
        mount = nil; unmount = nil; viewportChanged = nil; nodes = []; byID = [:]; dataSource = nil; keyedSource = nil
    }
}

@MainActor private final class MountedNode: UIView, UIAccessibilityContainerDataTable, UIAccessibilityContainerDataTableCell, FocusGroupProviding, NativeLayoutPart {
    var sharedScope: PresentationLayout?
    var sharedManaged = false
    var presentationRevision = 0
    var resolvedClasses = ""
    var presentationBorder: CGFloat = 0
    var motionCoordinator: MotionCoordinator?
    var motion: MotionPresentation?
    var logicalForeground: UIColor?
    var motionAllowed = true, motionVisible = true
    var motionWidth: CGFloat?, motionHeight: CGFloat?, motionNaturalHeight: CGFloat?
    var measuringMotionTarget = false
    var targetLayout: Bool { motionCoordinator?.targetLayout == true }
    var allocationStyle: LayoutStyle {
        var result = style
        if !measuringMotionTarget && !targetLayout {
            if let motionWidth { result.width = .fixed(Double(motionWidth)) }
            if let motionHeight { result.height = .fixed(Double(motionHeight)) }
        }
        return result
    }
    var layoutShown: Bool { targetLayout ? node.shown : node.shown || motionHeight != nil || measuringMotionTarget }
    var layoutPart: String? { node.props["part"]?.string }
    var node: RenderNode, content: UIView?, children: [MountedNode] = [], adapter: AnyNativeAdapter?
    var chrome: UIView?
    var padding = Insets(), style = LayoutStyle(), scrollView: UIScrollView?
    var pageWidth: CGFloat? { didSet { if oldValue != pageWidth { invalidateMeasurement() } } }
    var renderDirection: UIUserInterfaceLayoutDirection = .leftToRight
    var styleInput: StyleInput?
    var needsContentLayout = true
    weak var layoutParent: MountedNode?
    private var measurements: [MeasurementProposal: CGSize] = [:]
    func invalidateMeasurement(presentationOnly: Bool = false) {
        if !presentationOnly { presentationRevision += 1 }
        needsContentLayout = true
        measurements.removeAll(keepingCapacity: true)
        ReloPerformance.increment("layout.invalidate")
        setNeedsLayout(); invalidateIntrinsicContentSize()
        if let layoutParent { layoutParent.invalidateMeasurement(presentationOnly: presentationOnly) }
        else { superview?.setNeedsLayout(); superview?.invalidateIntrinsicContentSize() }
    }

    var lastAnnouncement: String?
    var theme = RemoteTheme()
    var inheritedForeground: UIColor?, inheritedFont = "body", inheritedWeight: UIFont.Weight?
    weak var selectionOwner: MountedNode?
    weak var tableOwner: MountedNode?
    var tableRows: [MountedNode] {
        func rows(_ node: MountedNode) -> [MountedNode] { guard node.effectivelyVisible else { return [] }; if node !== self, node.node.props["semantics"]?.string == "table" { return [] }; if node.node.props["semantics"]?.string == "row" { return [node] }; return node.children.flatMap(rows) }
        return children.flatMap(rows)
    }
    var rowCells: [MountedNode] {
        func cells(_ node: MountedNode) -> [MountedNode] { guard node.effectivelyVisible else { return [] }; if ["cell", "columnHeader", "rowHeader"].contains(node.node.props["semantics"]?.string ?? "") { return [node] }; return node.children.flatMap(cells) }
        return children.flatMap(cells)
    }
    func accessibilityRowCount() -> Int { tableRows.count }
    func accessibilityColumnCount() -> Int { Int(node.props["columns"]?.number ?? Double(tableRows.map { $0.rowCells.count }.max() ?? 0)) }
    func accessibilityDataTableCellElement(forRow row: Int, column: Int) -> (any UIAccessibilityContainerDataTableCell)? { let rows = tableRows; guard rows.indices.contains(row), rows[row].rowCells.indices.contains(column) else { return nil }; return rows[row].rowCells[column] }
    func accessibilityRowRange() -> NSRange { guard let tableOwner, let row = tableOwner.tableRows.firstIndex(where: { $0.rowCells.contains { $0 === self } }) else { return NSRange(location: NSNotFound, length: 0) }; return NSRange(location: row, length: 1) }
    func accessibilityColumnRange() -> NSRange { guard let tableOwner, let row = tableOwner.tableRows.first(where: { $0.rowCells.contains { $0 === self } }), let column = row.rowCells.firstIndex(where: { $0 === self }) else { return NSRange(location: NSNotFound, length: 0) }; return NSRange(location: column, length: 1) }
    func accessibilityHeaderElements(forColumn column: Int) -> [any UIAccessibilityContainerDataTableCell]? { tableRows.flatMap { $0.rowCells }.filter { $0.node.props["semantics"]?.string == "columnHeader" && $0.accessibilityColumnRange().location == column } }
    func accessibilityHeaderElements(forRow row: Int) -> [any UIAccessibilityContainerDataTableCell]? { guard tableRows.indices.contains(row) else { return nil }; return tableRows[row].rowCells.filter { $0.node.props["semantics"]?.string == "rowHeader" } }
    var selectedInGroup: Bool?, inheritedSelected = false
    var resolvedFont = "body", resolvedWeight: UIFont.Weight?
    var resolvedSelected = false
    var focusPrefix = "", focusPrefixTime = Date.distantPast
    var preferredFocusTarget: UIView? {
        guard node.type == "SelectionGroup" else { return nil }
        func controls(_ node: MountedNode) -> [MountedNode] { guard node.effectivelyVisible, node.node.props["enabled"]?.bool != false else { return [] }; if node.canBecomeFirstResponder { return [node] }; return node.children.flatMap(controls) }
        let targets = children.flatMap(controls)
        return targets.first(where: \.isFirstResponder) ?? targets.first(where: { $0.selectedInGroup == true || $0.node.props["selected"]?.bool == true }) ?? targets.first
    }
    var popup: PopupSurface?, activate: (() -> Void)?, navigateFocus: ((String) -> Void)?, pressed = false
    var adjust: ((Double) -> Void)?, adjustmentValue: Double = 0, dragStart: Double = 0
    override var canBecomeFirstResponder: Bool { (adjust != nil || ["Pressable", "Checkable"].contains(node.type)) && node.props["enabled"]?.bool != false }
    override func accessibilityIncrement() { adjust?(adjustmentValue + 1) }
    override func accessibilityDecrement() { adjust?(adjustmentValue - 1) }
    override func accessibilityActivate() -> Bool { guard canBecomeFirstResponder else { return false }; activate?(); return true }
    override var keyCommands: [UIKeyCommand]? {
        guard canBecomeFirstResponder else { return nil }
        return [" ", "\r"].map { UIKeyCommand(input: $0, modifierFlags: [], action: #selector(keyActivate)) } + [UIKeyCommand.inputUpArrow, UIKeyCommand.inputDownArrow, UIKeyCommand.inputLeftArrow, UIKeyCommand.inputRightArrow, "\u{F729}", "\u{F72B}"].map { UIKeyCommand(input: $0, modifierFlags: [], action: #selector(keyMove(_:))) }
    }
    @objc private func keyActivate() { activate?() }
    @objc private func keyMove(_ command: UIKeyCommand) { if let adjust { adjust(adjustmentValue + ([UIKeyCommand.inputLeftArrow, UIKeyCommand.inputUpArrow].contains(command.input ?? "") ? -1 : 1)) } else { navigateFocus?(command.input ?? "") } }
    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        if let key = presses.first?.key, key.characters.count == 1, key.characters.unicodeScalars.allSatisfy({ CharacterSet.alphanumerics.contains($0) }) { navigateFocus?(key.characters); return }; super.pressesBegan(presses, with: event)
    }
    override func becomeFirstResponder() -> Bool { let result = super.becomeFirstResponder(); applyStyle(self, node); return result }
    override func resignFirstResponder() -> Bool { let result = super.resignFirstResponder(); applyStyle(self, node); return result }
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) { super.touchesBegan(touches, with: event); pressed = true; applyStyle(self, node) }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) { super.touchesEnded(touches, with: event); pressed = false; applyStyle(self, node) }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { super.touchesCancelled(touches, with: event); pressed = false; applyStyle(self, node) }
    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        // Newly patched nodes are styled before insertion. Resolve their scoped
        // colors again when they inherit the actual host appearance; controller
        // callbacks can run before descendant traits have propagated.
        if previousTraitCollection?.hasDifferentColorAppearance(comparedTo: traitCollection) != false ||
            previousTraitCollection?.preferredContentSizeCategory != traitCollection.preferredContentSizeCategory {
            applyStyle(self, node)
            invalidateMeasurement()
        }
    }
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let hit = super.hitTest(point, with: event)
        if chrome != nil, bounds.contains(point), node.props["enabled"]?.bool != false, let box = content as? InputBox, box.editorOnly, hit === self || hit === chrome { return box.editor }
        // Decorative overlay layers must not swallow gestures aimed at a
        // sibling carousel or photo. Interactive descendants still win.
        if hit === self, ["Row", "Column", "Overlay", "View", "Text", "Icon", "Image", "Divider"].contains(node.type) { return nil }
        return hit
    }
    var minimumTouch: CGFloat { node.type == "Pressable" && chrome == nil ? 48 : 44 }
    var desiredCornerRadius: CGFloat = 0
    var effectivelyVisible = true
    var eventTokens: [UIAction.Identifier] = []
    init(node: RenderNode) { self.node = node; motionVisible=node.shown; super.init(frame: .zero); clipsToBounds = false }
    required init?(coder: NSCoder) { fatalError() }
    var bodyViews: [UIView] { content.map { [$0] } ?? children }

    override func sizeThatFits(_ size: CGSize) -> CGSize {
        if let sharedScope {
            do { return try sharedScope.compute(self, width: isBounded(size.width) ? size.width : UIScreen.main.bounds.width, height: isBounded(size.height) ? size.height : nil, apply: false) }
            catch { return .zero }
        }
        guard layoutShown else {return .zero}
        let natural = naturalSizeThatFits(size)
        if !measuringMotionTarget && !targetLayout {
            // Flex's cross-measurement proposes the current animated height.
            // That allocation must never become an intrinsic spring target.
            let target = (motion?.plan?.mask ?? 0) & 64 != 0 && style.height == nil && style.grow == 0
                ? naturalSizeThatFits(CGSize(width:size.width,height:.greatestFiniteMagnitude)) : natural
            motionNaturalHeight = target.height
            let widthTarget = style.width?.resolve(isBounded(size.width) ? Double(size.width) : nil).map { CGFloat($0) } ?? (motionWidth == nil || !isBounded(size.width) ? natural.width : size.width)
            motion?.measured(width:widthTarget,height:target.height)
        }
        return targetLayout ? natural : CGSize(width: motionWidth ?? natural.width, height: motionHeight ?? natural.height)
    }
    func naturalSizeThatFits(_ size: CGSize) -> CGSize {
        let textHeightIsIntrinsic = content is UILabel && style.height == nil && style.minHeight == nil && style.maxHeight == nil
        let key = MeasurementProposal(width: size.width, height: textHeightIsIntrinsic ? .greatestFiniteMagnitude : size.height, scale: window?.screen.scale ?? UIScreen.main.scale, allocationWidth:measuringMotionTarget || targetLayout ? nil : motionWidth)
        if let cached = measurements[key] { ReloPerformance.increment("layout.hit"); return cached }
        ReloPerformance.increment("layout.measure")
        let result = measure(size)
        if measurements.count >= 32 { measurements.removeAll(keepingCapacity: true) }
        measurements[key] = result
        return result
    }

    private func measure(_ size: CGSize) -> CGSize {
        guard layoutShown, node.type != "Popup" else { return .zero }
        // Resolve the allocated width before measuring descendants. Measuring at
        // the parent's width and overriding the result later gives text a stale
        // line count throughout a size/spacing transition.
        let resolvedWidth = (measuringMotionTarget || targetLayout ? nil : motionWidth) ?? style.width?.resolve(isBounded(size.width) ? Double(size.width) : nil).map { CGFloat($0) } ?? size.width
        let constrainedWidth = isBounded(size.width) ? min(size.width,resolvedWidth) : resolvedWidth
        let available = CGSize(width: max(0, constrainedWidth - padding.left - padding.right), height: max(0, size.height - padding.top - padding.bottom))
        let body: CGSize
        if node.type == "Divider" { return node.props["orientation"]?.string == "vertical" ? CGSize(width: 1 / UIScreen.main.scale, height: isBounded(size.height) ? size.height : 24) : CGSize(width: isBounded(size.width) ? size.width : 1, height: 1 / UIScreen.main.scale) }
        if style.width?.resolve(isBounded(size.width) ? Double(size.width) : nil) != nil,
           style.height?.resolve(isBounded(size.height) ? Double(size.height) : nil) != nil {
            body = .zero
        } else if let adapter, let measured = adapter.sizeThatFits(available) { body = measured }
        else if let content {
            var proposal = available
            let scale = window?.screen.scale ?? UIScreen.main.scale
            if content is UILabel, isBounded(proposal.width) {
                proposal.width = floor(proposal.width * scale) / scale
            }
            if content is UILabel {
                // A bounded height near a line-height rounding boundary makes
                // UILabel report fewer lines during flex remeasurement.
                // Text's natural height depends on width; its parent applies
                // explicit height limits after that measurement.
                proposal.height = .greatestFiniteMagnitude
            }
            var measured = content.sizeThatFits(proposal)
            if content is UILabel {
                // UILabel's reported natural width can sit exactly on a
                // glyph/line-break boundary. Reserve one physical pixel so
                // centering and edge subtraction cannot turn it into a
                // narrower box through floating-point rounding.
                measured.width = (ceil(measured.width * scale) + 1) / scale
                measured.height = ceil(measured.height * scale) / scale
            }
            body = node.type == "Button" ? CGSize(width: measured.width, height: max(48, measured.height)) : measured
        }
        else if ["Theme", "Direction", "Gesture", "Checkable"].contains(node.type) { body = children.first?.sizeThatFits(available) ?? .zero }
        else if let pageWidth { body = CGSize(width: pageWidth * CGFloat(children.filter { $0.layoutShown }.count), height: children.filter { $0.layoutShown }.map { $0.sizeThatFits(CGSize(width: pageWidth, height: available.height)).height }.max() ?? 0) }
        else if node.type == "Grid" { body = gridSize(available) }
        else if node.type == "Split" {
            let horizontal = node.props["orientation"]?.string != "vertical"
            let first = children.first?.sizeThatFits(available) ?? .zero, last = children.last?.sizeThatFits(available) ?? .zero
            body = horizontal ? CGSize(width: isBounded(available.width) ? available.width : first.width + last.width + 44, height: max(first.height, last.height)) : CGSize(width: max(first.width, last.width), height: isBounded(available.height) ? available.height : first.height + last.height + 44)
        }
        else if node.type == "Overlay" {
            body = children.reduce(.zero) { CGSize(width: max($0.width, $1.sizeThatFits(available).width), height: max($0.height, $1.sizeThatFits(available).height)) }
        } else if node.type == "Scroll" {
            let horizontal = node.props["axis"]?.string == "horizontal"
            let proposal = CGSize(width: horizontal ? .greatestFiniteMagnitude : available.width, height: horizontal ? available.height : .greatestFiniteMagnitude)
            let contentSize = children.first?.sizeThatFits(proposal) ?? .zero
            body = horizontal && isBounded(available.width)
                ? CGSize(width: available.width, height: contentSize.height)
                : contentSize
        } else { body = flexSize(available) }
        var result = CGSize(width: body.width + padding.left + padding.right, height: body.height + padding.top + padding.bottom)
        if isBounded(resolvedWidth), style.width != nil || motionWidth != nil { result.width = resolvedWidth }
        if let height = style.height?.resolve(isBounded(size.height) ? size.height : nil) { result.height = CGFloat(height) }
        if node.type == "Image", style.height == nil { result.height = max(result.height, 160) }
        if ["Pressable", "Checkable"].contains(node.type) { result.height = max(result.height, 44); result.width = max(result.width, 44) }
        if node.classes.split(separator: " ").contains("aspect-square") { result.height = result.width }
        if node.classes.split(separator: " ").contains("aspect-video") { result.height = result.width * 9 / 16 }
        result.width = constrain(result.width, min: style.minWidth?.resolve(isBounded(size.width) ? Double(size.width) : nil), max: style.maxWidth?.resolve(isBounded(size.width) ? Double(size.width) : nil))
        result.height = constrain(result.height, min: style.minHeight?.resolve(isBounded(size.height) ? Double(size.height) : nil), max: style.maxHeight?.resolve(isBounded(size.height) ? Double(size.height) : nil))
        if ["Pressable", "Checkable", "TextField", "TextArea"].contains(node.type) { result.width = max(minimumTouch, result.width); result.height = max(minimumTouch, result.height) }
        return result
    }

    private func gridSize(_ size: CGSize, layout: Bool = false) -> CGSize {
        let columns = Int(node.props["columns"]?.number ?? 1), visible = children.filter { $0.layoutShown }
        let gap = CGFloat(node.props["gap"]?.number ?? max(style.gapX, style.gapY))
        let width = isBounded(size.width) ? size.width : CGFloat(columns) * 44 + CGFloat(columns - 1) * gap
        let track = max(0, (width - CGFloat(columns - 1) * gap) / CGFloat(columns))
        var y: CGFloat = 0
        for start in stride(from: 0, to: visible.count, by: columns) {
            let row = Array(visible[start..<min(start + columns, visible.count)])
            let height = row.map { $0.sizeThatFits(CGSize(width: track, height: .greatestFiniteMagnitude)).height }.max() ?? 0
            if layout { for (index, child) in row.enumerated() { let mirrored = effectiveUserInterfaceLayoutDirection == .rightToLeft ? columns - 1 - index : index; child.frame = CGRect(x: padding.left + CGFloat(mirrored) * (track + gap), y: padding.top + y, width: track, height: height) } }
            y += height + gap
        }
        return CGSize(width: width, height: max(0, y - (visible.isEmpty ? 0 : gap)))
    }

    private func constrain(_ value: CGFloat, min minimum: Double?, max maximum: Double?) -> CGFloat {
        var result = value; if let minimum { result = Swift.max(result, CGFloat(minimum)) }; if let maximum { result = Swift.min(result, CGFloat(maximum)) }; return result
    }
    private func flexSize(_ available: CGSize) -> CGSize {
        let horizontal = style.horizontal ?? (node.type == "Row")
        let visible = children.filter { $0.layoutShown }
        let mainLimit = horizontal ? available.width : available.height, crossLimit = horizontal ? available.height : available.width
        let mainFinite = isBounded(mainLimit), crossFinite = isBounded(crossLimit)
        let items = visible.map { child -> FlexLayout.Item in
            let childStyle = child.allocationStyle
            let intrinsic = child.sizeThatFits(CGSize(width: horizontal ? .greatestFiniteMagnitude : (crossFinite ? crossLimit : .greatestFiniteMagnitude), height: horizontal ? (crossFinite ? crossLimit : .greatestFiniteMagnitude) : .greatestFiniteMagnitude))
            let natural = horizontal ? intrinsic.width : intrinsic.height
            var basis = mainFinite
                ? childStyle.basis?.resolve(Double(mainLimit)) ?? (horizontal ? childStyle.width?.resolve(Double(mainLimit)) : childStyle.height?.resolve(Double(mainLimit))) ?? Double(natural)
                : Double(natural)
            let isTarget = ["Pressable", "Checkable", "TextField", "TextArea"].contains(child.node.type)
            if isTarget { basis = max(Double(child.minimumTouch), basis) }
            let min = max(isTarget ? Double(child.minimumTouch) : 0, (horizontal ? childStyle.minWidth : childStyle.minHeight)?.resolve(mainFinite ? Double(mainLimit) : nil) ?? 0)
            let max = (horizontal ? childStyle.maxWidth : childStyle.maxHeight)?.resolve(mainFinite ? Double(mainLimit) : nil) ?? .infinity
            return .init(basis: basis, grow: childStyle.grow, shrink: childStyle.shrink, minMain: min, maxMain: max, align: flexAlignment(child, horizontal: horizontal))
        }
        var config = FlexLayout.Config(); config.mainLimit = mainFinite ? Double(mainLimit) : nil; config.crossLimit = crossFinite ? Double(crossLimit) : nil
        config.exactMain = mainFinite && ((horizontal ? style.width : style.height) != nil || style.grow > 0); config.exactCross = crossFinite && ((horizontal ? style.height : style.width) != nil)
        config.wrap = style.wrap; config.mainGap = horizontal ? style.gapX : style.gapY; config.crossGap = horizontal ? style.gapY : style.gapX
        let rtl = effectiveUserInterfaceLayoutDirection == .rightToLeft
        config.align = style.align; config.justify = style.justify; config.content = style.content; config.stretchLines = style.stretchLines; config.reverseMain = horizontal ? (style.reverse != rtl) : style.reverse; config.reverseCross = horizontal ? style.wrapReverse : (style.wrapReverse != rtl)
        let result = FlexLayout.layout(items: items, config: config) { index, main in
            let proposal = horizontal ? CGSize(width: main, height: crossFinite ? crossLimit : .greatestFiniteMagnitude) : CGSize(width: crossFinite ? crossLimit : .greatestFiniteMagnitude, height: main)
            let measured = visible[index].sizeThatFits(proposal); return Double(horizontal ? measured.height : measured.width)
        }
        return horizontal ? CGSize(width: result.mainSize, height: result.crossSize) : CGSize(width: result.crossSize, height: result.mainSize)
    }

    private func flexAlignment(_ child: MountedNode, horizontal: Bool) -> FlexAlign? {
        let explicitCross = horizontal ? child.allocationStyle.height : child.allocationStyle.width
        // Match Android: stretch fills an automatic cross size, but must not
        // replace an explicit width/height (including percentage dimensions).
        if explicitCross != nil, (child.style.alignSelf ?? style.align) == .stretch { return .start }
        return child.style.alignSelf
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        motion?.geometry()
        layer.cornerRadius = min(desiredCornerRadius, bounds.width / 2, bounds.height / 2)
        if layer.shadowOpacity > 0 {
            layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: layer.cornerRadius).cgPath
        } else if layer.shadowPath != nil { layer.shadowPath = nil }
        guard layoutShown else { return }
        var visual = bounds
        if !targetLayout, motionHeight != nil, motion?.heightReveal == true || style.height == nil, let natural = motionNaturalHeight { visual.size.height = natural }
        if let chrome {
            let width = min(bounds.width, CGFloat(allocationStyle.width?.resolve(Double(bounds.width)) ?? Double(bounds.width)))
            let height = min(bounds.height, CGFloat(allocationStyle.height?.resolve(Double(bounds.height)) ?? Double(bounds.height)))
            visual = CGRect(x: bounds.midX - width / 2, y: bounds.midY - height / 2, width: width, height: height); chrome.frame = visual; chrome.layer.cornerRadius = min(desiredCornerRadius, width / 2, height / 2)
        }
        let area = visual.inset(by: UIEdgeInsets(top: padding.top, left: padding.left, bottom: padding.bottom, right: padding.right))
        if node.type == "Popup" { return }
        if let content { content.frame = area; return }
        if sharedManaged { scrollView?.frame = area; return }
        if ["Pressable", "Checkable"].contains(node.type), let child = children.first {
            let measured = child.sizeThatFits(area.size)
            let width = min(area.width, CGFloat(child.allocationStyle.width?.resolve(Double(area.width)) ?? Double(node.type == "Checkable" ? measured.width : area.width)))
            let height = min(area.height, measured.height)
            place(child,physicalRect(CGRect(x: area.midX - width / 2, y: area.midY - height / 2, width: width, height: height), scale: window?.screen.scale ?? UIScreen.main.scale))
            return
        }
        if ["Theme", "Direction", "Gesture"].contains(node.type) { if let child=children.first {place(child,area)}; return }
        if node.type == "Grid" { _ = gridSize(area.size, layout: true); return }
        if node.type == "Split", children.count == 3 {
            let horizontal = node.props["orientation"]?.string != "vertical", ratio = CGFloat(node.props["value"]?.number ?? 50) / 100
            let extent = horizontal ? area.width : area.height, handle = min(44, extent), first = max(0, extent - handle) * ratio
            children[0].frame = horizontal ? CGRect(x: area.minX, y: area.minY, width: first, height: area.height) : CGRect(x: area.minX, y: area.minY, width: area.width, height: first)
            children[1].frame = horizontal ? CGRect(x: area.minX + first, y: area.minY, width: handle, height: area.height) : CGRect(x: area.minX, y: area.minY + first, width: area.width, height: handle)
            children[2].frame = horizontal ? CGRect(x: area.minX + first + handle, y: area.minY, width: max(0, extent - first - handle), height: area.height) : CGRect(x: area.minX, y: area.minY + first + handle, width: area.width, height: max(0, extent - first - handle))
            return
        }
        if node.type == "Overlay" {
            for child in children where child.layoutShown {
                let measured = child.sizeThatFits(area.size)
                let fills = child.style.grow > 0
                let width = child.allocationStyle.width?.resolve(Double(area.width)).map { CGFloat($0) } ?? (fills ? area.width : min(area.width, measured.width))
                let height = child.allocationStyle.height?.resolve(Double(area.height)).map { CGFloat($0) } ?? (fills ? area.height : min(area.height, measured.height))
                let x = area.minX + (style.justify == .center ? (area.width - width) / 2 : style.justify == .end ? area.width - width : 0)
                let y = area.minY + (style.align == .center ? (area.height - height) / 2 : style.align == .end ? area.height - height : 0)
                place(child,physicalRect(CGRect(x: x, y: y, width: width, height: height), scale: window?.screen.scale ?? UIScreen.main.scale))
            }
            for child in children where !child.layoutShown && !child.motionVisible { place(child,.zero) }
            return
        }
        if let pageWidth {
            let pages = children.filter { $0.layoutShown }, rtl = effectiveUserInterfaceLayoutDirection == .rightToLeft
            for (index, child) in pages.enumerated() { child.frame = CGRect(x: CGFloat(rtl ? pages.count - 1 - index : index) * pageWidth, y: 0, width: pageWidth, height: area.height) }; return
        }
        if node.type == "Scroll", let scrollView, let child = children.first {
            let oldWidth = scrollView.bounds.width
            let oldPage = oldWidth > 0 ? (scrollView.contentOffset.x / oldWidth).rounded() : 0
            scrollView.frame = area; let horizontal = node.props["axis"]?.string == "horizontal"
            if horizontal, node.props["pageExtent"]?.string == "viewport" {
                var strip = child
                while strip.children.count == 1, let nested = strip.children.first, nested.node.type == "Row" { strip = nested }
                strip.pageWidth = area.width
            }
            let proposal = CGSize(width: horizontal ? .greatestFiniteMagnitude : area.width, height: horizontal ? area.height : .greatestFiniteMagnitude)
            let measured = child.sizeThatFits(proposal); child.frame = CGRect(origin: .zero, size: measured); scrollView.contentSize = measured
            child.layoutIfNeeded()
            guard motionCoordinator?.preparingText != true else {return}
            (scrollView as? PagedScrollView)?.reportMetrics()
            if let paged = scrollView as? PagedScrollView, !paged.paging { paged.restoreAnchor() }
            if let paged = scrollView as? PagedScrollView, paged.paging {
                if oldWidth > 0 && oldWidth != area.width { paged.scrollToNearest(x: oldPage * area.width) }
                if let page = paged.pendingPage { paged.pendingPage = nil; paged.scrollToPage(page) }
                else { paged.reportPage() }
            }
            (scrollView as? PagedScrollView)?.viewportChanged?()
            return
        }
        let horizontal = style.horizontal ?? (node.type == "Row")
        let visible = children.filter { $0.layoutShown }; for child in children where !child.layoutShown && !child.motionVisible { place(child,.zero) }
        let items = visible.map { child -> FlexLayout.Item in
            let measured = child.sizeThatFits(CGSize(width: horizontal ? .greatestFiniteMagnitude : area.width, height: horizontal ? area.height : .greatestFiniteMagnitude))
            let natural = horizontal ? measured.width : measured.height
            let mainLimit = Double(horizontal ? area.width : area.height)
            let childStyle = child.allocationStyle
            let basis = childStyle.basis?.resolve(mainLimit)
                ?? (horizontal ? childStyle.width : childStyle.height)?.resolve(mainLimit)
                ?? Double(natural)
            let minimum = max(["Pressable", "Checkable", "TextField", "TextArea"].contains(child.node.type) ? Double(child.minimumTouch) : 0, (horizontal ? child.style.minWidth : child.style.minHeight)?.resolve(mainLimit) ?? 0)
            let maximum = (horizontal ? child.style.maxWidth : child.style.maxHeight)?.resolve(mainLimit) ?? .infinity
            return .init(basis: basis, grow: child.style.grow, shrink: child.style.shrink, minMain: minimum, maxMain: maximum, align: flexAlignment(child, horizontal: horizontal))
        }
        var config = FlexLayout.Config(); config.mainLimit = Double(horizontal ? area.width : area.height); config.crossLimit = Double(horizontal ? area.height : area.width); config.exactMain = true; config.exactCross = true; config.wrap = style.wrap
        let rtl = effectiveUserInterfaceLayoutDirection == .rightToLeft
        config.mainGap = horizontal ? style.gapX : style.gapY; config.crossGap = horizontal ? style.gapY : style.gapX; config.align = style.align; config.justify = style.justify; config.content = style.content; config.stretchLines = style.stretchLines; config.reverseMain = horizontal ? (style.reverse != rtl) : style.reverse; config.reverseCross = horizontal ? style.wrapReverse : (style.wrapReverse != rtl)
        let result = FlexLayout.layout(items: items, config: config) { index, main in let measured = visible[index].sizeThatFits(horizontal ? CGSize(width: main, height: area.height) : CGSize(width: area.width, height: main)); return Double(horizontal ? measured.height : measured.width) }
        for (index, child) in visible.enumerated() where index < result.boxes.count {
            let box = result.boxes[index]
            let frame = horizontal ? CGRect(x: area.minX + box.main, y: area.minY + box.cross, width: box.mainSize, height: box.crossSize) : CGRect(x: area.minX + box.cross, y: area.minY + box.main, width: box.crossSize, height: box.mainSize)
            place(child,physicalRect(frame, scale: window?.screen.scale ?? UIScreen.main.scale))
        }
    }
}

@MainActor private final class Renderer {
    private let motion = MotionCoordinator()
    private var lastMotionEpoch: UInt64
    private var suppressPresence: Bool
    private var lastMotionPolicy: MotionPolicy?
    private var ghosts: [String: MountedNode] = [:]
    unowned let owner: RemoteViewController; let session: RemoteSession
    var mounted: [String: MountedNode] = [:], root: MountedNode?
    var forcePatch = false
    private var styles: [String: LayoutStyle] = [:]
    private var themes: [(DocumentTheme, RemoteTheme)] = []
    private func layoutStyle(_ classes: String) -> LayoutStyle {
        if let cached = styles[classes] { return cached }
        let style = LayoutStyle.parse(classes)
        if styles.count >= 512 { styles.removeAll(keepingCapacity: true) }
        styles[classes] = style; return style
    }
    private func resolvedTheme(_ scope: DocumentTheme) -> RemoteTheme {
        if let cached = themes.first(where: { $0.0 == scope }) { return cached.1 }
        let theme = owner.theme.merging(scope)
        if themes.count >= 32 { themes.removeFirst() }
        themes.append((scope, theme)); return theme
    }
    init(owner: RemoteViewController, session: RemoteSession) { self.owner = owner; self.session = session;lastMotionEpoch=session.motionEpoch;suppressPresence=session.hasPresented;motion.scene=owner.contentView }

    func render(_ graph: RenderNode) {
        if lastMotionEpoch != session.motionEpoch {
            lastMotionEpoch=session.motionEpoch; forcePatch=true; suppressPresence=true
            for view in mounted.values { view.motion?.release();view.motion=nil;view.motionHeight=nil;view.motionWidth=nil;view.motionNaturalHeight=nil }
            clearGhosts()
            motion.cancelTextTransitions()
        }
        if session.motionPolicy != .system || UIAccessibility.isReduceMotionEnabled {clearGhosts();motion.cancelTextTransitions()}
        if lastMotionPolicy != session.motionPolicy { forcePatch=true;lastMotionPolicy=session.motionPolicy }
        if forcePatch { themes.removeAll(keepingCapacity: true) }
        let started = ReloPerformance.begin("renderer.patch")
        defer { forcePatch = false; suppressPresence=false; ReloPerformance.end("renderer.patch", started) }
        var logical = Set<String>()
        func collect(_ node: RenderNode) { logical.insert(node.id); node.children.forEach(collect) }
        collect(graph)
        let textCaptures=captureTextLayouts(graph)
        if root?.node.revision != graph.revision {
            var continuous=false
            func expanding(_ node:RenderNode) {
                if let old=mounted[node.id], (old.motion?.plan?.mask ?? 0) & 192 != 0,
                   old.node.shown != node.shown || old.node.classes != node.classes { continuous=true }
                node.children.forEach(expanding)
            }
            expanding(graph)
            if !continuous {for view in mounted.values {view.motion?.prepareLayout()}}
        }
        let removed=Set(mounted.keys).subtracting(logical)
        for id in removed where !removed.contains(where: { id.hasPrefix($0+"/") }) { makeExit(id) }
        var visited = Set<String>(); let next = patch(graph, ancestorShown: true, visited: &visited)
        for id in removed { destroy(id) }
        if root !== next { root?.removeFromSuperview(); root = next; owner.contentView.addSubview(next) }
        if next.needsContentLayout { owner.contentView.setNeedsLayout(); owner.contentView.invalidateIntrinsicContentSize(); next.needsContentLayout = false }
        if !textCaptures.isEmpty { prepareTextDestinations(textCaptures) }
        func presentations(_ node: RenderNode) {
            if let host = mounted[node.id], let popup = host.popup {
                if host.effectivelyVisible, let child = host.children.first {
                    host.motion?.completed=nil; popup.resumeInteraction(); popup.anchor = node.presentationAnchor.flatMap { mounted[$0] }; popup.mount(child, in: owner)
                } else if host.motion?.running == true {
                    popup.beginDismissal()
                    host.motion?.completed = { [weak host, weak popup] in if host?.node.props["value"]?.bool != true { popup?.unmount() } }
                } else { popup.unmount() }
            }
            node.children.forEach(presentations)
        }
        presentations(graph)
        for host in mounted.values {
            host.motion?.refreshForeground()
            host.motionAllowed = session.motionPolicy == .system && host.node.theme.motion == .system && !UIAccessibility.isReduceMotionEnabled && UIApplication.shared.applicationState != .background
        }
        for host in mounted.values {
            if let targetID = host.node.labelTarget, let target = mounted[targetID] {
                let label = host.node.props["text"]?.string
                let editor = (target.content as? InputBox)?.editor ?? target.content ?? target
                if target.node.props["label"]?.string?.isEmpty != false { editor.accessibilityLabel = label }
                host.content?.isUserInteractionEnabled = true
                if host.gestureRecognizers?.isEmpty != false { host.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(focusLabel(_:)))) }
            }
        }
    }

    private func captureTextLayouts(_ graph:RenderNode)->[TextLayoutCapture] {
        var labels=[MountedNode](), seen=Set<String>()
        func collect(_ host:MountedNode) {
            if host.node.type=="Text",host.effectivelyVisible,host.window != nil,seen.insert(host.node.id).inserted { labels.append(host) }
            host.children.forEach(collect)
        }
        func changed(_ node:RenderNode) {
            if let host=mounted[node.id],host.motionAllowed,(host.motion?.plan?.mask ?? 0)&192 != 0,host.node.revision != node.revision {collect(host)}
            node.children.forEach(changed)
        }
        changed(graph)
        var captures=[TextLayoutCapture](),pixels:CGFloat=0
        for host in labels.prefix(64) {
            guard let label=host.content as? UILabel,label.bounds.width>0,label.bounds.height>0,
                  label.convert(label.bounds,to:owner.view).intersects(owner.view.bounds) else {continue}
            var ancestor=host.superview,visible=true
            while let view=ancestor {
                if view.clipsToBounds && !label.convert(label.bounds,to:view).intersects(view.bounds) {visible=false;break}
                ancestor=view.superview
            }
            guard visible else {continue}
            let surface=motion.textSurface(label),scale=host.window?.screen.scale ?? UIScreen.main.scale
            let cost=surface.bounds.width*surface.bounds.height*scale*scale
            guard cost>0,cost<=1_000_000,pixels+cost<=4_000_000 else {continue}
            let format=UIGraphicsImageRendererFormat();format.scale=scale;format.opaque=false
            let image=UIGraphicsImageRenderer(bounds:surface.bounds,format:format).image {surface.layer.render(in:$0.cgContext)}
            captures.append(TextLayoutCapture(host:host,label:label,image:image,frame:surface.frame,width:label.bounds.width,text:label.text,font:label.font));pixels += cost
        }
        return captures
    }
    private func prepareTextDestinations(_ captures:[TextLayoutCapture]) {
        // A synchronous destination pass supplies stable native text endpoints.
        // Never publish it as a frame or feed it back into the spring/projection state.
        let saved=mounted.values.map {($0,$0.style,$0.padding)}
        let offsets=saved.compactMap {host,_,_ -> (PagedScrollView,CGPoint)? in
            guard let scroll=host.scrollView as? PagedScrollView else {return nil}
            return (scroll,scroll.contentOffset)
        }
        CATransaction.begin();CATransaction.setDisableActions(true)
        motion.preparingText=true
        for (scroll,_) in offsets {scroll.preparingTextLayout=true}
        motion.targetLayout=true
        for (host,_,_) in saved {
            if let plan=host.motion?.plan {
                let target=LayoutStyle.parse(plan.style)
                host.style.gapX=target.gapX;host.style.gapY=target.gapY
                host.padding=parsePadding(plan.style,rtl:host.renderDirection == .rightToLeft)
            }
            host.invalidateMeasurement(presentationOnly: PresentationLayout.comparisonEnabled)
        }
        owner.contentView.setNeedsLayout();owner.contentView.layoutIfNeeded()
        for capture in captures {motion.crossfade(capture)}
        for (host,style,padding) in saved {host.style=style;host.padding=padding;host.invalidateMeasurement(presentationOnly: PresentationLayout.comparisonEnabled)}
        motion.targetLayout=false
        owner.contentView.setNeedsLayout();owner.contentView.layoutIfNeeded()
        for (scroll,offset) in offsets {scroll.setContentOffset(offset,animated:false);scroll.preparingTextLayout=false;scroll.restoreAnchor();scroll.reportMetrics();if let page=scroll.pendingPage {scroll.pendingPage=nil;scroll.scrollToPage(page)} else {scroll.reportPage()}}
        motion.preparingText=false
        refreshImageViewport()
        CATransaction.commit()
    }

    private func patch(_ node: RenderNode, ancestorShown: Bool, visited: inout Set<String>, parent: MountedNode? = nil) -> MountedNode {
        visited.insert(node.id)
        let existed = mounted[node.id]?.node.type == node.type
        let view: MountedNode
        if let old = mounted[node.id], old.node.type == node.type { view = old }
        else {
            if mounted[node.id] != nil { destroy(node.id) }; view = make(node); view.motionCoordinator = motion
            if let ghost=ghosts.removeValue(forKey:node.id),let old=ghost.motion { let next=MotionPresentation(view,motion);old.handoff(to:next);view.motion=next;old.release();ghost.removeFromSuperview() }
            mounted[node.id] = view
        }
        let visible = ancestorShown && node.shown && (node.type != "Popup" || node.props["value"]?.bool == true)
        if PresentationLayout.comparisonEnabled, ["List", "Popup"].contains(parent?.node.type ?? ""), view.sharedScope == nil { view.sharedScope = PresentationLayout() }
        let selectionOwner = parent?.node.type == "SelectionGroup" ? parent : parent?.selectionOwner
        let groupSelection: Bool?
        if let value = node.props["itemValue"], let group = selectionOwner {
            groupSelection = group.node.props["mode"]?.string == "focus" ? nil : group.node.props["mode"]?.string == "multiple" ? group.node.props["value"]?.array?.contains(value) == true : group.node.props["value"] == value
        } else { groupSelection = nil }
        let direction: UIUserInterfaceLayoutDirection = node.type == "Direction" ? (node.props["value"]?.string == "rtl" ? .rightToLeft : .leftToRight) : parent?.renderDirection ?? owner.view.effectiveUserInterfaceLayoutDirection
        let inheritedChanged = view.renderDirection != direction || view.selectedInGroup != groupSelection || view.inheritedForeground != (parent?.logicalForeground ?? parent?.tintColor) || view.inheritedFont != (parent?.resolvedFont ?? "body") || view.inheritedWeight != parent?.resolvedWeight || view.inheritedSelected != (parent?.resolvedSelected ?? false)
        if existed, !forcePatch, node.revision != 0, view.node.revision == node.revision,
           !inheritedChanged, view.effectivelyVisible == visible, view.layoutParent === parent {
            ReloPerformance.increment("renderer.skip")
            return view
        }
        ReloPerformance.increment("renderer.node")
        let geometryChanged = !existed || forcePatch || view.node.revision == 0 || measurementProps(view.node) != measurementProps(node) || view.node.theme.fonts != node.theme.fonts || view.node.classes != node.classes || view.node.shown != node.shown || view.node.children.map(\.id) != node.children.map(\.id) || inheritedChanged
        view.layoutParent = parent; view.renderDirection = direction
        if geometryChanged { view.invalidateMeasurement() }
        if forcePatch { view.styleInput = nil }
        view.node = node; view.style = layoutStyle(node.classes); if node.type == "SelectionGroup" { view.style.horizontal = node.props["orientation"]?.string != "vertical" }; view.padding = parsePadding(node.classes, rtl: direction == .rightToLeft)
        let compact = ["Pressable", "Checkable", "TextField", "TextArea"].contains(node.type) && ([view.style.width, view.style.height].compactMap { $0?.resolve(nil) }.contains { $0 < 44 })
        if compact && view.chrome == nil { let chrome = UIView(); chrome.isUserInteractionEnabled = false; view.chrome = chrome; view.addSubview(chrome) }
        if !compact { view.chrome?.removeFromSuperview(); view.chrome = nil }
        view.theme = resolvedTheme(node.theme); view.effectivelyVisible = ancestorShown && node.shown && (node.type != "Popup" || node.props["value"]?.bool == true)
        view.motionAllowed = !suppressPresence && session.motionPolicy == .system && node.theme.motion == .system && !UIAccessibility.isReduceMotionEnabled && UIApplication.shared.applicationState != .background
        (view.scrollView as? PagedScrollView)?.captureAnchor()
        if node.type == "Direction" { view.semanticContentAttribute = node.props["value"]?.string == "rtl" ? .forceRightToLeft : .forceLeftToRight }
        view.inheritedForeground = parent?.logicalForeground ?? parent?.tintColor; view.inheritedFont = parent?.resolvedFont ?? "body"; view.inheritedWeight = parent?.resolvedWeight
        view.tableOwner = parent?.node.props["semantics"]?.string == "table" ? parent : parent?.tableOwner
        view.selectionOwner = parent?.node.type == "SelectionGroup" ? parent : parent?.selectionOwner
        if let value = node.props["itemValue"], let group = view.selectionOwner { view.selectedInGroup = group.node.props["mode"]?.string == "focus" ? nil : group.node.props["mode"]?.string == "multiple" ? group.node.props["value"]?.array?.contains(value) == true : group.node.props["value"] == value } else { view.selectedInGroup = nil }
        view.inheritedSelected = parent?.resolvedSelected ?? false
        if view.content == nil || view.adapter != nil { applyStyle(view, node, recursive: false) }
        if node.type == "Icon", (node.props["paths"] != nil) != (view.content is PathIconView) {
            view.content?.removeFromSuperview()
            if node.props["paths"] != nil { leaf(PathIconView(), in: view) } else { let icon = UIImageView(); icon.contentMode = .scaleAspectFit; leaf(icon, in: view) }
        }
        let children = node.type == "List" ? [] : node.children.map { patch($0, ancestorShown: view.effectivelyVisible, visited: &visited, parent: view) }; view.children = children
        if let list = view.content as? ReloCollectionView {
            list.mount = { [weak self, weak view] item in guard let self else { return MountedNode(node: item) }; var rowVisited = Set<String>();let prior=self.suppressPresence;self.suppressPresence=true;let row=self.patch(item, ancestorShown: view?.effectivelyVisible == true, visited: &rowVisited, parent: view);self.suppressPresence=prior;@MainActor func restore(_ host:MountedNode){host.motionAllowed=self.session.motionPolicy == .system && host.node.theme.motion == .system && !UIAccessibility.isReduceMotionEnabled;host.children.forEach(restore)};restore(row);return row }
            list.unmount = { [weak self] in self?.destroyPresentation($0) }
            list.update(node.children)
        }
        if let container = view.adapter?.childContainer { order(children, in: container) }
        else if let scroll = view.scrollView { order(children, in: scroll) }
        else if view.content == nil && node.type != "Popup" { order(children, in: view) }
        if let chrome = view.chrome { view.sendSubviewToBack(chrome) }
        patchContent(view, node)
        view.motion?.numeric(node)
        view.motion?.refreshForeground()
        if view.motion == nil { view.motionVisible=node.shown }
        if node.type == "Split", let handle = children.dropFirst().first {
            if handle.adjust == nil { handle.addGestureRecognizer(UIPanGestureRecognizer(target: self, action: #selector(splitDrag(_:)))) }
            handle.adjustmentValue = node.props["value"]?.number ?? 50; handle.isAccessibilityElement = true; handle.accessibilityTraits = .adjustable; handle.accessibilityLabel = node.props["label"]?.string; handle.accessibilityValue = "\(Int(handle.adjustmentValue))%"
            handle.adjust = { [weak self, weak view] value in guard let view else { return }; let minimum = view.node.props["min"]?.number ?? 10, maximum = view.node.props["max"]?.number ?? 90; self?.session.input(id: view.node.id, value: .number(min(maximum, max(minimum, value)))) }
        }
        view.isHidden = !node.shown && !view.motionVisible; view.accessibilityElementsHidden = !node.shown; view.isUserInteractionEnabled = node.shown; view.reloNodeID = node.id; if geometryChanged { view.setNeedsLayout() }
        if !view.effectivelyVisible { view.endEditing(true) }
        return view
    }

    private func order(_ children: [MountedNode], in parent: UIView) {
        for (index, child) in children.enumerated() {
            if child.superview !== parent || parent.subviews.indices.contains(index) && parent.subviews[index] !== child {
                parent.insertSubview(child, at: index)
            }
        }
    }

    private func make(_ node: RenderNode) -> MountedNode {
        let host = MountedNode(node: node)
        switch node.type {
        case "Text": leaf(UILabel(), in: host)
        case "Icon": if node.props["paths"] != nil { leaf(PathIconView(), in: host) } else { let icon = UIImageView(); icon.contentMode = .scaleAspectFit; leaf(icon, in: host) }
        case "Button": let button = StyledButton(type: .system); button.addAction(UIAction { [weak self, weak host] _ in if let id = host?.node.id { self?.session.dispatch(id: id, event: "press") } }, for: .touchUpInside); button.stateChanged = { [weak host] in if let host { applyStyle(host, host.node) } }; leaf(button, in: host)
        case "Pressable", "Checkable":
            let tap = UITapGestureRecognizer(target: self, action: #selector(press(_:)))
            host.addGestureRecognizer(tap)
            host.activate = { [weak self, weak host] in if let host { self?.activate(host) } }
            host.navigateFocus = { [weak self, weak host] key in if let host { self?.moveFocus(host, key: key) } }
        case "Range": let range = RangeControl(); range.onChange = { [weak self, weak host] value in if let id = host?.node.id { self?.session.input(id: id, value: value) } }; leaf(range, in: host)
        case "Scrollbar": let control = ScrollbarView(); control.change = { [weak self] value in self?.session.input(id: node.id, value: .number(value)) }; leaf(control, in: host)
        case "Meter": leaf(MeterView(), in: host)
        case "RichText": let text = RichTextView(); text.onLink = { [weak self, weak host] url in if let id = host?.node.id { self?.session.dispatch(id: id, event: "link", payload: .object(["url": .string(url)])) } }; leaf(text, in: host)
        case "Popup": let popup = PopupSurface();popup.motionGeometry={ [weak host] in host?.motion?.geometry() }; popup.requestClose = { [weak self, weak host] in if let id = host?.node.id { self?.session.input(id: id, value: .bool(false)) } }; host.popup = popup
        case "Gesture":
            if node.props["kind"]?.string == "longPress" { let gesture = UILongPressGestureRecognizer(target: self, action: #selector(gesture(_:))); gesture.minimumPressDuration = node.props["duration"]?.number ?? 0.5; host.addGestureRecognizer(gesture) }
            else { host.addGestureRecognizer(UIPanGestureRecognizer(target: self, action: #selector(gesture(_:)))) }
        case "TextField":
            let editor = ReloTextField(); let box = InputBox(editor: editor); leaf(box, in: host)
            editor.changed = { [weak self, weak host] in if let id = host?.node.id { self?.session.input(id: id, value: .string($0)) } }; editor.submitted = { [weak self, weak host] in if let id = host?.node.id { self?.session.dispatch(id: id, event: "submit") } }; editor.focusChanged = { [weak host] _ in if let host { applyStyle(host, host.node) } }
        case "TextArea":
            let editor = ReloTextView(); let box = InputBox(editor: editor); leaf(box, in: host)
            editor.changed = { [weak self, weak host] in if let id = host?.node.id { self?.session.input(id: id, value: .string($0)) } }; editor.focusChanged = { [weak host] _ in if let host { applyStyle(host, host.node) } }
        case "Toggle": let toggle = UISwitch(); toggle.addAction(UIAction { [weak self, weak host] action in if let control = action.sender as? UISwitch, let id = host?.node.id { self?.session.input(id: id, value: .bool(control.isOn)) } }, for: .valueChanged); let box = InputBox(editor: toggle); leaf(box, in: host)
        case "Progress": let progress = UIActivityIndicatorView(style: .medium); progress.startAnimating(); leaf(progress, in: host)
        case "Divider": let separator = UIView(); separator.frame.size.height = 1 / UIScreen.main.scale; leaf(separator, in: host)
        case "Image":
            let image = ReloImageView(); image.clipsToBounds = true
            image.requestLayoutReload = { [weak self, weak image, weak host] in guard let self, let image, let host else { return }; self.patchImage(image, node: host.node, host: host) }
            leaf(image, in: host)
        case "Scroll": let scroll = PagedScrollView(); scroll.alwaysBounceVertical = node.props["axis"]?.string != "horizontal"; scroll.alwaysBounceHorizontal = node.props["axis"]?.string == "horizontal"; scroll.onPageChange = { [weak self, weak host] index, count in if let id = host?.node.id { self?.session.dispatch(id: id, event: "pageChange", payload: .object(["index": .number(Double(index)), "count": .number(Double(count))])) } }; host.scrollView = scroll; host.addSubview(scroll)
        case "List": let list=ReloCollectionView();list.viewportChanged = { [weak self] in self?.motion.refreshLoopViewports() };leaf(list, in: host)
        default:
            if let factory = node.platform as? AnyViewFactory, let decoded = node.decoded {
                do { let adapter = try factory.make { [weak self, weak host] event, payload in if let id = host?.node.id { self?.session.dispatch(id: id, event: event, payload: payload) } }; host.adapter = adapter; leaf(adapter.view, in: host) } catch { owner.report(error) }
            }
        }
        return host
    }
    @objc private func focusLabel(_ recognizer: UITapGestureRecognizer) {
        guard let host = recognizer.view as? MountedNode, let id = host.node.labelTarget, let target = mounted[id], target.effectivelyVisible, target.node.props["enabled"]?.bool != false else { return }
        ((target.content as? InputBox)?.editor ?? target.content ?? target).becomeFirstResponder()
    }
    @objc private func press(_ recognizer: UITapGestureRecognizer) {
        guard let host = recognizer.view as? MountedNode, host.node.props["enabled"]?.bool != false else { return }
        activate(host)
    }
    private func activate(_ host: MountedNode) {
        guard host.effectivelyVisible, host.node.props["enabled"]?.bool != false else { return }
        if host.node.type == "Checkable" { session.input(id: host.node.id, value: .bool(host.node.props["role"]?.string == "radio" ? true : host.node.props["value"]?.bool != true)); return }
        session.dispatch(id: host.node.id, event: "press")
        if let value = host.node.props["itemValue"], let group = group(of: host) {
            if group.node.props["mode"]?.string == "focus" { session.dispatch(id: group.node.id, event: "activate", payload: .object(["value":value,"label":host.node.props["label"] ?? .string("")])); return }
            let selected = group.node.props["value"] ?? .null
            if group.node.props["mode"]?.string == "multiple" {
                var values = selected.array ?? []; if let index = values.firstIndex(of: value) { values.remove(at: index) } else { values.append(value) }
                session.input(id: group.node.id, value: .array(values))
            } else { session.input(id: group.node.id, value: value) }
        }
    }
    private func group(of host: MountedNode) -> MountedNode? {
        if let group = host.selectionOwner { return group }
        var ancestor = host.superview
        while let view = ancestor { if let group = view as? MountedNode, group.node.type == "SelectionGroup" { return group }; ancestor = view.superview }
        return nil
    }
    private func moveFocus(_ host: MountedNode, key: String) {
        guard let group = group(of: host) else { return }
        var candidates: [MountedNode] = []
        func collect(_ node: MountedNode) { if node.node.type == "SelectionGroup", node !== group { return }; if (node.node.props["itemValue"] != nil || group.node.props["mode"]?.string == "focus" && node.node.type == "Checkable"), node.effectivelyVisible, node.node.props["enabled"]?.bool != false { candidates.append(node) }; node.children.forEach(collect) }
        group.children.forEach(collect)
        guard let index = candidates.firstIndex(where: { $0 === host }), !candidates.isEmpty else { return }
        let navigationKeys = [UIKeyCommand.inputUpArrow, UIKeyCommand.inputDownArrow, UIKeyCommand.inputLeftArrow, UIKeyCommand.inputRightArrow, "\u{F729}", "\u{F72B}"]
        if !navigationKeys.contains(key) {
            let now = Date(); let next = key.lowercased()
            group.focusPrefix = now.timeIntervalSince(group.focusPrefixTime) > 0.7 || group.focusPrefix == next ? next : group.focusPrefix + next; group.focusPrefixTime = now
            let ordered = Array(candidates.dropFirst(index + 1)) + Array(candidates.prefix(index + 1))
            if let target = ordered.first(where: { $0.node.props["label"]?.string?.lowercased().hasPrefix(group.focusPrefix) == true }) { target.becomeFirstResponder() }; return
        }
        let grid = group.node.props["orientation"]?.string == "grid"
        let horizontal = group.node.props["orientation"]?.string != "vertical"
        if !grid && horizontal && [UIKeyCommand.inputUpArrow, UIKeyCommand.inputDownArrow].contains(key) { return }
        if !grid && !horizontal && [UIKeyCommand.inputLeftArrow, UIKeyCommand.inputRightArrow].contains(key) { return }
        var backwards = [UIKeyCommand.inputUpArrow, UIKeyCommand.inputLeftArrow].contains(key)
        if horizontal && group.effectiveUserInterfaceLayoutDirection == .rightToLeft { backwards.toggle() }
        let step = grid && [UIKeyCommand.inputUpArrow, UIKeyCommand.inputDownArrow].contains(key) ? Int(group.node.props["columns"]?.number ?? 1) : 1
        let target = key == "\u{F729}" ? 0 : key == "\u{F72B}" ? candidates.count - 1 : (index + (backwards ? candidates.count - step % candidates.count : step)) % candidates.count
        candidates[target].becomeFirstResponder()
        if group.node.props["mode"]?.string != "multiple", group.node.props["activation"]?.string != "manual" { activate(candidates[target]) }
    }
    @objc private func gesture(_ recognizer: UIGestureRecognizer) {
        guard let host = recognizer.view as? MountedNode, host.effectivelyVisible, host.node.props["enabled"]?.bool != false else { return }
        if recognizer is UILongPressGestureRecognizer, recognizer.state != .began { return }
        let pan = recognizer as? UIPanGestureRecognizer, translation = pan?.translation(in: host) ?? .zero
        let phase = recognizer.state == .began ? "began" : recognizer.state == .changed ? "changed" : recognizer.state == .ended ? "ended" : "cancelled"
        session.dispatch(id: host.node.id, event: "gesture", payload: .object(["phase": .string(phase), "x": .number(translation.x), "y": .number(translation.y)]))
    }
    @objc private func splitDrag(_ recognizer: UIPanGestureRecognizer) {
        guard let handle = recognizer.view as? MountedNode, let split = handle.superview as? MountedNode, split.node.type == "Split", split.node.props["enabled"]?.bool != false else { return }
        if recognizer.state == .began { handle.dragStart = split.node.props["value"]?.number ?? 50 }
        let horizontal = split.node.props["orientation"]?.string != "vertical", delta = recognizer.translation(in: split)
        let extent = max(1, (horizontal ? split.bounds.width : split.bounds.height) - 44)
        handle.adjust?(handle.dragStart + Double(horizontal && split.effectiveUserInterfaceLayoutDirection == .rightToLeft ? -delta.x : horizontal ? delta.x : delta.y) / Double(extent) * 100)
    }
    private func leaf(_ content: UIView, in host: MountedNode) { host.content = content; host.addSubview(content) }

    private func patchContent(_ host: MountedNode, _ node: RenderNode) {
        let enabled = node.props["enabled"]?.bool ?? true
        host.content?.isUserInteractionEnabled = enabled
        (host.content as? UIControl)?.isEnabled = enabled
        if let label = host.content as? UILabel {
            let text = node.props["text"]?.string ?? ""
            if host.effectivelyVisible, ["polite", "assertive"].contains(node.props["live"]?.string ?? ""), host.lastAnnouncement != text {
                host.lastAnnouncement = text
                Task { @MainActor [weak host] in guard let host, host.window != nil, host.effectivelyVisible, !text.isEmpty else { return }; UIAccessibility.post(notification: .announcement, argument: text) }
            }
            if !host.effectivelyVisible { host.lastAnnouncement = nil }
            label.text = node.props["text"]?.string; label.numberOfLines = node.props["maxLines"]?.number.map(Int.init) ?? 0; label.isAccessibilityElement = true }
        if ["Pressable", "Checkable"].contains(node.type) { host.isAccessibilityElement = true; host.accessibilityLabel = node.props["label"]?.string; host.accessibilityHint = node.props["accessibilityHint"]?.string; host.accessibilityTraits = node.props["role"]?.string == "link" ? .link : .button
            if !enabled { host.accessibilityTraits.insert(.notEnabled) }
            if host.selectedInGroup ?? (node.props["selected"]?.bool == true || node.type == "Checkable" && node.props["value"]?.bool == true) { host.accessibilityTraits.insert(.selected) }
            if node.props["role"]?.string == "radio" { host.accessibilityValue = host.accessibilityTraits.contains(.selected) ? "Selected" : "Not selected" }
            if node.type == "Checkable" { host.accessibilityValue = node.props["value"] == .null ? "Mixed" : node.props["value"]?.bool == true ? "On" : "Off" }
            else if let expanded = node.props["expanded"]?.bool { host.accessibilityValue = expanded ? "Expanded" : "Collapsed" }
            host.children.forEach { $0.accessibilityElementsHidden = true } }
        if node.type == "Icon", let icon = host.content as? UIImageView {
            let symbol = ["search":"magnifyingglass","heart":"heart","heart.fill":"heart.fill","suitcase":"suitcase.rolling","ski":"figure.skiing.downhill","gift":"gift.fill","tag":"tag.fill","news":"newspaper.fill","shield":"shield.fill","bell":"bell.fill","menu":"line.3.horizontal","back":"chevron.left","more":"ellipsis","check":"checkmark","star":"star.fill","circle":"circle.fill","person":"person.fill"][node.props["name"]?.string ?? ""] ?? "questionmark"
            icon.image = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 18, weight: .medium))
            icon.isAccessibilityElement = node.props["label"]?.string?.isEmpty == false
        }
        if let icon = host.content as? PathIconView {
            icon.geometry = node.decoded as? IconGeometry; icon.viewBox = node.props["viewBox"]?.array?.compactMap(\.number) ?? [0, 0, 24, 24]
            icon.strokeWidth = node.props["strokeWidth"]?.number ?? 2; icon.drawsFill = node.props["fill"]?.string == "currentColor"; icon.drawsStroke = node.props["stroke"]?.string != "none"
            icon.lineCap = node.props["lineCap"]?.string == "butt" ? .butt : node.props["lineCap"]?.string == "square" ? .square : .round
            icon.lineJoin = node.props["lineJoin"]?.string == "miter" ? .miter : node.props["lineJoin"]?.string == "bevel" ? .bevel : .round
            icon.evenOdd = node.props["fillRule"]?.string == "evenodd"; icon.setNeedsDisplay()
        }
        if let scrollbar = host.content as? ScrollbarView { scrollbar.update(node.props) }
        if let range = host.content as? RangeControl { range.update(node.props) }
        if let meter = host.content as? MeterView { meter.update(node.props) }
        if let popup = host.popup {
            popup.mode = node.props["mode"]?.string ?? "modal"; popup.side = node.props["side"]?.string ?? "bottom"; popup.dismissible = node.props["dismissible"]?.bool != false
            popup.detents = node.props["detents"]?.array?.compactMap(\.number) ?? []; popup.detent = Int(node.props["detent"]?.number ?? 0)
            popup.requestDetent = { [weak self] index in self?.session.dispatch(id: node.id, event: "detentChange", payload: .object(["value": .number(Double(index))])) }
            popup.anchor = node.presentationAnchor.flatMap { mounted[$0] }
            popup.panel.accessibilityLabel = node.props["label"]?.string; popup.panel.accessibilityHint = node.props["description"]?.string
        }
        if let button = host.content as? UIButton { button.setTitle(node.props["title"]?.string, for: .normal); button.isEnabled = enabled; button.accessibilityTraits = enabled ? .button : [.button, .notEnabled] }
        if let box = host.content as? InputBox {
            box.editorOnly = node.props["presentation"]?.string == "editor"; box.label.text = node.props["label"]?.string; box.label.isHidden = box.editorOnly || box.label.text?.isEmpty != false
            box.message.text = node.props["validationMessage"]?.string; box.message.isHidden = box.editorOnly || box.message.text?.isEmpty != false
            box.isAccessibilityElement = false; box.editor.isAccessibilityElement = true; box.editor.accessibilityLabel = node.props["label"]?.string; box.editor.accessibilityHint = [node.props["accessibilityHint"]?.string, node.props["validationMessage"]?.string].compactMap { $0 }.joined(separator: ". ")
            if let field = box.editor as? ReloTextField { field.setRemoteText(node.props["value"]?.string ?? ""); field.isEnabled = enabled; field.isSecureTextEntry = node.props["secure"]?.bool ?? false; field.placeholder = node.props["placeholder"]?.string; applyInputTraits(field, node) }
            if let area = box.editor as? ReloTextView { area.setRemoteText(node.props["value"]?.string ?? ""); area.isEditable = enabled; area.autocorrectionType = node.props["autocorrect"]?.bool == false ? .no : .default }
            if let toggle = box.editor as? UISwitch { toggle.setOn(node.props["value"]?.bool ?? false, animated: false); toggle.isEnabled = enabled }
        }
        if let progress = host.content as? UIActivityIndicatorView { node.shown ? progress.startAnimating() : progress.stopAnimating(); progress.accessibilityLabel = node.props["label"]?.string }
        if let separator = host.content, node.type == "Divider" { separator.backgroundColor = owner.theme.color("separator", traits: host.traitCollection) }
        if let image = host.content as? ReloImageView { patchImage(image, node: node, host: host) }
        if let scroll = host.scrollView as? PagedScrollView { scroll.logicalPages = node.props["pageExtent"]?.string == "viewport"; scroll.paging = node.props["paging"]?.bool == true; scroll.boundPage = node.props["page"]?.number.map(Int.init); scroll.followsEnd = node.props["follow"]?.string == "end"; scroll.showsHorizontalScrollIndicator = node.props["indicators"]?.bool != false; scroll.showsVerticalScrollIndicator = node.props["indicators"]?.bool != false; scroll.horizontalAxis = node.props["axis"]?.string == "horizontal"; scroll.onScroll = node.observedEvents.contains("scroll") ? { [weak self] offset, end, content, viewport in self?.session.dispatch(id: node.id, event: "scroll", payload: .object(["offset": .number(offset), "atEnd": .bool(end), "content": .number(content), "viewport": .number(viewport)])) } : nil; scroll.viewportChanged = { [weak self] in self?.refreshImageViewport() } }
        let semantics = node.props["semantics"]?.string ?? "none"
        host.accessibilityContainerType = semantics == "table" ? .dataTable : .none
        if ["cell", "columnHeader", "rowHeader", "heading"].contains(semantics) {
            host.isAccessibilityElement = true
            host.accessibilityLabel = node.props["label"]?.string ?? node.props["text"]?.string
            host.accessibilityTraits = ["heading", "columnHeader", "rowHeader"].contains(semantics) ? .header : .staticText
            host.content?.accessibilityElementsHidden = true; host.children.forEach { $0.accessibilityElementsHidden = true }
        }
        host.adapter?.setVisible(host.effectivelyVisible)
        if let decoded = node.decoded { host.adapter?.update(decoded) }
        if host.content != nil { applyStyle(host, node, recursive: false) }
        if !(host.content is InputBox), host.adapter == nil {
            host.content?.isAccessibilityElement = ["Text", "Button", "Progress", "Meter"].contains(node.type) || (node.type == "Icon" && node.props["label"]?.string?.isEmpty == false) || (node.type == "Image" && node.props["label"]?.string?.isEmpty == false)
            host.content?.accessibilityLabel = node.props["label"]?.string ?? (node.type == "Text" ? node.props["text"]?.string : host.content?.accessibilityLabel)
            host.content?.accessibilityHint = node.props["accessibilityHint"]?.string
        }
    }

    private func refreshImageViewport() {
        guard !motion.preparingText else {return}
        motion.refreshLoopViewports()
        for host in mounted.values { if let image = host.content as? ReloImageView { patchImage(image, node: host.node, host: host) } }
    }

    private func patchImage(_ image: ReloImageView, node: RenderNode, host: MountedNode) {
        image.contentMode = node.props["fit"]?.string == "cover" ? .scaleAspectFill : .scaleAspectFit
        guard host.effectivelyVisible else { image.task?.cancel(); image.task = nil; image.requestKey = ""; return }
        guard image.bounds.width > 0, image.bounds.height > 0 else { return }
        // Intersect every enclosing viewport, including nested horizontal shelves.
        // Keep a modest prefetch margin and cancel queued work as it leaves that range.
        var ancestor = image.superview
        var inViewport = true
        while let view = ancestor {
            if view is UIScrollView || view === owner.contentView {
                let rect = image.convert(image.bounds, to: view)
                if !rect.intersects(view.bounds.insetBy(dx: -100, dy: -100)) { inViewport = false; break }
            }
            ancestor = view.superview
        }
        guard inViewport else { if image.task != nil { image.task?.cancel(); image.task = nil; image.requestKey = "" }; return }
        guard let source = node.props["source"]?.string, let url = URL(string: source) else { image.task?.cancel(); image.requestKey = "invalid:\(node.props["source"]?.description ?? "missing")"; image.image = node.props["placeholder"]?.string == "none" ? nil : UIImage(systemName: "photo"); return }
        let target = image.bounds.size
        let scale = host.window?.screen.scale ?? UIScreen.main.scale
        let sourceIdentity = url.absoluteString
        let key = "\(sourceIdentity)|\(ImageTarget.pixels(target, scale: scale))|\(scale)"; guard key != image.requestKey else { return }
        image.requestKey = key; image.task?.cancel()
        if image.displayedSource != sourceIdentity { image.image = node.props["placeholder"]?.string == "none" ? nil : UIImage(systemName: "photo") }
        ReloPerformance.increment("image.request")
        let loader = owner.imageLoader
        image.task = Task { [weak image, weak self] in
            do { let value = try await loader.image(source: url, targetSize: target, scale: scale); guard !Task.isCancelled, image?.requestKey == key else { return }; image?.image = value; image?.displayedSource = sourceIdentity; image?.task = nil; ReloPerformance.increment("image.complete"); self?.session.dispatch(id: node.id, event: "load", payload: .object(["success": .bool(true)])) }
            catch { guard !Task.isCancelled, image?.requestKey == key else { return }; image?.task = nil; image?.image = node.props["placeholder"]?.string == "none" ? nil : UIImage(systemName: "exclamationmark.triangle"); self?.session.dispatch(id: node.id, event: "load", payload: .object(["success": .bool(false)])) }
        }
    }

    private func applyInputTraits(_ field: UITextField, _ node: RenderNode) {
        field.keyboardType = ["email": .emailAddress, "number": .numberPad, "decimal": .decimalPad, "phone": .phonePad][node.props["keyboard"]?.string ?? ""] ?? .default
        field.textContentType = ["name": .name, "email": .emailAddress, "username": .username, "password": .password, "newPassword": .newPassword, "oneTimeCode": .oneTimeCode][node.props["contentType"]?.string ?? ""]
        field.autocorrectionType = node.props["autocorrect"]?.bool == false ? .no : .default
    }
    private func destroyPresentation(_ rootID: String) { for id in Array(mounted.keys) where id == rootID || id.hasPrefix(rootID + "/") { destroy(id) } }
    private func makeExit(_ id: String) {
        guard ghosts.count < 32, let old=mounted[id], old.effectivelyVisible, old.node.type != "Popup", let presentation=old.motion, let plan=presentation.plan, !plan.exit.isEmpty, presentation.enabled, let snapshot=old.snapshotView(afterScreenUpdates:false) else { return }
        let ghost=MountedNode(node:old.node);let base=CGRect(x:old.center.x-old.bounds.width/2,y:old.center.y-old.bounds.height/2,width:old.bounds.width,height:old.bounds.height);ghost.frame=old.superview?.convert(base,to:owner.contentView) ?? base;ghost.content=snapshot;snapshot.frame=ghost.bounds;ghost.addSubview(snapshot)
        ghost.theme=old.theme;ghost.isUserInteractionEnabled=false;ghost.accessibilityElementsHidden=true;owner.contentView.addSubview(ghost)
        let next=MotionPresentation(ghost,motion);ghost.motion=next;presentation.handoff(to:next)
        next.commit(plan,target:presentation.targets,allow:true);next.ghost=true;next.leave()
        next.completed={ [weak self,weak ghost,weak next] in next?.release();ghost?.removeFromSuperview();self?.ghosts.removeValue(forKey:id) }
        ghosts[id]=ghost
        if !next.running {next.completed?()}
    }
    private func destroy(_ id: String) { guard let value = mounted.removeValue(forKey: id) else { return }; value.motion?.release(); value.popup?.unmount(); value.adapter?.dismantle(); (value.content as? ReloCollectionView)?.release(); if let image = value.content as? ReloImageView { image.requestLayoutReload = nil; image.task?.cancel() }; value.removeFromSuperview() }
    private func clearGhosts() {for ghost in ghosts.values {ghost.motion?.release();ghost.removeFromSuperview()};ghosts.removeAll()}
    func dismantle() { motion.cancelTextTransitions();for id in Array(mounted.keys) { destroy(id) }; for ghost in ghosts.values {ghost.motion?.release();ghost.removeFromSuperview()};ghosts.removeAll();motion.stop(); root = nil }
    func reloadImages() { motion.paused = false; motion.refreshLoopViewports(); forcePatch = true; for value in mounted.values { (value.content as? ReloImageView)?.requestKey = "" }; render(session.graph) }
    func pauseImages() { motion.paused = true; for value in mounted.values { value.adapter?.setVisible(false); value.layer.removeAnimation(forKey: "relo-spin"); value.layer.removeAnimation(forKey: "relo-pulse"); if let image = value.content as? ReloImageView { image.task?.cancel(); image.requestKey = ""; image.image = nil } } }
    func keyboard(frame: CGRect) {
        for host in mounted.values {
            guard host.effectivelyVisible, let scroll = host.scrollView ?? host.content as? UIScrollView else { continue }
            let local = scroll.convert(frame, from: nil)
            let overlap = local.intersects(scroll.bounds) ? max(0, scroll.bounds.maxY - local.minY) : 0
            scroll.contentInset.bottom = overlap; scroll.verticalScrollIndicatorInsets.bottom = overlap; scroll.keyboardDismissMode = .interactive
            func responder(_ view: UIView) -> UIView? { if view.isFirstResponder { return view }; return view.subviews.lazy.compactMap(responder).first }
            if overlap > 0, let editor = responder(scroll) { scroll.scrollRectToVisible(editor.convert(editor.bounds.insetBy(dx: 0, dy: -8), to: scroll), animated: false) }
        }
    }


    func command(id: String, name: String, payload: JSONValue) async throws -> JSONValue {
        guard let host = mounted[id], host.effectivelyVisible, host.node.props["enabled"]?.bool != false else { throw ReloError(code: "missingRef", message: "Ref is not attached, visible, and enabled") }
        if name == "focus" || name == "blur" {
            // Explicit commands take precedence over deferred presentation autofocus.
            for node in mounted.values { node.popup?.cancelInitialFocus() }
        }
        if let factory = host.node.platform as? AnyViewFactory, let adapter = host.adapter { return try await factory.command(adapter, name: name, payload: payload) }
        switch (host.node.type, name) {
        case ("Checkable", "focus"): host.becomeFirstResponder()
        case ("TextField", "focus"): (host.content as? InputBox)?.editor.becomeFirstResponder()
        case ("TextArea", "focus"): (host.content as? InputBox)?.editor.becomeFirstResponder()
        case ("TextField", "blur"), ("TextArea", "blur"): (host.content as? InputBox)?.editor.resignFirstResponder()
        case ("Scroll", "scrollTo"):
            guard let scroll = host.scrollView else { throw ReloError(code: "missingRef", message: "Scroll is unavailable") }
            guard let object = payload.object, Set(object.keys).isSubset(of: ["x", "y", "edge"]) else { throw ReloError(code: "invalidArguments", message: "Expected scroll coordinates") }
            if let edge = object["edge"]?.string { guard ["start", "end"].contains(edge), object.count == 1 else { throw ReloError(message: "Invalid scroll edge") }; scroll.setContentOffset(CGPoint(x: 0, y: edge == "end" ? max(0, scroll.contentSize.height - scroll.bounds.height) : 0), animated: false); return .null }
            let x = object["x"]?.number ?? 0, y = object["y"]?.number ?? 0
            guard x.isFinite, y.isFinite, (0...1_000_000).contains(x), (0...1_000_000).contains(y) else { throw ReloError(code: "invalidArguments", message: "Invalid scroll coordinate") }
            if let paged = scroll as? PagedScrollView, paged.paging { paged.scrollToNearest(x: x) }
            else { scroll.setContentOffset(CGPoint(x: x, y: y), animated: false) }
        default: throw ReloError(code: "missingRef", message: "Unsupported command \(name)")
        }
        return .null
    }
}

private func parsePadding(_ classes: String, rtl: Bool) -> Insets {
    var value = Insets()
    for token in classes.split(whereSeparator: { $0.isWhitespace }).map(String.init) {
        let pieces = token.split(separator: "-"); guard pieces.count == 2, let amount = Double(pieces[1]), amount >= 0 else { continue }; let points = CGFloat(amount * 4)
        switch pieces[0] { case "p": value = Insets(top: points, left: points, bottom: points, right: points); case "px": value.left = points; value.right = points; case "py": value.top = points; value.bottom = points; case "pt": value.top = points; case "pb": value.bottom = points; case "pl": value.left = points; case "pr": value.right = points; case "ps": if rtl { value.right = points } else { value.left = points }; case "pe": if rtl { value.left = points } else { value.right = points }; default: break }
    }
    return value
}

@MainActor private func applyStyle(_ host: MountedNode, _ node: RenderNode, recursive: Bool = true) {
    let theme = host.theme
    let allTokens = node.classes.split(whereSeparator: { $0.isWhitespace }).map(String.init)
    var tokens = allTokens.filter { !$0.contains(":") }
    let invalid = node.props["validationMessage"]?.string?.isEmpty == false
    let pressed = (host.content as? UIButton)?.isHighlighted == true || host.pressed
    let focused = host.isFirstResponder || (host.content as? InputBox)?.editor.isFirstResponder == true
    let disabled = node.props["enabled"]?.bool == false || (host.content as? UIControl)?.isEnabled == false || ((host.content as? InputBox)?.editor as? UIControl)?.isEnabled == false
    let selected = host.selectedInGroup ?? (node.props["selected"]?.bool == true || node.type == "Checkable" && node.props["value"]?.bool == true || host.inheritedSelected)
    let input = StyleInput(classes: node.classes, props: measurementProps(node), theme: theme, foreground: host.inheritedForeground, font: host.inheritedFont, weight: host.inheritedWeight, appearance: host.traitCollection.userInterfaceStyle, category: host.traitCollection.preferredContentSizeCategory, selected: selected, pressed: pressed, focused: focused, disabled: disabled, visible: host.effectivelyVisible, reduceMotion: !host.motionAllowed)
    guard host.styleInput != input else { return }
    host.styleInput = input
    ReloPerformance.increment("renderer.style")
    let bits: UInt32 = (selected ? 1 : 0) | (node.props["expanded"]?.bool == true ? 2 : 0) | (pressed ? 4 : 0) | (focused ? 8 : 0) | (invalid ? 16 : 0) | (disabled ? 32 : 0)
    guard let motionPlan = try? MotionPlan.compile(node.classes, states: bits, reduced: !host.motionAllowed) else { return }
    if host.resolvedClasses != motionPlan.style { host.resolvedClasses = motionPlan.style; host.invalidateMeasurement() }
    tokens = motionPlan.style.split(whereSeparator: \.isWhitespace).map(String.init).filter { !$0.contains(":") }
    let styleTokens = motionPlan.style.split(whereSeparator: \.isWhitespace).map(String.init)
    for (state, active) in [("selected",selected),("expanded",node.props["expanded"]?.bool == true),("pressed",pressed),("focused",focused),("invalid",invalid),("disabled",disabled)] where active { tokens += styleTokens.filter { $0.hasPrefix("\(state):") }.map { String($0.dropFirst(state.count+1)) } }
    var foreground = host.inheritedForeground ?? theme.color("foreground", traits: host.traitCollection), background = UIColor.clear, border = theme.color("border", traits: host.traitCollection), borderWidth: CGFloat = 0, radius: CGFloat = 0, font = host.inheritedFont, weight = host.inheritedWeight
    if node.type == "Button" { font = "button"; weight = .bold; radius = 8; if tokens.contains("button-prominent") { background = theme.color("accent", traits: host.traitCollection); foreground = theme.color("on-accent", traits: host.traitCollection) }; if tokens.contains("button-bordered") { background = theme.color("card", traits: host.traitCollection); borderWidth = 1 } }
    for token in tokens {
        let name = token.split(separator: "-").dropFirst().joined(separator: "-")
        if token.hasPrefix("text-") && !["text-left", "text-right", "text-center"].contains(token) { foreground = theme.color(name, traits: host.traitCollection) }
        else if token.hasPrefix("bg-") { background = theme.color(name, traits: host.traitCollection) }
        else if token == "border" { borderWidth = 1 } else if token == "border-0" { borderWidth = 0 } else if token == "border-2" { borderWidth = 2 }
        else if token.hasPrefix("border-") { border = theme.color(name, traits: host.traitCollection); borderWidth = max(1, borderWidth) }
        else if token.hasPrefix("font-") { if ["normal", "medium", "semibold", "bold"].contains(name) { weight = name == "normal" ? .regular : name == "medium" ? .medium : name == "semibold" ? .semibold : .bold } else { font = name } }
        else if token.hasPrefix("rounded-") { radius = theme.radii[name] ?? ["none":0,"sm":4,"md":6,"lg":8,"xl":12,"2xl":16,"card":12,"control":8,"full":999][name] ?? 0 }
    }
    if disabled {
        if !allTokens.contains(where: { $0.hasPrefix("disabled:text-") }) { foreground = theme.color("disabled", traits: host.traitCollection) }
        if node.type == "Button", !allTokens.contains(where: { $0.hasPrefix("disabled:bg-") }) { background = theme.color("surface-disabled", traits: host.traitCollection) }
    }
    let shadow = tokens.contains("shadow-sm")
    host.alpha = tokens.last(where: { $0.hasPrefix("opacity-") }).flatMap { Double($0.dropFirst(8)) }.map { CGFloat($0 / 100) } ?? 1
    host.desiredCornerRadius = radius
    host.logicalForeground=foreground
    if host.tintColor != foreground { host.tintColor = foreground }
    if host.backgroundColor != background { host.backgroundColor = background }
    if host.layer.borderColor != border.cgColor { host.layer.borderColor = border.cgColor }
    if host.layer.borderWidth != borderWidth { host.layer.borderWidth = borderWidth }; host.layer.cornerRadius = min(radius, host.bounds.width / 2, host.bounds.height / 2)
    if let chrome = host.chrome { host.backgroundColor = .clear; host.layer.borderWidth = 0; host.layer.cornerRadius = 0; chrome.backgroundColor = background; chrome.layer.borderColor = border.cgColor; chrome.layer.borderWidth = borderWidth; chrome.layer.cornerRadius = radius }
    if host.resolvedFont != font || host.resolvedWeight != weight { host.invalidateMeasurement() }
    host.resolvedFont = font; host.resolvedWeight = weight; host.resolvedSelected = selected
    host.layer.shadowColor = UIColor.black.cgColor; host.layer.shadowOpacity = shadow ? 0.14 : 0; host.layer.shadowRadius = shadow ? 4 : 0; host.layer.shadowOffset = shadow ? CGSize(width: 0, height: 2) : .zero
    host.clipsToBounds = tokens.contains("overflow-hidden") || radius > 0 && !shadow
    if let icon = host.content as? PathIconView { icon.tintColor = foreground }
    if let range = host.content as? RangeControl { range.first.tintColor = foreground; range.second.tintColor = foreground; range.setThumb(background: theme.color(node.theme.colors["rc-background"] != nil ? "rc-background" : "background", traits: host.traitCollection), border: foreground.withAlphaComponent(0.25)) }
    if let separator = host.content, node.type == "Divider" { separator.backgroundColor = tokens.contains(where: { $0.hasPrefix("bg-") }) ? background : theme.color("separator", traits: host.traitCollection) }
    if let scrollbar = host.content as? ScrollbarView { scrollbar.tintColor = foreground }
    if let meter = host.content as? MeterView { meter.progress.progressTintColor = foreground; meter.progress.trackTintColor = background }
    if let rich = host.content as? RichTextView { rich.update(node.props, font: theme.font(font, traits: host.traitCollection, weight: weight), color: foreground) }
    if let label = host.content as? UILabel { if label.textColor != foreground { label.textColor = foreground }; let resolved = theme.font(font, traits: host.traitCollection, weight: weight); if label.font != resolved { label.font = resolved }; label.adjustsFontForContentSizeCategory = true; label.textAlignment = tokens.contains("text-left") ? .left : tokens.contains("text-right") ? .right : tokens.contains("text-center") ? .center : .natural }
    if let label = host.content as? UILabel, tokens.contains("line-through"), let value = label.text { label.attributedText = NSAttributedString(string: value, attributes: [.strikethroughStyle: NSUnderlineStyle.single.rawValue, .foregroundColor: foreground]) }
    if let label = host.content as? UILabel, tokens.contains("underline"), let value = label.text { label.attributedText = NSAttributedString(string: value, attributes: [.underlineStyle: NSUnderlineStyle.single.rawValue, .foregroundColor: foreground]) }
    if let icon = host.content as? UIImageView, node.type == "Icon" { icon.tintColor = foreground }
    if let button = host.content as? UIButton { button.setTitleColor(foreground, for: .normal); let resolved = theme.font(font, traits: host.traitCollection, weight: weight); if button.titleLabel?.font != resolved { button.titleLabel?.font = resolved }; button.titleLabel?.adjustsFontForContentSizeCategory = true; var configuration = button.configuration ?? .plain(); let insets = NSDirectionalEdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 16); if button.configuration == nil || configuration.contentInsets != insets { configuration.contentInsets = insets; button.configuration = configuration }; button.contentHorizontalAlignment = tokens.contains("text-left") ? .leading : tokens.contains("text-right") ? .trailing : .center; if !button.constraints.contains(where: { $0.identifier == "relo-min-touch" }) { let constraint = button.heightAnchor.constraint(greaterThanOrEqualToConstant: 48); constraint.identifier = "relo-min-touch"; constraint.isActive = true } }
    if let box = host.content as? InputBox {
        box.label.textColor = foreground; box.message.textColor = theme.color("danger", traits: host.traitCollection)
        if let editor = box.editor as? UITextField { if editor.textColor != foreground { editor.textColor = foreground }; let resolved = theme.font(font, traits: host.traitCollection, weight: weight); if editor.font != resolved { editor.font = resolved } }
        if let editor = box.editor as? UITextView { if editor.textColor != foreground { editor.textColor = foreground }; let resolved = theme.font(font, traits: host.traitCollection, weight: weight); if editor.font != resolved { editor.font = resolved } }
        if let toggle = box.editor as? UISwitch { toggle.onTintColor = theme.color("accent", traits: host.traitCollection); toggle.tintColor = theme.color("border", traits: host.traitCollection) }
        if !box.editorOnly && (box.editor is UITextField || box.editor is UITextView) {
            let editor = box.editor
            editor.backgroundColor = tokens.contains("input-filled") ? theme.color("muted", traits: host.traitCollection) : theme.color("card", traits: host.traitCollection)
            editor.layer.cornerRadius = 8; editor.layer.borderWidth = invalid || focused ? 2 : 1
            editor.layer.borderColor = theme.color(invalid ? "danger" : focused ? "ring" : "border", traits: host.traitCollection).cgColor
        } else if box.editorOnly {
            box.editor.layer.borderWidth = 0; box.editor.layer.cornerRadius = 0; box.editor.backgroundColor = .clear
        }
    }
    let needsMotion = motionPlan.mask != 0 || motionPlan.layout || motionPlan.looping != 0 || !motionPlan.enter.isEmpty || !motionPlan.exit.isEmpty || motionPlan.transform != [0,0,1,1,0]
    host.presentationBorder = borderWidth
    if needsMotion, host.motion == nil, let coordinator=host.motionCoordinator { host.motion=MotionPresentation(host,coordinator) }
    if let presentation = host.motion {
        var values = [Double](repeating: 0, count: 34)
        values[0] = Double(host.alpha)
        for i in 0..<5 { values[i+1] = motionPlan.transform[i] * (i < 2 && motionPlan.full[i] ? Double(i == 0 ? (host.popup?.panel.bounds.width ?? host.bounds.width) : (host.popup?.panel.bounds.height ?? host.bounds.height)) : 1) }
        if motionPlan.logical_x,host.renderDirection == .rightToLeft {values[1] = -values[1]}
        values[6] = Double(radius)
        if radius>=999 {let layout=LayoutStyle.parse(motionPlan.style);let w=layout.width?.resolve(nil) ?? host.bounds.width;let h=layout.height?.resolve(nil) ?? host.bounds.height;if w>0 && h>0 {values[6]=Double(min(w,h)/2)}}
        values[7] = Double(borderWidth); values[8] = shadow ? 1 : 0
        for (offset,color) in [(9,background),(13,border),(17,foreground)] { values.replaceSubrange(offset..<offset+4, with: MotionPresentation.color(color)) }
        host.padding = parsePadding(motionPlan.style, rtl: host.renderDirection == .rightToLeft)
        host.style = LayoutStyle.parse(motionPlan.style)
        values[21]=Double(host.padding.left);values[22]=Double(host.padding.top);values[23]=Double(host.padding.right);values[24]=Double(host.padding.bottom)
        values[25]=host.style.gapX;values[26]=host.style.gapY
        let wasVisible=host.motionVisible; host.motionVisible=true;host.measuringMotionTarget=true
        let needsNatural = motionPlan.mask & 64 != 0 || motionPlan.enter_target.height != nil || motionPlan.exit_target.height != nil
        let natural = needsNatural && !PresentationLayout.comparisonEnabled ? host.naturalSizeThatFits(CGSize(width:host.bounds.width > 0 ? host.bounds.width : UIScreen.main.bounds.width,height:.greatestFiniteMagnitude)) : host.bounds.size
        host.motionVisible=wasVisible;host.measuringMotionTarget=false;host.motionNaturalHeight=natural.height
        values[27]=Double(natural.width);values[28]=node.shown ? Double(natural.height) : 0
        if let meter=host.content as? MeterView { values[29]=Double(meter.progress.progress) }
        if let scroll=host.content as? ScrollbarView { values[29]=scroll.value }
        if let range=host.content as? RangeControl { values[29]=Double(range.first.value) }
        presentation.commit(motionPlan,target:values,allow:host.motionAllowed)
    }
    if recursive { for child in host.children { child.inheritedForeground = foreground; child.inheritedFont = font; child.inheritedWeight = weight; child.inheritedSelected = selected; applyStyle(child, child.node) } }
    if recursive { host.motion?.refreshForeground() }
}

extension MountedNode: PresentationWidget {
    var presentationView: UIView { self }
    var presentationNode: RenderNode { node }
    var presentationChildren: [any PresentationWidget] { node.type == "Popup" ? [] : children }
    var presentationNeedsTarget: Bool {
        guard let plan = motion?.plan else { return false }
        return plan.mask & 192 != 0 || plan.enter_target.width != nil || plan.enter_target.height != nil || plan.exit_target.width != nil || plan.exit_target.height != nil
    }
    func presentationTarget(_ size: CGSize) {
        guard !targetLayout else { return }
        if node.shown { motionNaturalHeight = size.height }
        motion?.measured(width: size.width, height: size.height)
        if let motion { motion.paint(motion.coordinator.now()) }
    }
    var presentationOverrides: JSONRecord? {
        guard !targetLayout, let motion, motion.layoutRunning else { return nil }
        var values = JSONRecord()
        if let motionWidth { values["width"] = .number(Double(motionWidth)) }
        if let motionHeight { values["height"] = .number(Double(motionHeight)) }
        if (motion.plan?.mask ?? 0) & 128 != 0 {
            values["padding"] = .array([padding.top, padding.right, padding.bottom, padding.left].map { .number(Double($0)) })
            values["gapX"] = .number(style.gapX); values["gapY"] = .number(style.gapY)
        }
        if !node.shown { values["shown"] = .bool(true) }
        return values.isEmpty ? nil : values
    }

    func presentationStyle(paging: JSONValue?) throws -> JSONRecord {
        sharedManaged = true
        let targetPadding = parsePadding(resolvedClasses.isEmpty ? node.classes : resolvedClasses, rtl: renderDirection == .rightToLeft)
        let input: JSONValue = .object([
            "kind": .string(node.type), "classes": .string(resolvedClasses.isEmpty ? node.classes : resolvedClasses),
            "props": .object(JSONRecord(node.props)),
            "padding": .array([targetPadding.top, targetPadding.right, targetPadding.bottom, targetPadding.left].map { .number(Double($0)) }),
            "border": .array(Array(repeating: .number(Double(presentationBorder)), count: 4)),
            "rtl": .bool(renderDirection == .rightToLeft), "shown": .bool(node.shown),
            "stacked": .bool(layoutParent?.node.type == "Overlay"),
            "paging": paging ?? .null, "splitHandle": .number(44),
        ])
        let encoded = try String(decoding: StrictJSON.encode(input), as: UTF8.self)
        var resolved = try StrictJSON.decode(Data(resolvePresentationStyle(input: encoded).utf8)).object!
        if ["Pressable", "Checkable", "TextField", "TextArea"].contains(node.type), resolved["minHeight"] == .string("auto") { resolved["minHeight"] = .object(["fixed": .number(Double(minimumTouch))]) }
        if layoutParent?.node.type == "Scroll" { resolved["shrink"] = .number(0) }
        if node.type == "Scroll", node.props["axis"]?.string == "horizontal" { resolved["display"] = .string("row") }
        if node.type == "Popup" {
            resolved["width"] = .object(["fixed": .number(0)]); resolved["height"] = .object(["fixed": .number(0)])
            resolved["padding"] = .array(Array(repeating: .number(0), count: 4))
            resolved["border"] = .array(Array(repeating: .number(0), count: 4))
        }
        return resolved
    }
    func presentationMeasure(_ request: JSONValue) throws -> JSONValue {
        let width = request["knownWidth"]?.number ?? request["availableWidth"]?["definite"]?.number ?? .greatestFiniteMagnitude
        let available = CGSize(width: width, height: .greatestFiniteMagnitude)
        let measured: CGSize
        var baseline: CGFloat?
        if node.type == "Popup" { measured = .zero }
        else if node.type == "Divider" { measured = node.props["orientation"]?.string == "vertical" ? CGSize(width: 1, height: request["knownHeight"]?.number ?? 24) : CGSize(width: 1, height: 1) }
        else if let adapter, let result = adapter.sizeThatFits(available) { measured = result }
        else if let content {
            var result = content.sizeThatFits(available)
            if let label = content as? UILabel {
                let scale = window?.screen.scale ?? UIScreen.main.scale
                result.width = ceil(result.width * scale) / scale
                result.height = ceil(result.height * scale) / scale
                baseline = label.font.ascender
            }
            if node.type == "Button" { result.height = max(48, result.height) }
            measured = result
        } else { measured = .zero }
        guard measured.width.isFinite, measured.height.isFinite, measured.width >= 0, measured.height >= 0 else {
            throw ReloError(code: "layoutError", message: "Invalid UIKit intrinsic metrics")
        }
        return .object(["width": .number(Double(measured.width)), "height": .number(Double(measured.height)), "firstBaseline": baseline.map { .number(Double($0)) } ?? .null])
    }
    func presentationApply(_ frame: CGRect) {
        var frame = frame
        if let parent = layoutParent, parent.scrollView != nil {
            frame.origin.x -= parent.padding.left
            frame.origin.y -= parent.padding.top
        }
        place(self, physicalRect(frame, scale: window?.screen.scale ?? UIScreen.main.scale))
    }
    func presentationComplete() {
        if let scrollView, let child = children.first {
            scrollView.frame = bounds.inset(by: UIEdgeInsets(top: padding.top, left: padding.left, bottom: padding.bottom, right: padding.right))
            scrollView.contentSize = child.bounds.size
            let paged = scrollView as? PagedScrollView
            paged?.reportMetrics()
            if paged?.paging != true { paged?.restoreAnchor() }
            if let page = paged?.pendingPage { paged?.pendingPage = nil; paged?.scrollToPage(page) }
            else { paged?.reportPage() }
            paged?.viewportChanged?()
        }
    }
}

@MainActor final class RemoteContentView: UIView {
    weak var controller: RemoteViewController?
    override var bounds: CGRect {
        didSet {
            if controller?.sizing == .content, oldValue.width != bounds.width {
                invalidateIntrinsicContentSize()
            }
        }
    }
    override func layoutSubviews() {
        super.layoutSubviews()
        guard let root = subviews.first else { return }
        if PresentationLayout.comparisonEnabled, let root = root as? MountedNode {
            root.sharedScope = root.sharedScope ?? PresentationLayout()
            do { _ = try root.sharedScope!.compute(root, width: bounds.width, height: controller?.sizing == .viewport ? bounds.height : nil, apply: true) }
            catch { controller?.report(error) }
            return
        }
        let width = (root as? MountedNode)?.allocationStyle.width?.resolve(Double(bounds.width)).map { CGFloat($0) } ?? bounds.width
        if controller?.sizing == .viewport { place(root,CGRect(x:0,y:0,width:width,height:bounds.height)) }
        else {
            let measured = root.sizeThatFits(CGSize(width: bounds.width, height: .greatestFiniteMagnitude))
            place(root,CGRect(x: 0, y: 0, width: width, height: measured.height))
        }
    }
    override var intrinsicContentSize: CGSize { guard let root = subviews.first else { return .zero }; if PresentationLayout.comparisonEnabled, let root = root as? MountedNode { root.sharedScope = root.sharedScope ?? PresentationLayout() }; return root.sizeThatFits(CGSize(width: bounds.width > 0 ? bounds.width : UIScreen.main.bounds.width, height: .greatestFiniteMagnitude)) }
}

@MainActor public final class RemoteViewController: UIViewController {
    public let session: RemoteSession; public private(set) var sizing: RemoteSizing
    public var theme: RemoteTheme { didSet { renderer?.forcePatch = true; renderer?.render(session.graph) } }
    public var imageLoader: any RemoteImageLoading { didSet { renderer?.reloadImages() } }
    let contentView = RemoteContentView(); private var renderer: Renderer?
    private var notifications: [NSObjectProtocol] = []
    public init(session: RemoteSession, sizing: RemoteSizing = .viewport, theme: RemoteTheme = .init(), imageLoader: any RemoteImageLoading = DefaultRemoteImageLoader.shared) { self.session = session; self.sizing = sizing; self.theme = theme; self.imageLoader = imageLoader; super.init(nibName: nil, bundle: nil) }
    required init?(coder: NSCoder) { fatalError("Use init(session:sizing:)") }
    public override func loadView() { contentView.controller = self; view = contentView }
    public override func viewDidLoad() {
        super.viewDidLoad(); let renderer = Renderer(owner: self, session: session); self.renderer = renderer
        notifications.append(NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak renderer] _ in MainActor.assumeIsolated { renderer?.pauseImages() } })
        notifications.append(NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak renderer] _ in MainActor.assumeIsolated { renderer?.reloadImages() } })
        notifications.append(NotificationCenter.default.addObserver(forName: UIAccessibility.reduceMotionStatusDidChangeNotification, object: nil, queue: .main) { [weak renderer, weak self] _ in MainActor.assumeIsolated { if let self { renderer?.forcePatch = true; renderer?.render(self.session.graph) } } })
        notifications.append(NotificationCenter.default.addObserver(forName: UIResponder.keyboardWillChangeFrameNotification, object: nil, queue: .main) { [weak renderer] notification in let frame = (notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect) ?? .null; MainActor.assumeIsolated { renderer?.keyboard(frame: frame) } })
        do { try session.attach(owner: self, onGraph: { [weak renderer] in renderer?.render($0) }, command: { [weak renderer] id, name, value in guard let renderer else { throw ReloError(code: "attachmentMissing", message: "Renderer detached") }; return try await renderer.command(id: id, name: name, payload: value) }, onClose: { [weak self] in self?.attachmentClosed() }) }
        catch { report(error) }
    }
    public func update(sizing: RemoteSizing, theme: RemoteTheme? = nil) { self.sizing = sizing; if let theme { self.theme = theme }; contentView.invalidateIntrinsicContentSize(); contentView.setNeedsLayout() }
    public func detach() { session.detach(owner: self); attachmentClosed() }
    private func attachmentClosed() { renderer?.dismantle(); renderer = nil; notifications.forEach { NotificationCenter.default.removeObserver($0) }; notifications.removeAll() }
    public override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) { super.traitCollectionDidChange(previousTraitCollection); renderer?.render(session.graph) }
    func report(_ error: Error) { session.onError?(error as? ReloError ?? ReloError(code: "rendererError", message: "Native renderer failed")) }
}
#endif
