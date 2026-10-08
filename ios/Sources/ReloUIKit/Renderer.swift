#if canImport(UIKit)
import UIKit
import ReloCore

private struct Insets {
    var top: CGFloat = 0, left: CGFloat = 0, bottom: CGFloat = 0, right: CGFloat = 0
}
private func isBounded(_ value: CGFloat) -> Bool { value.isFinite && value < 1_000_000_000 }
private func physicalRect(_ rect: CGRect, scale: CGFloat) -> CGRect {
    let minX = (rect.minX * scale).rounded() / scale, minY = (rect.minY * scale).rounded() / scale
    let maxX = (rect.maxX * scale).rounded() / scale, maxY = (rect.maxY * scale).rounded() / scale
    return CGRect(x: minX, y: minY, width: max(0, maxX - minX), height: max(0, maxY - minY))
}

@MainActor private final class StyledButton: UIButton {
    var stateChanged: (() -> Void)?
    override var isHighlighted: Bool { didSet { stateChanged?() } }
    override var isEnabled: Bool { didSet { stateChanged?() } }
}

@MainActor private final class InputBox: UIView {
    let label = UILabel(), editor: UIView, message = UILabel()
    init(editor: UIView) { self.editor = editor; super.init(frame: .zero); addSubview(label); addSubview(editor); addSubview(message); label.font = .preferredFont(forTextStyle: .caption1); message.font = .preferredFont(forTextStyle: .caption1); message.textColor = .systemRed; message.numberOfLines = 0 }
    required init?(coder: NSCoder) { fatalError() }
    override func sizeThatFits(_ size: CGSize) -> CGSize {
        let labelSize = label.sizeThatFits(CGSize(width: size.width, height: .greatestFiniteMagnitude))
        let messageSize = message.isHidden ? .zero : message.sizeThatFits(CGSize(width: size.width, height: .greatestFiniteMagnitude))
        let editorHeight: CGFloat = editor is UITextView ? 104 : 48
        return CGSize(width: isBounded(size.width) ? size.width : max(160, labelSize.width), height: labelSize.height + 6 + editorHeight + (message.isHidden ? 0 : 5 + messageSize.height))
    }
    override func layoutSubviews() {
        super.layoutSubviews(); let labelHeight = label.sizeThatFits(bounds.size).height
        label.frame = CGRect(x: 0, y: 0, width: bounds.width, height: labelHeight)
        let messageHeight = message.isHidden ? 0 : message.sizeThatFits(bounds.size).height
        editor.frame = CGRect(x: 0, y: labelHeight + 6, width: bounds.width, height: max(48, bounds.height - labelHeight - 6 - (message.isHidden ? 0 : messageHeight + 5)))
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
    func textFieldShouldReturn(_ textField: UITextField) -> Bool { submitted?(); return true }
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
    var task: Task<Void, Never>?, requestKey = ""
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
    var onPageChange: ((Int, Int) -> Void)?
    private var lastReported: (Int, Int)?
    private var pageCount: Int {
        guard bounds.width > 0, contentSize.width > 0 else { return 0 }
        return max(1, Int(ceil(contentSize.width / bounds.width)))
    }
    private var pageIndex: Int {
        guard bounds.width > 0 else { return 0 }
        return min(max(0, Int((contentOffset.x / bounds.width).rounded())), max(0, pageCount - 1))
    }
    override init(frame: CGRect) { super.init(frame: frame); delegate = self }
    required init?(coder: NSCoder) { fatalError() }
    func reportPage() {
        guard paging, pageCount > 0 else { return }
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
        scrollToNearest(x: CGFloat(target) * bounds.width)
        return true
    }
}

@MainActor private final class ReloCollectionCell: UICollectionViewCell {
    var representedID: String?, recycle: ((String) -> Void)?
    override func prepareForReuse() { super.prepareForReuse(); if let representedID { recycle?(representedID) }; representedID = nil; recycle = nil; contentView.subviews.forEach { $0.removeFromSuperview() } }
    override func layoutSubviews() { super.layoutSubviews(); contentView.subviews.first?.frame = contentView.bounds }
    override func preferredLayoutAttributesFitting(_ layoutAttributes: UICollectionViewLayoutAttributes) -> UICollectionViewLayoutAttributes {
        let attributes = layoutAttributes.copy() as! UICollectionViewLayoutAttributes
        if let row = contentView.subviews.first { attributes.frame.size.height = max(1, row.sizeThatFits(CGSize(width: attributes.frame.width, height: .greatestFiniteMagnitude)).height) }
        return attributes
    }
}

@MainActor private final class ReloCollectionView: UICollectionView, UICollectionViewDataSource {
    private var nodes: [RenderNode] = []
    private var measuredWidth: CGFloat = -1
    var mount: ((RenderNode) -> MountedNode)?, unmount: ((String) -> Void)?
    init() { let layout = UICollectionViewFlowLayout(); layout.minimumLineSpacing = 0; layout.estimatedItemSize = CGSize(width: 1, height: 120); super.init(frame: .zero, collectionViewLayout: layout); dataSource = self; register(ReloCollectionCell.self, forCellWithReuseIdentifier: "node"); backgroundColor = .clear; alwaysBounceVertical = true }
    required init?(coder: NSCoder) { fatalError() }
    func update(_ nodes: [RenderNode]) { self.nodes = nodes; reloadData() }
    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int { nodes.count }
    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = dequeueReusableCell(withReuseIdentifier: "node", for: indexPath) as! ReloCollectionCell, node = nodes[indexPath.item]
        if let old = cell.representedID, old != node.id { unmount?(old) }
        cell.representedID = node.id; cell.recycle = unmount
        if let item = mount?(node), item.superview !== cell.contentView { item.removeFromSuperview(); cell.contentView.subviews.forEach { $0.removeFromSuperview() }; cell.contentView.addSubview(item) }
        return cell
    }
    override func sizeThatFits(_ size: CGSize) -> CGSize {
        let width = isBounded(size.width) ? size.width : 320
        return CGSize(width: width, height: min(isBounded(size.height) ? size.height : .greatestFiniteMagnitude, CGFloat(nodes.count) * 120))
    }
    override func layoutSubviews() {
        if bounds.width != measuredWidth, let layout = collectionViewLayout as? UICollectionViewFlowLayout {
            measuredWidth = bounds.width; layout.estimatedItemSize = CGSize(width: max(1, bounds.width), height: 120); layout.invalidateLayout()
        }
        super.layoutSubviews()
    }
    func release() {
        for case let cell as ReloCollectionCell in visibleCells { if let id = cell.representedID { unmount?(id) }; cell.representedID = nil; cell.recycle = nil }
        mount = nil; unmount = nil; nodes = []; dataSource = nil
    }
}

@MainActor private final class MountedNode: UIView {
    var node: RenderNode, content: UIView?, children: [MountedNode] = [], adapter: AnyNativeAdapter?
    var padding = Insets(), style = LayoutStyle(), scrollView: UIScrollView?
    var theme = RemoteTheme()
    var desiredCornerRadius: CGFloat = 0
    var effectivelyVisible = true
    var eventTokens: [UIAction.Identifier] = []
    init(node: RenderNode) { self.node = node; super.init(frame: .zero); clipsToBounds = false }
    required init?(coder: NSCoder) { fatalError() }
    var bodyViews: [UIView] { content.map { [$0] } ?? children }

    override func sizeThatFits(_ size: CGSize) -> CGSize {
        guard node.shown else { return .zero }
        let available = CGSize(width: max(0, size.width - padding.left - padding.right), height: max(0, size.height - padding.top - padding.bottom))
        let body: CGSize
        if node.type == "Divider" { return CGSize(width: isBounded(size.width) ? size.width : 1, height: 1 / UIScreen.main.scale) }
        if let adapter, let measured = adapter.sizeThatFits(available) { body = measured }
        else if let content {
            let measured = content.sizeThatFits(available)
            body = node.type == "Button" ? CGSize(width: measured.width, height: max(48, measured.height)) : measured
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
        if let width = style.width?.resolve(isBounded(size.width) ? size.width : nil) { result.width = CGFloat(width) }
        if let height = style.height?.resolve(isBounded(size.height) ? size.height : nil) { result.height = CGFloat(height) }
        if node.type == "Image", style.height == nil { result.height = max(result.height, 160) }
        if node.type == "Pressable" { result.height = max(result.height, 48) }
        result.width = constrain(result.width, min: style.minWidth?.resolve(isBounded(size.width) ? Double(size.width) : nil), max: style.maxWidth?.resolve(isBounded(size.width) ? Double(size.width) : nil))
        result.height = constrain(result.height, min: style.minHeight?.resolve(isBounded(size.height) ? Double(size.height) : nil), max: style.maxHeight?.resolve(isBounded(size.height) ? Double(size.height) : nil))
        return result
    }

    private func constrain(_ value: CGFloat, min minimum: Double?, max maximum: Double?) -> CGFloat {
        var result = value; if let minimum { result = Swift.max(result, CGFloat(minimum)) }; if let maximum { result = Swift.min(result, CGFloat(maximum)) }; return result
    }
    private func flexSize(_ available: CGSize) -> CGSize {
        let horizontal = style.horizontal ?? (node.type == "Row")
        let visible = children.filter { $0.node.shown }
        let mainLimit = horizontal ? available.width : available.height, crossLimit = horizontal ? available.height : available.width
        let mainFinite = isBounded(mainLimit), crossFinite = isBounded(crossLimit)
        let items = visible.map { child -> FlexLayout.Item in
            let childStyle = child.style
            let intrinsic = child.sizeThatFits(CGSize(width: horizontal ? .greatestFiniteMagnitude : (crossFinite ? crossLimit : .greatestFiniteMagnitude), height: horizontal ? (crossFinite ? crossLimit : .greatestFiniteMagnitude) : .greatestFiniteMagnitude))
            let natural = horizontal ? intrinsic.width : intrinsic.height
            let basis = mainFinite
                ? childStyle.basis?.resolve(Double(mainLimit)) ?? (horizontal ? childStyle.width?.resolve(Double(mainLimit)) : childStyle.height?.resolve(Double(mainLimit))) ?? Double(natural)
                : Double(natural)
            let min = (horizontal ? childStyle.minWidth : childStyle.minHeight)?.resolve(mainFinite ? Double(mainLimit) : nil) ?? 0
            let max = (horizontal ? childStyle.maxWidth : childStyle.maxHeight)?.resolve(mainFinite ? Double(mainLimit) : nil) ?? .infinity
            return .init(basis: basis, grow: childStyle.grow, shrink: childStyle.shrink, minMain: min, maxMain: max, align: childStyle.alignSelf)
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

    override func layoutSubviews() {
        super.layoutSubviews()
        layer.cornerRadius = min(desiredCornerRadius, bounds.width / 2, bounds.height / 2)
        guard node.shown else { return }
        let area = bounds.inset(by: UIEdgeInsets(top: padding.top, left: padding.left, bottom: padding.bottom, right: padding.right))
        if let content { content.frame = area; return }
        if node.type == "Overlay" {
            for child in children where child.node.shown {
                let measured = child.sizeThatFits(area.size)
                let fills = child.style.grow > 0
                let width = child.style.width?.resolve(Double(area.width)).map { CGFloat($0) } ?? (fills ? area.width : min(area.width, measured.width))
                let height = child.style.height?.resolve(Double(area.height)).map { CGFloat($0) } ?? (fills ? area.height : min(area.height, measured.height))
                child.frame = physicalRect(CGRect(origin: area.origin, size: CGSize(width: width, height: height)), scale: window?.screen.scale ?? UIScreen.main.scale)
            }
            for child in children where !child.node.shown { child.frame = .zero }
            return
        }
        if node.type == "Scroll", let scrollView, let child = children.first {
            let oldWidth = scrollView.bounds.width
            let oldPage = oldWidth > 0 ? (scrollView.contentOffset.x / oldWidth).rounded() : 0
            scrollView.frame = area; let horizontal = node.props["axis"]?.string == "horizontal"
            let proposal = CGSize(width: horizontal ? .greatestFiniteMagnitude : area.width, height: horizontal ? area.height : .greatestFiniteMagnitude)
            let measured = child.sizeThatFits(proposal); child.frame = CGRect(origin: .zero, size: measured); scrollView.contentSize = measured
            if let paged = scrollView as? PagedScrollView, paged.paging {
                if oldWidth > 0 && oldWidth != area.width { paged.scrollToNearest(x: oldPage * area.width) }
                if let page = paged.pendingPage { paged.pendingPage = nil; paged.scrollToNearest(x: CGFloat(page) * area.width) }
                else { paged.reportPage() }
            }
            return
        }
        let horizontal = style.horizontal ?? (node.type == "Row")
        let visible = children.filter { $0.node.shown }; for child in children where !child.node.shown { child.frame = .zero }
        let items = visible.map { child -> FlexLayout.Item in
            let measured = child.sizeThatFits(CGSize(width: horizontal ? .greatestFiniteMagnitude : area.width, height: horizontal ? area.height : .greatestFiniteMagnitude))
            let natural = horizontal ? measured.width : measured.height
            let basis = child.style.basis?.resolve(Double(horizontal ? area.width : area.height)) ?? Double(natural)
            let mainLimit = Double(horizontal ? area.width : area.height)
            let minimum = (horizontal ? child.style.minWidth : child.style.minHeight)?.resolve(mainLimit) ?? 0
            let maximum = (horizontal ? child.style.maxWidth : child.style.maxHeight)?.resolve(mainLimit) ?? .infinity
            return .init(basis: basis, grow: child.style.grow, shrink: child.style.shrink, minMain: minimum, maxMain: maximum, align: child.style.alignSelf)
        }
        var config = FlexLayout.Config(); config.mainLimit = Double(horizontal ? area.width : area.height); config.crossLimit = Double(horizontal ? area.height : area.width); config.exactMain = true; config.exactCross = true; config.wrap = style.wrap
        let rtl = effectiveUserInterfaceLayoutDirection == .rightToLeft
        config.mainGap = horizontal ? style.gapX : style.gapY; config.crossGap = horizontal ? style.gapY : style.gapX; config.align = style.align; config.justify = style.justify; config.content = style.content; config.stretchLines = style.stretchLines; config.reverseMain = horizontal ? (style.reverse != rtl) : style.reverse; config.reverseCross = horizontal ? style.wrapReverse : (style.wrapReverse != rtl)
        let result = FlexLayout.layout(items: items, config: config) { index, main in let measured = visible[index].sizeThatFits(horizontal ? CGSize(width: main, height: area.height) : CGSize(width: area.width, height: main)); return Double(horizontal ? measured.height : measured.width) }
        for (index, child) in visible.enumerated() where index < result.boxes.count {
            let box = result.boxes[index]
            let frame = horizontal ? CGRect(x: area.minX + box.main, y: area.minY + box.cross, width: box.mainSize, height: box.crossSize) : CGRect(x: area.minX + box.cross, y: area.minY + box.main, width: box.crossSize, height: box.mainSize)
            child.frame = physicalRect(frame, scale: window?.screen.scale ?? UIScreen.main.scale)
        }
    }
}

@MainActor private final class Renderer {
    unowned let owner: RemoteViewController; let session: RemoteSession
    var mounted: [String: MountedNode] = [:], root: MountedNode?
    init(owner: RemoteViewController, session: RemoteSession) { self.owner = owner; self.session = session }

    func render(_ graph: RenderNode) {
        var logical = Set<String>()
        func collect(_ node: RenderNode) { logical.insert(node.id); node.children.forEach(collect) }
        collect(graph)
        var visited = Set<String>(); let next = patch(graph, ancestorShown: true, visited: &visited)
        for id in Set(mounted.keys).subtracting(logical) { destroy(id) }
        if root !== next { root?.removeFromSuperview(); root = next; owner.contentView.addSubview(next) }
        owner.contentView.setNeedsLayout(); owner.contentView.invalidateIntrinsicContentSize()
    }

    private func patch(_ node: RenderNode, ancestorShown: Bool, visited: inout Set<String>) -> MountedNode {
        visited.insert(node.id)
        let view: MountedNode
        if let old = mounted[node.id], old.node.type == node.type { view = old }
        else { if mounted[node.id] != nil { destroy(node.id) }; view = make(node); mounted[node.id] = view }
        view.node = node; view.style = LayoutStyle.parse(node.classes); view.padding = parsePadding(node.classes, rtl: view.effectiveUserInterfaceLayoutDirection == .rightToLeft)
        view.theme = owner.theme; view.effectivelyVisible = ancestorShown && node.shown
        let children = node.type == "List" ? [] : node.children.map { patch($0, ancestorShown: view.effectivelyVisible, visited: &visited) }; view.children = children
        if let list = view.content as? ReloCollectionView {
            list.mount = { [weak self, weak view] item in guard let self else { return MountedNode(node: item) }; var rowVisited = Set<String>(); return self.patch(item, ancestorShown: view?.effectivelyVisible == true, visited: &rowVisited) }
            list.unmount = { [weak self] in self?.destroyPresentation($0) }
            list.update(node.children)
        }
        if let scroll = view.scrollView { order(children, in: scroll) }
        else if view.content == nil { order(children, in: view) }
        patchContent(view, node)
        view.isHidden = !node.shown; view.accessibilityElementsHidden = !node.shown; view.reloNodeID = node.id; view.setNeedsLayout()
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
        case "Icon": let icon = UIImageView(); icon.contentMode = .scaleAspectFit; leaf(icon, in: host)
        case "Button": let button = StyledButton(type: .system); button.addAction(UIAction { [weak self, weak host] _ in if let id = host?.node.id { self?.session.dispatch(id: id, event: "press") } }, for: .touchUpInside); button.stateChanged = { [weak host] in if let host { applyStyle(host, host.node) } }; leaf(button, in: host)
        case "Pressable":
            let tap = UITapGestureRecognizer(target: self, action: #selector(press(_:)))
            host.addGestureRecognizer(tap)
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
        case "List": leaf(ReloCollectionView(), in: host)
        default:
            if let factory = node.platform as? AnyViewFactory, let decoded = node.decoded {
                do { let adapter = try factory.make { [weak self, weak host] event, payload in if let id = host?.node.id { self?.session.dispatch(id: id, event: event, payload: payload) } }; adapter.update(decoded); host.adapter = adapter; leaf(adapter.view, in: host) } catch { owner.report(error) }
            }
        }
        return host
    }
    @objc private func press(_ recognizer: UITapGestureRecognizer) {
        guard let host = recognizer.view as? MountedNode, host.node.props["enabled"]?.bool != false else { return }
        session.dispatch(id: host.node.id, event: "press")
    }
    private func leaf(_ content: UIView, in host: MountedNode) { host.content = content; host.addSubview(content) }

    private func patchContent(_ host: MountedNode, _ node: RenderNode) {
        let enabled = node.props["enabled"]?.bool ?? true
        host.content?.isUserInteractionEnabled = enabled
        (host.content as? UIControl)?.isEnabled = enabled
        if let label = host.content as? UILabel { label.text = node.props["text"]?.string; label.numberOfLines = node.props["maxLines"]?.number.map(Int.init) ?? 0; label.isAccessibilityElement = true }
        if node.type == "Pressable" { host.isAccessibilityElement = true; host.accessibilityLabel = node.props["label"]?.string; host.accessibilityHint = node.props["accessibilityHint"]?.string; host.accessibilityTraits = .button; host.children.forEach { $0.accessibilityElementsHidden = true } }
        if node.type == "Icon", let icon = host.content as? UIImageView {
            let symbol = ["search":"magnifyingglass","heart":"heart","heart.fill":"heart.fill","suitcase":"suitcase.rolling","ski":"figure.skiing.downhill","gift":"gift.fill","tag":"tag.fill","news":"newspaper.fill","shield":"shield.fill","bell":"bell.fill","menu":"line.3.horizontal","back":"chevron.left","more":"ellipsis","check":"checkmark","star":"star.fill","circle":"circle.fill","person":"person.fill"][node.props["name"]?.string ?? ""] ?? "questionmark"
            icon.image = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 18, weight: .medium))
            icon.isAccessibilityElement = node.props["label"]?.string?.isEmpty == false
        }
        if let button = host.content as? UIButton { button.setTitle(node.props["title"]?.string, for: .normal); button.isEnabled = enabled; button.accessibilityTraits = enabled ? .button : [.button, .notEnabled] }
        if let box = host.content as? InputBox {
            box.label.text = node.props["label"]?.string; box.label.isHidden = box.label.text?.isEmpty != false
            box.message.text = node.props["validationMessage"]?.string; box.message.isHidden = box.message.text?.isEmpty != false
            box.isAccessibilityElement = false; box.editor.isAccessibilityElement = true; box.editor.accessibilityLabel = node.props["label"]?.string; box.editor.accessibilityHint = node.props["accessibilityHint"]?.string
            if let field = box.editor as? ReloTextField { field.setRemoteText(node.props["value"]?.string ?? ""); field.isEnabled = enabled; field.isSecureTextEntry = node.props["secure"]?.bool ?? false; applyInputTraits(field, node) }
            if let area = box.editor as? ReloTextView { area.setRemoteText(node.props["value"]?.string ?? ""); area.isEditable = enabled }
            if let toggle = box.editor as? UISwitch { toggle.setOn(node.props["value"]?.bool ?? false, animated: false); toggle.isEnabled = enabled }
        }
        if let progress = host.content as? UIActivityIndicatorView { node.shown ? progress.startAnimating() : progress.stopAnimating(); progress.accessibilityLabel = node.props["label"]?.string }
        if let separator = host.content, node.type == "Divider" { separator.backgroundColor = owner.theme.color("separator", traits: host.traitCollection) }
        if let image = host.content as? ReloImageView { patchImage(image, node: node, host: host) }
        if let scroll = host.scrollView as? PagedScrollView { scroll.paging = node.props["paging"]?.bool == true; scroll.boundPage = node.props["page"]?.number.map(Int.init) }
        if let decoded = node.decoded { host.adapter?.update(decoded) }
        applyStyle(host, node)
        if !(host.content is InputBox) {
            host.content?.isAccessibilityElement = ["Text", "Button", "Progress"].contains(node.type) || (node.type == "Image" && node.props["label"]?.string?.isEmpty == false)
            host.content?.accessibilityLabel = node.props["label"]?.string ?? (node.type == "Text" ? node.props["text"]?.string : host.content?.accessibilityLabel)
            host.content?.accessibilityHint = node.props["accessibilityHint"]?.string
        }
    }

    private func patchImage(_ image: ReloImageView, node: RenderNode, host: MountedNode) {
        image.contentMode = node.props["fit"]?.string == "cover" ? .scaleAspectFill : .scaleAspectFit
        guard host.effectivelyVisible else { image.task?.cancel(); image.requestKey = ""; image.image = nil; return }
        guard let source = node.props["source"]?.string, let url = URL(string: source) else { image.task?.cancel(); image.requestKey = "invalid:\(node.props["source"]?.description ?? "missing")"; image.image = UIImage(systemName: "photo"); return }
        let target = host.bounds.size == .zero ? CGSize(width: 96, height: 160) : host.bounds.size
        let key = "\(source)|\(Int(target.width))x\(Int(target.height))"; guard key != image.requestKey else { return }
        image.requestKey = key; image.task?.cancel(); image.image = UIImage(systemName: "photo")
        let loader = owner.imageLoader, scale = host.window?.screen.scale ?? UIScreen.main.scale
        image.task = Task { [weak image] in
            do { let value = try await loader.image(source: url, targetSize: target, scale: scale); guard !Task.isCancelled, image?.requestKey == key else { return }; image?.image = value }
            catch { guard !Task.isCancelled, image?.requestKey == key else { return }; image?.image = UIImage(systemName: "exclamationmark.triangle") }
        }
    }

    private func applyInputTraits(_ field: UITextField, _ node: RenderNode) {
        field.keyboardType = ["email": .emailAddress, "number": .numberPad, "decimal": .decimalPad, "phone": .phonePad][node.props["keyboard"]?.string ?? ""] ?? .default
        field.textContentType = ["name": .name, "email": .emailAddress, "username": .username, "password": .password, "newPassword": .newPassword, "oneTimeCode": .oneTimeCode][node.props["contentType"]?.string ?? ""]
    }
    private func destroyPresentation(_ rootID: String) { for id in Array(mounted.keys) where id == rootID || id.hasPrefix(rootID + "/") { destroy(id) } }
    private func destroy(_ id: String) { guard let value = mounted.removeValue(forKey: id) else { return }; value.adapter?.dismantle(); (value.content as? ReloCollectionView)?.release(); if let image = value.content as? ReloImageView { image.requestLayoutReload = nil; image.task?.cancel() }; value.removeFromSuperview() }
    func dismantle() { for id in Array(mounted.keys) { destroy(id) }; root = nil }
    func reloadImages() { for value in mounted.values { (value.content as? ReloImageView)?.requestKey = "" }; render(session.graph) }
    func pauseImages() { for value in mounted.values { if let image = value.content as? ReloImageView { image.task?.cancel(); image.requestKey = ""; image.image = nil } } }

    func command(id: String, name: String, payload: JSONValue) async throws -> JSONValue {
        guard let host = mounted[id], host.effectivelyVisible, host.node.props["enabled"]?.bool != false else { throw ReloError(code: "missingRef", message: "Ref is not attached, visible, and enabled") }
        if let factory = host.node.platform as? AnyViewFactory, let adapter = host.adapter { return try await factory.command(adapter, name: name, payload: payload) }
        switch (host.node.type, name) {
        case ("TextField", "focus"): (host.content as? InputBox)?.editor.becomeFirstResponder()
        case ("TextArea", "focus"): (host.content as? InputBox)?.editor.becomeFirstResponder()
        case ("TextField", "blur"), ("TextArea", "blur"): (host.content as? InputBox)?.editor.resignFirstResponder()
        case ("Scroll", "scrollTo"):
            guard let scroll = host.scrollView else { throw ReloError(code: "missingRef", message: "Scroll is unavailable") }
            guard let object = payload.object, Set(object.keys).isSubset(of: ["x", "y"]) else { throw ReloError(code: "invalidArguments", message: "Expected scroll coordinates") }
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

@MainActor private func applyStyle(_ host: MountedNode, _ node: RenderNode) {
    let theme = host.theme
    let allTokens = node.classes.split(whereSeparator: { $0.isWhitespace }).map(String.init)
    var tokens = allTokens.filter { !$0.contains(":") }
    let invalid = node.props["validationMessage"]?.string?.isEmpty == false
    let pressed = (host.content as? UIButton)?.isHighlighted == true
    let focused = (host.content as? InputBox)?.editor.isFirstResponder == true
    let disabled = (host.content as? UIControl)?.isEnabled == false || ((host.content as? InputBox)?.editor as? UIControl)?.isEnabled == false
    for (state, active) in [("focused",focused),("pressed",pressed),("invalid",invalid),("disabled",disabled)] where active { tokens += allTokens.filter { $0.hasPrefix("\(state):") }.map { String($0.dropFirst(state.count + 1)) } }
    var foreground = theme.color("foreground", traits: host.traitCollection), background = UIColor.clear, border = theme.color("border", traits: host.traitCollection), borderWidth: CGFloat = 0, radius: CGFloat = 0, font = "body", weight: UIFont.Weight?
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
    host.desiredCornerRadius = radius
    host.backgroundColor = background; host.layer.borderColor = border.cgColor; host.layer.borderWidth = borderWidth; host.layer.cornerRadius = min(radius, host.bounds.width / 2, host.bounds.height / 2)
    host.layer.shadowColor = UIColor.black.cgColor; host.layer.shadowOpacity = shadow ? 0.14 : 0; host.layer.shadowRadius = shadow ? 4 : 0; host.layer.shadowOffset = shadow ? CGSize(width: 0, height: 2) : .zero
    host.clipsToBounds = radius > 0 && !shadow
    if let label = host.content as? UILabel { label.textColor = foreground; label.font = theme.font(font, traits: host.traitCollection, weight: weight); label.adjustsFontForContentSizeCategory = true; label.textAlignment = tokens.contains("text-left") ? .left : tokens.contains("text-right") ? .right : tokens.contains("text-center") ? .center : .natural }
    if let label = host.content as? UILabel, tokens.contains("line-through"), let value = label.text { label.attributedText = NSAttributedString(string: value, attributes: [.strikethroughStyle: NSUnderlineStyle.single.rawValue, .foregroundColor: foreground]) }
    if let icon = host.content as? UIImageView, node.type == "Icon" { icon.tintColor = foreground }
    if let button = host.content as? UIButton { button.setTitleColor(foreground, for: .normal); button.titleLabel?.font = theme.font(font, traits: host.traitCollection, weight: weight); button.titleLabel?.adjustsFontForContentSizeCategory = true; var configuration = button.configuration ?? .plain(); configuration.contentInsets = NSDirectionalEdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 16); button.configuration = configuration; button.contentHorizontalAlignment = tokens.contains("text-left") ? .leading : tokens.contains("text-right") ? .trailing : .center; if !button.constraints.contains(where: { $0.identifier == "relo-min-touch" }) { let constraint = button.heightAnchor.constraint(greaterThanOrEqualToConstant: 48); constraint.identifier = "relo-min-touch"; constraint.isActive = true } }
    if let box = host.content as? InputBox {
        box.label.textColor = foreground; box.message.textColor = theme.color("danger", traits: host.traitCollection)
        if let editor = box.editor as? UITextField { editor.textColor = foreground; editor.font = theme.font("body", traits: host.traitCollection) }
        if let editor = box.editor as? UITextView { editor.textColor = foreground; editor.font = theme.font("body", traits: host.traitCollection) }
        if let toggle = box.editor as? UISwitch { toggle.onTintColor = theme.color("accent", traits: host.traitCollection); toggle.tintColor = theme.color("border", traits: host.traitCollection) }
        if box.editor is UITextField || box.editor is UITextView {
            let editor = box.editor
            editor.backgroundColor = tokens.contains("input-filled") ? theme.color("muted", traits: host.traitCollection) : theme.color("card", traits: host.traitCollection)
            editor.layer.cornerRadius = 8; editor.layer.borderWidth = invalid || focused ? 2 : 1
            editor.layer.borderColor = theme.color(invalid ? "danger" : focused ? "ring" : "border", traits: host.traitCollection).cgColor
        }
    }
}

@MainActor final class RemoteContentView: UIView {
    weak var controller: RemoteViewController?
    override func layoutSubviews() { super.layoutSubviews(); guard let root = subviews.first else { return }; let measured = root.sizeThatFits(bounds.size); root.frame = controller?.sizing == .viewport ? bounds : CGRect(x: 0, y: 0, width: bounds.width, height: measured.height) }
    override var intrinsicContentSize: CGSize { guard let root = subviews.first else { return .zero }; return root.sizeThatFits(CGSize(width: bounds.width > 0 ? bounds.width : UIScreen.main.bounds.width, height: .greatestFiniteMagnitude)) }
}

@MainActor public final class RemoteViewController: UIViewController {
    public let session: RemoteSession; public private(set) var sizing: RemoteSizing
    public var theme: RemoteTheme { didSet { renderer?.render(session.graph) } }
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
